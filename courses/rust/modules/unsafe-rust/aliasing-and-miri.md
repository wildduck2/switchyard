---
id: aliasing-and-miri
title: "Aliasing and Miri"
summary: "A `&mut` promises that nothing else touches its memory, and the compiler optimizes on that promise. This lesson breaks it on purpose: a function that prints 1 in a debug build and 2 in a release build, two `&mut` made from one raw pointer, a pointer kept past a write through its parent, and a pointer to one element used for its neighbour. It follows the tags and stacks Stacked Borrows keeps, reads Miri's reports under Stacked and Tree Borrows, and ends with `UnsafeCell`, the one way to write through a shared reference."
minutes: 50
objectives:
  - "Explain what aliasing is, and the optimizations that Rust's no-aliasing rules for references allow"
  - "Follow the tags and the per-location stack of Stacked Borrows through a program, and say when a pointer stops being usable"
  - "Read Miri's aliasing reports, and run the same program under Tree Borrows with `-Zmiri-tree-borrows`"
  - "Keep raw pointers valid: derive them from the whole value, and stay raw while you use them"
  - "Mutate through a shared reference only inside an `UnsafeCell`"
sources:
  - title: "The Rustonomicon, Aliasing"
    url: https://doc.rust-lang.org/nomicon/aliasing.html
  - title: "Unsafe Code Guidelines, Stacked Borrows"
    url: https://github.com/rust-lang/unsafe-code-guidelines/blob/master/wip/stacked-borrows.md
  - title: "Miri"
    url: https://github.com/rust-lang/miri
  - title: "std::cell::UnsafeCell"
    url: https://doc.rust-lang.org/std/cell/struct.UnsafeCell.html
resources:
  - title: "Stacked Borrows: An Aliasing Model for Rust"
    url: https://plv.mpi-sws.org/rustbelt/stacked-borrows/
    kind: article
    note: "The paper behind Stacked Borrows, with the optimizations it allows and the proofs that they're correct."
  - title: "Tree Borrows"
    url: https://perso.crans.org/vanille/treebor/
    kind: article
    note: "The model `-Zmiri-tree-borrows` checks: a tree of pointers in place of a stack, and the states each one goes through."
---

## What aliasing is

The Rustonomicon's working definition: "variables and pointers alias if they refer to overlapping regions of memory." Its example is a function that takes a `&u32` and a `&mut u32`. `~/lab/aliasing` is a binary for trying it:

```console runnable
$ cargo new aliasing
    Creating binary (application) `aliasing` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn compute(input: &u32, output: &mut u32) {
    if *input > 10 {
        *output = 1;
    }
    if *input > 5 {
        *output *= 2;
    }
}

fn main() {
    let mut x = 20;
    compute(&x, &mut x);
    println!("{x}");
}
$ cargo build -q
error[E0502]: cannot borrow `x` as mutable because it is also borrowed as immutable
  --> src/main.rs:12:17
   |
12 |     compute(&x, &mut x);
   |     ------- --  ^^^^^^ mutable borrow occurs here
   |     |       |
   |     |       immutable borrow occurs here
   |     immutable borrow later used by call

For more information about this error, try `rustc --explain E0502`.
error: could not compile `aliasing` (bin "aliasing") due to 1 previous error
```

- `compute` writes `output` twice, reading `input` before each write.
- `compute(&x, &mut x)` doesn't compile: E0502, `x` can't be borrowed as mutable while it's borrowed as immutable. Safe Rust can't make `input` and `output` alias.

That's a promise the compiler optimizes on. The Rustonomicon: "In the previous example, we used the fact that &mut u32 can't be aliased to prove that writes to *output can't possibly affect *input. This lets us cache *input in a register, eliminating a read." Through a raw pointer, the call compiles:

```console runnable
$ cat src/main.rs
#[inline(never)]
fn compute(input: &u32, output: &mut u32) {
    if *input > 10 {
        *output = 1;
    }
    if *input > 5 {
        *output *= 2;
    }
}

fn main() {
    let mut x = std::hint::black_box(20);
    let p = &raw mut x;
    unsafe { compute(&*p, &mut *p) };
    println!("{x}");
}
$ cargo run -q
1
$ cargo run -q --release
2
$ cargo +nightly miri run -q
error: Undefined Behavior: trying to retag from <495> for SharedReadOnly permission at alloc206[0x0], but that tag does not exist in the borrow stack for this location
  --> src/main.rs:2:12
   |
 2 | fn compute(input: &u32, output: &mut u32) {
   |            ^^^^^ this error occurs as part of function-entry retag at alloc206[0x0..0x4]
   |
   = help: this indicates a potential bug in the program: it performed an invalid operation, but the Stacked Borrows rules it violated are still experimental
   = help: see https://github.com/rust-lang/unsafe-code-guidelines/blob/master/wip/stacked-borrows.md for further information
help: <495> was created by a SharedReadOnly retag at offsets [0x0..0x4]
  --> src/main.rs:14:22
   |
14 |     unsafe { compute(&*p, &mut *p) };
   |                      ^^^
help: <495> was later invalidated at offsets [0x0..0x4] by a Unique retag
  --> src/main.rs:14:27
   |
14 |     unsafe { compute(&*p, &mut *p) };
   |                           ^^^^^^^
   = note: stack backtrace:
           0: compute
               at src/main.rs:2:12: 2:17
           1: main
               at src/main.rs:14:14: 14:35

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error
```

- `p` is a raw pointer to `x`, and `&*p` and `&mut *p` make a `&u32` and a `&mut u32` from it, both to `x`. `#[inline(never)]` keeps `compute` a function of its own, and `black_box` keeps the optimizer from knowing `x` is 20.
- The debug build reads `*input` twice. `20 > 10`, so `*output = 1`, which also changes `*input`, since they're the same `u32`. Then `1 > 5` is false, and it prints 1.
- The release build read `*input` once, kept it in a register, and saw `20 > 5` too: `*output *= 2`, and it prints 2. Neither is wrong: the program broke the promise, so it has undefined behaviour, and no right answer.
- Miri stops at the call: "trying to retag from <495> for SharedReadOnly permission at alloc206[0x0], but that tag does not exist in the borrow stack for this location". `<495>` is the `&*p` made on line 14, and the help says it "was later invalidated ... by a Unique retag", the `&mut *p` made right after it. "function-entry retag" is `compute` receiving `input`. The rest of this lesson explains those words.

The Reference's list from the last lesson has "Breaking the pointer aliasing rules." The rules for references are what the borrow checker enforces: while a `&mut T` is in use, nothing else touches its memory; while a `&T` is in use, nothing writes its memory, except inside an `UnsafeCell`. Raw pointers have none of their own. The Rustonomicon: "raw pointers (which have no aliasing requirements on their own)". The question is what happens when a raw pointer and a reference meet, and Rust has no final answer yet. Miri checks a candidate.

## Tags and stacks

Miri checks the aliasing rules of Stacked Borrows. Its help says the rules "are still experimental", and its README marks them so. The model, from the Unsafe Code Guidelines: "Every pointer value has a *tag* (in addition to the location in memory that the pointer points to), and every memory location carries a *stack* (in addition to the byte of data stored at that location)."

- A tag is a number, like `<495>`. Every reference and raw pointer made gets a new one.
- A stack holds items, each a tag and a permission: `Unique` for a `&mut`, `SharedReadWrite` for a `*mut` pointer, `SharedReadOnly` for a `&`. "`Unique` and `SharedReadWrite` grant all accesses, `SharedReadOnly` grants only read access."
- A local's stack starts with one item, `(id: Unique)`, where `id` is the local's own tag.
- Making a reference or a pointer from another pushes an item for it, above its parent's. A `&mut` first acts as a write through the parent.
- An access needs an item with the pointer's tag that grants it: "Find the granting item. If there is none, this is UB."
- "For write accesses, pop all *blocks* above the one containing the granting item." A write through a pointer removes everything made after it from the stack. "For read accesses, disable all `Unique` items above the granting one". A read ends every `&mut` made after it.

So a pointer stays usable until something made before it writes, or, for a `&mut`, until something made before it reads. Two `&mut` from one raw pointer:

```console runnable
$ cat src/main.rs
fn main() {
    let mut x = 0;
    let p = &raw mut x;
    let a = unsafe { &mut *p };
    let b = unsafe { &mut *p };
    *a += 1;
    *b += 1;
    println!("{x}");
}
$ cargo run -q
2
$ cargo +nightly miri run -q
error: Undefined Behavior: attempting a read access using <495> at alloc206[0x0], but that tag does not exist in the borrow stack for this location
 --> src/main.rs:6:5
  |
6 |     *a += 1;
  |     ^^^^^^^ this error occurs as part of an access at alloc206[0x0..0x4]
  |
  = help: this indicates a potential bug in the program: it performed an invalid operation, but the Stacked Borrows rules it violated are still experimental
  = help: see https://github.com/rust-lang/unsafe-code-guidelines/blob/master/wip/stacked-borrows.md for further information
help: <495> was created by a Unique retag at offsets [0x0..0x4]
 --> src/main.rs:4:22
  |
4 |     let a = unsafe { &mut *p };
  |                      ^^^^^^^
help: <495> was later invalidated at offsets [0x0..0x4] by a Unique retag
 --> src/main.rs:5:22
  |
5 |     let b = unsafe { &mut *p };
  |                      ^^^^^^^

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error
```

