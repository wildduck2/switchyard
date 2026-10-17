---
id: what-rust-is
title: What Rust is
summary: "Hello, world with nothing but the compiler: write a file, compile it with rustc, and take apart what comes out, a 4.6 MB native program that needs no Rust to run. Then the tools around it, found on disk: rustup's proxies, the toolchain they run, the standard library shipped precompiled. Last, what Rust promises without a garbage collector, seen in one program the compiler refuses and one that stops itself at run time."
minutes: 30
objectives:
  - Compile and run a program with `rustc` alone, and read what it leaves behind
  - Say what rustc, Cargo, the standard library, crates.io and rustup each do
  - Find the tools on disk, from the proxies in `~/.cargo/bin` to the toolchain they run
  - Tell what Rust checks while compiling from what it checks while the program runs
sources:
  - title: The Rust Programming Language, Introduction
    url: https://doc.rust-lang.org/book/ch00-00-introduction.html
  - title: The Rust Programming Language, Hello, World!
    url: https://doc.rust-lang.org/book/ch01-02-hello-world.html
  - title: The rustc book, What is rustc?
    url: https://doc.rust-lang.org/rustc/what-is-rustc.html
  - title: The rustup book, Concepts
    url: https://rust-lang.github.io/rustup/concepts/index.html
resources:
  - title: Rust Playground
    url: https://play.rust-lang.org/
    kind: tool
    note: Compile and run small programs in a browser tab, on stable, beta or nightly.
  - title: Error code E0597
    url: https://doc.rust-lang.org/error_codes/E0597.html
    kind: reference
    note: The error index's page for the dangling reference this lesson shows, with more examples.
  - title: Platform support
    url: https://doc.rust-lang.org/rustc/platform-support.html
    kind: reference
    note: Every target rustc can build for, and how well each one is supported.
  - title: The Rust Reference
    url: https://doc.rust-lang.org/reference/
    kind: reference
    note: The language's definition, for when the Book's explanation is not precise enough.
---

## Why Rust

The Book opens with the problem Rust sets out to solve: "High-level ergonomics and low-level control are often at odds in programming language design; Rust challenges that conflict" (from the Book, *Introduction*). Rust programs are compiled to native machine code, manage memory without a garbage collector, and still refuse whole classes of bugs before the program ever runs:

> "In Rust, the compiler plays a gatekeeper role by refusing to compile code with these elusive bugs, including concurrency bugs." (from the Book, *Introduction*)

The rest of this lesson makes that concrete: one program built with nothing but the compiler, the tools that come with it, and the two kinds of checks Rust makes.

## Hello, world with rustc alone

Every lesson in this course works in `~/lab`, a folder the sandbox empties when you reset it. Make a folder for the program and write the Book's Listing 1-1 into `main.rs`:

```sh runnable
mkdir -p /home/learner/lab/hello && cd /home/learner/lab/hello
cat > main.rs <<'EOF'
fn main() {
    println!("Hello, world!");
}
EOF
```

`cat > main.rs <<'EOF'` writes every line up to `EOF` into the file; the next lesson in this module puts a real editor in your hands. Three lines, and each one matters:

- **`fn main() { … }`** defines a function named `main`. "The `main` function is special: It is always the first code that runs in every executable Rust program" (from the Book, *Hello, World!*). Its body goes in curly brackets.
- **`println!("Hello, world!");`** prints a line. The `!` means `println!` is a **macro**, code that writes code, not a function: "using a `!` means that you're calling a macro instead of a normal function and that macros don't always follow the same rules as functions." Macros get a whole part of this course ([[declarative-macros]]).
- **The `;`** ends the expression, so the next one can begin. "Most lines of Rust code end with a semicolon."

Rust files end in `.rs`, and a name of several words is joined with underscores: `hello_world.rs`, not `helloworld.rs`.

### Compile, then run

```console runnable
$ rustc main.rs
$ ls -l
total 4508
-rwxr-xr-x 1 learner learner 4621400 Oct 12 15:41 main
-rw-r--r-- 1 learner learner      45 Oct 12 15:41 main.rs
$ ./main
Hello, world!
```

