---
id: wasm-with-wasi
title: "Wasm with WASI"
summary: "WebAssembly is a portable instruction set that a runtime compiles to the machine it's on, and WASI gives a WebAssembly program the operating system's services, a file system, clocks, randomness and arguments, through interfaces that the runtime grants one by one. This lesson compiles a Rust program for `wasm32-wasip2`, runs the component with wasmtime, passes it arguments and variables, gives it a directory and watches what it can't reach without one, sees what `std` can't do there, limits its time and memory, precompiles it, and runs it through Cargo with a `runner`."
minutes: 60
objectives:
  - "Build a Rust program for `wasm32-wasip2`, and say what a WebAssembly component is and what WASI provides"
  - "Run a component with `wasmtime`, and pass it arguments and environment variables"
  - "Grant a component a directory with `--dir`, map it to another path inside, and explain the error when it reads outside what it was given"
  - "Say which parts of `std` work on WASI, and which return errors, such as threads and listening sockets"
  - "Stop a component that runs too long or grows too much with wasmtime's `-W` options, and precompile one with `wasmtime compile`"
  - "Run and test a `wasm32-wasip2` build through Cargo with a `runner` in `.cargo/config.toml`"
sources:
  - title: "The rustc book: wasm32-wasip2"
    url: https://doc.rust-lang.org/rustc/platform-support/wasm32-wasip2.html
  - title: "The rustc book: wasm32-wasip1"
    url: https://doc.rust-lang.org/rustc/platform-support/wasm32-wasip1.html
  - title: "Wasmtime: Introduction"
    url: https://docs.wasmtime.dev/
  - title: "Wasmtime: Using the wasmtime CLI"
    url: https://docs.wasmtime.dev/cli.html
  - title: "Wasmtime: CLI Options for wasmtime"
    url: https://docs.wasmtime.dev/cli-options.html
  - title: "Wasmtime: Security"
    url: https://docs.wasmtime.dev/security.html
  - title: "The WebAssembly Component Model: Why the Component Model?"
    url: https://component-model.bytecodealliance.org/design/why-component-model.html
  - title: "The WebAssembly Component Model: Rust"
    url: https://component-model.bytecodealliance.org/language-support/building-a-simple-component/rust.html
  - title: "WASI.dev"
    url: https://wasi.dev/
  - title: "The Cargo Book: Configuration"
    url: https://doc.rust-lang.org/cargo/reference/config.html
resources:
  - title: "wasm-tools"
    url: https://github.com/bytecodealliance/wasm-tools
    kind: tool
    note: "Prints a component's WIT interfaces with `wasm-tools component wit`, validates and dumps modules, and turns a core module into a component."
  - title: "WIT reference"
    url: https://component-model.bytecodealliance.org/design/wit.html
    kind: reference
    note: "The interface language that WASI's interfaces are written in, and that your own components can export and import."
  - title: "WebAssembly specification"
    url: https://webassembly.github.io/spec/core/
    kind: spec
    note: "The core instruction set, the binary format with the magic number and version at the start of every `.wasm` file, and how a module is validated."
---
## A program for a machine that doesn't exist

WebAssembly is an instruction set, like `aarch64` or `x86_64`, but for no real processor. A runtime such as `wasmtime` compiles it to the instructions of the machine it's on, and runs it. Lesson 1 built one for `wasm32-wasip2` and ran it with `wasmtime`. This lesson looks at what that program can and can't do there.

A WebAssembly program can't do anything outside itself on its own: it has no system calls. The Wasmtime security page: "All interaction with the outside world is done through imports and exports. There is no raw access to system calls or other forms of I/O; the only thing a WebAssembly instance can do is what is available through interfaces it has been explicitly linked with." WASI, the WebAssembly System Interface, is a set of those interfaces: arguments and environment variables, files, clocks, random numbers, standard input and output, and sockets. The runtime provides them, and decides how much of each the program gets. WASI.dev: "WASI applications run in a capability-based sandbox: a Wasm module or component starts with no ambient authority and can only do what the host explicitly grants."

That's the difference from a native program, which can open any file its user can. A WebAssembly program sees the files it's handed, and nothing else.

## Four WASI targets

```console runnable
$ rustup target list --installed | grep wasm
wasm32-wasip2
$ rustc --print target-list | grep wasi
wasm32-wasip1
wasm32-wasip1-threads
wasm32-wasip2
wasm32-wasip3
$ rustc --print cfg --target wasm32-wasip2 | grep -E 'arch|os|env|family|width|panic'
panic="abort"
target_arch="wasm32"
target_env="p2"
target_family="wasm"
target_os="wasi"
target_pointer_width="32"
```

- `wasm32-wasip2` is installed in the sandbox, and it's the one this lesson uses.
- There are four WASI targets in the list. WASI.dev: "To date, WASI has seen three milestone releases: 0.1, 0.2, and 0.3." `wasip1` is the first, built on plain functions with numbers for arguments. `wasip1-threads` is the same with threads. `wasip2` is built on the component model, below. `wasip3` adds `async` to it.
- The `cfg` values are the ones lesson 1 compared with the host's. `target_os` is `wasi` and `target_env` is `p2`, so code for this target only is `#[cfg(all(target_os = "wasi", target_env = "p2"))]`, as the rustc book recommends. Pointers are 32 bits, which is what `wasm32` means, and `panic` is `abort`.

## A component

`~/lab/peek` is a program that prints what it can see: its arguments, the names of its environment variables, its current directory, and the files named in its arguments.

