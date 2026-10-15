---
id: bindgen
title: "bindgen"
summary: "Writing `extern` blocks by hand means copying every struct and function from a C header, and keeping the copies right. bindgen reads the header with libclang and writes them for you. This lesson runs it from a build script for a small C geometry library: the first bindings are 236 lines, most of them glibc's, which an allowlist cuts down to the library's own items, with their layout checked at compile time. Then it picks a safe style for a C enum, puts a safe API in front of the raw bindings, looks at the headers and environment variables Cargo now watches, and sees a `#define` that C and Rust read differently."
minutes: 50
objectives:
  - "Generate bindings for a C header from `build.rs` with bindgen, and include them in the crate"
  - "Limit the bindings to a library's own items with an allowlist"
  - "Read what bindgen makes of `#define`s, structs, functions and enums, and its layout checks"
  - "Choose between a Rust enum and a newtype for a C enum, and say why one of them can be undefined behavior"
  - "Wrap the bindings in a private module behind a safe API"
  - "Give C and bindgen the same configuration, so both see the same struct"
sources:
  - title: "The bindgen User Guide"
    url: https://rust-lang.github.io/rust-bindgen/
  - title: "bindgen, Requirements"
    url: https://rust-lang.github.io/rust-bindgen/requirements.html
  - title: "bindgen tutorial: Create a build.rs file, and include the generated bindings"
    url: https://rust-lang.github.io/rust-bindgen/tutorial-3.html
  - title: "bindgen, Allowlisting"
    url: https://rust-lang.github.io/rust-bindgen/allowlisting.html
  - title: "bindgen::Builder"
    url: https://docs.rs/bindgen/latest/bindgen/struct.Builder.html
  - title: "bindgen::CargoCallbacks"
    url: https://docs.rs/bindgen/latest/bindgen/struct.CargoCallbacks.html
resources:
  - title: "bindgen::EnumVariation"
    url: https://docs.rs/bindgen/latest/bindgen/enum.EnumVariation.html
    kind: reference
    note: "Every way bindgen can write a C enum, and the `Builder` method for each."
  - title: "bindgen, Command line usage"
    url: https://rust-lang.github.io/rust-bindgen/command-line-usage.html
    kind: reference
    note: "The `bindgen` program, for bindings you generate once and check in instead of in a build script."
  - title: "bindgen tutorial: Include the generated bindings in src/lib.rs"
    url: https://rust-lang.github.io/rust-bindgen/tutorial-4.html
    kind: guide
    note: "The `include!` line, and the `#![allow(...)]`s for C's names."
---
## A header, and a build script that reads it

Every `extern` block so far was written by hand, copied from a C header: each function, each struct, field by field. A mistake in the copy compiles, and is undefined behavior at run time. bindgen writes those declarations from the header itself: "bindgen automatically generates Rust FFI bindings to C and C++ libraries." `~/lab/geom` is a library over a small C geometry library in `csrc`:

```console runnable
$ cargo new -q --lib geom
$ cargo add -q --build cc bindgen && sed -n '/build-dependencies/,$p' Cargo.toml
[build-dependencies]
bindgen = "0.73.2"
cc = "1.8.0"
$ cat csrc/include/geom.h
#ifndef GEOM_H
#define GEOM_H

#include <stdint.h>

/** The most points a path can hold. */
#define GEOM_MAX_POINTS 64

/** A point in the plane. */
typedef struct {
    double x;
    double y;
} geom_point;

/** A path: up to GEOM_MAX_POINTS points, joined in order. */
typedef struct {
    uint32_t len;
    geom_point points[GEOM_MAX_POINTS];
} geom_path;

/** How a path is drawn. */
typedef enum {
    GEOM_OPEN,
    GEOM_CLOSED,
} geom_kind;

/** The distance from a to b. */
double geom_distance(const geom_point *a, const geom_point *b);

/** Adds p to the end of path. Returns 0, or -1 if the path is full. */
int geom_path_push(geom_path *path, geom_point p);

/** The length of path, drawn as kind: closed adds the way back to the first point. */
double geom_path_length(const geom_path *path, geom_kind kind);

#endif
$ cat csrc/geom.c
#include <math.h>

#include "geom.h"

double geom_distance(const geom_point *a, const geom_point *b)
{
    return hypot(b->x - a->x, b->y - a->y);
}

int geom_path_push(geom_path *path, geom_point p)
{
    if (path->len >= GEOM_MAX_POINTS) {
        return -1;
    }
    path->points[path->len++] = p;
    return 0;
}

double geom_path_length(const geom_path *path, geom_kind kind)
{
    double total = 0;
    for (uint32_t i = 1; i < path->len; i++) {
        total += geom_distance(&path->points[i - 1], &path->points[i]);
    }
    if (kind == GEOM_CLOSED && path->len > 1) {
        total += geom_distance(&path->points[path->len - 1], &path->points[0]);
    }
    return total;
}
$ cat build.rs
use std::env;
use std::path::PathBuf;

fn main() {
    println!("cargo::rerun-if-changed=csrc");
    cc::Build::new()
        .file("csrc/geom.c")
        .include("csrc/include")
        .compile("geom");

    let bindings = bindgen::Builder::default()
        .header("csrc/include/geom.h")
        .parse_callbacks(Box::new(bindgen::CargoCallbacks::new()))
        .generate()
        .expect("bindgen read geom.h");
    let out = PathBuf::from(env::var("OUT_DIR").unwrap());
    bindings
        .write_to_file(out.join("bindings.rs"))
        .expect("wrote bindings.rs");
}
$ cat src/lib.rs
include!(concat!(env!("OUT_DIR"), "/bindings.rs"));
```

- `cargo add --build cc bindgen` adds both as build dependencies: only `build.rs` uses them, and neither is linked into the library.
- `geom.h` has a `#define`, two structs, an enum and three functions, each with a `/** */` doc comment. A `geom_path` keeps its points in an array of `GEOM_MAX_POINTS`, and `len` says how many of them are in use.
- `build.rs` compiles `geom.c` with cc, as in the lesson on cc. Then `bindgen::Builder::default()` sets up a run of bindgen: `.header(…)` is the "input C/C++ header to generate bindings for", `.generate()` "Generate the Rust bindings using the options built up thus far", and `write_to_file` writes them into `OUT_DIR`, Cargo's folder for a build script's output, as `bindings.rs`. `CargoCallbacks` is for Cargo's benefit, and comes up again below.
- `src/lib.rs` is one line. `env!("OUT_DIR")` is the folder, at compile time, and `include!` pastes the file in, as if its Rust were written there. The bindgen tutorial does the same: "We can use the include! macro to dump our generated bindings right into our crate's main entry point, src/lib.rs".
- bindgen doesn't parse C itself: "bindgen leverages libclang to preprocess, parse, and type check C and C++ header files." The sandbox has libclang installed, so there's nothing to set up.

## Everything the header includes

The first build:

```console runnable
$ cargo build 2> build.log; tail -n 2 build.log
warning: `geom` (lib) generated 84 warnings
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 5.34s
$ grep -m 1 -A 6 '^warning' build.log
warning: type `__u_char` should have an upper camel case name
   --> /home/learner/lab/geom/target/debug/build/geom-9260273aed7c789c/out/bindings.rs:102:10
    |
102 | pub type __u_char = ::std::os::raw::c_uchar;
    |          ^^^^^^^^ help: convert the identifier to upper camel case: `UChar`
    |
    = note: `#[warn(non_camel_case_types)]` (part of `#[warn(nonstandard_style)]`) on by default
$ grep '^warning' build.log | tail -n 4
warning: constant `__glibc_c99_flexarr_available` should have an upper case name
warning: constant `geom_kind_GEOM_OPEN` should have an upper case name
warning: constant `geom_kind_GEOM_CLOSED` should have an upper case name
warning: `geom` (lib) generated 84 warnings
$ wc -l target/debug/build/geom-*/out/bindings.rs && grep -c '^pub const' target/debug/build/geom-*/out/bindings.rs
236 target/debug/build/geom-9260273aed7c789c/out/bindings.rs
101
$ grep -n -E 'geom|GEOM' target/debug/build/geom-*/out/bindings.rs | head -n 12
101:pub const GEOM_MAX_POINTS: u32 = 64;
196:pub struct geom_point {
202:    ["Size of geom_point"][::std::mem::size_of::<geom_point>() - 16usize];
203:    ["Alignment of geom_point"][::std::mem::align_of::<geom_point>() - 8usize];
204:    ["Offset of field: geom_point::x"][::std::mem::offset_of!(geom_point, x) - 0usize];
205:    ["Offset of field: geom_point::y"][::std::mem::offset_of!(geom_point, y) - 8usize];
207:#[doc = " A path: up to GEOM_MAX_POINTS points, joined in order."]
210:pub struct geom_path {
212:    pub points: [geom_point; 64usize],
216:    ["Size of geom_path"][::std::mem::size_of::<geom_path>() - 1032usize];
217:    ["Alignment of geom_path"][::std::mem::align_of::<geom_path>() - 8usize];
218:    ["Offset of field: geom_path::len"][::std::mem::offset_of!(geom_path, len) - 0usize];
```

- `cargo build 2> build.log` keeps Cargo's messages in a file. It built, with 84 warnings.
- The first one is about `__u_char`, at line 102 of `bindings.rs`, in `target/debug/build/geom-…/out`, the `OUT_DIR`. That's a glibc type: `geom.h` includes `<stdint.h>`, which includes glibc's own headers, and bindgen made bindings for everything they declare. `non_camel_case_types` is the lint for type names that aren't in Rust's style, and C's aren't.
- The last ones are `__glibc_c99_flexarr_available`, a glibc macro, and two constants of geom's enum, `geom_kind_GEOM_OPEN` and `geom_kind_GEOM_CLOSED`, which come up again below.
- 236 lines, with 101 constants: each `#define` of a number became a `pub const`, and most of them are glibc's.
- geom's own items start at line 101, with `pub const GEOM_MAX_POINTS: u32 = 64;`. Then `pub struct geom_point`, and after it a `const _: () = { … };` block: layout checks. Each line indexes a one-element array with Rust's number, `size_of::<geom_point>()`, minus clang's, 16. If they agree, that's index 0. If not, it's an index out of bounds, in a constant, so the build fails. The Builder docs: "Layout tests are generated by default."
- The comment on `geom_path` is now a `#[doc = …]` attribute: bindgen keeps the header's doc comments, and rustdoc shows them.
- `points: [geom_point; 64usize]` has the macro's value at the time bindgen read the header. `geom_path` is 1032 bytes: 4 for `len`, 4 of padding so the doubles start at a multiple of 8, and 64 points of 16.

## An allowlist

bindgen can keep only the items whose names match:

```console runnable
$ grep -n -B 1 -A 1 allowlist build.rs
12-        .header("csrc/include/geom.h")
13:        .allowlist_item("(geom|GEOM)_.*")
14-        .parse_callbacks(Box::new(bindgen::CargoCallbacks::new()))
$ cargo build -q 2>&1 | grep -E '^warning' | sort | uniq -c
      1 warning: constant `geom_kind_GEOM_CLOSED` should have an upper case name
      1 warning: constant `geom_kind_GEOM_OPEN` should have an upper case name
      1 warning: type `geom_kind` should have an upper camel case name
$ cat target/debug/build/geom-*/out/bindings.rs
/* automatically generated by rust-bindgen 0.73.2 */

pub const GEOM_MAX_POINTS: u32 = 64;
#[doc = " A point in the plane."]
#[repr(C)]
#[derive(Debug, Copy, Clone)]
pub struct geom_point {
    pub x: f64,
    pub y: f64,
}
#[allow(clippy::unnecessary_operation, clippy::identity_op)]
const _: () = {
    ["Size of geom_point"][::std::mem::size_of::<geom_point>() - 16usize];
    ["Alignment of geom_point"][::std::mem::align_of::<geom_point>() - 8usize];
    ["Offset of field: geom_point::x"][::std::mem::offset_of!(geom_point, x) - 0usize];
    ["Offset of field: geom_point::y"][::std::mem::offset_of!(geom_point, y) - 8usize];
};
#[doc = " A path: up to GEOM_MAX_POINTS points, joined in order."]
#[repr(C)]
#[derive(Debug, Copy, Clone)]
pub struct geom_path {
    pub len: u32,
    pub points: [geom_point; 64usize],
}
#[allow(clippy::unnecessary_operation, clippy::identity_op)]
const _: () = {
    ["Size of geom_path"][::std::mem::size_of::<geom_path>() - 1032usize];
    ["Alignment of geom_path"][::std::mem::align_of::<geom_path>() - 8usize];
    ["Offset of field: geom_path::len"][::std::mem::offset_of!(geom_path, len) - 0usize];
    ["Offset of field: geom_path::points"][::std::mem::offset_of!(geom_path, points) - 8usize];
};
pub const geom_kind_GEOM_OPEN: geom_kind = 0;
pub const geom_kind_GEOM_CLOSED: geom_kind = 1;
#[doc = " How a path is drawn."]
pub type geom_kind = ::std::os::raw::c_uint;
unsafe extern "C" {
    #[doc = " The distance from a to b."]
    pub fn geom_distance(a: *const geom_point, b: *const geom_point) -> f64;
}
unsafe extern "C" {
    #[doc = " Adds p to the end of path. Returns 0, or -1 if the path is full."]
    pub fn geom_path_push(path: *mut geom_path, p: geom_point) -> ::std::os::raw::c_int;
}
unsafe extern "C" {
    #[doc = " The length of path, drawn as kind: closed adds the way back to the first point."]
    pub fn geom_path_length(path: *const geom_path, kind: geom_kind) -> f64;
}
```

- `.allowlist_item("(geom|GEOM)_.*")` matches the names that start with `geom_` or `GEOM_`. The Builder docs: "Generate bindings for the given item, regardless of whether it is a type, function, module, etc." and "Regular expressions are supported." The user guide: "If we specify allowlisting rules, then bindgen will only generate bindings to types, functions, and global variables that match the allowlisting rules, or are transitively used by a definition that matches them." So a type that `geom_path` used would come along, whatever its name.
- 3 warnings are left, all about `geom_kind`.
- What's left fits on a screen, and the first line says what wrote it, `rust-bindgen 0.73.2`.
- Each struct is `#[repr(C)]`, with C's layout, and derives `Debug`, `Copy` and `Clone`. `uint32_t` became `u32` and `double` `f64`: bindgen uses Rust's own types for C's fixed-size ones. `int` became `::std::os::raw::c_int`, the same type as `std::ffi::c_int`.
- The layout block for `geom_path` checks the padding too: `points` is at offset 8.
- The enum isn't a Rust enum. It's a type, `pub type geom_kind = ::std::os::raw::c_uint;`, and a constant for each value, named after the enum and the value, which is why they warned: they aren't in upper case. That's bindgen's default style: "If this method is not called, the EnumVariation::Consts style will be used by default."
- Each function is in an `unsafe extern "C"` block of its own, with its doc comment. Pointers became `*const` and `*mut`, and `geom_path_push` takes its `geom_point` by value, as in C. Every function is unsafe to call: bindgen can't know which ones are safe.

## C enums

`geom_kind` as a Rust enum, and then as a newtype:

```console runnable
$ grep -n rustified build.rs
14:        .rustified_enum("geom_kind")
$ cargo build -q 2>/dev/null; grep -n -B 2 -A 5 'pub enum geom_kind' target/debug/build/geom-*/out/bindings.rs
33-#[doc = " How a path is drawn."]
34-#[derive(Debug, Copy, Clone, Hash, PartialEq, Eq)]
35:pub enum geom_kind {
36-    GEOM_OPEN = 0,
37-    GEOM_CLOSED = 1,
38-}
39-unsafe extern "C" {
40-    #[doc = " The distance from a to b."]
$ grep -n newtype build.rs
14:        .newtype_enum("geom_kind")
$ cargo build -q 2>/dev/null; grep -n -A 9 'impl geom_kind' target/debug/build/geom-*/out/bindings.rs
32:impl geom_kind {
33-    pub const GEOM_OPEN: geom_kind = geom_kind(0);
34-    pub const GEOM_CLOSED: geom_kind = geom_kind(1);
35-}
36-#[repr(transparent)]
37-#[doc = " How a path is drawn."]
38-#[derive(Debug, Copy, Clone, Hash, PartialEq, Eq)]
39-pub struct geom_kind(pub ::std::os::raw::c_uint);
40-unsafe extern "C" {
41-    #[doc = " The distance from a to b."]
```

- `.rustified_enum("geom_kind")`: "Mark the given enum as a Rust enum." Now it's `pub enum geom_kind`, with `GEOM_OPEN = 0` and `GEOM_CLOSED = 1`, and more derives, `PartialEq` and `Eq` among them.
- The same docs warn: "Use this with caution, creating an instance of a Rust enum with an invalid value will cause undefined behaviour. To avoid this, use the Builder::newtype_enum style instead." A C enum is an integer, and C code can store any integer in one: `(geom_kind)7` is fine C. A Rust enum can only hold its variants, and the compiler counts on it. If a C function returned a 7 as a Rust `geom_kind`, or left one in a struct field, that would be undefined behavior.
- `.newtype_enum("geom_kind")`: "an integer newtype will be declared to represent the enum type and its variants will be represented as constants inside of this type's impl block." `geom_kind` is a struct around a `c_uint`, and `#[repr(transparent)]` gives it the `c_uint`'s layout. Every `c_uint` is a valid `geom_kind`, and `geom_kind::GEOM_OPEN` still reads like a variant. With `PartialEq`, `kind == geom_kind::GEOM_CLOSED` works. A `match` on one needs a `_` arm, for the values C didn't name.
- So `newtype_enum` is the safe choice for an enum that comes back from C. `rustified_enum` is fine for one that only goes from Rust to C, where Rust picks the values.

## A safe API in front

The bindings are C's API, in Rust: raw pointers, C's names, and `unsafe` on every call. A library puts them in a private module and offers a safe API on top:

```console runnable
$ cat src/lib.rs
//! Safe Rust for the C geometry library in csrc.

mod ffi {
    #![allow(non_camel_case_types)]
    include!(concat!(env!("OUT_DIR"), "/bindings.rs"));
}

pub use ffi::geom_kind as Kind;
pub use ffi::geom_point as Point;

/// The distance from a to b.
pub fn distance(a: &Point, b: &Point) -> f64 {
    // SAFETY: a and b are points, which geom_distance only reads
    unsafe { ffi::geom_distance(a, b) }
}

/// A path of up to Path::CAPACITY points.
pub struct Path(ffi::geom_path);

impl Path {
    /// The most points a path can hold.
    pub const CAPACITY: usize = ffi::GEOM_MAX_POINTS as usize;

    /// An empty path.
    pub fn new() -> Self {
        let origin = Point { x: 0.0, y: 0.0 };
        Path(ffi::geom_path {
            len: 0,
            points: [origin; Self::CAPACITY],
        })
    }

    /// Adds p to the end of the path, or gives it back if the path is full.
    pub fn push(&mut self, p: Point) -> Result<(), Point> {
        // SAFETY: self.0 is a path, with len points in it
        match unsafe { ffi::geom_path_push(&mut self.0, p) } {
            0 => Ok(()),
            _ => Err(p),
        }
    }

    /// The length of the path, drawn as kind.
    pub fn length(&self, kind: Kind) -> f64 {
        // SAFETY: self.0 is a path, with len points in it
        unsafe { ffi::geom_path_length(&self.0, kind) }
    }
}

impl Default for Path {
    fn default() -> Self {
        Self::new()
    }
}
$ cat examples/demo.rs
use geom::{Kind, Path, Point, distance};

fn main() {
    let a = Point { x: 0.0, y: 0.0 };
    let b = Point { x: 3.0, y: 4.0 };
    println!("distance {}", distance(&a, &b));
    let mut square = Path::new();
    for (x, y) in [(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)] {
        square.push(Point { x, y }).expect("room for 4 points");
    }
    let open = square.length(Kind::GEOM_OPEN);
    let closed = square.length(Kind::GEOM_CLOSED);
    println!("open {open}, closed {closed}");
    println!(
        "{} points at most, {} bytes",
        Path::CAPACITY,
        size_of::<Path>()
    );
}
$ cargo run -q --example demo
distance 5
open 3, closed 4
64 points at most, 1032 bytes
```

- `mod ffi` holds the bindings, and the rest of the crate reaches them as `ffi::…`. Users of the crate can't, since the module isn't `pub`. `#![allow(non_camel_case_types)]` is an inner attribute, for the whole module, so C's type names don't warn. The tutorial does it too: "Because bzip2's symbols do not follow Rust's style conventions, we suppress a bunch of warnings with a few #![allow(...)] pragmas."
- `Kind` and `Point` are the generated types, made public under Rust names. Any value of them is valid: two `f64`s, and, as a newtype, any `c_uint`.
- `distance` takes references, which coerce to the `*const geom_point`s `geom_distance` wants, and a reference always points to a valid point: that's the `SAFETY` comment.
- `Path` isn't the generated `geom_path`, but a struct around one, with the field private. C trusts `len`: with a `len` of 100, `geom_path_length` would read past the end of the array. Only `push`, through C, changes it.
- `CAPACITY` is the macro's constant, as a `usize`. `[origin; Self::CAPACITY]` has to be the length of the struct's array: with another number, it wouldn't compile.
- `push` gives the point back in an `Err` when C says the path is full, and `Default` is there because Clippy's `new_without_default` asks for one, for a `new` with no arguments.
- `distance 5`: from (0, 0) to (3, 4). `open 3, closed 4`: three sides of a unit square, and then the way back to the start. `64 points at most, 1032 bytes`: a `Path` is the size of a `geom_path`, the size the layout check checked.

## What Cargo watches now

`CargoCallbacks` prints lines for Cargo while bindgen works. `cargo build -vv` shows a build script's output, after a `touch`, which makes the script run again:

```console runnable
$ touch csrc/include/geom.h && cargo build -vv > build.log 2>&1; grep -c . build.log
130
$ grep -o -E 'cargo::?rerun-if-changed=[^ ]*' build.log | sort -u
cargo::rerun-if-changed=csrc
cargo:rerun-if-changed=/usr/include/aarch64-linux-gnu/bits/libc-header-start.h
cargo:rerun-if-changed=/usr/include/aarch64-linux-gnu/bits/long-double.h
cargo:rerun-if-changed=/usr/include/aarch64-linux-gnu/bits/stdint-intn.h
cargo:rerun-if-changed=/usr/include/aarch64-linux-gnu/bits/stdint-least.h
cargo:rerun-if-changed=/usr/include/aarch64-linux-gnu/bits/stdint-uintn.h
cargo:rerun-if-changed=/usr/include/aarch64-linux-gnu/bits/time64.h
cargo:rerun-if-changed=/usr/include/aarch64-linux-gnu/bits/timesize.h
cargo:rerun-if-changed=/usr/include/aarch64-linux-gnu/bits/types.h
cargo:rerun-if-changed=/usr/include/aarch64-linux-gnu/bits/typesizes.h
cargo:rerun-if-changed=/usr/include/aarch64-linux-gnu/bits/wchar.h
cargo:rerun-if-changed=/usr/include/aarch64-linux-gnu/bits/wordsize.h
cargo:rerun-if-changed=/usr/include/aarch64-linux-gnu/gnu/stubs-lp64.h
cargo:rerun-if-changed=/usr/include/aarch64-linux-gnu/gnu/stubs.h
cargo:rerun-if-changed=/usr/include/aarch64-linux-gnu/sys/cdefs.h
cargo:rerun-if-changed=/usr/include/clang/21.1.8/include/stdint.h
cargo:rerun-if-changed=/usr/include/features-time64.h
cargo:rerun-if-changed=/usr/include/features.h
cargo:rerun-if-changed=/usr/include/stdc-predef.h
cargo:rerun-if-changed=/usr/include/stdint.h
cargo:rerun-if-changed=csrc/include/geom.h
$ grep -o -E 'cargo::?rerun-if-env-changed=[^ ]*' build.log | sort -u | grep -c .
23
$ grep -o -E 'cargo::?rerun-if-env-changed=[^ ]*' build.log | sort -u | grep -E 'BINDGEN|=CC|=CFLAGS'
cargo:rerun-if-env-changed=BINDGEN_EXTRA_CLANG_ARGS
cargo:rerun-if-env-changed=BINDGEN_EXTRA_CLANG_ARGS_aarch64-unknown-linux-gnu
cargo:rerun-if-env-changed=BINDGEN_EXTRA_CLANG_ARGS_aarch64_unknown_linux_gnu
cargo:rerun-if-env-changed=CC
cargo:rerun-if-env-changed=CC_ENABLE_DEBUG_OUTPUT
cargo:rerun-if-env-changed=CC_FORCE_DISABLE
cargo:rerun-if-env-changed=CC_aarch64-unknown-linux-gnu
cargo:rerun-if-env-changed=CC_aarch64_unknown_linux_gnu
cargo:rerun-if-env-changed=CFLAGS
cargo:rerun-if-env-changed=CFLAGS_aarch64-unknown-linux-gnu
cargo:rerun-if-env-changed=CFLAGS_aarch64_unknown_linux_gnu
```

- 130 lines in all. The first list is the `rerun-if-changed` lines: `csrc`, from the `println!` in `build.rs`, and 20 from bindgen: `csrc/include/geom.h`, and every header clang opened for it. That's clang's own `stdint.h`, under `/usr/include/clang/21.1.8`, then glibc's, and the glibc headers it includes. The docs: "A ParseCallbacks implementation that will act on file includes by echoing a rerun-if-changed line and on env variable usage by echoing a rerun-if-env-changed line".
- So a glibc or clang upgrade, which changes those files, makes Cargo run `build.rs` again, and the bindings are generated again. bindgen's lines say `cargo:`, with one colon, the older form that Cargo still reads.
- 23 `rerun-if-env-changed` lines. Three are bindgen's: `BINDGEN_EXTRA_CLANG_ARGS`, plain and for the target, written with `-` and with `_`, extra arguments for clang, which bindgen reads from the environment. The others are cc's: `CC`, `CFLAGS`, `AR` and the like, which it reads to find the compiler and its flags. Setting any of them to something new reruns `build.rs`.

## One configuration for C and for bindgen

A header can let the build pick a value: `#ifndef` keeps 64 as the default, for a build that doesn't define `GEOM_MAX_POINTS` itself. This build defines it as 8, for cc:

```console runnable
$ grep -n -A 3 'ifndef GEOM_MAX' csrc/include/geom.h
7:#ifndef GEOM_MAX_POINTS
8-#define GEOM_MAX_POINTS 64
9-#endif
10-
$ grep -n -B 3 -A 1 'define(' build.rs
6-    cc::Build::new()
7-        .file("csrc/geom.c")
8-        .include("csrc/include")
9:        .define("GEOM_MAX_POINTS", "8")
10-        .compile("geom");
$ cat examples/demo.rs
use geom::{Path, Point};

fn main() {
    let mut path = Path::new();
    let taken = (0..100)
        .filter(|&i| {
            path.push(Point {
                x: f64::from(i),
                y: 0.0,
            })
            .is_ok()
        })
        .count();
    println!(
        "Rust says {} points at most, C took {taken}",
        Path::CAPACITY
    );
}
$ cargo run -q --example demo
Rust says 64 points at most, C took 8
$ cat build.rs
use std::env;
use std::path::PathBuf;

/// The most points a path can hold, for the C and for bindgen.
const MAX_POINTS: &str = "8";

fn main() {
    println!("cargo::rerun-if-changed=csrc");
    cc::Build::new()
        .file("csrc/geom.c")
        .include("csrc/include")
        .define("GEOM_MAX_POINTS", MAX_POINTS)
        .compile("geom");

    let bindings = bindgen::Builder::default()
        .header("csrc/include/geom.h")
        .clang_arg(format!("-DGEOM_MAX_POINTS={MAX_POINTS}"))
        .allowlist_item("(geom|GEOM)_.*")
        .newtype_enum("geom_kind")
        .parse_callbacks(Box::new(bindgen::CargoCallbacks::new()))
        .generate()
        .expect("bindgen read geom.h");
    let out = PathBuf::from(env::var("OUT_DIR").unwrap());
    bindings
        .write_to_file(out.join("bindings.rs"))
        .expect("wrote bindings.rs");
}
$ cargo run -q --example demo
error[E0425]: cannot find value `GEOM_MAX_POINTS` in module `ffi`
  --> src/lib.rs:22:38
   |
22 |     pub const CAPACITY: usize = ffi::GEOM_MAX_POINTS as usize;
   |                                      ^^^^^^^^^^^^^^^ not found in `ffi`

For more information about this error, try `rustc --explain E0425`.
error: could not compile `geom` (lib) due to 1 previous error
$ grep -n -E 'GEOM_MAX_POINTS|points:' target/debug/build/geom-*/out/bindings.rs
17:#[doc = " A path: up to GEOM_MAX_POINTS points, joined in order."]
22:    pub points: [geom_point; 8usize],
$ grep -n -B 1 -A 5 'header_contents' build.rs
15-    let bindings = bindgen::Builder::default()
16:        .header_contents(
17-            "config.h",
18-            &format!("#define GEOM_MAX_POINTS {MAX_POINTS}\n"),
19-        )
20-        .header("csrc/include/geom.h")
21-        .allowlist_item("(geom|GEOM)_.*")
$ cargo run -q --example demo
Rust says 8 points at most, C took 8
$ grep -n -E 'GEOM_MAX_POINTS|points:' target/debug/build/geom-*/out/bindings.rs
3:pub const GEOM_MAX_POINTS: u32 = 8;
18:#[doc = " A path: up to GEOM_MAX_POINTS points, joined in order."]
23:    pub points: [geom_point; 8usize],
$ cargo clippy -q --all-targets 2>&1 | head -n 20
```

- `.define("GEOM_MAX_POINTS", "8")` is `-DGEOM_MAX_POINTS=8` for the C compiler. The demo pushes 100 points, and counts the ones C took.
- `Rust says 64 points at most, C took 8`. bindgen read `geom.h` without the define, so Rust's `geom_path` has room for 64 points, and is 1032 bytes. The C was compiled with 8, and its `geom_path` is 136 bytes. They're two different structs with the same name, and the layout checks passed: they compare Rust's struct with the one clang saw, and clang saw 64.
- Here C stops at its own 8, inside Rust's bigger array, so nothing breaks. The other way round, 8 in Rust and 64 in C, C would write past the end of Rust's array: undefined behavior, from a build setting.
- `MAX_POINTS` is the one place for the number now, and `.clang_arg(format!("-DGEOM_MAX_POINTS={MAX_POINTS}"))` passes it to bindgen's clang: "Add an argument to be passed straight through to Clang."
- `cannot find value GEOM_MAX_POINTS in module ffi`. The array is right, `[geom_point; 8usize]`, but the constant is gone. bindgen makes constants of the `#define`s in the headers it reads, and the `#define` in `geom.h` was skipped: the only definition of `GEOM_MAX_POINTS` was on clang's command line.
- `.header_contents("config.h", …)` gives bindgen a header that's only in memory: "Add contents as an input C/C++ header named name." and "This can be used to inject additional C/C++ code as an input without having to create additional header files." It holds the `#define`, and bindgen reads it before `geom.h`: the array has 8 points, so the `#ifndef` skipped the 64.
- `Rust says 8 points at most, C took 8`, and `pub const GEOM_MAX_POINTS: u32 = 8;` is back, at line 3, because the `#define` came from a header. Clippy has nothing to say.
- Whatever changes how C reads a header, a define, an include path, has to go to both cc and bindgen, or Rust's structs and C's can differ with no error. One constant in `build.rs`, passed to both, keeps them the same.

## Check yourself

```quiz
id: allowlist-transitive
question: "`build.rs` has `.allowlist_item(\"geom_path\")`, and nothing else allowlisted. `geom_path` has a field of type `geom_point`. Which structs are in the bindings?"
options:
  - text: "`geom_path` and `geom_point`: bindgen adds what an allowlisted item uses, whatever its name"
    correct: true
  - text: "Only `geom_path`, so the bindings don't compile"
    why: "The allowlist is transitive: \"or are transitively used by a definition that matches them\"."
  - text: "Everything in the header, since `geom_point` has to come along"
    why: "Only what `geom_path` uses comes along. The functions, the enum and glibc's types stay out."
explain: "An allowlist picks the roots. bindgen follows the types they use, so the bindings always compile."
```

```quiz
id: layout-tests
question: "What does `[\"Size of geom_path\"][::std::mem::size_of::<geom_path>() - 1032usize];` in a `const _: () = { … };` block do?"
options:
  - text: "Fails the build if Rust's `geom_path` isn't 1032 bytes, the size clang gave it: any other size is an index out of bounds, in a constant"
    correct: true
  - text: "Panics at run time, the first time a `geom_path` is made, if the sizes differ"
    why: "It's a constant, so the compiler evaluates it, and an out-of-bounds index is a compile error. Nothing of it is left at run time."
  - text: "Nothing: `const _` is never used, so the compiler skips it"
    why: "An unnamed constant is still evaluated. That's what it's for here."
explain: "\"Layout tests are generated by default.\" They compare Rust's layout with what clang saw when bindgen read the header."
```

```quiz
id: rustified-ub
question: "A C function returns a `geom_kind`. Why is `.rustified_enum(\"geom_kind\")` risky for it?"
options:
  - text: "C can return any integer as a `geom_kind`, and a Rust enum holding a value that isn't one of its variants is undefined behavior"
    correct: true
  - text: "A Rust enum is a different size from a C enum"
    why: "bindgen gives it C's representation. The size isn't the problem, the values are."
  - text: "Rust enums can't be returned from `extern \"C\"` functions"
    why: "They can, and bindgen declares them so. It's a value outside the variants that's undefined behavior."
explain: "\"Use this with caution, creating an instance of a Rust enum with an invalid value will cause undefined behaviour. To avoid this, use the Builder::newtype_enum style instead.\""
```

```quiz
id: newtype-match
question: "With `.newtype_enum(\"geom_kind\")`, a `match` with arms for `Kind::GEOM_OPEN` and `Kind::GEOM_CLOSED` doesn't compile without a `_` arm. Why?"
options:
  - text: "`geom_kind` is a struct around a `c_uint`, so it can hold any number, and the two constants name only two of them"
    correct: true
  - text: "Constants can't be used as patterns"
    why: "They can, for a type that derives `PartialEq` and `Eq`, as bindgen's newtype does. The arms are fine, they just don't cover every value."
  - text: "bindgen's newtype is `#[non_exhaustive]`"
    why: "It isn't. It's an ordinary struct with a public `c_uint` field, and every `c_uint` is a value of it."
explain: "That's the point of the newtype: a value C didn't name is still a valid `geom_kind`, and the `_` arm handles it."
```

```quiz
id: private-field
question: "The wrapper re-exports `geom_point` as `Point`, but wraps `geom_path` in `Path` with a private field. Why not re-export `geom_path` as well?"
options:
  - text: "C trusts its `len`: a user could set it past the array, and `geom_path_length` would read past the end"
    correct: true
  - text: "`geom_path` isn't `Copy`, so it can't be re-exported"
    why: "It derives `Copy`, and a `pub use` would work. The problem is what users could do with its public fields."
  - text: "A re-exported type keeps its C name"
    why: "`pub use ffi::geom_path as Path;` would rename it, as `Point` was renamed."
explain: "Any two `f64`s make a valid point. A path is only valid with `len` at most the array's length, so only `push`, through C, changes it."
```

```quiz
id: rerun-headers
question: "With `CargoCallbacks`, bindgen printed a `rerun-if-changed` line for `/usr/include/stdint.h`, and for other glibc headers. What does that get you?"
options:
  - text: "If a glibc upgrade changes those headers, Cargo runs `build.rs` again, and the bindings match the new ones"
    correct: true
  - text: "Cargo copies the headers into `OUT_DIR`"
    why: "A `rerun-if-changed` line only tells Cargo what to watch. Nothing is copied."
  - text: "Nothing: Cargo ignores files outside the package"
    why: "It watches any path a build script names. The default is the package's files, until a script prints its own lines."
explain: "\"A ParseCallbacks implementation that will act on file includes by echoing a rerun-if-changed line and on env variable usage by echoing a rerun-if-env-changed line\"."
```

```quiz
id: define-mismatch
question: "cc compiled the C with `-DGEOM_MAX_POINTS=8`, and bindgen read the header without it. The layout checks passed. Why didn't they catch it?"
options:
  - text: "They compare Rust's structs with the ones clang saw when bindgen ran, and clang saw 64 points, as Rust did"
    correct: true
  - text: "Layout checks only run in release builds"
    why: "They're constants, checked by every build. They checked the wrong thing for this mistake: bindgen's view of the header, not the C compiler's."
  - text: "The two structs are the same size"
    why: "They aren't: 1032 bytes in Rust, and 136 in the C, with room for 8 points."
explain: "Rust's `geom_path` and C's were two different structs. Only giving cc and bindgen the same configuration keeps them the same."
```

```quiz
id: clang-arg-const
question: "With `.clang_arg(\"-DGEOM_MAX_POINTS=8\")`, the struct's array had 8 points, but `ffi::GEOM_MAX_POINTS` was gone. Why?"
options:
  - text: "bindgen makes constants of `#define`s in the headers it reads, and the `#ifndef` skipped the one in `geom.h`: the only definition was on clang's command line"
    correct: true
  - text: "`clang_arg` turns off constants for macros"
    why: "It passes one argument to clang, and changes nothing else bindgen does. What changed is where the macro was defined."
  - text: "The allowlist doesn't match `GEOM_MAX_POINTS`"
    why: "`(geom|GEOM)_.*` matches it, and it was generated before the `clang_arg`."
explain: "`header_contents` put the `#define` in a header, one only bindgen's memory has, and the constant came back."
```

```command
id: find-bindings
question: "In `~/lab/geom`, find every `bindings.rs` under `target` with `find`."
accept: [find target -name bindings.rs]
pattern: '^find (\./)?target/? -name (bindings\.rs|"bindings\.rs"|''bindings\.rs'')$'
placeholder: find target …
```

## Practice

```task
id: clock
title: Bindings for a clock library
goal: |
  `~/lab/clock` is a library over the C library in `csrc`. `build.rs` compiles `csrc/clock.c` with cc, and `csrc/include/clock.h` declares it:

      #define CLOCK_DAY_MINUTES 1440

      typedef struct {
          uint8_t hour;
          uint8_t minute;
      } clock_time;

      int clock_parse(const char *text, clock_time *out);
      uint16_t clock_minutes_until(clock_time a, clock_time b);

  `clock_parse` reads `HH:MM` into `out`, and returns 0, or -1 if `text` isn't a time of day. `clock_minutes_until` counts the minutes from `a` to `b`, going forward, past midnight if it has to.

  Generate the bindings in `build.rs` with bindgen, into `bindings.rs` in `OUT_DIR`, for the library's own items only, the ones named `clock_…` and `CLOCK_…`. Then write the library in `src/lib.rs`, with the bindings in a private module:

  - `Time`, which is `clock_time`, with its `hour` and `minute`;
  - `DAY_MINUTES`, a `u16`, which is `CLOCK_DAY_MINUTES`;
  - `parse(text: &str) -> Option<Time>`, with `clock_parse`, which is `None` for a `text` that isn't a time of day, one with a NUL in it among them;
  - `minutes_until(a: Time, b: Time) -> u16`, with `clock_minutes_until`.

  The `bindgen` and `cc` build dependencies are in `Cargo.toml` already.
hints:
  - "`bindgen::Builder::default().header(\"csrc/include/clock.h\")`, then `.allowlist_item(\"(clock|CLOCK)_.*\")`, `.generate()` and `write_to_file`, as in the lesson."
  - "`mod ffi { include!(concat!(env!(\"OUT_DIR\"), \"/bindings.rs\")); }`, with `#![allow(non_camel_case_types)]` at the top of the module, and `pub use ffi::clock_time as Time;`."
  - "`CString::new(text).ok()?` turns a `text` with a NUL into `None`. `clock_parse` fills in a `Time` you pass it as `&mut time`."
folder: /home/learner/lab/clock
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/clock/Cargo.toml ]; then
    pkg /home/learner/lab/clock
    printf '\n[build-dependencies]\nbindgen = "0.73"\ncc = "1"\n' >> /home/learner/lab/clock/Cargo.toml
    mkdir -p /home/learner/lab/clock/csrc/include
    cat > /home/learner/lab/clock/csrc/include/clock.h <<'C'
  #ifndef CLOCK_H
  #define CLOCK_H

  #include <stdint.h>

  /** The minutes in a day. */
  #define CLOCK_DAY_MINUTES 1440

  /** A time of day, on a 24-hour clock. */
  typedef struct {
      uint8_t hour;
      uint8_t minute;
  } clock_time;

  /** Reads "HH:MM" into out. Returns 0, or -1 if text isn't a time of day. */
  int clock_parse(const char *text, clock_time *out);

  /** The minutes from a to b, going forward: 0 to CLOCK_DAY_MINUTES - 1. */
  uint16_t clock_minutes_until(clock_time a, clock_time b);

  #endif
  C
    cat > /home/learner/lab/clock/csrc/clock.c <<'C'
  #include <stdio.h>

  #include "clock.h"

  int clock_parse(const char *text, clock_time *out)
  {
      unsigned hour;
      unsigned minute;
      int used = 0;
      if (sscanf(text, "%2u:%2u%n", &hour, &minute, &used) != 2 || text[used] != '\0') {
          return -1;
      }
      if (hour > 23 || minute > 59) {
          return -1;
      }
      out->hour = (uint8_t)hour;
      out->minute = (uint8_t)minute;
      return 0;
  }

  uint16_t clock_minutes_until(clock_time a, clock_time b)
  {
      int from = a.hour * 60 + a.minute;
      int to = b.hour * 60 + b.minute;
      return (uint16_t)((to - from + CLOCK_DAY_MINUTES) % CLOCK_DAY_MINUTES);
  }
  C
    cat > /home/learner/lab/clock/build.rs <<'RS'
  fn main() {
      println!("cargo::rerun-if-changed=csrc");
      cc::Build::new()
          .file("csrc/clock.c")
          .include("csrc/include")
          .compile("clock");
  }
  RS
    cat > /home/learner/lab/clock/src/lib.rs <<'RS'
  //! Times of day, with the C library in csrc.

  /// Reads "HH:MM", or None if text isn't a time of day.
  pub fn parse(text: &str) -> Option<Time> {
      todo!()
  }

  /// The minutes from a to b, going forward.
  pub fn minutes_until(a: Time, b: Time) -> u16 {
      todo!()
  }
  RS
  fi
checks:
  - name: parse and minutes_until give C's answers
    run: |
      sy-test /home/learner/lab/clock <<'RS'
      use clock::{DAY_MINUTES, Time, minutes_until, parse};

      #[test]
      fn times_of_day() {
          let t = parse("07:05").expect("07:05 is a time of day");
          assert_eq!((t.hour, t.minute), (7, 5));
          let t = parse("23:59").expect("23:59 is a time of day");
          assert_eq!((t.hour, t.minute), (23, 59));
      }

      #[test]
      fn not_times_of_day() {
          for text in ["24:00", "12:60", "noon", "12:30pm", "", "12:30\0"] {
              assert!(parse(text).is_none(), "{text:?} isn't a time of day");
          }
      }

      #[test]
      fn minutes_forward() {
          let t = |hour, minute| Time { hour, minute };
          assert_eq!(minutes_until(t(9, 0), t(17, 30)), 510);
          assert_eq!(minutes_until(t(23, 0), t(1, 15)), 135);
          assert_eq!(minutes_until(t(8, 0), t(8, 0)), 0);
          assert_eq!(DAY_MINUTES, 1440);
      }
      RS
    expect: ok
    timeout: 300
  - name: bindgen wrote bindings.rs, with the library's items only
    run: |
      sy-test /home/learner/lab/clock <<'RS'
      #[test]
      fn bindings_from_bindgen() {
          let path = concat!(env!("OUT_DIR"), "/bindings.rs");
          let bindings = std::fs::read_to_string(path).expect("build.rs wrote no bindings.rs in OUT_DIR");
          assert!(bindings.contains("automatically generated by rust-bindgen"), "bindgen didn't write bindings.rs");
          assert!(bindings.contains("pub fn clock_parse("), "bindings.rs has no clock_parse");
          assert!(!bindings.contains("__uint8_t"), "bindings.rs has glibc's types too: allowlist the library's items");
      }
      RS
    expect: ok
    timeout: 180
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/clock
    expect: ok
    timeout: 180
solution: |
  cd /home/learner/lab/clock
  cat > build.rs <<'RS'
  use std::env;
  use std::path::PathBuf;

  fn main() {
      println!("cargo::rerun-if-changed=csrc");
      cc::Build::new()
          .file("csrc/clock.c")
          .include("csrc/include")
          .compile("clock");

      let bindings = bindgen::Builder::default()
          .header("csrc/include/clock.h")
          .allowlist_item("(clock|CLOCK)_.*")
          .parse_callbacks(Box::new(bindgen::CargoCallbacks::new()))
          .generate()
          .expect("bindgen read clock.h");
      let out = PathBuf::from(env::var("OUT_DIR").unwrap());
      bindings
          .write_to_file(out.join("bindings.rs"))
          .expect("wrote bindings.rs");
  }
  RS
  cat > src/lib.rs <<'RS'
  //! Times of day, with the C library in csrc.

  use std::ffi::CString;

  mod ffi {
      #![allow(non_camel_case_types)]
      include!(concat!(env!("OUT_DIR"), "/bindings.rs"));
  }

  pub use ffi::clock_time as Time;

  /// The minutes in a day.
  pub const DAY_MINUTES: u16 = ffi::CLOCK_DAY_MINUTES as u16;

  /// Reads "HH:MM", or None if text isn't a time of day.
  pub fn parse(text: &str) -> Option<Time> {
      let text = CString::new(text).ok()?;
      let mut time = Time { hour: 0, minute: 0 };
      // SAFETY: text is a C string, and time a clock_time for C to fill in
      match unsafe { ffi::clock_parse(text.as_ptr(), &mut time) } {
          0 => Some(time),
          _ => None,
      }
  }

  /// The minutes from a to b, going forward.
  pub fn minutes_until(a: Time, b: Time) -> u16 {
      // SAFETY: clock_minutes_until takes two times by value, and reads nothing else
      unsafe { ffi::clock_minutes_until(a, b) }
  }
  RS
  cargo build
```

```task
id: cring
title: One capacity for C and for Rust
goal: |
  `~/lab/cring` is a queue of numbers, a `Ring`, kept by the C library in `csrc`. `build.rs` compiles it with cc and generates its bindings with bindgen. `csrc/include/ring.h` lets a build choose how many numbers a ring holds:

      #ifndef RING_CAPACITY
      #define RING_CAPACITY 16
      #endif

      typedef struct {
          uint32_t head;
          uint32_t len;
          int32_t items[RING_CAPACITY];
      } ring;

  `Ring::CAPACITY` is `RING_CAPACITY`, from the bindings, and `c_capacity()` and `c_bytes()` say what the C was compiled with: its `RING_CAPACITY`, and the size of its `ring`.

  Build the library with room for 4 numbers, from `build.rs`, for the C and for the bindings both, so that `Ring::CAPACITY` is 4 and the C agrees. Leave `ring.h` as it is: other programs build the library with its 16.
hints:
  - "cc's `.define(\"RING_CAPACITY\", \"4\")` is half of it. bindgen reads the header in a clang of its own, which needs the 4 too."
  - "`.clang_arg(\"-DRING_CAPACITY=4\")` makes the array right, but bindgen makes no `RING_CAPACITY` constant then: the `#define` in `ring.h` is skipped, and the only one is on clang's command line."
  - "`.header_contents(\"config.h\", \"#define RING_CAPACITY 4\\n\")` gives bindgen a header with the `#define` in it. A `const` in `build.rs` can feed both."
folder: /home/learner/lab/cring
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/cring/Cargo.toml ]; then
    pkg /home/learner/lab/cring
    printf '\n[build-dependencies]\nbindgen = "0.73"\ncc = "1"\n' >> /home/learner/lab/cring/Cargo.toml
    mkdir -p /home/learner/lab/cring/csrc/include
    cat > /home/learner/lab/cring/csrc/include/ring.h <<'C'
  #ifndef RING_H
  #define RING_H

  #include <stddef.h>
  #include <stdint.h>

  /** How many items a ring holds. A build can define its own. */
  #ifndef RING_CAPACITY
  #define RING_CAPACITY 16
  #endif

  /** A queue of up to RING_CAPACITY items, oldest first. */
  typedef struct {
      uint32_t head;
      uint32_t len;
      int32_t items[RING_CAPACITY];
  } ring;

  /** Adds item at the back. Returns 0, or -1 if the ring is full. */
  int ring_push(ring *r, int32_t item);

  /** Takes the item at the front into out. Returns 0, or -1 if the ring is empty. */
  int ring_pop(ring *r, int32_t *out);

  /** RING_CAPACITY, as the library was compiled. */
  size_t ring_capacity(void);

  /** The size of a ring, as the library was compiled. */
  size_t ring_bytes(void);

  #endif
  C
    cat > /home/learner/lab/cring/csrc/ring.c <<'C'
  #include "ring.h"

  int ring_push(ring *r, int32_t item)
  {
      if (r->len == RING_CAPACITY) {
          return -1;
      }
      r->items[(r->head + r->len) % RING_CAPACITY] = item;
      r->len++;
      return 0;
  }

  int ring_pop(ring *r, int32_t *out)
  {
      if (r->len == 0) {
          return -1;
      }
      *out = r->items[r->head];
      r->head = (r->head + 1) % RING_CAPACITY;
      r->len--;
      return 0;
  }

  size_t ring_capacity(void)
  {
      return RING_CAPACITY;
  }

  size_t ring_bytes(void)
  {
      return sizeof(ring);
  }
  C
    cat > /home/learner/lab/cring/build.rs <<'RS'
  use std::env;
  use std::path::PathBuf;

  fn main() {
      println!("cargo::rerun-if-changed=csrc");
      cc::Build::new()
          .file("csrc/ring.c")
          .include("csrc/include")
          .compile("ring");

      let bindings = bindgen::Builder::default()
          .header("csrc/include/ring.h")
          .allowlist_item("(ring|RING)_.*")
          .parse_callbacks(Box::new(bindgen::CargoCallbacks::new()))
          .generate()
          .expect("bindgen read ring.h");
      let out = PathBuf::from(env::var("OUT_DIR").unwrap());
      bindings
          .write_to_file(out.join("bindings.rs"))
          .expect("wrote bindings.rs");
  }
  RS
    cat > /home/learner/lab/cring/src/lib.rs <<'RS'
  //! A queue of numbers, kept by the C library in csrc.

  mod ffi {
      #![allow(non_camel_case_types)]
      include!(concat!(env!("OUT_DIR"), "/bindings.rs"));
  }

  /// A queue of up to Ring::CAPACITY numbers, oldest first.
  pub struct Ring(ffi::ring);

  impl Ring {
      /// How many numbers a ring holds.
      pub const CAPACITY: usize = ffi::RING_CAPACITY as usize;

      /// An empty ring.
      pub fn new() -> Self {
          Ring(ffi::ring {
              head: 0,
              len: 0,
              items: [0; Self::CAPACITY],
          })
      }

      /// Adds item at the back, or gives it back if the ring is full.
      pub fn push(&mut self, item: i32) -> Result<(), i32> {
          // SAFETY: self.0 is a ring, which only C changes
          match unsafe { ffi::ring_push(&mut self.0, item) } {
              0 => Ok(()),
              _ => Err(item),
          }
      }

      /// Takes the item at the front, if there is one.
      pub fn pop(&mut self) -> Option<i32> {
          let mut item = 0;
          // SAFETY: self.0 is a ring, which only C changes, and item an i32 for C to fill in
          match unsafe { ffi::ring_pop(&mut self.0, &mut item) } {
              0 => Some(item),
              _ => None,
          }
      }
  }

  impl Default for Ring {
      fn default() -> Self {
          Self::new()
      }
  }

  /// RING_CAPACITY, as the C was compiled.
  pub fn c_capacity() -> usize {
      // SAFETY: ring_capacity takes nothing, and returns a number
      unsafe { ffi::ring_capacity() }
  }

  /// The size of a ring, as the C was compiled.
  pub fn c_bytes() -> usize {
      // SAFETY: ring_bytes takes nothing, and returns a number
      unsafe { ffi::ring_bytes() }
  }
  RS
  fi
checks:
  - name: A ring holds 4 numbers, in Rust and in C
    run: |
      sy-test /home/learner/lab/cring <<'RS'
      use cring::{Ring, c_bytes, c_capacity};

      #[test]
      fn four_in_rust_and_in_c() {
          assert_eq!(Ring::CAPACITY, 4, "Rust's ring isn't built for 4");
          assert_eq!(c_capacity(), 4, "the C isn't built for 4");
          assert_eq!(size_of::<Ring>(), c_bytes(), "Rust's ring and C's are different sizes");
      }

      #[test]
      fn a_queue_of_four() {
          let mut ring = Ring::new();
          for item in [10, 20, 30, 40] {
              assert_eq!(ring.push(item), Ok(()));
          }
          assert_eq!(ring.push(50), Err(50), "a fifth number fit");
          assert_eq!(ring.pop(), Some(10));
          assert_eq!(ring.push(50), Ok(()));
          let rest: Vec<i32> = std::iter::from_fn(|| ring.pop()).collect();
          assert_eq!(rest, [20, 30, 40, 50]);
      }
      RS
    expect: ok
    timeout: 300
  - name: ring.h still defaults to 16
    run: |
      sy-test /home/learner/lab/cring <<'RS'
      #[test]
      fn header_unchanged() {
          let path = concat!(env!("CARGO_MANIFEST_DIR"), "/csrc/include/ring.h");
          let header = std::fs::read_to_string(path).expect("there's no csrc/include/ring.h");
          assert!(header.contains("#ifndef RING_CAPACITY\n#define RING_CAPACITY 16\n"), "ring.h doesn't default to 16 any more");
      }
      RS
    expect: ok
    timeout: 180
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/cring
    expect: ok
    timeout: 180
solution: |
  cd /home/learner/lab/cring
  cat > build.rs <<'RS'
  use std::env;
  use std::path::PathBuf;

  /// How many numbers a ring holds, for the C and for bindgen.
  const CAPACITY: &str = "4";

  fn main() {
      println!("cargo::rerun-if-changed=csrc");
      cc::Build::new()
          .file("csrc/ring.c")
          .include("csrc/include")
          .define("RING_CAPACITY", CAPACITY)
          .compile("ring");

      let bindings = bindgen::Builder::default()
          .header_contents("config.h", &format!("#define RING_CAPACITY {CAPACITY}\n"))
          .header("csrc/include/ring.h")
          .allowlist_item("(ring|RING)_.*")
          .parse_callbacks(Box::new(bindgen::CargoCallbacks::new()))
          .generate()
          .expect("bindgen read ring.h");
      let out = PathBuf::from(env::var("OUT_DIR").unwrap());
      bindings
          .write_to_file(out.join("bindings.rs"))
          .expect("wrote bindings.rs");
  }
  RS
  cargo build
```