- **`rustc main.rs`** compiles the file and prints nothing. Silence is success: rustc only speaks up for errors and warnings.
- **`ls -l`** shows what it made. `main.rs` is your 45 bytes of source. `main` is the program, named after the source file, with the `x` (executable) permission bits set. It is 4,621,400 bytes, about 4.6 MB, for one line of output; you will see why below.
- **`./main`** runs it. The `./` tells the shell the program is in this folder; without it, the shell looks for `main` in its `PATH` and does not find it.

"Rust is an ahead-of-time compiled language, meaning you can compile a program and give the executable to someone else, and they can run it even without having Rust installed" (from the Book, *Hello, World!*). Compiling and running are two steps, and the second one needs nothing from the first but the file.

```diagram toolchain-map
What runs when you type `cargo build`: lesson 2 follows the proxy and rustup's choice of toolchain, lesson 3 follows Cargo, lesson 7 follows crates.io.
```

### What came out

```console runnable
$ file main
main: ELF 64-bit LSB pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, interpreter /lib/ld-linux-aarch64.so.1, BuildID[sha1]=8401d8f2e913e3e4abd3c0832d880910b9b08e8a, for GNU/Linux 3.7.0, with debug_info, not stripped
```

`file` reads the start of the file and says what it is:

- **`ELF 64-bit LSB pie executable`**: a Linux program in the ELF format, little-endian (LSB), built as a position-independent executable that the kernel can load at a random address.
- **`ARM aarch64`**: machine code for 64-bit ARM, the processor this sandbox runs on. On an Intel or AMD machine it would say `x86-64`. A compiled program runs on one kind of processor and one operating system; lesson 2 builds for others.
- **`dynamically linked, interpreter /lib/ld-linux-aarch64.so.1`**: it loads some libraries when it starts, through Linux's dynamic loader.
- **`with debug_info, not stripped`**: it carries debugging information and its symbol names. That is most of the 4.6 MB.

```console runnable
$ ldd ./main
	linux-vdso.so.1 (0x0000ffffb974b000)
	libgcc_s.so.1 => /usr/lib/aarch64-linux-gnu/libgcc_s.so.1 (0x0000ffffb9650000)
	libc.so.6 => /usr/lib/aarch64-linux-gnu/libc.so.6 (0x0000ffffb9480000)
	/lib/ld-linux-aarch64.so.1 (0x0000ffffb9700000)
```

`ldd` lists the libraries the program loads. There is no Rust library among them:

- **`libc.so.6`** is the system's C library, which Rust's standard library uses to talk to the operating system.
- **`libgcc_s.so.1`** provides stack unwinding, which a Rust program uses when it panics (below).
- **`linux-vdso.so.1`** and **`ld-linux-aarch64.so.1`** are the kernel's virtual library and the loader itself.

The addresses in parentheses change on every run: the loader places libraries at random addresses. Rust's own standard library is not on the list because rustc copied the parts the program uses into `main` itself. That is why the program runs on a machine without Rust, and part of why it is large.

```console runnable
$ rustc -O main.rs -o main-opt
$ ls -l main main-opt
-rwxr-xr-x 1 learner learner 4621400 Oct 12 15:41 main
-rwxr-xr-x 1 learner learner 4620728 Oct 12 15:41 main-opt
$ strip main -o main-stripped
$ ls -l main-stripped
-rwxr-xr-x 1 learner learner 332752 Oct 12 15:41 main-stripped
```

- **`-O`** turns the optimizer on, and **`-o main-opt`** names the output. The optimized program is only 672 bytes smaller: optimization makes your code faster, but it was never your code that took the space.
- **`strip`** removes the debugging information and symbol names. 332,752 bytes are left, about 7% of the original. Cargo has settings that do this for you ([[performance]]).

### Which compiler

```console runnable
$ rustc --version --verbose
rustc 1.99.0 (b940084d7 2026-09-28)
binary: rustc
commit-hash: b940084d7eb6a299eb4bfeb8e34901bc051e7ac4
commit-date: 2026-09-28
host: aarch64-unknown-linux-gnu
release: 1.99.0
LLVM version: 23.1.1
```

- **`rustc 1.99.0 (b940084d7 2026-09-28)`**: the version, the start of the commit it was built from, and that commit's date. `rustc --version` (or `-V`) prints only this line.
- **`commit-hash`** and **`commit-date`**: the exact source of this compiler, in the `rust-lang/rust` repository.
- **`host: aarch64-unknown-linux-gnu`**: the **target triple** of the machine the compiler runs on and builds for by default: the architecture (`aarch64`), the vendor (`unknown`), the operating system (`linux`) and the C library and ABI (`gnu`).
- **`release: 1.99.0`**: Rust releases a new stable version every six weeks; this course pins 1.99.0, so your output matches the lessons'.
- **`LLVM version: 23.1.1`**: rustc turns Rust into LLVM's intermediate language and lets LLVM produce machine code. That is how Rust gets the same optimizer as C and C++ compilers built on LLVM.