```console runnable
$ cargo new peek
    Creating binary (application) `peek` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
//! Prints what a program can see of the machine it runs on: its arguments, its environment
//! variables, and the files named in its arguments.

use std::{env, fs};

fn describe(path: &str) -> String {
    match fs::read_to_string(path) {
        Ok(text) => format!("{path}: {} lines", text.lines().count()),
        Err(e) => format!("{path}: {e}"),
    }
}

fn main() {
    let args: Vec<String> = env::args().collect();
    println!("args: {args:?}");
    let names: Vec<String> = env::vars().map(|(name, _)| name).collect();
    println!("vars: {names:?}");
    println!("cwd: {:?}", env::current_dir());
    for path in &args[1..] {
        println!("{}", describe(path));
    }
}
$ cargo build --target wasm32-wasip2
   Compiling peek v0.1.0 (/home/learner/lab/peek)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
$ ls -l target/wasm32-wasip2/debug/peek.wasm
-rw-r--r-- 2 learner learner 3317261 Oct 16 02:21 target/wasm32-wasip2/debug/peek.wasm
$ file target/wasm32-wasip2/debug/peek.wasm
target/wasm32-wasip2/debug/peek.wasm: WebAssembly (wasm) binary module version 0x1000d
$ head -c 8 target/wasm32-wasip2/debug/peek.wasm | od -An -c
  \0   a   s   m  \r  \0 001  \0
$ printf '\000asm\001\000\000\000' > /var/tmp/empty.wasm; od -An -c /var/tmp/empty.wasm; file /var/tmp/empty.wasm
  \0   a   s   m 001  \0  \0  \0
/var/tmp/empty.wasm: WebAssembly (wasm) binary module version 0x1 (MVP)
$ wasmtime run /var/tmp/empty.wasm; echo status $?
status 0
```

- `describe` reads a file and says how many lines it has, or what went wrong. It returns a `String`, so the tests at the end of the lesson can check it.
- `main` collects the arguments, and the names of the environment variables without their values. `env::current_dir()` returns a `Result`, so `{:?}` prints `Ok` or `Err`. `&args[1..]` is every argument after the program's name.
- `cargo build --target wasm32-wasip2` builds it as any program, into `target/wasm32-wasip2/debug/peek.wasm`, 3.3 MB with the debug information.
- `file` says `binary module version 0x1000d`. `od -c` shows the first eight bytes as characters. Every WebAssembly file starts with the same four, `\0asm`. The next four are two 16-bit numbers, least significant byte first: `\r` is byte 13, `0x0d`, the version, and `001` is a 1, the layer, which marks a component.
- The `printf` writes eight bytes with the version 1 and the layer 0: a core module, with nothing in it. `file` calls it version 1, `MVP`, the first WebAssembly. Eight bytes is a complete module, and `wasmtime` runs it: it has nothing in it to call, and the status is 0.

A core module is what WebAssembly started as: functions, a block of memory, and imports and exports that take and return only numbers. A string is two of them, where it starts in memory and how long it is. A component wraps core modules with richer types: strings, lists, records, results. The component model's documentation: "Conceptually, a component is a WebAssembly binary (which may or may not contain modules) that is restricted to interact only through the modules’ imported and exported functions." WASI 0.2 is defined as a set of component interfaces, so `wasm32-wasip2` builds a component. The rustc book: "Runtimes also are required to support components since this target outputs a component as opposed to a core wasm module."

## Arguments and variables

```console runnable
$ wasmtime --version
wasmtime 49.0.2 (3c8a3e79a 2026-10-02)
$ wasmtime target/wasm32-wasip2/debug/peek.wasm one two
args: ["peek.wasm", "one", "two"]
vars: []
cwd: Ok("/")
one: No such file or directory (os error 44)
two: No such file or directory (os error 44)
$ wasmtime run --env HOME --env GREETING=hi target/wasm32-wasip2/debug/peek.wasm
args: ["peek.wasm"]
vars: ["HOME", "GREETING"]
cwd: Ok("/")
$ env -i GREETING=hi PATH="$PATH" wasmtime run -S inherit-env target/wasm32-wasip2/debug/peek.wasm
args: ["peek.wasm"]
vars: ["GREETING", "PATH"]
cwd: Ok("/")
```

- `wasmtime FILE ARGS` is short for `wasmtime run FILE ARGS`. The Wasmtime book on what it runs: "For core WebAssembly modules this means that the function exported as an empty string, or the _start export, is invoked. For WebAssembly components this means that the wasi:cli/run interface is executed." Rust's `main` is behind that interface.
- The arguments arrive, with the file's name first, `peek.wasm`, not the path that was typed.
- `vars: []`: the program got no environment variables, not even `HOME` or `PATH`. Nothing passes unless it's given.
- `cwd: Ok("/")`: the current directory is `/`, but that's a name only. The program can't read a file, `one` or `two` or any other.
- The error is `os error 44`. WASI numbers its errors its own way: no such file is 44 here, and 2 on Linux.
- `--env HOME` passes `HOME` with the value it has in the shell that ran `wasmtime`. `--env GREETING=hi` sets a variable that the shell doesn't have.
- `-S inherit-env` passes all of them. `-S` options are WASI's, and `wasmtime run -S help` lists them. `env -i` ran `wasmtime` with no environment but the two variables after it, so the list is short: in your terminal, it's every exported variable.

## Directories

```console runnable
$ wasmtime run target/wasm32-wasip2/debug/peek.wasm Cargo.toml
args: ["peek.wasm", "Cargo.toml"]
vars: []
cwd: Ok("/")
Cargo.toml: No such file or directory (os error 44)
$ wasmtime run --dir . target/wasm32-wasip2/debug/peek.wasm Cargo.toml src/main.rs
args: ["peek.wasm", "Cargo.toml", "src/main.rs"]
vars: []
cwd: Ok("/")
Cargo.toml: 6 lines
src/main.rs: 22 lines
$ wasmtime run target/wasm32-wasip2/debug/peek.wasm --dir . Cargo.toml
args: ["peek.wasm", "--dir", ".", "Cargo.toml"]
vars: []
cwd: Ok("/")
--dir: No such file or directory (os error 44)
.: No such file or directory (os error 44)
Cargo.toml: No such file or directory (os error 44)
$ wasmtime run --dir . target/wasm32-wasip2/debug/peek.wasm ../units/Cargo.toml /home/learner/lab/peek/Cargo.toml /etc/hostname
args: ["peek.wasm", "../units/Cargo.toml", "/home/learner/lab/peek/Cargo.toml", "/etc/hostname"]
vars: []
cwd: Ok("/")
../units/Cargo.toml: Operation not permitted (os error 63)
/home/learner/lab/peek/Cargo.toml: No such file or directory (os error 44)
/etc/hostname: No such file or directory (os error 44)
$ wasmtime run --dir src::/code target/wasm32-wasip2/debug/peek.wasm /code/main.rs main.rs Cargo.toml
args: ["peek.wasm", "/code/main.rs", "main.rs", "Cargo.toml"]
vars: []
cwd: Ok("/")
/code/main.rs: 22 lines
main.rs: No such file or directory (os error 44)
Cargo.toml: No such file or directory (os error 44)
$ wasmtime run --dir src::/code --dir .::/work target/wasm32-wasip2/debug/peek.wasm /code/main.rs /work/Cargo.toml
args: ["peek.wasm", "/code/main.rs", "/work/Cargo.toml"]
vars: []
cwd: Ok("/")
/code/main.rs: 22 lines
/work/Cargo.toml: 6 lines
```

