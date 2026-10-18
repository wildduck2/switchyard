---
id: debugging
title: "Debugging"
summary: "A debugger stops a running program and shows you its state: which function it's in, who called it, and what every variable holds. This lesson debugs a small Rust program with rust-gdb in the terminal: breakpoints by line and by function, stepping in and over calls, `print` and `info locals`, conditional breakpoints, watchpoints, command files, and the one breakpoint that stops at any panic before the program unwinds. Then the same stops with rust-lldb, a test under the debugger, what an optimized build leaves you to see, and the same work in VS Code with CodeLLDB."
minutes: 55
objectives:
  - "Explain what a dev build's debug info holds, and what rust-gdb and rust-lldb add to gdb and lldb"
  - "Stop a program with breakpoints by line, by function and with a condition, step in, over and out of calls, and read variables with `print`, `info locals` and `ptype`"
  - "Stop at a panic before it unwinds with `break core::panicking::panic_fmt`, read the backtrace and the variables in any frame"
  - "Watch a variable change, script a session in a gdb command file, and debug a single test"
  - "Ship a pretty-printer inside the binary with `#![debugger_visualizer]`, and choose the lines a macro's code is attributed to with `#[collapse_debuginfo]`"
  - "Do the same work with rust-lldb's commands, and in VS Code with CodeLLDB: the Debug lens, the gutter, conditional breakpoints, logpoints and the Debug Console"
sources:
  - title: "The Rust Reference, Debugger attributes"
    url: https://doc.rust-lang.org/reference/attributes/debugger.html
  - title: "Debugging with GDB: Rust"
    url: https://sourceware.org/gdb/current/onlinedocs/gdb.html/Rust.html
  - title: "LLDB: GDB to LLDB command map"
    url: https://lldb.llvm.org/use/map.html
  - title: "Rust Compiler Development Guide: Debugging support in the Rust compiler"
    url: https://rustc-dev-guide.rust-lang.org/debugging-support-in-rustc.html
  - title: "The Cargo Book: Profiles"
    url: https://doc.rust-lang.org/cargo/reference/profiles.html
  - title: "CodeLLDB User's Manual"
    url: https://github.com/vadimcn/codelldb/blob/master/MANUAL.md
  - title: "VS Code: Debug code with Visual Studio Code"
    url: https://code.visualstudio.com/docs/debugtest/debugging
  - title: "VS Code: Rust in Visual Studio Code"
    url: https://code.visualstudio.com/docs/languages/rust
resources:
  - title: "Debugging with GDB"
    url: https://sourceware.org/gdb/current/onlinedocs/gdb.html/
    kind: reference
    note: "The whole GDB manual. The chapters on stopping and continuing, examining data and command files cover every command in this lesson, with the options this lesson leaves out."
  - title: "LLDB tutorial"
    url: https://lldb.llvm.org/use/tutorial.html
    kind: reference
    note: "How lldb's commands are built, noun then verb, and the short forms such as `b`, `v` and `bt` that lldb defines on top of them."
---

## A program to stop

A panic message names a line, and `RUST_BACKTRACE=1` adds the calls that led there. Neither one shows a variable. A debugger runs the program for you, stops it where you ask, and lets you read everything it holds at that moment: the arguments of every function on the stack, the locals, the fields of a struct behind a reference. Then it runs one more line, and you look again.

Linux has two debuggers that know Rust: gdb, from GNU, and lldb, from the LLVM project, which rustc is built on. The Rust compiler guide on how they came to know it: "GDB and LLDB, however, can be extended to support debugging a language. This is the path that Rust has chosen." Both are installed in the sandbox, and rustup puts a wrapper for each next to `cargo`: `rust-gdb` and `rust-lldb`.

The lesson debugs one program, `~/lab/stock`. It keeps a stock of rice and tea, reads four orders, and takes each one from the stock:

```console runnable
$ cat src/main.rs
use std::collections::HashMap;

#[derive(Debug, Clone)]
struct Order {
    id: u32,
    item: String,
    quantity: u32,
}

fn parse(line: &str) -> Option<Order> {
    let mut parts = line.split(',');
    let id = parts.next()?.trim().parse().ok()?;
    let item = parts.next()?.trim().to_string();
    let quantity = parts.next()?.trim().parse().ok()?;
    Some(Order { id, item, quantity })
}

fn take(stock: &mut HashMap<String, u32>, order: &Order) -> u32 {
    let left = stock.get_mut(&order.item).expect("unknown item");
    *left -= order.quantity;
    *left
}

fn main() {
    let mut stock = HashMap::from([("rice".to_string(), 10), ("tea".to_string(), 4)]);
    let lines = ["1, rice, 3", "2, tea, 1", "3, rice, 2", "4, tea, 5"];
    let orders: Vec<Order> = lines.iter().filter_map(|line| parse(line)).collect();
    let mut served = 0;
    for order in &orders {
        let left = take(&mut stock, order);
        served += 1;
        println!("order {}: {} {} left", order.id, left, order.item);
    }
    println!("served {served} orders");
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_an_order() {
        let order = parse("7, salt, 2").unwrap();
        assert_eq!(order.quantity, 2);
    }
}
$ cargo run
   Compiling stock v0.1.0 (/home/learner/lab/stock)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.19s
     Running `target/debug/stock`
order 1: 7 rice left
order 2: 3 tea left
order 3: 5 rice left

thread 'main' (41385) panicked at src/main.rs:20:5:
attempt to subtract with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ file target/debug/stock
target/debug/stock: ELF 64-bit LSB pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, interpreter /lib/ld-linux-aarch64.so.1, BuildID[sha1]=03ca788344c963bbbe84680298f8185e7dd13572, for GNU/Linux 3.7.0, with debug_info, not stripped
$ readelf -S -W target/debug/stock | grep -o '\.debug_[a-z_]*' | sort -u | tr '\n' ' '; echo
.debug_abbrev .debug_aranges .debug_frame .debug_gdb_scripts .debug_info .debug_line .debug_loc .debug_ranges .debug_str 
```

- `parse` splits a line such as `1, rice, 3` at the commas, trims each part and parses it. `?` on an `Option` returns `None` from `parse` at the first part that's missing or isn't a number.
- `take` finds the item in the stock with `get_mut`, which gives a `&mut u32` into the map, and subtracts the order from it. `*left -= order.quantity` writes through the reference, so the map changes.
- `main` puts 10 rice and 4 tea in the stock, and takes each order in turn. `for order in &orders` borrows each `Order` in the vector, so `order` is a `&Order`.
- `cargo run`: orders 1 to 3 go through. Order 4 wants 5 tea, and 3 are left. `*left -= order.quantity` would go below zero, and a dev build checks every subtraction, so the program panics at `src/main.rs:20:5`. The number after `'main'` is the thread's ID.
- `file`: `with debug_info, not stripped`. The binary carries debug info, the part a debugger needs, and its symbol table, the names of its functions.
- `readelf -S -W` lists the binary's sections, and `grep -o` keeps the names that start with `.debug_`. These sections hold DWARF. From the DWARF standard's site, as the compiler guide quotes it: "DWARF is a debugging file format used by many compilers and debuggers to support source level debugging."
  - `.debug_info` describes every function, variable and type: names, where each variable lives, the fields of `Order` and their offsets.
  - `.debug_line` maps each machine instruction to a file, a line and a column. That's how `break main.rs:29` finds an address, and how a stop shows a line.
  - `.debug_frame` tells the debugger how to find the caller of any function, which is what a backtrace walks.
  - `.debug_loc` and `.debug_ranges` say where a variable is at each point of the code, and which addresses belong to a function or a block. `.debug_aranges` is an index from addresses to the parts of `.debug_info`. `.debug_abbrev` and `.debug_str` hold the shapes and the strings that `.debug_info` refers to, so they aren't repeated.
  - `.debug_gdb_scripts` is a request to gdb: load Rust's pretty-printers for this binary. The next sections show what it changes.

The dev profile has `debug = true` in Cargo's defaults, which is full debug info. [[cargo-in-depth]] set profiles. The release profile has `debug = false`, and the end of this lesson shows what that leaves a debugger.

## What rust-gdb adds

`rust-gdb` runs gdb with Rust's Python scripts loaded:

```console runnable
$ rustup which rust-gdb
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/bin/rust-gdb
$ cat "$(rustup which rust-gdb)"
#!/bin/sh
# Exit if anything fails
set -e

# Prefer rustc in the same directory as this script
DIR="$(dirname "$0")"
if [ -x "$DIR/rustc" ]; then
  RUSTC="$DIR/rustc"
else
  RUSTC="rustc"
fi

# Find out where the pretty printer Python module is
RUSTC_SYSROOT="$("$RUSTC" --print=sysroot)"
GDB_PYTHON_MODULE_DIRECTORY="$RUSTC_SYSROOT/lib/rustlib/etc"
# Get the commit hash for path remapping
RUSTC_COMMIT_HASH="$("$RUSTC" -vV | sed -n 's/commit-hash: \([a-zA-Z0-9_]*\)/\1/p')"

# Set the environment variable `RUST_GDB` to overwrite the call to a
# different/specific command (defaults to `gdb`).
RUST_GDB="${RUST_GDB:-gdb}"

# Run GDB with the additional arguments that load the pretty printers
# Prepend base GDB flags ahead of any arguments passed by the user
set -- \
  --directory="$GDB_PYTHON_MODULE_DIRECTORY" \
  -iex "add-auto-load-safe-path $GDB_PYTHON_MODULE_DIRECTORY" \
  -iex "set substitute-path /rustc/$RUSTC_COMMIT_HASH $RUSTC_SYSROOT/lib/rustlib/src/rust" \
  "$@"

# Unstable (nightly-only) trim-paths feature, activated only if
#  - RUST_GDB_TRIM_PATHS=unstable is set
#  - and if the python file is present (only shipped on nightly)
GDB_TRIM_PATHS="$GDB_PYTHON_MODULE_DIRECTORY/gdb_trim_paths.py"
if [ "${RUST_GDB_TRIM_PATHS:-}" = "unstable" ] && [ -f "$GDB_TRIM_PATHS" ]; then
  set -- -x "$GDB_TRIM_PATHS" "$@"
fi

PYTHONPATH="$PYTHONPATH:$GDB_PYTHON_MODULE_DIRECTORY" exec ${RUST_GDB} "$@"
$ ls "$(rustc --print sysroot)/lib/rustlib/etc"
__pycache__
gdb_load_rust_pretty_printers.py
gdb_lookup.py
gdb_providers.py
lldb_lookup.py
lldb_providers.py
rust_types.py
```