```quiz
id: silent-success
question: You run `rustc main.rs` and it prints nothing at all. What happened?
options:
  - text: It compiled, and wrote a program named `main` next to the source
    correct: true
    why: rustc speaks only for errors and warnings.
  - text: It compiled and ran the program, which printed nothing
    why: rustc never runs the program; you run `./main` yourself.
  - text: It did nothing, because the file has no `Cargo.toml`
    why: rustc needs no Cargo.toml. That is Cargo's file.
explain: Compiling and running are separate steps in Rust. The program rustc writes runs without Rust installed.
```

## The tools around the compiler

rustc is one tool of several. The sandbox has all of them, installed the way you would install them at home, with rustup:

- **rustc** is the compiler.
- **The standard library**, `std`, comes with the compiler, already compiled for each target. So do `core`, the part of it that needs no operating system, and `alloc`, the part that needs only a memory allocator.
- **Cargo** is Rust's build tool and package manager. It runs rustc for you, with the right options, for your code and every library it depends on. You meet it in lesson 3.
- **crates.io** is the public registry of Rust libraries, called **crates**. Cargo downloads them from there (lesson 7).
- **rustup** installs and updates all of the above, in versions called **toolchains**, side by side (lesson 2).
- **Clippy**, **rustfmt** and **rust-analyzer** are the linter, the formatter and the engine behind your editor (lesson 4, and [[tooling]]).

### Where they are

```console runnable
$ which rustc cargo rustup
/home/learner/.cargo/bin/rustc
/home/learner/.cargo/bin/cargo
/home/learner/.cargo/bin/rustup
```

All three are in `~/.cargo/bin`, the folder rustup adds to your `PATH` (`~` is your home folder, `/home/learner` in the sandbox).

```console runnable
$ ls -li /home/learner/.cargo/bin
total 43652
467079 lrwxrwxrwx 1 learner learner        6 Oct 12 12:06 cargo -> rustup
467080 lrwxrwxrwx 1 learner learner        6 Oct 12 12:06 cargo-clippy -> rustup
467081 -rwxr-xr-x 1 learner learner 11411168 Oct 12 12:20 cargo-expand
467082 lrwxrwxrwx 1 learner learner        6 Oct 12 12:06 cargo-fmt -> rustup
467083 lrwxrwxrwx 1 learner learner        6 Oct 12 12:06 cargo-miri -> rustup
467084 -rwxr-xr-x 1 learner learner  6333240 Oct 12 12:20 cbindgen
 11714 lrwxrwxrwx 1 learner learner        6 Oct 12 12:06 clippy-driver -> rustup
 14014 -rwxr-xr-x 1 learner learner  3393776 Oct 12 12:21 mini-redis-cli
467085 -rwxr-xr-x 1 learner learner  3695344 Oct 12 12:21 mini-redis-server
467086 lrwxrwxrwx 1 learner learner        6 Oct 12 12:06 rls -> rustup
467087 lrwxrwxrwx 1 learner learner        6 Oct 12 12:06 rust-analyzer -> rustup
467088 lrwxrwxrwx 1 learner learner        6 Oct 12 12:06 rust-gdb -> rustup
467089 lrwxrwxrwx 1 learner learner        6 Oct 12 12:06 rust-gdbgui -> rustup
467090 lrwxrwxrwx 1 learner learner        6 Oct 12 12:06 rust-lldb -> rustup
467091 lrwxrwxrwx 1 learner learner        6 Oct 12 12:06 rustc -> rustup
467092 lrwxrwxrwx 1 learner learner        6 Oct 12 12:06 rustdoc -> rustup
467093 lrwxrwxrwx 1 learner learner        6 Oct 12 12:06 rustfmt -> rustup
467094 -rwxr-xr-x 1 learner learner 19856640 Oct 12 12:06 rustup
```