- `Cargo.toml` is in the current directory, and the program can't read it. A shell's current directory means nothing to the program: it has no files until it's given some.
- `--dir .` gives it the current directory. `Cargo.toml` and `src/main.rs` are read, and the program can write there too. A relative path is looked up in the directory given as `.`. `cwd` still says `/`.
- `--dir .` after the file name went to the program, as three arguments, and it tried to read them as files. The Wasmtime book: "Note that flags for Wasmtime must be passed before the WebAssembly file, not afterwards."
- `../units/Cargo.toml` is a real file, next door. The path climbs out of the directory the program was given, and WASI refuses: `Operation not permitted`, error 63. The program can't reach a file outside, by `..` or otherwise.
- `/home/learner/lab/peek/Cargo.toml` is the same file as `Cargo.toml`, by its full path. Not found: inside, there's no `/home`. The only names the program has are the ones it was given.
- `--dir src::/code` gives the host's `src` to the program as `/code`: `HOST::GUEST`, the host's path on the left and the program's on the right. `/code/main.rs` is read. `main.rs` isn't, since no directory was given as `.`, and neither is `Cargo.toml`, which isn't in `src`.
- `--dir` can be given more than once. `/code` and `/work` are two directories from the host, by the names the program knows them by.

The program never learns where its files are on the host. Moving it to another machine, or another directory, changes the `--dir` and nothing in the program.

## What std can do

`std` works on `wasm32-wasip2`: the rustc book says the target supports it fully. Each part of `std` that needs the operating system asks WASI instead, and what WASI doesn't have, or the runtime doesn't grant, comes back as an error. `examples/system.rs` tries some of them:

```console runnable
$ cat examples/system.rs
//! Tries the parts of `std` that need the operating system, and prints what each one returns.

use std::collections::HashMap;
use std::io::Read;
use std::net::TcpListener;
use std::process::Command;
use std::time::{SystemTime, UNIX_EPOCH};
use std::{fs, io, thread};

fn main() {
    let since = SystemTime::now().duration_since(UNIX_EPOCH);
    println!("clock: {:?}", since.map(|d| d.as_secs() > 1_700_000_000));
    let mut seen = HashMap::new();
    seen.insert("wasi", 2);
    println!("hashmap: {seen:?}");
    let mut input = String::new();
    let read = io::stdin().read_to_string(&mut input);
    println!("stdin: {:?}", read.map(|_| input.trim().to_string()));
    println!("write: {:?}", fs::write("note.txt", "written from wasm\n"));
    let handle = thread::Builder::new().spawn(|| 2 + 2);
    println!("thread: {:?}", handle.map(|h| h.join().unwrap()));
    println!(
        "command: {:?}",
        Command::new("ls").output().map(|o| o.status)
    );
    let listener = TcpListener::bind("127.0.0.1:7878");
    println!("listen: {:?}", listener.map(|l| l.local_addr().unwrap()));
}
$ cargo build -q --target wasm32-wasip2 --example system
$ echo hello | wasmtime run target/wasm32-wasip2/debug/examples/system.wasm
clock: Ok(true)
hashmap: {"wasi": 2}
stdin: Ok("hello")
write: Err(Os { code: 44, kind: NotFound, message: "No such file or directory" })
thread: Err(Os { code: 58, kind: Unsupported, message: "Not supported" })
command: Err(Error { kind: Unsupported, message: "operation not supported on this platform" })
listen: Err(Os { code: 2, kind: PermissionDenied, message: "Permission denied" })
$ echo hello | wasmtime run --dir . target/wasm32-wasip2/debug/examples/system.wasm; cat note.txt
clock: Ok(true)
hashmap: {"wasi": 2}
stdin: Ok("hello")
write: Ok(())
thread: Err(Os { code: 58, kind: Unsupported, message: "Not supported" })
command: Err(Error { kind: Unsupported, message: "operation not supported on this platform" })
listen: Err(Os { code: 2, kind: PermissionDenied, message: "Permission denied" })
written from wasm
$ wasmtime run --dir . -S inherit-network target/wasm32-wasip2/debug/examples/system.wasm < /dev/null
clock: Ok(true)
hashmap: {"wasi": 2}
stdin: Ok("")
write: Ok(())
thread: Err(Os { code: 58, kind: Unsupported, message: "Not supported" })
command: Err(Error { kind: Unsupported, message: "operation not supported on this platform" })
listen: Ok(127.0.0.1:7878)
```