- `rustup which rust-gdb`: the real script, in the toolchain's `bin`. The `rust-gdb` on your `PATH`, in `~/.cargo/bin`, is rustup's proxy, the same as `cargo` and `rustc`. It runs the script from the toolchain the project uses.
- `RUSTC_SYSROOT`: the toolchain's folder, from `rustc --print=sysroot`. `GDB_PYTHON_MODULE_DIRECTORY` is `lib/rustlib/etc` inside it.
- `RUSTC_COMMIT_HASH`: the commit the compiler was built from, from `rustc -vV`. The standard library was compiled with paths such as `/rustc/<hash>/library/core/src/...`. `set substitute-path` makes gdb look for those files in the toolchain's `lib/rustlib/src/rust` instead, which is where the `rust-src` component puts the standard library's source.
- `--directory` adds the Python folder to gdb's search path, and `add-auto-load-safe-path` lets gdb run the script that `.debug_gdb_scripts` asks for, from that folder only. gdb refuses scripts from folders that aren't on its safe list. `-iex` runs a command before the program is loaded, so these take effect in time.
- `RUST_GDB` picks the gdb to run, `gdb` by default.
- `PYTHONPATH` lets those scripts import each other, and `exec` replaces the shell with gdb, with every argument you gave `rust-gdb` after the ones the script added.
- `ls`: the scripts. `gdb_load_rust_pretty_printers.py` is the one gdb loads. `gdb_lookup.py` and `gdb_providers.py` turn a `Vec`, a `String`, a `HashMap` and the other standard types into readable values. `lldb_lookup.py` and `lldb_providers.py` are the same for lldb, and `rust_types.py` is what both share.

gdb itself understands Rust without them. From its manual: "GDB supports the Rust Programming Language. Type- and value-printing, and expression parsing, are reasonably complete." What the scripts add is how the standard library's types look.

## The first stop

A breakpoint at the `for` loop, before the first order is taken:

```console runnable
$ rust-gdb -q -batch -ex 'break main.rs:29' -ex run -ex 'info locals' -ex 'print orders' -ex 'print stock' -ex 'print lines[3]' -ex 'print orders.len' -ex 'ptype Order' target/debug/stock
Breakpoint 1 at 0x1090c: file src/main.rs, line 29.
[Thread debugging using libthread_db enabled]
Using host libthread_db library "/usr/lib/aarch64-linux-gnu/libthread_db.so.1".

Breakpoint 1, stock::main () at src/main.rs:29
29	    for order in &orders {
served = 0
orders = Vec(size=4) = {stock::Order {id: 1, item: "rice", quantity: 3}, stock::Order {id: 2, item: "tea", quantity: 1}, stock::Order {id: 3, item: "rice", quantity: 2}, stock::Order {id: 4, item: "tea", quantity: 5}}
lines = ["1, rice, 3", "2, tea, 1", "3, rice, 2", "4, tea, 5"]
stock = HashMap(size=2) = {["rice"] = 10, ["tea"] = 4}
$1 = Vec(size=4) = {stock::Order {id: 1, item: "rice", quantity: 3}, stock::Order {id: 2, item: "tea", quantity: 1}, stock::Order {id: 3, item: "rice", quantity: 2}, stock::Order {id: 4, item: "tea", quantity: 5}}
$2 = HashMap(size=2) = {["rice"] = 10, ["tea"] = 4}
$3 = "4, tea, 5"
$4 = 4
type = struct stock::Order {
  id: u32,
  item: alloc::string::String,
  quantity: u32,
}
```

- `-q` leaves out gdb's banner, and `-batch` runs the commands and exits. Each `-ex` is one command, run as if you'd typed it at gdb's `(gdb)` prompt. Without `-batch` and the `-ex`, `rust-gdb target/debug/stock` opens that prompt, and you type the same commands one at a time. `quit` leaves.
- `break main.rs:29` sets a breakpoint on line 29 of `main.rs`. The address after `Breakpoint 1 at` is the one `.debug_line` gave for that line, as an offset into the binary. The program isn't running yet.
- `run` starts the program. The two `Thread debugging` lines are gdb loading `libthread_db`, the C library's helper for reading a program's threads.
- `Breakpoint 1, stock::main () at src/main.rs:29`: the program stopped in `stock::main`, the function `main` of the crate `stock`, before running line 29. gdb prints that line. The stopped line is always the next one to run.
- `info locals`: every local variable in scope at line 29, the last one declared first. `served = 0` and `orders` already have their values. Line 29 hasn't run, so `order` isn't there yet.
- `orders = Vec(size=4) = {...}`: the pretty-printer's view of a `Vec`: its length, and each element as a Rust struct literal with its path, `stock::Order {id: 1, ...}`. `item: "rice"` is a `String`, shown as its text. `stock = HashMap(size=2)` lists each key and value, in the map's own order, which isn't the order they were put in.
- `print orders` shows the same value as `$1`. Each `print` saves its result in gdb's value history, `$1`, `$2` and on, and you can use those names in later commands: `print $2`.
- `print lines[3]`: gdb parses Rust expressions. Indexing an array works, and so does a field: `print orders.len` reads the field `len` of the `Vec` struct, the number of elements. It's a field, not the method `len()`: gdb can't call most methods, for a reason the section after next shows.
- `ptype Order` prints a type the way you'd declare it. `item` is `alloc::string::String`: `String` lives in the `alloc` crate, and `std` re-exports it.

## Without the pretty-printers

Plain `gdb` reads the same debug info, without Rust's scripts:

```console runnable
$ gdb -q -batch -ex 'break main.rs:29' -ex run -ex 'print orders' target/debug/stock | fold -w 100
warning: Missing auto-load script at offset 0 in section .debug_gdb_scripts
of file /home/learner/lab/stock/target/debug/stock.
Use `info auto-load python-scripts [REGEXP]' to list them.
Breakpoint 1 at 0x1090c: file src/main.rs, line 29.
[Thread debugging using libthread_db enabled]
Using host libthread_db library "/usr/lib/aarch64-linux-gnu/libthread_db.so.1".

