---
id: calling-c
title: "Calling C"
summary: "An `unsafe extern \"C\"` block declares functions that some C library defines, and Rust calls them through the platform's C calling convention, trusting every declaration it can't check. This lesson calls functions from the C library Rust already links, `safe fn` declarations and safe wrappers, a declaration that lies, C's integer types, a variadic `printf`, a struct returned by value, a system library linked by name, and a C library built by hand and linked as a shared library and as a static one."
minutes: 55
objectives:
  - "Declare C functions in an `unsafe extern \"C\"` block, mark the ones that are safe for every argument with `safe fn`, and call them"
  - "Match C's types with `std::ffi`'s `c_int`, `c_long`, `c_char` and the rest, and a C struct with `#[repr(C)]`"
  - "Say what goes wrong when a declaration doesn't match the C function, and what the compiler can and can't catch"
  - "Link a C library with `#[link]`, a build script's `rustc-link-search`, and `kind = \"static\"`, and read the result with `nm`, `ldd` and `readelf`"
  - "Wrap a C function in a safe Rust function that enforces its preconditions"
sources:
  - title: "The Rustonomicon, Foreign Function Interface"
    url: https://doc.rust-lang.org/nomicon/ffi.html
  - title: "The Rust Reference, External blocks"
    url: https://doc.rust-lang.org/reference/items/external-blocks.html
  - title: "The Rust Edition Guide, Unsafe extern blocks"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/unsafe-extern.html
resources:
  - title: "std::ffi"
    url: https://doc.rust-lang.org/std/ffi/index.html
    kind: reference
    note: "The C types, `c_char` to `c_double`, and the string types the next lessons use. The pages are built on x86_64, so they show `c_char` as `i8`."
  - title: "The Cargo Book, Build scripts"
    url: https://doc.rust-lang.org/cargo/reference/build-scripts.html
    kind: reference
    note: "Every `cargo::` instruction a build script can print, `rustc-link-search`, `rustc-link-lib` and `rustc-link-arg` among them."
  - title: "ld.so(8), the Linux manual page"
    url: https://man7.org/linux/man-pages/man8/ld.so.8.html
    kind: reference
    note: "How the dynamic linker finds a shared library when a program starts: `LD_LIBRARY_PATH`, the program's `RUNPATH`, the cache, then the default directories."
---
## Declaring C functions

Rust calls C through declarations. The Reference: "External blocks provide declarations of items that are not defined in the current crate and are the basis of Rust’s foreign function interface. These are akin to unchecked imports." The Nomicon: "The extern block is a list of function signatures in a foreign library, in this case with the platform’s C ABI."

`~/lab/callc` is the binary for this lesson. Its first program calls three functions from C's standard library:

```console runnable
$ cat src/main.rs
use std::ffi::{c_char, c_int};

unsafe extern "C" {
    fn abs(n: c_int) -> c_int;
    safe fn getpid() -> c_int;
    fn strlen(s: *const c_char) -> usize;
}

fn main() {
    // SAFETY: abs takes any int except INT_MIN, whose absolute value doesn't fit
    let a = unsafe { abs(-42) };
    // SAFETY: the literal ends in a NUL, and lives as long as the program
    let n = unsafe { strlen(c"switchyard".as_ptr()) };
    println!("{a} {n}");
    println!("{} {}", getpid(), std::process::id());
}
$ cargo run -q
42 10
10052 10052
```

- `unsafe extern "C" { … }` is the block. `"C"` names the ABI, the calling convention: which registers carry the arguments and the result, and what a function may change. A Rust function uses Rust's own convention, which is different and can change between compiler versions, so a call into C has to say it's a C call.
- Each line in the block is a signature, with no body. The bodies are in the C library, libc, which Rust links into every program on Linux. The Nomicon: "Rust links against libc and libm by default." libm is C's math library.
- `abs` and `strlen` have no qualifier, so they're unsafe to call. The Reference: "A function declared in an extern block is implicitly unsafe unless the safe function qualifier is present." Each call is in an `unsafe` block, with a `// SAFETY:` comment saying why that call is fine. C's `abs` is undefined for `INT_MIN`, whose absolute value is one more than `INT_MAX`. `strlen` reads bytes until it finds a 0, so its pointer must point at bytes that have one.
- `getpid` is declared `safe fn`. It takes nothing and can't fail, so every call is fine, and Rust lets you call it like any safe function, with no `unsafe`. `std::process::id()` gives the same number, the process's ID.
- `c"switchyard"` is a C string literal: the bytes, then a 0, as a `&CStr`. `.as_ptr()` gives the `*const c_char` that `strlen` takes, and `strlen` counts the 10 bytes before the 0. Lesson 4 is about C strings.
- `strlen` returns C's `size_t`, which is `usize` on Linux.

`safe` and `unsafe` in the block are promises the block's author makes, and nothing checks them. The Edition Guide: "Adding the unsafe keyword helps to emphasize that it is the responsibility of the author of the extern block to ensure that the signatures are correct."

## What the binary imports

The program doesn't contain the three functions. It names them, and the dynamic linker finds them in the C library each time the program starts:

```console runnable
$ nm -D target/debug/callc | grep -E ' (abs|getpid|strlen)'
                 U abs@GLIBC_2.17
                 U getpid@GLIBC_2.17
                 U strlen@GLIBC_2.17
$ ldd target/debug/callc
	linux-vdso.so.1 (0x0000ffffb5b6c000)
	libgcc_s.so.1 => /usr/lib/aarch64-linux-gnu/libgcc_s.so.1 (0x0000ffffb5a80000)
	libc.so.6 => /usr/lib/aarch64-linux-gnu/libc.so.6 (0x0000ffffb58b0000)
	/lib/ld-linux-aarch64.so.1 (0x0000ffffb5b30000)
```

- `nm -D` lists a binary's dynamic symbols. `U` is undefined: used here, defined somewhere else. `@GLIBC_2.17` is the version of glibc's symbol the program was linked against. glibc's aarch64 symbols start at version 2.17.
- `ldd` lists the shared libraries the program needs, and where the dynamic linker finds each. `libc.so.6` is the C library. `libgcc_s.so.1` is GCC's runtime support library, which Rust's standard library uses to unwind panics. `linux-vdso.so.1` is a small library the kernel maps into every process, and `ld-linux-aarch64.so.1` is the dynamic linker itself. The addresses in brackets are where each one was loaded, and change on every run.

