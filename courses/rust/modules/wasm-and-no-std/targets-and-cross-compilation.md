---
id: targets-and-cross-compilation
title: "Targets and cross-compilation"
summary: "`rustc` compiles for whatever target it's told to, but a build also needs that target's standard library and a linker that understands its machine code. This lesson reads target triples and the tiers they come in, finds each installed target's standard library in the sysroot, compares the `cfg` values that different targets set and compiles code for each with `cfg`, adds a target with `rustup` and links it with `rust-lld` when the system's linker can't, runs a WebAssembly build through Cargo with a `runner`, and makes a static binary for a glibc target with `crt-static`, as the musl targets do by default."
minutes: 60
objectives:
  - "Read a target triple, say what each part means, and find a target's tier on the platform support page"
  - "Say what `rustup target add` installs, and find each target's standard library in the sysroot"
  - "Compare the `cfg` values that targets set with `rustc --print cfg`, and compile code for a target with `#[cfg]` and `cfg!`"
  - "Cross-compile with `cargo build --target`, and give a target a linker in `.cargo/config.toml` when the system's can't link it"
  - "Run another target's programs through Cargo with a `runner`, and set targets' options in `.cargo/config.toml` by triple or by `cfg`"
  - "Link the C library into a binary with `crt-static`, and say why it's the default for `-musl` targets and not for `-gnu` ones"
sources:
  - title: "The rustc book: Platform Support"
    url: https://doc.rust-lang.org/rustc/platform-support.html
  - title: "The rustc book: Targets"
    url: https://doc.rust-lang.org/rustc/targets/index.html
  - title: "The rustc book: Built-in Targets"
    url: https://doc.rust-lang.org/rustc/targets/built-in.html
  - title: "The rustc book: Custom Targets"
    url: https://doc.rust-lang.org/rustc/targets/custom.html
  - title: "The rustup book: Cross-compilation"
    url: https://rust-lang.github.io/rustup/cross-compilation.html
  - title: "The Rust Reference: Conditional compilation"
    url: https://doc.rust-lang.org/reference/conditional-compilation.html
  - title: "The Cargo Book: Configuration"
    url: https://doc.rust-lang.org/cargo/reference/config.html
  - title: "The rustc book: Codegen Options"
    url: https://doc.rust-lang.org/rustc/codegen-options/index.html
  - title: "The rustc book: wasm32-wasip2"
    url: https://doc.rust-lang.org/rustc/platform-support/wasm32-wasip2.html
resources:
  - title: "Target Tier Policy"
    url: https://doc.rust-lang.org/rustc/target-tier-policy.html
    kind: reference
    note: "What a target has to have to be in each tier, who maintains it, and what the Rust project promises about it."
  - title: "cross"
    url: https://github.com/cross-rs/cross
    kind: tool
    note: "Runs `cargo build` and `cargo test` inside a container that has the target's linker, C library and an emulator, for targets whose linking needs more than `rust-lld`."
  - title: "cargo-zigbuild"
    url: https://github.com/rust-cross/cargo-zigbuild
    kind: tool
    note: "Uses Zig's C compiler as the linker, which can link for many targets and pick the glibc version a binary needs."
---
## The machine a program is for

The last lesson of [[cli-and-io]] built `sweep` a second time, for a `-musl` target, and got a binary that runs on any 64-bit Linux system of the same architecture, with whatever C library it has. That was one small step outside a default that every other program in this course has kept: `rustc` compiles for the machine it runs on unless it's told otherwise. A target is a description of the machine a program is for: the processor's instruction set, the operating system, the C library, and how a program for it gets linked and started. This lesson builds one small program for four of them: this machine as usual, this machine with musl, WebAssembly, and a machine with a different processor. Start with what `rustc` thinks this machine is, then make `~/lab/targets`, a program that prints what it was compiled for:

```console runnable
$ rustc -vV
rustc 1.99.0 (b940084d7 2026-09-28)
binary: rustc
commit-hash: b940084d7eb6a299eb4bfeb8e34901bc051e7ac4
commit-date: 2026-09-28
host: aarch64-unknown-linux-gnu
release: 1.99.0
LLVM version: 23.1.1
$ cargo new targets
    Creating binary (application) `targets` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
//! Prints what this program was compiled for.

use std::env::consts;

fn main() {
    println!(
        "arch: {}, os: {}, family: {}",
        consts::ARCH,
        consts::OS,
        consts::FAMILY
    );
    println!("pointers: {} bits", usize::BITS);
    let libc = if cfg!(target_env = "musl") {
        "musl"
    } else if cfg!(target_env = "gnu") {
        "glibc"
    } else {
        "none"
    };
    println!("C library: {libc}");
}
$ cargo run -q
arch: aarch64, os: linux, family: unix
pointers: 64 bits
C library: glibc
```

- `rustc -vV` prints the compiler's version in detail. `host: aarch64-unknown-linux-gnu` is the target it compiles for when it isn't told otherwise, this machine. An Intel or AMD machine says `x86_64-unknown-linux-gnu`.
- `std::env::consts` holds constants that describe the target the program was compiled for: `ARCH`, the processor's architecture, `OS`, the operating system, and `FAMILY`, the kind of system it belongs to. They're constants, so nothing is asked at run time: the compiler wrote the answers into the program.
- `usize::BITS` is the size of a `usize` in bits, which is the size of a pointer: 64 here.
- `cfg!(target_env = "musl")` is `true` when the target's C library is musl. `cfg!` gets a section of its own below. The program uses it to tell apart the two C libraries that Linux targets come with.
- The program printed `aarch64`, `linux` and `unix`, 64-bit pointers, and glibc.

The `host` line is a target triple. The rustc book: "Targets are identified by their “target triple” which is the string to inform the compiler what kind of output should be produced." The name says three parts, but most triples have four:

- `aarch64` is the architecture: 64-bit Arm. `x86_64` is the 64-bit instruction set of Intel and AMD processors, and `wasm32` is WebAssembly with 32-bit pointers.
- `unknown` is the vendor: `apple` for Apple's systems, `pc` for Windows, and `unknown` for most others, where nobody in particular makes the machine.
- `linux` is the operating system. A target with no operating system says `none`, as `thumbv7em-none-eabihf` does.
- `gnu` is the environment, which on Linux is the C library: `gnu` for glibc, which most Linux distributions use, and `musl` for musl, a smaller one that's built to be linked statically.

This sandbox runs on a 64-bit Arm machine. If `uname -m` says `x86_64` in yours, the triples you see say `x86_64` where these say `aarch64`. The commands in this lesson write `$(uname -m)` where they mean this machine's architecture, so each one works as it is on both.

## Hundreds of targets, three tiers

`rustc` can compile for many more targets than this one. List them, and the ones that `rustup` can install:

```console runnable
$ rustc --print target-list | wc -l
331
$ rustc --print target-list | grep -E '^(aarch64|x86_64)-unknown-linux'
aarch64-unknown-linux-gnu
aarch64-unknown-linux-gnu_ilp32
aarch64-unknown-linux-musl
aarch64-unknown-linux-ohos
aarch64-unknown-linux-pauthtest
x86_64-unknown-linux-gnu
x86_64-unknown-linux-gnuasan
x86_64-unknown-linux-gnumsan
x86_64-unknown-linux-gnutsan
x86_64-unknown-linux-gnux32
x86_64-unknown-linux-musl
x86_64-unknown-linux-none
x86_64-unknown-linux-ohos
$ rustc --print target-list | grep -E '^(wasm|thumbv7em)'
thumbv7em-none-eabi
thumbv7em-none-eabihf
thumbv7em-nuttx-eabi
thumbv7em-nuttx-eabihf
wasm32-unknown-emscripten
wasm32-unknown-unknown
wasm32-wali-linux-musl
wasm32-wasip1
wasm32-wasip1-threads
wasm32-wasip2
wasm32-wasip3
wasm32v1-none
wasm64-unknown-unknown
$ rustup target list | wc -l
118
$ rustup target list --installed
aarch64-unknown-linux-gnu
aarch64-unknown-linux-musl
wasm32-wasip2
```