Breakpoint 1, stock::main () at src/main.rs:29
29	    for order in &orders {
$1 = alloc::vec::Vec<stock::Order, alloc::alloc::Global> {buf: alloc::raw_vec::RawVec<stock::Order, 
alloc::alloc::Global> {inner: alloc::raw_vec::RawVecInner<alloc::alloc::Global> {ptr: core::ptr::uni
que::Unique<u8> {pointer: core::ptr::non_null::NonNull<u8> {pointer: 0xaaaadf385db0}, _marker: core:
:marker::PhantomData<u8>}, cap: core::num::niche_types::UsizeNoHighBit (4), alloc: alloc::alloc::Glo
bal}, _marker: core::marker::PhantomData<stock::Order>}, len: 4}
```

- The warning: the binary's `.debug_gdb_scripts` asks for a script, and gdb didn't find it. `rust-gdb` exists to answer that request.
- `print orders` still works, and gdb still knows every type and field. It prints what's really in memory: a `Vec` is a `RawVec` and a `len`, a `RawVec` is a `RawVecInner` with a pointer, `ptr`, and a capacity, `cap`, wrapped in `Unique`, `NonNull`, `PhantomData` and `UsizeNoHighBit`. `fold -w 100` cuts the one long line so it fits here.
- The elements aren't in it at all, only the pointer to them. The pretty-printer follows that pointer, reads `len` elements and prints them.
- These are the standard library's private fields, and they can change from one release to the next. The scripts ship with each toolchain for that reason, and always match the standard library you built with.

## A printer of your own

Rust's pretty-printers are a Python script that the toolchain ships and `rust-gdb` loads. A crate can ship one too, and have it travel inside the binary, with `#![debugger_visualizer(…)]` — the attribute is there "to embed a debugger visualizer file into the debug information". A second package, `~/lab/pretty`, keeps a date packed into a single `u32`, which is exactly the kind of type a debugger shows badly:

```console runnable
$ cat src/main.rs
#![debugger_visualizer(gdb_script_file = "printer.py")]

/// A date packed into one number: the year in the top sixteen bits, then the month, then the day.
#[derive(Clone, Copy)]
struct Date(u32);

impl Date {
    fn new(year: u16, month: u8, day: u8) -> Self {
        Date((year as u32) << 16 | (month as u32) << 8 | day as u32)
    }

    fn year(self) -> u16 {
        (self.0 >> 16) as u16
    }

    fn month(self) -> u8 {
        (self.0 >> 8) as u8
    }

    fn day(self) -> u8 {
        self.0 as u8
    }
}

fn main() {
    let due = Date::new(2026, 10, 16);
    let dates = vec![due, Date::new(2026, 12, 1)];
    println!("{}-{:02}-{:02}", due.year(), due.month(), due.day());
    println!("{} dates", dates.len());
}
$ cat src/printer.py
import gdb


class DatePrinter:
    "Print a Date as a year, a month and a day"

    def __init__(self, val):
        self.packed = int(val["__0"])

    def to_string(self):
        return "{:04}-{:02}-{:02}".format(
            self.packed >> 16, (self.packed >> 8) & 0xFF, self.packed & 0xFF
        )


def lookup(val):
    tag = val.type.tag
    if tag is None:
        return None
    if tag == "pretty::Date":
        return DatePrinter(val)
    return None


gdb.current_objfile().pretty_printers.append(lookup)
```

- `#![debugger_visualizer(gdb_script_file = "printer.py")]` is an inner attribute on the crate root; "The debugger_visualizer attribute may only be applied to a module or to the crate root." The other key is `natvis_file`, for Microsoft's debuggers: "This attribute only supports embedding Natvis files on -windows-msvc targets." The attribute may be written more than once, and "All specified visualizer files will be loaded."
- The path is where the file is, relative to the file the attribute is in: "These scripts are embedded using the gdb_script_file key, which is a path relative to the source file." Here that is `src/printer.py`, beside `src/main.rs`.
- `printer.py` is an ordinary gdb pretty-printer. A class whose `to_string` returns the text to show, and a lookup function that gdb calls with each value: it reads the type's name from `val.type.tag` and returns a printer for the one it knows. `val["__0"]` is the first field of a tuple struct, which is what gdb calls it. The last line registers the lookup for this binary alone, by appending it to `gdb.current_objfile()`.
- The script is not compiled or checked by rustc. A mistake in it shows up as a Python error in the debugger.

The script goes into the binary, in the same section as the request for Rust's own printers:

```console runnable
$ cargo build
   Compiling pretty v0.1.0 (/home/learner/lab/pretty)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
$ readelf -p .debug_gdb_scripts target/debug/pretty | head -12

String dump of section '.debug_gdb_scripts':
  [     1]  gdb_load_rust_pretty_printers.py
  [    23]  pretty-printer-pretty-0\n
            import gdb\n
            class DatePrinter:\n
                "Print a Date as a year, a month and a day"\n
                def __init__(self, val):\n
                    self.packed = int(val["__0"])\n
                def to_string(self):\n
                    return "{:04}-{:02}-{:02}".format(\n
                        self.packed >> 16, (self.packed >> 8) & 0xFF, self.packed & 0xFF\n
```

`readelf -p` dumps the strings in a section. The first entry is still the file name of the toolchain's script, the one the earlier section's warning was about; the second is a name, `pretty-printer-pretty-0`, followed by the whole of `printer.py`, line by line. Nothing has to ship beside the executable.

gdb will not run an embedded script it has not been told to trust: "Embedded pretty printers are not automatically loaded when debugging a binary under GDB."

```console runnable
$ gdb -q -batch -ex 'break main.rs:28' -ex run -ex 'print due' target/debug/pretty
warning: Missing auto-load script at offset 0 in section .debug_gdb_scripts
of file /home/learner/lab/pretty/target/debug/pretty.
Use `info auto-load python-scripts [REGEXP]' to list them.
warning: File "/home/learner/lab/pretty/target/debug/pretty" auto-loading has been declined by your `auto-load safe-path' set to "$debugdir:$datadir/auto-load".
To enable execution of this file add
	add-auto-load-safe-path /home/learner/lab/pretty/target/debug/pretty
line to your configuration file "/home/learner/.gdbinit".
To completely disable this security protection add
	set auto-load safe-path /
line to your configuration file "/home/learner/.gdbinit".
For more information about this security protection see the
"Auto-loading safe path" section in the GDB manual.  E.g., run from the shell:
	info "(gdb)Auto-loading safe path"
Breakpoint 1 at 0x8ee8: file src/main.rs, line 28.
[Thread debugging using libthread_db enabled]
Using host libthread_db library "/usr/lib/aarch64-linux-gnu/libthread_db.so.1".

Breakpoint 1, pretty::main () at src/main.rs:28
28	    println!("{}-{:02}-{:02}", due.year(), due.month(), due.day());
$1 = pretty::Date (132778512)
```

The second warning is the one that matters: auto-loading was declined because the file is not on gdb's safe path, and gdb prints both of the lines that would change that. `print due` falls back to the raw value, `pretty::Date (132778512)`, which is the year, the month and the day shifted into one number.

`-iex` runs a command before the binary is loaded, which is when the decision is made:

```console runnable
$ gdb -q -batch -iex 'add-auto-load-safe-path /home/learner/lab/pretty/target/debug/pretty' -ex 'break main.rs:28' -ex run -ex 'print due' -ex 'print due.0' -ex 'info pretty-printer' target/debug/pretty
warning: Missing auto-load script at offset 0 in section .debug_gdb_scripts
of file /home/learner/lab/pretty/target/debug/pretty.
Use `info auto-load python-scripts [REGEXP]' to list them.
Breakpoint 1 at 0x8ee8: file src/main.rs, line 28.
[Thread debugging using libthread_db enabled]
Using host libthread_db library "/usr/lib/aarch64-linux-gnu/libthread_db.so.1".

Breakpoint 1, pretty::main () at src/main.rs:28
28	    println!("{}-{:02}-{:02}", due.year(), due.month(), due.day());
$1 = 2026-10-16
$2 = 132778512
objfile /home/learner/lab/pretty/target/debug/pretty pretty-printers:
  lookup
```

- `$1 = 2026-10-16` is `to_string` from `printer.py`, and `print due.0` still reaches the number underneath, so the printer changes the display and nothing else.
- `info pretty-printer` lists what is registered for the binary: `lookup`, the function the script appended.
- The first warning stays, because plain gdb still has no copy of the toolchain's own script. `add-auto-load-safe-path` in a file named gdbinit under `$HOME/.config/gdb` makes the setting permanent, so the flag is not needed on every run.

Under `rust-gdb` both sets of printers are loaded at once, and they compose:

```console runnable
$ rust-gdb -q -batch -iex 'add-auto-load-safe-path /home/learner/lab/pretty/target/debug/pretty' -ex 'break main.rs:28' -ex run -ex 'print due' -ex 'print dates' target/debug/pretty
Breakpoint 1 at 0x8ee8: file src/main.rs, line 28.
[Thread debugging using libthread_db enabled]
Using host libthread_db library "/usr/lib/aarch64-linux-gnu/libthread_db.so.1".

Breakpoint 1, pretty::main () at src/main.rs:28
28	    println!("{}-{:02}-{:02}", due.year(), due.month(), due.day());
$1 = 2026-10-16
$2 = Vec(size=2) = {2026-10-16, 2026-12-01}
```

`Vec(size=2)` comes from the toolchain's script, and each element inside it from ours.

## Stepping through a call

A breakpoint on the call to `take`, then into it:

```console runnable
$ rust-gdb -q -batch -ex 'break main.rs:30' -ex run -ex step -ex 'info args' -ex 'print order' -ex 'print *order' -ex 'print order.quantity' -ex 'print *stock' -ex next -ex next -ex 'print *left' -ex finish -ex next -ex next -ex 'print left' target/debug/stock
Breakpoint 1 at 0x10988: file src/main.rs, line 30.
[Thread debugging using libthread_db enabled]
Using host libthread_db library "/usr/lib/aarch64-linux-gnu/libthread_db.so.1".

Breakpoint 1, stock::main () at src/main.rs:30
30	        let left = take(&mut stock, order);
stock::take (stock=0xffffc0fcf0e0, order=0xaaab175c4db0) at src/main.rs:19
19	    let left = stock.get_mut(&order.item).expect("unknown item");
stock = 0xffffc0fcf0e0
order = 0xaaab175c4db0
$1 = (*mut stock::Order) 0xaaab175c4db0
$2 = stock::Order {id: 1, item: "rice", quantity: 3}
$3 = 3
$4 = HashMap(size=2) = {["tea"] = 4, ["rice"] = 10}
20	    *left -= order.quantity;
21	    *left
$5 = 7
0x0000aaaadd9e0990 in stock::main () at src/main.rs:30
30	        let left = take(&mut stock, order);
Value returned is $6 = 7
30	        let left = take(&mut stock, order);
31	        served += 1;
$7 = 7
```

- `step` runs to the next line, entering any function called on the way. It entered `take`. gdb prints the new frame: the function, its arguments and the line, 19.
- `stock=0x...`, `order=0x...`: in the frame line, gdb shows references as addresses. `stock` is on the stack, near the top of memory. `order` points into the `Vec`'s buffer on the heap.
- `info args` lists the arguments, the same way.
- `print order`: `(*mut stock::Order)` and the address. gdb has no `&` type of its own, and shows `&Order` as a raw pointer. `print *order` follows it: `stock::Order {id: 1, item: "rice", quantity: 3}`.
- `print order.quantity`: a field through the reference, without the `*`. gdb follows the pointer for a field, as Rust's `.` does.
- `print *stock`: the map behind `&mut HashMap`. It's still rice 10 and tea 4. `take` hasn't run a line yet.
- `next` runs one line without stepping into the functions it calls. Line 19 called `get_mut` and `expect`, and `next` ran both, so gdb stops at line 20, then line 21.
- `print *left`: 7. Line 20 subtracted 3 from rice, through `left`.
- `finish` runs until `take` returns, and stops in the caller. Typed at the prompt, it first prints `Run till exit from` and the frame it leaves. Commands from `-ex` leave that out. `in stock::main ()` with an address before it means the stop is in the middle of a line, right after the call. `Value returned is $6 = 7` is `take`'s return value, saved as `$6`.
- `next`, twice: line 30 isn't done. The line table has more than one entry for it, and the first `next` stops at the next one, still on line 30. The second one stops at line 31. `left` comes into scope there: a `print left` before it says `No symbol 'left' in current context`.
- `print left`: `main`'s `left`, now 7. The name is the same as the one in `take`, and gdb looks it up in the frame you're in.

The commands so far, with the short forms gdb accepts:

| Command | Short | Does |
| --- | --- | --- |
| `break LOCATION` | `b` | Stop at a line (`main.rs:29`) or a function (`stock::take`) |
| `run` | `r` | Start the program, with any arguments after it |
| `next` | `n` | Run one line, calls and all |
| `step` | `s` | Run one line, stopping in the first function it calls |
| `finish` | `fin` | Run until this function returns, and print what it returns |
| `continue` | `c` | Run until the next stop |
| `print EXPR` | `p` | Print a value |
| `info locals`, `info args` | `i lo`, `i ar` | Every local, or every argument, of the selected frame |
| `backtrace` | `bt` | The functions on the stack, newest first |
| `frame N`, `up`, `down` | `f` | Select a frame, so `print` and `info locals` look there |

A function breakpoint takes the function's path, from the crate: `break stock::take`. gdb's manual on why: "Linespecs (see Location Specifications) are never relative to the current crate." `break take` says `Function "take" not defined.`, because gdb reads it as a path from no crate at all.

Methods are where gdb's Rust stops. Its manual lists what's missing: "GDB does not implement type inference for generics." `Vec::len` is generic, and gdb can only call a copy of it that was compiled into the program as a function of its own. This program has none, so `print orders.len()` says `Could not find function named 'alloc::vec::Vec<stock::Order, alloc::alloc::Global>::len'`. Fields are always there.

## Which lines a macro gets

Stepping lands on a line because `.debug_line` maps the instruction to it. For code that came out of a macro there are two lines it could be given: the line in the macro's definition that wrote it, or the line that called the macro. `#[collapse_debuginfo]` chooses, and "The collapse_debuginfo attribute may only be applied to a macro_rules definition." A third package, `~/lab/collapse`, has the same macro three times:

```console runnable
$ cat -n src/main.rs
     1	//! Three macros that expand to the same code, and differ only in what the debugger is told.
     2	
     3	/// Not collapsed: the debugger hears about the lines of this definition.
     4	#[collapse_debuginfo(no)]
     5	macro_rules! loud {
     6	    ($s:expr) => {{
     7	        let upper = $s.to_uppercase();
     8	        let n = upper.len();
     9	        println!("{upper} has {n} letters");
    10	    }};
    11	}
    12	
    13	/// Collapsed: the debugger hears about the call site instead.
    14	#[collapse_debuginfo(yes)]
    15	macro_rules! quiet {
    16	    ($s:expr) => {{
    17	        let upper = $s.to_uppercase();
    18	        let n = upper.len();
    19	        println!("{upper} has {n} letters");
    20	    }};
    21	}
    22	
    23	/// No attribute, so the default applies.
    24	macro_rules! plain {
    25	    ($s:expr) => {{
    26	        let upper = $s.to_uppercase();
    27	        let n = upper.len();
    28	        println!("{upper} has {n} letters");
    29	    }};
    30	}
    31	
    32	fn main() {
    33	    let word = "stock";
    34	    loud!(word);
    35	    quiet!(word);
    36	    plain!(word);
    37	}
```

`loud` is told not to collapse, `quiet` is told to collapse, and `plain` says nothing, so it gets the default. What each choice did is in the line table of the built binary. `objdump --dwarf=decodedline` prints one row per address range, with the file and line it belongs to; counting the rows per line says which lines have code:

```console runnable
$ cargo build
   Compiling collapse v0.1.0 (/home/learner/lab/collapse)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
$ objdump --dwarf=decodedline target/debug/collapse | grep -E '^main.rs' | awk '{print $2}' | grep -E '^[0-9]+$' | sort -n | uniq -c
      6 0
      1 7
      2 8
      4 9
      2 10
      1 26
      2 27
      4 28
      2 29
      3 32
      1 33
      9 35
      1 37
```

- Lines 7, 8, 9 and 10 are `loud`'s definition, and they have code: not collapsing means the expansion keeps the definition's lines. Line 34, which calls `loud`, has none.
- Line 35 is the call to `quiet`, and it has nine rows — the whole expansion, gathered onto the one line. Lines 17 to 19, the definition, have none.
- Lines 26 to 29 are `plain`'s definition, and they have code, like `loud`'s. The default is not to collapse for a caller in the same crate: "Code locations in debuginfo are collapsed only if the macro comes from a different crate." Only the built-in macros differ — "For built-in macros the default is yes." — which is why `println!` never steps you into the formatting machinery.
- Line 0 is DWARF's way of saying the instruction belongs to no source line.

`info line` asks gdb the same question one line at a time:

```console runnable
$ gdb -q -batch -ex 'info line main.rs:34' -ex 'info line main.rs:7' -ex 'info line main.rs:35' -ex 'info line main.rs:17' -ex 'info line main.rs:36' -ex 'info line main.rs:26' target/debug/collapse
warning: Missing auto-load script at offset 0 in section .debug_gdb_scripts
of file /home/learner/lab/collapse/target/debug/collapse.
Use `info auto-load python-scripts [REGEXP]' to list them.
Line 34 of "src/main.rs" is at address 0x89a4 <_RNvCsddMEEIyS0LU_8collapse4main+232> but contains no code.
Line 7 of "src/main.rs" starts at address 0x88f0 <_RNvCsddMEEIyS0LU_8collapse4main+52> and ends at 0x88f8 <_RNvCsddMEEIyS0LU_8collapse4main+60>.
Line 35 of "src/main.rs" starts at address 0x89a4 <_RNvCsddMEEIyS0LU_8collapse4main+232> and ends at 0x8a68 <_RNvCsddMEEIyS0LU_8collapse4main+428>.
Line 17 of "src/main.rs" is at address 0x8a68 <_RNvCsddMEEIyS0LU_8collapse4main+428> but contains no code.
Line 36 of "src/main.rs" is at address 0x8b24 <_RNvCsddMEEIyS0LU_8collapse4main+616> but contains no code.
Line 26 of "src/main.rs" starts at address 0x8a68 <_RNvCsddMEEIyS0LU_8collapse4main+428> and ends at 0x8a80 <_RNvCsddMEEIyS0LU_8collapse4main+452>.
```

A line with no code of its own is reported as being at the address where the next code starts. The pairs line up: the call to `loud` at line 34 has nothing and its body at line 7 does; the call to `quiet` at 35 covers a long range and its body at 17 has nothing; the call to `plain` at 36 has nothing and its body at 26 does.

That decides where a breakpoint can go, and what a stop says:

```console runnable
$ rust-gdb -q -batch -ex 'break main.rs:34' -ex 'break main.rs:8' -ex run -ex bt -ex 'print upper' target/debug/collapse
Breakpoint 1 at 0x89a4: file src/main.rs, line 35.
Breakpoint 2 at 0x88f8: file src/main.rs, line 8.
[Thread debugging using libthread_db enabled]
Using host libthread_db library "/usr/lib/aarch64-linux-gnu/libthread_db.so.1".

Breakpoint 2, collapse::main () at src/main.rs:8
8	        let n = upper.len();
#0  collapse::main () at src/main.rs:8
$1 = "STOCK"
```

- `break main.rs:34` could not stay on line 34, so gdb moved it to the next line with code, which is 35 — the call to `quiet`. A breakpoint on a call to an uncollapsed macro is not where you would expect it.
- `break main.rs:8` works, and the program stops inside the body of `loud`, with `upper` in scope and holding `STOCK`. The backtrace calls the frame `collapse::main`, because the code is in `main`: only the line it is attributed to came from the macro.
- Collapsing trades that away. The debugger steps over a call to `quiet` as though it were a function call, which is the point of the attribute for a macro whose insides a caller should never have to read.

The choice can be overridden for a whole build: "rustc has a -C collapse-macro-debuginfo CLI option to override both the default behavior and the values of any #[collapse_debuginfo] attributes."

```console runnable
$ RUSTFLAGS='-Ccollapse-macro-debuginfo=yes' cargo build 2>&1 | tail -2
   Compiling collapse v0.1.0 (/home/learner/lab/collapse)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
$ objdump --dwarf=decodedline target/debug/collapse | grep -E '^main.rs' | awk '{print $2}' | grep -E '^[0-9]+$' | sort -n | uniq -c
      6 0
      3 32
      1 33
      9 34
      9 35
      9 36
      1 37
```

Every macro collapsed: lines 34, 35 and 36 each hold their expansion, and the three definitions have no code at all.

## Conditions and watchpoints

Stopping at every call to `take` gets slow when there are thousands of them. A condition makes gdb stop only when it's true:

```console runnable
$ rust-gdb -q -batch -ex 'break stock::take if order.quantity > 2' -ex run -ex 'print order.id' -ex continue -ex 'print order.id' -ex 'info breakpoints' target/debug/stock
Breakpoint 1 at 0x10b04: file src/main.rs, line 19.
[Thread debugging using libthread_db enabled]
Using host libthread_db library "/usr/lib/aarch64-linux-gnu/libthread_db.so.1".

Breakpoint 1, stock::take (stock=0xffffc763b060, order=0xaaaade9aadb0) at src/main.rs:19
19	    let left = stock.get_mut(&order.item).expect("unknown item");
$1 = 1
order 1: 7 rice left
order 2: 3 tea left
order 3: 5 rice left

Breakpoint 1, stock::take (stock=0xffffc763b060, order=0xaaaade9aae10) at src/main.rs:19
19	    let left = stock.get_mut(&order.item).expect("unknown item");
$2 = 4
Num     Type           Disp Enb Address            What
1       breakpoint     keep y   0x0000aaaaacbc0b04 in stock::take at src/main.rs:19
	stop only if order.quantity > 2
	breakpoint already hit 2 times
```

- `break stock::take if order.quantity > 2`: the condition is a Rust expression, checked in `take`'s frame each time the breakpoint is reached. gdb set the breakpoint on line 19, the first line of `take`'s body. It skips the function's prologue, the instructions that set up its frame.
- The first stop: `order.id` is 1, which wants 3.
- `continue`: orders 2 and 3 want 1 and 2, so gdb lets them through without stopping. Their `order` lines are the program's own output. The next stop is order 4, which wants 5.
- `info breakpoints` lists each breakpoint: `Num`, the number to use with `delete` or `disable`; `Type`; `Disp`, what happens after a hit (`keep`, or `del` for a temporary one); `Enb`, whether it's enabled; the address and where it is. `stop only if` is the condition, and `breakpoint already hit 2 times` counts the stops. The two calls that didn't match aren't counted.

A watchpoint stops where a variable changes, instead of where a line runs:

```console runnable
$ rust-gdb -q -batch -ex 'tbreak main.rs:29' -ex run -ex 'watch served' -ex continue -ex continue -ex 'info watchpoints' target/debug/stock
Temporary breakpoint 1 at 0x1090c: file src/main.rs, line 29.
[Thread debugging using libthread_db enabled]
Using host libthread_db library "/usr/lib/aarch64-linux-gnu/libthread_db.so.1".

Temporary breakpoint 1, stock::main () at src/main.rs:29
29	    for order in &orders {
Hardware watchpoint 2: served

Hardware watchpoint 2: served

Old value = 0
New value = 1
stock::main () at src/main.rs:32
32	        println!("order {}: {} {} left", order.id, left, order.item);
order 1: 7 rice left

Hardware watchpoint 2: served

Old value = 1
New value = 2
stock::main () at src/main.rs:32
32	        println!("order {}: {} {} left", order.id, left, order.item);
Num     Type           Disp Enb Address            What
2       hw watchpoint  keep y                      served
	breakpoint already hit 2 times
```

- `tbreak` is a temporary breakpoint. `Temporary breakpoint 1` is deleted after its first stop, so it doesn't stop the loop again on each turn.
- `watch served` stops after any instruction writes to `served`, wherever it is in the code. `Hardware watchpoint 2`: the processor has a few debug registers that watch addresses, and gdb uses one, so the program runs at full speed.
- Each stop prints the old and the new value, and the line that comes next. `served += 1` is line 31, and the stop is at line 32, after the write.
- `info watchpoints`: the one watchpoint, `hw watchpoint`, hit twice.
- A watchpoint on a local lasts as long as its frame: when the function returns, gdb deletes it. `served` is `main`'s, so it lives as long as the program.

## Command files

A session you'll run again goes in a file. `-x FILE` runs a file of gdb commands, one per line, as `-ex` did:

```console runnable
$ cat big.gdb
break stock::take if order.quantity > 2
commands
  silent
  printf "order %u wants %u\n", order.id, order.quantity
  continue
end
run
$ rust-gdb -q -batch -x big.gdb target/debug/stock
Breakpoint 1 at 0x10b04: file src/main.rs, line 19.
[Thread debugging using libthread_db enabled]
Using host libthread_db library "/usr/lib/aarch64-linux-gnu/libthread_db.so.1".
order 1 wants 3
order 1: 7 rice left
order 2: 3 tea left
order 3: 5 rice left
order 4 wants 5

thread 'main' (41615) panicked at src/main.rs:20:5:
attempt to subtract with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
[Inferior 1 (process 41615) exited with code 0145]
```

- `break stock::take if order.quantity > 2`, as before.
- `commands` starts a list of commands for the last breakpoint, and `end` ends it. gdb runs them at each stop.
- `silent` leaves out the stop's usual lines, the breakpoint and the source line. `printf` prints a line of its own, with C's format: `%u` for an unsigned number. `continue` goes on at once, so the breakpoint logs and never waits.
- The output: two lines from gdb, `order 1 wants 3` and `order 4 wants 5`, among the program's own. It's a log the program didn't have to print.
- `[Inferior 1 (process ...) exited with code 0145]`: gdb calls the program it runs the inferior. gdb prints the exit code in octal: `0145` is 101, the code a Rust program exits with after a panic in `main`'s thread.

## Stopping at a panic

The panic in `take` printed its message and ended the program. To see the values that caused it, the program has to stop before it unwinds. `core::panicking::panic_fmt` is the function the standard library calls to start a panic with a message: an arithmetic overflow, as here, and `panic!`, `unwrap` and `expect` on `None` or `Err`, and an index out of bounds, all reach it. A breakpoint there stops every one:

```console runnable
$ rust-gdb -q -batch -ex 'break core::panicking::panic_fmt' -ex run -ex bt -ex 'frame function stock::take' -ex 'info locals' -ex 'print *order' -ex 'print *left' target/debug/stock
Breakpoint 1 at 0x93fc: file library/core/src/panicking.rs, line 80.
[Thread debugging using libthread_db enabled]
Using host libthread_db library "/usr/lib/aarch64-linux-gnu/libthread_db.so.1".
order 1: 7 rice left
order 2: 3 tea left
order 3: 5 rice left

Breakpoint 1, core::panicking::panic_fmt () at library/core/src/panicking.rs:80
80	    unsafe { panic_impl(&pi) }
#0  core::panicking::panic_fmt () at library/core/src/panicking.rs:80
#1  0x0000aaaad40a9534 in core::panicking::panic_const::panic_const_sub_overflow () at library/core/src/panicking.rs:175
#2  0x0000aaaad40b0b78 in stock::take (stock=0xfffffa27ae00, order=0xaaaaf9e8fe10) at src/main.rs:20
#3  0x0000aaaad40b0990 in stock::main () at src/main.rs:30
#2  0x0000aaaad40b0b78 in stock::take (stock=0xfffffa27ae00, order=0xaaaaf9e8fe10) at src/main.rs:20
20	    *left -= order.quantity;
left = 0xaaaaf9e8faf8
$1 = stock::Order {id: 4, item: "tea", quantity: 5}
$2 = 3
```

- The stop is in `panic_fmt`, in `library/core/src/panicking.rs`, a file of the standard library. The message isn't printed yet: the program's last output is order 3.
- `bt` prints the backtrace, the newest frame first, `#0`. Each line is a frame: its number, the address it will return to, the function, its arguments and the line.
  - `#1 panic_const_sub_overflow`: the function the compiler calls when a checked subtraction overflows. Its only job is to call `panic_fmt` with the message `attempt to subtract with overflow`.
  - `#2 stock::take (...) at src/main.rs:20`: the line that overflowed, `*left -= order.quantity`.
  - `#3 stock::main () at src/main.rs:30`: the call to `take`. gdb stops the backtrace at `main` and leaves out the standard library's frames that called it.
- `frame function stock::take` selects the frame of `take`. gdb prints its line again. From here on, `print` and `info locals` look in that frame. `frame 2`, or `up` twice, would do the same.
- `info locals`: `left`, the `&mut u32` into the map, an address.
- `print *order`: order 4, 5 tea. `print *left`: 3, the tea that's left. 3 - 5 is the subtraction that overflowed, and the values that the panic message didn't show.

Not every panic in a program is a bug to find this way: [[error-handling]] covered when to panic and when to return an error. But when one is a bug, this breakpoint is the fastest way to it.

## Release builds

The release profile builds without debug info:

```console runnable
$ cargo build --release 2>&1 | tail -n 1; file target/release/stock
    Finished `release` profile [optimized] target(s) in 0.16s
target/release/stock: ELF 64-bit LSB pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, interpreter /lib/ld-linux-aarch64.so.1, BuildID[sha1]=3008d575e054973bed3c9fe5d3c26e09d6935765, for GNU/Linux 3.7.0, not stripped
$ rust-gdb -q -batch -ex 'break main.rs:30' target/release/stock
No symbol table is loaded.  Use the "file" command.
Make breakpoint pending on future shared library load? (y or [n]) [answered N; input not from terminal]
$ CARGO_PROFILE_RELEASE_DEBUG=true cargo build --release 2>&1 | tail -n 1; rust-gdb -q -batch -ex 'break stock::take' -ex 'break main.rs:31' -ex run -ex 'info locals' target/release/stock
    Finished `release` profile [optimized + debuginfo] target(s) in 0.17s
Breakpoint 1 at 0x9b64: file /rust/deps/hashbrown-0.17.1/src/map.rs, line 241.
Breakpoint 2 at 0x9c10: file src/main.rs, line 31.
[Thread debugging using libthread_db enabled]
Using host libthread_db library "/usr/lib/aarch64-linux-gnu/libthread_db.so.1".

Breakpoint 1, stock::take (stock=<optimized out>, order=<optimized out>) at src/main.rs:19
19	    let left = stock.get_mut(&order.item).expect("unknown item");
No locals.
```

- `[optimized]`, without `+ debuginfo`. `file` says `not stripped`, without `with debug_info`: the binary has the names of its functions, and nothing else.
- `break main.rs:30`: `No symbol table is loaded.` gdb has no line table to look `main.rs:30` up in. It offers to make the breakpoint pending, in case a library loaded later has that line. `-batch` answers `N`.
- `CARGO_PROFILE_RELEASE_DEBUG=true` sets `debug = true` in the release profile for this one build, as `[profile.release] debug = true` in `Cargo.toml` would. The line says `[optimized + debuginfo]`.
- `break stock::take` lands in `hashbrown`'s `map.rs`, the hash map's code: the optimizer inlined the hash map's `get_mut` into `take`, so the first instruction after `take`'s setup is hash map code. `/rust/deps/hashbrown-0.17.1` is the path the standard library was built with. The stop still names the frame `stock::take`, at line 19.
- The stop shows `stock=<optimized out>, order=<optimized out>`, and `info locals` says `No locals.` The optimizer kept those values in registers only as long as it needed them, or got rid of them.

Debug in a dev build. When an optimized build is the only one that fails, `debug = "line-tables-only"` is Cargo's middle setting, in Cargo's words: "Generates the minimal amount of debug info for backtraces with filename/line number info, but not anything else, i.e. no variable or function parameter info."

## The same with rust-lldb

lldb's commands have longer names, and most have the same short forms as gdb's. The same first stop:

```console runnable
$ rust-lldb -b -o 'b main.rs:29' -o run -o 'v orders stock served' -o 'v orders[3]' target/debug/stock
(lldb) command script import "/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/etc/lldb_lookup.py"
(lldb) target create "target/debug/stock"
Current executable set to '/home/learner/lab/stock/target/debug/stock' (aarch64).
(lldb) b main.rs:29
Breakpoint 1: 2 locations.
(lldb) run
Process 41744 launched: '/home/learner/lab/stock/target/debug/stock' (aarch64)
Process 41744 stopped
* thread #1, name = 'stock', stop reason = breakpoint 1.1
    frame #0: 0x0000aaaad74c090c stock`stock::main at main.rs:29:18
   26  	    let lines = ["1, rice, 3", "2, tea, 1", "3, rice, 2", "4, tea, 5"];
   27  	    let orders: Vec<Order> = lines.iter().filter_map(|line| parse(line)).collect();
   28  	    let mut served = 0;
-> 29  	    for order in &orders {
    	                 ^
   30  	        let left = take(&mut stock, order);
   31  	        served += 1;
   32  	        println!("order {}: {} {} left", order.id, left, order.item);
(lldb) v orders stock served
(alloc::vec::Vec<stock::Order, alloc::alloc::Global>) orders = size=4 {
  [0] = {id:1, item:"rice", quantity:3}
  [1] = {id:2, item:"tea", quantity:1}
  [2] = {id:3, item:"rice", quantity:2}
  [3] = {id:4, item:"tea", quantity:5}
}
(std::collections::hash::map::HashMap<alloc::string::String, unsigned int, std::hash::random::RandomState, alloc::alloc::Global>) stock = size=2 {
  [0] = ("rice", 10)
  [1] = ("tea", 4)
}
(int) served = 0
(lldb) v orders[3]
(stock::Order) orders[3] = {id:4, item:"tea", quantity:5}
```

- `rust-lldb` is the same kind of wrapper as `rust-gdb`. `-b` is batch mode, and each `-o` is one command. The first line of the output is the wrapper's: `command script import` loads `lldb_lookup.py`, Rust's formatters for lldb.
- `target create` loads the program. `b main.rs:29` sets a breakpoint, and `Breakpoint 1: 2 locations.` means line 29 has code in two places: setting up the loop, and getting each next element. gdb picked one of them. lldb set one at each, and stops at both before the first order.
- The stop: thread `#1`, named `stock`, stopped by `breakpoint 1.1`, the first location of breakpoint 1. `stock`stock::main` is the binary, a backtick, then the function. `main.rs:29:18`: lldb gives the column too, and the `^` under the source points at it, `&orders`.
- `v` is short for `frame variable`, and it takes names. The type comes first, in parentheses, with every generic parameter, such as the hash map's `RandomState`. lldb names types in C's words: `served`, an `i32`, is an `(int)`, and a `u32` is an `unsigned int`.
- `v orders[3]`: one element, with the formatter's `{id:4, item:"tea", quantity:5}`.

A conditional breakpoint, steps, and the return value:

```console runnable
$ rust-lldb -b -o "breakpoint set -n stock::take -c 'order->quantity > 2'" -o run -o 'v *order' -o next -o next -o 'v *left' -o finish -o 'bt 2' target/debug/stock
(lldb) command script import "/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/etc/lldb_lookup.py"
(lldb) target create "target/debug/stock"
Current executable set to '/home/learner/lab/stock/target/debug/stock' (aarch64).
(lldb) breakpoint set -n stock::take -c 'order->quantity > 2'
Breakpoint 1: where = stock`stock::take + 32 at main.rs:19:22, address = 0x0000000000010b04
(lldb) run
Process 41777 launched: '/home/learner/lab/stock/target/debug/stock' (aarch64)
Process 41777 stopped
* thread #1, name = 'stock', stop reason = breakpoint 1.1
    frame #0: 0x0000aaaae5cf0b04 stock`stock::take(stock=size=2, order={id:1, item:"rice", quantity:3}) at main.rs:19:22
   16  	}
   17  	
   18  	fn take(stock: &mut HashMap<String, u32>, order: &Order) -> u32 {
-> 19  	    let left = stock.get_mut(&order.item).expect("unknown item");
    	                     ^
   20  	    *left -= order.quantity;
   21  	    *left
   22  	}
(lldb) v *order
(stock::Order) *order = {id:1, item:"rice", quantity:3}
(lldb) next
Process 41777 stopped
* thread #1, name = 'stock', stop reason = step over
    frame #0: 0x0000aaaae5cf0b34 stock`stock::take(stock=size=2, order={id:1, item:"rice", quantity:3}) at main.rs:20:14
   17  	
   18  	fn take(stock: &mut HashMap<String, u32>, order: &Order) -> u32 {
   19  	    let left = stock.get_mut(&order.item).expect("unknown item");
-> 20  	    *left -= order.quantity;
    	             ^
   21  	    *left
   22  	}
   23
(lldb) next
Process 41777 stopped
* thread #1, name = 'stock', stop reason = step over
    frame #0: 0x0000aaaae5cf0b5c stock`stock::take(stock=size=2, order={id:1, item:"rice", quantity:3}) at main.rs:21:5
   18  	fn take(stock: &mut HashMap<String, u32>, order: &Order) -> u32 {
   19  	    let left = stock.get_mut(&order.item).expect("unknown item");
   20  	    *left -= order.quantity;
-> 21  	    *left
    	    ^
   22  	}
   23  	
   24  	fn main() {
(lldb) v *left
(unsigned int) *left = 7
(lldb) finish
Process 41777 stopped
* thread #1, name = 'stock', stop reason = step out
Return value: (unsigned int) $0 = 7

    frame #0: 0x0000aaaae5cf0990 stock`stock::main at main.rs:30:20
   27  	    let orders: Vec<Order> = lines.iter().filter_map(|line| parse(line)).collect();
   28  	    let mut served = 0;
   29  	    for order in &orders {
-> 30  	        let left = take(&mut stock, order);
    	                   ^
   31  	        served += 1;
   32  	        println!("order {}: {} {} left", order.id, left, order.item);
   33  	    }
(lldb) bt 2
* thread #1, name = 'stock', stop reason = step out
Return value: (unsigned int) $0 = 7

  * frame #0: 0x0000aaaae5cf0990 stock`stock::main at main.rs:30:20
    frame #1: 0x0000aaaae5cec014 stock`<fn() as core::ops::function::FnOnce<()>>::call_once((null)={}, (null)=<unavailable>) at function.rs:250:5
```

- `breakpoint set -n stock::take -c 'order->quantity > 2'`: `-n` is the function's name, and `-c` the condition. `->` reaches the field through the pointer, as in C. `where = stock`stock::take + 32`: 32 bytes into the function, after its prologue.
- The stop prints the arguments with the formatters: `stock=size=2`, `order={id:1, item:"rice", quantity:3}`.
- `next` steps over a line, `stop reason = step over`, as gdb's `next` does.
- `finish` steps out of `take`: `Return value: (unsigned int) $0 = 7`.
- `bt 2` shows two frames. lldb doesn't stop the backtrace at `main`: frame `#1` is the standard library's code that called it, `<fn() as FnOnce<()>>::call_once`. A plain `bt` goes all the way up, through the standard library's startup code.

lldb's own map of gdb's commands to its own:

| gdb | lldb | From lldb's map |
| --- | --- | --- |
| `step` | `thread step-in`, `step`, `s` | "Do a source level single step in the currently selected thread" |
| `next` | `thread step-over`, `next`, `n` | "Do a source level single step over in the currently selected thread" |
| `finish` | `thread step-out`, `finish` | Run until the current function returns |
| `info args`, `info locals` | `frame variable`, `v` | "Show the arguments and local variables for the current frame" |
| `bt` | `thread backtrace`, `bt` | "Show the stack backtrace for the current thread" |
| `frame 2`, `up` | `frame select 2`, `up` | Select a frame |
| `watch served` | `watchpoint set variable served` | Stop when it changes |

The compiler guide on lldb's Rust expressions: "It implements slightly less of the Rust language than GDB." It adds: "GDB generally works better on Linux." lldb is the debugger on macOS, and the one under VS Code's CodeLLDB.

## Debugging a test

A failing test is a program too. `cargo test` builds it, and prints where:

```console runnable
$ cargo test --no-run
   Compiling stock v0.1.0 (/home/learner/lab/stock)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.12s
  Executable unittests src/main.rs (target/debug/deps/stock-58b987daf7383486)
$ t=$(cargo test --no-run 2>&1 | grep -o 'target/debug/deps/stock-[0-9a-f]*'); rust-gdb -q -batch -ex 'break stock::parse' -ex run -ex 'info args' -ex 'bt 3' -ex 'info threads' --args $t parses_an_order
Breakpoint 1 at 0x161d8: file src/main.rs, line 11.
[Thread debugging using libthread_db enabled]
Using host libthread_db library "/usr/lib/aarch64-linux-gnu/libthread_db.so.1".

running 1 test
[New Thread 0xffffb9ecf100 (LWP 41866)]
[Switching to Thread 0xffffb9ecf100 (LWP 41866)]

Thread 2 "tests::parses_a" hit Breakpoint 1, stock::parse (line="7, salt, 2") at src/main.rs:11
11	    let mut parts = line.split(',');
line = "7, salt, 2"
#0  stock::parse (line="7, salt, 2") at src/main.rs:11
#1  0x0000aaaaca715e24 in stock::tests::parses_an_order () at src/main.rs:43
#2  0x0000aaaaca714504 in stock::tests::parses_an_order::{closure#0} () at src/main.rs:42
  Id   Target Id                                           Frame 
  1    Thread 0xffffba10f020 (LWP 41864) "stock-58b987daf" syscall () at ../sysdeps/unix/sysv/linux/aarch64/syscall.S:38
* 2    Thread 0xffffb9ecf100 (LWP 41866) "tests::parses_a" stock::parse (line="7, salt, 2") at src/main.rs:11
```

- `cargo test --no-run` builds the test binary and doesn't run it. The `Executable unittests src/main.rs` line has its path: the tests of `main.rs`, in `target/debug/deps`, named `stock-` and a hash.
- `t=$(...)` keeps that path. `--args` tells gdb that the rest of the line is the program and its arguments. `parses_an_order` is the test harness's filter, so only that test runs.
- `running 1 test` is the harness. `[New Thread ...]`: the harness runs each test on a thread of its own, and gdb switches to it at the stop.
- `Thread 2 "tests::parses_a" hit Breakpoint 1`: the thread is named after the test, cut to 15 characters, the most Linux keeps for a thread's name. `stock::parse (line="7, salt, 2")`: a `&str` argument, shown as its text.
- `bt 3`: `parse`, called by the test at line 43, called by `{closure#0}`, the closure the harness wraps each test in.
- `info threads`: the main thread, waiting in a `syscall` for the test to finish, and thread 2, the current one, marked `*`.

## In VS Code, with CodeLLDB

The sandbox's VS Code has two extensions for this: rust-analyzer, and CodeLLDB, which is lldb inside the editor. The VS Code docs on rust-analyzer: "The rust-analyzer extension has basic debugging support via the Rust Analyzer: Debug command available in the Command Palette". CodeLLDB loads the same formatters as `rust-lldb`, from the toolchain: "CodeLLDB will attempt to locate and load LLDB data formatters provided by the Rust toolchain."

rust-analyzer puts **Run | Debug** above `fn main` and above every `#[test]`. **Debug** builds the binary or the test with Cargo, starts it under CodeLLDB with the formatters on, and stops at your breakpoints. You set those in the gutter, left of the line numbers: a click makes a red dot.

When the program stops, the Run and Debug view shows its state:

- **VARIABLES** has the locals of the selected frame, with each struct and collection expanded with a click. After a step out, it has a `[return value]` too.
- **WATCH** has expressions you add, worked out again at each stop: `order.quantity * 2`.
- **CALL STACK** has the frames. A click on one selects it, as gdb's `frame` does, and VARIABLES shows that frame's locals.
- **BREAKPOINTS** lists them all, with a box to turn each one off. **+** adds a function breakpoint by name, such as `core::panicking::panic_fmt`, which stops at any panic as it did in gdb. Once a Rust session has started, the list also has a **Rust: on panic** box, which stops later, in `rust_panic`, after the message is printed.

The keys, from the VS Code docs:

| Key | Does |
| --- | --- |
| F5 | Start, or "Resume execution until the next breakpoint, or pause a running program." |
| F10 | "Run the current line without stepping into function calls on that line." gdb's `next` |
| F11 | "Step into the function called on the current line." gdb's `step` |
| Shift+F11 | "Finish the current function and pause in the calling function." gdb's `finish` |
| Shift+F5 | "End the current debugging session." |

A right-click on a dot, then **Edit Breakpoint**, gives it a condition, such as `order.quantity > 2`, or a hit count. A right-click in the gutter, then **Add Logpoint**, adds the editor's version of the command file's `printf`: "A logpoint writes a message to the Debug Console without pausing execution." Expressions go in braces: `order {order.id}, served {served}`.

The **DEBUG CONSOLE** at the bottom takes lldb commands, such as `v *order` or `bt`. An expression needs a `?` in front: CodeLLDB says so when a session starts, `Console is in 'commands' mode, prefix expressions with '?'.` `?order.quantity` prints 3. `order.quantity` alone is read as a command, and fails with `'order' is not a valid command.`

The **Debug** lens is enough for a binary or a test. For a program that needs arguments or a working folder, or a session you'll start again with F5, a `.vscode/launch.json` in the project names it:

```json
{
  "version": "0.2.0",
  "configurations": [
    {
      "type": "lldb",
      "request": "launch",
      "name": "Debug stock",
      "cargo": { "args": ["build", "--bin=stock"] },
      "args": [],
      "cwd": "${workspaceFolder}",
      "sourceLanguages": ["rust"]
    }
  ]
}
```

- `"type": "lldb"` is CodeLLDB, and `"request": "launch"` starts the program, where `"attach"` would join one that's running. `name` is what the Run and Debug view's list shows.
- `cargo` builds the program first. CodeLLDB's manual: "CodeLLDB has built-in support for Cargo workspaces, so you don't need to manually configure the paths to binaries or test targets." `"args": ["build", "--bin=stock"]` is the Cargo command, and CodeLLDB runs the binary it builds. `["test", "--no-run", "--bin=stock"]` would build the tests instead.
- The other `args` go to the program, and `cwd` is the folder it runs in, `${workspaceFolder}`, the folder open in VS Code.
- `"sourceLanguages": ["rust"]` turns on the Rust formatters. The Debug lens adds it for you. Without it, VARIABLES shows `order` without its `item`, since a `String` is just a pointer and two numbers to lldb.

```checklist
id: vscode-debug
title: Debug stock in VS Code
intro: "Open `~/lab/stock` in the sandbox's VS Code (File > Open Folder), and check each step as you go."
items:
  - id: lens
    text: "**Run | Debug** shows above `fn main` once rust-analyzer has loaded the project."
  - id: gutter
    text: "A click left of line 30's number makes a red dot, and **Debug** stops the program on line 30, highlighted. The Debug Console says `Loading Rust formatters`."
  - id: variables
    text: "VARIABLES shows `orders` as `size=4` and `stock` as `size=2`, and each one expands to its elements."
  - id: step
    text: "F11 enters `take` and CALL STACK shows `stock::take` above `stock::main`. F10 runs line 19, and Shift+F11 goes back to `main`, with `[return value]` in VARIABLES."
  - id: condition
    text: "With a breakpoint on line 19 whose condition is `order.quantity > 2`, F5 stops at order 1 and then at order 4 only."
  - id: logpoint
    text: "A logpoint on line 31 with `order {order.id}, served {served}` prints a line in the Debug Console for each order without stopping."
  - id: console
    text: "At a stop in `take`, `?order.quantity` in the Debug Console prints the order's quantity, and `bt` prints the backtrace."
  - id: panic
    text: "A function breakpoint on `core::panicking::panic_fmt` (BREAKPOINTS, **+**) stops at order 4's panic, and a click on `stock::take` in CALL STACK shows `left` and `order`."
```

```mistakes Common mistakes
- **Debugging a release build.** Variables are `<optimized out>` and functions are inlined into each other. Debug the dev build, or add `debug = true` to the profile you need.
- **`break take`.** gdb looks function names up from no crate: write `break stock::take`, with the crate's name, and the module path inside it.
- **Expecting a panic to stop the debugger.** It doesn't: the program unwinds and exits. Set the breakpoint first, `break core::panicking::panic_fmt` in gdb, `breakpoint set -n core::panicking::panic_fmt` in lldb, a function breakpoint in VS Code.
- **Reading a reference as a value.** gdb prints `&Order` as an address. `print *order` shows the struct. A field, `order.quantity`, follows the pointer for you.
- **Plain `gdb` or `lldb` for Rust.** Without the formatters, a `Vec` is a pointer, a capacity and a length. Use `rust-gdb` and `rust-lldb`, or `sourceLanguages` in `launch.json`.
- **Calling methods in `print`.** `orders.len()` often has nothing to call. Read the field, or print the value and count.
- **Typing an expression in CodeLLDB's Debug Console.** It's read as an lldb command. Prefix it with `?`.
- **Forgetting that `finish` stops mid-line.** After `finish`, the rest of the caller's line, such as storing the returned value, hasn't run. `next` until the line number changes.
```

## Check yourself

```quiz
id: embedded-printer
question: "A crate has `#![debugger_visualizer(gdb_script_file = \"printer.py\")]` and builds. Under plain `gdb`, its types still print as raw fields. Why?"
options:
  - text: gdb will not run a script embedded in a binary that is not on its auto-load safe path
    correct: true
  - text: The script is only embedded in a release build
    why: The attribute embeds the script in the debug info of any build that has debug info, and a dev build has it.
  - text: The attribute only works under `rust-lldb`
    why: "The two keys are `gdb_script_file` and `natvis_file`; lldb reads neither."
explain: "Add the path with `-iex 'add-auto-load-safe-path <binary>'` or in a file named gdbinit under `$HOME/.config/gdb`. `info pretty-printer` says whether the script registered."
```

```quiz
id: collapse-breakpoint
question: "A macro with `#[collapse_debuginfo(no)]` is called on line 34. `break main.rs:34` reports a breakpoint on line 35 instead. What happened?"
options:
  - text: The expansion kept the macro definition's lines, so line 34 has no code and gdb moved to the next line that has some
    correct: true
  - text: gdb counts lines from zero
    why: "gdb's line numbers are the file's own; `info line main.rs:34` reports line 34 by that number too."
  - text: "`break` always moves to the line after a macro call"
    why: "With `collapse_debuginfo(yes)` the call site holds the whole expansion, and a breakpoint stays on it."
explain: "Not collapsing attributes the expansion to the lines of the definition. Break inside the definition instead, or collapse the macro so the call site carries its code."
```

```quiz
id: crate-path
question: "gdb is stopped in `main` of the crate `stock`. You type `break take`, and gdb says `Function \"take\" not defined.` What works?"
options:
  - text: "`break stock::take`"
    correct: true
  - text: "`break self::take`"
    why: "gdb's linespecs can't use `self::` or `super::`. They name a crate first, always."
  - text: "`break main.rs:take`"
    why: "A file name goes with a line number, `main.rs:19`. A function is named by its path."
explain: "\"Linespecs (see Location Specifications) are never relative to the current crate.\" gdb reads `take` as a crate named `take`, so the path starts with the crate: `stock::take`."
```

```quiz
id: panic-stop
question: "A program panics, and you want to see the variables of the function that panicked. What do you do in rust-gdb?"
options:
  - text: "`break core::panicking::panic_fmt`, `run`, then select the function's frame from `bt`"
    correct: true
  - text: "`run`, and gdb stops at the panic by itself"
    why: "A panic isn't a signal gdb catches. The program unwinds and exits, and gdb prints `exited with code 0145`."
  - text: "`run` with `RUST_BACKTRACE=1`, then `info locals`"
    why: "The backtrace is printed by the program as it panics. By the time it's on the screen, the program has exited and there are no locals to show."
explain: "The breakpoint stops the program as the panic starts, before the message is printed. The frames below `panic_fmt` are the code that panicked, and `frame function` or `up` selects one."
```

```quiz
id: reference
question: "Stopped in `fn take(stock: &mut HashMap<String, u32>, order: &Order)`, `print order` shows `(*mut stock::Order) 0xaaaa...`. How do you see the order?"
options:
  - text: "`print *order`, or a field directly: `print order.quantity`"
    correct: true
  - text: "Step until `order` is loaded from memory"
    why: "It's loaded: the address is the value of a reference. gdb shows references as pointers."
  - text: "`ptype order`"
    why: "`ptype` shows the type, not the value."
explain: "gdb has no `&` type of its own. `*` follows the pointer, and a field access follows it for you, as Rust's `.` does."
```

```quiz
id: finish-midline
question: "After `finish` returns from `take` to `let left = take(&mut stock, order);`, `print left` says `No symbol 'left' in current context`. Why?"
options:
  - text: "The stop is right after the call, in the middle of the line: `left` isn't assigned yet"
    correct: true
  - text: "`finish` selected the wrong frame"
    why: "It's in `main`'s frame, where `left` is declared. That's where `finish` stops."
  - text: "`left` was optimized out"
    why: "This is a dev build, with nothing optimized. The variable just hasn't started to exist at this point of the line."
explain: "`finish` prints `Value returned is` and stops at the return address, in the middle of the caller's line. `next` until gdb shows line 31, and `left` is there."
```

```quiz
id: release
question: "In a release build with `debug = true`, a stop in `take` shows `order=<optimized out>`. What does that mean?"
options:
  - text: "The optimizer didn't keep the value anywhere the debug info can point to at this instruction"
    correct: true
  - text: "The debug info is missing"
    why: "With `debug = true` it's there: gdb knows the function, its line and the name of each argument. It's the value that's gone."
  - text: "`order` is never used"
    why: "It's used: the function reads `order.item` and `order.quantity`. The optimizer kept those in registers only as long as it needed them."
explain: "An optimized build doesn't keep each variable in one place. For reading values, debug a dev build."
```

```quiz
id: codelldb-console
question: "In VS Code with CodeLLDB, stopped in `take`, you type `order.quantity` in the Debug Console and get `'order' is not a valid command.` What should you type?"
options:
  - text: "`?order.quantity`"
    correct: true
  - text: "`order->quantity`"
    why: "That's read as a command too, and fails the same way. In this mode, any expression needs the prefix."
  - text: "Nothing: the Debug Console can't show variables, only VARIABLES can"
    why: "It can. By default it reads lldb commands, and an expression needs `?` in front."
explain: "CodeLLDB starts every session with `Console is in 'commands' mode, prefix expressions with '?'.` Commands such as `v *order` and `bt` work without it."
```

## Practice

```task
id: meters
title: Find the reading that breaks it
goal: |
  `~/lab/meters` reads `readings.txt`, one meter reading per line, and adds up how much each meter used since its last reading. Somewhere in the file's 200 lines, it panics with `attempt to subtract with overflow`. The message names a line of `src/main.rs`, but not the reading.

  Find out with rust-gdb, without changing the program or the readings. Write two gdb command files in `~/lab/meters`, each run as `rust-gdb -q -batch -x FILE target/debug/meters`:

  - `panic.gdb` stops the program where the panic starts, prints the backtrace, and then, from `delta`'s frame, prints the reading it was given (`*reading`) and the meter's last value (`before`).
  - `line100.gdb` stops in `delta` once, for the reading on line 100 of the file and no other, and runs `delta` to its end, so that gdb prints the value it returns.

  Leave `src/main.rs` and `readings.txt` as they are.
hints:
  - "`break core::panicking::panic_fmt` stops the program as the panic starts, before the message is printed. A breakpoint on a function takes its path from the crate: `meters::delta`, not `delta`."
  - "After the stop, `bt` lists the frames. `frame function meters::delta`, or `up` until you're there, makes `delta`'s variables the ones `print` sees."
  - "A condition goes after `if`, in Rust: `break meters::delta if reading.line == 100`. `finish` runs to the end of the function and prints `Value returned is`."
folder: /home/learner/lab/meters
setup: |
  if [ ! -e /home/learner/lab/meters/Cargo.toml ]; then
    mkdir -p /home/learner/lab/meters/src
    cd /home/learner/lab/meters
    printf '[package]\nname = "meters"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    awk 'BEGIN { split("C-3 A-1 B-7 A-2", m, " "); for (i = 1; i <= 200; i++) { v = i * 7 + (i * i) % 13; if (i == 138) v = 12; print m[i % 4 + 1], v } }' > readings.txt
    cat > src/main.rs <<'RS'
  use std::collections::HashMap;
  use std::fs;

  #[derive(Debug)]
  struct Reading {
      line: usize,
      meter: String,
      value: u32,
  }

  fn parse(line: usize, text: &str) -> Option<Reading> {
      let (meter, value) = text.split_once(' ')?;
      let value = value.trim().parse().ok()?;
      Some(Reading { line, meter: meter.to_string(), value })
  }

  fn delta(last: &mut HashMap<String, u32>, reading: &Reading) -> u32 {
      let before = last
          .insert(reading.meter.clone(), reading.value)
          .unwrap_or(reading.value);
      reading.value - before
  }

  fn main() {
      let text = fs::read_to_string("readings.txt").expect("readings.txt");
      let mut last = HashMap::new();
      let mut total = 0;
      for (i, row) in text.lines().enumerate() {
          if let Some(reading) = parse(i + 1, row) {
              total += delta(&mut last, &reading);
          }
      }
      println!("used {total} units");
  }
  RS
  fi
checks:
  - name: The program and its readings are as they were
    run: |
      cd /home/learner/lab/meters
      same() { if [ "$(sha256sum "$1" 2>/dev/null | cut -c1-64)" = "$2" ]; then echo same; else echo changed; fi; }
      echo "main.rs: $(same src/main.rs 1122109247a39887dd4b00c18de127ed494fadbfc71e4beec13be96cf3b9bf73); readings.txt: $(same readings.txt d2fecab15630dfda7c275e3262c593ad77a95030831c7306a1b69a1e2c23cc24)"
    expect: "main.rs: same; readings.txt: same"
    timeout: 60
  - name: panic.gdb stops where the panic starts, inside delta
    run: |
      rm -rf /var/tmp/meters-probe && mkdir -p /var/tmp/meters-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/meters/ /var/tmp/meters-probe/
      cd /var/tmp/meters-probe
      cargo build --offline -q 2>/dev/null
      out=$(rust-gdb -q -batch -x panic.gdb target/debug/meters 2>&1)
      p=no; echo "$out" | grep -q -E '^#0 .*panic' && p=yes
      d=no; echo "$out" | grep -q -E '^#[1-9][0-9]* +0x[0-9a-f]+ in meters::delta ' && d=yes
      echo "stopped in the panic: $p; delta in the backtrace: $d"
    expect: "stopped in the panic: yes; delta in the backtrace: yes"
    timeout: 180
  - name: panic.gdb prints the reading and before, from delta's frame
    run: |
      rm -rf /var/tmp/meters-probe && mkdir -p /var/tmp/meters-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/meters/ /var/tmp/meters-probe/
      cd /var/tmp/meters-probe
      cargo build --offline -q 2>/dev/null
      out=$(rust-gdb -q -batch -x panic.gdb target/debug/meters 2>&1)
      r=no; echo "$out" | grep -q -F '= meters::Reading {line: 138, meter: "B-7", value: 12}' && r=yes
      b=no; echo "$out" | grep -q -E '^\$[0-9]+ = 941$' && b=yes
      echo "reading: $r; before: $b"
    expect: "reading: yes; before: yes"
    timeout: 180
  - name: line100.gdb stops once, for line 100, and shows what delta returns
    run: |
      rm -rf /var/tmp/meters-probe && mkdir -p /var/tmp/meters-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/meters/ /var/tmp/meters-probe/
      cd /var/tmp/meters-probe
      cargo build --offline -q 2>/dev/null
      out=$(rust-gdb -q -batch -x line100.gdb target/debug/meters 2>&1)
      n=$(echo "$out" | grep -c -E '^(Temporary breakpoint|Breakpoint) [0-9]+, meters::delta ')
      v=$(echo "$out" | sed -n 's/^Value returned is \$[0-9]* = //p' | head -n 1)
      echo "stops in delta: $n; returned: ${v:-nothing}"
    expect: "stops in delta: 1; returned: 19"
    timeout: 180
solution: |
  cd /home/learner/lab/meters
  cat > panic.gdb <<'GDB'
  break core::panicking::panic_fmt
  run
  bt
  frame function meters::delta
  print *reading
  print before
  GDB
  cat > line100.gdb <<'GDB'
  break meters::delta if reading.line == 100
  run
  finish
  GDB
  cargo build
  rust-gdb -q -batch -x panic.gdb target/debug/meters
  rust-gdb -q -batch -x line100.gdb target/debug/meters
```