## What the compiler checks

Calling an unsafe function outside `unsafe`:

```console runnable
$ cat src/main.rs
unsafe extern "C" {
    fn abs(n: i32) -> i32;
}

fn main() {
    println!("{}", abs(-3));
}
$ cargo build -q
error[E0133]: call to unsafe function `abs` is unsafe and requires unsafe block
 --> src/main.rs:6:20
  |
6 |     println!("{}", abs(-3));
  |                    ^^^^^^^ call to unsafe function
  |
  = note: consult the function's documentation for information on how to avoid undefined behavior

For more information about this error, try `rustc --explain E0133`.
error: could not compile `callc` (bin "callc") due to 1 previous error
```

- E0133 is the error for any unsafe operation outside an `unsafe` block, and a call to a function from an extern block is one.

In the 2024 edition, the block itself must say `unsafe`:

```console runnable
$ cat src/main.rs
extern "C" {
    fn abs(n: i32) -> i32;
}

fn main() {
    // SAFETY: -3 isn't INT_MIN
    println!("{}", unsafe { abs(-3) });
}
$ cargo build -q
error: extern blocks must be unsafe
 --> src/main.rs:1:1
  |
1 | / extern "C" {
2 | |     fn abs(n: i32) -> i32;
3 | | }
  | | ^ help: needs `unsafe` before the extern keyword: `unsafe`
  | |_|
  |

error: could not compile `callc` (bin "callc") due to 1 previous error
```

- Older editions accept `extern "C" {`. The Edition Guide: "Starting with the 2024 Edition, it is now required to include the unsafe keyword on an extern block." It's there because what's inside is a promise: "This is intended to make it very clear that there are safety requirements that must be upheld by the extern definitions."

What the compiler can't check is whether a declaration matches the function. The Nomicon: "When declaring the argument types to a foreign function, the Rust compiler cannot check if the declaration is correct, so specifying it correctly is part of keeping the binding correct at runtime." Two declarations of `abs`, one right, and one with `i64` where C has a 32-bit `int`:

```console runnable
$ cat src/main.rs
mod right {
    use std::ffi::c_int;

    unsafe extern "C" {
        pub fn abs(n: c_int) -> c_int;
    }
}

mod wrong {
    unsafe extern "C" {
        // wrong: C's abs takes and returns an int, which is 32 bits
        pub fn abs(n: i64) -> i64;
    }
}

fn main() {
    // SAFETY: -5 isn't INT_MIN
    println!("{}", unsafe { right::abs(-5) });
    // NOT SOUND: wrong::abs doesn't match C's abs, so these calls are undefined behavior
    unsafe {
        println!("{}", wrong::abs(-5));
        println!("{}", wrong::abs(-5_000_000_000));
    }
}
$ cargo run -q
warning: `abs` redeclared with a different signature
  --> src/main.rs:12:9
   |
 5 |         pub fn abs(n: c_int) -> c_int;
   |         ------------------------------ `abs` previously declared here
...
12 |         pub fn abs(n: i64) -> i64;
   |         ^^^^^^^^^^^^^^^^^^^^^^^^^^ this signature doesn't match the previous declaration
   |
   = note: expected `unsafe extern "C" fn(i32) -> i32`
              found `unsafe extern "C" fn(i64) -> i64`
   = note: `#[warn(clashing_extern_declarations)]` on by default

5
5
705032704
```

- The warning is the `clashing_extern_declarations` lint, on by default: two blocks declare one symbol, `abs`, with two signatures. It only fires because the crate has both. With the wrong one alone, the crate builds without a word.
- `wrong::abs(-5)` prints 5, by luck. -5 as an `i64` has -5 in its low 32 bits, which is all C's `abs` reads. Its 32-bit result goes in the low half of the return register, and on aarch64, writing the low half clears the upper half, so the `i64` Rust reads back is 5.
- `wrong::abs(-5_000_000_000)` prints 705032704. The low 32 bits of -5000000000, read as an `int`, are -705032704, and C returns their absolute value.
- Neither number is a promise. A call through a wrong declaration is undefined behavior, and these are what this processor and this compiler happened to do.

## C's types

`std::ffi` has a type for each of C's built-in types, named after it. Each is an alias for the Rust type that matches it on the platform being compiled for:

```console runnable
$ cat src/main.rs
use std::any::type_name;
use std::ffi::{c_char, c_double, c_float, c_int, c_long, c_longlong, c_short, c_uchar, c_uint};

fn main() {
    println!("c_char     {}", type_name::<c_char>());
    println!("c_uchar    {}", type_name::<c_uchar>());
    println!("c_short    {}", type_name::<c_short>());
    println!("c_int      {}", type_name::<c_int>());
    println!("c_uint     {}", type_name::<c_uint>());
    println!("c_long     {}", type_name::<c_long>());
    println!("c_longlong {}", type_name::<c_longlong>());
    println!("c_float    {}", type_name::<c_float>());
    println!("c_double   {}", type_name::<c_double>());
}
$ cargo run -q
c_char     u8
c_uchar    u8
c_short    i16
c_int      i32
c_uint     u32
c_long     i64
c_longlong i64
c_float    f32
c_double   f64
```

- `c_char` is `u8` here: C's `char` is unsigned on Arm Linux, and signed, `i8`, on x86_64. Its page in std: "Equivalent to C’s char type." and "On modern architectures this type will always be either i8 or u8, as they use byte-addressed memory with 8-bit bytes." The docs are built on x86_64, so they show `i8`. Code that writes `c_char`, and doesn't assume `i8` or `u8`, compiles on both.
- `c_long` is `i64` on 64-bit Linux and macOS, and `i32` on 64-bit Windows, where C's `long` is 32 bits. `c_longlong` is `i64` on all three.
- `c_int` is `i32` and `c_double` is `f64` on Linux, macOS and Windows. Writing the `c_` names keeps a declaration saying what the C header says.

## A variadic function

C's `printf` takes a format, then any number of arguments. Its declaration ends in `...`. The Reference: "Functions within external blocks may be made variadic by specifying ... as the last parameter."

```console runnable
$ cat src/main.rs
use std::f64::consts::PI;
use std::ffi::{c_char, c_int};