- `rustc --print target-list` prints every target this compiler knows how to build for: 331 of them, from mainframes to game consoles.
- The Linux targets on the two common architectures are more than `gnu` and `musl`. The platform support page describes the rest: `ohos` is "OpenHarmony", `gnu_ilp32` is "ARM64 Linux (ILP32 ABI)", with 32-bit pointers on a 64-bit processor, `gnux32` is the same idea on x86-64, `gnuasan` and its two neighbours are glibc with a sanitizer enabled by default, and `x86_64-unknown-linux-none` is "64-bit Linux with no libc".
- `aarch64-unknown-linux-pauthtest` is "ARM64 PAC ELF ABI": an ABI that signs pointers with Arm's pointer authentication, which the processor checks before it uses them.
- WebAssembly has more targets than any one architecture here. `wasm32-wasip1`, `wasm32-wasip2` and `wasm32-wasip3` are WebAssembly with the three versions of WASI, the system interface that lesson 3 uses, and `wasip1-threads` is the first with threads. `wasm32-unknown-unknown` has no system interface at all, which lesson 4 uses for the browser. `wasm32v1-none` is "WebAssembly limited to 1.0 features and no imports", `wasm32-unknown-emscripten` builds through the Emscripten toolchain, `wasm32-wali-linux-musl` is "WebAssembly with WALI", an interface that passes Linux system calls through, and `wasm64-unknown-unknown` has 64-bit pointers.
- `thumbv7em-none-eabihf` is a Cortex-M4F or M7F microcontroller, with no operating system and with a floating-point unit: the `hf` is hard float, and `thumbv7em-none-eabi` is the same processor without one. Lessons 2 and 5 build for it. The two `nuttx` targets are the same processors running NuttX, a small operating system for microcontrollers.
- `rustup target list` prints the 118 targets that `rustup` can download a standard library for.
- `rustup target list --installed` shows the three that this toolchain has: its own, its own with musl, and `wasm32-wasip2`. The sandbox installed the last two for this course.

The difference between 331 and 118 is the tiers. The platform support page sorts every target into one of three. Tier 1: "Tier 1 targets can be thought of as “guaranteed to work”. The Rust project builds official binary releases for each tier 1 target, and automated testing ensures that each tier 1 target builds and passes tests after each change." Tier 2: "Tier 2 targets can be thought of as “guaranteed to build”." The project builds their standard library, but the tests don't always run. Tier 3: "Tier 3 targets are those which the Rust codebase has support for, but which the Rust project does not build or test automatically, so they may or may not work. Official builds are not available." So `rustup` has nothing to download for a tier 3 target, and using one means building the standard library yourself, which needs nightly.

The four targets in this lesson are in the first two tiers. `aarch64-unknown-linux-gnu` and `x86_64-unknown-linux-gnu` are tier 1 with host tools, which means `rustc` and `cargo` themselves run on them. The two `-musl` targets are tier 2 with host tools. `wasm32-wasip2`, `wasm32-unknown-unknown` and `thumbv7em-none-eabihf` are tier 2 without host tools: you build for them, on another machine. `pauthtest`, `wasm32-wasip3`, WALI, `wasm64` and NuttX are tier 3. The page's table also has a column for the standard library, and `thumbv7em-none-eabihf`'s has a `*`, which "indicates the target only supports no_std development": there's `core` for it, and no `std`, which is what the next lesson is about.

## Where a target's standard library lives

A program for a target needs the standard library compiled for that target. `rustup` keeps them in the sysroot, the directory that `rustc` looks in for them:

```console runnable
$ rustc --print sysroot
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu
$ ls $(rustc --print sysroot)/lib/rustlib
aarch64-unknown-linux-gnu
aarch64-unknown-linux-musl
components
etc
manifest-cargo-aarch64-unknown-linux-gnu
manifest-clippy-preview-aarch64-unknown-linux-gnu
manifest-llvm-tools-preview-aarch64-unknown-linux-gnu
manifest-rust-analyzer-preview-aarch64-unknown-linux-gnu
manifest-rust-src
manifest-rust-std-aarch64-unknown-linux-gnu
manifest-rust-std-aarch64-unknown-linux-musl
manifest-rust-std-wasm32-wasip2
manifest-rustc-aarch64-unknown-linux-gnu
manifest-rustfmt-preview-aarch64-unknown-linux-gnu
multirust-channel-manifest.toml
multirust-config.toml
rust-installer-version
src
wasm32-wasip2
$ ls $(rustc --print sysroot)/lib/rustlib/wasm32-wasip2/lib | grep -E "^lib(core|alloc|std)-"
liballoc-40e867f8519b05cc.rlib
liballoc-40e867f8519b05cc.rmeta
libcore-85ce8321457846b4.rlib
libcore-85ce8321457846b4.rmeta
libstd-383ae4e17c6c5f00.rlib
libstd-383ae4e17c6c5f00.rmeta
$ du -sh $(rustc --print sysroot)/lib/rustlib/*/lib
319M	/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/aarch64-unknown-linux-gnu/lib
153M	/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/aarch64-unknown-linux-musl/lib
108M	/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/wasm32-wasip2/lib
$ ls $(rustc --print sysroot)/lib/rustlib/$(uname -m)-unknown-linux-musl/lib/self-contained
Scrt1.o
crt1.o
crtbegin.o
crtbeginS.o
crtend.o
crtendS.o
crti.o
crtn.o
libc.a
libunwind.a
rcrt1.o
```

- `rustc --print sysroot` prints the toolchain's own directory. `rustup` makes one for each toolchain, named for its version and its host.
- `lib/rustlib` has a directory for each target this toolchain has a standard library for, three of them, and a `manifest-` file for each component that `rustup` installed: the compiler, `cargo`, `clippy`, `rustfmt`, `rust-analyzer`, `llvm-tools`, which lesson 5 uses, `rust-src`, and `rust-std` once for each target. `components` lists the same names, and `src` is the standard library's source code, from `rust-src`, which `rust-analyzer` reads to show you `std`'s code.
- In `wasm32-wasip2/lib` are `core`, `alloc` and `std`, compiled for WebAssembly. An `.rlib` is a compiled Rust library, and an `.rmeta` holds only its metadata, the types and signatures, which is all that checking code needs. The hash in each name tells apart builds of the same library.
- `du -sh` shows each target's size. The host's is the largest, since tools that run on this machine keep libraries there too. Each of the others is over 100 MB, which is why a toolchain comes with only one target.
- A `-musl` target has a `self-contained` directory, with musl itself, `libc.a`, and the C runtime's start files, such as `crt1.o`, the code that runs before `main` and calls it. A `-musl` build needs nothing from the system's C library, because it brings its own.

The rustup book: "When you first install a toolchain, rustup installs only the standard library for your host platform - that is, the architecture and operating system you are presently running. To compile to other platforms you must install other target platforms." Installing a target is `rustup target add`, and the target shows up as a directory here.

## What the compiler knows about a target

Code can ask which target it's being compiled for, with `#[cfg]` and `cfg!`. The questions it can ask are configuration options, and `rustc --print cfg` prints the ones that are set for a target:

```console runnable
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
$ diff <(rustc --print cfg) <(rustc --print cfg --target $(uname -m)-unknown-linux-musl)
6c6
< target_env="gnu"
---
> target_env="musl"
7a8
> target_feature="crt-static"
$ diff <(rustc --print cfg) <(rustc --print cfg --target wasm32-wasip2)
2c2
< panic="unwind"
---
> panic="abort"
4c4
< target_arch="aarch64"
---
> target_arch="wasm32"
6,9c6,14
< target_env="gnu"
< target_family="unix"
< target_feature="neon"
< target_has_atomic="128"
---
> target_env="p2"
> target_family="wasm"
> target_feature="bulk-memory"
> target_feature="crt-static"
> target_feature="multivalue"
> target_feature="mutable-globals"
> target_feature="nontrapping-fptoint"
> target_feature="reference-types"
> target_feature="sign-ext"
15d19
< target_has_atomic_primitive_alignment="128"
21,22c25,26
< target_os="linux"
< target_pointer_width="64"
---
> target_os="wasi"
> target_pointer_width="32"
24d27
< unix
```

- With no `--target`, it prints this machine's options. `target_arch`, `target_os`, `target_env`, `target_family`, `target_pointer_width` and `target_endian` are the triple and its consequences: `aarch64`, `linux`, `gnu`, `unix`, 64 and little-endian. `target_vendor` is `unknown`, as in the triple, and `target_abi` is empty, since this target has no ABI variant.
- `target_feature` is set once for each processor feature the code may use. `neon` is Arm's SIMD instructions, which every 64-bit Arm processor has.
- `target_has_atomic` lists the sizes of atomic operations the processor has: up to 128 bits here, and `ptr`, the size of a pointer. `target_has_atomic_primitive_alignment` lists the sizes whose atomics need no more alignment than the plain integer of that size.
- `panic="unwind"` is how a panic ends: by unwinding the stack, as in [[error-handling]]. `debug_assertions` is set because there's no `--release`.
- `unix` on its own is a shorthand: the reference says "unix is set if target_family = "unix" is set."
- `diff <(…) <(…)` compares the output of two commands: the shell runs each one and hands `diff` its output as if it were a file. Lines with `<` are only in the first, and lines with `>` only in the second.
- Between this machine and its musl target, two lines differ: `target_env` is `musl`, and `target_feature="crt-static"` is set. The reference: "An additional feature of crt-static is available to the target_feature option to indicate that a static C runtime is available." For a musl target it's on by default, which is why [[cli-and-io]]'s musl build of `sweep` was static without being asked to be.
- WebAssembly differs in almost everything. `panic` is `abort`: there's no unwinding, and a panic ends the program. `target_arch` is `wasm32`, `target_family` is `wasm`, and there's no `unix`. `target_os` is `wasi` and `target_env` is `p2`, for WASI's second version. The `target_feature` lines are features that were added to WebAssembly after its first version, such as `bulk-memory`, which copies and fills memory in one instruction, and that runtimes have now. `crt-static` is set, and pointers are 32 bits. There are no 128-bit atomics, so both of the `128` lines are gone.

## Three targets

Build the program for the other two installed targets:

```console runnable
$ cargo run -q --target $(uname -m)-unknown-linux-musl
arch: aarch64, os: linux, family: unix
pointers: 64 bits
C library: musl
$ cargo build --target wasm32-wasip2
   Compiling targets v0.1.0 (/home/learner/lab/targets)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
$ ls target
CACHEDIR.TAG
aarch64-unknown-linux-musl
debug
wasm32-wasip2
$ file target/debug/targets target/$(uname -m)-unknown-linux-musl/debug/targets
target/debug/targets:                            ELF 64-bit LSB pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, interpreter /lib/ld-linux-aarch64.so.1, BuildID[sha1]=8607eed9a84ca153a10312e392199dbccd1bc86b, for GNU/Linux 3.7.0, with debug_info, not stripped
target/aarch64-unknown-linux-musl/debug/targets: ELF 64-bit LSB executable, ARM aarch64, version 1 (SYSV), statically linked, BuildID[sha1]=9747b288fe226c55643746db5408bea4c5f8eefe, with debug_info, not stripped
$ file target/wasm32-wasip2/debug/targets.wasm
target/wasm32-wasip2/debug/targets.wasm: WebAssembly (wasm) binary module version 0x1000d
$ cargo run --target wasm32-wasip2
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/wasm32-wasip2/debug/targets.wasm`
error: could not execute process `target/wasm32-wasip2/debug/targets.wasm` (never executed)

Caused by:
  Permission denied (os error 13)
$ wasmtime target/wasm32-wasip2/debug/targets.wasm
arch: wasm32, os: , family: 
pointers: 32 bits
C library: none
```

- `--target $(uname -m)-unknown-linux-musl` built it for musl and ran it: `C library: musl`. Everything else is the same, since it's the same machine.
- `cargo build --target wasm32-wasip2` built it for WebAssembly. Only `targets` was compiled, since the standard library for the target is already compiled in the sysroot.
- `ls target` shows a directory for each target that was named with `--target`, and `debug`, where builds for the host go when there's no `--target`. `CACHEDIR.TAG` marks `target` as a cache, which backup tools know to skip.
- `file` describes the two Linux binaries. The glibc one is `dynamically linked`, with `interpreter /lib/ld-linux-aarch64.so.1`, the dynamic loader that loads glibc when it starts. The musl one is `statically linked`, with no interpreter: everything it needs is in the file.
- The `.wasm` file is `WebAssembly (wasm) binary module version 0x1000d`. That's a WebAssembly component, the format that `wasm32-wasip2` produces, which lesson 3 looks inside.
- `cargo run --target wasm32-wasip2` built it, and tried to run the `.wasm` file the way it runs any program: `Permission denied (os error 13)`. Cargo didn't make the file executable, and even if it had, the kernel has no idea how to run WebAssembly.
- `wasmtime` does. It's a WebAssembly runtime: it compiles the WebAssembly to this machine's instructions and runs it. The program printed `wasm32`, 32-bit pointers, and no C library.

`os` and `family` are empty strings under WebAssembly. `consts::OS` isn't `wasi`, though `cfg` says `target_os="wasi"`: the constants were made for the operating systems that `std` runs on, and on WebAssembly the standard library leaves them empty. To ask which system a program was compiled for, ask `cfg`, which the section after the next does.

## A runner

Typing `wasmtime` in front of every build is the kind of thing that Cargo can do. A runner is a program that Cargo runs a target's executables with. The Cargo book: "If a runner is provided, executables for the target <triple> will be executed by invoking the specified runner with the actual executable passed as an argument. This applies to cargo run, cargo test and cargo bench commands." Settings like this go in `.cargo/config.toml`, in the project or in any directory above it, and in `~/.cargo/config.toml` for every project. Make the directory, and save the file there:

```console runnable
$ mkdir -p .cargo
$ cat .cargo/config.toml
[target.wasm32-wasip2]
runner = "wasmtime"
$ cargo run --target wasm32-wasip2
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `wasmtime target/wasm32-wasip2/debug/targets.wasm`
arch: wasm32, os: , family: 
pointers: 32 bits
C library: none
$ cargo build -q --target $(uname -m)-unknown-linux-musl --target wasm32-wasip2
$ ls target/*/debug/targets target/*/debug/targets.wasm
target/aarch64-unknown-linux-musl/debug/targets
target/wasm32-wasip2/debug/targets.wasm
```

- `[target.wasm32-wasip2]` is a table of settings for one target. `runner = "wasmtime"` makes Cargo run `wasmtime` with the `.wasm` file as its argument.
- `cargo run --target wasm32-wasip2` now says it's running `wasmtime target/wasm32-wasip2/debug/targets.wasm`, and the program's output follows.
- `cargo build` takes `--target` more than once, and builds for each target in one run. `ls` shows both builds.

`cargo test` uses the runner too, so a crate's tests can run under `wasmtime`, which lesson 3 does.

## Another architecture

The targets so far came with the sandbox. Now one that didn't: musl on the other common architecture, `x86_64` on this sandbox, and `aarch64` if yours is an x86-64 machine. The first command puts its name in a shell variable, `other`, which the commands after it use:

```console runnable
$ other=x86_64; [ "$(uname -m)" = x86_64 ] && other=aarch64; echo $other
x86_64
$ rustup target add $other-unknown-linux-musl
info: downloading component rust-std
$ cargo build --target $other-unknown-linux-musl
   Compiling targets v0.1.0 (/home/learner/lab/targets)