- `cargo build --example system` builds only the example. It's in `examples/`, so Cargo finds it with no change to `Cargo.toml`.
- `clock`: the time since 1970 is more than 1.7 billion seconds, so the program sees the real time. Clocks are one of WASI's interfaces, and `wasmtime` gives them by default.
- `hashmap`: a `HashMap` works. It starts its hasher from random keys, like the previous lesson said, and on WASI they come from WASI's random-number interface.
- `stdin`: standard input, output and error are the terminal's, or the pipe's, by default. `echo hello |` fed the program a line, and `< /dev/null` an empty one.
- `write`: `fs::write("note.txt", …)` fails with no directory to write in, and works with `--dir .`. `cat note.txt` on the host shows what the program wrote.
- `thread`: spawning a thread returns an `Unsupported` error, 58. The rustc book, about `wasip1`, which is the same here: "For example spawning a thread will always return an error (see the wasm32-wasip1-threads target for example)."
- `command`: running another program is `Unsupported` too, and without an `os error` number: WASI has no way to start a process, so `std` doesn't ask.
- `listen`: opening a socket is refused, `Permission denied`, which is 2 in WASI's numbering. `-S inherit-network` gives the program the host's network, and the same call listens on `127.0.0.1:7878`.

Every one of these is a `Result`, so a program written for any target already handles them: they're the errors a native program gets when a file is missing or a port is taken.

## Exit status and panics

```console runnable
$ cat examples/status.rs
//! Ends with the exit code in its argument, or panics when the argument is `panic`.

use std::{env, process};

fn main() {
    match env::args().nth(1).as_deref() {
        Some("panic") => {
            let empty: Vec<u8> = Vec::new();
            println!("{}", empty[3]);
        }
        Some(code) => process::exit(code.parse().unwrap()),
        None => println!("give an exit code, or panic"),
    }
}
$ cargo build -q --target wasm32-wasip2 --example status
$ wasmtime target/wasm32-wasip2/debug/examples/status.wasm 0; echo status $?
status 0
$ wasmtime target/wasm32-wasip2/debug/examples/status.wasm 3; echo status $?
status 1
$ wasmtime target/wasm32-wasip2/debug/examples/status.wasm panic; echo status $?

thread 'main' (1) panicked at examples/status.rs:9:33:
index out of bounds: the len is 0 but the index is 3
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
Error: failed to run main module `target/wasm32-wasip2/debug/examples/status.wasm`

Caused by:
    0: failed to invoke `run` function
    1: error while executing at wasm backtrace:
    0:   0x7b74 - status-f9217522b85b8041.wasm!abort
          …
   14:   0x277d - status-f9217522b85b8041.wasm!status[a6628e7bfbb2ed6e]::main
          …
note: using the `WASMTIME_BACKTRACE_DETAILS=1` environment variable may show more debugging information
    2: wasm trap: wasm `unreachable` instruction executed

status 134
```

- `process::exit(0)` gives the status 0.
- `process::exit(3)` gives 1. WASI 0.2's exit says only whether the program succeeded, not with which number, so every failure is 1. A script that tells exit codes apart can't, under `wasmtime`.
- The panic prints its message, as it does natively. `panic` is `abort` on this target, and an abort in WebAssembly is the `unreachable` instruction, which stops the program with a trap: an error that the runtime catches. `wasmtime` prints where it happened, the WebAssembly backtrace, cut down here to the first frame and the program's `main`, with `…` for the frames in between. The status is 134, the one a native program that aborts gets from the shell: 128 plus 6, the number of `SIGABRT`.

## Limits

A runtime can stop a program that runs too long or takes too much memory, which an operating system only does from outside. `spin` counts forever, and `grow` takes another mebibyte forever:

```console runnable
$ cat examples/spin.rs
//! Counts forever.

fn main() {
    let mut n: u64 = 0;
    loop {
        n = n.wrapping_add(1);
        if n == 0 {
            println!("wrapped");
        }
    }
}
$ cat examples/grow.rs
//! Takes another mebibyte of memory, forever.

fn main() {
    let mut blocks: Vec<Vec<u8>> = Vec::new();
    loop {
        blocks.push(vec![1; 1 << 20]);
        if blocks.len() % 16 == 0 {
            println!("{} MiB", blocks.len());
        }
    }
}
$ cargo build -q --target wasm32-wasip2 --examples
$ wasmtime run -W timeout=2s target/wasm32-wasip2/debug/examples/spin.wasm; echo status $?
Error: failed to run main module `target/wasm32-wasip2/debug/examples/spin.wasm`

Caused by:
    0: failed to invoke `run` function
    1: error while executing at wasm backtrace:
    0:    0xda0 - spin-c6bd1825df3be391.wasm!spin[ea33e49f2e54bc8a]::main
          …
note: using the `WASMTIME_BACKTRACE_DETAILS=1` environment variable may show more debugging information
    2: wasm trap: interrupt

status 134
$ wasmtime run -W fuel=5000000 target/wasm32-wasip2/debug/examples/spin.wasm; echo status $?
Error: failed to run main module `target/wasm32-wasip2/debug/examples/spin.wasm`

Caused by:
    0: failed to invoke `run` function
    1: error while executing at wasm backtrace:
    0:    0xda0 - spin-c6bd1825df3be391.wasm!spin[ea33e49f2e54bc8a]::main
          …
note: using the `WASMTIME_BACKTRACE_DETAILS=1` environment variable may show more debugging information
    2: wasm trap: all fuel consumed by WebAssembly

status 134
$ wasmtime run -W max-memory-size=67108864 target/wasm32-wasip2/debug/examples/grow.wasm; echo status $?
16 MiB
32 MiB
48 MiB
memory allocation of 1048576 bytes failed
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
Error: failed to run main module `target/wasm32-wasip2/debug/examples/grow.wasm`

Caused by:
    0: failed to invoke `run` function
    1: error while executing at wasm backtrace:
    0:   0x65f3 - grow-7b5ef7a7d23f143d.wasm!abort
          …
   12:   0x16c3 - grow-7b5ef7a7d23f143d.wasm!grow[92384bdaa6baeda4]::main
          …
note: using the `WASMTIME_BACKTRACE_DETAILS=1` environment variable may show more debugging information
    2: wasm trap: wasm `unreachable` instruction executed

status 134
```

