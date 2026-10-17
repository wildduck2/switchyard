---
id: strings-and-ownership
title: "Strings and ownership"
summary: "A C string is bytes up to a NUL, and whoever allocated it has to be the one to free it. This lesson passes Rust text to C with `CString`, reads C's strings with `CStr`, and hands memory across the boundary in both directions: a string Rust gives C with `into_raw` and takes back with `from_raw`, a Rust struct C holds as an opaque pointer with `Box::into_raw`, and a `Box` in the signature itself. AddressSanitizer finds what a C program forgot to give back."
minutes: 50
objectives:
  - "Make a C string with `CString::new`, handle the error for a NUL inside, and keep it alive while C uses its pointer"
  - "Read a C string with `CStr::from_ptr` or a `c\"…\"` literal, and turn it into Rust text with `to_str` or `to_string_lossy`"
  - "Give C a string with `CString::into_raw`, and a free function that takes it back with `from_raw`"
  - "Hand C an opaque handle with `Box::into_raw` and `Box::from_raw`, or with `Box<T>` and `Option<Box<T>>` in the signature"
  - "Find memory C never gave back with AddressSanitizer"
sources:
  - title: "std::ffi::CString"
    url: https://doc.rust-lang.org/std/ffi/struct.CString.html
  - title: "std::ffi::CStr"
    url: https://doc.rust-lang.org/std/ffi/struct.CStr.html
  - title: "std::boxed, Memory layout"
    url: https://doc.rust-lang.org/std/boxed/index.html
  - title: "std::boxed::Box"
    url: https://doc.rust-lang.org/std/boxed/struct.Box.html
resources:
  - title: "GCC, Program instrumentation options"
    url: https://gcc.gnu.org/onlinedocs/gcc/Instrumentation-Options.html
    kind: reference
    note: "`-fsanitize=address` and the other sanitizers, and `ASAN_OPTIONS`, which changes what they check and report."
  - title: "AddressSanitizer's LeakSanitizer"
    url: https://github.com/google/sanitizers/wiki/AddressSanitizerLeakSanitizer
    kind: reference
    note: "How the leak check at the end of a run works, and how to turn it off or suppress a known leak."
  - title: "cbindgen, the user docs"
    url: https://github.com/mozilla/cbindgen/blob/main/docs.md
    kind: reference
    note: "When cbindgen writes a struct's fields, and when only `typedef struct Roster Roster;`, a type C holds by pointer."
---
## C strings

A Rust `String` is UTF-8 bytes and a length, and may hold a 0 byte anywhere. A C string is a pointer to bytes that end at the first 0, the NUL, and its length is wherever that is. `std::ffi` has a type for each side of it: "&CStr is to CString as &str is to String: the former in each pair are borrowing references; the latter are owned strings."

`~/lab/cstrings` hands a `CString` to C's `strlen` and `puts`:

```console runnable
$ cargo new -q cstrings
$ cat src/main.rs
use std::ffi::{CString, c_char, c_int};

unsafe extern "C" {
    fn strlen(s: *const c_char) -> usize;
    fn puts(s: *const c_char) -> c_int;
}

fn main() {
    let s = CString::new("hello, C").expect("the text has no NUL");
    println!("{:?}", s.as_bytes_with_nul());
    // SAFETY: s is a C string, alive until the end of main
    let n = unsafe { strlen(s.as_ptr()) };
    println!("strlen: {n}");
    // SAFETY: as above
    unsafe { puts(s.as_ptr()) };
}
$ cargo run -q
[104, 101, 108, 108, 111, 44, 32, 67, 0]
strlen: 8
hello, C
```

- `CString::new` copies the text and adds the NUL: `as_bytes_with_nul` shows the 8 bytes of `hello, C`, then 0. The docs: "An instance of this type is a static guarantee that the underlying bytes contain no interior 0 bytes (“nul characters”) and that the final byte is 0 (“nul terminator”)."
- `as_ptr` is the `*const c_char` C takes. `strlen` counts up to the NUL: 8. `puts` prints up to it, and adds a newline.
- The pointer borrows from `s`, and it's good while `s` is alive and unchanged, here to the end of `main`.

## A NUL inside

`CString::new` returns a `Result`:

```console runnable
$ cat src/main.rs
use std::ffi::CString;

fn main() {
    match CString::new("one\0two") {
        Ok(s) => println!("{s:?}"),
        Err(e) => {
            println!("{e}");
            println!("at {}, in {:?}", e.nul_position(), e.into_vec());
        }
    }
}
$ cargo run -q
nul byte found in provided data at position: 3
at 3, in [111, 110, 101, 0, 116, 119, 111]
```

- A 0 inside the text would end the string there for C, so `CString::new` refuses it: "This function will return an error if the supplied bytes contain an internal 0 byte. The NulError returned will contain the bytes as well as the position of the nul byte."
- `nul_position()` is 3, and `into_vec()` gives the bytes back.
- Text from a user or a file can have a 0 in it. An `expect` on `CString::new` is for text you know has none.

## A pointer to a temporary

`as_ptr` on a `CString` that's gone:

```console runnable
$ cat src/main.rs
use std::ffi::{CString, c_char};

unsafe extern "C" {
    fn strlen(s: *const c_char) -> usize;
}

fn main() {
    let p = CString::new("temporary").unwrap().as_ptr();
    println!("{}", unsafe { strlen(p) });
}
$ cargo build
   Compiling cstrings v0.1.0 (/home/learner/lab/cstrings)
warning: this creates a dangling pointer because temporary `CString` is dropped at end of statement
 --> src/main.rs:8:48
  |
8 |     let p = CString::new("temporary").unwrap().as_ptr();
  |             ---------------------------------- ^^^^^^ pointer created here
  |             |
  |             this `CString` is dropped at end of statement
  |
  = help: bind the `CString` to a variable such that it outlives the pointer returned by `as_ptr`
  = note: a dangling pointer is safe, but dereferencing one is undefined behavior
  = note: returning a pointer to a local variable will always result in a dangling pointer
  = note: for more information, see <https://doc.rust-lang.org/reference/destructors.html>
  = note: `#[warn(dangling_pointers_from_temporaries)]` on by default

warning: `cstrings` (bin "cstrings") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
```

- `CString::new("temporary").unwrap()` is a temporary value, dropped at the end of the statement, and its bytes are freed with it. `p` points to freed memory before `strlen` ever gets it.
- The compiler warns, `dangling_pointers_from_temporaries`, and builds it anyway: "a dangling pointer is safe, but dereferencing one is undefined behavior". The fix is the `help`: bind the `CString` to a variable, and take the pointer from that.
- The CStr docs: "the pointer returned by as_ptr does not carry any lifetime information, and the CString is deallocated immediately after the expression that it is part of has been evaluated."

## Borrowed C strings

A `&CStr` borrows a C string someone else owns, as a `&str` borrows text:

```console runnable
$ cat src/main.rs
use std::ffi::{CStr, c_char};

unsafe extern "C" {
    fn strlen(s: *const c_char) -> usize;
}

fn main() {
    let lit: &CStr = c"a literal";
    let from_bytes = CStr::from_bytes_with_nul(b"some bytes\0").unwrap();
    for s in [lit, from_bytes] {
        // SAFETY: s is a C string
        let n = unsafe { strlen(s.as_ptr()) };
        println!(
            "{s:?}: {n} bytes, {:?} with the NUL",
            s.to_bytes_with_nul().len()
        );
    }
    println!("{:?}", CStr::from_bytes_with_nul(b"no nul"));
    println!("{:?}", CStr::from_bytes_until_nul(b"stop\0here"));
}
$ cargo run -q
"a literal": 9 bytes, 10 with the NUL
"some bytes": 10 bytes, 11 with the NUL
Err(NotNulTerminated)
Ok("stop")
```

- `c"a literal"` is a C string literal, a `&'static CStr`: the compiler adds the NUL. The docs: "It can be expressed as a literal in the form c"Hello world"."
- `from_bytes_with_nul` checks that the bytes end in a NUL and have no other: `b"no nul"` is `Err(NotNulTerminated)`. `from_bytes_until_nul` stops at the first NUL, and ignores the rest: `"stop"`.
- `to_bytes_with_nul` counts the NUL, and `strlen` doesn't: 10 and 9.

## Strings from C

C's `getenv` returns a pointer to an environment variable's value, or `NULL` if it isn't set. `CStr::from_ptr` reads it:

```console runnable
$ cat src/main.rs
use std::ffi::{CStr, c_char};

unsafe extern "C" {
    fn getenv(name: *const c_char) -> *const c_char;
}

/// The environment variable name, read with C's getenv.
fn env(name: &CStr) -> Option<String> {
    // SAFETY: name is a C string
    let p = unsafe { getenv(name.as_ptr()) };
    if p.is_null() {
        return None;
    }
    // SAFETY: getenv returned a C string, which is copied before anything can change the
    // environment
    let value = unsafe { CStr::from_ptr(p) };
    println!("to_str: {:?}", value.to_str());
    Some(value.to_string_lossy().into_owned())
}

fn main() {
    println!("{:?}", env(c"SHAPE_COLOR"));
}
$ cargo run -q
None
$ SHAPE_COLOR=teal cargo run -q
to_str: Ok("teal")
Some("teal")
$ SHAPE_COLOR=$(printf 'caf\351') cargo run -q
to_str: Err(Utf8Error { valid_up_to: 3, error_len: None })
Some("caf�")
```

- Unset, `getenv` returns `NULL`, and `env` returns `None` before it calls `from_ptr`, which needs a pointer that isn't null.
- `from_ptr` is unsafe because it trusts the pointer. Its rules include "The memory pointed to by ptr must contain a valid nul terminator at the end of the string." and "The memory referenced by the returned CStr must not be mutated for the duration of lifetime 'a." The `&CStr` borrows C's memory, so `env` copies it into a `String` before it returns.
- `to_str` checks that the bytes are UTF-8, which C never promises. `teal` is. `caf` and the byte 0xE9, Latin-1's é, isn't: `valid_up_to: 3`, the first 3 bytes were fine, and `error_len: None`, the bytes ran out in the middle of a character: in UTF-8, 0xE9 starts a character of 3 bytes. `to_string_lossy` puts U+FFFD, `�`, where the bad byte was.
- Rust's `std::env::var` does this for you. A string from another C library is read the same way, with that library's rules on how long the pointer stays good.

## Handing a string to C

The other way round, Rust makes a string and C keeps it. `~/lab/names` is a library for C, a `cdylib` and an rlib, with its header from cbindgen:

```console runnable
$ cargo new -q --lib names
$ cat src/lib.rs
use std::ffi::{CStr, CString, c_char};

/// A greeting for name. The caller owns it, and gives it back to names_free.
///
/// # Safety
///
/// name is a C string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn names_greet(name: *const c_char) -> *mut c_char {
    // SAFETY: the caller promises a C string
    let name = unsafe { CStr::from_ptr(name) }.to_string_lossy();
    let greeting = CString::new(format!("Hello, {name}!")).expect("name ended at its first NUL");
    greeting.into_raw()
}

/// Frees a string from names_greet. A null pointer is fine, and does nothing.
///
/// # Safety
///
/// s is null, or came from names_greet and hasn't been freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn names_free(s: *mut c_char) {
    if !s.is_null() {
        // SAFETY: the caller promises s came from into_raw, in names_greet, and only once
        drop(unsafe { CString::from_raw(s) });
    }
}
$ cbindgen -q --lang c --crate names --output include/names.h && grep -v -E '^#include|^$' include/names.h
/**
 * A greeting for name. The caller owns it, and gives it back to names_free.
 *
 * # Safety
 *
 * name is a C string.
 */
char *names_greet(const char *name);
/**
 * Frees a string from names_greet. A null pointer is fine, and does nothing.
 *
 * # Safety
 *
 * s is null, or came from names_greet and hasn't been freed.
 */
void names_free(char *s);
$ cat main.c
#include <stdio.h>

#include "names.h"

int main(void)
{
    char *greeting = names_greet("Ada");
    printf("%s\n", greeting);
    names_free(greeting);
    return 0;
}
$ cargo build -q && gcc -Wall -I include -o main main.c -L target/debug -l names && LD_LIBRARY_PATH=target/debug ./main
Hello, Ada!
```

- `into_raw` gives up the `CString` and returns its pointer. The bytes stay allocated, and C has them now: "The pointer which this function returns must be returned to Rust and reconstituted using CString::from_raw to be properly deallocated. Specifically, one should not use the standard C free() function to deallocate this string."
- So the library has a function to take it back. `names_free` rebuilds the `CString` with `from_raw`, and dropping it frees the bytes. C calls `names_free`, and not `free`: only Rust knows how the string was allocated, and a Rust program can change its allocator.
- `from_raw` takes only what `into_raw` made: "Other usage (e.g., trying to take ownership of a string that was allocated by foreign code) is likely to lead to undefined behavior or allocator corruption." And only once: "A double-free may occur if the function is called twice on the same raw pointer."
- cbindgen copies each function's doc comment into the header, as a `/** */` comment, the `# Safety` section with it. C programmers read the rules there.
- cbindgen writes `char *` for `*mut c_char`, and `const char *` for `*const c_char`. The `const` tells C which strings the function only reads.

## Finding a leak

If C never gives the string back, nothing frees it. GCC's AddressSanitizer, `-fsanitize=address`, checks every memory access, and at the end of the run looks for memory nothing points to anymore: "LSan lies dormant until the very end of the process, at which point there is an extra leak detection phase." `leak.c` forgets `names_free`:

```console runnable
$ cat leak.c
#include <stdio.h>

#include "names.h"

int main(void)
{
    for (int i = 0; i < 3; i++) {
        char *greeting = names_greet("Ada");
        printf("%s\n", greeting);
    }
    return 0;
}
$ gcc -Wall -g -fsanitize=address -I include -o leak leak.c -L target/debug -l names && LD_LIBRARY_PATH=target/debug ./leak; echo "exit $?"

=================================================================
==28974==ERROR: LeakSanitizer: detected memory leaks

Direct leak of 36 byte(s) in 3 object(s) allocated from:
    #0 0xffff98c464e0 in realloc ../../../../src/libsanitizer/asan/asan_malloc_linux.cpp:81
    …
    #14 0xffff98ae8134 in names_greet src/lib.rs:12
    #15 0xaaaabb210ac0 in main /home/learner/lab/names/leak.c:8
    …

SUMMARY: AddressSanitizer: 36 byte(s) leaked in 3 allocation(s).
exit 1
$ gcc -Wall -g -fsanitize=address -I include -o main main.c -L target/debug -l names && LD_LIBRARY_PATH=target/debug ./main; echo "exit $?"
Hello, Ada!
exit 0
```

- `==28974==` is the process ID. LeakSanitizer reports each place memory was allocated and never freed, with the stack at the time: each `#` line is a frame, with its address, the function, and the file and line, from the debug info `-g` and Cargo's debug build keep.
- `Direct leak of 36 byte(s) in 3 object(s)`: three greetings, `Hello, Ada!` and a NUL, 12 bytes each.
- The trace says where they were allocated: in `names_greet`, line 12, the `CString::new`, called from `leak.c`, line 8. The first frame is `realloc`, because `CString::new` shrinks its buffer to fit, as its last step. The `…` lines are the standard library's frames in between.
- The run fails with exit 1. `main.c`, which calls `names_free`, runs clean, exit 0.
- The Rust code is checked too. Its memory comes from Rust's default allocator, which calls the C library's `malloc` and `realloc`, and AddressSanitizer replaces those.

The three crossings so far, side by side, with the rules they come down to:

```diagram strings-across-the-boundary
Strings across the boundary: borrowed each way, owned one way, and who has to free it.
```

## A Rust value behind a pointer

A Rust struct C never looks inside goes to C as a pointer, a handle. `Box::into_raw` turns a `Box` into a raw pointer, and `Box::from_raw` turns it back:

```console runnable
$ cat src/lib.rs
use std::ffi::{CStr, CString, c_char};

/// A greeting for name. The caller owns it, and gives it back to names_free.
///
/// # Safety
///
/// name is a C string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn names_greet(name: *const c_char) -> *mut c_char {
    // SAFETY: the caller promises a C string
    let name = unsafe { CStr::from_ptr(name) }.to_string_lossy();
    let greeting = CString::new(format!("Hello, {name}!")).expect("name ended at its first NUL");
    greeting.into_raw()
}

/// Frees a string from names_greet. A null pointer is fine, and does nothing.
///
/// # Safety
///
/// s is null, or came from names_greet and hasn't been freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn names_free(s: *mut c_char) {
    if !s.is_null() {
        // SAFETY: the caller promises s came from into_raw, in names_greet, and only once
        drop(unsafe { CString::from_raw(s) });
    }
}

/// A list of names, which C holds by pointer and never looks inside.
pub struct Roster {
    names: Vec<String>,
}

/// A new, empty roster. The caller owns it, and gives it back to roster_free.
#[unsafe(no_mangle)]
pub extern "C" fn roster_new() -> *mut Roster {
    Box::into_raw(Box::new(Roster { names: Vec::new() }))
}

/// Adds name to roster, and returns how many names it has.
///
/// # Safety
///
/// roster came from roster_new and hasn't been freed, and name is a C string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn roster_add(roster: *mut Roster, name: *const c_char) -> usize {
    // SAFETY: the caller promises a live roster, and nothing else uses it during the call
    let roster = unsafe { &mut *roster };
    // SAFETY: the caller promises a C string
    let name = unsafe { CStr::from_ptr(name) };
    roster.names.push(name.to_string_lossy().into_owned());
    roster.names.len()
}

/// Frees roster and every name in it. A null pointer is fine, and does nothing.
///
/// # Safety
///
/// roster is null, or came from roster_new and hasn't been freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn roster_free(roster: *mut Roster) {
    if !roster.is_null() {
        // SAFETY: the caller promises roster came from into_raw, in roster_new, and only once
        drop(unsafe { Box::from_raw(roster) });
    }
}
$ cbindgen -q --lang c --crate names --output include/names.h && grep -n -E 'Roster|roster' include/names.h
9:typedef struct Roster Roster;
30: * A new, empty roster. The caller owns it, and gives it back to roster_free.
32:struct Roster *roster_new(void);
35: * Adds name to roster, and returns how many names it has.
39: * roster came from roster_new and hasn't been freed, and name is a C string.
41:uintptr_t roster_add(struct Roster *roster, const char *name);
44: * Frees roster and every name in it. A null pointer is fine, and does nothing.
48: * roster is null, or came from roster_new and hasn't been freed.
50:void roster_free(struct Roster *roster);
$ cat roster.c
#include <stdio.h>

#include "names.h"

int main(void)
{
    Roster *roster = roster_new();
    roster_add(roster, "Ada");
    roster_add(roster, "Grace");
    printf("%zu names\n", (size_t)roster_add(roster, "Edsger"));
    roster_free(roster);
    roster_free(NULL);
    return 0;
}
$ cargo build -q && gcc -Wall -g -fsanitize=address -I include -o roster roster.c -L target/debug -l names && LD_LIBRARY_PATH=target/debug ./roster; echo "exit $?"
3 names
exit 0
$ sed -i 's/    roster_free(roster);/    \/\/ roster_free(roster);/' roster.c && gcc -Wall -g -fsanitize=address -I include -o roster roster.c -L target/debug -l names && LD_LIBRARY_PATH=target/debug ./roster 2>&1 | grep -E '^(Direct|Indirect|SUMMARY)'
Direct leak of 24 byte(s) in 1 object(s) allocated from:
Indirect leak of 96 byte(s) in 1 object(s) allocated from:
Indirect leak of 6 byte(s) in 1 object(s) allocated from:
Indirect leak of 5 byte(s) in 1 object(s) allocated from:
Indirect leak of 3 byte(s) in 1 object(s) allocated from:
SUMMARY: AddressSanitizer: 134 byte(s) leaked in 5 allocation(s).
```

- `Roster` holds a `Vec<String>`, which C couldn't use, and isn't `#[repr(C)]`. cbindgen declares it without its fields, `typedef struct Roster Roster;`, so C can hold a `Roster *` and nothing more. cbindgen's docs: "If the type doesn't have a guaranteed layout, only a forward declaration will be emitted. This may be fine if the type is intended to be passed around opaquely and by reference."
- `roster_new` allocates with `Box::new` and hands the pointer out with `into_raw`: "After calling this function, the caller is responsible for the memory previously managed by the Box."
- `roster_add` borrows it: `&mut *roster` is a `&mut Roster` for the length of the call. It returns `usize`, `uintptr_t` in the header.
- `roster_free` takes it back with `from_raw`, and dropping the `Box` drops the `Vec` and every `String` in it. `roster_free(NULL)` does nothing, as C's `free(NULL)` does.
- Without `roster_free`: one direct leak, the 24-byte `Roster`, a `Vec`'s pointer, capacity and length. And four indirect ones, memory only the leaked `Roster` led to: the `Vec`'s buffer, room for 4 `String`s of 24 bytes, and the three names' bytes, 6, 5 and 3.

## A Box in the signature

A `Box<T>` is itself a pointer C can hold. The std docs: "So long as T: Sized, a Box<T> is guaranteed to be represented as a single pointer and is also ABI-compatible with C pointers (i.e. the C type T*)."

```console runnable
$ grep -n -A 3 -E 'fn roster_(new|free)' src/lib.rs
36:pub extern "C" fn roster_new() -> Box<Roster> {
37-    Box::new(Roster { names: Vec::new() })
38-}
39-
--
57:pub extern "C" fn roster_free(roster: Option<Box<Roster>>) {
58-    drop(roster);
59-}
$ cbindgen -q --lang c --crate names --output include/names.h && grep -n -E 'roster_(new|free)' include/names.h
30: * A new, empty roster. The caller owns it, and gives it back to roster_free.
32:struct Roster *roster_new(void);
39: * roster came from roster_new and hasn't been freed, and name is a C string.
46:void roster_free(struct Roster *roster);
$ cargo build -q && gcc -Wall -g -fsanitize=address -I include -o roster roster.c -L target/debug -l names && LD_LIBRARY_PATH=target/debug ./roster; echo "exit $?"
3 names
exit 0
```