unsafe extern "C" {
    fn printf(format: *const c_char, ...) -> c_int;
}

fn main() {
    println!("1. from Rust");
    // SAFETY: the format asks for a string, an int and a double, and gets a NUL-terminated
    // string, an i32 and an f64, in that order
    let n = unsafe {
        printf(
            c"2. from C: %s is %d, pi is %.2f\n".as_ptr(),
            c"Ada".as_ptr(),
            36,
            PI,
        )
    };
    println!("3. from Rust: printf printed {n} bytes");
}
$ cargo run -q | cat
1. from Rust
3. from Rust: printf printed 33 bytes
2. from C: Ada is 36, pi is 3.14
$ cargo run -q
1. from Rust
2. from C: Ada is 36, pi is 3.14
3. from Rust: printf printed 33 bytes
```

- The format has `%s`, `%d` and `%.2f`, and the call passes a `*const c_char`, an `i32` and an `f64`, in that order. Nothing checks that they match: the format is a string that `printf` reads as it runs. The Reference: "Passing an unexpected number of arguments or arguments of unexpected type to a variadic function may lead to undefined behavior."
- `printf` returns how many bytes it printed: 33, with the newline.
- Piped to `cat`, C's line comes last. Rust's `println!` writes each line as it ends. C's `printf` writes into C's own buffer for standard output, and when the output is a pipe, C holds it there until the buffer fills or the program exits. In a terminal, C writes each line as it ends too, and the order is the program's. A C function can call `fflush(stdout)` to write its buffer at once, as the library later in this lesson does.

C promotes a `float` passed to a variadic function to `double`. Rust makes you write the conversion:

```console runnable
$ cat src/main.rs
use std::ffi::{c_char, c_int};

unsafe extern "C" {
    fn printf(format: *const c_char, ...) -> c_int;
}

fn main() {
    let half: f32 = 0.5;
    // SAFETY: the format asks for a double
    unsafe { printf(c"%f\n".as_ptr(), half) };
}
$ cargo build -q
error[E0617]: can't pass `f32` to variadic function
  --> src/main.rs:10:39
   |
10 |     unsafe { printf(c"%f\n".as_ptr(), half) };
   |                                       ^^^^
   |
help: cast the value to `c_double`
   |
10 |     unsafe { printf(c"%f\n".as_ptr(), half as c_double) };
   |                                            +++++++++++

For more information about this error, try `rustc --explain E0617`.
error: could not compile `callc` (bin "callc") due to 1 previous error
```

- E0617, with the fix in the help: `half as c_double`.

## A struct by value

C's `div` returns a struct, `div_t`, with the quotient and the remainder. A Rust struct with `#[repr(C)]` has C's layout. The Nomicon: "Rust guarantees that the layout of a struct is compatible with the platform’s representation in C only if the #[repr(C)] attribute is applied to it."

```console runnable
$ cat src/main.rs
use std::ffi::c_int;

/// C's div_t: the quotient, then the remainder, as stdlib.h declares them.
#[repr(C)]
#[derive(Debug, Clone, Copy)]
struct DivT {
    quot: c_int,
    rem: c_int,
}

unsafe extern "C" {
    /// numer / denom and numer % denom. Undefined when denom is 0, or the quotient doesn't fit.
    fn div(numer: c_int, denom: c_int) -> DivT;
}

/// The quotient and remainder of n / d, or None where C's div is undefined.
fn divide(n: i32, d: i32) -> Option<(i32, i32)> {
    if d == 0 || (n == i32::MIN && d == -1) {
        return None;
    }
    // SAFETY: d isn't 0, and the quotient fits in an int
    let r = unsafe { div(n, d) };
    Some((r.quot, r.rem))
}

fn main() {
    println!("{:?}", divide(17, 5));
    println!("{:?}", divide(-17, 5));
    println!("{:?}", divide(1, 0));
    println!("{:?}", divide(i32::MIN, -1));
}
$ cargo run -q
Some((3, 2))
Some((-3, -2))
None
None
```

- `DivT`'s fields are in the order stdlib.h declares `div_t`'s: `quot`, then `rem`. With `#[repr(C)]`, the struct is two `c_int`s in that order, and comes back from the call the way a `div_t` does.
- C's `div` is undefined in two cases, both from C's `/`: a zero divisor, and `INT_MIN / -1`, whose quotient is one more than `INT_MAX`. `divide` returns `None` for both, and calls `div` for everything else. That makes `divide` safe for every input: a safe wrapper. The Nomicon, on its own wrapper: it "makes the guarantee that calling it is safe for all inputs by leaving off unsafe from the function signature."
- C's `/` rounds toward zero: -17 / 5 is -3, remainder -2. Rust's `/` and `%` on integers do the same.

Without `#[repr(C)]`, the compiler notices:

```console runnable
$ grep -n -A 1 derive src/main.rs
4:#[derive(Debug, Clone, Copy)]
5-struct DivT {
$ cargo build -q
warning: `extern` block uses type `DivT`, which is not FFI-safe
  --> src/main.rs:12:43
   |
12 |     fn div(numer: c_int, denom: c_int) -> DivT;
   |                                           ^^^^ not FFI-safe
   |
   = help: consider adding a `#[repr(C)]` or `#[repr(transparent)]` attribute to this struct
   = note: this struct has unspecified layout