- `-W` options are WebAssembly's, and `wasmtime run -W help` lists them.
- `-W timeout=2s` stopped `spin` after two seconds, with the trap `interrupt`.
- `-W fuel=5000000` gave it five million units of fuel, which every instruction uses up, and stopped it when they ran out. A timeout depends on how fast the machine is, and fuel doesn't: the program stops at the same place every time.
- `-W max-memory-size=67108864` lets the program's memory grow to 64 MiB. `grow` got to 48 MiB, then asked for more, and the runtime said no. `memory allocation of 1048576 bytes failed` is Rust's message when its allocator gets nothing, and it aborts. It didn't reach 64, since the `Vec` of blocks and the program's own data and stack are in the same memory.

A WebAssembly program's memory is one block of bytes that only it uses. The Wasmtime security page: "Pointers, in source languages which have them, are compiled to offsets into linear memory, so implementations details such as virtual addresses are hidden from applications. And all accesses within linear memory are checked to ensure they stay in bounds." With 32-bit pointers, it can't be bigger than 4 GiB, and without a `-W` limit that's where `grow` would stop.

## Compiling ahead of time

`wasmtime` compiles a component to machine code every time it runs it. `wasmtime compile` does it once:

```console runnable
$ cargo build -q --release --target wasm32-wasip2
$ ls -l target/wasm32-wasip2/release/peek.wasm
-rw-r--r-- 2 learner learner 133155 Oct 16 02:21 target/wasm32-wasip2/release/peek.wasm
$ wasmtime compile target/wasm32-wasip2/release/peek.wasm -o peek.cwasm
$ ls -l peek.cwasm; file peek.cwasm
-rw-r--r-- 1 learner learner 555624 Oct 16 02:21 peek.cwasm
peek.cwasm: ELF 64-bit LSB relocatable, ARM aarch64, version 1, not stripped
$ wasmtime run peek.cwasm one
Error: running a precompiled module requires the `--allow-precompiled` flag
$ wasmtime run --allow-precompiled peek.cwasm one
args: ["peek.cwasm", "one"]
vars: []
cwd: Ok("/")
one: No such file or directory (os error 44)
```

- The release build is 133 KB, against 3.3 MB for the debug build with its debug information.
- `wasmtime compile` wrote `peek.cwasm`, compiled WebAssembly. `file` says it's an ELF object for `aarch64`, which is this machine's machine code, and `x86-64` on an x86-64 machine. The Wasmtime book: "AOT-compiled modules can be run from hosts that are compatible with the target environment of the AOT-completed module."
- `wasmtime run` refuses it, unless `--allow-precompiled` says to run it. A `.wasm` is checked before it's compiled, so `wasmtime` can run one from anywhere. A `.cwasm` is machine code, which `wasmtime` runs as it is, so run only the ones you compiled.
- With the option, it runs as before, with `peek.cwasm` as its name.

Precompiling is for a server that starts the same program many times, or a small machine that shouldn't spend time compiling. The `.wasm` is what you ship to every machine.

## Running and testing through Cargo

Lesson 1 gave Cargo a runner, `wasmtime`, so `cargo run` could run a `.wasm`. `cargo test` uses it too. `peek` gets three tests:

```console runnable
$ cat src/main.rs
//! Prints what a program can see of the machine it runs on: its arguments, its environment
//! variables, and the files named in its arguments.

use std::{env, fs};

fn describe(path: &str) -> String {
    match fs::read_to_string(path) {
        Ok(text) => format!("{path}: {} lines", text.lines().count()),
        Err(e) => format!("{path}: {e}"),
    }
}

fn main() {
    let args: Vec<String> = env::args().collect();
    println!("args: {args:?}");
    let names: Vec<String> = env::vars().map(|(name, _)| name).collect();
    println!("vars: {names:?}");
    println!("cwd: {:?}", env::current_dir());
    for path in &args[1..] {
        println!("{}", describe(path));
    }
}

#[cfg(test)]
mod tests {
    use super::describe;

    #[test]
    fn reads_the_manifest() {
        assert_eq!(describe("Cargo.toml"), "Cargo.toml: 6 lines");
    }

    #[test]
    fn says_what_is_missing() {
        assert!(describe("missing.txt").starts_with("missing.txt: No such file"));
    }

    #[test]
    fn runs_on_wasi() {
        assert!(cfg!(target_os = "wasi"));
    }
}
$ cargo test -q --target wasm32-wasip2
error: test failed, to rerun pass `--bin peek`

Caused by:
  could not execute process `/home/learner/lab/peek/target/wasm32-wasip2/debug/deps/peek-799a5cb856b7ccf5.wasm --quiet` (never executed)

Caused by:
  Permission denied (os error 13)
$ cat .cargo/config.toml
[build]
target = "wasm32-wasip2"

[target.wasm32-wasip2]
runner = "wasmtime run"
$ cargo test -q

running 3 tests
Error: failed to run main module `/home/learner/lab/peek/target/wasm32-wasip2/debug/deps/peek-799a5cb856b7ccf5.wasm`

Caused by:
    0: failed to invoke `run` function
    1: error while executing at wasm backtrace:
    0:  0x4964d - peek-799a5cb856b7ccf5.wasm!abort
          …
   13:   0x2fc3 - peek-799a5cb856b7ccf5.wasm!peek[ae8f431553e7dde6]::tests::reads_the_manifest
          …
note: using the `WASMTIME_BACKTRACE_DETAILS=1` environment variable may show more debugging information
    2: wasm trap: wasm `unreachable` instruction executed

error: test failed, to rerun pass `--bin peek`

Caused by:
  process didn't exit successfully: `wasmtime run /home/learner/lab/peek/target/wasm32-wasip2/debug/deps/peek-799a5cb856b7ccf5.wasm --quiet` (exit status: 134)
$ cargo test -q -- --nocapture

running 3 tests

thread 'main' (1) panicked at src/main.rs:30:9:
assertion `left == right` failed
  left: "Cargo.toml: No such file or directory (os error 44)"
 right: "Cargo.toml: 6 lines"
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
Error: failed to run main module `/home/learner/lab/peek/target/wasm32-wasip2/debug/deps/peek-799a5cb856b7ccf5.wasm`

Caused by:
    0: failed to invoke `run` function
    1: error while executing at wasm backtrace:
    0:  0x4964d - peek-799a5cb856b7ccf5.wasm!abort
          …
   13:   0x2fc3 - peek-799a5cb856b7ccf5.wasm!peek[ae8f431553e7dde6]::tests::reads_the_manifest
          …
note: using the `WASMTIME_BACKTRACE_DETAILS=1` environment variable may show more debugging information
    2: wasm trap: wasm `unreachable` instruction executed

error: test failed, to rerun pass `--bin peek`

Caused by:
  process didn't exit successfully: `wasmtime run /home/learner/lab/peek/target/wasm32-wasip2/debug/deps/peek-799a5cb856b7ccf5.wasm --nocapture --quiet` (exit status: 134)
$ cat .cargo/config.toml
[build]
target = "wasm32-wasip2"

[target.wasm32-wasip2]
runner = "wasmtime run --dir ."
$ cargo test
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running unittests src/main.rs (target/wasm32-wasip2/debug/deps/peek-799a5cb856b7ccf5.wasm)

running 3 tests
test tests::reads_the_manifest ... ok
test tests::runs_on_wasi ... ok
test tests::says_what_is_missing ... ok

test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

$ cargo run -q -- Cargo.toml
args: ["peek.wasm", "Cargo.toml"]
vars: []
cwd: Ok("/")
Cargo.toml: 6 lines
```