- The normal run prints 2.
- Miri: "attempting a read access using <495> at alloc206[0x0], but that tag does not exist in the borrow stack for this location". `<495>` is `a`, made by "a Unique retag" on line 4, and "later invalidated ... by a Unique retag" on line 5, the making of `b`. `*a += 1` reads `*a` first, so the report says read.

`x`'s stack, line by line:

```diagram borrow-stack
x's borrow stack after each line. Making b from p is a write through p, which pops a, so the use of a after it has no item.
```

- `let mut x = 0` gives `x` its stack, with `x`'s own `Unique` item.
- `&raw mut x` pushes `p`'s `SharedReadWrite`.
- `&mut *p` is a write through `p`, which pops nothing yet, then pushes `a`'s `Unique`.
- The second `&mut *p` is a write through `p` again. It pops everything above `p`, `a` with it, and pushes `b`.
- `*a += 1` looks for `a`'s tag, and it's gone.

In the order the stack allows, the same lines are fine:

```console runnable
$ cat src/main.rs
fn main() {
    let mut x = 0;
    let p = &raw mut x;
    let a = unsafe { &mut *p };
    *a += 1;
    let b = unsafe { &mut *p };
    *b += 1;
    println!("{x}");
}
$ cargo run -q
2
$ cargo +nightly miri run -q
2
```

- `*a += 1` comes before `b` is made, while `a` is on top. Making `b` then pops `a`, which is never used again. Miri prints 2.

That's the borrow checker's rule for references, a `&mut` is in use from where it's made to its last use, and the stack checks it at run time, for raw pointers too.

## Tree Borrows

Miri has a second model. Its README: "`-Zmiri-tree-borrows` replaces [Stacked Borrows] with the [Tree Borrows] rules. Tree Borrows is even more experimental than Stacked Borrows." The two-`&mut` program under it:

```console runnable
$ cat src/main.rs
fn main() {
    let mut x = 0;
    let p = &raw mut x;
    let a = unsafe { &mut *p };
    let b = unsafe { &mut *p };
    *a += 1;
    *b += 1;
    println!("{x}");
}
$ cargo run -q
2
$ MIRIFLAGS=-Zmiri-tree-borrows cargo +nightly miri run -q
error: Undefined Behavior: read access through <470> at alloc201[0x0] is forbidden
 --> src/main.rs:7:5
  |
7 |     *b += 1;
  |     ^^^^^^^ Undefined Behavior occurred here
  |
  = help: this indicates a potential bug in the program: it performed an invalid operation, but the Tree Borrows rules it violated are still experimental
  = help: see https://github.com/rust-lang/unsafe-code-guidelines/blob/master/wip/tree-borrows.md for further information
  = help: the accessed tag <470> has state Disabled which forbids this child read access
help: the accessed tag <470> was created here, in the initial state Reserved
 --> src/main.rs:5:22
  |
5 |     let b = unsafe { &mut *p };
  |                      ^^^^^^^
help: the accessed tag <470> later transitioned to Disabled due to a foreign write access at offsets [0x0..0x4]
 --> src/main.rs:6:5
  |
6 |     *a += 1;
  |     ^^^^^^^
  = help: this transition corresponds to a loss of read and write permissions

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error
```

- Tree Borrows keeps a tree of pointers: each one is a child of the pointer it's made from. `a` and `b` are both children of `p`.
- A `&mut` starts out "in the initial state Reserved": it may read, and becomes `Active` at its first write. A write through anything not under it, "a foreign write access", is a write it didn't make: it "transitioned to Disabled", and a disabled pointer can't be used again.
- So making `b` doesn't end `a`. Writing through `a` ends `b`, and the report is at `*b += 1`, line 7, not at line 6: "read access through <470> at alloc201[0x0] is forbidden". The tag numbers are the model's own, not the same as Stacked Borrows'.

The program is undefined in both, at a different line. The README on choosing: "it is likely that the eventual final aliasing model of Rust will be stricter than Tree Borrows. In other words, if you use Tree Borrows, even if your code is accepted today, it might be declared UB in the future. This is much less likely with Stacked Borrows." Code that passes Stacked Borrows is the safer bet, which is why it's Miri's default.

## A pointer outlived by a write

A pointer is popped by a write through anything older than it, references included:

```console runnable
$ cat src/main.rs
fn main() {
    let mut values = [1, 2, 3];
    let p = values.as_mut_ptr();
    unsafe { *p = 10 };
    values[1] = 20;
    unsafe { *p.add(1) = 30 };
    println!("{values:?}");
}
$ cargo run -q
[10, 30, 3]
$ cargo +nightly miri run -q
error: Undefined Behavior: attempting a write access using <497> at alloc201[0x4], but that tag does not exist in the borrow stack for this location
 --> src/main.rs:6:14
  |
6 |     unsafe { *p.add(1) = 30 };
  |              ^^^^^^^^^^^^^^ this error occurs as part of an access at alloc201[0x4..0x8]
  |
  = help: this indicates a potential bug in the program: it performed an invalid operation, but the Stacked Borrows rules it violated are still experimental
  = help: see https://github.com/rust-lang/unsafe-code-guidelines/blob/master/wip/stacked-borrows.md for further information
help: <497> was created by a SharedReadWrite retag at offsets [0x0..0xc]
 --> src/main.rs:3:13
  |
3 |     let p = values.as_mut_ptr();
  |             ^^^^^^^^^^^^^^^^^^^
help: <497> was later invalidated at offsets [0x4..0x8] by a write access
 --> src/main.rs:5:5
  |
5 |     values[1] = 20;
  |     ^^^^^^^^^^^^^^

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error

$ MIRIFLAGS=-Zmiri-tree-borrows cargo +nightly miri run -q
error: Undefined Behavior: write access through <470> at alloc201[0x4] is forbidden
 --> src/main.rs:6:14
  |
6 |     unsafe { *p.add(1) = 30 };
  |              ^^^^^^^^^^^^^^ Undefined Behavior occurred here
  |
  = help: this indicates a potential bug in the program: it performed an invalid operation, but the Tree Borrows rules it violated are still experimental
  = help: see https://github.com/rust-lang/unsafe-code-guidelines/blob/master/wip/tree-borrows.md for further information
  = help: the accessed tag <470> has state Disabled which forbids this child write access
help: the accessed tag <470> was created here, in the initial state Reserved
 --> src/main.rs:3:13
  |
3 |     let p = values.as_mut_ptr();
  |             ^^^^^^^^^^^^^^^^^^^
help: the accessed tag <470> later transitioned to Disabled due to a foreign write access at offsets [0x4..0x8]
 --> src/main.rs:5:5
  |
5 |     values[1] = 20;
  |     ^^^^^^^^^^^^^^
  = help: this transition corresponds to a loss of read and write permissions

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error
```

- `p` points to the array's start, and writes `10` through `p`. Then `values[1] = 20` writes through `values` itself, the parent of `p`. That pops `p`'s item at `values[1]`.
- `*p.add(1) = 30` writes `values[1]` through `p` again. The normal run doesn't notice, and prints `[10, 30, 3]`.
- Stacked Borrows: "<497> was later invalidated at offsets [0x4..0x8] by a write access". Each location has a stack of its own: `p` is popped at bytes 4 to 8, `values[1]`, and is still valid at `values[0]` and `values[2]`.
- Tree Borrows agrees: the write through `values` was "a foreign write access" for `p`.

The fix is to stay raw. Once a pointer is made, make every access through it until it's done, and only then use the reference again:

```console runnable
$ cat src/main.rs
fn main() {
    let mut values = [1, 2, 3];
    let p = values.as_mut_ptr();
    unsafe {
        *p = 10;
        *p.add(1) = 20;
        *p.add(1) = 30;
    }
    println!("{values:?}");
}
$ cargo run -q
[10, 30, 3]
$ cargo +nightly miri run -q
[10, 30, 3]
```

- Every write is through `p`, and `values` is used again only for the `println!`, after `p`'s last use. Miri prints `[10, 30, 3]`.

## A pointer covers what it was made from

A pointer made from a reference gets items only on the memory that reference covers:

```console runnable
$ cat src/main.rs
fn main() {
    let mut pair = [0u8; 2];
    let first = &mut pair[0] as *mut u8;
    unsafe { *first.add(1) = 1 };
    println!("{pair:?}");
}
$ cargo run -q
[0, 1]
$ cargo +nightly miri run -q
error: Undefined Behavior: attempting a write access using <494> at alloc201[0x1], but that tag does not exist in the borrow stack for this location
 --> src/main.rs:4:14
  |
4 |     unsafe { *first.add(1) = 1 };
  |              ^^^^^^^^^^^^^^^^^ this error occurs as part of an access at alloc201[0x1..0x2]
  |
  = help: this indicates a potential bug in the program: it performed an invalid operation, but the Stacked Borrows rules it violated are still experimental
  = help: see https://github.com/rust-lang/unsafe-code-guidelines/blob/master/wip/stacked-borrows.md for further information
help: <494> was created by a SharedReadWrite retag at offsets [0x0..0x1]
 --> src/main.rs:3:17
  |
3 |     let first = &mut pair[0] as *mut u8;
  |                 ^^^^^^^^^^^^

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error

$ MIRIFLAGS=-Zmiri-tree-borrows cargo +nightly miri run -q
[0, 1]
```

