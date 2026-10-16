---
id: wasm-in-the-browser
title: "Wasm in the browser"
summary: "A browser runs WebAssembly too, with JavaScript around it instead of WASI. This lesson builds for `wasm32-unknown-unknown`, the target with no system interface at all, calls a plain exported function with nothing but numbers, sees why strings need more than that, and uses wasm-bindgen to export Rust functions that take and return strings and to import the browser's `console.log`. It generates the JavaScript glue and the TypeScript types with the `wasm-bindgen` CLI, loads the module in a page with `--target web`, and looks at what the glue does. The browser runs on your own machine, so its commands are shown without Run buttons; an optional task does the Rust part in the sandbox."
minutes: 50
objectives:
  - "Build a `cdylib` for `wasm32-unknown-unknown`, and say how this target differs from `wasm32-wasip2`"
  - "Export a function with `#[unsafe(no_mangle)] extern \"C\"`, call it with `wasmtime --invoke`, and say why only numbers cross that boundary"
  - "Export Rust functions to JavaScript and import JavaScript ones with `#[wasm_bindgen]`"
  - "Generate the JavaScript glue and TypeScript types with the `wasm-bindgen` CLI, whose version has to match the crate's"
  - "Load the module in a web page with `--target web`, served over HTTP"
  - "Test a wasm-bindgen crate's Rust logic on the host with `cargo test`"
sources:
  - title: "The rustc book: wasm32-unknown-unknown"
    url: https://doc.rust-lang.org/rustc/platform-support/wasm32-unknown-unknown.html
  - title: "The wasm-bindgen Guide: Introduction"
    url: https://wasm-bindgen.github.io/wasm-bindgen/introduction.html
  - title: "The wasm-bindgen Guide: Hello, World!"
    url: https://wasm-bindgen.github.io/wasm-bindgen/examples/hello-world.html
  - title: "The wasm-bindgen Guide: Without a Bundler"
    url: https://wasm-bindgen.github.io/wasm-bindgen/examples/without-a-bundler.html
  - title: "The wasm-bindgen Guide: The wasm-bindgen Command Line Interface"
    url: https://wasm-bindgen.github.io/wasm-bindgen/reference/cli.html
  - title: "The wasm-bindgen Guide: Deploying Rust and WebAssembly"
    url: https://wasm-bindgen.github.io/wasm-bindgen/reference/deployment.html
  - title: "The wasm-bindgen Guide: #[wasm_bindgen] Attributes"
    url: https://wasm-bindgen.github.io/wasm-bindgen/reference/attributes/index.html
  - title: "The wasm-bindgen Guide: str"
    url: https://wasm-bindgen.github.io/wasm-bindgen/reference/types/str.html
  - title: "Wasmtime: CLI Options for wasmtime"
    url: https://docs.wasmtime.dev/cli-options.html
resources:
  - title: "web-sys"
    url: https://docs.rs/web-sys/latest/web_sys/
    kind: docs
    note: "Bindings to the browser's Web APIs, `document`, `Element`, `fetch` and the rest, each behind a Cargo feature, generated with wasm-bindgen."
  - title: "js-sys"
    url: https://docs.rs/js-sys/latest/js_sys/
    kind: docs
    note: "Bindings to JavaScript's own built-ins, such as `Array`, `Date`, `Promise` and `Math`, that work in any JavaScript host."
  - title: "MDN: WebAssembly"
    url: https://developer.mozilla.org/en-US/docs/WebAssembly
    kind: reference
    note: "The browser's side: loading a module with `WebAssembly.instantiateStreaming`, memories, tables, and the `application/wasm` type a server has to send."
---
## WebAssembly without WASI

A browser runs WebAssembly too, but not WASI: in a page, everything a module can reach comes from JavaScript, which hands it functions to call when the module starts. The target for that is `wasm32-unknown-unknown`, WebAssembly with no system interface at all. The rustc book: "The wasm32-unknown-unknown target has support for the Rust standard library but many parts of the standard library do not work and return errors. For example println! does nothing, std::fs always return errors, and std::thread::spawn will panic."

So code for a page leaves `std`'s system parts alone, and reaches the browser through JavaScript. This lesson starts with a module that JavaScript can only call with numbers, sees why, and then uses wasm-bindgen, which writes the JavaScript that makes strings and more work both ways.

## The target

The sandbox doesn't have this target yet:

```console runnable
$ rustup target add wasm32-unknown-unknown
info: downloading component rust-std
$ diff <(rustc --print cfg --target wasm32-wasip2) <(rustc --print cfg --target wasm32-unknown-unknown)
6c6
< target_env="p2"
---
> target_env=""
9d8
< target_feature="crt-static"
25c24
< target_os="wasi"
---
> target_os="unknown"
```

- `rustup target add` downloads the standard library compiled for the target, as lesson 1 did for another architecture.
- `diff` compares the two WebAssembly targets' `cfg` values, which lesson 1 did for the host and `wasm32-wasip2`. `<( … )` is the shell's process substitution: each one is a command's output, given to `diff` as if it were a file.
- Three lines differ. `target_os` is `unknown`, and `target_env` is empty: there's no system to name. `crt-static` is only on `wasip2`, which links a C library, and this target has none. Everything else is the same, the architecture, the pointer width, the WebAssembly features: the same instruction set, with a different world around it.

