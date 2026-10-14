# Rust course: from zero to pro

- **Date:** 2026-10-11
- **Status:** approved in conversation, awaiting review of this written spec
- **Changed:** 2026-10-11, at the owner's request: Neovim replaces VS Code as the editor (§4). The sections below describe Neovim; spike results from before the change say so.
- **Changed again:** 2026-10-11, at the owner's request: VS Code replaces Neovim, and the sandbox becomes Ubuntu with its own Docker. [The sandbox machine](./2026-10-11-linux-sandbox-design.md) supersedes §3's base and privileges and all of §4; the plan that carries it out rewrites those sections.
- **Since 2026-10-12:** the course runs on the Linux sandbox with its Rust add-on, and teaches VS Code in place of Neovim. §3's base and privileges and all of §4 are superseded: `docs/sandboxes.md` describes the machine and its add-ons, and `docs/superpowers/specs/2026-10-12-sandbox-addons-design.md` says why. The rest of this spec stands.
- **Depends on:** [Platform v2](./2026-09-27-platform-monorepo-design.md). This course adds a sandbox profile without Docker-in-Docker, Neovim in the sandbox shown inside the site, a per-check timeout, and Rust in the exercise editor (§6).

## Goal

Add a second course, `rust`, that takes a programmer who is new to Rust to professional level. It is built on the official documentation at doc.rust-lang.org, with the Book as its spine. Like the Docker course, every lesson explains one idea, shows it with real output, and grades the learner's own work in a sandbox. Here the work is Rust code, written in Neovim with rust-analyzer and graded by tests that the learner does not see.

The audience is the Book's: people who can already program in another language. The course is pinned to **Rust 1.99.0** (released 2026-10-01) and **edition 2024**, and every `console` block shows that toolchain's output.

## What "complete" means

Every section of the sources in the coverage map (§9) is taught by at least one lesson objective, and every lesson cites the pages it is built on in `sources`. For the Book this is every section; for the other sources it is every chapter that applies to writing Rust programs.

The following are **out of scope**: GUI and game development, web frameworks beyond a mention (the course builds servers on `std` and tokio), databases, embedded development on real hardware (an overview only, self-checked), contributing to rustc, Cargo or Clippy, and nightly-only features other than Miri and `cargo expand`.

The lessons are our own writing. The sources are MIT or Apache-2.0 licensed (the Book, Rust by Example, the Reference, the Cargo, rustc, rustdoc and rustup books, the Rustonomicon, the Edition Guide, the API Guidelines, the Async Book, the Performance Book, the CLI book and the Tokio tutorial). A lesson may adapt a short example from them and credits its source in `sources`.

## Size

| | Modules | Lessons | Exams |
| --- | --- | --- | --- |
| **Rust course** | **35** | **234** | **35** |

## Conventions

These are the Docker course's conventions, with Rust-specific additions:

- Every lesson explains one idea, shows it in `rust` and `console` blocks, then checks it with quizzes, command questions, and tasks or exercises.
- Output is real. It is captured in the sandbox image with the pinned toolchain, including compiler errors verbatim. Error codes link to the [error index](https://doc.rust-lang.org/error_codes/error-index.html).
- Every lesson has `sources` from the coverage map and `resources` for going further.
- Every task and exercise has a `solution`. `bun run verify rust/<module>` passes, and `--negative` fails every task on a clean sandbox.
- **Sandbox mode** is marked on each module, as in the Docker course: **graded**, **mixed** or **self-checked**.
- **Exams:**
  - The theory pool has at least 20 questions, 15 are drawn, the time limit is 20 minutes, and 80% passes.
  - Graded and mixed modules have 2 to 4 required practical tasks.
  - Self-checked modules have a checklist practical.
- **Projects carry across lessons**, as in the Book (the guessing game, minigrep, the web server, the capstones). A project lesson's tasks have a `setup` that creates the project as the previous lesson left it, but only when its folder does not exist yet. A learner's own work is never overwritten, and a learner who starts mid-project gets the reference state. Deleting the folder and setting up again starts over.
- **Checks never depend on timing.** Performance lessons grade what is deterministic: allocation counts, profile settings, whether bounds checks are present in the machine code.

## 1. Structure

The modules follow the Book's order, with related chapters grouped:
- patterns (Book ch. 19) join enums (ch. 6);
- object-oriented features and advanced traits, types and functions (ch. 18 and 20.2–20.4) join the abstraction part;
- unsafe Rust (ch. 20.1) opens the language-in-depth part;
- macros (ch. 20.5) get a part of their own.

| # | Part | Module | Sandbox | Main sources |
| --- | --- | --- | --- | --- |
| 1 | Getting started | `getting-started` | graded | Book 1–2, rustup book |
| 2 | Getting started | `common-concepts` | graded | Book 3, Reference (lexical structure, expressions), App. A–B |
| 3 | Ownership and data | `ownership` | graded | Book 4, Reference (memory model) |
| 4 | Ownership and data | `structs-and-methods` | graded | Book 5, App. C, std::fmt |
| 5 | Ownership and data | `enums-and-patterns` | graded | Book 6, 19, Reference (patterns) |
| 6 | Ownership and data | `modules-and-crates` | graded | Book 7, Reference (crates, names) |
| 7 | Ownership and data | `collections` | graded | Book 8, std::collections |
| 8 | Ownership and data | `error-handling` | graded | Book 9, std::error |
| 9 | Abstraction | `generics-and-traits` | graded | Book 10.1–10.2, std::convert, Reference (generics, traits) |
| 10 | Abstraction | `lifetimes` | graded | Book 10.3, Reference (lifetime elision) |
| 11 | Abstraction | `closures-and-iterators` | graded | Book 13, std::iter |
| 12 | Abstraction | `smart-pointers` | graded | Book 15, std::rc, std::cell, Reference (destructors) |
| 13 | Abstraction | `trait-objects-and-advanced-traits` | graded | Book 18, 20.2–20.4, Reference (trait objects) |
| 14 | Testing and Cargo | `testing` | graded | Book 11, rustdoc book (doc tests), rustc book (coverage) |
| 15 | Testing and Cargo | `project-minigrep` | graded | Book 12, 13.3 |
| 16 | Testing and Cargo | `cargo-in-depth` | graded | Book 14, Cargo book |
| 17 | Concurrency and async | `concurrency` | graded | Book 16, std::sync, Nomicon (concurrency) |
| 18 | Concurrency and async | `async-fundamentals` | graded | Book 17, Async Book |
| 19 | Concurrency and async | `tokio` | graded | Tokio tutorial, Async Book |
| 20 | Concurrency and async | `project-web-server` | graded | Book 21 |
| 21 | Macros | `declarative-macros` | graded | Book 20.5, Reference (macros by example) |
| 22 | Macros | `procedural-macros` | graded | Book 20.5, Reference (procedural macros) |
| 23 | The language in depth | `types-and-layout` | graded | Reference (type system, layout, const eval), Nomicon (data layout, conversions) |
| 24 | The language in depth | `advanced-lifetimes` | graded | Nomicon (ownership), Reference (subtyping, destructors), Edition Guide 2024 |
| 25 | The language in depth | `unsafe-rust` | graded | Book 20.1, Nomicon, Reference (unsafety, inline assembly) |
| 26 | The language in depth | `ffi` | mixed | Nomicon (FFI), Reference (ABI, linkage), rustc book |
| 27 | The language in depth | `editions-and-stability` | graded | Edition Guide, Book App. E and G |
| 28 | Tooling and production | `tooling` | mixed | rustfmt, Clippy book, rustdoc book, rustc book |
| 29 | Tooling and production | `performance` | graded | Performance Book, Cargo book (profiles, timings), rustc book (PGO) |
| 30 | Tooling and production | `api-design` | graded | API Guidelines, Cargo book (SemVer) |
| 31 | Tooling and production | `cli-and-io` | graded | CLI book, std::io, std::fs, std::process |
| 32 | Tooling and production | `wasm-and-no-std` | mixed | rustc book (targets), Nomicon (beneath std), rustup book |
| 33 | Capstones | `capstone-cli` | graded | everything before |
| 34 | Capstones | `capstone-async-service` | graded | everything before |
| 35 | Capstones | `capstone-unsafe` | graded | everything before |

## 2. Modules

### 1 · `getting-started`

**Outcome:** Install and manage Rust toolchains, build and run programs with Cargo, read the compiler's messages, and work in Neovim with rust-analyzer.

| Lesson | Objective |
| --- | --- |
| `what-rust-is` | Compile hello world with `rustc` alone, run it, and map what rustc, Cargo, std, crates.io and rustup each do, and what Rust guarantees without a garbage collector. |
| `rustup-and-toolchains` | Manage toolchains with rustup: channels, components, profiles, targets, overrides, `rust-toolchain.toml` and the proxies, and read `rustup show`. |
| `hello-cargo` | Create a package with `cargo new`, read `Cargo.toml`, `Cargo.lock`, `src/main.rs` and `target/` file by file, and use `build`, `run`, `check`, `clean` and `--release`. |
| `the-editor` | Use Neovim with rust-analyzer in the sandbox: modes and moving around, the file explorer and the picker, diagnostics, code actions, hover, go to definition, rename, inlay hints and format on save. |
| `reading-compiler-errors` | Read a diagnostic part by part (code, spans, labels, notes, help), look a code up with `rustc --explain`, and fix five common errors from the message alone. |
| `guessing-game` | Build the Book's guessing game: read standard input, add the `rand` crate, compare with `match`, loop until the guess is right, and survive bad input. |
| `docs-and-dependencies` | Add and remove crates with `cargo add` and `cargo remove`, read their docs with `cargo doc --open`, and find answers in std's documentation offline with `rustup doc`. |

### 2 · `common-concepts`

**Outcome:** Use variables, types, functions, comments and control flow as rustc checks them, including integer overflow, numeric conversions and Rust's expression grammar.

| Lesson | Objective |
| --- | --- |
| `variables-and-mutability` | Declare bindings, make them mutable, shadow them, and tell `const` from `static` and `let` from `let mut` by the errors rustc gives. |
| `scalar-types` | Use every integer and float type, `bool` and `char`, write literals in every base with suffixes and separators, and predict overflow in debug and release builds with the `wrapping_`, `checked_`, `saturating_` and `overflowing_` methods. |
| `compound-types` | Build, index and destructure tuples and arrays, and read the runtime panic for an index out of bounds against the compile-time error for a constant one. |
| `numeric-conversions` | Convert numbers with `as` (truncation, sign changes, saturating float casts), with `From`, `TryFrom` and their `Into` forms, and parse strings with `parse::<T>()`. |
| `functions-and-comments` | Write functions with parameters and return types, tell statements from expressions, return a block's last expression, and write line, block and doc comments. |
| `control-flow` | Use `if` as an expression, `loop` with `break` values, `while`, `for` over ranges and collections, and loop labels. |
| `expressions-and-syntax` | Read Rust's syntax as the Reference defines it: keywords and raw identifiers, tokens and literals, operator precedence, block and assignment expressions, and destructuring assignment. |

### 3 · `ownership`

**Outcome:** Predict moves, copies, borrows and drops in any program, and fix borrow-checker errors without cloning everything.

| Lesson | Objective |
| --- | --- |
| `stack-and-heap` | Show where values live: stack frames, the heap allocations behind `Box`, `String` and `Vec`, sizes from `size_of`, and a `String`'s pointer, length and capacity. |
| `ownership-rules` | Apply the three ownership rules: moves on assignment and calls, `Copy` types, `clone`, and drop at the end of scope, traced with a `Drop` impl that prints. |
| `references-and-borrowing` | Borrow with `&` and `&mut`, follow the rule of one writer or many readers, and fix E0499, E0502 and E0506. |
| `borrow-scopes` | Predict where a borrow ends under non-lexical lifetimes, use two-phase borrows such as `v.push(v.len())`, and restructure code the checker rejects. |
| `dangling-references` | See why rustc refuses dangling references (E0106, E0515, E0597) and return owned values instead. |
| `slices` | Use string and array slices and ranges, take `&str` rather than `&String` as a parameter, and read the panic for slicing inside a character. |
| `ownership-in-apis` | Pass and return ownership through functions, take `self`, `&self` or `&mut self`, and choose between borrowing, moving and cloning in a signature. |

### 4 · `structs-and-methods`

**Outcome:** Model data with structs, implement methods and associated functions, derive the standard traits, and format values for people and for debugging.

| Lesson | Objective |
| --- | --- |
| `defining-structs` | Define named, tuple and unit structs, use field init shorthand and struct update syntax, and see which fields an update moves. |
| `a-program-with-structs` | Refactor the Book's rectangle program from variables to a tuple to a struct, and print it with `{:?}`, `{:#?}` and `dbg!`. |
| `methods-and-associated-functions` | Write methods with each receiver and associated functions such as constructors, call them with automatic referencing, and split `impl` blocks. |
| `derivable-traits` | Derive `Debug`, `Clone`, `Copy`, `PartialEq`, `Eq`, `PartialOrd`, `Ord`, `Hash` and `Default`, and read why a derive is refused. |
| `invariants-and-privacy` | Keep fields private behind constructors and getters so a struct's invariants hold, and decide whether a struct owns its data or borrows it. |
| `formatting-and-display` | Implement `Display`, use the full format syntax (width, fill, alignment, precision, sign, named and positional arguments, captured identifiers), and write into strings with `write!`. |

### 5 · `enums-and-patterns`

**Outcome:** Model alternatives with enums and `Option`, and use every kind of pattern Rust has, wherever patterns are allowed.

| Lesson | Objective |
| --- | --- |
| `defining-enums` | Define enums with unit, tuple and struct variants, give them methods, and set explicit discriminants. |
| `option` | Replace null with `Option`, and use `map`, `and_then`, `unwrap_or`, `ok_or`, `take`, `as_ref` and `?` on it. |
| `match` | Write exhaustive matches, bind values in arms, use `_` and catch-all arms, and fix E0004 for a missing variant. |
| `if-let-and-let-else` | Use `if let`, `else if let`, `let...else`, `while let` and let chains, and know when each reads better than `match`. |
| `pattern-places-and-refutability` | Find every place a pattern appears (`let`, parameters, `for`, closures, `match`, `if let`) and tell refutable from irrefutable patterns by the errors. |
| `pattern-syntax` | Use literal, range, `|`, struct, enum, tuple, slice and reference patterns, `..`, `@` bindings, match guards, and the default binding modes. |
| `modeling-with-enums` | Model a state machine and a command parser with enums so that invalid states do not compile. |

### 6 · `modules-and-crates`

**Outcome:** Organize code into packages, crates and modules, control visibility, and lay out files the way Cargo and rustc expect.

| Lesson | Objective |
| --- | --- |
| `packages-and-crates` | Tell packages, binary crates and library crates apart, build a package with a library and several binaries, and know what a crate root and its inner attributes are. |
| `modules-and-privacy` | Define modules, read the module tree, and control access with `pub`, `pub(crate)`, `pub(super)` and `pub(in path)`. |
| `paths` | Refer to items with absolute and relative paths, `crate::`, `self::` and `super::`, and fix E0433 and E0603. |
| `use-and-re-exports` | Bring paths into scope with `use`, `as`, nested and glob imports, and re-export with `pub use` to shape a public API. |
| `modules-in-files` | Split modules into files and folders (`name.rs` against `name/mod.rs`) and read what rustc looks for when a file is missing. |
| `preludes-and-name-resolution` | Know what the std and edition preludes bring in, how namespaces let a type and a function share a name, and how `extern crate` and paths are resolved. |

### 7 · `collections`

**Outcome:** Choose and use std's collections, handle UTF-8 text correctly, and use the entry API.

| Lesson | Objective |
| --- | --- |
| `vectors` | Create, grow, read and iterate vectors, read the borrow error for pushing while holding a reference, and store several types through an enum. |
| `vec-in-depth` | Use capacity, `reserve`, `retain`, `dedup`, `drain`, `sort_by_key`, `binary_search`, `chunks` and `windows`, and watch reallocations happen. |
| `strings-and-utf8` | Build and concatenate `String`s, see why indexing a string is refused, and walk its bytes and chars. |
| `string-apis` | Use `split`, `trim`, `find`, `replace`, `parse`, `char_indices` and case conversion, and convert between `String`, `&str`, `Vec<u8>` and `char`. |
| `hash-maps` | Insert, read, update and iterate `HashMap`s, count and group with the entry API, and know who owns an inserted key. |
| `other-collections` | Use `BTreeMap`, `HashSet`, `BTreeSet`, `VecDeque` and `BinaryHeap`, and pick a collection by the cost of its operations. |
| `keys-hashing-and-ordering` | Implement `Hash`, `Eq` and `Ord` consistently for map keys, and see what a map does when they disagree. |

### 8 · `error-handling`

**Outcome:** Choose between panics and `Result`, propagate errors with `?`, design error types, and use thiserror and anyhow the way libraries and applications do.

| Lesson | Objective |
| --- | --- |
| `panic` | Trigger panics, read the message and `RUST_BACKTRACE` output, and choose unwinding or abort in the profile. |
| `result` | Handle `Result` with `match`, `unwrap`, `expect`, `unwrap_or_else` and `map_err`, and read the `#[must_use]` warning. |
| `question-mark` | Propagate errors with `?`, see the `From` conversion it performs, use it in a `main` that returns `Result`, and use it on `Option`. |
| `custom-error-types` | Write an error enum with `Display`, `Error`, `From` impls and a `source()` chain. |
| `box-dyn-error` | Use `Box<dyn Error + Send + Sync>`, downcast it, and know when erasing the type is the right call. |
| `thiserror-and-anyhow` | Derive a library's errors with thiserror, and add context to an application's errors with anyhow. |
| `panic-or-result` | Decide between `panic!` and `Result` for examples, tests, broken invariants and user input, and encode guarantees in types instead. |

### 9 · `generics-and-traits`

**Outcome:** Write generic functions and types, define and implement traits, and use bounds to say exactly what generic code needs.

| Lesson | Objective |
| --- | --- |
| `generic-types` | Write generic functions, structs, enums and methods, and see monomorphization in the compiled binary. |
| `defining-traits` | Define traits with required and default methods, implement them for your types, and call them through generic code. |
| `trait-bounds-and-impl-trait` | Constrain generics with bounds and `where` clauses, and use `impl Trait` in argument and return position. |
| `blanket-impls-and-coherence` | Write blanket impls, and explain the orphan rule and coherence errors E0117 and E0119. |
| `conversion-traits` | Implement `From`, `TryFrom`, `AsRef`, `AsMut`, `Borrow` and `ToOwned`, and use them for flexible parameters. |
| `common-std-traits` | Implement `Default`, `Clone`, `PartialEq`, `Eq`, `PartialOrd`, `Ord`, `Hash` and `FromStr` correctly, with the laws each must keep. |
| `const-generics` | Use const generic parameters for array lengths and know their current limits. |

### 10 · `lifetimes`

**Outcome:** Annotate lifetimes where the compiler needs them, read lifetime errors, and design APIs around borrowed data.

| Lesson | Objective |
| --- | --- |
| `why-lifetimes` | See why a function that returns a reference needs a lifetime (E0106) and what the annotation promises. |
| `lifetime-annotations` | Annotate functions, read `'a` as a region of code, and fix E0597 and E0515 by changing the API, not by adding annotations. |
| `elision-rules` | Apply the three elision rules to predict any signature's lifetimes, methods with `&self` included. |
| `structs-with-references` | Hold references in structs, write their `impl` blocks, and know when to own the data instead. |
| `static` | Tell `&'static str` from `T: 'static`, and fix "borrowed value does not live long enough" when spawning threads. |
| `lifetime-bounds` | Use several lifetime parameters, `T: 'a` bounds, and lifetimes on traits and impls. |

### 11 · `closures-and-iterators`

**Outcome:** Write closures and iterator pipelines fluently, implement `Iterator`, and know what they cost.

| Lesson | Objective |
| --- | --- |
| `closures` | Write closures, capture by reference, by mutable reference or by move, and read the capture errors. |
| `fn-traits` | Tell `Fn`, `FnMut` and `FnOnce` apart, accept closures as parameters, and return them as `impl Fn` or `Box<dyn Fn>`. |
| `iterator-trait` | Implement `Iterator` for your own type, and use `iter`, `iter_mut` and `into_iter` on collections. |
| `adapters` | Chain `map`, `filter`, `filter_map`, `flat_map`, `enumerate`, `zip`, `take_while`, `skip`, `rev`, `peekable` and `scan`. |
| `consumers-and-collect` | Consume iterators with `sum`, `count`, `fold`, `min_by_key`, `any`, `all`, `position` and `find`, and `collect` into `Vec`, `HashMap`, `String` and `Result`. |
| `more-iterator-tools` | Use `DoubleEndedIterator`, `ExactSizeIterator`, `iter::from_fn`, `successors`, `once`, `chain`, and `IntoIterator` for your own types. |
| `loops-vs-iterators` | Compare a loop and an iterator chain in a release build down to the machine code, and know when iterators cost nothing. |

### 12 · `smart-pointers`

**Outcome:** Use `Box`, `Rc`, `Cell`, `RefCell`, the once-cells and `Cow`, implement `Deref` and `Drop`, and avoid leaks from reference cycles.

| Lesson | Objective |
| --- | --- |
| `box` | Put values on the heap with `Box` and build a recursive type, fixing E0072. |
| `deref` | Implement `Deref` and `DerefMut`, follow deref coercion through calls, and know where it does not apply. |
| `drop` | Implement `Drop`, predict the drop order of locals, fields and temporaries, and drop early with `drop`. |
| `rc` | Share ownership with `Rc`, read its counts, and see why it is not `Send`. |
| `refcell` | Mutate through shared references with `Cell` and `RefCell`, read the `BorrowMutError` panic, and combine `Rc<RefCell<T>>`. |
| `reference-cycles` | Leak memory with an `Rc` cycle, find it with strong and weak counts, and fix a tree with `Weak`. |
| `once-lazy-and-cow` | Initialize once with `OnceCell`, `OnceLock`, `LazyCell` and `LazyLock`, and avoid copies with `Cow`. |

### 13 · `trait-objects-and-advanced-traits`

**Outcome:** Use dynamic dispatch, and every advanced trait, type and function feature in the Book.

| Lesson | Objective |
| --- | --- |
| `trait-objects` | Store values of different types behind `dyn Trait` in `Box`, `&` and `Vec`, and weigh dynamic dispatch against generics. |
| `dyn-compatibility` | Know which traits can be trait objects, read E0038, and keep a trait usable with `where Self: Sized`. |
| `oop-patterns` | Relate objects, encapsulation and inheritance to Rust's structs and traits, implement the Book's blog post workflow with trait objects, then with types that encode its states, and compare the two. |
| `associated-types-and-operators` | Use associated types and default type parameters, and overload operators with `std::ops`. |
| `disambiguation-and-supertraits` | Call methods with fully qualified syntax, require supertraits, and implement external traits on external types with the newtype pattern. |
| `advanced-types` | Use type aliases, the never type `!`, dynamically sized types and `?Sized` bounds. |
| `advanced-functions-and-closures` | Pass function pointers, tell function items from `fn` pointer types, and return closures. |

### 14 · `testing`

**Outcome:** Write unit, integration, doc and property tests, control how they run, and test programs that use files and processes.

| Lesson | Objective |
| --- | --- |
| `writing-tests` | Write `#[test]` functions with `assert!`, `assert_eq!` and `assert_ne!`, custom messages, `#[should_panic(expected = …)]`, and tests that return `Result`. |
| `running-tests` | Run tests by name, on one thread, with output shown, ignored and included-ignored, and read `cargo test`'s report and exit status. |
| `test-organization` | Put unit tests in `#[cfg(test)]` modules, test private functions, write integration tests in `tests/`, and share helpers through `tests/common/mod.rs`. |
| `doc-tests` | Write doc tests, hide setup lines, use `ignore`, `no_run`, `should_panic` and `compile_fail`, and run only the doc tests. |
| `property-testing` | Write property tests with proptest, read a shrunk failing case, and choose properties worth testing. |
| `testing-programs` | Test file and process behaviour with temporary directories and by running the built binary from an integration test, keeping tests hermetic. |
| `coverage-and-test-doubles` | Replace dependencies with test doubles through traits, and measure coverage with `-C instrument-coverage` and llvm-tools. |

### 15 · `project-minigrep`

**Outcome:** Build the Book's command-line search tool test-first, with modular code and clean error handling.

| Lesson | Objective |
| --- | --- |
| `arguments-and-files` | Read command-line arguments with `std::env::args` and a file with `fs::read_to_string`. |
| `refactoring` | Move the logic into a library with a `Config` type and a `run` function that returns `Result`. |
| `tdd-search` | Develop the `search` function test-first. |
| `environment-variables` | Add case-insensitive search switched by an environment variable. |
| `stderr-and-exit-codes` | Print errors to standard error and exit with a non-zero status. |
| `minigrep-with-iterators` | Rewrite `Config::build` and `search` with iterators, as the Book's chapter 13 does. |

### 16 · `cargo-in-depth`

**Outcome:** Use Cargo the way large projects do: profiles, dependencies, resolution, features, workspaces, build scripts, registries and publishing.

| Lesson | Objective |
| --- | --- |
| `release-profiles` | Customize the dev and release profiles (`opt-level`, `debug`, `lto`, `codegen-units`, `panic`, `strip`), add a custom profile, and override profiles per package. |
| `dependencies` | Specify dependencies by version requirement, git and path, add dev-, build- and target-specific dependencies, and patch or override one. |
| `lockfile-and-resolution` | Read `Cargo.lock`, update with `cargo update -p` and `--precise`, read `cargo tree` with `-d` and `-i`, and predict SemVer resolution and the MSRV-aware resolver. |
| `features` | Define features and optional dependencies, choose default features, and predict feature unification across a build. |
| `workspaces` | Build a workspace with one lockfile and target directory, workspace dependencies, and inherited package settings. |
| `build-scripts` | Write a `build.rs` that generates code, sets `cfg` flags, prints `rerun-if-changed`, and links a native library. |
| `registries-and-publishing` | Package and publish crates to the sandbox's own registry with complete metadata, yank a version, and vendor dependencies with source replacement. |
| `install-subcommands-and-config` | Install binaries with `cargo install`, extend Cargo with a `cargo-*` subcommand, read `cargo metadata`, and configure Cargo with `.cargo/config.toml` and environment variables. |

### 17 · `concurrency`

**Outcome:** Write correct multithreaded code with threads, channels, locks and atomics, and explain `Send` and `Sync`.

| Lesson | Objective |
| --- | --- |
| `threads` | Spawn and join threads, move data in with `move` closures (E0373), and borrow from the stack with scoped threads. |
| `message-passing` | Send values over `mpsc` channels from several producers, iterate the receiver, and handle disconnection. |
| `shared-state` | Share state with `Arc<Mutex<T>>` and `RwLock`, read lock poisoning, and avoid deadlocks. |
| `send-and-sync` | Explain `Send` and `Sync`, read E0277 for an `Rc` sent across threads, and know which std types are which. |
| `atomics-and-memory-ordering` | Use atomic types with `Relaxed`, `Acquire`, `Release` and `SeqCst`, and show why the ordering matters. |
| `condvars-barriers-and-park` | Coordinate threads with `Condvar`, `Barrier`, `OnceLock` and `thread::park`. |
| `rayon` | Parallelize iterators with rayon, and use `join` and `scope` for divide-and-conquer work. |

### 18 · `async-fundamentals`

**Outcome:** Explain futures, async/await, pinning and executors, and write async code that is correct about blocking and cancellation.

| Lesson | Objective |
| --- | --- |
| `futures-and-async-syntax` | Write async functions, blocks and closures, await them, and show that futures are lazy. |
| `concurrency-with-async` | Run futures concurrently with `join` and `select`, over any number of futures, spawn tasks, and choose between threads and tasks. |
| `streams` | Consume and produce streams, async iterators in sequence. |
| `the-future-trait` | Implement `Future` by hand, return `Poll`, use the `Waker`, and see an `async fn` as the state machine rustc generates. |
| `pinning` | Explain why futures need `Pin`, use `Box::pin` and `pin!`, and implement `Unpin` knowingly. |
| `build-an-executor` | Write a small single-threaded executor with a task queue and wakers. |
| `blocking-cancellation-and-starvation` | Keep blocking calls off the executor, know what dropping a future does, write cancellation-safe code, and avoid starving other tasks. |
| `async-traits-and-send` | Use `async fn` in traits and return-position `impl Trait`, and fix futures that are not `Send`. |

### 19 · `tokio`

**Outcome:** Build networked async services with tokio: tasks, shared state, channels, I/O, framing, `select!` and graceful shutdown.

| Lesson | Objective |
| --- | --- |
| `hello-tokio` | Start a runtime with `#[tokio::main]`, choose the runtime flavour and worker count, and run the tutorial's first client. |
| `spawning` | Spawn tasks, move data into them, await `JoinHandle`s, and read the `'static` and `Send` errors. |
| `shared-state` | Share state across tasks with std and tokio mutexes, and choose between them. |
| `channels` | Coordinate tasks with `mpsc`, `oneshot`, `broadcast` and `watch` channels. |
| `async-io` | Read and write sockets with `AsyncRead` and `AsyncWrite`, split a stream, and copy between streams. |
| `framing` | Parse a protocol from a byte stream with a buffer and the `bytes` crate. |
| `select-and-streams` | Race branches with `tokio::select!`, add timeouts and test them with paused time, and process streams. |
| `graceful-shutdown` | Shut down on Ctrl-C with a cancellation token, track tasks with `JoinSet`, and drain work before exiting. |

### 20 · `project-web-server`

**Outcome:** Build the Book's multithreaded web server, then an async version, with graceful shutdown and limits.

| Lesson | Objective |
| --- | --- |
| `single-threaded-server` | Listen on TCP, read an HTTP request line, and answer with a page or a 404. |
| `thread-pool` | Design and build a `ThreadPool` whose workers take jobs from a channel. |
| `graceful-shutdown` | Implement `Drop` for the pool so that it finishes jobs and joins its workers. |
| `async-server` | Rewrite the server on tokio and compare the two designs. |
| `limits-and-timeouts` | Cap request size and connections, add read timeouts, and test them with a slow client. |

### 21 · `declarative-macros`

**Outcome:** Write `macro_rules!` macros with every fragment type and repetition, and debug their expansion.

| Lesson | Objective |
| --- | --- |
| `macro-basics` | Write `macro_rules!` with patterns and transcribers, invoke it with `()`, `[]` and `{}`, and read the expansion with `cargo expand`. |
| `fragment-specifiers` | Use every fragment specifier and the follow-set rules that limit what may come after each. |
| `repetition` | Repeat with `$(…),*`, `+` and `?`, nest repetitions, and count. |
| `hygiene-and-scoping` | Explain hygiene, use `$crate`, and control macro scope with textual order and `#[macro_export]`. |
| `macro-patterns` | Use internal rules, TT munchers and push-down accumulation, and stay inside the recursion limit. |

### 22 · `procedural-macros`

**Outcome:** Write derive, attribute and function-like procedural macros with syn and quote, with good errors and tests.

| Lesson | Objective |
| --- | --- |
| `proc-macro-crates` | Create a `proc-macro` crate, receive a `TokenStream`, and print the tokens it holds. |
| `derive-macros` | Write a derive macro with syn and quote that handles generics. |
| `attribute-macros` | Write an attribute macro that wraps a function. |
| `function-like-macros` | Write a function-like macro that parses its own syntax. |
| `spans-and-errors` | Report errors at the right spans with `syn::Error` and `compile_error!`. |
| `testing-macros` | Test expansions and error messages with trybuild. |

### 23 · `types-and-layout`

**Outcome:** Predict the size, alignment and layout of any type, convert between types correctly, and use `std::mem` and const evaluation.

| Lesson | Objective |
| --- | --- |
| `size-and-alignment` | Measure `size_of` and `align_of`, find padding, and see fields reordered under `repr(Rust)`. |
| `repr-attributes` | Use `repr(C)`, `repr(transparent)`, `repr(packed)`, `repr(align)` and primitive representations for enums. |
| `niches-and-zsts` | Show the niche optimization in `Option<&T>` and `Option<Box<T>>`, and use zero-sized and empty types. |
| `dsts-and-fat-pointers` | Measure the fat pointers of slices, `str` and `dyn Trait`, and build a custom dynamically sized type. |
| `conversions-in-depth` | Know every coercion site and unsizing coercion, how the dot operator auto-references and dereferences, the full table of `as` casts, and why `transmute` is a last resort. |
| `mem-functions` | Use `mem::swap`, `replace`, `take`, `forget`, `discriminant` and `ManuallyDrop`. |
| `numbers-in-memory` | Show two's complement and endianness with `to_le_bytes`, read float bits, and compare floats with `total_cmp`. |
| `const-evaluation` | Write `const fn`s, constant items and inline `const` blocks, and know what const evaluation allows and when it runs. |

### 24 · `advanced-lifetimes`

**Outcome:** Reason about subtyping, variance, higher-ranked bounds and drop check, and fix the hardest lifetime errors.

| Lesson | Objective |
| --- | --- |
| `subtyping-and-variance` | Explain covariance, contravariance and invariance, and see invariance reject an assignment through `&mut T`. |
| `higher-ranked-bounds` | Write `for<'a>` bounds for closures and traits that take references. |
| `drop-check` | See drop check reject a struct, and fix it by ordering fields or with `PhantomData`. |
| `phantom-data` | Use `PhantomData` to express ownership, variance and unused type parameters. |
| `borrow-checker-limits` | Work around what the checker cannot see: disjoint fields, `split_at_mut`, the get-or-insert problem, and unbounded lifetimes from raw pointers. |
| `temporaries-and-scopes` | Predict temporary lifetimes, lifetime extension, and the 2024 edition's scopes for `if let` and tail expressions. |
| `impl-trait-captures` | Know which lifetimes `impl Trait` captures in edition 2024, and narrow them with `use<..>`. |

### 25 · `unsafe-rust`

**Outcome:** Write unsafe code that is sound: use its five abilities, avoid undefined behaviour, follow the aliasing rules, and prove code with Miri.

| Lesson | Objective |
| --- | --- |
| `unsafe-superpowers` | Use the five things `unsafe` allows, and show what it does not turn off. |
| `raw-pointers` | Create and dereference raw pointers, use `ptr::read`, `write` and `copy`, offset arithmetic, and null and dangling pointers. |
| `undefined-behavior` | Recognize the behaviours the Reference calls undefined, and catch them with Miri. |
| `aliasing-and-miri` | Explain the aliasing model behind Stacked and Tree Borrows, and run Miri on code that breaks it. |
| `safe-abstractions` | Wrap unsafe code in a safe API with `SAFETY` comments, like `split_at_mut`, and keep it sound when a panic unwinds or a value leaks. |
| `uninitialized-memory` | Use `MaybeUninit` correctly, and know how drop flags track initialization. |
| `unsafe-traits-unions-and-statics` | Implement `Send` and `Sync` by hand, use unions, and replace `static mut` with safe alternatives. |
| `inline-assembly` | Write inline assembly with `asm!` for the sandbox's architecture, and know its operand and safety rules. |
| `implementing-vec` | Implement a simplified `Vec` with raw allocation, as the Rustonomicon does, and test it under Miri. |

### 26 · `ffi`

**Outcome:** Call C from Rust and Rust from C safely, with correct ownership, strings, callbacks and panics across the boundary.

| Lesson | Objective |
| --- | --- |
| `calling-c` | Declare C functions in an `unsafe extern "C"` block, link a C library, and call it. |
| `building-c-with-cc` | Compile C sources from `build.rs` with the cc crate. |
| `rust-from-c` | Export functions with `#[unsafe(no_mangle)] extern "C"`, build a `cdylib` and a `staticlib`, and generate a header with cbindgen. |
| `strings-and-ownership` | Pass strings with `CString` and `CStr`, and hand ownership across with `Box::into_raw` and `from_raw`. |
| `callbacks-and-panics` | Pass Rust callbacks to C, and stop panics at the boundary with `catch_unwind` or `extern "C-unwind"`. |
| `bindgen` | Generate bindings for a C header with bindgen (an `optional` task, because bindgen needs libclang). |

### 27 · `editions-and-stability`

**Outcome:** Understand editions, migrate code between them, and manage MSRV, stability and nightly features.

| Lesson | Objective |
| --- | --- |
| `what-editions-are` | Explain editions, set one per crate, and build a project that mixes editions. |
| `editions-2015-to-2021` | Walk the 2018 and 2021 changes: the path and module changes, `dyn`, disjoint closure captures, `IntoIterator` for arrays and the prelude additions. |
| `edition-2024` | Walk every 2024 change: the language (lifetime capture, `if let` and tail-expression scopes, match ergonomics reservations, unsafe extern blocks and attributes, `static mut` references, never type fallback, macro fragment specifiers, the reserved `gen` keyword and syntax), the standard library (prelude additions, `Box<[T]>` iteration, unsafe `set_var`), Cargo, rustdoc and rustfmt's style edition. |
| `migrating-with-cargo-fix` | Migrate a crate with `cargo fix --edition` and review what it changed. |
| `msrv-and-stability` | Set `rust-version`, use the MSRV-aware resolver, and explain Rust's stability promise and release train. |
| `nightly-and-unstable` | Use a nightly toolchain, turn on a feature gate, and know the role of the Unstable Book. |

### 28 · `tooling`

**Outcome:** Use rustfmt, Clippy, rustdoc, rustc's options, a debugger and tracing like a professional.

| Lesson | Objective |
| --- | --- |
| `rustfmt` | Format with rustfmt, configure `rustfmt.toml`, and check formatting in CI. |
| `clippy` | Run Clippy, choose lint groups, configure lints in `Cargo.toml`'s `[lints]` and in `clippy.toml`, and allow a lint with a reason. |
| `rustc-lints-and-flags` | Use lint levels and diagnostic attributes, `-C` codegen options, `--emit`, `--print`, `RUSTFLAGS`, path remapping and the exploit mitigations rustc offers. |
| `writing-documentation` | Write doc comments with sections, examples and intra-doc links, crate-level docs and re-exports, and fix rustdoc's lints. |
| `debugging` | Debug with rust-gdb, in the terminal and through Neovim's `:Termdebug`, and with rust-lldb: breakpoints, stepping, inspecting variables and backtraces. |
| `logging-and-tracing` | Instrument code with the `log` facade and with `tracing` spans, events and subscribers. |
| `conditional-compilation` | Use `cfg` attributes and `cfg!`, target-specific code, and `check-cfg`. |

### 29 · `performance`

**Outcome:** Measure before optimizing, then make Rust code faster with benchmarks, build settings, profilers and the Performance Book's techniques.

| Lesson | Objective |
| --- | --- |
| `benchmarking` | Write criterion benchmarks, read their statistics, and keep the optimizer honest with `black_box`. |
| `build-configuration` | Tune `opt-level`, LTO, codegen units, `panic = "abort"`, `target-cpu` and profile-guided optimization, and measure each. |
| `profiling` | Profile CPU time with Valgrind's callgrind and cachegrind, and heap use with dhat. |
| `heap-allocations` | Find and remove allocations with `with_capacity`, reused buffers and `Cow`, count them with a counting global allocator, and swap the global allocator. |
| `inlining-bounds-and-machine-code` | Control inlining, remove bounds checks safely, and confirm both in the generated assembly. |
| `std-types-hashing-and-io` | Choose faster hashers and the right std types, and buffer and lock standard I/O. |
| `compile-times` | Measure compile time with `cargo build --timings`, and reduce it with fewer and lighter dependencies and better profile settings. |

### 30 · `api-design`

**Outcome:** Design crates that follow the Rust API Guidelines and can evolve without breaking their users.

| Lesson | Objective |
| --- | --- |
| `naming-and-conventions` | Apply the naming guidelines: casing, `as_`, `to_` and `into_` conversions, iterator methods and getters. |
| `interoperability` | Implement the common traits and conversions, keep types `Send` and `Sync` where possible, and offer serde support behind a feature. |
| `flexibility-and-predictability` | Use builders and newtypes, take generic parameters where they help, and return the types callers can use. |
| `type-safety` | Make invalid states unrepresentable, and use the typestate pattern for multi-step APIs. |
| `dependability-and-debuggability` | Validate arguments, document errors and panics, and give every public type a useful `Debug`. |
| `future-proofing-and-semver` | Use sealed traits, `#[non_exhaustive]` and private fields, follow Cargo's SemVer rules, check a release with cargo-semver-checks, and meet the guidelines' necessities: stable public dependencies and a permissive licence. |

### 31 · `cli-and-io`

**Outcome:** Build robust command-line programs: arguments, files, paths, standard streams, child processes, exit codes, signals and configuration.

| Lesson | Objective |
| --- | --- |
| `clap` | Parse arguments with clap's derive API, with subcommands, defaults, validation and generated help. |
| `files-and-paths` | Work with `Path`, `PathBuf` and `OsStr`, file system operations, metadata, permissions and directory walking. |
| `io-traits-and-buffering` | Use `Read`, `Write` and `BufRead`, `BufReader` and `BufWriter`, and locked standard streams. |
| `serde` | Serialize and deserialize JSON and TOML with serde's derives and attributes. |
| `processes-and-environment` | Run child processes with `std::process::Command`, connect pipes, read exit statuses, and pass environment variables. |
| `signals-exit-codes-and-output` | Handle Ctrl-C, choose exit codes, and write output for people (colour, progress) and for machines (JSON). |
| `config-and-distribution` | Load configuration files, generate a man page and shell completions, and ship the tool with `cargo install` and a static musl binary. |

### 32 · `wasm-and-no-std`

**Outcome:** Build Rust for targets without an operating system: `no_std` libraries and WebAssembly.

| Lesson | Objective |
| --- | --- |
| `targets-and-cross-compilation` | Add targets with rustup and cross-compile, including a static musl binary. |
| `no-std-libraries` | Write a `#![no_std]` library on `core` and `alloc`, and see what `std` adds on top. |
| `wasm-with-wasi` | Compile to `wasm32-wasip2` and run the module with wasmtime. |
| `wasm-in-the-browser` | Build a browser module with wasm-bindgen (shown in `console` blocks, with an `optional` task). |
| `embedded-overview` | Map the embedded landscape: PACs, HALs, `cortex-m-rt`, probe-rs and the Embedded Book (self-checked). |

### 33 · `capstone-cli`

**Outcome:** Deliver a complete command-line tool from a written spec: design, tests, documentation, a lint-clean build, a release build and a published crate.

| Lesson | Objective |
| --- | --- |
| `spec-and-design` | Read the tool's spec and plan its crates, modules, types and errors. |
| `core-library` | Implement the library test-first against the spec's examples. |
| `cli-layer` | Add the clap interface, configuration and output formats. |
| `errors-and-exit-codes` | Map every failure to a message and an exit code, and test them. |
| `tests-and-docs` | Reach the coverage the spec asks for, write the docs, and pass Clippy with `-D warnings`. |
| `release-and-publish` | Tune the release profile and publish to the sandbox's registry. |

### 34 · `capstone-async-service`

**Outcome:** Build a tokio key-value server with a wire protocol, persistence, limits, graceful shutdown, tracing and integration tests.

| Lesson | Objective |
| --- | --- |
| `protocol-and-framing` | Implement the spec's wire protocol with a framed codec and its tests. |
| `server-core` | Accept connections and serve commands from shared state. |
| `persistence` | Persist data with an append-only log and recover it on start. |
| `concurrency-and-limits` | Cap connections and request sizes, and add timeouts. |
| `shutdown-and-observability` | Shut down gracefully, and instrument the server with tracing. |
| `client-and-integration-tests` | Write a client crate and integration tests that start a real server. |

### 35 · `capstone-unsafe`

**Outcome:** Build a data structure with unsafe internals, prove it with Miri, and expose it to C.

| Lesson | Objective |
| --- | --- |
| `design-and-invariants` | Choose the structure from the spec and write down its invariants. |
| `unsafe-core` | Implement the core with raw pointers and allocation. |
| `safe-api-and-iterators` | Wrap the core in a safe API with iterators. |
| `arc-by-hand` | Implement a minimal `Arc` with atomics, as the Rustonomicon does. |
| `miri-and-tests` | Prove both under Miri, with tests that cover unwinding and leaks. |
| `c-api` | Expose the structure to C with a header from cbindgen, and test it from a C program. |

## 3. The `rust` sandbox profile

The profile lives at `sandboxes/rust/`, next to `sandboxes/docker/`.

- **Base and privileges:** `debian:trixie-slim`, not privileged. Neovim's release and several pinned tools ship only glibc builds, so Alpine is not an option. Without Docker-in-Docker, nothing the course does can change the kernel the sandbox shares with Docker Desktop's VM.
- **Toolchains:**
  - rustup, installed from a pinned `rustup-init` checked against its published SHA-256.
  - Rust 1.99.0 with rustfmt, clippy, rust-src, rust-analyzer and llvm-tools.
  - The targets `x86_64-unknown-linux-musl` or `aarch64-unknown-linux-musl` (for the node's architecture) and `wasm32-wasip2`.
  - One pinned nightly with Miri and rust-src, with `cargo miri setup` already run.
- **Tools:**
  - From Debian: `build-essential`, `gdb`, `lldb`, `valgrind`, `musl-tools`, `git`, `curl`, `jq`, `python3`, `ripgrep`, `nano` and `less`.
  - From pinned releases, each checked against its SHA-256: wasmtime, cargo-expand, cargo-semver-checks and cbindgen. A tool without a published binary is built once with `cargo install --locked --version`.
  - Downloads go through the runner's build cache, as in the Docker profile.
- **Crates:**
  - A manifest in the profile lists every crate version the course uses. `prepare` fetches them into the image's Cargo home, so builds and checks run with `--offline`.
  - The learner keeps network access, so `cargo add` of other crates still works.
- **Editor:** Neovim, described in §4.
- **Graders:** the helper commands from §5.
- **Resources:**
  - `nodes: { default: 1, max: 1 }`.
  - `memory` and `cpus` are taken from spike B1's measurements: the peak with Neovim, rust-analyzer and a tokio build running, plus 25%, rounded up to 512 MiB.
- **Ports:**
  - `ports: [8080-8089]`, for the servers learners write.
  - The editor needs no port: it runs in a terminal session (§4).
- **`workdir`:** `/root/lab`, where every project lives.
- **`reset`:**
  - Empties `/root/lab`, target folders included, and kills the learner's processes. The pattern matches process names, never the reset's own command line.
  - Ends the editor session; the Editor tab offers a new one (§4).
  - Keeps the toolchains, the crate cache, any prebuilt dependencies and the editor's configuration.

## 4. Editor: Neovim in the sandbox

- **Where it runs:**
  - Neovim 0.12.6 runs in node 1 as a terminal session, like the dock's shells: the runner starts the profile's `editor` command with a TTY, in the task's folder when it exists and in the workdir otherwise.
  - There is no port, no token and no second server. The session travels over the runner's paired WebSocket, as every terminal does.
  - Quitting Neovim ends the session. The tab then says so and starts a new one on Enter.
- **Install:** Neovim's release tarball for the node's architecture and mini.nvim 0.18.0's tagged archive, both pinned and checked by SHA-256 when the image is built, so nothing is downloaded when the editor starts.
- **Configuration:** `/root/.config/nvim/init.lua`, short and commented, since a lesson reads it.
  - rust-analyzer runs through Neovim's own LSP client (`vim.lsp.config`, `vim.lsp.enable`). It is the toolchain's own `rust-analyzer` component, so its version matches the compiler. The workspace root is the nearest folder with a `Cargo.lock`, or else a `Cargo.toml`.
  - Clippy runs on save, inlay hints are on, diagnostics show beside the code, and `:w` formats the file through rust-analyzer.
  - The LSP keys are Neovim's defaults (`K`, `grn`, `gra`, `grr`, `gri`, `grt`, `gO`, `[d`, `]d`), plus `gd` for go to definition.
  - From mini.nvim: completion as you type, the file explorer, a picker for files, text, buffers, diagnostics and symbols, key hints after a pause, a status line and bracket pairs. Icons are ASCII, as the site's terminal font has no icon glyphs.
  - Files save themselves a second after an edit made outside insert mode, when the editor loses focus, and when a buffer is left, so a check always reads what the learner typed. Formatting runs on `:w` only, never on those saves.
  - The mouse works. `<Space>w` stands in for `Ctrl-W`, which closes the browser tab on Windows and Linux.
  - `:Termdebug` runs rust-gdb.
- **In the site:**
  - The sandbox dock gets an **Editor** tab beside the terminals: an xterm.js view of the editor session, made on first use and then kept, so switching tabs keeps Neovim as it was.
  - A task may name the folder its project lives in (`folder:`). "Open in the editor" opens the tab on it. When the editor is on another folder, a new session starts there; the old one saved its files when it lost focus to the click.
  - A soft reset ends the editor session along with the learner's other processes, and the tab offers a new one.
- **Exercises:** single-file `exercise` blocks keep the in-page CodeMirror editor and gain Rust highlighting.

## 5. Grading Rust work

The checks keep the Docker course's model: a shell command whose standard output is compared with `expect` or `match`. Helper commands in the image keep Rust checks short. `sy-test`, `sy-build` and `sy-lint` exit 0 and print `ok` when the work passes. Otherwise they exit 1 and print the reason on standard output, so a check with `expect: ok` shows the learner that reason.

- **`sy-test [dir]`** reads a test file on standard input and runs it against the project in `dir` (the current folder by default).
  - It never writes into the learner's folder. It syncs the project, without `target/`, into a grading copy kept for that project, adds the test there as `tests/zz_grade.rs`, and runs `cargo test --offline --test zz_grade`. A check that times out leaves nothing in the learner's folder, and the editor never sees the file.
  - On failure it prints each failing test's name and message, or the build's first errors.
  - Grading tests use the crate's public API, and `env!("CARGO_BIN_EXE_<name>")` to run its binaries.
- **`sy-build [dir]`** runs `cargo build --offline --message-format=json`.
  - On failure it prints one line: the sorted, unique error codes, such as `E0382 E0502`, with `error` standing for an error that has no code.
  - Compile-fail tasks, where the learner must make rustc report a given error, `expect` that line.
- **`sy-lint [dir]`** runs `cargo clippy --offline --all-targets -- -D warnings` and `cargo fmt --check`. On failure it prints the names of the lints that fired and the files rustfmt would change.
- **`sy-run [dir] [args…]`** builds the binary quietly, then runs it with the given arguments and standard input. It prints only the program's standard output, so output checks never see Cargo's messages. If the build fails, it prints `build failed:` and the `sy-build` line, and exits 1.

The tests a check runs are part of the check itself, passed to `sy-test` through a quoted heredoc. The site never shows a check's command, and the tests never land in the learner's folder. Checks build incrementally on the crate cache. The ones that compile set a longer `timeout` (§6), and spike B1 measures how long they take.

## 6. Platform changes

| Package | Change |
| --- | --- |
| `kit` (profile) | Optional `editor` key: the command the Editor tab runs in node 1, a list like `shell`. |
| `kit` (protocol) | `SandboxInfo.editor?: true` when the sandbox has an editor. The editor's terminal is `term: "editor"` on node 1, and its `term.start` may carry `folder`, an absolute path. The protocol stays at version 2: an older site ignores the field, and runner 0.1.3 keeps serving the Docker course. |
| `kit` (types) | `Check.timeout?` in seconds, a whole number from 1 to 300 (`MAX_EXEC_MS`). Without it a check gets 30 seconds, on the site and in `verify` alike. `TaskItem.folder?`, an absolute path in the sandbox. Exercises accept `lang: rust`. |
| `kit` (compiler) | `[[module]]` references are expanded in prose, the prose inside kit blocks included, and never in code: other code fences, inline code spans, and the code fields of kit blocks (`run`, `expect`, `match`, `setup`, `before`, `solution`, `starter`, `accept`, `pattern`). Rust (`[[0]]`) and Cargo's TOML (`[[bin]]`, `[[package]]`) use double brackets. The Docker course compiles to the same output after the change. |
| `runner` | For a profile with `editor`: runs the command for the `editor` terminal in node 1, in the folder it was given when that exists and in the workdir otherwise; ends editor sessions on a soft reset; reports `editor: true`. |
| `runner` (verify) | Runs each check with its `timeout`, 30 seconds by default. |
| `runner` (release) | A new `switchyard-runner` version on npm with the `rust` profile. |
| `web` | An Editor tab in `terminal-dock.tsx`, a terminal on the editor session, shown when `SandboxInfo.editor` is set, and "Open in the editor" on tasks. Checks pass `Check.timeout`. Rust highlighting through `@codemirror/lang-rust` in `code-editor.tsx`. (A runner that lacks the course's profile already says how to update: `bunx switchyard-runner@latest`.) |
| `sandboxes/rust` | `profile.yaml`, Neovim's configuration, the grading helpers and the crate manifest. |
| `courses/rust` | Created with `bun run new:course rust`, with the course page, resources, and the modules above. |

Every change comes with tests in the package it touches. The gate (`lint typecheck test check build`) stays green after each one.

## 7. Spikes before authoring

Each spike is a short, throwaway test, run before the phase that needs it. Free disk on the Mac is checked before each image build.

| ID | Question | If it fails |
| --- | --- | --- |
| T1 | Does the image build on this machine (arm64) from pinned, checked downloads, and how large is it? Every amd64 download is fetched once and checked against its pinned SHA-256. | A smaller image: Miri's nightly and any prebuilt dependencies become downloads in the modules that need them |
| E1 | Does the Editor tab work in Chrome, Firefox and Safari: Neovim's screen, colours and mouse in xterm.js, the focus events behind the save on losing focus, and the keys each browser keeps for itself? | Mappings avoid the keys a browser keeps, and the runner saves the editor's files before each check |
| B1 | What are the memory peak and the cold and warm `cargo test` times with Neovim, rust-analyzer and a serde-and-tokio project, and do the checks fit their timeouts? | The course's dependencies are built once in the image into a shared build cache that lesson projects reuse |
| D1 | Can rust-gdb (also through `:Termdebug`) and rust-lldb stop at a breakpoint without extra container capabilities? | Debugging lessons launch programs under the debugger instead of attaching; if launching fails too, a profile key adds `SYS_PTRACE` to node 1 |
| U1 | Do `cargo miri test`, `cargo expand` and `cargo semver-checks` run offline with the pinned toolchains? | The lessons show their output in `console` blocks and grade with plain tests |

Each spike's result is added to this section when it runs, with the date and the measured numbers, as the Docker spec does.

Results:

- **T1 passed** (2026-10-11): on arm64 the image builds from the pinned downloads, each checked against its SHA-256 by the profile's `get()`. With the downloads already in the build cache, a build takes 681 s. The first build, of the image from before the change to Neovim, fetched every download and took 798 s. `docker image inspect` gives the image a Size of 1,106,327,545 bytes (1.11 GB), and `docker images` lists 4.91 GB. During that first build's commit the Mac's free disk fell to 3.7 GiB and was back at 7.4 GiB afterwards, so check for 6 GiB free before a build. Each amd64 download (rustup-init, Neovim, wasmtime and cargo-semver-checks) was fetched once and matches its pin, and mini.nvim's tarball is one file for both architectures. The image is kept whole: Miri's nightly and the prebuilt tools stay in it.
- **E1 passed** (2026-10-11): Playwright 1.63 drove the site's Editor tab against this runner in Chromium, Firefox and WebKit, Safari's engine. In all three, Neovim drew its explorer on `/root/lab` within 0.5 s of the tab opening, and rust-analyzer's "expected `i32`, found `&'static str`" appeared 3 s after a file with that error opened. A click moved the cursor to the row clicked. Text typed in insert mode reached the disk as soon as a click elsewhere in the page took the focus, through Neovim's `FocusLost`. Neovim set `background=light` from the terminal's answer on the site's light theme; its default is dark. `<Space>w` then `v` split the window. "Open in the editor" on another folder started a new Neovim there, after the old one had exited. A soft reset ended the session, and the tab said "the editor closed" until Enter opened a new one. The first run found that the tab started a new Neovim by itself after a reset, because the dock makes its views again when the sandbox is ready: a session that exited now stays closed until Enter, a switch to its tab, "Open in the editor" or Run. No mapping uses a key a browser keeps (Ctrl-W, Ctrl-T, Ctrl-N on Windows and Linux): `<Space>w` stands in for Ctrl-W, and Tab moves in the completion menu.
- **B1 passed** (2026-10-11): on a project with serde, serde_json, tokio (`full`) and clap (`derive`), in the terminal, a cold `cargo test` took 12.6 s and a warm one 0.45 s. `sy-test` took 13.9 s cold, 0.37 s warm and 1.0 s after an edit; `sy-run` 0.9 s, `sy-build` 0.04 s and `sy-lint` 4.4 s. Every check fits its timeout cold, so the image builds no grading cache. In Neovim, rust-analyzer indexed the project in 5.3 s and ran clippy in 0.4 s more. Its resident memory reached 828 MiB, Neovim's 18 MiB. Docker Desktop's VM on the authoring machine has 1.926 GiB, less than a node may use, and with both running at once the VM's OOM killer ended rust-analyzer. So the two were measured apart: anonymous memory peaked at 824 MiB with Neovim and rust-analyzer, and at 838 MiB for a cold build alone (12.1 s). Their sum, plus 25%, rounded up to 512 MiB, sets `memory: 2560`, with `cpus: 2`.
- **D1 passed** (2026-10-11): with no added capabilities, `rust-gdb -batch` and `rust-lldb -b` stop at `main.rs:4` and print `v = Vec(size=3) = {1, 2, 3}` and `total = 6`, and `:Termdebug` in Neovim, driving rust-gdb, stops at the same line. lldb at first refused to launch: "personality set failed: Operation not permitted". Both debuggers switch off address-space randomization by default, which the container's seccomp filter refuses, so `~/.lldbinit` sets `target.disable-aslr false` and `~/.gdbinit` sets `disable-randomization off`. Debugging lessons launch programs under the debugger and need no `SYS_PTRACE`.
- **U1 passed** (2026-10-11): offline, `cargo +nightly miri run` reports the use after free ("memory access failed: alloc291 has been freed"), and `cargo +nightly miri test` passes. `cargo expand` prints a derive's expansion, and `cargo semver-checks --baseline-root` reports a removed function (`function_missing`, 202 checks). On the first image, Miri failed with "detected a concurrent sysroot build with different settings". An image commit keeps file times only to the second, Miri's sysroot hash includes the times of the nightly's `rust-src` files, and the rebuild Miri then starts renames over a lower layer, which overlayfs refuses. `prepare` now gives those files whole-second times before `cargo miri setup`. A musl build is static, a `wasm32-wasip2` build runs under wasmtime 49.0.2, bindgen (with libclang 19) and cbindgen 0.29.4 generate their bindings, and mini-redis answers `set` and `get`. The versions: rustc 1.99.0, the nightly's cargo 1.101.0-nightly (2026-10-07), rust-analyzer 1.99.0, rustup 1.29.1, cargo-expand 1.0.127, cargo-semver-checks 0.51.0, GDB 16.3, LLDB 19.1.7, Neovim 0.12.6 and ripgrep 14.1.1.

## 8. Authoring phases

One commit per module, on the platform branch.

| Phase | Modules | Includes |
| --- | --- | --- |
| A. Platform and sandbox | none | spikes T1, E1, B1, D1, U1; the changes in §6; the `rust` profile |
| B. Foundations | 1–8 | module 1 first, end to end, to settle the lesson conventions in practice |
| C. Abstraction, testing and Cargo | 9–16 | |
| D. Concurrency, async and macros | 17–22 | |
| E. The language in depth | 23–27 | |
| F. Tooling, production and capstones | 28–35 | |

**Definition of done per module:**
- Every lesson has objectives, sources, resources, at least one quiz or command question, and hands-on work suited to its sandbox mode.
- There are diagrams for the module's key mechanisms: ownership and borrows, memory layouts, the async state machine, the module tree.
- There is an exam.
- `bun run check` is green.
- `bun run verify rust/<module>` passes and `--negative` fails every task. Verify runs once per phase, over that phase's modules.

## 9. Coverage map

### The Book (every section)

| Chapter | Modules |
| --- | --- |
| 1 Getting Started (installation, hello world, hello Cargo) | 1 |
| 2 Programming a Guessing Game | 1 |
| 3 Common Programming Concepts | 2 |
| 4 Understanding Ownership | 3 |
| 5 Using Structs | 4 |
| 6 Enums and Pattern Matching | 5 |
| 7 Packages, Crates, and Modules | 6 |
| 8 Common Collections | 7 |
| 9 Error Handling | 8 |
| 10 Generic Types, Traits, and Lifetimes | 9 (10.1–10.2), 10 (10.3) |
| 11 Writing Automated Tests | 14 |
| 12 An I/O Project | 15 |
| 13 Iterators and Closures | 11, 15 (13.3) |
| 14 More about Cargo and Crates.io | 16 |
| 15 Smart Pointers | 12 |
| 16 Fearless Concurrency | 17 |
| 17 Async, Await, Futures, and Streams | 18 |
| 18 Object Oriented Programming Features | 13 |
| 19 Patterns and Matching | 5 |
| 20 Advanced Features | 25 (unsafe), 13 (traits, types, functions and closures), 21–22 (macros) |
| 21 Final Project: a Multithreaded Web Server | 20 |
| Appendices A–E, G (F lists translations) | 2 (A, B), 4 (C), 1 and 28 (D), 27 (E, G) |

### The other sources

| Source | Chapters and modules |
| --- | --- |
| Rust by Example | Used for examples throughout; every chapter's topic appears in the module with the matching Book chapter |
| The Reference | Lexical structure, expressions: 2. Macros: 21–22. Crates, names, preludes: 6. Conditional compilation: 28. Items: 2, 4–6, 9, 13, 25, 26. Attributes: testing 14, derive 4, diagnostics 28, code generation 29, limits 21, type system 30, debugger 28. Patterns: 5. Type system (all types, DSTs, layout, interior mutability, variance, bounds, coercions, divergence, destructors, elision): 2, 7, 10, 12, 13, 23, 24. Special types and traits: 12, 13, 17. Memory model: 3, 23. Panic: 8. Linkage: 26. Inline assembly: 25. Unsafety: 25. Constant evaluation: 23. ABI: 26. The Rust runtime: 29, 32 |
| std | Primitives, `option`, `result`: 2, 5, 8. `collections`, `vec`, `string`, `hash`: 7. `iter`: 11. `fmt`: 4. `convert`, `borrow`, `clone`, `default`, `cmp`, `ops`, `marker`, `any`: 9, 13. `boxed`, `rc`, `cell`: 12. `sync`, `thread`: 17. `future`, `task`, `pin`: 18. `mem`, `ptr`, `alloc`: 23, 25. `ffi`: 26. `io`, `fs`, `path`, `env`, `process`: 31. `net`: 19, 20. `error`, `panic`, `backtrace`: 8. `time`, `hint`, `arch`: 29. `prelude`: 6 |
| Cargo book | Guide: 1, 6 (package layout), 14 (tests), 16, 28 (continuous integration), 29 (build performance). Reference (manifest, targets, rust-version, workspaces, dependencies, overrides, source replacement, resolution, features, profiles, configuration, environment, build scripts, build cache, package IDs, external tools, registries, SemVer, future-incompat report, timings, lints): 16, 27, 28, 29, 30. Commands: wherever they are used |
| rustc book | What rustc is: 1. Command-line arguments, lints, JSON output, check-cfg, path remapping, exploit mitigations, symbol mangling: 26, 28. Tests and coverage: 14. Targets and platform support: 32. PGO and linker-plugin LTO: 29 |
| rustdoc book | 1 (reading rustdoc output), 14 (documentation tests), 28 (writing documentation, rustdoc lints, re-exports, links, search) |
| rustup book | 1, 32 |
| Async Book | Part 1 (concurrency, async/await, blocking I/O, composing futures, channels and locks, destruction, futures, runtimes, timers, async iterators): 18, 19. Part 2 (implementing futures and streams, your own runtime, async in sync and sync in async, readiness against completion, cancellation, starvation, pinning, how rustc implements async, structured concurrency): 18, 19 |
| Tokio tutorial | Setup, hello tokio, spawning, shared state, channels, I/O, framing, select, streams: 19. Async in depth, bridging with sync code: 18. Graceful shutdown: 19, 20. Tracing: 28. Testing: 19 |
| Rustonomicon | Safe and unsafe: 25. Data layout: 23. Ownership (references, aliasing, lifetimes and their limits, elision, unbounded lifetimes, HRTB, variance, drop check, PhantomData, splitting borrows): 24, 25. Type conversions: 23. Uninitialized memory: 25. Resource management and leaking: 12, 25. Unwinding and poisoning: 17, 25. Concurrency: 17. Implementing Vec: 25. Implementing Arc: 35. FFI: 26. Beneath std: 32 |
| Edition Guide | 27, with the 2024 scope and capture rules taught in depth in 24 |
| API Guidelines | 30 (naming, interoperability, predictability, flexibility, type safety, dependability, debuggability, future proofing, necessities), with the macro guidelines in 21 and the documentation guidelines in 28 |
| Performance Book | 29, with linting and logging in 28, type sizes in 23, iterators in 11, wrapper types in 12 and parallelism in 17 |
| Clippy book | 28 (usage, configuration, lints, attributes for crate authors, CI). Writing new lints is out of scope |
| CLI book | 31, 33 |

## 10. Risks

- **Toolchain drift:**
  - The captured output belongs to Rust 1.99.0. A newer toolchain can change error wording, so the course pins the toolchain and says so.
  - Moving to a new Rust version is a deliberate re-capture, not a patch.
- **Image size and the shared disk:**
  - The image holds two toolchains, the editor and the crate cache. Spike T1 measures it, and the Docker Desktop VM's resources stay as they are.
  - The authoring machine's free disk swings between 0 and 7 GB with other sessions, so check it before building.
- **Keys the browser keeps:** on Windows and Linux, `Ctrl-W`, `Ctrl-T` and `Ctrl-N` never reach a page. The configuration maps around them and the editor lesson says so. Spike E1 checks the rest.
- **Modal editing is new to many learners:** module 1's editor lesson teaches the keys the course uses, and the key hints show the rest.
- **Compile time in checks:** a check that compiles can be slow on a loaded machine. Checks use the dependency cache, incremental builds and `Check.timeout`, and never assert durations.