- `&mut pair[0]` is a reference to one byte, and `first` is made from it. The array has a second byte, and `first.add(1)` points to it.
- Stacked Borrows: "<494> was created by a SharedReadWrite retag at offsets [0x0..0x1]". `first`'s tag is in the stack of byte 0 only. At byte 1 "that tag does not exist in the borrow stack for this location".
- Tree Borrows prints `[0, 1]`: it allows a pointer to reach past what it was made from, into memory its parent covers. This is one of the places the models differ, and the README's advice applies: Tree Borrows' answer may not last.

A pointer to the whole array covers the whole array:

```console runnable
$ cat src/main.rs
fn main() {
    let mut pair = [0u8; 2];
    let first = pair.as_mut_ptr();
    unsafe { *first.add(1) = 1 };
    println!("{pair:?}");
}
$ cargo run -q
[0, 1]
$ cargo +nightly miri run -q
[0, 1]
```

- `pair.as_mut_ptr()` is made from the whole array, so its tag is in both bytes' stacks, and Stacked Borrows prints `[0, 1]`. `&mut x[0] as *mut _`, for walking a slice, is the mistake. `as_mut_ptr` is the fix.

## UnsafeCell

A `&T`, and a `*const T` made with `&raw const`, get `SharedReadOnly`: no write through them, or anything made from them, is allowed. The last lesson's write through `&raw const x` broke that. The `UnsafeCell` docs: "If you have a reference &T, then normally in Rust the compiler performs optimizations based on the knowledge that &T points to immutable data. Mutating that data, for example through an alias or by transmuting a &T into a &mut T, is considered undefined behavior. UnsafeCell<T> opts-out of the immutability guarantee for &T: a shared reference &UnsafeCell<T> may point to data that is being mutated."

```console runnable
$ cat src/main.rs
use std::cell::UnsafeCell;

fn main() {
    let x = UnsafeCell::new(5);
    let a = &x;
    let b = &x;
    // SAFETY: a and b are only used for these writes, one at a time, on one thread
    unsafe {
        *a.get() += 1;
        *b.get() += 1;
    }
    println!("{}", x.into_inner());
}
$ cargo run -q
7
$ cargo +nightly miri run -q
7
```

- `a` and `b` are two shared references to one `UnsafeCell<i32>`, and `get()` gives a `*mut i32` to the value inside, from a `&self`.
- Miri prints 7. In Stacked Borrows' terms, a `&` grants `SharedReadWrite` inside an `UnsafeCell`, so writes through it are allowed: "Inside `UnsafeCell`, it is `SharedReadWrite`; outside it is `SharedReadOnly`."
- The `unsafe` is for what's left to the programmer: no two writes at once, no `&` or `&mut` to the value alive during a write, and one thread. "UnsafeCell does nothing to avoid data races; they are still undefined behavior." `UnsafeCell` makes a type `!Sync`, so it can't be shared between threads by accident.

`Cell` and `RefCell` are safe wrappers that keep those conditions: "All other types that allow internal mutability, such as Cell<T> and RefCell<T>, internally use UnsafeCell to wrap their data." `Mutex` and the atomics are `UnsafeCell` too, with the synchronization that makes them `Sync`. The `&mut` rule has no such way out: "The uniqueness guarantee for mutable references is unaffected."

## Check yourself

```quiz
id: why-it-matters
question: "Why did `compute(&*p, &mut *p)` print 1 in the debug build and 2 in the release build?"
options:
  - text: "The release build kept `*input` in a register, since a `&u32` and a `&mut u32` can't alias, so it never saw the write through `output`"
    correct: true
  - text: "The release build has a bug in its optimizer"
    why: "The optimization is correct for every program that keeps the rules. This one broke them, so it has no right answer."
  - text: "The debug build checks for aliasing and corrected the result"
    why: "Debug builds don't check aliasing. It read `*input` twice, as written, and saw the 1 written through `output`."
explain: "\"This lets us cache *input in a register, eliminating a read.\""
```