## Exports with nothing but numbers

A module for a page has no `main`: JavaScript calls its functions. `~/lab/raw` is a library that exports two:

```console runnable
$ cargo new --lib raw
    Creating library `raw` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat Cargo.toml
[package]
name = "raw"
version = "0.1.0"
edition = "2024"

[dependencies]

[lib]
crate-type = ["cdylib"]
$ cat src/lib.rs
//! Two functions for a WebAssembly host to call, with nothing but numbers.

/// The sum of two numbers
#[unsafe(no_mangle)]
pub extern "C" fn add(a: i32, b: i32) -> i32 {
    a + b
}

/// The `n`th Fibonacci number
#[unsafe(no_mangle)]
pub extern "C" fn fib(n: u32) -> u64 {
    let (mut a, mut b) = (0u64, 1u64);
    for _ in 0..n {
        (a, b) = (b, a + b);
    }
    a
}
$ cargo build --release --target wasm32-unknown-unknown
   Compiling raw v0.1.0 (/home/learner/lab/raw)
    Finished `release` profile [optimized] target(s) in 0.04s
$ ls -l target/wasm32-unknown-unknown/release/raw.wasm; file target/wasm32-unknown-unknown/release/raw.wasm
-rwxr-xr-x 2 learner learner 492 Oct 16 02:33 target/wasm32-unknown-unknown/release/raw.wasm
target/wasm32-unknown-unknown/release/raw.wasm: WebAssembly (wasm) binary module version 0x1 (MVP)
$ wasmtime run --invoke add target/wasm32-unknown-unknown/release/raw.wasm 2 40
warning: using `--invoke` with a function that takes arguments is experimental and may break in the future
warning: using `--invoke` with a function that returns values is experimental and may break in the future
42
$ wasmtime run --invoke fib target/wasm32-unknown-unknown/release/raw.wasm 90
warning: using `--invoke` with a function that takes arguments is experimental and may break in the future
warning: using `--invoke` with a function that returns values is experimental and may break in the future
2880067194370816120
$ wasmtime run target/wasm32-unknown-unknown/release/raw.wasm; echo status $?
status 0
```

- `crate-type = ["cdylib"]` makes the library a dynamic library, the kind of file another program loads, rather than a Rust library for other crates. For WebAssembly, that's a `.wasm` module with exports.
- `#[unsafe(no_mangle)]` keeps the function's name as it is, `add`, instead of the long unique name the compiler gives it, so the export is called `add`. It's `unsafe` because two functions exported with the same name would clash, which the compiler can't check.
- `extern "C"` uses the C calling convention, which on WebAssembly means its own function types: `i32` and `u32` arrive as WebAssembly's `i32`, and `u64` as `i64`.
- The release build is 492 bytes. `file` says `version 0x1 (MVP)`: a core module, not a component.
- `wasmtime run --invoke add` calls one export with the arguments after the file, and prints what it returns: 42. The warnings say that calling a function with arguments and a result this way is experimental. `fib` of 90 fits in a `u64`.
- Without `--invoke`, `wasmtime` looks for the entry point that a command has, finds none, and runs nothing: status 0.

In a page, JavaScript loads the same file with `WebAssembly.instantiate` and calls `instance.exports.add(2, 40)`. Numbers go in and out, and that's all.

## Strings don't cross

A function that takes text, added to the end of `src/lib.rs`:

```console runnable
$ tail -n 5 src/lib.rs
/// The text in capitals
#[unsafe(no_mangle)]
pub extern "C" fn shout(text: &str) -> String {
    text.to_uppercase()
}
$ cargo build --release --target wasm32-unknown-unknown
   Compiling raw v0.1.0 (/home/learner/lab/raw)
warning: `extern` fn uses type `str`, which is not FFI-safe
  --> src/lib.rs:21:31
   |
21 | pub extern "C" fn shout(text: &str) -> String {
   |                               ^^^^ not FFI-safe
   |
   = help: consider using `*const u8` and a length instead
   = note: string slices have no C equivalent
   = note: `#[warn(improper_ctypes_definitions)]` on by default

warning: `extern` fn uses type `String`, which is not FFI-safe
  --> src/lib.rs:21:40
   |