- `roster_new` returns `Box<Roster>`, and `roster_free` takes `Option<Box<Roster>>`, where `None` is the null pointer. "Note also that the nullable argument to foo_delete is represented in Rust as Option<Box<Foo>>, since Box<Foo> cannot be null."
- `roster_free` is safe now: Rust code can only pass it a real `Box`, or `None`. There's no `into_raw`, no `from_raw` and no `unsafe` block, and the header is the same, `struct Roster *`. C can still pass a bad pointer, as with any function.
- That's for functions Rust defines and C calls. The other way, the docs say no: "At least at present, you should avoid using Box<T> types for functions that are defined in C but invoked from Rust."

## Check yourself

```quiz
id: interior-nul
question: "What does `CString::new(\"one\\0two\")` return?"
options:
  - text: "An `Err(NulError)`: a C string can't hold a 0 before its end, and the error says where it was, at 3"
    correct: true
  - text: "`Ok`, a C string of `one`: C stops at the first NUL anyway"
    why: "That would drop `two` without a word. `CString::new` refuses, and `nul_position()` says where the 0 was."
  - text: "`Ok`, with the 0 replaced by a space"
    why: "`CString::new` never changes the text. It copies it and adds the NUL, or returns the error."
explain: "\"This function will return an error if the supplied bytes contain an internal 0 byte.\" `into_vec()` gives the bytes back."
```

```quiz
id: dangling-temporary
question: "`let p = CString::new(\"temporary\").unwrap().as_ptr();` builds, with a warning. What's wrong with `p`?"
options:
  - text: "The `CString` is a temporary, dropped at the end of the statement, so `p` points to freed memory"
    correct: true
  - text: "Nothing: `as_ptr` keeps the `CString` alive while `p` is used"
    why: "A raw pointer carries no lifetime, so nothing keeps the `CString` alive. The warning: \"this creates a dangling pointer because temporary `CString` is dropped at end of statement\"."
  - text: "`as_ptr` returns a pointer without the NUL"
    why: "The bytes have the NUL. The problem is that they're freed before `p` is used."
explain: "Bind the `CString` to a variable, and take the pointer from that: it's good while the variable is alive."
```

```quiz
id: copy-before-return
question: "`env` reads `getenv`'s pointer with `CStr::from_ptr`, then returns `Option<String>`, and not the `&CStr`. Why copy?"
options:
  - text: "The `&CStr` borrows C's memory, which C may change or free later, as when the variable is set again"
    correct: true
  - text: "A `&CStr` can't be returned from a function"
    why: "It can, with a lifetime. Here no lifetime would be true: C, not Rust, decides how long the value stays."
  - text: "`from_ptr` frees the memory when the `&CStr` is dropped"
    why: "A `&CStr` is a borrow and frees nothing. The memory belongs to C."
explain: "\"The memory referenced by the returned CStr must not be mutated for the duration of lifetime 'a.\" A `String` of your own has no such rule."
```

```quiz
id: to-str-lossy
question: "`SHAPE_COLOR` holds the bytes `caf` and 0xE9. What do `to_str` and `to_string_lossy` give?"
options:
  - text: "`to_str` an `Err(Utf8Error)`, since the bytes aren't UTF-8, and `to_string_lossy` `\"caf�\"`"
    correct: true
  - text: "Both give `\"café\"`"
    why: "0xE9 is é in Latin-1, not in UTF-8. Rust doesn't guess the encoding."
  - text: "Both fail"
    why: "`to_string_lossy` never fails. It puts U+FFFD where a byte isn't UTF-8."
explain: "`valid_up_to: 3`: the first 3 bytes were good. Use `to_str` when bad text is an error, and `to_string_lossy` when a `�` is fine."
```

```quiz
id: c-free
question: "C gets a string from `names_greet`, which ends with `into_raw`. Why does it call `names_free` and not C's `free`?"
options:
  - text: "Only Rust knows how the string was allocated, so it has to come back to Rust, to `CString::from_raw`"
    correct: true
  - text: "`free` would work, `names_free` is only faster"
    why: "The docs say not to: \"one should not use the standard C free() function to deallocate this string.\" A Rust program can use another allocator than C's."
  - text: "`into_raw` already freed it, and `names_free` does nothing"
    why: "`into_raw` keeps the bytes allocated, and hands them to the caller. That's why the leak test found 36 bytes."
explain: "Whoever allocated the memory frees it. A library that gives C memory gives it a function to give it back."
```

```quiz
id: double-free
question: "C calls `names_free(s)` twice with the same `s`. What happens?"
options:
  - text: "Undefined behavior: the second `from_raw` frees memory that was already freed"
    correct: true
  - text: "Nothing, the second call sees a null pointer"
    why: "C's `s` still holds the old address. `names_free` can't set C's variable to `NULL`."
  - text: "`from_raw` returns an error the second time"
    why: "It can't tell: a raw pointer doesn't say if its memory was freed. \"A double-free may occur if the function is called twice on the same raw pointer.\""
explain: "That's why the function is `unsafe`, with a `# Safety` section: s \"came from names_greet and hasn't been freed\"."
```

```quiz
id: opaque
question: "`Roster` has a `Vec<String>` and no `#[repr(C)]`. What does cbindgen put in the header for it?"
options:
  - text: "`typedef struct Roster Roster;`: a declaration with no fields, so C can hold a `Roster *` and never look inside"
    correct: true
  - text: "A struct with a `names` field C can read"
    why: "A `Vec` has no layout C can count on, and the field is private. \"only a forward declaration will be emitted\"."
  - text: "Nothing, and an error, since C can't use the type"
    why: "C can use it, by pointer. The functions take and return `struct Roster *`."
explain: "An opaque handle: C passes it back to the library's functions, which are the only code that knows what's in it."
```

```quiz
id: option-box
question: "Why does `roster_free` take `Option<Box<Roster>>`, and not `Box<Roster>`?"
options:
  - text: "A `Box` is never null, and C may pass `NULL`: `None` is the null pointer"
    correct: true
  - text: "A `Box` can't be a parameter of an `extern \"C\" fn`"
    why: "It can: `roster_new` returns one. A `Box<T>` is \"ABI-compatible with C pointers\"."
  - text: "`Option` makes the function unsafe to call"
    why: "It makes it safe: Rust code can only pass a real `Box` or `None`, so `roster_free` needs no `unsafe`."
explain: "The header says `struct Roster *` either way. With `Box<Roster>`, a `NULL` from C would be undefined behavior."
```

```command
id: env-run
question: "In `~/lab/cstrings`, run the program quietly with the environment variable `SHAPE_COLOR` set to `teal`, for that one command."
accept: [SHAPE_COLOR=teal cargo run -q]
pattern: '^SHAPE_COLOR=teal cargo run( -q| --quiet)?$'
placeholder: SHAPE_COLOR=… cargo …
```

## Practice

```task
id: ctext
title: Strings through a C library
goal: |
  `~/lab/ctext` is a Rust library for a small C library, `csrc/text.c`, which its `build.rs` compiles with cc:

      int text_count_words(const char *s);
      char *text_title_case(const char *s);
      void text_free(char *s);
      int text_live(void);

  `text_count_words` counts the words in a C string. `text_title_case` returns a copy of one with each word's first letter in upper case and the rest in lower case, allocated with C's `malloc`: the caller gives it back to `text_free`, and gets `NULL` if C ran out of memory. `text_live` says how many copies haven't been given back yet.

  `src/lib.rs` declares `text_live`. Write the two Rust functions there, with C doing the work:

  - `count_words(s: &str) -> Option<usize>`, the number of words in `s`;
  - `title_case(s: &str) -> Option<String>`, `s` in title case.

  Each returns `None` if `s` has a NUL in it, which C would take for its end, and neither may leak: after any number of calls, `text_live()` is 0.
hints:
  - "Declare the other three functions in the `unsafe extern \"C\"` block. They take pointers, so they stay unsafe to call."
  - "`CString::new(s).ok()?` makes the C string, or returns `None` for a NUL."
  - "Copy C's string into a `String` with `CStr::from_ptr(p).to_string_lossy().into_owned()`, then give `p` to `text_free`. Not to `CString::from_raw`: the memory came from C's `malloc`, and C counts what comes back to `text_free`."
folder: /home/learner/lab/ctext
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/ctext/Cargo.toml ]; then
    pkg /home/learner/lab/ctext
    printf '\n[build-dependencies]\ncc = "1"\n' >> /home/learner/lab/ctext/Cargo.toml
    mkdir -p /home/learner/lab/ctext/csrc
    cat > /home/learner/lab/ctext/csrc/text.c <<'C'
  #include <ctype.h>
  #include <stdatomic.h>
  #include <stdlib.h>
  #include <string.h>

  /* How many strings from text_title_case haven't been given back to text_free. */
  static atomic_int live;

  /* The number of words in s: runs of characters that aren't spaces. */
  int text_count_words(const char *s)
  {
      int words = 0;
      int in_word = 0;
      for (; *s; s++) {
          if (isspace((unsigned char)*s)) {
              in_word = 0;
          } else if (!in_word) {
              in_word = 1;
              words++;
          }
      }
      return words;
  }

  /* A copy of s with the first letter of each word in upper case, and the rest in lower case.
   * The caller gives it back to text_free. NULL if there's no memory. */
  char *text_title_case(const char *s)
  {
      size_t len = strlen(s);
      char *out = malloc(len + 1);
      if (out == NULL) {
          return NULL;
      }
      int start = 1;
      for (size_t i = 0; i <= len; i++) {
          unsigned char c = (unsigned char)s[i];
          out[i] = (char)(start ? toupper(c) : tolower(c));
          start = isspace(c);
      }
      atomic_fetch_add(&live, 1);
      return out;
  }

  /* Frees a string from text_title_case. NULL is fine. */
  void text_free(char *s)
  {
      if (s != NULL) {
          atomic_fetch_sub(&live, 1);
          free(s);
      }
  }

  /* How many strings from text_title_case haven't been given back to text_free. */
  int text_live(void)
  {
      return atomic_load(&live);
  }
  C
    cat > /home/learner/lab/ctext/build.rs <<'RS'
  fn main() {
      println!("cargo::rerun-if-changed=csrc");
      cc::Build::new().file("csrc/text.c").compile("text");
  }
  RS
    cat > /home/learner/lab/ctext/src/lib.rs <<'RS'
  //! Word counts and title case, from the C in csrc/text.c.

  use std::ffi::c_int;

  unsafe extern "C" {
      /// How many strings from text_title_case haven't been given back to text_free.
      pub safe fn text_live() -> c_int;
  }

  /// The number of words in s, or None if s has a NUL in it.
  pub fn count_words(s: &str) -> Option<usize> {
      todo!()
  }

  /// s with the first letter of each word in upper case, and the rest in lower case, or None if
  /// s has a NUL in it.
  pub fn title_case(s: &str) -> Option<String> {
      todo!()
  }
  RS
  fi