`-i` adds each file's inode number (the first column), and the `l` at the start of the permissions marks a symbolic link. Read the arrows: `cargo -> rustup`, `rustc -> rustup`, `rustfmt -> rustup`. Every tool name is a link to the one real program here, `rustup`, 19.8 MB. These links are **proxies**: rustup looks at the name it was started under, picks a toolchain, and runs that toolchain's real `rustc` or `cargo` (lesson 2). The rest:

- **`cargo-clippy`**, **`cargo-fmt`** and **`cargo-miri`** are proxies too. Cargo runs a program named `cargo-<name>` for `cargo <name>`, so these make `cargo clippy`, `cargo fmt` and `cargo miri` work.
- **`rust-gdb`**, **`rust-gdbgui`** and **`rust-lldb`** start debuggers that know how to show Rust's types.
- **`rls`** is the proxy for the Rust Language Server the Book's introduction mentions. rust-analyzer replaced it, and the link is left over.
- **`cargo-expand`**, **`cbindgen`** and the two **`mini-redis`** programs are real programs (no arrow) that the course installed with `cargo install` for later modules.

```console runnable
$ rustup which rustc
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/bin/rustc
$ rustc --print sysroot
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu
```

- **`rustup which rustc`** prints the real compiler the proxy runs, inside a toolchain folder named after its version and host.
- **`rustc --print sysroot`** prints the compiler's **sysroot**, the folder it looks in for its own libraries. It is the same toolchain folder.

```console runnable
$ ls $(rustc --print sysroot)/lib/rustlib/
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
```

`$(…)` runs the command inside and pastes its output into this one. In `lib/rustlib`:

- **`aarch64-unknown-linux-gnu`**, **`aarch64-unknown-linux-musl`** and **`wasm32-wasip2`** are the targets this toolchain can build for, one folder each with the standard library compiled for it. Lesson 2 builds for the other two.
- **`manifest-…`** files list the files of each installed **component**: `cargo`, `clippy-preview`, `rust-std` once per target, and so on. `components` lists the components themselves.
- **`src`** holds the standard library's source code (the `rust-src` component), which rust-analyzer reads to show you its documentation and types.

```console runnable
$ ls $(rustc --print sysroot)/lib/rustlib/aarch64-unknown-linux-gnu/lib | grep -E '^lib(std|core|alloc)-'
liballoc-a8b6f96fb79be7f1.rlib
liballoc-a8b6f96fb79be7f1.rmeta
libcore-fb95ceb4ac1c82e4.rlib
libcore-fb95ceb4ac1c82e4.rmeta
libstd-d76bf28282d3b4a7.rlib
libstd-d76bf28282d3b4a7.rmeta
libstd-d76bf28282d3b4a7.so
```

Here is the standard library, compiled ahead of time:

- **`.rlib`** is a Rust library in compiled form; rustc copies what a program uses out of it into the program.
- **`.rmeta`** holds just the library's metadata: its types and function signatures, which the compiler reads to check your code against it.
- **`libstd-….so`** is a shared copy of std for programs built with `-C prefer-dynamic`, which almost no one uses.
- The hex after each name keeps different builds of the same library apart.

```console runnable
$ du -sh /home/learner/.rustup /home/learner/.cargo
1.7G	/home/learner/.rustup
805M	/home/learner/.cargo
$ du -sh /home/learner/.rustup/toolchains/*
1.1G	/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu
599M	/home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu
```

`du -sh` adds up the size of each folder. The toolchains take 1.7 GB: 1.1 GB for 1.99.0 and 599 MB for a nightly toolchain the course uses for two tools. `~/.cargo` holds the proxies, the installed programs and the crates the course's projects use, downloaded ahead of time.

```quiz
id: proxies
question: What is `~/.cargo/bin/cargo`?
options:
  - text: A link to rustup, which picks a toolchain and runs that toolchain's real cargo
    correct: true
  - text: Cargo itself, installed once for all toolchains
    why: Each toolchain has its own cargo, under `~/.rustup/toolchains`.
  - text: A shell script that calls `rustc`
    why: "`ls -l` shows a symbolic link to `rustup`."
explain: Every tool in `~/.cargo/bin` with an arrow is a proxy for rustup, which is why `rustc +nightly` and a project's `rust-toolchain.toml` can switch compilers.
```