error: linking with `cc` failed: exit status: 1
  |
  = note:  "cc" "-m64" "<sysroot>/lib/rustlib/x86_64-unknown-linux-musl/lib/self-contained/rcrt1.o" "<sysroot>/lib/rustl …
  = note: some arguments are omitted. use `--verbose` to show all linker arguments
  = note: cc: error: unrecognized command-line option '-m64'
          

error: could not compile `targets` (bin "targets") due to 1 previous error
$ cat .cargo/config.toml
[target.wasm32-wasip2]
runner = "wasmtime"

[target.'cfg(target_env = "musl")']
linker = "rust-lld"
$ cargo build --target $other-unknown-linux-musl
   Compiling targets v0.1.0 (/home/learner/lab/targets)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
$ file target/$other-unknown-linux-musl/debug/targets
target/x86_64-unknown-linux-musl/debug/targets: ELF 64-bit LSB pie executable, x86-64, version 1 (SYSV), static-pie linked, with debug_info, not stripped
$ ./target/$other-unknown-linux-musl/debug/targets
arch: x86_64, os: linux, family: unix
pointers: 64 bits
C library: musl
$ cargo run -q --target $(uname -m)-unknown-linux-musl
arch: aarch64, os: linux, family: unix
pointers: 64 bits
C library: musl
```

- `other=x86_64` sets the variable, `[ "$(uname -m)" = x86_64 ] && other=aarch64` changes it when this machine is the x86-64 one, and `echo` prints the result: `x86_64` here.
- `rustup target add` downloaded the target's standard library, `rust-std`, and put it in the sysroot.
- `cargo build --target $other-unknown-linux-musl` compiled `targets`, and failed to link it: linking with `cc` failed. The first note shows the command that `rustc` ran, `cc` with a list of objects and flags, cut short here, where `<sysroot>` is how `rustc` writes the sysroot's path. The second says that more arguments were left out, which `--verbose` shows, and the third is the answer: `cc: error: unrecognized command-line option '-m64'`. `cc` is this system's C compiler, GCC, which also runs the linker, and it's built for this machine's architecture. `-m64` is a flag that only GCC for x86-64 has. On an x86-64 sandbox the message is a different one, with the same cause.

The rustup book says so: "Note that rustup target add only installs the Rust standard library for a given target. There are typically other tools necessary to cross-compile, particularly a linker." Rust comes with one that can link for any architecture: `rust-lld`, LLVM's linker. And since a `-musl` target brings its own C library and start files, a linker is all this target needs. A `linker` setting in `.cargo/config.toml` tells Cargo which one to use, and the table it goes in can name targets by `cfg` instead of by triple:

- `[target.'cfg(target_env = "musl")']` applies to every target whose `cfg` has `target_env = "musl"`, both architectures' `-musl` targets, so the file names neither one, and works on either machine. The quotes around `cfg(…)` make it one TOML key.
- `linker = "rust-lld"` makes `rustc` link with `rust-lld` instead of `cc`.
- The Cargo book has the rule for when both kinds match: "If both a <triple> and <cfg> linker match, the <triple> will take precedence. It is an error if more than one <cfg> linker matches the current target."

With the linker set:

- The build finished.
- `file` says `ELF 64-bit LSB pie executable, x86-64`, `static-pie linked`: an x86-64 program, statically linked, and position-independent, so it can be loaded at any address.
- It ran, and printed `arch: x86_64`. That's this sandbox's host at work, not Rust: the machine that runs the sandbox has an emulator for x86-64 programs registered with the kernel, as Docker Desktop does on Apple silicon so it can run images built for x86-64, and the kernel hands such programs to it. On a Linux machine with no emulator registered, running it fails with `exec format error`. The usual way to run another architecture's tests is to make an emulator the target's runner, such as QEMU's `qemu-x86_64`, as the `cross` tool does.
- The build for this machine's own musl target uses `rust-lld` now too, and still works.

A `-gnu` target for another architecture needs more than a linker: glibc for that architecture, to link against, and glibc can't be linked statically as musl is, as the section after the next shows. That's what tools like `cross`, which builds inside a container that has the target's linker and C library, and `cargo-zigbuild`, which links with Zig's C compiler, are for.

## Code for some targets only

Some of `std` exists only on some targets. `std::os::unix` has what only Unix systems have, such as a file's permission bits as a number. Make an `examples` directory, and save this as `examples/mode.rs`:

```console runnable
$ mkdir examples
$ cat examples/mode.rs
//! Prints Cargo.toml's permission bits.

use std::os::unix::fs::PermissionsExt;

fn main() {
    let mode = std::fs::metadata("Cargo.toml")
        .unwrap()
        .permissions()
        .mode();
    println!("Cargo.toml mode: {mode:o}");
}
$ cargo run -q --example mode
Cargo.toml mode: 100644
$ cargo build -q --target wasm32-wasip2 --example mode
error[E0433]: cannot find `unix` in `os`
 --> examples/mode.rs:3:14
  |
3 | use std::os::unix::fs::PermissionsExt;
  |              ^^^^ could not find `unix` in `os`

error[E0599]: no method named `mode` found for struct `Permissions` in the current scope
 --> examples/mode.rs:9:10
  |
6 |       let mode = std::fs::metadata("Cargo.toml")
  |  ________________-
7 | |         .unwrap()
8 | |         .permissions()
9 | |         .mode();
  | |         -^^^^ method not found in `Permissions`
  | |_________|
  |

Some errors have detailed explanations: E0433, E0599.
For more information about an error, try `rustc --explain E0433`.
error: could not compile `targets` (example "mode") due to 2 previous errors
```

- `PermissionsExt` is a trait from `std::os::unix::fs` that gives `Permissions` a `mode` method: the permission bits, which `{mode:o}` prints in octal. `100644` is a regular file, `100000`, that its owner can read and write, and everyone else can read.
- `cargo run -q --example mode` printed them.
- For `wasm32-wasip2` it doesn't compile: it can't find `unix` in `os`. There is no `std::os::unix` on a target that isn't Unix, so the `use` fails, and then `mode` is a method that doesn't exist.

The program has to say what to do on other systems. `cfg!` looks like the way:

```console runnable
$ cat examples/mode.rs
//! Prints Cargo.toml's permission bits, where the system has them.

fn mode(path: &str) -> String {
    if cfg!(unix) {
        use std::os::unix::fs::PermissionsExt;
        let mode = std::fs::metadata(path).unwrap().permissions().mode();
        format!("{mode:o}")
    } else {
        String::from("unknown")
    }
}

fn main() {
    println!("Cargo.toml mode: {}", mode("Cargo.toml"));
}
$ cargo build -q --target wasm32-wasip2 --example mode
error[E0433]: cannot find `unix` in `os`
 --> examples/mode.rs:5:22
  |
5 |         use std::os::unix::fs::PermissionsExt;
  |                      ^^^^ could not find `unix` in `os`