checks:
  - name: count_words and title_case give C's answers, and None for a NUL
    run: |
      sy-test /home/learner/lab/ctext <<'RS'
      use ctext::{count_words, title_case};

      #[test]
      fn answers() {
          assert_eq!(count_words("  two   words "), Some(2));
          assert_eq!(count_words(""), Some(0));
          assert_eq!(title_case("hello bIG wORLD"), Some("Hello Big World".to_string()));
          assert_eq!(title_case(""), Some(String::new()));
      }

      #[test]
      fn none_for_a_nul() {
          assert_eq!(count_words("one\0two"), None);
          assert_eq!(title_case("one\0two"), None);
      }
      RS
    expect: ok
    timeout: 180
  - name: Every string from text_title_case goes back to text_free
    run: |
      sy-test /home/learner/lab/ctext <<'RS'
      use ctext::{text_live, title_case};

      #[test]
      fn nothing_left() {
          for _ in 0..1000 {
              assert_eq!(title_case("a few words"), Some("A Few Words".to_string()));
          }
          assert_eq!(text_live(), 0, "strings text_free never got back");
      }
      RS
    expect: ok
    timeout: 180
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/ctext
    expect: ok
    timeout: 180
solution: |
  cd /home/learner/lab/ctext
  cat > src/lib.rs <<'RS'
  //! Word counts and title case, from the C in csrc/text.c.

  use std::ffi::{CStr, CString, c_char, c_int};

  unsafe extern "C" {
      /// How many strings from text_title_case haven't been given back to text_free.
      pub safe fn text_live() -> c_int;
      fn text_count_words(s: *const c_char) -> c_int;
      fn text_title_case(s: *const c_char) -> *mut c_char;
      fn text_free(s: *mut c_char);
  }

  /// The number of words in s, or None if s has a NUL in it.
  pub fn count_words(s: &str) -> Option<usize> {
      let s = CString::new(s).ok()?;
      // SAFETY: s is a C string
      let words = unsafe { text_count_words(s.as_ptr()) };
      usize::try_from(words).ok()
  }

  /// s with the first letter of each word in upper case, and the rest in lower case, or None if
  /// s has a NUL in it.
  pub fn title_case(s: &str) -> Option<String> {
      let s = CString::new(s).ok()?;
      // SAFETY: s is a C string
      let p = unsafe { text_title_case(s.as_ptr()) };
      if p.is_null() {
          return None;
      }
      // SAFETY: p is a C string from text_title_case, which stays until text_free
      let title = unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned();
      // SAFETY: p came from text_title_case, and goes back once
      unsafe { text_free(p) };
      Some(title)
  }
  RS
  cargo build