note: the type is defined here
  --> src/main.rs:5:1
   |
 5 | struct DivT {
   | ^^^^^^^^^^^
   = note: `#[warn(improper_ctypes)]` on by default
```

- The `improper_ctypes` lint, on by default, checks every type in an extern block's signatures. A struct without `#[repr(C)]` has a layout Rust may change, so it can't match a C type. Pointers, the `c_` types and `#[repr(C)]` structs of them pass. The lint catches a struct missing its `repr`, and not a declaration whose types are wrong, like `wrong::abs`'s.

## Linking a library by name

`#[link(name = "…")]` on a block names the library that has its functions. The Nomicon: "The #[link(...)] attribute is used to instruct the linker to link against the snappy library so the symbols can be resolved." zlib, the compression library, is installed in the sandbox:

```console runnable
$ cat src/main.rs
use std::ffi::{CStr, c_char, c_uint, c_ulong};

#[link(name = "z")]
unsafe extern "C" {
    fn zlibVersion() -> *const c_char;
    fn crc32(crc: c_ulong, buf: *const u8, len: c_uint) -> c_ulong;
}

fn main() {
    // SAFETY: zlibVersion returns a NUL-terminated string that lives as long as the library
    let version = unsafe { CStr::from_ptr(zlibVersion()) };
    let data = b"hello";
    // SAFETY: buf points to len readable bytes
    let crc = unsafe { crc32(0, data.as_ptr(), data.len() as c_uint) };
    println!("zlib {version:?}, crc32 {crc:08x}");
}
$ cargo build -q
error: linking with `cc` failed: exit status: 1
  |
  = note:  "cc" "-Wl,--fix-cortex-a53-843419" "/home/learner/lab/callc/target/debug/deps/rustcSLmuiq/symbols.o" "<12 object files omitted>" "-Wl,--as-needed" "-Wl,-Bdynamic" "-lz" "-Wl,-Bstatic" "<sysroot>/lib/rustlib/aarch64-unknown-linux-gnu/lib/{libstd-*,…}.rlib" "-Wl,-Bdynamic" "-lgcc_s" "-lutil" "-lrt" "-lpthread" "-lm" "-ldl" "-lc" "-L" "/home/learner/lab/callc/target/debug/deps/rustcSLmuiq/raw-dylibs" "-Wl,--eh-frame-hdr" "-Wl,-z,noexecstack" "-L" "<sysroot>/lib/rustlib/aarch64-unknown-linux-gnu/lib" "-o" "/home/learner/lab/callc/target/debug/deps/callc-d28f578587db9c19" "-Wl,--gc-sections" "-pie" "-Wl,-z,relro,-z,now" "-nodefaultlibs"
  = note: some arguments are omitted. use `--verbose` to show all linker arguments
  = note: /usr/bin/aarch64-linux-gnu-ld.bfd: cannot find -lz: No such file or directory
          collect2: error: ld returned 1 exit status
          

error: could not compile `callc` (bin "callc") due to 1 previous error
$ ls /usr/lib/aarch64-linux-gnu/libz.*
/usr/lib/aarch64-linux-gnu/libz.so.1
/usr/lib/aarch64-linux-gnu/libz.so.1.3.1
```

- `#[link(name = "z")]` becomes `-lz` on the linker's command line, which looks for `libz.so`, or `libz.a`, in the system's library directories. The note shows the command: `"-lz"` near the start, and after the standard library's rlibs, the C libraries Rust links into every program on Linux, `-lgcc_s` to `-lc`. `-lm` is libm, and `-lc` is libc.
- `cannot find -lz`: the sandbox has `libz.so.1`, and no `libz.so`. A Linux distribution ships the library that programs run with, `libz.so.1`, in one package, and the plain `libz.so` that the linker looks for, with the header `zlib.h`, in a development package: on Debian, `zlib1g-dev`.
- `zlibVersion` keeps zlib's own name, with a capital V. A Rust function named that way would get a `non_snake_case` warning. A declaration in an extern block gets none.

`modifiers = "+verbatim"` hands the linker the file name as it is. The Reference: "+verbatim means that rustc itself won’t add any target-specified library prefixes or suffixes (like lib or .a) to the library name, and will try its best to ask for the same thing from the linker."

```console runnable
$ grep -n link src/main.rs
3:#[link(name = "libz.so.1", modifiers = "+verbatim")]
$ cargo run -q
zlib "1.3.1", crc32 3610a686
$ nm -D target/debug/callc | grep -E ' (zlibVersion|crc32)'
                 U crc32
                 U zlibVersion
$ ldd target/debug/callc | grep libz
	libz.so.1 => /usr/lib/aarch64-linux-gnu/libz.so.1 (0x0000ffffb9560000)
```

- `zlibVersion` returns a `const char *` to a string zlib owns. `CStr::from_ptr` wraps it without copying, and `{version:?}` prints it quoted: zlib 1.3.1.
- `crc32(0, …)` starts a CRC-32 checksum and runs it over the 5 bytes of `hello`: `3610a686`.
- `crc32`'s length is a C `unsigned int`, 32 bits, so `data.len() as c_uint` cuts a length of 4 GiB or more. A safe wrapper would pass the slice in pieces that fit, feeding each result back in as `crc`.
- `nm -D` shows both as `U`, without a version: zlib's symbols here have none. `ldd` finds `libz.so.1` in `/usr/lib/aarch64-linux-gnu`.
- `+verbatim` works around the missing development package, and ties the program to that file name. With `zlib1g-dev` installed, `#[link(name = "z")]` is the usual way.

## Your own C library

Most C that a Rust program calls is a library someone builds. `csrc/greet.c` is a small one, built by hand with `gcc`:

```console runnable
$ cat csrc/greet.c
#include <stdio.h>

static int count;

/* Prints a greeting for name, and returns how many greetings it has printed. */
int greet(const char *name)
{
    printf("hello from C, %s\n", name);
    fflush(stdout);
    return ++count;
}
$ gcc -c -fPIC -Wall -o csrc/greet.o csrc/greet.c
$ gcc -shared -o csrc/libgreet.so csrc/greet.o
$ nm -D csrc/libgreet.so | grep greet
0000000000000668 T greet
```

- `greet` prints a line, writes it out at once with `fflush(stdout)`, so it comes out in order with Rust's lines, and returns how many times it has run, counted in `count`, a `static` variable inside the library.
- `gcc -c` compiles to an object file, `greet.o`. `-fPIC` makes position-independent code, which a shared library needs, and `-Wall` turns on gcc's common warnings. There are none.
- `gcc -shared` links the object file into a shared library, `libgreet.so`. `nm -D` shows `greet` as `T`: defined, in the library's code.

The Rust side declares `greet` in a block with `#[link(name = "greet")]`:

```console runnable
$ cat src/main.rs
use std::ffi::{c_char, c_int};

#[link(name = "greet")]
unsafe extern "C" {
    fn greet(name: *const c_char) -> c_int;
}

fn main() {
    for name in [c"Ada", c"Grace"] {
        // SAFETY: name is a NUL-terminated string that outlives the call
        let n = unsafe { greet(name.as_ptr()) };
        println!("greet has run {n} times");
    }
}
$ cargo build -q
error: linking with `cc` failed: exit status: 1
  |
  = note:  "cc" "-Wl,--fix-cortex-a53-843419" "/home/learner/lab/callc/target/debug/deps/rustcCQwM0X/symbols.o" "<14 object files omitted>" "-Wl,--as-needed" "-Wl,-Bdynamic" "-lgreet" "-Wl,-Bstatic" "<sysroot>/lib/rustlib/aarch64-unknown-linux-gnu/lib/{libstd-*,…}.rlib" "-Wl,-Bdynamic" "-lgcc_s" "-lutil" "-lrt" "-lpthread" "-lm" "-ldl" "-lc" "-L" "/home/learner/lab/callc/target/debug/deps/rustcCQwM0X/raw-dylibs" "-Wl,--eh-frame-hdr" "-Wl,-z,noexecstack" "-L" "<sysroot>/lib/rustlib/aarch64-unknown-linux-gnu/lib" "-o" "/home/learner/lab/callc/target/debug/deps/callc-d28f578587db9c19" "-Wl,--gc-sections" "-pie" "-Wl,-z,relro,-z,now" "-nodefaultlibs"
  = note: some arguments are omitted. use `--verbose` to show all linker arguments
  = note: /usr/bin/aarch64-linux-gnu-ld.bfd: cannot find -lgreet: No such file or directory
          collect2: error: ld returned 1 exit status
          

error: could not compile `callc` (bin "callc") due to 1 previous error
```

- `cannot find -lgreet`: the linker looks for `libgreet.so` in the system's library directories, and `csrc` isn't one of them.

A build script tells Cargo where to look. The Cargo Book: "Placing a file named build.rs in the root of a package will cause Cargo to compile that script and execute it just before building the package." Lines it prints that start with `cargo::` are instructions to Cargo. On `cargo::rustc-link-search`: "The rustc-link-search instruction tells Cargo to pass the -L flag to the compiler to add a directory to the library search path."

```console runnable
$ cat build.rs
fn main() {
    let dir = std::env::var("CARGO_MANIFEST_DIR").unwrap();
    println!("cargo::rustc-link-search=native={dir}/csrc");
    println!("cargo::rerun-if-changed=csrc");
}
$ cargo run -q; echo "exit status: $?"
target/debug/callc: error while loading shared libraries: libgreet.so: cannot open shared object file: No such file or directory
exit status: 127
```

- Cargo sets `CARGO_MANIFEST_DIR` to the package's folder, so the path is absolute.
- `cargo::rerun-if-changed=csrc` runs the build script again when anything in `csrc` changes, so a rebuilt library gets linked in. With no `rerun-if-changed` at all, Cargo "takes a conservative approach of always re-running the build script if any file within the package is changed".
- It links now, and the program doesn't start: the dynamic linker stops it, and the shell reports exit status 127. The linker found `libgreet.so` in `csrc` when it built the program, and wrote down only its name. When the program starts, the dynamic linker looks for that name in its own places, and `csrc` isn't one of them either.
- A build script can name the library too, with `cargo::rustc-link-lib=greet`, in place of the `#[link]` attribute. The next lesson's build scripts do.

`LD_LIBRARY_PATH` adds directories to the dynamic linker's search, for one run:

```console runnable
$ LD_LIBRARY_PATH=csrc cargo run -q
hello from C, Ada
greet has run 1 times
hello from C, Grace
greet has run 2 times
$ readelf -d target/debug/callc | grep -E 'NEEDED|RUNPATH'
 0x0000000000000001 (NEEDED)             Shared library: [libgreet.so]
 0x0000000000000001 (NEEDED)             Shared library: [libgcc_s.so.1]
 0x0000000000000001 (NEEDED)             Shared library: [libc.so.6]
```

- It runs: Ada, then Grace, and `greet`'s count goes from 1 to 2, kept by the one `static` inside the library.
- `readelf -d` prints the binary's dynamic section. Each `NEEDED` entry is a library the dynamic linker must find before the program can start: `libgreet.so`, then the two from before.

A program that needs an environment variable to start is fragile. The build script can write the directory into the binary instead, as its `RUNPATH`:

```console runnable
$ cat build.rs
fn main() {
    let dir = std::env::var("CARGO_MANIFEST_DIR").unwrap();
    println!("cargo::rustc-link-search=native={dir}/csrc");
    println!("cargo::rustc-link-arg=-Wl,-rpath,{dir}/csrc");
    println!("cargo::rerun-if-changed=csrc");
}
$ cargo run -q
hello from C, Ada
greet has run 1 times
hello from C, Grace
greet has run 2 times
$ readelf -d target/debug/callc | grep -E 'NEEDED|RUNPATH'
 0x0000000000000001 (NEEDED)             Shared library: [libgreet.so]
 0x0000000000000001 (NEEDED)             Shared library: [libgcc_s.so.1]
 0x0000000000000001 (NEEDED)             Shared library: [libc.so.6]
 0x000000000000001d (RUNPATH)            Library runpath: [/home/learner/lab/callc/csrc]
```

- `cargo::rustc-link-arg` passes a flag to the linker. `-Wl,-rpath,DIR` is how `cc` hands `-rpath DIR` to the linker, which writes `DIR` into the binary.
- `readelf -d` shows it as `RUNPATH`, and the program runs with no `LD_LIBRARY_PATH`. ld.so(8) lists where the dynamic linker looks, in order: `LD_LIBRARY_PATH`, the binary's `RUNPATH`, the cache in `/etc/ld.so.cache`, then the default directories.
- The path is absolute, `/home/learner/lab/callc/csrc`: the binary only runs where the library is at that path. That's fine for trying things out, and one reason programs that ship link their own C code statically.

## Linking statically

A static library is an archive of object files, made with `ar`. The Reference lists the kinds of library: "dylib — Indicates a dynamic library. This is the default if kind is not specified." and "static — Indicates a static library."

```console runnable
$ ar rcs csrc/libgreet.a csrc/greet.o
$ ar t csrc/libgreet.a
greet.o
$ grep -n link src/main.rs
3:#[link(name = "greet", kind = "static")]
$ cargo run -q
hello from C, Ada
greet has run 1 times
hello from C, Grace
greet has run 2 times
$ nm target/debug/callc | grep -w greet
0000000000008f9c T greet
$ ldd target/debug/callc | grep greet; echo "grep found nothing: $?"
grep found nothing: 1
```

- `ar rcs` makes `libgreet.a`: `r` adds the files, `c` creates the archive without a message, and `s` writes an index of its symbols. `ar t` lists what's inside: `greet.o`.
- With `kind = "static"`, the linker copies `greet.o`'s code into the program, and it runs with no library to find. `nm` shows `greet` as `T`, defined in the binary. `ldd` lists no `libgreet`, so `grep` finds nothing and exits with 1.
- `csrc` has both `libgreet.so` and `libgreet.a`. `kind` picks which one the linker takes.

`#[link_name]` imports a symbol under another name in Rust, which leaves the C function's own name free for a safe wrapper. The Reference: "The link_name attribute may be applied to declarations inside an extern block to specify the symbol to import for the given function or static."

```console runnable
$ cat src/main.rs
use std::ffi::{c_char, c_int};

#[link(name = "greet", kind = "static")]
unsafe extern "C" {
    #[link_name = "greet"]
    fn c_greet(name: *const c_char) -> c_int;
}

/// Greets name, through C.
fn greet(name: &std::ffi::CStr) -> i32 {
    // SAFETY: name is a NUL-terminated string that outlives the call
    unsafe { c_greet(name.as_ptr()) }
}

fn main() {
    println!("greet has run {} times", greet(c"Linus"));
}
$ cargo run -q
hello from C, Linus
greet has run 1 times
```

- In Rust, the C function is `c_greet`. The symbol the linker looks for is still `greet`.
- The safe `greet` takes a `&CStr`, which always ends in a NUL, so a caller has nothing left to promise.

## Check yourself

```quiz
id: implicit-unsafe
question: "In an `unsafe extern \"C\"` block, `fn abs(n: c_int) -> c_int;` has no `safe` and no `unsafe`. How is it called?"
options:
  - text: "From an `unsafe` block: a function in an extern block is unsafe unless it's declared `safe`"
    correct: true
  - text: "Like any function: the `unsafe` on the block covers the calls"
    why: "The block's `unsafe` covers the declarations. Calling `abs` outside `unsafe` is E0133: \"call to unsafe function `abs` is unsafe and requires unsafe block\"."
  - text: "It can't be called until it's marked `unsafe fn`"
    why: "\"A function declared in an extern block is implicitly unsafe unless the safe function qualifier is present.\" `unsafe fn` only says it out loud."
explain: "`safe fn` is a promise that every argument is fine, like `getpid`'s none."
```

```quiz
id: safe-fn-when
question: "Which C function is fine to declare `safe fn`?"
options:
  - text: "`int getpid(void)`, which takes nothing and can't fail"
    correct: true
  - text: "`size_t strlen(const char *s)`, because it only reads"
    why: "It reads through a pointer until it finds a 0. A safe call could pass a dangling pointer, or bytes with no 0."
  - text: "`int abs(int n)`, because every `int` is a valid argument"
    why: "`abs(INT_MIN)` is undefined in C: the absolute value doesn't fit in an `int`."
explain: "A `safe fn` can be called with any value of its parameter types, so the C function must be defined for every one of them."
```

```quiz
id: wrong-decl
question: "A block declares C's `abs` as `fn abs(n: i64) -> i64;`, and no other declaration of `abs` is in the crate. What does the compiler say?"
options:
  - text: "Nothing: it can't see C's signature, and the call is undefined behavior"
    correct: true
  - text: "An error: the type doesn't match the C library's"
    why: "Nothing compares them: \"the Rust compiler cannot check if the declaration is correct\". It never reads the C library's signatures."
  - text: "The `clashing_extern_declarations` warning"
    why: "That lint compares two declarations of one symbol in the crate. With only the wrong one, there's nothing to compare."
explain: "In the lesson, the wrong declaration turned -5000000000 into 705032704: C read the low 32 bits only."
```

```quiz
id: c-char
question: "On the sandbox, `type_name::<c_char>()` is `u8`. What is it on x86_64 Linux?"
options:
  - text: "`i8`: C's `char` is signed there"
    correct: true
  - text: "`u8`: `c_char` is always `u8`"
    why: "It follows the platform's C. Arm Linux's `char` is unsigned, and x86_64's signed."
  - text: "`char`: Rust's character type"
    why: "\"C’s char type is completely unlike Rust’s char type\". It's an 8-bit integer."
explain: "Writing `c_char`, and not assuming `i8` or `u8`, keeps code compiling on both."
```

```quiz
id: buffering
question: "A program prints with `println!`, then calls C's `printf`, then prints with `println!`. Run as `cargo run -q | cat`, C's line comes last. Why?"
options:
  - text: "C holds standard output in its own buffer when it isn't a terminal, and writes it when the buffer fills or the program exits"
    correct: true
  - text: "`printf` runs on another thread"
    why: "It runs on the caller's thread, in order. What's delayed is the writing, not the call."
  - text: "`cat` sorts its input"
    why: "`cat` copies its input as it comes. In a terminal, with no `cat`, the order is the program's."
explain: "`fflush(stdout)` in the C code writes C's buffer at once, as `greet` does."
```

```quiz
id: repr-c
question: "Why does `DivT`, the return type declared for C's `div`, need `#[repr(C)]`?"
options:
  - text: "Without it, Rust may lay out the fields its own way, and C's `div_t` is `quot`, then `rem`"
    correct: true
  - text: "Without it, the struct can't derive `Debug`"
    why: "`Debug` works with any `repr`. Without `#[repr(C)]`, the `improper_ctypes` lint warns: \"this struct has unspecified layout\"."
  - text: "Without it, C can't find the `div` symbol"
    why: "The symbol is found by name, and the struct's layout doesn't change the name. It changes what the bytes mean."
explain: "\"Rust guarantees that the layout of a struct is compatible with the platform’s representation in C only if the #[repr(C)] attribute is applied to it.\""
```

```quiz
id: exit-127
question: "A program linked against `csrc/libgreet.so` builds, then stops with \"error while loading shared libraries: libgreet.so: cannot open shared object file\". Which build script line fixes that for every run?"
options:
  - text: "`cargo::rustc-link-arg=-Wl,-rpath,{dir}/csrc`, which writes the folder into the binary as its `RUNPATH`"
    correct: true
  - text: "`cargo::rustc-link-search=native={dir}/csrc` again"
    why: "That's what let it link. It tells the linker where to look while building, and the dynamic linker never sees it."
  - text: "`cargo::rerun-if-changed=csrc`"
    why: "That decides when the build script runs again. It has nothing to do with where the library is found."
explain: "`LD_LIBRARY_PATH=csrc` works too, for one run. Static linking, with `kind = \"static\"`, needs no library at run time."
```

```quiz
id: link-name
question: "What does `#[link_name = \"greet\"] fn c_greet(name: *const c_char) -> c_int;` do?"
options:
  - text: "Declares C's `greet` under the Rust name `c_greet`, so a safe Rust `greet` can wrap it"
    correct: true
  - text: "Renames the C function in the library to `c_greet`"
    why: "The library doesn't change. The linker still looks for the symbol `greet`."
  - text: "Links the library called `greet`"
    why: "That's `#[link(name = \"greet\")]`, on the block. `link_name` is on one declaration, and names a symbol."
explain: "\"The link_name attribute may be applied to declarations inside an extern block to specify the symbol to import for the given function or static.\""
```

```command
id: nm-imports
question: "List the dynamic symbols of `target/debug/callc`, to see which functions it imports."
accept: [nm -D target/debug/callc]
pattern: '^nm (-D|--dynamic) (\./)?target/debug/callc$'
placeholder: nm …
```

## Practice

```task
id: cmath
title: Three functions from libm
goal: |
  `~/lab/cmath` is a library with three functions that should each call one function from C's math library, which Rust links already: `cube_root(x)` calls `cbrt`, `scale(x, exp)` calls `ldexp`, which gives x times 2 to the power `exp`, and `split(x)` calls `frexp`, which splits x into a fraction and a power of 2. All three are `todo!()`.

  Declare the three C functions in an `unsafe extern "C"` block, and make the Rust functions call them. `cbrt` and `ldexp` are fine with any argument: declare them `safe fn`, so callers need no `unsafe`. `frexp` writes the exponent through a pointer, so it stays unsafe, and `split` calls it in an `unsafe` block, with a place for it to write.

  The C declarations, from math.h:

      double cbrt(double x);
      double ldexp(double x, int exp);
      double frexp(double x, int *exp);
hints:
  - "C's `double` is `c_double`, which is `f64`, and `int` is `c_int`, which is `i32`. `int *exp` is `*mut c_int`."
  - "`safe fn cbrt(x: c_double) -> c_double;` inside `unsafe extern \"C\" { … }` declares a function callable without `unsafe`."
  - "For `frexp`: `let mut exp: c_int = 0;`, then pass `&mut exp`, which coerces to `*mut c_int`. After the call, `exp` holds what C wrote."
folder: /home/learner/lab/cmath
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/cmath/Cargo.toml ]; then
    pkg /home/learner/lab/cmath
    cat > /home/learner/lab/cmath/src/lib.rs <<'RS'
  //! Three functions from C's math library, behind safe Rust functions.

  /// The cube root of x.
  pub fn cube_root(x: f64) -> f64 {
      todo!("call C's cbrt with {x}")
  }

  /// x times 2 to the power exp.
  pub fn scale(x: f64, exp: i32) -> f64 {
      todo!("call C's ldexp with {x} and {exp}")
  }

  /// x as a fraction whose magnitude is in [0.5, 1), and a power of 2, with
  /// x == fraction * 2^exp. 0 splits into (0.0, 0).
  pub fn split(x: f64) -> (f64, i32) {
      todo!("call C's frexp with {x}")
  }
  RS
  fi