```quiz
id: tag
question: "In Stacked Borrows, what does an access need?"
options:
  - text: "An item in the location's stack with the pointer's tag, whose permission grants that access"
    correct: true
  - text: "A raw pointer: references are checked by the borrow checker instead"
    why: "References and raw pointers both get tags, and both are checked. Every report in this lesson involved a reference."
  - text: "The location to be the top of the stack"
    why: "Any item in the stack may grant it. The access then pops or disables what's above that item."
explain: "\"Find the granting item. If there is none, this is UB.\""
```

```quiz
id: popped
question: "`let p = &raw mut x; let a = &mut *p; let b = &mut *p; *b += 1; *a += 1;` Where does Stacked Borrows stop?"
options:
  - text: "At `*a += 1`: making `b` was a write through `p`, which popped `a`"
    correct: true
  - text: "At `let b = &mut *p`: two `&mut` to one `x` can't exist"
    why: "Making `b` is allowed: it's a write through `p`, which is in the stack. It pops `a`, and only a later use of `a` fails."
  - text: "Nowhere: `a` and `b` are used one after the other, never at once"
    why: "Order matters, but the order here is wrong: `a` is used after `b` was made. With `*a += 1` before `let b`, Miri printed 2."
explain: "A pointer stays usable until something made before it writes. `p` is older than `a`."
```

```quiz
id: tree
question: "The same program under `MIRIFLAGS=-Zmiri-tree-borrows` is reported at a different line. What follows?"
options:
  - text: "Both models find undefined behaviour; they disagree only on which access is the one at fault"
    correct: true
  - text: "Tree Borrows is the stricter model, so its line is the real one"
    why: "The README says the opposite: \"it is likely that the eventual final aliasing model of Rust will be stricter than Tree Borrows\"."
  - text: "Only one model can be right, so the program may be fine"
    why: "Under Stacked Borrows the program fails, and under Tree Borrows it fails too. Code should pass Stacked Borrows, Miri's default."
explain: "Under Tree Borrows, making `b` doesn't end `a`. Writing through `a` ends `b`, \"due to a foreign write access\"."
```

```quiz
id: stale
question: "`let p = values.as_mut_ptr(); values[1] = 20; unsafe { *p.add(2) = 9 };` for a `[i32; 3]`. Does Stacked Borrows accept it?"
options:
  - text: "Yes: the write through `values` popped `p` at `values[1]` only, and `p` still has its item at `values[2]`"
    correct: true
  - text: "No: any use of `values` ends `p` everywhere"
    why: "Each location has a stack of its own. The report was \"invalidated at offsets [0x4..0x8]\": `values[1]`'s four bytes."
  - text: "No: `p.add(2)` is out of bounds"
    why: "`p` was made from the whole array, so `values[2]`, at offset 8, is in bounds and in `p`'s range."
explain: "It's still fragile. Staying raw, every access through `p` until it's done, is the habit that avoids the question."
```

```quiz
id: first-element
question: "Walking a slice with a pointer, which start is right?"
options:
  - text: "`values.as_mut_ptr()`"
    correct: true
  - text: "`&mut values[0] as *mut u64`"
    why: "That pointer is made from a reference to one element, and Stacked Borrows gives it an item there only: \"created by a SharedReadWrite retag at offsets [0x0..0x1]\"."
  - text: "Either: they're the same address"
    why: "Same address, different tags. Only the one from `as_mut_ptr` is in every element's stack. Tree Borrows accepts both, but may not stay as lenient."
explain: "A pointer covers the memory of what it was made from."
```

```quiz
id: unsafecell
question: "Which of these is allowed to write through a shared reference?"
options:
  - text: "`UnsafeCell::get`, inside an `unsafe` block that keeps writes from overlapping"
    correct: true
  - text: "Casting the `&T` to `*const T`, then to `*mut T`"
    why: "The pointer is made from a `&T`, which grants only reads: \"that tag only grants SharedReadOnly permission\"."
  - text: "`mem::transmute` from `&T` to `&mut T`"
    why: "\"Mutating that data, for example through an alias or by transmuting a &T into a &mut T, is considered undefined behavior.\""
explain: "\"Inside `UnsafeCell`, it is `SharedReadWrite`; outside it is `SharedReadOnly`.\" `Cell`, `RefCell`, `Mutex` and the atomics are built on it."
```