```command
id: verbose-version
question: Print rustc's version together with its commit, host triple and LLVM version.
accept: [rustc --version --verbose, rustc -vV, rustc -Vv, rustc --verbose --version, rustc -V --verbose, rustc --version -v]
pattern: '^rustc (--version --verbose|--verbose --version|-vV|-Vv|-V --verbose|--version -v|-V -v|-v -V)$'
placeholder: rustc …
```

## What Rust guarantees, and when it checks

Most languages that keep memory safe do it with a **garbage collector**, which finds memory nothing uses any more while the program runs. C and C++ have none and leave memory to you, with bugs that read freed memory or past the end of an array. Rust has no garbage collector either. It frees each value at a point the compiler knows, when the value's owner goes out of scope, and it checks before the program runs that nothing uses a value after that point. [[ownership]] is about how that works. Here are the two kinds of checks, one of each.

### Refused at compile time: a dangling reference

```sh runnable
mkdir -p /home/learner/lab/safe1 && cd /home/learner/lab/safe1
cat > main.rs <<'EOF'
fn main() {
    let r;
    {
        let s = String::from("hello");
        r = &s;
    }
    println!("{r}");
}
EOF
rustc main.rs
```

`String::from("hello")` makes a string on the heap. `r = &s` makes `r` a **reference** to it, a pointer that does not own the string. The inner `{ … }` block ends before `println!` uses `r`, and the string is freed when `s`, its owner, goes out of scope at that `}`:

```console runnable
$ rustc main.rs
error[E0597]: `s` does not live long enough
 --> main.rs:5:13
  |
4 |         let s = String::from("hello");
  |             - binding `s` declared here
5 |         r = &s;
  |             ^^ borrowed value does not live long enough
6 |     }
  |     - `s` dropped here while still borrowed
7 |     println!("{r}");
  |                - borrow later used here

error: aborting due to 1 previous error

For more information about this error, try `rustc --explain E0597`.
```

