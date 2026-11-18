# C course: design

**Status:** draft for review
**Date:** 2026-11-16
**Kind:** a new Switchyard course, `courses/c`

## Intent and why

The user asked for the best C course there is: one that takes a programmer from intermediate skill
to master and then past it, "a bit like ninja", with side projects big and complex enough that
building them is where most of the learning happens.

The learner already programs in another language (the user's call). The course does not teach what
a variable or a loop is. It teaches what C makes you own that other languages hide: memory,
lifetimes, representation, the toolchain, the operating system and the machine. It ends where
few C programmers go: reading what the optimizer did with undefined behaviour, linking by hand,
lock-free code, fuzzing and exploitation, a C compiler that compiles itself, and a kernel.

Switchyard suits C well. Every claim can be shown with the compiler's real output, and every piece
of work can be graded by running it in the sandbox: hidden tests, sanitizers, valgrind, the real
`redis-cli` against the learner's server, a file made by the real `sqlite3` read by the learner's
database, QEMU booting the learner's kernel.

## Goals

- Take an intermediate programmer to expert C on Linux, in C23, with GCC and Clang.
- Cover the language completely: every clause of the C23 standard's language and library sections
  (N3220) is taught by a lesson objective or listed as out of scope in the coverage file.
- Build nine projects, each a module of its own, graded end to end. Eight are giant: an
  allocator, a job-control shell, a terminal text editor, a Redis-compatible server, a SQL
  database, a language VM with a garbage collector, a self-hosting C compiler and a RISC-V kernel.
  The first, a container library, is the warm-up the later ones reuse.
- Teach the "ninja" tier as real modules, not asides: assembly and the ABI, linkers and ELF,
  undefined behaviour as the optimizer sees it, performance down to caches and SIMD, C11 atomics
  and lock-free structures, secure coding, fuzzing, exploitation and its mitigations, freestanding
  C and the standards themselves.
- The house standard for every lesson: one idea, shown with real captured output (compiler
  diagnostics verbatim, from both GCC and Clang where they differ); every task verified in a node;
  every module an exam; checks that assert invariants and never depend on timing.

## Non-goals

- Not C++. One lesson in the portability module says where C and C++ part ways (and the C/C++
  compatibility rules a header must keep).
- Not Windows or MSVC. The portability module covers what changes there, as reading.
- Not embedded on real hardware. The kernel project is bare metal on QEMU, which teaches the same
  ideas without a board.
- Not a Rust course or a comparison with Rust. The Rust course already has a C FFI capstone; this
  course links to it rather than repeating it.
- Not a computer science course. Data structures and algorithms appear where a project needs them
  (hash maps, B+trees, skip lists, garbage collectors), taught as C engineering, not theory.

## Anti-goals

- **K&R-era C taught as current.** Every lesson is C23 first. Older forms appear only where real
  code still uses them, and are named as old.
- **Toy projects.** A "shell" that runs one command, or a "database" that keeps rows in an array,
  is a failure even if every check passes. The bar: real tools talk to the learner's programs
  (`redis-cli` and `redis-benchmark` to the server, real programs run under the allocator through
  `LD_PRELOAD`, the compiler builds itself, QEMU boots the kernel to a user shell).
- **Grading by grepping source.** A check runs the learner's code. Source is read only to make sure
  a test file was not edited or a banned call was not used.
- **Flaky grading.** Performance is graded by deterministic counts (instructions from cachegrind,
  allocations, system calls), never by wall time. Servers and kernels are checked after polling for
  readiness with `within`.
- **Copying the books.** Lessons are our own writing. Sources with non-commercial or no-derivatives
  licences are linked, never adapted (see Coverage).

## Decisions

- **Audience (user's call):** a programmer with intermediate skill in another language.
- **Standard (my call): C23** (ISO/IEC 9899:2024), `-std=c23`, with the free N3220 draft as the
  reference learners read. C2y features already in the pinned compilers appear in the standards
  module only, named as such.
- **Compilers (my call): GCC and Clang, both, from the base's Ubuntu 26.04 snapshot.** GCC is the
  default in commands; Clang is used where it teaches more (its diagnostics, sanitizers that GCC
  lacks, libFuzzer, cross targets). The spike records both versions and they are pinned with the
  snapshot.
- **Main text (my call): Modern C, 3rd edition** (Jens Gustedt, Manning 2025, C23, free PDF under
  CC BY-NC-ND from the author). Effective C 2nd edition (Seacord, No Starch 2024) is the second
  voice for professional and secure C. Lessons link to both and copy neither.
- **Assembly is x86-64 on every host (my call).** Captured `-S` output must be the same on the Mac
  (arm64) and on x86-64 machines, so assembly lessons and the compiler project target x86-64. On an
  arm64 node, Clang cross-compiles, the Ubuntu x86-64 cross binutils and libc link, and
  `qemu-x86_64` runs the result. The `linux-kernel-src` add-on already cross-builds for x86-64 on any
  host, so this is a known path. AArch64 appears for comparison, as reading.
- **The kernel targets RISC-V (my call).** RV64 on QEMU's `virt` machine is the simplest real
  machine to boot, it is what MIT's 6.1810 and the xv6 book use, and it is emulated the same on
  every host. Built with Clang's RISC-V target and `ld.lld`.
- **Sandbox (my call): two add-ons on the Linux profile.**
  - `c`: the toolchain and tools: GCC, Clang, lld, LLVM tools, clang-tidy, clang-format, clangd,
    GDB, LLDB, valgrind, strace, ltrace, make, CMake, Ninja, pkg-config, bear, cppcheck, AFL++,
    musl-tools, the x86-64 cross binutils and libc for arm64 nodes, `qemu-user` and
    `qemu-system-riscv64`, tmux (for driving TUIs in checks), `redis-tools` and `sqlite3`, plus
    clangd and CodeLLDB for VS Code and the grading helpers below. It must coexist with the `rust`
    add-on, which installs some of the same packages, so neither's `remove` takes away what the
    other needs.
  - `c-projects`: the reference checkpoints of every project, one folder per lesson state under
    `/opt/c-course/`. A project lesson's `setup` copies the state the previous lesson leaves only
    when the learner's folder does not exist, as the Rust course does. The checkpoints live in
    their own add-on so editing one rebuilds a small level, not the toolchain, and because giant
    projects' states are far over the size a `setup` script can carry inline.
- **Grading helpers (my call):** small commands in the `c` add-on, modelled on the Rust add-on's
  `sy-*`. Each prints `ok` and exits 0 when the work passes, or prints the reason and exits 1, so a
  check with `expect: ok` shows the learner why.
  - `cy-test [dir]` reads a hidden C test file on standard input, builds it against the learner's
    project in a grading copy (never in their folder), with ASan and UBSan, and prints the failing
    assertions or the first build errors. The tests use a tiny assertion header the add-on ships.
    Every project is a library plus a thin `main.c`, so the tests link with every source file but
    `main.c` and call the project's public header.
  - `cy-build [dir]` builds with `-std=c23 -Wall -Wextra` and prints, on failure, the sorted
    warning and error flags that fired (`-Wformat -Wsign-compare`), so compile-fail and
    warning-hunting tasks can `expect` that line.
  - `cy-run [dir] [args...]` builds quietly and prints only the program's standard output.
  - `cy-mem [dir] [args...]` runs under valgrind's memcheck and prints `ok` or the kinds of error
    found (`leak 48 bytes in 2 blocks`, `invalid read`, `uninitialised value`).
  - `cy-count [dir] [args...]` prints the instruction count from cachegrind, for performance
    checks that compare against a baseline ratio.
  - `cy-asm [file] [flags...]` prints x86-64 assembly for a file on any host, for checks such as
    "the loop is vectorized" or "the call to `memcpy` is gone".
  - `cy-tty` drives a terminal program in tmux with scripted keys and prints the screen, for the
    shell, the editor and anything in raw mode.
- **Editor (my call):** VS Code in the sandbox, as the other courses, with clangd (from LLVM, open
  source, unlike Microsoft's C/C++ extension) and CodeLLDB. Every project ships a
  `compile_flags.txt` or generates `compile_commands.json`, so clangd sees the right flags.
- **The exercise editor gains C:** `lang: c` in `exercise` blocks, highlighted with
  `@codemirror/lang-cpp`.
- **Course icon:** `c`, from Simple Icons, added to `CourseIcon` in the kit and the web app.
- **Catalog (my call):** title `C`, level "Intermediate to expert", tags Memory, Systems and
  Compilers.
- **Lesson and exam conventions:** the Rust course's. Every lesson has objectives, `sources`,
  `resources`, at least one quiz or command question and hands-on work. Every exam draws 15 of at
  least 20 theory questions in 20 minutes with 80% to pass, and a graded module has 2 to 4
  practical tasks. Every task and exercise has a `solution`; `bun run verify c/<module>` passes and
  `--negative` fails every task on a clean sandbox.
- **Where the course stands:** a draft until the whole-course verify is green, then published once,
  like the other courses.

## The module map

Counts are estimates; the plan fixes them and the lesson lists. Around 42 modules in 6 parts and
roughly 330 lessons: about 7 a module for the ordinary modules and 10 to 12 for each giant project.
Every module is **graded** in the sandbox unless it says otherwise.

### Part 1: Foundations (15)

The language, fast, for someone who already programs. Each module leans on what is different in C.

| # | Module | What it covers |
| --- | --- | --- |
| 1 | `getting-started` | GCC and Clang; the four stages (`-E`, `-S`, `-c`, link) seen file by file; `-std=c23 -Wall -Wextra -pedantic`; reading both compilers' diagnostics; VS Code with clangd and CodeLLDB; the manual pages; a first program in several files |
| 2 | `types-and-arithmetic` | The integer types and their ranges, `<stdint.h>` and `<limits.h>`, promotions and the usual arithmetic conversions, signed overflow as undefined against unsigned wrap, `<stdckdint.h>`, IEEE 754 floats, and C23's `bool`, `nullptr`, `constexpr`, `typeof`, `auto`, `_BitInt`, binary literals and digit separators |
| 3 | `expressions-control-and-functions` | Precedence and evaluation order, unsequenced side effects, short circuits, `switch` and `[[fallthrough]]`, `goto` for cleanup, prototypes (and `()` meaning `(void)` in C23), recursion, `static` locals, attributes (`[[nodiscard]]`, `[[maybe_unused]]`, `[[deprecated]]`, `[[noreturn]]`), variadic functions |
| 4 | `pointers` | The address model, `&` and `*`, pointer arithmetic and one past the end, pointers to pointers, where `const` goes, `void *`, null, function pointers and callbacks, reading any declaration |
| 5 | `arrays-and-strings` | Arrays against pointers and decay, the `sizeof` traps, multidimensional arrays, VLAs and variably modified types, NUL-terminated strings, `<string.h>` and its traps, buffer overflows, pointer-and-length string views, `memccpy`, `strdup` |
| 6 | `structs-unions-and-enums` | Layout, padding and alignment (`alignof`, `alignas`, `offsetof`), bit-fields, flexible array members, designated initializers and compound literals, unions and type punning, tagged unions, enums with a fixed underlying type |
| 7 | `memory-and-lifetimes` | Storage durations, the stack frame, `malloc`, `calloc`, `realloc`, `free`, `aligned_alloc`, `free_sized`, ownership conventions in an API, leaks, double frees, use after free and uninitialized reads, met first with ASan and valgrind |
| 8 | `the-preprocessor` | Macros and their hygiene, `#` and `##`, variadic macros and `__VA_OPT__`, X-macros, include guards, conditional compilation, `#elifdef`, `#embed`, `__has_include`, `_Generic` for type-generic macros |
| 9 | `program-structure-and-linkage` | Translation units, declarations and definitions, `extern` and `static`, headers as interfaces, opaque types, `inline` semantics, static and shared libraries (`ar`, `-fPIC`, `-shared`, rpath) |
| 10 | `build-systems` | Make in depth (pattern rules, automatic variables, `-MMD` dependencies, parallel builds), CMake (targets, presets, `find_package`), pkg-config, and `compile_commands.json` for clangd |
| 11 | `debugging` | GDB (breakpoints, watchpoints, frames, pretty printing, the TUI), core dumps, LLDB, strace and ltrace, the sanitizers (ASan, UBSan, LSan, TSan, MSan) and reading their reports, valgrind |
| 12 | `testing-and-quality` | Unit tests in C, test doubles through link seams and function pointers, coverage with gcov and llvm-cov, static analysis (`-fanalyzer`, clang-tidy, cppcheck, scan-build), clang-format, warnings as policy |
| 13 | `io-and-errors` | stdio streams and buffering, formatted I/O and `scanf`'s traps, binary files, `errno`, error-handling patterns (return codes, out-parameters, `goto` cleanup, error structs) |
| 14 | `the-standard-library` | `qsort` and `bsearch`, the `strtol` family and safe parsing, `<time.h>`, `<math.h>` and the floating-point environment, characters, locales, UTF-8 and `<uchar.h>`, `setjmp` and `longjmp`, `exit`, `atexit` and `quick_exit`, `<threads.h>`, Annex K and why it is avoided |
| 15 | `project-containers` | **Project: a container library.** A growable vector, a string builder, an open-addressing hash map, an arena allocator and an intrusive list, behind a documented header, built static and shared, tested and sanitizer-clean. The later projects use it |

### Part 2: Systems programming on Linux (11)

| # | Module | What it covers |
| --- | --- | --- |
| 16 | `processes` | The process model, `fork`, `exec`, `wait` and exit status, the environment, `/proc`, process groups and sessions, `posix_spawn` |
| 17 | `files-and-descriptors` | System calls against stdio, `open`, `read`, `write`, `lseek`, the descriptor table and `dup2`, pipes and FIFOs, metadata and directories, `mmap`, locks, `inotify`, `O_CLOEXEC` |
| 18 | `signals` | Dispositions, `sigaction`, async-signal safety, masks and `sigsuspend`, reaping on `SIGCHLD`, `signalfd`, the self-pipe trick |
| 19 | `terminals` | termios and raw mode, escape sequences, the window size, pseudo-terminals (`openpty`, `forkpty`), the controlling terminal and job-control signals |
| 20 | `threads-and-synchronization` | pthreads, mutexes, condition variables, read-write locks, barriers, `pthread_once`, thread-local storage, deadlocks, thread pools |
| 21 | `sockets` | TCP and UDP, `getaddrinfo`, IPv4 and IPv6, byte order, partial reads and writes and framing, Unix domain sockets, socket options |
| 22 | `event-driven-io` | Non-blocking I/O, `poll`, `epoll` (level and edge), `timerfd` and `eventfd`, the reactor pattern, io_uring with liburing (if the spike says the node allows it) |
| 23 | `project-allocator` | **Project: malloc.** `sbrk` and `mmap`, an implicit then an explicit free list, segregated fits, coalescing, `realloc` in place, alignment, big blocks on `mmap`, per-thread arenas, then `LD_PRELOAD` into real programs (`ls`, `python3`, `sqlite3`), judged by deterministic counts and fragmentation |
| 24 | `project-shell` | **Project: a job-control shell.** A lexer with quoting, a parser for pipelines, lists and redirections, builtins, variables, globbing, job control (`jobs`, `fg`, `bg`, Ctrl-Z, Ctrl-C), line editing and history, scripts |
| 25 | `project-editor` | **Project: a terminal text editor.** Raw mode, one write per frame, a gap buffer or piece table, files, search, syntax highlighting, undo and redo. kilo is the model; ours goes further |
| 26 | `project-server` | **Project: a Redis-compatible server.** A RESP parser, an epoll event loop, strings, lists, hashes, sets and sorted sets on a skip list, expiry (lazy and active), pub/sub, persistence by a forked snapshot and an append-only file. Graded with the real `redis-cli` and `redis-benchmark`, for correctness only. The Redis course owns Redis itself; this module owns building one |

### Part 3: The machine underneath (5)

| # | Module | What it covers |
| --- | --- | --- |
| 27 | `c-and-assembly` | x86-64 registers and instructions, the System V calling convention, stack frames, how loops, `switch`, structs and calls compile at `-O0` and `-O2`, inline assembly, `objdump`; AArch64 for comparison |
| 28 | `linkers-loaders-and-elf` | ELF sections and segments, symbols and relocations, static and dynamic linking, the PLT and GOT, `LD_PRELOAD` and interposition, visibility and symbol versioning, linker scripts, `dlopen` plugins, constructors |
| 29 | `undefined-behavior-and-the-optimizer` | The abstract machine and the as-if rule; undefined, unspecified and implementation-defined; strict aliasing, pointer provenance, signed overflow, uninitialized values; real `-O2` output where the optimizer used the UB; `volatile`, `restrict`, `-fwrapv`, `-fno-strict-aliasing` |
| 30 | `performance` | The memory hierarchy, layout for caches (array of structs against struct of arrays), branches, inlining, LTO and PGO, autovectorization and SIMD intrinsics, graded by cachegrind and callgrind counts. perf is shown in the `linux-vm` guest, where the Linux course already uses it, as an optional, self-checked lesson, since that guest is emulated and slow |
| 31 | `atomics-and-lock-free` | C11 atomics and memory orders, happens-before, fences, spinlocks and futexes, a lock-free stack and SPSC and MPSC queues, ABA and memory reclamation (epochs, hazard pointers), false sharing |

### Part 4: Security (3)

| # | Module | What it covers |
| --- | --- | --- |
| 32 | `secure-coding` | The CERT C rules that matter most, overflow in size computations, format strings, TOCTOU, hardening flags (`_FORTIFY_SOURCE`, stack protector, PIE, RELRO, `-fhardened`) and reading a binary's protections |
| 33 | `fuzzing` | libFuzzer harnesses, AFL++, corpora and dictionaries, fuzzing with sanitizers, minimizing a crash, structure-aware fuzzing, then fuzzing the parsers from the earlier projects |
| 34 | `exploitation-and-mitigations` | How a stack overflow takes control of a lab binary built without protections, return-oriented programming as an idea, heap corruption, and how each mitigation (canaries, NX, ASLR, shadow stacks, CFI) stops the attack. Defensive throughout: the learner breaks a binary made for the lesson, then fixes it and turns the protections back on |

### Part 5: Building big things (5)

| # | Module | What it covers |
| --- | --- | --- |
| 35 | `advanced-c-design` | API and ABI design and stability, opaque handles, error handling at scale, arenas and region allocation, intrusive structures and `container_of`, type-generic code, plugins, and reading large codebases (Redis, SQLite, the Linux kernel's style) |
| 36 | `parsing` | Hand-written lexers, recursive descent, Pratt parsing, ASTs as tagged unions in an arena, error recovery, built on a JSON parser |
| 37 | `project-database` | **Project: a SQL database.** A pager and page cache, B+tree tables and indexes, a SQL subset (`CREATE TABLE`, `INSERT`, `SELECT` with `WHERE` and `ORDER BY`, `UPDATE`, `DELETE`), execution on a bytecode VM, transactions on a write-ahead log, recovery tested by killing it mid-write, and a last lesson that reads a real SQLite file |
| 38 | `project-vm` | **Project: a language VM.** A bytecode compiler for a small language of our own, a stack VM, closures and upvalues, objects and strings in hash tables, a mark-and-sweep garbage collector, dispatch with computed `goto` |
| 39 | `project-compiler` | **Project: a C compiler.** A large subset of C compiled to x86-64 assembly, assembled and linked with the system tools, passing a test suite, and compiling itself: the stage 2 and stage 3 binaries are identical |

### Part 6: Down to the metal (3)

| # | Module | What it covers |
| --- | --- | --- |
| 40 | `standards-and-portability` | **Mixed.** C89 to C23 and what C2y brings, reading N3220, ISO C against POSIX, feature-test macros, implementation-defined behaviour across GCC, Clang, glibc and musl, cross-compiling, C and C++ in one header, Windows as reading |
| 41 | `freestanding-c` | `-ffreestanding -nostdlib`, `_start`, system calls in inline assembly, a mini libc of our own (strings, `printf`, `malloc` on `mmap`), static linking with musl for comparison |
| 42 | `project-kernel` | **Project: a RISC-V kernel.** Boot on QEMU's `virt`, a UART console, traps and interrupts, the timer, page tables, processes and context switches, system calls, and a tiny user shell, checked through QEMU's serial output |

## Coverage

`courses/c/coverage.md` maps each source to the lessons that teach it, and the plan is not done
while a line is unmapped.

- **N3220 (C23):** every clause of 5 to 7 (environment, language, library) and the annexes that
  apply to hosted Linux code. Anything left out is listed as out of scope with the reason.
- **Modern C, 3rd edition:** every chapter, mapped from the book's table of contents when the plan
  is written. Link only (CC BY-NC-ND).
- **Effective C, 2nd edition:** every chapter, mapped the same way. Link only (a paid book).
- **SEI CERT C Coding Standard:** the rule categories, mapped to 32 and to the lessons where each
  rule's mistake first appears.
- **The Linux Programming Interface:** the chapters on processes, files, signals, threads,
  terminals, pseudo-terminals and sockets, mapped to 16 to 22. Link only.
- **CS:APP:** representation (2), machine-level code (27), optimization and the memory hierarchy
  (30), linking (28), exceptional control flow (16, 18), virtual memory and allocation (23), system
  I/O, networking and concurrency (17, 20, 21). Link only; its labs inspired projects 23 and 24 but
  none is copied.
- **System V x86-64 psABI and the ELF gABI:** 27 and 28.
- **GCC, Clang and the sanitizer documentation:** 1, 11, 29, 32, 33.
- **OSTEP and the xv6 book:** 42, with OSTEP linked from 16, 20 and 23.
- **Project models:** kilo's tutorial (BSD-2 code, CC BY 4.0 text) and chibicc (MIT) may be
  adapted with credit. Crafting Interpreters is linked, never copied (its text is no-derivatives).
  SQLite's file format documentation is public domain. The Redis protocol spec is linked.
- **Beej's guides (C and network programming):** linked from Part 1 and module 21 as a friendlier
  second read.

## Spikes before authoring

Each is a short, throwaway test in a node, run before the modules that need it. Results are added
to this spec with dates and numbers, as the Rust spec does.

| ID | Question | If it fails |
| --- | --- | --- |
| T1 | Does the `c` add-on install on both architectures from the snapshot, which GCC and Clang versions does it bring, how large is it, and what is the memory peak with clangd and an ASan build running? Does it coexist with `rust` (install both, remove each, compare manifests)? Does the snapshot's `redis-tools` give a `redis-cli` and `redis-benchmark` that speak RESP as Redis 8 does? | Trim the tool list or split rarely used tools into a later add-on; set the add-on's `memory` from the peak; take `redis-cli` from the Redis course's `redis` add-on instead |
| X1 | On an arm64 node, does Clang cross-compile C to x86-64, link with the cross libc, run under `qemu-x86_64`, and debug with `gdb-multiarch` over QEMU's gdbstub? Is `cy-asm` output byte-identical on both hosts? | Assembly lessons show captured output and grade only on x86-64 machines, marked mixed |
| S1 | Do ASan, UBSan, LSan, TSan and MSan run in the node? The Rust spike found `personality()` blocked by the container's seccomp, which TSan uses to re-exec without ASLR on new kernels. | TSan lessons use valgrind's helgrind and DRD; LSan falls back to valgrind |
| K1 | Does `qemu-system-riscv64` boot a bare kernel in the node without KVM, how long does it take, and is its serial output deterministic enough to check? | The kernel project's checks run QEMU with `-icount` and longer timeouts |
| D1 | Do core dumps land where a lesson expects (the VM's `core_pattern` is shared), and do GDB and LLDB attach to a running process? | Lessons make cores with `gcore` or GDB's `generate-core-file` |
| F1 | Do libFuzzer and AFL++ run without root changes to the VM (`core_pattern`, CPU governor)? | AFL++ runs with its documented skip variables; libFuzzer becomes the main fuzzer |
| U1 | Does the node allow io_uring (Docker's seccomp blocks it by default)? | io_uring is shown in the `linux-vm` guest, or as captured output |
| E1 | Does the exploitation lab work with ASLR on (no `setarch -R`, which needs `personality()`), using a non-PIE lab binary whose target address is fixed? | The lab runs in the `linux-vm` guest |
| P1 | Can `cy-tty` drive the shell and the editor in tmux deterministically: keys in, screen out, Ctrl-Z and job control included? | Checks drive the programs through a small pty harness in Python instead |

## Constraints from the house rules

- One sandbox VM is shared with other sessions. A runner start deletes every `switchyard-*`
  container, so long verify runs are coordinated and a runner start is asked about first.
- Work happens in `~/worktrees/switchyard-c-course` on `feat/c-course`, never in the Syncthing
  checkout.
- Checks need no internet, assert invariants, wait for readiness, and never grep a value that
  varies with sandbox state (addresses, PIDs, timings, sizes that depend on the allocator).
- Typed solutions never open an editor or pager, never `export`, never wait at a prompt.
- Lessons show no real usernames, author paths or tokens.
- Output is real: captured in a node from the sandbox image with the pinned compilers, both
  architectures checked where output could differ.
- Projects carry across lessons; a `setup` never overwrites the learner's own work.

## Build method

The pipeline the other courses use: this spec, then a plan in `docs/superpowers/plans/`, then the
enabling work (the two add-ons, the helpers, `lang: c`, the icon, the spikes), then modules. The
other courses wrote modules with up to three writer agents at once, each owning its module's folder
and never running Docker or git, while the lead alone edits `course.yaml` and the add-ons and
commits. That needs the user's explicit go-ahead when the plan is approved. Module 1 is written
first, end to end, to settle the conventions; the whole-course verify runs once at the end.

## Left to the builder

- The exact lesson split inside each module, and lesson names.
- Each project's checkpoint layout under `/opt/c-course/`, and how many lessons a giant project
  takes (10 to 12 is the estimate).
- The small language the VM project implements, and its name.
- The C subset the compiler project accepts, as long as it is enough for the compiler to compile
  itself, and whether it has its own preprocessor or runs the system's `cc -E` first.
- What a project module's exam asks: a feature added to the learner's own project is the expected
  shape, since rebuilding a giant project from scratch does not fit an exam.
- Which unit-test framework module 12 teaches, as long as the hidden tests' own assertion header
  stays separate from it.

## Calls I made (for review)

1. C23 with both GCC and Clang, versions pinned by the snapshot.
2. Modern C 3rd edition as the main text, Effective C 2nd edition as the second, both link only.
3. x86-64 for all assembly, cross-compiled and run under QEMU on arm64 nodes.
4. RISC-V on QEMU for the kernel project.
5. Two add-ons: `c` for tools and `c-projects` for the project checkpoints.
6. Grading helpers `cy-test`, `cy-build`, `cy-run`, `cy-mem`, `cy-count`, `cy-asm` and `cy-tty`.
7. Performance graded by instruction counts, never time.
8. Nine projects: one warm-up and eight giant ones (allocator, shell, editor, Redis-compatible
   server, SQL database, language VM, self-hosting C compiler, RISC-V kernel).
9. Around 42 modules in 6 parts, about 330 lessons.

## Spike results (2026-11-16, on an x86-64 Arch host, in a privileged capture node)

The capture nodes are privileged, as the runner's real nodes are (`profile.yaml` `privileged:
true`), so seccomp is unconfined. That is what lets the sanitizers, io_uring and the exploitation
lab work below. Versions are from Ubuntu 26.04's pinned snapshot.

- **T1 (toolchain): pass.** The `c` add-on installs from the snapshot: GCC 15.2.0, Clang 21.1.8,
  valgrind 3.26.0, GDB 17.1, CMake 4.2.3, Ninja, tmux 3.6, AFL++ 4.33c, redis-cli/redis-benchmark
  8.0.5 (RESP3), qemu-system-riscv64 10.2.1, qemu-x86_64. Both compilers default to C23
  (`__STDC_VERSION__` is `202311L`) with no flag. The add-on adds about 1.1 GB (node rootfs 2.1 GB
  total), well under the Rust add-on. Two packages were added after the first install: `liburing-dev`
  (U1) and `libclang-rt-<v>-dev` (F1), the latter with the version derived from clang so a snapshot
  bump moves them together. The `qemu-system-riscv64` binary is in `qemu-system-riscv`, not
  `qemu-system-misc`. Coexistence with the `rust` add-on (manifest round-trip) is checked when both
  run on the Mac; on x86-64 nothing cross is installed, so the overlap is only gcc/gdb/valgrind,
  which both declare.
- **X1 (cross to x86-64): pass on x86-64, deferred on arm64.** On this x86-64 host, `cy-asm` emits
  native x86-64 (Intel syntax, directives stripped). The arm64 cross path (Clang `--target`, cross
  libc, `qemu-x86_64`, `gdb-multiarch`) is exercised when the course is captured on the Mac; the
  add-on installs the cross toolchain on aarch64 nodes only.
- **S1 (sanitizers): pass, four of five.** ASan, UBSan, LSan and TSan all fire correctly; TSan works
  because the node is privileged (it re-execs via `personality()`, which the Rust spike found
  blocked under the default seccomp). MSan needs an instrumented libc, so it stays Clang-only on a
  self-built stdlib or is taught as reading; the other four cover the course's needs.
- **K1 (RISC-V QEMU): pass.** A bare `virt` kernel built with `clang --target=riscv64` and `ld.lld`
  boots under `qemu-system-riscv64 -nographic -machine virt -bios none` and writes to the UART at
  0x10000000, then powers off through the SiFive test device. Output is deterministic across runs;
  no `-icount` needed.
- **D1 (cores and attach): pass with the launch model.** `ptrace_scope` is 1 on the shared VM, so
  GDB and LLDB cannot attach to a sibling and `gcore` of one fails. GDB launching the program itself
  works fully (breakpoints, backtrace at SIGSEGV, printing expressions), and strace works. Debugging
  lessons launch under the debugger, and a core is made with GDB's `generate-core-file` on a launched
  program, never by attaching. The core lesson does not rely on the VM's `core_pattern` (it pipes to
  systemd-coredump).
- **F1 (fuzzing): pass.** libFuzzer links and finds a planted crash once `libclang-rt-<v>-dev` is
  installed; AFL++ is present. libFuzzer with ASan is the main fuzzer; AFL++ runs with its skip
  variables where it needs them.
- **U1 (io_uring): pass.** A liburing `nop` submits and completes in the privileged node
  (`res=0`), so the io_uring lesson runs in the node, not only in the VM guest.
- **E1 (exploitation): pass, feasible.** With ASLR on (`randomize_va_space` is 2), a non-PIE,
  no-stack-protector binary keeps `win()` at a fixed address, the overflow redirects control (crashes
  at a controlled point), and rebuilding with `-fstack-protector-strong` stops it ("stack smashing
  detected"). The exact return-address offset and the stack-alignment detail that the lesson tunes
  are part of the teaching. No `setarch`/`personality()` is needed.
- **P1 (cy-tty): pass.** `cy-tty` builds a program, drives it in a tmux pane with scripted keys
  (Ctrl-Z and Enter included), and prints the screen. A canonical-mode program needs an Enter to
  deliver its line; raw-mode programs (the shell, the editor) deliver each key at once.

The seven `cy-*` graders were smoke-tested in the node: `cy-build` prints `ok` or the warning and
error flags (warnings count, so a warning-hunting task is graded by it); `cy-run` prints only the
program's stdout; `cy-test` builds the library sources with the hidden test under ASan+UBSan in a
grading copy and prints a clean `FAIL <file>:<line>` or the ASan summary; `cy-mem` names only the
non-zero valgrind findings; `cy-count` prints a deterministic instruction count; `cy-asm` prints
x86-64; `cy-tty` drives TUIs.