```quiz
id: unsafecell-threads
question: "Does `UnsafeCell` make writes from two threads safe?"
options:
  - text: "No: it allows writes through shared references, and data races are still undefined. It's `!Sync`, so it isn't shared by accident"
    correct: true
  - text: "Yes: that's what interior mutability is for"
    why: "\"UnsafeCell does nothing to avoid data races; they are still undefined behavior.\""
  - text: "Yes, if every write is in an `unsafe` block"
    why: "`unsafe` turns no check on. The writes still race."
explain: "`Mutex` and the atomics add the synchronization, which is why they're `Sync`."
```

```command
id: tree-borrows
question: "Run the binary in the current package under Miri with Tree Borrows in place of Stacked Borrows."
accept: [MIRIFLAGS=-Zmiri-tree-borrows cargo +nightly miri run]
pattern: '^MIRIFLAGS=("-Zmiri-tree-borrows"|''-Zmiri-tree-borrows''|-Zmiri-tree-borrows) cargo \+nightly miri run( -q)?$'
placeholder: MIRIFLAGS=…
```

## Practice

```task
id: prefix-sums
title: A pointer that covers the slice
goal: |
  `~/lab/prefix-sums` is a library with `running_sum`, which replaces each element of a slice with the sum of it and every element before it: `[1, 2, 3]` becomes `[1, 3, 6]`. It walks the slice with a raw pointer, and its test, in `src/lib.rs`, passes with `cargo test`. `cargo +nightly miri test` stops on it.

  Find what Stacked Borrows objects to, and fix it so the crate's test passes under Miri. Keep the raw pointer, and keep its `SAFETY` comment true.
hints:
  - "Miri's help says where the pointer's tag was made, and on which offsets. Compare them with the offset of the access."
  - "A pointer made from `&mut values[0]` covers one element. One made from the whole slice covers all of them."
  - "`values.as_mut_ptr()` is the pointer the walk needs."
folder: /home/learner/lab/prefix-sums
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/prefix-sums/Cargo.toml ]; then
    pkg /home/learner/lab/prefix-sums
    cat > /home/learner/lab/prefix-sums/src/lib.rs <<'RS'
  #![warn(clippy::undocumented_unsafe_blocks)]

  /// Replaces each element with the sum of it and every element before it: `[1, 2, 3]` becomes
  /// `[1, 3, 6]`.
  pub fn running_sum(values: &mut [u64]) {
      if values.is_empty() {
          return;
      }
      let first = &mut values[0] as *mut u64;
      for i in 1..values.len() {
          // SAFETY: i is less than values.len(), so first.add(i) and first.add(i - 1) are in the slice
          unsafe { *first.add(i) += *first.add(i - 1) };
      }
  }

  #[cfg(test)]
  mod tests {
      use super::running_sum;

      #[test]
      fn sums() {
          let mut values = [1, 2, 3, 4];
          running_sum(&mut values);
          assert_eq!(values, [1, 3, 6, 10]);
      }
  }
  RS
  fi
checks:
  - name: running_sum sums any slice
    run: |
      sy-test /home/learner/lab/prefix-sums <<'RS'
      use prefix_sums::running_sum;

      #[test]
      fn sums() {
          let mut values = [1, 2, 3, 4, 5];
          running_sum(&mut values);
          assert_eq!(values, [1, 3, 6, 10, 15]);
          let mut big: Vec<u64> = vec![10; 100];
          running_sum(&mut big);
          assert_eq!(big[99], 1000);
      }

      #[test]
      fn short_slices() {
          let mut empty: [u64; 0] = [];
          running_sum(&mut empty);
          let mut one = [7];
          running_sum(&mut one);
          assert_eq!(one, [7]);
      }
      RS
    expect: ok
    timeout: 120
  - name: The crate's test passes under Miri
    run: |
      cd /home/learner/lab/prefix-sums && cargo +nightly miri test -q --lib 2>&1 | grep -c -E '^test result: ok\. [1-9]'
    expect: "1"
    timeout: 300
  - name: The slice is still walked through a raw pointer
    run: grep -q 'as_mut_ptr' /home/learner/lab/prefix-sums/src/lib.rs && echo yes
    expect: "yes"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/prefix-sums
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/prefix-sums
  cat > src/lib.rs <<'RS'
  #![warn(clippy::undocumented_unsafe_blocks)]

  /// Replaces each element with the sum of it and every element before it: `[1, 2, 3]` becomes
  /// `[1, 3, 6]`.
  pub fn running_sum(values: &mut [u64]) {
      let first = values.as_mut_ptr();
      for i in 1..values.len() {
          // SAFETY: first is made from the whole slice, and i is less than values.len(), so
          // first.add(i) and first.add(i - 1) are in the slice
          unsafe { *first.add(i) += *first.add(i - 1) };
      }
  }

  #[cfg(test)]
  mod tests {
      use super::running_sum;

      #[test]
      fn sums() {
          let mut values = [1, 2, 3, 4];
          running_sum(&mut values);
          assert_eq!(values, [1, 3, 6, 10]);
      }
  }
  RS
  cargo build
```