checks:
  - name: cube_root, scale and split give C's answers
    run: |
      sy-test /home/learner/lab/cmath <<'RS'
      use cmath::{cube_root, scale, split};

      #[test]
      fn cube_roots() {
          assert_eq!(cube_root(27.0), 3.0);
          assert_eq!(cube_root(-8.0), -2.0);
          assert_eq!(cube_root(0.0), 0.0);
      }

      #[test]
      fn scales() {
          assert_eq!(scale(0.75, 4), 12.0);
          assert_eq!(scale(1.0, -1), 0.5);
          assert_eq!(scale(3.0, 0), 3.0);
      }

      #[test]
      fn splits() {
          assert_eq!(split(8.0), (0.5, 4));
          assert_eq!(split(-8.0), (-0.5, 4));
          assert_eq!(split(0.375), (0.75, -1));
          assert_eq!(split(0.0), (0.0, 0));
          for x in [1.0, 3.5, -100.25, 1e-9, 6.02e23] {
              let (fraction, exp) = split(x);
              assert!((0.5..1.0).contains(&fraction.abs()), "{x}");
              assert_eq!(scale(fraction, exp), x);
          }
      }
      RS
    expect: ok
    timeout: 120
  - name: cbrt and ldexp are declared safe
    run: grep -c -E '\bsafe fn (cbrt|ldexp)\(' /home/learner/lab/cmath/src/lib.rs
    expect: "2"
  - name: frexp is declared, and not safe
    run: grep -E 'fn frexp\(' /home/learner/lab/cmath/src/lib.rs | grep -c -v -E '\bsafe fn'
    expect: "1"
  - name: No std float method does the work
    run: grep -c -E '\.(cbrt|powi|powf|exp2|log2)\(' /home/learner/lab/cmath/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/cmath
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/cmath
  cat > src/lib.rs <<'RS'
  //! Three functions from C's math library, behind safe Rust functions.

  use std::ffi::{c_double, c_int};

  unsafe extern "C" {
      safe fn cbrt(x: c_double) -> c_double;
      safe fn ldexp(x: c_double, exp: c_int) -> c_double;
      fn frexp(x: c_double, exp: *mut c_int) -> c_double;
  }

  /// The cube root of x.
  pub fn cube_root(x: f64) -> f64 {
      cbrt(x)
  }

  /// x times 2 to the power exp.
  pub fn scale(x: f64, exp: i32) -> f64 {
      ldexp(x, exp)
  }

  /// x as a fraction whose magnitude is in [0.5, 1), and a power of 2, with
  /// x == fraction * 2^exp. 0 splits into (0.0, 0).
  pub fn split(x: f64) -> (f64, i32) {
      let mut exp: c_int = 0;
      // SAFETY: exp is a place frexp can write an int to, and outlives the call
      let fraction = unsafe { frexp(x, &mut exp) };
      (fraction, exp)
  }
  RS
  cargo build