21 | pub extern "C" fn shout(text: &str) -> String {
   |                                        ^^^^^^ not FFI-safe
   |
   = help: consider adding a `#[repr(C)]` or `#[repr(transparent)]` attribute to this struct
   = note: this struct has unspecified layout

warning: `raw` (lib) generated 2 warnings
    Finished `release` profile [optimized] target(s) in 0.02s
$ head -n -6 src/lib.rs > src/lib.new && mv src/lib.new src/lib.rs && cargo build -q --release --target wasm32-unknown-unknown && echo built
built
```

- The build succeeds, with a warning for each type: the compiler says that `str` and `String` are not FFI-safe, safe across a foreign function interface. A string slice has no equivalent in C, the help suggests a pointer and a length instead, and `String`'s layout isn't specified.
- In WebAssembly, the problem is the same. A function's arguments are numbers, and the text is bytes in the module's memory, which JavaScript doesn't share. A caller has to copy the text in, which means asking the module for memory first, pass where it starts and how long it is, and copy the answer out again, which means knowing where Rust put it and freeing it afterwards.
- `head -n -6` prints all but the last six lines, the blank line and the five of `shout`, and the build is clean again.

Writing all that by hand, on both sides, for every function, is what wasm-bindgen is for. Its guide: "More specifically this project allows JS/wasm to communicate with strings, JS objects, classes, etc, as opposed to purely integers and floats."

## wasm-bindgen

`~/lab/greet` exports two functions that take strings, and imports one from JavaScript:

```console runnable
$ cargo new --lib greet
    Creating library `greet` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cargo add wasm-bindgen
    Updating crates.io index
      Adding wasm-bindgen v0.2.129 to dependencies
             Features:
             + std
             - enable-interning
             - gg-alloc
             - msrv
             - rustversion
             - serde
             - serde-serialize
             - serde_json
             - spans
             - strict-macro
             - xxx_debug_only_print_generated_code
    Updating crates.io index
     Locking 12 packages to highest Rust 1.99.0 compatible versions
$ cat Cargo.toml
[package]
name = "greet"
version = "0.1.0"
edition = "2024"

[dependencies]
wasm-bindgen = "0.2.129"

[lib]
crate-type = ["cdylib", "rlib"]
$ cat src/lib.rs
//! Functions for a web page, with strings going both ways.

use wasm_bindgen::prelude::*;

#[wasm_bindgen]
extern "C" {
    /// The browser's `console.log`
    #[wasm_bindgen(js_namespace = console)]
    fn log(s: &str);
}

/// A greeting for `name`, which it logs to the console too
#[wasm_bindgen]
pub fn greet(name: &str) -> String {
    log(&format!("greet was called with {name:?}"));
    format!("Hello, {name}!")
}

/// How many words `text` has
#[wasm_bindgen]
pub fn count_words(text: &str) -> usize {
    text.split_whitespace().count()
}

#[cfg(test)]
mod tests {
    use super::count_words;

    #[test]
    fn counts_words() {
        assert_eq!(count_words(" one two  three "), 3);
    }
}
$ cargo build --release --target wasm32-unknown-unknown
   Compiling wasm-bindgen-shared v0.2.129
   Compiling unicode-ident v1.0.27
   Compiling proc-macro2 v1.0.107
   Compiling quote v1.0.47
   Compiling rustversion v1.0.23
   Compiling syn v3.0.9
   Compiling bumpalo v3.20.3
   Compiling wasm-bindgen v0.2.129
   Compiling once_cell v1.21.4
   Compiling cfg-if v1.0.5
   Compiling wasm-bindgen-macro-support v0.2.129
   Compiling wasm-bindgen-macro v0.2.129
   Compiling greet v0.1.0 (/home/learner/lab/greet)
    Finished `release` profile [optimized] target(s) in 3.10s
$ ls -l target/wasm32-unknown-unknown/release/greet.wasm
-rwxr-xr-x 2 learner learner 52395 Oct 16 02:33 target/wasm32-unknown-unknown/release/greet.wasm
$ cargo test -q

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

$ wasmtime run --invoke count_words target/wasm32-unknown-unknown/release/greet.wasm 1 2
Error: failed to run main module `target/wasm32-unknown-unknown/release/greet.wasm`

Caused by:
    0: failed to instantiate "target/wasm32-unknown-unknown/release/greet.wasm"
    1: unknown import: `__wbindgen_placeholder__::__wbg_log_ecec77d8705cb782` has not been defined
```

- `crate-type = ["cdylib", "rlib"]` builds both: the `cdylib` is the `.wasm`, and the `rlib`, the usual Rust library, lets `cargo test` and other crates use the code.
- `cargo add wasm-bindgen` adds the crate. Its `std` feature is on, and `std` works on this target, apart from the system parts.
- `use wasm_bindgen::prelude::*` brings in the `#[wasm_bindgen]` attribute.
- `#[wasm_bindgen] extern "C" { … }` declares functions that JavaScript provides. `js_namespace = console` says that `log` is `console.log`. Calling an imported function is safe here: the attribute writes the code that calls it.
- `#[wasm_bindgen]` on `greet` exports it with a string argument and a string result. `count_words` returns a `usize`, which arrives in JavaScript as a number.
- The build compiles wasm-bindgen's crates. `syn`, `quote` and the `-macro` crates are the attribute's procedural macro, built for the host, as lesson 2 said of `serde`'s derive.
- `cargo test -q` runs the test on the host, through the `rlib`. It calls `count_words` only: an imported function like `log` exists only when JavaScript provides it, and calling it from a native test would panic.
- `wasmtime --invoke` can't even start the module: it imports a function named `__wbg_log_…` from a module named `__wbindgen_placeholder__`, which nothing provides. The `.wasm` isn't finished. The macros left placeholders and a description of the bindings, for the next tool to finish.

## The wasm-bindgen CLI

The next tool is the `wasm-bindgen` command, which reads that description, writes the JavaScript, and finishes the `.wasm`:

```console runnable
$ cargo install wasm-bindgen-cli --version 0.2.129 --locked
    Updating crates.io index
  Installing wasm-bindgen-cli v0.2.129
    Updating crates.io index
…
  Installing /home/learner/.cargo/bin/wasm-bindgen-test-runner
  Installing /home/learner/.cargo/bin/wasm2es6js
   Installed package `wasm-bindgen-cli v0.2.129` (executables `wasm-bindgen`, `wasm-bindgen-test-runner`, `wasm2es6js`)
$ ls ~/.cargo/bin | grep -E 'wasm'
wasm-bindgen
wasm-bindgen-test-runner
wasm2es6js
$ wasm-bindgen --version
wasm-bindgen 0.2.129
$ grep -A 1 'name = "wasm-bindgen"' Cargo.lock
name = "wasm-bindgen"
version = "0.2.129"
$ cargo add -q wasm-bindgen@=0.2.100 && grep -A 1 'name = "wasm-bindgen"' Cargo.lock
name = "wasm-bindgen"
version = "0.2.100"
$ cargo build -q --release --target wasm32-unknown-unknown && wasm-bindgen --target web --out-dir pkg target/wasm32-unknown-unknown/release/greet.wasm
error: failed to read wasm-bindgen data from 'target/wasm32-unknown-unknown/release/greet.wasm'

Caused by:
    it looks like the Rust project used to create this Wasm file was linked against
    version of wasm-bindgen that uses a different bindgen format than this binary:
    
      rust Wasm file schema version: 0.2.100
         this binary schema version: 0.2.129
                   this binary path: /home/learner/.cargo/bin/wasm-bindgen
    
    Currently the bindgen format is unstable enough that these two schema versions
    must exactly match. You can accomplish this by either updating this binary or
    the wasm-bindgen dependency in the Rust project.
    
    You should be able to update the wasm-bindgen dependency with:
    
        cargo update -p wasm-bindgen --precise 0.2.129
    
    don't forget to recompile your Wasm file! Alternatively, you can update the
    binary with:
    
        cargo install -f wasm-bindgen-cli --version 0.2.100
    
    if this warning fails to go away though and you're not sure what to do feel free
    to open an issue at https://github.com/wasm-bindgen/wasm-bindgen/issues!
    
$ cargo add -q wasm-bindgen@0.2.129 && cargo build -q --release --target wasm32-unknown-unknown && grep -A 1 'name = "wasm-bindgen"' Cargo.lock
name = "wasm-bindgen"
version = "0.2.129"
```

- `cargo install` builds a crate's programs and puts them in `~/.cargo/bin`. `--version 0.2.129` is the version in `greet`'s `Cargo.lock`, and `--locked` builds with the versions of its dependencies that its own lock file has, so it builds the same way it did for its authors. It takes a minute.
- It installs three programs. `wasm-bindgen-test-runner` runs tests in a browser or in Node.js, with the `wasm-bindgen-test` crate, for code that needs JavaScript.
- `grep -A 1` prints each line that matches and the one after it: `greet` is locked to `wasm-bindgen` 0.2.129, the same as the command.
- `cargo add wasm-bindgen@=0.2.100` pins the crate to an older version, and Cargo locks it. Built with it, the `.wasm` has a description in an older format. The 0.2.129 command refuses it: the schema versions differ, and it says they must match exactly. It says how to fix it either way: update the dependency, or install the command at the crate's version.
- `cargo add wasm-bindgen@0.2.129` brings the crate back to the command's version.

Keep the two in step: when `cargo update` moves `wasm-bindgen` in `Cargo.lock`, install the command at the same version. Tools like `wasm-pack` do it for you, by reading the lock file and fetching the matching command.

## The glue

```console runnable
$ wasm-bindgen --target web --out-dir pkg target/wasm32-unknown-unknown/release/greet.wasm
$ ls -l pkg
total 52
-rw-r--r-- 1 learner learner  1720 Oct 16 02:34 greet.d.ts
-rw-r--r-- 1 learner learner  7175 Oct 16 02:34 greet.js
-rw-r--r-- 1 learner learner 33980 Oct 16 02:34 greet_bg.wasm
-rw-r--r-- 1 learner learner   533 Oct 16 02:34 greet_bg.wasm.d.ts
$ head -n 10 pkg/greet.d.ts
/* tslint:disable */
/* eslint-disable */

/**
 * How many words `text` has
 */
export function count_words(text: string): number;

/**
 * A greeting for `name`, which it logs to the console too
$ sed -n '/^export function greet/,/^}/p' pkg/greet.js
export function greet(name) {
    let deferred2_0;
    let deferred2_1;
    try {
        const ptr0 = passStringToWasm0(name, wasm.__wbindgen_malloc, wasm.__wbindgen_realloc);
        const len0 = WASM_VECTOR_LEN;
        const ret = wasm.greet(ptr0, len0);
        deferred2_0 = ret[0];
        deferred2_1 = ret[1];
        return getStringFromWasm0(ret[0], ret[1]);
    } finally {
        wasm.__wbindgen_free(deferred2_0, deferred2_1, 1);
    }
}
$ grep -n -A 8 '^function passStringToWasm0' pkg/greet.js | head -n 9
68:function passStringToWasm0(arg, malloc, realloc) {
69-    if (realloc === undefined) {
70-        const buf = cachedTextEncoder.encode(arg);
71-        const ptr = malloc(buf.length, 1) >>> 0;
72-        getUint8ArrayMemory0().subarray(ptr, ptr + buf.length).set(buf);
73-        WASM_VECTOR_LEN = buf.length;
74-        return ptr;
75-    }
76-
```

- `--target web` writes JavaScript that a browser loads as an ES module, a script with `import` and `export`, with no bundler. Other targets write it for a bundler like webpack, or for Node.js. `--out-dir pkg` is where it goes.
- `pkg` has four files. `greet_bg.wasm` is the finished module, 34 KB against the 52 KB that Cargo built: the command took out the description and the placeholders, and connected the imports to the JavaScript. `greet.js` is the glue. The two `.d.ts` files are TypeScript declarations, for the glue and for the raw module.
- `greet.d.ts` has a typed signature for each export, `count_words(text: string): number`, with the `///` comments from the Rust.
- `greet` in the glue is what a page calls. `passStringToWasm0` copies the string into the module's memory, using the allocator that the module exports, `__wbindgen_malloc`. `wasm.greet` gets where it starts and how long it is, and returns the same for its answer. `getStringFromWasm0` reads the answer back, and `finally` frees Rust's copy of it with `__wbindgen_free`.
- `passStringToWasm0` encodes the string with `cachedTextEncoder`, a `TextEncoder`, since JavaScript's strings are UTF-16 and Rust's are UTF-8. Its guide, on `&str`: "Copies the string’s contents back and forth between the JavaScript garbage-collected heap and the Wasm linear memory with TextDecoder and TextEncoder."

That is the code the last section said had to be written by hand, and the macros and the command wrote it from one attribute.

## A page

A page that loads the glue:

```console runnable
$ cat index.html
<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8">
    <title>greet</title>
  </head>
  <body>
    <p id="out">Loading…</p>
    <script type="module">
      import init, { greet, count_words } from "./pkg/greet.js";

      await init();
      const text = greet("Ada");
      document.getElementById("out").textContent = `${text} That's ${count_words(text)} words.`;
    </script>
  </body>
</html>
$ find . -name target -prune -o -name .git -prune -o -type f -print | sort
./.gitignore
./Cargo.lock
./Cargo.toml
./index.html
./pkg/greet.d.ts
./pkg/greet.js
./pkg/greet_bg.wasm
./pkg/greet_bg.wasm.d.ts
./src/lib.rs
```

- `<script type="module">` can use `import`. `init`, the glue's default export, fetches `greet_bg.wasm` from next to `greet.js` and starts it, and `await` waits until it has.
- After that, `greet` and `count_words` are ordinary JavaScript functions. The page puts what they return in the paragraph.
- `find` lists what a web server needs: `index.html` and `pkg/`. `target/` and the Rust are only for building.

A browser on your own machine can't reach the sandbox's files, so the rest is shown without a Run button. On a machine with Rust, the same commands build `pkg`. A browser won't load a module script into a page opened from a file, so the page needs a web server, and Python has one: in the folder with `index.html`,

```console
$ python3 -m http.server 8000 --bind 127.0.0.1
Serving HTTP on 127.0.0.1 port 8000 (http://127.0.0.1:8000/) ...
127.0.0.1 - - [16/Oct/2026 05:35:33] "GET / HTTP/1.1" 200 -
127.0.0.1 - - [16/Oct/2026 05:35:33] "GET /pkg/greet.js HTTP/1.1" 200 -
127.0.0.1 - - [16/Oct/2026 05:35:33] "GET /pkg/greet_bg.wasm HTTP/1.1" 200 -
```

- `--bind 127.0.0.1` serves this machine only. `Ctrl+C` stops it.
- Opening `http://127.0.0.1:8000/` fetched the page, then the glue, then the module: one line each.
- The server sends `greet_bg.wasm` with the type `application/wasm`, which lets the browser compile it while it downloads.

The page says `Hello, Ada! That's 2 words.`, and the browser's console, in its developer tools, shows the line that Rust logged: `greet was called with "Ada"`.

`web-sys` and `js-sys`, in the resources, are wasm-bindgen bindings for the browser's APIs and JavaScript's built-ins, so Rust can change the page itself, rather than return strings for JavaScript to put in it.

## Check yourself

```quiz
id: unknown-or-wasi
question: "What's the difference between `wasm32-unknown-unknown` and `wasm32-wasip2`?"
options:
  - text: "The same instruction set, with no system interface on `unknown-unknown`: `std`'s system parts do nothing or fail there, and what the module can reach is what JavaScript gives it"
    correct: true
  - text: "`unknown-unknown` is a different, older WebAssembly that browsers understand and `wasmtime` doesn't"
    why: "`wasmtime` ran `raw.wasm` with `--invoke`. The `cfg` values differed only in the OS, the environment and `crt-static`."
  - text: "`unknown-unknown` has no `std` at all, only `core`"
    why: "It has `std`, which compiles, and `wasm-bindgen` uses it. The parts that need a system do nothing or return errors."
explain: "`wasip2` also builds a component, and `unknown-unknown` a core module, which is what browsers load."
```

```quiz
id: no-mangle
question: "What does `#[unsafe(no_mangle)]` do for `pub extern \"C\" fn add`?"
options:
  - text: "It keeps the name `add` as it is, so the module exports it as `add` and a host can find it by that name"
    correct: true
  - text: "It makes the function use the C calling convention"
    why: "That's `extern \"C\"`. Both are needed: one for the name, the other for how arguments are passed."
  - text: "It turns off the compiler's safety checks inside the function"
    why: "The body is checked as usual. `unsafe(...)` marks the attribute itself, because two exports with the same name would clash, and the compiler can't check that."
explain: "Without it, the export would have the compiler's mangled name, which no caller could know ahead of time."
```

```quiz
id: strings-cross
question: "Why can't JavaScript call a plain `extern \"C\" fn shout(text: &str)` in a module with a string?"
options:
  - text: "WebAssembly functions take only numbers. Text has to be copied into the module's memory, passed as where it starts and how long it is, and the answer copied back out, and something has to write that code on both sides"
    correct: true
  - text: "JavaScript strings are UTF-16, and Rust can't read UTF-16"
    why: "Rust can, with `char::decode_utf16`. Encoding is one step of the copying, which the glue does with `TextEncoder`, but the copying is the problem."
  - text: "The compiler refuses to build it"
    why: "It builds, with a warning that `str` isn't FFI-safe. The function exists, and nothing can call it properly."
explain: "wasm-bindgen writes that code: `passStringToWasm0` and `getStringFromWasm0` in the glue, and their Rust side in the module."
```

```quiz
id: placeholder-import
question: "`wasmtime run --invoke count_words greet.wasm 1 2`, on the file Cargo built, fails with an unknown import from `__wbindgen_placeholder__`. Why?"
options:
  - text: "The macros left the module unfinished, with placeholder imports for the `wasm-bindgen` command to connect to the JavaScript it writes. Until then, nothing provides them"
    correct: true
  - text: "`count_words` takes a string, which `--invoke` can't pass"
    why: "`count_words` does take a string, but the error came before any call: the module couldn't be instantiated at all."
  - text: "`wasmtime` only runs WASI modules"
    why: "It ran `raw.wasm`, which isn't WASI. This module imports a function that only wasm-bindgen's JavaScript provides."
explain: "The file to ship is `pkg/greet_bg.wasm` with `pkg/greet.js`, not the one in `target/`."
```

```quiz
id: schema-mismatch
question: "The `wasm-bindgen` command says the schema versions must exactly match: the crate in `Cargo.lock` is 0.2.100 and the command is 0.2.129. What's the fix?"
options:
  - text: "Make them the same version: move the crate to the command's version, or install the command at the crate's version, then build again"
    correct: true
  - text: "Pass `--target web`, which accepts older formats"
    why: "`--target` chooses what JavaScript to write. The format the macros wrote is the same whatever the target."
  - text: "Delete `Cargo.lock` so Cargo picks versions that work together"
    why: "Cargo would pick the newest crate that `Cargo.toml` allows, but `Cargo.toml` pins `=0.2.100`, and nothing ties the command's version to the lock file."
explain: "The error even prints both commands: `cargo update -p wasm-bindgen --precise 0.2.129`, or `cargo install -f wasm-bindgen-cli --version 0.2.100`."
```

```quiz
id: file-url
question: "You double-click `index.html`, and the page says `Loading…` forever. Why?"
options:
  - text: "The page was opened from a file, and the browser won't load a module script or the `.wasm` for it. Served over HTTP, the same files work"
    correct: true
  - text: "The `.wasm` has to be in the same folder as `index.html`"
    why: "`init` finds it next to `greet.js`, in `pkg/`, and over HTTP that worked."
  - text: "The browser needs a WebAssembly extension"
    why: "Every current browser runs WebAssembly. The module never loaded, because of where the page came from."
explain: "The browser's console says what it refused. `python3 -m http.server` is enough for trying a page; a real site serves `.wasm` as `application/wasm`."
```

## Practice

```task
id: raw-exports
title: A module with plain exports
goal: |
  Make `~/lab/rawmath` a WebAssembly module for `wasm32-unknown-unknown` that any host can call, with nothing but numbers. It exports two functions:

  - `gcd(a, b)`: the greatest common divisor of two `u64`s, where `gcd(0, n)` is `n`.
  - `digits(n)`: how many decimal digits a `u64` has, as a `u32`, so 1 for 0.

  `cargo build --release --target wasm32-unknown-unknown` writes `target/wasm32-unknown-unknown/release/rawmath.wasm`, and `wasmtime run --invoke gcd` on it with `48 18` prints 6.
hints:
  - "`crate-type = [\"cdylib\"]` under `[lib]` in `Cargo.toml` makes the library a `.wasm` module with exports."
  - "Each function needs `#[unsafe(no_mangle)]`, so it's exported by its own name, and `pub extern \"C\"`."
  - "Euclid's algorithm: while `b` isn't 0, replace `(a, b)` with `(b, a % b)`. Then `a` is the answer."
  - "Arguments go after the file: `wasmtime run --invoke digits target/wasm32-unknown-unknown/release/rawmath.wasm 1000`. The warnings about `--invoke` go to standard error."
folder: /home/learner/lab/rawmath
setup: |
  rustup target list --installed | grep -q '^wasm32-unknown-unknown$' || rustup target add wasm32-unknown-unknown > /dev/null 2>&1
  if [ ! -e /home/learner/lab/rawmath/Cargo.toml ]; then
    mkdir -p /home/learner/lab/rawmath/src
    cd /home/learner/lab/rawmath
    printf '[package]\nname = "rawmath"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    printf '//! Number functions for any WebAssembly host to call.\n' > src/lib.rs
  fi
checks:
  - name: "It builds a `.wasm` for `wasm32-unknown-unknown`"
    run: |
      cd /home/learner/lab/rawmath || exit 0
      cargo build -q --offline --release --target wasm32-unknown-unknown 2>/var/tmp/rawmath.err || { echo "the build fails: $(grep -m 1 -E '^error' /var/tmp/rawmath.err)"; exit 0; }
      [ -f target/wasm32-unknown-unknown/release/rawmath.wasm ] && echo "rawmath.wasm" || echo "no rawmath.wasm in target/wasm32-unknown-unknown/release"
    expect: "rawmath.wasm"
    timeout: 180
  - name: "`gcd` is exported, and gives the greatest common divisor"
    run: |
      cd /home/learner/lab/rawmath || exit 0
      for pair in "48 18" "17 5" "0 7" "1071 462"; do
        wasmtime run --invoke gcd target/wasm32-unknown-unknown/release/rawmath.wasm $pair 2>/dev/null || echo "gcd $pair can't be called"
      done
    expect: "6\n1\n7\n21"
    timeout: 60
  - name: "`digits` is exported, and counts the digits"
    run: |
      cd /home/learner/lab/rawmath || exit 0
      for n in 0 9 10 1000000 9223372036854775807; do
        wasmtime run --invoke digits target/wasm32-unknown-unknown/release/rawmath.wasm $n 2>/dev/null || echo "digits $n can't be called"
      done
    expect: "1\n1\n2\n7\n19"
    timeout: 60
solution: |
  cd /home/learner/lab/rawmath
  cat >> Cargo.toml <<'TOML'

  [lib]
  crate-type = ["cdylib"]
  TOML
  cat > src/lib.rs <<'RS'
  //! Number functions for any WebAssembly host to call.

  /// The greatest common divisor of `a` and `b`
  #[unsafe(no_mangle)]
  pub extern "C" fn gcd(mut a: u64, mut b: u64) -> u64 {
      while b > 0 {
          (a, b) = (b, a % b);
      }
      a
  }

  /// How many decimal digits `n` has
  #[unsafe(no_mangle)]
  pub extern "C" fn digits(mut n: u64) -> u32 {
      let mut count = 1;
      while n >= 10 {
          n /= 10;
          count += 1;
      }
      count
  }
  RS
  cargo build --release --target wasm32-unknown-unknown
  wasmtime run --invoke gcd target/wasm32-unknown-unknown/release/rawmath.wasm 48 18
```

```task
id: bindgen-slug
title: A wasm-bindgen package
optional: true
goal: |
  `~/lab/slug` has a function that turns a title into the part of a URL that names a page, and a test for it. Make it a package that a web page can import:

  - `slugify(title: &str) -> String` is exported to JavaScript with wasm-bindgen, so the TypeScript declaration is `slugify(title: string): string`.
  - `cargo test` still runs the test on the host, and other Rust code can still use the crate.
  - `pkg/` has the JavaScript glue for `--target web`, made by the `wasm-bindgen` command from a release build for `wasm32-unknown-unknown`.

  The setup installs the `wasm-bindgen` command at 0.2.129 if it isn't there, which takes a minute.
hints:
  - "`cargo add wasm-bindgen@0.2.129` adds the crate at the command's version, which they have to share."
  - "`crate-type = [\"cdylib\", \"rlib\"]`: the `cdylib` is the `.wasm`, and the `rlib` is what tests, examples and other crates link with."
  - "`use wasm_bindgen::prelude::*;` and `#[wasm_bindgen]` on `slugify`."
  - "`wasm-bindgen --target web --out-dir pkg target/wasm32-unknown-unknown/release/slug.wasm`"
folder: /home/learner/lab/slug
setup: |
  rustup target list --installed | grep -q '^wasm32-unknown-unknown$' || rustup target add wasm32-unknown-unknown > /dev/null 2>&1
  [ -x /home/learner/.cargo/bin/wasm-bindgen ] || cargo install -q wasm-bindgen-cli --version 0.2.129 --locked > /dev/null 2>&1
  if [ ! -e /home/learner/lab/slug/Cargo.toml ]; then
    mkdir -p /home/learner/lab/slug/src
    cd /home/learner/lab/slug
    printf '[package]\nname = "slug"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  //! Turning titles into the part of a URL that names a page.

  /// `title` in lowercase, with each run of characters other than ASCII letters and digits made
  /// into one `-`, and none at either end
  pub fn slugify(title: &str) -> String {
      let mut slug = String::new();
      for c in title.chars() {
          if c.is_ascii_alphanumeric() {
              slug.push(c.to_ascii_lowercase());
          } else if slug.ends_with(|c: char| c.is_ascii_alphanumeric()) {
              slug.push('-');
          }
      }
      while slug.ends_with('-') {
          slug.pop();
      }
      slug
  }

  #[cfg(test)]
  mod tests {
      use super::slugify;

      #[test]
      fn makes_slugs() {
          assert_eq!(slugify("  Hello, World! "), "hello-world");
          assert_eq!(slugify("Rust & WebAssembly 2026"), "rust-webassembly-2026");
      }
  }
  RS
  fi
checks:
  - name: "`cargo test` passes, and other Rust code can still use `slugify`"
    run: |
      cd /home/learner/lab/slug || exit 0
      cargo test -q --offline > /var/tmp/slug.out 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/slug.out)"
      rm -rf /var/tmp/slug-probe && mkdir -p /var/tmp/slug-probe
      rsync -a --exclude target --exclude pkg --exclude .git /home/learner/lab/slug/ /var/tmp/slug-probe/
      cd /var/tmp/slug-probe && mkdir -p examples
      printf 'fn main() {\n    println!("{}", slug::slugify("Is it -- WASM?"));\n}\n' > examples/check_slug.rs
      cargo run -q --offline --example check_slug --target-dir /var/tmp/slug-target 2>/var/tmp/slug.err || echo "a Rust program can't use it: $(grep -m 1 -E '^error' /var/tmp/slug.err)"
    expect: "tests pass\nis-it-wasm"
    timeout: 240
  - name: "`slugify` is exported through wasm-bindgen, as `slugify(title: string): string`"
    run: |
      export PATH="/home/learner/.cargo/bin:$PATH"
      cd /home/learner/lab/slug || exit 0
      cargo build -q --offline --release --target wasm32-unknown-unknown --target-dir /var/tmp/slug-target 2>/var/tmp/slug.err || { echo "the build fails: $(grep -m 1 -E '^error' /var/tmp/slug.err)"; exit 0; }
      rm -rf /var/tmp/slug-pkg
      wasm-bindgen --target web --out-dir /var/tmp/slug-pkg /var/tmp/slug-target/wasm32-unknown-unknown/release/slug.wasm 2>/var/tmp/slug.err || { echo "wasm-bindgen fails: $(grep -m 1 -E 'error|schema' /var/tmp/slug.err)"; exit 0; }
      grep -h -o -E 'export function slugify\([^)]*\): [a-z]+' /var/tmp/slug-pkg/slug.d.ts || echo "slug.d.ts has no slugify"
    expect: "export function slugify(title: string): string"
    timeout: 240
  - name: "`pkg/` has the glue for `--target web`"
    run: |
      cd /home/learner/lab/slug || exit 0
      ls pkg 2>&1
      grep -q '__wbg_init as default' pkg/slug.js 2>/dev/null && echo "slug.js loads in a page" || echo "slug.js isn't the glue for --target web"
    expect: "slug.d.ts\nslug.js\nslug_bg.wasm\nslug_bg.wasm.d.ts\nslug.js loads in a page"
    timeout: 30
solution: |
  cd /home/learner/lab/slug
  cargo add wasm-bindgen@0.2.129
  cat >> Cargo.toml <<'TOML'

  [lib]
  crate-type = ["cdylib", "rlib"]
  TOML
  cat > src/lib.rs <<'RS'
  //! Turning titles into the part of a URL that names a page.

  use wasm_bindgen::prelude::*;

  /// `title` in lowercase, with each run of characters other than ASCII letters and digits made
  /// into one `-`, and none at either end
  #[wasm_bindgen]
  pub fn slugify(title: &str) -> String {
      let mut slug = String::new();
      for c in title.chars() {
          if c.is_ascii_alphanumeric() {
              slug.push(c.to_ascii_lowercase());
          } else if slug.ends_with(|c: char| c.is_ascii_alphanumeric()) {
              slug.push('-');
          }
      }
      while slug.ends_with('-') {
          slug.pop();
      }
      slug
  }

  #[cfg(test)]
  mod tests {
      use super::slugify;

      #[test]
      fn makes_slugs() {
          assert_eq!(slugify("  Hello, World! "), "hello-world");
          assert_eq!(slugify("Rust & WebAssembly 2026"), "rust-webassembly-2026");
      }
  }
  RS
  cargo test
  cargo build --release --target wasm32-unknown-unknown
  wasm-bindgen --target web --out-dir pkg target/wasm32-unknown-unknown/release/slug.wasm
  ls pkg
```