- `reads_the_manifest` reads `Cargo.toml`, which has six lines. `says_what_is_missing` reads a file that isn't there. `runs_on_wasi` checks with `cfg!` that the tests were built for WASI, which fails on the host.
- With no runner, `cargo test --target wasm32-wasip2` builds the tests and tries to run the `.wasm` file itself: `Permission denied`, as lesson 1's `cargo run` did.
- `.cargo/config.toml` sets two things. `build.target`, in the Cargo book: "The default target platform triples to compile to." So `cargo test` and `cargo run` build for `wasm32-wasip2` with no `--target`. And the runner is `wasmtime run`.
- `cargo test -q` ran, said `running 3 tests`, and stopped with a trap, status 134. The backtrace shows the test that failed: `tests::reads_the_manifest`. A failing test panics, and a panic aborts, so the first failure ends every test after it, with no summary.
- The panic's message is missing: the test harness collects each test's output to print it after the test, and the abort lost it. `-- --nocapture` passes `--nocapture` to the harness, which then lets the output through: the test read `No such file or directory` where it expected `6 lines`. It panicked on thread `main`: with no threads, the harness runs the tests one at a time on the main one.
- The runner had no `--dir`, so the tests had no files. `runner = "wasmtime run --dir ."` gives them the current directory. Cargo runs tests in the package's directory, so that's the one with `Cargo.toml`, and the three pass.
- `cargo run -q -- Cargo.toml` uses the same runner, with the same directory.

A crate that's meant to work on WASI can keep this config in `.cargo/config.toml`, so `cargo test` checks the build that ships.

## Check yourself

```quiz
id: dir-escape
question: "`wasmtime run --dir . peek.wasm ../units/Cargo.toml` fails with `Operation not permitted`, though the file is there and you can read it. Why?"
options:
  - text: "The program was given the current directory and nothing else, and WASI refuses a path that climbs out of it, whatever your own permissions are"
    correct: true
  - text: "`..` isn't supported on WASI, so the path has to be written without it"
    why: "`..` inside the granted directory is fine. What's refused is leaving it, by `..` or by a full path like `/home/learner/lab/units/Cargo.toml`, which isn't found at all."
  - text: "`wasmtime` runs the program as another user, who can't read `~/lab/units`"
    why: "`wasmtime` runs as you, and could read the file. The program only gets what `--dir` hands it, and `../units` isn't in it."
explain: "WASI.dev: a component starts with no ambient authority and can only do what the host explicitly grants. `--dir ../units` or `--dir ..` would grant it."
```

```quiz
id: flags-after-file
question: "`wasmtime peek.wasm --dir . Cargo.toml` says `Cargo.toml: No such file or directory`. What went wrong?"
options:
  - text: "Everything after the `.wasm` goes to the program as arguments, so `wasmtime` got no `--dir`, and the program got `--dir`, `.` and `Cargo.toml` as three files to read"
    correct: true
  - text: "`--dir .` needs a mapping, like `--dir .::/work`"
    why: "`--dir .` on its own works, when it comes before the file: the program read `Cargo.toml` that way."
  - text: "The program has to be run with `wasmtime run`, not `wasmtime`, for options to work"
    why: "`wasmtime FILE` is short for `wasmtime run FILE`. Both take options before the file and arguments after it."
explain: "`wasmtime run --dir . peek.wasm Cargo.toml`: options for `wasmtime`, then the file, then the program's arguments."
```

```quiz
id: exit-three
question: "A program built for `wasm32-wasip2` calls `process::exit(3)`. Under `wasmtime`, the shell's `$?` is 1. Why?"
options:
  - text: "WASI 0.2's exit says only whether the program succeeded, so every failure arrives as 1"
    correct: true
  - text: "`process::exit` doesn't work on WASI, and the 1 is from an error"
    why: "It works: `process::exit(0)` gave 0. Only the number is lost, not the success or failure."
  - text: "`wasmtime` adds 128 to the code and the shell keeps the last bit"
    why: "128 plus a signal's number is how a trap is reported, 134 for an abort. An exit isn't a trap."
explain: "A script that needs to tell failures apart can't use the exit status under WASI 0.2. It can read what the program printed instead."
```

```quiz
id: test-abort
question: "With `runner = \"wasmtime run\"`, `cargo test` prints `running 3 tests`, then a trap with status 134, with no panic message and no summary. What happened?"
options:
  - text: "A test panicked. The target aborts on panic, so the first failure ended the whole test program, and the message the harness had collected for that test was lost with it"
    correct: true
  - text: "`wasmtime` can't run tests, only programs with a `main`"
    why: "A test program has a `main`, which the harness writes. With `--dir .` the same three tests passed under `wasmtime`."
  - text: "The tests ran in threads, which WASI doesn't have"
    why: "With no threads, the harness ran them one at a time on the main thread: the panic was on thread `main`."