Lesson 5 reads messages like this one part by part. For now, follow the labels down the code: `s` is declared on line 4, borrowed on line 5, **dropped** (freed) on line 6 while still borrowed, and the borrow is used on line 7. In C this program compiles, and it prints whatever is in that memory by then. rustc refuses it, and no program is written: `ls` would show only `main.rs`. The code [E0597](https://doc.rust-lang.org/error_codes/E0597.html) has a page in the error index, and `rustc --explain E0597` prints the same text.

### Stopped at run time: an index past the end

Some mistakes depend on values the compiler cannot know. Rust checks those while the program runs:

```sh runnable
mkdir -p /home/learner/lab/safe2 && cd /home/learner/lab/safe2
cat > main.rs <<'EOF'
fn main() {
    let v = vec![10, 20, 30];
    let i = v.len() + 7;
    println!("{}", v[i]);
}
EOF
rustc main.rs && ./main; echo "exit code: $?"
```

`vec![10, 20, 30]` makes a vector, a growable array, of three numbers. `i` is computed: 3 + 7 = 10. rustc compiles this without a word, and the program stops itself:

```console runnable
$ ./main

thread 'main' (2174) panicked at main.rs:4:21:
index out of bounds: the len is 3 but the index is 10
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ echo $?
101
```

- **`thread 'main' (2174) panicked`**: the program **panicked**, Rust's word for stopping on an error it cannot continue past. `main` is the thread's name and `2174` the operating system's ID for it, which changes on every run.
- **`at main.rs:4:21`**: the file, line and column of the code that panicked, `v[i]`.
- **`index out of bounds: the len is 3 but the index is 10`**: the message. Indexing checks the index against the length every time, so a Rust program never reads past the end of a vector. In C, the same code reads whatever memory follows the array.
- **`note: run with RUST_BACKTRACE=1`**: how to see which functions were running.
- **`101`** is the exit code of a program that panicked, so a script can tell a panic from an ordinary failure.

```console runnable
$ RUST_BACKTRACE=1 ./main

thread 'main' (2175) panicked at main.rs:4:21:
index out of bounds: the len is 3 but the index is 10
stack backtrace:
   0: __rustc::rust_begin_unwind
             at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/std/src/panicking.rs:679:5
   1: core::panicking::panic_fmt
             at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/panicking.rs:80:14
   2: core::panicking::panic_bounds_check
             at /rustc/b940084d7eb6a299eb4bfeb8e34901bc051e7ac4/library/core/src/panicking.rs:271:5
   3: <usize as core::slice::index::SliceIndex<[i32]>>::index
   4: <alloc::vec::Vec<i32> as core::ops::index::Index<usize>>::index
   5: main::main
   6: <fn() as core::ops::function::FnOnce<()>>::call_once
note: Some details are omitted, run with `RUST_BACKTRACE=full` for a verbose backtrace.
```

`RUST_BACKTRACE=1` in front of a command sets that environment variable for that one run. The **backtrace** lists the functions that were running, the innermost first. Frames 0 to 4 are the standard library: the panic machinery, then the bounds check inside `Vec`'s indexing. Frame 5, `main::main`, is the `main` function of the crate `main`, your code. The `/rustc/b940084d…/library/…` paths point into the standard library's source at the compiler's commit. [[error-handling]] covers panics and their alternatives.

```quiz
id: when-checked
question: Which of these does Rust catch while compiling, before the program can run?
options:
  - text: A reference used after the value it points to was freed
    correct: true
    why: The borrow checker sees the scopes in the code itself, as E0597 showed.
  - text: An index into a vector computed from the vector's length plus 7
    why: The compiler does not know the length in general; the bounds check runs when the program does, and panics.
  - text: A number typed by the user that is larger than the vector
    why: Input arrives while the program runs, so only a run-time check can catch it.
explain: Rust rejects at compile time what it can prove from the code, and checks the rest while the program runs, panicking instead of reading memory it should not.
```

```quiz
id: panic-exit-code
question: A Rust program panics. What is its exit code?
options:
  - "0"
  - "1"
  - text: "101"
    correct: true
  - "139"
explain: 101 marks a panic. 139 is what a shell reports for a C program killed by a segmentation fault, which the bounds check prevents.
```

```quiz
id: no-garbage-collector
question: "Most memory-safe languages use a garbage collector. What does Rust do instead?"
options:
  - text: "Frees each value at a point the compiler knows — when its owner goes out of scope — and checks before the program runs that nothing uses the value after that"
    correct: true
  - text: "Counts references at run time and frees a value when the count reaches zero"
    why: "That is what `Rc` does for the cases that need it, not how ordinary values are freed."
  - text: "Leaves memory to the programmer, as C does, and warns about mistakes"
    why: "Nothing is left to you: the freeing is written by the compiler, at a point it can name."
  - text: "Collects garbage only in debug builds, where the checks run"
    why: "The checks are at compile time, and the compiled program carries neither them nor a collector."
explain: "That is the whole trade this course is about: the work a collector would do while the program runs is done by the compiler before it runs, and refusing a program is how it reports the cases it cannot prove."
```

```quiz
id: core-and-alloc
question: "`std` comes with the compiler, already compiled for each target. What are `core` and `alloc`?"
options:
  - text: "Parts of the same library, split by what they need: `core` needs no operating system, and `alloc` needs only a memory allocator"
    correct: true
  - text: "Older versions of `std`, kept for compatibility"
    why: "They are the layers `std` is built on, and both are current."
  - text: "Crates from crates.io that `std` depends on"
    why: "They ship with the toolchain, like `std` itself."
  - text: "The two halves of `std`: types in one, functions in the other"
    why: "The split is by what the code requires of the machine, not by what kind of item it holds."
explain: "That split is what makes Rust usable where there is no operating system at all. The no-std module is where it is spent."
```

"By striving for zero-cost abstractions—higher-level features that compile to lower-level code as fast as code written manually—Rust endeavors to make safe code be fast code as well" (from the Book, *Introduction*). The bounds check costs a comparison; [[performance]] shows how the compiler removes it when it can prove the index is in range.

```mistakes Common mistakes
- **Typing `println` without the `!`.** rustc stops with E0423, cannot find function `println` in this scope, notes that "a macro named `println` exists in another namespace", and shows the fix: the same line with a `+` under the `!` it adds.
- **Leaving out a semicolon between two statements.** `println!("Hello")` followed by `println!("world")` stops with expected `;`, found `println`, and points at the end of the first line: "help: add `;` here".
- **Running the source instead of the program.** `./main.rs` gives `bash: ./main.rs: Permission denied` (exit code 126), because the source is not executable. Run `./main`.
- **Running `main` without `./`.** `bash: main: command not found` (exit code 127): the shell does not look in the current folder.
- **Editing `main.rs` and running `./main` again without compiling.** The old program runs. rustc only writes a new `main` when you run it again.
```

## Practice

```task
id: hello-rustc
title: Hello, world with the compiler alone
goal: |
  In `~/lab/hello`, write `main.rs` with the Book's hello world, compile it with `rustc` (no Cargo), and run it.
hints:
  - "The heredoc at the start of the lesson writes the file: `cat > main.rs <<'EOF'`, the three lines, then `EOF`."
  - "`rustc main.rs` writes the program `main` next to the source; `./main` runs it."
checks:
  - name: ~/lab/hello/main prints Hello, world!
    run: cd /home/learner/lab/hello 2>/dev/null && ./main
    expect: Hello, world!
  - name: It was built without Cargo
    run: test -f /home/learner/lab/hello/main.rs && ! test -e /home/learner/lab/hello/Cargo.toml && echo rustc
    expect: rustc
solution: |
  mkdir -p /home/learner/lab/hello && cd /home/learner/lab/hello
  printf 'fn main() {\n    println!("Hello, world!");\n}\n' > main.rs
  rustc main.rs
  ./main
```

```task
id: two-lines
title: A program named after its file
goal: |
  In `~/lab/hello`, write a second program, `greet.rs`, that prints these two lines:

  ```
  Hello, Ferris!
  Rust compiles ahead of time.
  ```

  Compile it with rustc and run the program it makes.
hints:
  - "One `println!` per line."
  - "rustc names the program after the source file: `greet.rs` becomes `greet`."
checks:
  - name: ~/lab/hello/greet prints the two lines
    run: cd /home/learner/lab/hello 2>/dev/null && ./greet
    expect: |-
      Hello, Ferris!
      Rust compiles ahead of time.
solution: |
  mkdir -p /home/learner/lab/hello && cd /home/learner/lab/hello
  printf 'fn main() {\n    println!("Hello, Ferris!");\n    println!("Rust compiles ahead of time.");\n}\n' > greet.rs
  rustc greet.rs
  ./greet
```

```task
id: small-binary
title: Optimized and stripped
goal: |
  From `~/lab/hello/main.rs`, build an optimized program named `hello-small` in the same folder, then strip it in place, so it is a fraction of the 4.6 MB `main`.
hints:
  - "`rustc -O main.rs -o hello-small` optimizes and names the output."
  - "`strip hello-small` with no `-o` strips the file in place. `file hello-small` then says `stripped`."
setup: |
  mkdir -p /home/learner/lab/hello && cd /home/learner/lab/hello
  [ -f main.rs ] || printf 'fn main() {\n    println!("Hello, world!");\n}\n' > main.rs
checks:
  - name: hello-small runs and prints Hello, world!
    run: cd /home/learner/lab/hello 2>/dev/null && ./hello-small
    expect: Hello, world!
  - name: It is stripped
    run: file -b /home/learner/lab/hello/hello-small 2>/dev/null | grep -o -E '(not )?stripped'
    expect: stripped
  - name: It is under 1 MB
    run: test "$(stat -c %s /home/learner/lab/hello/hello-small 2>/dev/null || echo 99999999)" -lt 1000000 && echo small
    expect: small
solution: |
  cd /home/learner/lab/hello
  rustc -O main.rs -o hello-small
  strip hello-small
  ls -l hello-small
  ./hello-small
```

```task
id: panic-code
title: Record a panic's exit code
goal: |
  `~/lab/panic/main.rs` indexes past the end of a vector. Compile it, run it, and write the exit code the run ended with into `~/lab/panic/code.txt`, the number alone.
hints:
  - "`$?` holds the exit code of the last command; `echo $? > code.txt` right after `./main` saves it."
  - "Any command in between, even `echo`, changes `$?`."
setup: |
  mkdir -p /home/learner/lab/panic && cd /home/learner/lab/panic
  [ -f main.rs ] || printf 'fn main() {\n    let v = vec![1, 2, 3];\n    let i = v.len();\n    println!("{}", v[i]);\n}\n' > main.rs
checks:
  - name: The program panics when run
    run: cd /home/learner/lab/panic 2>/dev/null && test -x main && { ./main >/dev/null 2>&1; echo $?; }
    expect: "101"
  - name: code.txt holds the exit code
    run: cat /home/learner/lab/panic/code.txt
    expect: "101"
solution: |
  cd /home/learner/lab/panic
  rustc main.rs
  ./main; echo $? > code.txt
  cat code.txt
```