```task
id: hits
title: Count through a shared reference
goal: |
  `~/lab/hits` is a library with `Hits`, a counter whose `hit` takes `&self`, so every part of a program holding a `&Hits` can count. `hit` writes through a pointer made from `&raw const self.count`, and the crate's test, in `src/lib.rs`, passes with `cargo test`. `cargo +nightly miri test` stops on it: the bytes behind a shared reference are immutable.

  Make the count an `UnsafeCell<u64>`, and read and write it through `get()`, with a `SAFETY` comment on each `unsafe` block. Keep `Hits::default()`, `hit` and `count` as they are called now, and keep the crate's test.
hints:
  - "`UnsafeCell::get(&self)` returns a `*mut u64`, from a shared reference."
  - "`#[derive(Default)]` works on a struct with an `UnsafeCell<u64>`: it starts at 0. So does `Debug`."
  - "`UnsafeCell` makes `Hits` `!Sync`, so it can't be shared between threads, and nothing holds a reference to the count. That's what each `SAFETY` comment can say."
folder: /home/learner/lab/hits
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/hits/Cargo.toml ]; then
    pkg /home/learner/lab/hits
    cat > /home/learner/lab/hits/src/lib.rs <<'RS'
  #![warn(clippy::undocumented_unsafe_blocks)]

  /// Counts hits through a shared reference, so every part of a program holding a `&Hits` can
  /// count one.
  #[derive(Debug, Default)]
  pub struct Hits {
      count: u64,
  }

  impl Hits {
      /// Counts one hit.
      pub fn hit(&self) {
          let p = (&raw const self.count).cast_mut();
          // SAFETY: nothing else reads or writes count while this adds one to it
          unsafe { *p += 1 };
      }

      /// The hits counted so far.
      pub fn count(&self) -> u64 {
          self.count
      }
  }

  #[cfg(test)]
  mod tests {
      use super::Hits;

      #[test]
      fn counts_through_shared_references() {
          let hits = Hits::default();
          let (a, b) = (&hits, &hits);
          a.hit();
          b.hit();
          a.hit();
          assert_eq!(hits.count(), 3);
      }
  }
  RS
  fi
checks:
  - name: Hits counts through any number of shared references
    run: |
      sy-test /home/learner/lab/hits <<'RS'
      use hits::Hits;

      #[test]
      fn counts() {
          let hits = Hits::default();
          assert_eq!(hits.count(), 0);
          let refs = [&hits, &hits, &hits];
          for r in refs {
              r.hit();
              r.hit();
          }
          assert_eq!(hits.count(), 6);
      }
      RS
    expect: ok
    timeout: 120
  - name: The crate's test passes under Miri
    run: |
      cd /home/learner/lab/hits && cargo +nightly miri test -q --lib 2>&1 | grep -c -E '^test result: ok\. [1-9]'
    expect: "1"
    timeout: 300
  - name: The count is an UnsafeCell, and no pointer is cast to mut
    run: grep -q 'UnsafeCell<u64>' /home/learner/lab/hits/src/lib.rs && grep -c 'cast_mut' /home/learner/lab/hits/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/hits
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/hits
  cat > src/lib.rs <<'RS'
  #![warn(clippy::undocumented_unsafe_blocks)]

  use std::cell::UnsafeCell;

  /// Counts hits through a shared reference, so every part of a program holding a `&Hits` can
  /// count one.
  #[derive(Debug, Default)]
  pub struct Hits {
      count: UnsafeCell<u64>,
  }

  impl Hits {
      /// Counts one hit.
      pub fn hit(&self) {
          // SAFETY: UnsafeCell makes Hits !Sync, so only this thread can reach count, and no
          // reference to it is ever handed out, so nothing else reads or writes it during the add
          unsafe { *self.count.get() += 1 };
      }

      /// The hits counted so far.
      pub fn count(&self) -> u64 {
          // SAFETY: as in hit, nothing else writes count on this thread while it's read
          unsafe { *self.count.get() }
      }
  }

  #[cfg(test)]
  mod tests {
      use super::Hits;

      #[test]
      fn counts_through_shared_references() {
          let hits = Hits::default();
          let (a, b) = (&hits, &hits);
          a.hit();
          b.hit();
          a.hit();
          assert_eq!(hits.count(), 3);
      }
  }
  RS
  cargo build
```