explain: "The backtrace still names the test, `tests::reads_the_manifest`, and `cargo test -- --nocapture` shows its message."
```

```quiz
id: fuel-or-timeout
question: "A test suite runs untrusted plugins with `wasmtime`, and must give the same result on a fast laptop and a loaded CI machine. Which limit stops a plugin that never ends?"
options:
  - text: "`-W fuel=N`: fuel is used up by the instructions the program runs, so it stops at the same point on any machine"
    correct: true
  - text: "`-W timeout=2s`: two seconds is long enough for any plugin"
    why: "On a slow or busy machine a plugin that's fine on your laptop can take longer, and fail only there. A timeout measures the machine as well as the plugin."
  - text: "`-W max-memory-size=N`: a loop that never ends runs out of memory sooner or later"
    why: "`spin` used no more memory as it ran. A memory limit stops a program that grows, not one that loops."
explain: "A timeout is still the right limit when what matters is wall-clock time, as for a server answering requests."
```

```quiz
id: cwasm-flag
question: "Why does `wasmtime run` refuse a `.cwasm` file unless you pass `--allow-precompiled`?"
options:
  - text: "A `.cwasm` is machine code that `wasmtime` runs as it is, without the checks it makes on a `.wasm`, so it's only safe for files you compiled yourself"
    correct: true
  - text: "A `.cwasm` is slower than the `.wasm` it came from, so `wasmtime` asks first"
    why: "It's faster to start, since the compiling is done. The option is about trust, not speed."
  - text: "A `.cwasm` only runs on the machine it was compiled on, so `wasmtime` makes sure you meant it"
    why: "It runs on any compatible machine, same architecture and same `wasmtime` setup. An incompatible one is refused with an error, flag or no flag."
explain: "Ship the `.wasm`, which any `wasmtime` checks before it runs, and precompile where it runs."
```

## Practice

```task
id: wasi-wc
title: wc for WASI
goal: |
  `~/lab/wc` is the start of a `wc` that runs under `wasmtime`, and `data/` has two files to count. Make it count, for each file named in its arguments, its lines, words and bytes:

  - For each file it can read, a line `LINES WORDS BYTES PATH` on standard output, in the order the files were given.
  - For each file it can't, a line `wc: PATH: ERROR` on standard error, with the `io::Error`'s message, and it goes on to the next file.
  - It ends with the status 1 if any file failed, and 0 if none did.
  - It builds for `wasm32-wasip2`, and `wasmtime run --dir data::/data target/wasm32-wasip2/debug/wc.wasm /data/poem.txt` counts the poem.
hints:
  - "`env::args().skip(1)` is the arguments after the program's name. `fs::read` returns the bytes, and their `len()` is the byte count."
  - "Lines are the newline bytes, as `wc` counts them. `String::from_utf8_lossy(&bytes).split_whitespace().count()` counts the words."
  - "`eprintln!` writes to standard error, and `{e}` prints an `io::Error`'s message with its `os error` number. Remember the failure in a `bool`, and call `process::exit(1)` after the loop."
  - "Options for `wasmtime` go before the `.wasm`, and the program's arguments after it."
folder: /home/learner/lab/wc
setup: |
  if [ ! -e /home/learner/lab/wc/Cargo.toml ]; then
    mkdir -p /home/learner/lab/wc/src /home/learner/lab/wc/data
    cd /home/learner/lab/wc
    printf '[package]\nname = "wc"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    cat > src/main.rs <<'RS'
  //! Counts the lines, words and bytes in each file named in its arguments.

  fn main() {
      println!("not counting yet");
  }
  RS
    printf 'The rain in the night\nfalls on the roof\nand the gutters sing\n' > data/poem.txt
    : > data/empty.txt
  fi
checks:
  - name: "It builds for `wasm32-wasip2`"
    run: |
      cd /home/learner/lab/wc || exit 0
      cargo build -q --offline --target wasm32-wasip2 2>/var/tmp/wc.err && echo built || echo "the build fails: $(grep -m 1 -E '^error' /var/tmp/wc.err)"
    expect: "built"
    timeout: 180
  - name: "It counts each file, in order"
    run: |
      cd /home/learner/lab/wc || exit 0
      wasmtime run --dir data::/data target/wasm32-wasip2/debug/wc.wasm /data/poem.txt /data/empty.txt 2>/dev/null
    expect: "3 13 61 /data/poem.txt\n0 0 0 /data/empty.txt"
    timeout: 60
  - name: "A file it can't read is reported on standard error, and the next is still counted"
    run: |
      cd /home/learner/lab/wc || exit 0
      wasmtime run --dir data::/data target/wasm32-wasip2/debug/wc.wasm /data/none.txt /data/poem.txt 2>/var/tmp/wc.stderr
      echo "status $?"
      echo "stderr: $(cat /var/tmp/wc.stderr)"
    expect: "3 13 61 /data/poem.txt\nstatus 1\nstderr: wc: /data/none.txt: No such file or directory (os error 44)"
    timeout: 60
  - name: "A file outside the directory it was given is an error, and a clean run ends with 0"
    run: |
      cd /home/learner/lab/wc || exit 0
      wasmtime run --dir data::/data target/wasm32-wasip2/debug/wc.wasm /data/../Cargo.toml 2>&1
      echo "status $?"
      wasmtime run --dir data::/data target/wasm32-wasip2/debug/wc.wasm /data/empty.txt > /dev/null 2>&1
      echo "status $?"
    expect: "wc: /data/../Cargo.toml: Operation not permitted (os error 63)\nstatus 1\nstatus 0"
    timeout: 60