error[E0599]: no method named `mode` found for struct `Permissions` in the current scope
 --> examples/mode.rs:6:67
  |
6 |         let mode = std::fs::metadata(path).unwrap().permissions().mode();
  |                                                                   ^^^^ method not found in `Permissions`

Some errors have detailed explanations: E0433, E0599.
For more information about an error, try `rustc --explain E0433`.
error: could not compile `targets` (example "mode") due to 2 previous errors
```

The same two errors. The reference: "The built-in cfg macro takes in a single configuration predicate and evaluates to the true literal when the predicate is true and the false literal when it is false." `cfg!(unix)` is `false` for WebAssembly, so the `if` is `if false { … }`, but the code in it is still compiled, and it still names `std::os::unix`. `cfg!` is for choosing between code that compiles everywhere, such as two strings.

`#[cfg]` removes code. The reference: "If the predicates are true, the form is rewritten to not have the cfg attributes on it. If any predicate is false, the form is removed from the source code." So two functions, one for Unix and one for everything else:

```console runnable
$ cat examples/mode.rs
//! Prints Cargo.toml's permission bits, where the system has them.

#[cfg(unix)]
fn mode(path: &str) -> String {
    use std::os::unix::fs::PermissionsExt;
    let mode = std::fs::metadata(path).unwrap().permissions().mode();
    format!("{mode:o}")
}

#[cfg(not(unix))]
fn mode(_path: &str) -> String {
    String::from("unknown")
}

fn main() {
    println!("Cargo.toml mode: {}", mode("Cargo.toml"));
    if cfg!(target_os = "wasi") {
        println!("running under a WebAssembly runtime");
    }
}
$ cargo run -q --example mode
Cargo.toml mode: 100644
$ cargo run -q --target wasm32-wasip2 --example mode
Cargo.toml mode: unknown
running under a WebAssembly runtime
```

- `#[cfg(unix)]` keeps the first `mode` on Unix targets, and `#[cfg(not(unix))]` keeps the second everywhere else. Each target sees exactly one `mode`, so there's no conflict between the two definitions. The second one's parameter is `_path`, since it doesn't use it, and the underscore says so: there's no warning that it's unused.
- On this machine, the bits. Under `wasmtime`, through the runner, `unknown`.
- `cfg!(target_os = "wasi")` is right for the message: both branches compile everywhere, and `if false` costs nothing, since the compiler removes it.

The rustc book's page for `wasm32-wasip2` recommends a predicate for code that's only for that target: "#[cfg(all(target_os = "wasi", target_env = "p2"))]". `all(…)` is true when every predicate in it is, `any(…)` when one of them is, and `not(…)` turns one around.

Two functions with a `#[cfg]` each say the same condition twice, once turned around. `cfg_select!` says it once, with arms, like a `match` on the target. The reference: "cfg_select expands to the payload of the first arm whose configuration predicate evaluates to true." Replace `examples/mode.rs`, and try one more example, `examples/os.rs`:

```console runnable
$ cat examples/mode.rs
//! Prints Cargo.toml's permission bits, where the system has them, and the system's name.

fn mode(path: &str) -> String {
    cfg_select! {
        unix => {
            use std::os::unix::fs::PermissionsExt;
            let mode = std::fs::metadata(path).unwrap().permissions().mode();
            format!("{mode:o}")
        }
        _ => {
            let _ = path;
            String::from("unknown")
        }
    }
}

fn main() {
    println!("Cargo.toml mode: {}", mode("Cargo.toml"));
    let os = cfg_select! {
        target_os = "linux" => "linux",
        target_os = "wasi" => "wasi",
        _ => "other",
    };
    println!("os: {os}");
}
$ cargo run -q --example mode
Cargo.toml mode: 100644
os: linux
$ cargo run -q --target wasm32-wasip2 --example mode
Cargo.toml mode: unknown
os: wasi
$ cat examples/os.rs
fn main() {
    let os = cfg_select! {
        target_os = "linux" => "linux",
        target_os = "macos" => "macos",
    };
    println!("os: {os}");
}
$ cargo run -q --example os
os: linux
$ cargo build -q --target wasm32-wasip2 --example os
error: none of the predicates in this `cfg_select` evaluated to true
 --> examples/os.rs:2:14
  |
2 |       let os = cfg_select! {
  |  ______________^
3 | |         target_os = "linux" => "linux",
4 | |         target_os = "macos" => "macos",
5 | |     };
  | |_____^

error: could not compile `targets` (example "os") due to 1 previous error
```

- In `mode`, the `unix` arm is used on Unix, and the `_` arm, which is always true, everywhere else. The other arm is gone before the code is compiled, as with `#[cfg]`: the reference says that "If the entire payload is wrapped in curly braces, the braces are removed during expansion", so the chosen arm's statements become `mode`'s body. `let _ = path;` uses the parameter in the second arm, so there's no warning that it's unused.
- In `main`, the arms are expressions, so `cfg_select!` is an expression too: `os` is `linux` here and `wasi` under `wasmtime`.
- `examples/os.rs` has arms for Linux and macOS and no `_` arm. It compiles for this machine, and for WebAssembly it fails: none of the predicates in this `cfg_select` evaluated to true. The reference: "It is a compile error if none of the predicates evaluate to true." Leaving out `_` is a way to make the compiler refuse a target the code wasn't written for.

## A static binary with glibc

`crt-static` is on by default for musl. For glibc targets it's off, and it can be turned on: `-C target-feature=+crt-static` is a `rustc` flag, which the rustc book's codegen options describe: "This also supports the feature +crt-static and -crt-static to control static C runtime linkage." `RUSTFLAGS` passes flags to every `rustc` that Cargo runs:

```console runnable
$ RUSTFLAGS="-C target-feature=+crt-static" cargo build --target $(uname -m)-unknown-linux-gnu
   Compiling targets v0.1.0 (/home/learner/lab/targets)
warning: linker stderr: /usr/bin/aarch64-linux-gnu-ld.bfd: /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/aarch64-unknown-linux-gnu/lib/libstd-d76bf28282d3b4a7.rlib(std-d76bf28282d3b4a7.std.ad1da5b0f5a79652-cgu.0.rcgu.o): in function `std::sys::net::connection::socket::lookup_host::{closure#0}':
         /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/std/src/sys/net/connection/socket/mod.rs:356:(.text._RNCNvNtNtNtNtCseRusUqf3t16_3std3sys3net10connection6socket11lookup_host0Bb_+0x44): Using 'getaddrinfo' in statically linked applications requires at runtime the shared libraries from the glibc version used for linking
         /usr/bin/aarch64-linux-gnu-ld.bfd: /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/aarch64-unknown-linux-gnu/lib/libstd-d76bf28282d3b4a7.rlib(std-d76bf28282d3b4a7.std.ad1da5b0f5a79652-cgu.0.rcgu.o): in function `std::sys::paths::unix::home_dir::fallback':
         /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/std/src/sys/paths/unix.rs:469:(.text._RNvNtCseRusUqf3t16_3std3env8home_dir+0x11c): Using 'getpwuid_r' in statically linked applications requires at runtime the shared libraries from the glibc version used for linking
  |
  = note: `#[warn(linker_messages)]` on by default

warning: linker stdout: /usr/bin/aarch64-linux-gnu-ld.bfd: /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/aarch64-unknown-linux-gnu/lib/libstd-d76bf28282d3b4a7.rlib(std-d76bf28282d3b4a7.std.ad1da5b0f5a79652-cgu.0.rcgu.o): note: the message above does not take linker garbage collection into account
         /usr/bin/aarch64-linux-gnu-ld.bfd: /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/aarch64-unknown-linux-gnu/lib/libstd-d76bf28282d3b4a7.rlib(std-d76bf28282d3b4a7.std.ad1da5b0f5a79652-cgu.0.rcgu.o): note: the message above does not take linker garbage collection into account

warning: `targets` (bin "targets") generated 2 warnings
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.14s
$ file target/$(uname -m)-unknown-linux-gnu/debug/targets
target/aarch64-unknown-linux-gnu/debug/targets: ELF 64-bit LSB pie executable, ARM aarch64, version 1 (GNU/Linux), static-pie linked, BuildID[sha1]=3c975ab576362d56e3410ce40ccdf12e3fe251b3, for GNU/Linux 3.7.0, with debug_info, not stripped
$ ./target/$(uname -m)-unknown-linux-gnu/debug/targets
arch: aarch64, os: linux, family: unix
pointers: 64 bits
C library: glibc
$ ldd target/debug/targets target/$(uname -m)-unknown-linux-gnu/debug/targets
target/debug/targets:
	linux-vdso.so.1 (0x0000ffff9ec5b000)
	libgcc_s.so.1 => /usr/lib/aarch64-linux-gnu/libgcc_s.so.1 (0x0000ffff9eb60000)
	libc.so.6 => /usr/lib/aarch64-linux-gnu/libc.so.6 (0x0000ffff9e990000)
	/lib/ld-linux-aarch64.so.1 (0x0000ffff9ec10000)
target/aarch64-unknown-linux-gnu/debug/targets:
	statically linked
$ rustc --print cfg -C target-feature=+crt-static | grep crt-static
target_feature="crt-static"
```

- The build worked, with two warnings that pass on what the linker printed, since the `linker_messages` lint is on by default. Each one names the function in `std` that calls a glibc function, and the line in `std`'s source that does it. `getaddrinfo` turns a host name into addresses, and `getpwuid_r` looks up a user, which `std` does to find a home directory. For each, the linker says that a statically linked program that uses it still needs, at run time, the shared libraries from the version of glibc it was linked with. glibc does these lookups through NSS, which loads shared libraries at run time to ask the files, DNS or a directory service that the system is set up for. A static glibc binary still loads them when it makes one of those calls, and they have to be from the same version of glibc. `targets` makes neither call, so it doesn't matter here. The linker's own note says as much: the warning came before it threw out the code that nothing calls, so the function it warns about may not even be in the binary. A program that does should be built for musl, whose lookups are built in.
- `file`: `static-pie linked`. `ldd` lists the libraries a binary loads: the default build loads glibc, `libc.so.6`, `libgcc_s`, which unwinding uses, and the loader, and `linux-vdso.so.1` is a small library that the kernel puts in every process, for calls like reading the clock without a system call. The new one is `statically linked`.
- It runs, and still says `C library: glibc`: it's glibc, inside the binary.
- `rustc --print cfg -C target-feature=+crt-static` shows that the flag sets the `cfg` option too, so code can ask `cfg!(target_feature = "crt-static")`.

The build named the target, `--target $(uname -m)-unknown-linux-gnu`, though it's this machine's own. That's on purpose. The Cargo book, about where flags go: "If the --target flag (or build.target) is used, then the flags will only be passed to the compiler for the target. Things being built for the host, such as build scripts or proc macros, will not receive the args. Without --target, the flags will be passed to all compiler invocations (including build scripts and proc macros) because dependencies are shared." A proc macro is a library that `rustc` loads while it compiles, and a library loaded that way can't be built with a static C runtime. So without `--target`, a crate with a dependency like `serde`'s derive fails to build with `crt-static`, and with it, the macro is built for the host as usual and only the program is static. To get that without typing `--target`, `.cargo/config.toml` has `[build] target`, the target Cargo builds for when the command line names none, and one of its values is `"host-tuple"`, "which will internally be substituted by the host’s target". The second practice task uses it.

`RUSTFLAGS` isn't the only place for flags, and they don't add up. The Cargo book: "There are four mutually exclusive sources of extra flags. They are checked in order, with the first one being used", `CARGO_ENCODED_RUSTFLAGS`, then `RUSTFLAGS`, then every matching `[target]` table's `rustflags` joined together, then `[build] rustflags`. A `RUSTFLAGS` in the environment silently replaces what a project's config says.

## What a target is made of

Every target is a list of settings inside `rustc`: the linker, how a panic ends, whether `crt-static` is the default, and dozens more. Nightly `rustc` prints them as JSON. The sandbox has a nightly toolchain, and `+nightly` uses it for one command:

```console runnable
$ rustc +nightly -Z unstable-options --print target-spec-json --target $(uname -m)-unknown-linux-musl | grep -E "\"(os|env|linker|linker-flavor|crt-static-default|crt-static-respected|panic-strategy)\""
  "crt-static-default": true,
  "crt-static-respected": true,
  "env": "musl",
  "linker-flavor": "gnu-cc",
  "os": "linux",
$ rustc +nightly -Z unstable-options --print target-spec-json | grep -E "\"(os|env|linker|linker-flavor|crt-static-default|crt-static-respected|panic-strategy)\""
  "crt-static-respected": true,
  "env": "gnu",
  "linker-flavor": "gnu-cc",
  "os": "linux",
$ rustc +nightly -Z unstable-options --print target-spec-json --target wasm32-wasip2 | grep -E "\"(os|env|linker|linker-flavor|crt-static-default|crt-static-respected|panic-strategy)\""
  "crt-static-default": true,
  "crt-static-respected": true,
  "env": "p2",
  "linker": "wasm-component-ld",
  "linker-flavor": "wasm-lld",
  "os": "wasi",
  "panic-strategy": "abort",
```

- `-Z unstable-options` turns on options that only nightly has, and `--print target-spec-json` prints the target's settings. The `grep` keeps a few.
- The musl target has `"crt-static-default": true`, and the glibc target doesn't have the line, so it's off. Both have `"crt-static-respected": true`, which means `-C target-feature=+crt-static` and `-crt-static` are allowed to change it.
- Both Linux targets have `"linker-flavor": "gnu-cc"`: they link by running a C compiler, which runs the linker. Neither has a `"linker"` line, so it's the default for that flavor, `cc`, the one that failed above.
- `wasm32-wasip2` links with `wasm-component-ld`, of the `wasm-lld` flavor, which links the WebAssembly module and turns it into a component, has `crt-static` on by default too, and its `"panic-strategy": "abort"` is the `panic="abort"` that `--print cfg` showed.

A target that `rustc` doesn't have can be described in a JSON file like this, and passed to `--target`. The rustc book's warning: "The target JSON properties are not stable and subject to change. Always pin your compiler version when using custom targets!" With no standard library to download for it, a custom target also needs nightly's `build-std` to build one, so it's for when no built-in target fits, such as a new chip or an operating system you're writing.

So a target is a triple that names a description inside `rustc`. `rustup target add` downloads its standard library into the sysroot, `.cargo/config.toml` gives it a linker, a runner and flags, by triple or by `cfg`, and `#[cfg]` and `cfg_select!` keep the code for one target out of the others.

## Check yourself

```quiz
id: target-add-linker
question: "After `rustup target add x86_64-unknown-linux-musl`, `cargo build --target x86_64-unknown-linux-musl` on the Arm sandbox compiled `targets` and failed to link it. Why?"
options:
  - text: "`rustup target add` installs only the target's standard library, and the default linker, `cc`, is GCC for this machine's architecture"
    correct: true
  - text: "The download was incomplete, and running `rustup target add` again would fix it"
    why: "The download was fine: `rustc` compiled the crate against the new standard library. Only the link step failed, with `cc` rejecting `-m64`."
  - text: "A musl target can't be built for another architecture at all"
    why: "With `linker = \"rust-lld\"` the same build worked, and made an x86-64 `static-pie` binary. musl brings its own C library and start files, so a linker is all it needs."
explain: "The rustup book says so: target add installs only the standard library, and other tools, particularly a linker, are typically needed to cross-compile. `rust-lld` comes with Rust and links for any architecture."
```

```quiz
id: cfg-macro-vs-attr
question: "`if cfg!(unix) { use std::os::unix::fs::PermissionsExt; … } else { … }` doesn't compile for `wasm32-wasip2`, but two functions with `#[cfg(unix)]` and `#[cfg(not(unix))]` do. Why?"
options:
  - text: "`cfg!` only turns into `true` or `false`, so both branches are still compiled, while `#[cfg]` removes the code before it's compiled"
    correct: true
  - text: "`cfg!` is evaluated when the program runs, and WebAssembly has no Unix to check for"
    why: "`cfg!` is decided when the program is compiled, like `#[cfg]`. The difference is what's left afterwards: an `if false { … }` whose code still has to compile."
  - text: "`cfg!` doesn't accept `unix`, only `target_family = \"unix\"`"
    why: "`unix` is a configuration option of its own, set whenever `target_family` is `unix`, and `cfg!(unix)` is valid."
explain: "The reference: the cfg macro evaluates to the `true` literal or the `false` literal. Code that names `std::os::unix` has to be removed with `#[cfg]` or `cfg_select!`, not skipped with `if`."
```

```quiz
id: wasm-os-const
question: "Under `wasmtime`, `targets` printed `arch: wasm32, os: , family: `. How should code find out that it was compiled for WASI?"
options:
  - text: "Ask `cfg`, with `cfg!(target_os = \"wasi\")` or `#[cfg]`: `target_os` is `wasi`, though `consts::OS` is empty"
    correct: true
  - text: "Read `consts::OS` at run time, since the runtime fills it in when the program starts"
    why: "`consts::OS` is a constant written into the program by the compiler. It was empty, and nothing at run time changes a constant."
  - text: "Check `consts::FAMILY` for `wasm`"
    why: "`FAMILY` was empty too. The `wasm` family is in `rustc --print cfg --target wasm32-wasip2`, as `target_family=\"wasm\"`, which `cfg` can ask about."
explain: "`rustc --print cfg --target wasm32-wasip2` showed `target_os=\"wasi\"` and `target_env=\"p2\"`. The rustc book's page for the target suggests `#[cfg(all(target_os = \"wasi\", target_env = \"p2\"))]`."
```

```quiz
id: crt-static-proc-macro
question: "`RUSTFLAGS=\"-C target-feature=+crt-static\" cargo build` fails for a crate that uses `serde`'s derive, while the same with `--target $(uname -m)-unknown-linux-gnu` works. Why?"
options:
  - text: "Without `--target`, Cargo passes the flags to everything it compiles, the proc macro too, and a proc macro can't be built with a static C runtime"
    correct: true
  - text: "`serde` doesn't support static linking, and `--target` turns `crt-static` off for it"
    why: "`serde` is plain Rust. With `--target`, the program is static and `serde_derive`, built for the host without the flags, is an ordinary proc macro."
  - text: "`--target` with the host's triple makes a cross build, and cross builds are always static"
    why: "A cross build isn't static by itself: the glibc target's `crt-static-default` is off. It's the flag that makes the program static, and `--target` decides what gets the flag."
explain: "The Cargo book: with `--target` or `build.target`, flags go only to the compiler for the target, and build scripts and proc macros don't receive them. `[build] target = \"host-tuple\"` gets that without typing the triple."
```

```quiz
id: emulated-binary
question: "The x86-64 musl build of `targets` ran on the Arm sandbox and printed `arch: x86_64`. What would happen on an Arm Linux machine with no emulator set up?"
options:
  - text: "The kernel would refuse to run it, with `exec format error`, since the processor can't run x86-64 instructions"
    correct: true
  - text: "It would run, since it's statically linked and needs nothing from the system"
    why: "Static linking removes the need for the system's libraries, not for a processor that runs its instructions. It ran here because this sandbox's host hands x86-64 programs to an emulator."
  - text: "It would run more slowly, since Linux translates x86-64 instructions itself"
    why: "Linux doesn't translate instructions. An emulator does, when one is registered with the kernel, as on this sandbox's host, or when it's set as Cargo's runner, as `cross` does with QEMU."
explain: "A binary for another architecture only runs through an emulator. To test one, make the emulator the target's `runner`, so `cargo test` and `cargo run` go through it."
```

```quiz
id: runner-scope
question: "`[target.wasm32-wasip2]` has `runner = \"wasmtime\"`. Which commands use it?"
options:
  - text: "`cargo run`, `cargo test` and `cargo bench`, for that target"
    correct: true
  - text: "Only `cargo run`"
    why: "The Cargo book names all three: `cargo run`, `cargo test` and `cargo bench`. Lesson 3 runs a crate's tests under `wasmtime` this way."
  - text: "Every command, `cargo build` included, so the build checks that the program runs"
    why: "`cargo build` runs nothing. The runner is only for the commands that execute what was built."
explain: "Cargo invokes the runner with the executable passed as an argument. It works for any target: an emulator like `qemu-x86_64` for another architecture, or a WebAssembly runtime."
```

## Practice

```task
id: target-line
title: One line about the target
goal: |
  `~/lab/buildinfo` prints `consts::OS` and `consts::ARCH`. Make it print one line about the target it was compiled for instead, four words separated by spaces:

  - The system: `linux`, `wasi`, or `other` for anything else.
  - The environment: `gnu`, `musl`, `p2`, or `none` for anything else.
  - The pointer width in bits.
  - `static` when the C runtime is linked statically, and `dynamic` when it isn't.

  So `cargo run` prints `linux gnu 64 dynamic` on this machine, and `--target $(uname -m)-unknown-linux-musl` gives `linux musl 64 static`. Give the project a `.cargo/config.toml` too, so that `cargo run --target wasm32-wasip2` runs the program, and prints `wasi p2 32 static`.
hints:
  - "`consts::OS` is empty under WebAssembly. `cfg_select!` with an arm for each answer and `_` for the rest, or `cfg!` in an `if`, asks the compiler instead."
  - "Whether the C runtime is static is a target feature: `cfg!(target_feature = \"crt-static\")`. It's on by default for musl and WebAssembly, and `-C target-feature=+crt-static` turns it on for glibc."
  - "Cargo runs a `.wasm` file with the program that `[target.wasm32-wasip2]`'s `runner` names, `wasmtime`."
folder: /home/learner/lab/buildinfo
setup: |
  if [ ! -e /home/learner/lab/buildinfo/Cargo.toml ]; then
    mkdir -p /home/learner/lab/buildinfo/src
    cd /home/learner/lab/buildinfo
    printf '[package]\nname = "buildinfo"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    cat > src/main.rs <<'RS'
  //! Prints what this program was compiled for.

  use std::env::consts;

  fn main() {
      println!("{} {}", consts::OS, consts::ARCH);
  }
  RS
  fi
checks:
  - name: "`cargo run` prints `linux gnu 64 dynamic` on this machine"
    run: |
      cd /home/learner/lab/buildinfo || exit 0
      out=$(cargo run -q --offline 2>/var/tmp/buildinfo.err) || { echo "cargo run fails: $(grep -m 1 -E '^error' /var/tmp/buildinfo.err)"; exit 0; }
      printf '%s\n' "$out"
    expect: "linux gnu 64 dynamic"
    timeout: 180
  - name: "The musl build prints `linux musl 64 static`"
    run: |
      cd /home/learner/lab/buildinfo || exit 0
      out=$(cargo run -q --offline --target $(uname -m)-unknown-linux-musl 2>/var/tmp/buildinfo.err) || { echo "cargo run fails: $(grep -m 1 -E '^error' /var/tmp/buildinfo.err)"; exit 0; }
      printf '%s\n' "$out"
    expect: "linux musl 64 static"
    timeout: 180
  - name: "`cargo run --target wasm32-wasip2` runs it, and it prints `wasi p2 32 static`"
    run: |
      cd /home/learner/lab/buildinfo || exit 0
      out=$(cargo run -q --offline --target wasm32-wasip2 2>/var/tmp/buildinfo.err) || { echo "cargo run fails: $(grep -m 1 -E '^error' /var/tmp/buildinfo.err)"; exit 0; }
      printf '%s\n' "$out"
    expect: "wasi p2 32 static"
    timeout: 180
  - name: "A glibc build with `+crt-static` prints `linux gnu 64 static`"
    run: |
      cd /home/learner/lab/buildinfo || exit 0
      out=$(RUSTFLAGS="-C target-feature=+crt-static" cargo run -q --offline --target $(uname -m)-unknown-linux-gnu 2>/var/tmp/buildinfo.err) || { echo "cargo run fails: $(grep -m 1 -E '^error' /var/tmp/buildinfo.err)"; exit 0; }
      printf '%s\n' "$out"
    expect: "linux gnu 64 static"
    timeout: 180
solution: |
  cd /home/learner/lab/buildinfo
  cat > src/main.rs <<'RS'
  //! Prints what this program was compiled for: the system, the environment, the pointer width,
  //! and how the C runtime is linked.

  fn main() {
      let os = cfg_select! {
          target_os = "linux" => "linux",
          target_os = "wasi" => "wasi",
          _ => "other",
      };
      let env = cfg_select! {
          target_env = "gnu" => "gnu",
          target_env = "musl" => "musl",
          target_env = "p2" => "p2",
          _ => "none",
      };
      let linking = if cfg!(target_feature = "crt-static") {
          "static"
      } else {
          "dynamic"
      };
      println!("{os} {env} {} {linking}", usize::BITS);
  }
  RS
  mkdir -p .cargo
  cat > .cargo/config.toml <<'TOML'
  [target.wasm32-wasip2]
  runner = "wasmtime"
  TOML
  cargo run -q
  cargo run -q --target $(uname -m)-unknown-linux-musl
  cargo run -q --target wasm32-wasip2
```

```task
id: static-glibc
title: A static glibc build, by default
goal: |
  `~/lab/standalone` prints how it was built as JSON, with `serde`'s derive. Give it a `.cargo/config.toml` that makes a plain `cargo build` and `cargo run`, with no `--target` and no `RUSTFLAGS`, build a static binary with glibc:

  - `cargo run` prints `{"arch":"…","env":"gnu","linking":"static"}`, with this machine's architecture.
  - `ldd` says the binary that `cargo build` makes is `statically linked`.
  - The file names no architecture, so the same file works on an x86-64 machine and on an Arm one.
  - `cargo run --target $(uname -m)-unknown-linux-musl` still works, and says `musl`.

  Leave `src/main.rs` and `Cargo.toml` as they are.
hints:
  - "A `[target.'cfg(…)']` table applies to every target whose `cfg` matches, so `cfg(all(target_os = \"linux\", target_env = \"gnu\"))` with `rustflags = [\"-C\", \"target-feature=+crt-static\"]` names no architecture."
  - "If the build fails with cannot produce proc-macro for `serde_derive`, the flag reached the proc macro too. Without `--target`, Cargo passes the flags to everything it compiles, build scripts and proc macros included, and a proc macro can't have a static C runtime."
  - "`[build] target` is the target Cargo builds for when the command line names none, and `\"host-tuple\"` stands for this machine's. Then a plain `cargo build` builds as if `--target` named this machine, and the binary goes to `target/<triple>/debug`."
folder: /home/learner/lab/standalone
setup: |
  if [ ! -e /home/learner/lab/standalone/Cargo.toml ]; then
    mkdir -p /home/learner/lab/standalone/src
    cd /home/learner/lab/standalone
    cat > Cargo.toml <<'TOML'
  [package]
  name = "standalone"
  version = "0.1.0"
  edition = "2024"

  [dependencies]
  serde = { version = "1.0.229", features = ["derive"] }
  serde_json = "1.0.152"
  TOML
    cat > src/main.rs <<'RS'
  //! Prints how this program was built, as JSON.

  use serde::Serialize;

  #[derive(Serialize)]
  struct Build {
      arch: &'static str,
      env: &'static str,
      linking: &'static str,
  }

  fn main() {
      let env = if cfg!(target_env = "musl") { "musl" } else { "gnu" };
      let linking = if cfg!(target_feature = "crt-static") {
          "static"
      } else {
          "dynamic"
      };
      let build = Build {
          arch: std::env::consts::ARCH,
          env,
          linking,
      };
      println!("{}", serde_json::to_string(&build).unwrap());
  }
  RS
  fi
checks:
  - name: "A plain `cargo run` says `static` and `gnu`"
    run: |
      cd /home/learner/lab/standalone || exit 0
      out=$(cargo run -q --offline 2>/var/tmp/standalone.err) || { echo "cargo run fails: $(grep -m 1 -E '^error' /var/tmp/standalone.err)"; exit 0; }
      printf '%s\n' "$out" | sed "s/$(uname -m)/ARCH/"
    expect: '{"arch":"ARCH","env":"gnu","linking":"static"}'
    timeout: 240
  - name: "`ldd` says the binary that a plain `cargo build` makes is statically linked"
    run: |
      cd /home/learner/lab/standalone || exit 0
      exe=$(cargo build -q --offline --message-format=json 2>/var/tmp/standalone.err | grep -o '"executable":"[^"]*"' | tail -n 1 | sed 's/^"executable":"//; s/"$//')
      [ -n "$exe" ] || { echo "cargo build makes no binary: $(grep -m 1 -E '^error' /var/tmp/standalone.err)"; exit 0; }
      ldd "$exe" 2>&1 | sed 's/^[[:space:]]*//' | head -n 1
    expect: "statically linked"
    timeout: 240
  - name: "`.cargo/config.toml` names no architecture"
    run: |
      cd /home/learner/lab/standalone || exit 0
      [ -f .cargo/config.toml ] || { echo "there's no .cargo/config.toml"; exit 0; }
      grep -c -E 'aarch64|x86_64|i686|riscv|arm' .cargo/config.toml
    expect: "0"
  - name: "The musl build still works, and says `musl`"
    run: |
      cd /home/learner/lab/standalone || exit 0
      out=$(cargo run -q --offline --target $(uname -m)-unknown-linux-musl 2>/var/tmp/standalone.err) || { echo "cargo run fails: $(grep -m 1 -E '^error' /var/tmp/standalone.err)"; exit 0; }
      printf '%s\n' "$out" | sed "s/$(uname -m)/ARCH/"
    expect: '{"arch":"ARCH","env":"musl","linking":"static"}'
    timeout: 240
solution: |
  cd /home/learner/lab/standalone
  mkdir -p .cargo
  cat > .cargo/config.toml <<'TOML'
  [build]
  target = "host-tuple"

  [target.'cfg(all(target_os = "linux", target_env = "gnu"))']
  rustflags = ["-C", "target-feature=+crt-static"]
  TOML
  cargo run -q
  ldd target/$(uname -m)-unknown-linux-gnu/debug/standalone
```