```

```task
id: parselong
title: Fix a strtol call
goal: |
  `~/lab/parselong` is a library with `parse(s)`, which reads `s` as a base-10 number with C's `strtol`. Its documentation says what it should do: leading whitespace and a sign are fine, as `strtol` allows, and then the whole rest of `s` must be digits. Numbers past `i64`'s range clamp, as `strtol` clamps them. Anything else is `None`.

  The call has three mistakes. The declaration says `strtol` returns `c_int`, and C's `strtol` returns `long`. It passes `s.as_ptr()`, and `strtol` reads until a NUL byte, which a `&str` doesn't have. And it never asks `strtol` where it stopped, so `"12abc"` and `""` both come back as numbers.

  Fix all three. The C declaration, from stdlib.h:

      long strtol(const char *nptr, char **endptr, int base);

  `strtol` sets `*endptr` to the first character it didn't use, or to `nptr` itself when it found no digits.
hints:
  - "C's `long` is `c_long`, 64 bits here. Declared as `c_int`, the result is cut to its low 32 bits, so 5000000000 comes back wrong."
  - "Copy the bytes into a `Vec<u8>` and push a `0`: `buf.as_ptr().cast::<c_char>()` is then a NUL-terminated string."
  - "Pass `&mut end`, where `let mut end: *mut c_char = std::ptr::null_mut();`. After the call, `end.cast_const().offset_from_unsigned(start)` is how many bytes `strtol` used: `s` is a number only if that's more than 0, and all of `s`."