solution: |
  cd /home/learner/lab/wc
  cat > src/main.rs <<'RS'
  //! Counts the lines, words and bytes in each file named in its arguments.

  use std::{env, fs, process};

  fn main() {
      let mut failed = false;
      for path in env::args().skip(1) {
          match fs::read(&path) {
              Ok(bytes) => {
                  let lines = bytes.iter().filter(|&&b| b == b'\n').count();
                  let words = String::from_utf8_lossy(&bytes).split_whitespace().count();
                  println!("{lines} {words} {} {path}", bytes.len());
              }
              Err(e) => {
                  eprintln!("wc: {path}: {e}");
                  failed = true;
              }
          }
      }
      if failed {
          process::exit(1);
      }
  }
  RS
  cargo build -q --target wasm32-wasip2
  wasmtime run --dir data::/data target/wasm32-wasip2/debug/wc.wasm /data/poem.txt /data/empty.txt
```

```task
id: wasi-tests
title: Tests that run on WASI
goal: |
  `~/lab/notes` reads notes, files whose first line is their title, and it ships for WASI. Its tests should run there too. Make plain `cargo test`, with no options, build the tests for `wasm32-wasip2` and run them with `wasmtime`, and make them pass:

  - The three tests in `src/lib.rs` pass as they are, `runs_on_wasi` among them. Don't change them or `title`.
  - Add a test named `reads_from_data` that checks the title of `/data/shopping.txt`, and have the tests get the host's `notes` directory as `/data`, as well as the package's directory.
hints:
  - "`build.target` in `.cargo/config.toml` is the target that Cargo builds for when no `--target` is given."
  - "`runner` under `[target.wasm32-wasip2]` is the command that Cargo puts before the `.wasm` to run it. It can hold `wasmtime`'s options."
  - "Cargo runs the tests in the package's directory. `--dir` can be given more than once, and `HOST::GUEST` gives a directory under another name."
folder: /home/learner/lab/notes
setup: |
  if [ ! -e /home/learner/lab/notes/Cargo.toml ]; then
    mkdir -p /home/learner/lab/notes/src /home/learner/lab/notes/notes
    cd /home/learner/lab/notes
    printf '[package]\nname = "notes"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    printf 'Shopping\nbread\nmilk\n' > notes/shopping.txt
    cat > src/lib.rs <<'RS'
  //! Reading notes: a note is a file, and its title is its first line.

  use std::{fs, io};

  /// The first line of the note at `path`, without its newline
  pub fn title(path: &str) -> io::Result<String> {
      let text = fs::read_to_string(path)?;
      Ok(text.lines().next().unwrap_or("").to_string())
  }

  #[cfg(test)]
  mod tests {
      use super::title;

      #[test]
      fn reads_a_title() {
          assert_eq!(title("notes/shopping.txt").unwrap(), "Shopping");
      }

      #[test]
      fn missing_note() {
          assert!(title("notes/none.txt").is_err());
      }

      #[test]
      fn runs_on_wasi() {
          assert!(cfg!(target_os = "wasi"));
      }
  }
  RS
  fi
checks:
  - name: "`cargo test` builds the tests for `wasm32-wasip2`"
    run: |
      cd /home/learner/lab/notes || exit 0
      cargo test --offline --no-run 2>&1 | grep -o -E 'target/[^ )]*/deps/notes-[0-9a-f]+(\.wasm)?' | sed -E 's/notes-[0-9a-f]+/notes-HASH/' | head -n 1
    expect: "target/wasm32-wasip2/debug/deps/notes-HASH.wasm"
    timeout: 180
  - name: "The three tests pass as they are"
    run: |
      cd /home/learner/lab/notes || exit 0
      grep -q 'title("notes/shopping.txt").unwrap(), "Shopping"' src/lib.rs && grep -q 'assert!(cfg!(target_os = "wasi"))' src/lib.rs && echo "tests unchanged" || echo "a test was changed"
      for t in reads_a_title missing_note runs_on_wasi; do
        cargo test -q --offline --lib -- --exact tests::$t 2>/dev/null | grep -q '^test result: ok. 1 passed' && echo "$t passes" || echo "$t fails"
      done
    expect: "tests unchanged\nreads_a_title passes\nmissing_note passes\nruns_on_wasi passes"
    timeout: 240
  - name: "`reads_from_data` reads `/data/shopping.txt`, and passes"
    run: |
      cd /home/learner/lab/notes || exit 0
      grep -q '"/data/shopping.txt"' src/lib.rs && echo "it names /data/shopping.txt" || echo "no test names /data/shopping.txt"
      cargo test -q --offline --lib -- --exact tests::reads_from_data 2>/dev/null | grep -q '^test result: ok. 1 passed' && echo "reads_from_data passes" || echo "reads_from_data fails, or isn't there"
    expect: "it names /data/shopping.txt\nreads_from_data passes"
    timeout: 180
  - name: "Plain `cargo test` passes"
    run: |
      cd /home/learner/lab/notes || exit 0
      cargo test -q --offline > /var/tmp/notes.out 2>&1 && echo passes || echo "fails: $(grep -m 1 -E 'panicked|^error|trap' /var/tmp/notes.out)"
    expect: "passes"
    timeout: 180
solution: |
  cd /home/learner/lab/notes
  mkdir -p .cargo
  cat > .cargo/config.toml <<'TOML'
  [build]
  target = "wasm32-wasip2"

  [target.wasm32-wasip2]
  runner = "wasmtime run --dir . --dir notes::/data"
  TOML
  cat > src/lib.rs <<'RS'
  //! Reading notes: a note is a file, and its title is its first line.

  use std::{fs, io};

  /// The first line of the note at `path`, without its newline
  pub fn title(path: &str) -> io::Result<String> {
      let text = fs::read_to_string(path)?;
      Ok(text.lines().next().unwrap_or("").to_string())
  }

  #[cfg(test)]
  mod tests {
      use super::title;

      #[test]
      fn reads_a_title() {
          assert_eq!(title("notes/shopping.txt").unwrap(), "Shopping");
      }

      #[test]
      fn missing_note() {
          assert!(title("notes/none.txt").is_err());
      }

      #[test]
      fn runs_on_wasi() {
          assert!(cfg!(target_os = "wasi"));
      }

      #[test]
      fn reads_from_data() {
          assert_eq!(title("/data/shopping.txt").unwrap(), "Shopping");
      }
  }
  RS
  cargo test
```