```

```task
id: tally
title: An opaque handle for C
goal: |
  `~/lab/tally` is a library whose `Tally` counts words: `add` one, ask for a word's `count`, or for the `top` word, the one added most often. It builds as a `cdylib` and an rlib, and its `cbindgen.toml` is ready for a header. `csrc/main.c` is a C program that wants it as:

      Tally *tally_new(void);
      void tally_add(Tally *tally, const char *word);
      size_t tally_count(const Tally *tally, const char *word);
      char *tally_top(const Tally *tally);
      void tally_string_free(char *s);
      void tally_free(Tally *tally);

  C never looks inside a `Tally`. `tally_top` returns a string the caller gives back to `tally_string_free`, or `NULL` for an empty tally. Both free functions do nothing with `NULL`.

  Write the six functions in Rust, then generate the header, and build and run `csrc/main.c` with AddressSanitizer, which reports memory nothing gave back:

      cargo build
      cbindgen --config cbindgen.toml --crate tally --output include/tally.h
      gcc -Wall -fsanitize=address -I include -o target/main csrc/main.c -L target/debug -l tally
      LD_LIBRARY_PATH=target/debug target/main
hints:
  - "`Box::into_raw(Box::new(Tally::new()))` hands C the pointer, and `Box::from_raw` takes it back. Or `Box<Tally>` and `Option<Box<Tally>>` in the signatures."
  - "A function that takes a pointer to the tally borrows it with `unsafe { &*tally }`, or `&mut *tally` to add to it, in an `unsafe extern \"C\" fn` with a `# Safety` section."
  - "`tally_top` returns `CString::new(word)…into_raw()`, or `std::ptr::null_mut()`, and `tally_string_free` takes the string back with `CString::from_raw`."