folder: /home/learner/lab/parselong
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/parselong/Cargo.toml ]; then
    pkg /home/learner/lab/parselong
    cat > /home/learner/lab/parselong/src/lib.rs <<'RS'
  use std::ffi::{c_char, c_int};

  unsafe extern "C" {
      fn strtol(s: *const c_char, end: *mut *mut c_char, base: c_int) -> c_int;
  }

  /// s as a base-10 number, read the way C's strtol reads one: optional leading whitespace,
  /// an optional sign, then digits, and nothing after them. Numbers past i64's range clamp to
  /// i64::MIN or i64::MAX, as strtol does. None for anything else.
  pub fn parse(s: &str) -> Option<i64> {
      let n = unsafe { strtol(s.as_ptr().cast(), std::ptr::null_mut(), 10) };
      Some(n.into())
  }
  RS
  fi
checks:
  - name: parse reads numbers, clamps, and rejects the rest
    run: |
      sy-test /home/learner/lab/parselong <<'RS'
      use parselong::parse;

      #[test]
      fn numbers() {
          assert_eq!(parse("42"), Some(42));
          assert_eq!(parse("-17"), Some(-17));
          assert_eq!(parse("+7"), Some(7));
          assert_eq!(parse("  9"), Some(9));
          assert_eq!(parse("5000000000"), Some(5_000_000_000));
          assert_eq!(parse("-9223372036854775808"), Some(i64::MIN));
      }

      #[test]
      fn clamps() {
          assert_eq!(parse("99999999999999999999"), Some(i64::MAX));
          assert_eq!(parse("-99999999999999999999"), Some(i64::MIN));
      }

      #[test]
      fn rejects() {
          for s in ["", " ", "+", "abc", "12abc", "4 ", "4\0", "0x10", "1.5"] {
              assert_eq!(parse(s), None, "{s:?}");
          }
      }

      #[test]
      fn part_of_a_longer_string() {
          let text = "123456";
          assert_eq!(parse(&text[..3]), Some(123));
      }
      RS
    expect: ok
    timeout: 120
  - name: strtol is declared with c_long
    run: grep -q -w c_long /home/learner/lab/parselong/src/lib.rs && echo yes
    expect: "yes"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/parselong
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/parselong
  cat > src/lib.rs <<'RS'
  use std::ffi::{c_char, c_int, c_long};

  unsafe extern "C" {
      fn strtol(s: *const c_char, end: *mut *mut c_char, base: c_int) -> c_long;
  }

  /// s as a base-10 number, read the way C's strtol reads one: optional leading whitespace,
  /// an optional sign, then digits, and nothing after them. Numbers past i64's range clamp to
  /// i64::MIN or i64::MAX, as strtol does. None for anything else.
  pub fn parse(s: &str) -> Option<i64> {
      let mut buf = Vec::with_capacity(s.len() + 1);
      buf.extend_from_slice(s.as_bytes());
      buf.push(0);
      let start = buf.as_ptr().cast::<c_char>();
      let mut end: *mut c_char = std::ptr::null_mut();
      // SAFETY: buf ends in a NUL, and end is a place strtol can write a pointer to
      let n = unsafe { strtol(start, &mut end, 10) };
      // SAFETY: strtol set end to a pointer into buf, at or after start
      let used = unsafe { end.cast_const().offset_from_unsigned(start) };
      (used > 0 && used == s.len()).then_some(n)
  }
  RS
  cargo build
```