folder: /home/learner/lab/tally
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/tally/Cargo.toml ]; then
    pkg /home/learner/lab/tally
    printf '\n[lib]\ncrate-type = ["cdylib", "lib"]\n' >> /home/learner/lab/tally/Cargo.toml
    mkdir -p /home/learner/lab/tally/csrc
    cat > /home/learner/lab/tally/src/lib.rs <<'RS'
  //! Counts of words.

  use std::collections::HashMap;

  /// How many times each word was added.
  #[derive(Debug, Default)]
  pub struct Tally {
      counts: HashMap<String, usize>,
  }

  impl Tally {
      /// An empty tally.
      pub fn new() -> Self {
          Self::default()
      }

      /// Adds one to word's count.
      pub fn add(&mut self, word: &str) {
          *self.counts.entry(word.to_string()).or_default() += 1;
      }

      /// How many times word was added.
      pub fn count(&self, word: &str) -> usize {
          self.counts.get(word).copied().unwrap_or(0)
      }

      /// The word added most often, the first in alphabetical order on a tie, or None if none was.
      pub fn top(&self) -> Option<&str> {
          self.counts
              .iter()
              .max_by(|a, b| a.1.cmp(b.1).then(b.0.cmp(a.0)))
              .map(|(word, _)| word.as_str())
      }
  }
  RS
    cat > /home/learner/lab/tally/cbindgen.toml <<'T'
  language = "C"
  include_guard = "TALLY_H"
  usize_is_size_t = true
  T
    cat > /home/learner/lab/tally/csrc/main.c <<'C'
  #include <stdio.h>

  #include "tally.h"

  int main(void)
  {
      const char *words[] = {"pear", "fig", "pear", "apple", "fig", "pear"};
      Tally *tally = tally_new();
      for (size_t i = 0; i < sizeof words / sizeof words[0]; i++) {
          tally_add(tally, words[i]);
      }
      char *top = tally_top(tally);
      printf("fig %zu, kiwi %zu, top %s\n", tally_count(tally, "fig"), tally_count(tally, "kiwi"),
             top);
      tally_string_free(top);
      tally_free(tally);

      Tally *empty = tally_new();
      printf("empty top is %s\n", tally_top(empty) == NULL ? "NULL" : "a word");
      tally_free(empty);
      tally_free(NULL);
      tally_string_free(NULL);
      return 0;
  }
  C
  fi
checks:
  - name: csrc/main.c runs under AddressSanitizer, and nothing leaks
    run: |
      cd /home/learner/lab/tally && cargo build -q 2>&1 | grep -E '^error' | head -n 3
      rm -f target/main && d=$(mktemp -d)
      cbindgen -q --config cbindgen.toml --crate tally --output "$d/tally.h" 2>&1 | head -n 3
      gcc -Wall -Werror -fsanitize=address -I "$d" -o target/main csrc/main.c -L target/debug -l tally 2>&1 | head -n 5
      rm -rf "${d:?}"
      out=$(LD_LIBRARY_PATH=target/debug target/main 2>&1); s=$?
      printf '%s\n' "$out" | sed -n -E 's/^==[0-9]+==ERROR: ([^:]+: [A-Za-z -]+[A-Za-z]).*/\1/p; /^(fig|empty|SUMMARY|thread)/p' | tr '\n' ' '
      echo "exit $s"
    expect: "fig 2, kiwi 0, top pear empty top is NULL exit 0"
    timeout: 180
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/tally
    expect: ok
    timeout: 180
solution: |
  cd /home/learner/lab/tally
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("use std::collections::HashMap;\n", "use std::collections::HashMap;\nuse std::ffi::{CStr, CString, c_char};\n")
  open(p, "w").write(t)
  PY
  cat >> src/lib.rs <<'RS'

  /// C: a new, empty tally. The caller owns it, and gives it back to tally_free.
  #[unsafe(no_mangle)]
  pub extern "C" fn tally_new() -> Box<Tally> {
      Box::new(Tally::new())
  }

  /// C: adds one to word's count.
  ///
  /// # Safety
  ///
  /// tally came from tally_new and hasn't been freed, and word is a C string.
  #[unsafe(no_mangle)]
  pub unsafe extern "C" fn tally_add(tally: *mut Tally, word: *const c_char) {
      // SAFETY: the caller promises a live tally, which nothing else uses during the call, and a C
      // string
      let (tally, word) = unsafe { (&mut *tally, CStr::from_ptr(word)) };
      tally.add(&word.to_string_lossy());
  }

  /// C: how many times word was added.
  ///
  /// # Safety
  ///
  /// tally came from tally_new and hasn't been freed, and word is a C string.
  #[unsafe(no_mangle)]
  pub unsafe extern "C" fn tally_count(tally: *const Tally, word: *const c_char) -> usize {
      // SAFETY: the caller promises a live tally, and a C string
      let (tally, word) = unsafe { (&*tally, CStr::from_ptr(word)) };
      tally.count(&word.to_string_lossy())
  }

  /// C: the word added most often, which the caller gives back to tally_string_free, or NULL if
  /// none was.
  ///
  /// # Safety
  ///
  /// tally came from tally_new and hasn't been freed.
  #[unsafe(no_mangle)]
  pub unsafe extern "C" fn tally_top(tally: *const Tally) -> *mut c_char {
      // SAFETY: the caller promises a live tally
      let tally = unsafe { &*tally };
      match tally.top() {
          Some(word) => {
              let word = CString::new(word).expect("a word from C has no NUL");
              word.into_raw()
          }
          None => std::ptr::null_mut(),
      }
  }

  /// C: frees a string from tally_top. NULL is fine, and does nothing.
  ///
  /// # Safety
  ///
  /// s is null, or came from tally_top and hasn't been freed.
  #[unsafe(no_mangle)]
  pub unsafe extern "C" fn tally_string_free(s: *mut c_char) {
      if !s.is_null() {
          // SAFETY: the caller promises s came from into_raw, in tally_top, and only once
          drop(unsafe { CString::from_raw(s) });
      }
  }

  /// C: frees tally. NULL is fine, and does nothing.
  #[unsafe(no_mangle)]
  pub extern "C" fn tally_free(tally: Option<Box<Tally>>) {
      drop(tally);
  }
  RS
  cargo build
  cbindgen --config cbindgen.toml --crate tally --output include/tally.h
  gcc -Wall -fsanitize=address -I include -o target/main csrc/main.c -L target/debug -l tally
  LD_LIBRARY_PATH=target/debug target/main
```
