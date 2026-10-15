---
id: borrow-checker-limits
title: "Borrow checker limits"
summary: "The borrow checker rejects some programs that are safe, and accepts some `unsafe` ones that aren't. This lesson borrows fields of a struct apart and sees the same borrows fail through methods, splits a slice with `split_at_mut`, `get_disjoint_mut` and slice patterns, sees a returned borrow keep a value mutably borrowed, works round the get-or-insert problem with `entry` and `contains_key`, and watches Miri catch a lifetime made out of a raw pointer that the checker couldn't."
minutes: 45
objectives:
  - "Borrow disjoint fields of a struct at once, and split a borrow inside a method when callers need two"
  - "Take two `&mut`s into one slice with `split_at_mut`, `get_disjoint_mut` or a slice pattern"
  - "Explain why a function that returns a borrow it found, or inserts and returns another, is rejected, and write it with `entry` or `contains_key`"
  - "Recognise an unbounded lifetime from a raw pointer, and bound it with elision at the function boundary"
sources:
  - title: "The Rustonomicon, Splitting Borrows"
    url: https://doc.rust-lang.org/nomicon/borrow-splitting.html
  - title: "The Rustonomicon, Limits of Lifetimes"
    url: https://doc.rust-lang.org/nomicon/lifetime-mismatch.html
  - title: "The Rustonomicon, Unbounded Lifetimes"
    url: https://doc.rust-lang.org/nomicon/unbounded-lifetimes.html
resources:
  - title: "Primitive type slice: split_at_mut"
    url: https://doc.rust-lang.org/std/primitive.slice.html#method.split_at_mut
    kind: reference
    note: "The slice methods that hand out several `&mut`s at once, each checking at run time what the borrow checker can't: `split_at_mut`, `split_first_mut`, `split_last_mut`, `chunks_mut` and `get_disjoint_mut`."
---

## What the checker can see

The borrow checker accepts some programs that are safe, rejects others that are just as safe, and in `unsafe` code can't help at all. The Rustonomicon: "The borrow checker (a.k.a. borrowck) understands some basic stuff, but will fall over pretty easily." This lesson goes through where it falls over, and the usual way round each. `~/lab/limits` is a binary for trying them.

Fields of a struct are the case it handles. "It does understand structs sufficiently to know that it’s possible to borrow disjoint fields of a struct simultaneously":

```console runnable
$ cargo new limits
    Creating binary (application) `limits` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
struct Foo {
    a: i32,
    b: i32,
    c: i32,
}

fn main() {
    let mut x = Foo { a: 0, b: 0, c: 0 };
    let a = &mut x.a;
    let b = &mut x.b;
    let c = &x.c;
    *b += 1;
    let c2 = &x.c;
    *a += 10;
    println!("{} {} {} {}", a, b, c, c2);
}
$ cargo run -q
10 1 0 0
```

- `a` and `b` are `&mut`s to two fields of `x` at once, and `c` and `c2` are `&`s to a third. None overlaps, so all four are allowed.
- `*b += 1` and `*a += 10` change `x.b` and `x.a`: `10 1 0 0`.

## Fields behind methods

The same two borrows through methods are rejected:

```console runnable
$ cat src/main.rs
struct Stats {
    hits: u32,
    misses: u32,
}

impl Stats {
    fn hits_mut(&mut self) -> &mut u32 {
        &mut self.hits
    }

    fn misses_mut(&mut self) -> &mut u32 {
        &mut self.misses
    }
}

fn main() {
    let mut stats = Stats { hits: 0, misses: 0 };
    let hits = stats.hits_mut();
    let misses = stats.misses_mut();
    *hits += 2;
    *misses += 1;
    println!("{} {}", stats.hits, stats.misses);
}
$ cargo build -q
error[E0499]: cannot borrow `stats` as mutable more than once at a time
  --> src/main.rs:19:18
   |
18 |     let hits = stats.hits_mut();
   |                ----- first mutable borrow occurs here
19 |     let misses = stats.misses_mut();
   |                  ^^^^^ second mutable borrow occurs here
20 |     *hits += 2;
   |     ---------- first borrow later used here

For more information about this error, try `rustc --explain E0499`.
error: could not compile `limits` (bin "limits") due to 1 previous error
```

- `hits_mut(&mut self)` borrows all of `stats` mutably, whatever it returns: a signature says what's borrowed, not which field the body uses.
- So `misses_mut` is a second mutable borrow of `stats` while the first is still in use: E0499, "cannot borrow `stats` as mutable more than once at a time".

The way round is one method that splits the borrow itself, inside its body, where the checker sees the fields:

```console runnable
$ cat src/main.rs
struct Stats {
    hits: u32,
    misses: u32,
}

impl Stats {
    fn counts_mut(&mut self) -> (&mut u32, &mut u32) {
        (&mut self.hits, &mut self.misses)
    }
}

fn main() {
    let mut stats = Stats { hits: 0, misses: 0 };
    let (hits, misses) = stats.counts_mut();
    *hits += 2;
    *misses += 1;
    println!("{} {}", stats.hits, stats.misses);
}
$ cargo run -q
2 1
```

- `counts_mut` returns `(&mut self.hits, &mut self.misses)`: two disjoint field borrows, made where the checker can see they are.
- Both are used together: `2 1`.

## Elements of a slice

The checker doesn't tell elements of an array or slice apart at all. "However borrowck doesn’t understand arrays or slices in any way, so this doesn’t work":

```console runnable
$ cat src/main.rs
fn main() {
    let mut x = [1, 2, 3];
    let a = &mut x[0];
    let b = &mut x[1];
    println!("{} {}", a, b);
}
$ cargo build -q
error[E0499]: cannot borrow `x[_]` as mutable more than once at a time
 --> src/main.rs:4:13
  |
3 |     let a = &mut x[0];
  |             --------- first mutable borrow occurs here
4 |     let b = &mut x[1];
  |             ^^^^^^^^^ second mutable borrow occurs here
5 |     println!("{} {}", a, b);
  |                       - first borrow later used here
  |
  = help: use `.split_at_mut(position)` to obtain two mutable non-overlapping sub-slices

For more information about this error, try `rustc --explain E0499`.
error: could not compile `limits` (bin "limits") due to 1 previous error
```

- `x[0]` and `x[1]` are different elements, but the error calls both `x[_]`: E0499, "cannot borrow `x[_]` as mutable more than once at a time".
- The help names one way out: "use `.split_at_mut(position)` to obtain two mutable non-overlapping sub-slices".

The standard library has several. Each checks at run time what the borrow checker can't see at compile time, and is implemented with `unsafe` inside:

```console runnable
$ cat src/main.rs
fn main() {
    let mut v = [1, 0, 3, 0, 5, 6];
    let (left, right) = v.split_at_mut(2);
    left[1] = 2;
    right[1] = 4;
    println!("{v:?}");

    if let Ok([a, b]) = v.get_disjoint_mut([0, 5]) {
        std::mem::swap(a, b);
    }
    println!("{v:?}");
    println!("{:?}", v.get_disjoint_mut([1, 1]).err());
    println!("{:?}", v.get_disjoint_mut([0, 9]).err());

    let [first, .., last] = &mut v;
    *first += 100;
    *last += 100;
    println!("{v:?}");
}
$ cargo run -q
[1, 2, 3, 4, 5, 6]
[6, 2, 3, 4, 5, 1]
Some(OverlappingIndices)
Some(IndexOutOfBounds)
[106, 2, 3, 4, 5, 101]
```

- `split_at_mut(2)` "Divides one mutable slice into two at an index": `left` is `[1, 0]` and `right` is the rest, and both can be changed at once. The Rustonomicon shows its implementation, two `from_raw_parts_mut` calls on raw pointers: "Intuitively we know this is safe because the slices don’t overlap, and therefore alias. However the implementation requires some unsafety".
- `get_disjoint_mut([0, 5])` "Returns mutable references to many indices at once", as an array: `Ok([a, b])`. `mem::swap` swaps the first and last.
- It "Returns an error if any index is out-of-bounds, or if there are overlapping indices": `[1, 1]` gives `OverlappingIndices`, and `[0, 9]` `IndexOutOfBounds`.
- For an array whose length is known, a slice pattern borrows its elements apart: `let [first, .., last] = &mut v` gives two `&mut`s, and needs no check at run time.

The second task of this lesson is a transfer between two elements of a `Vec`.

## A borrow returned from a method

A method that takes `&mut self` and returns a `&Self` keeps the mutable borrow alive as long as the result:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Foo;

impl Foo {
    fn mutate_and_share(&mut self) -> &Self {
        &*self
    }
    fn share(&self) {}
}

fn main() {
    let mut foo = Foo;
    let loan = foo.mutate_and_share();
    foo.share();
    println!("{:?}", loan);
}
$ cargo build -q
error[E0502]: cannot borrow `foo` as immutable because it is also borrowed as mutable
  --> src/main.rs:14:5
   |
13 |     let loan = foo.mutate_and_share();
   |                --- mutable borrow occurs here
14 |     foo.share();
   |     ^^^ immutable borrow occurs here
15 |     println!("{:?}", loan);
   |                      ---- mutable borrow later used here

For more information about this error, try `rustc --explain E0502`.
error: could not compile `limits` (bin "limits") due to 1 previous error
```

- `mutate_and_share` returns a shared reference, so `foo.share()` looks fine: E0502, "cannot borrow `foo` as immutable because it is also borrowed as mutable".
- Elision gives the result the lifetime of the `&mut self`. As long as `loan` is used, `foo` is borrowed mutably, and nothing else can borrow it. The Rustonomicon: "This program is clearly correct according to the reference semantics we actually care about, but the lifetime system is too coarse-grained to handle that."
- A signature can't say that `self` is borrowed mutably only for the call, and shared after it. The way round is to split the method in two: one that mutates and returns nothing, and one that takes `&self` and returns the reference.

This is the same rule as lesson 1's `&'a mut self`: the mutable borrow lasts as long as the lifetime it's tied to.

## Get it, or insert it

The best known case is a function that returns a reference it found, or inserts a value and returns a reference to that. The Rustonomicon's `get_default`:

```console runnable
$ cat src/main.rs
use std::collections::HashMap;
use std::hash::Hash;

fn get_default<'m, K, V>(map: &'m mut HashMap<K, V>, key: K) -> &'m mut V
where
    K: Clone + Eq + Hash,
    V: Default,
{
    match map.get_mut(&key) {
        Some(value) => value,
        None => {
            map.insert(key.clone(), V::default());
            map.get_mut(&key).unwrap()
        }
    }
}

fn main() {
    let mut counts: HashMap<&str, u32> = HashMap::new();
    *get_default(&mut counts, "a") += 1;
    println!("{counts:?}");
}
$ cargo build -q
error[E0499]: cannot borrow `*map` as mutable more than once at a time
  --> src/main.rs:12:13
   |
 4 |   fn get_default<'m, K, V>(map: &'m mut HashMap<K, V>, key: K) -> &'m mut V
   |                  -- lifetime `'m` defined here
...
 9 |       match map.get_mut(&key) {
   |       -     --- first mutable borrow occurs here
   |  _____|
   | |
10 | |         Some(value) => value,
11 | |         None => {
12 | |             map.insert(key.clone(), V::default());
   | |             ^^^ second mutable borrow occurs here
...  |
15 | |     }
   | |_____- returning this value requires that `*map` is borrowed for `'m`

error[E0499]: cannot borrow `*map` as mutable more than once at a time
  --> src/main.rs:13:13
   |
 4 |   fn get_default<'m, K, V>(map: &'m mut HashMap<K, V>, key: K) -> &'m mut V
   |                  -- lifetime `'m` defined here
...
 9 |       match map.get_mut(&key) {
   |       -     --- first mutable borrow occurs here
   |  _____|
   | |
10 | |         Some(value) => value,
11 | |         None => {
12 | |             map.insert(key.clone(), V::default());
13 | |             map.get_mut(&key).unwrap()
   | |             ^^^ second mutable borrow occurs here
14 | |         }
15 | |     }
   | |_____- returning this value requires that `*map` is borrowed for `'m`

For more information about this error, try `rustc --explain E0499`.
error: could not compile `limits` (bin "limits") due to 2 previous errors
```

- `match map.get_mut(&key)` borrows `*map` mutably. In the `Some` arm, the borrow is returned, so it must last for `'m`, the whole of the caller's borrow: "returning this value requires that `*map` is borrowed for `'m`".
- The checker then holds the borrow for `'m` on every path, including the `None` arm, where nothing was returned. So `map.insert` and the second `get_mut` are E0499.
- The Rustonomicon: "Rust sees that a variable, map, is borrowed twice, and can not infer that the first borrow ceases to be needed before the second one occurs. This is caused by Rust conservatively falling back to using a whole scope for the first borrow. This will eventually get fixed." It hasn't been yet, on 1.99.

For a map, the `entry` API does it in one borrow. `Entry` is "A view into a single entry in a map, which may either be vacant or occupied":

```console runnable
$ cat src/main.rs
use std::collections::HashMap;
use std::hash::Hash;

fn get_default<K, V>(map: &mut HashMap<K, V>, key: K) -> &mut V
where
    K: Eq + Hash,
    V: Default,
{
    map.entry(key).or_default()
}

fn main() {
    let mut counts: HashMap<&str, u32> = HashMap::new();
    for word in "a b a c a".split(' ') {
        *get_default(&mut counts, word) += 1;
    }
    let mut counts: Vec<_> = counts.into_iter().collect();
    counts.sort();
    println!("{counts:?}");
}
$ cargo run -q
[("a", 3), ("b", 1), ("c", 1)]
```

- `map.entry(key)` takes one mutable borrow of `map`, and `or_default()` "Ensures a value is in the entry by inserting the default value if empty, and returns a mutable reference to the value in the entry".
- The signature needs no named lifetime now: the result borrows `map`, by elision. `K: Clone` is gone too, since the key is used once.
- `a` was counted three times: `[("a", 3), ("b", 1), ("c", 1)]`.

`entry` takes the key by value, so a `String` key is made on every call, even when it's there. Where that matters, the other way round is to ask first, with `contains_key`, which keeps no borrow, insert if needed, and then make the one `get_mut` whose result is returned. The first task of this lesson is this function on a struct.

## Lifetimes from nowhere

In `unsafe` code, the checker can be given a lifetime that means nothing. The Rustonomicon: "Unsafe code can often end up producing references or lifetimes out of thin air. Such lifetimes come into the world as unbounded. The most common source of this is taking a reference to a dereferenced raw pointer". Its example compiles:

```console runnable
$ cat src/main.rs
fn get_str<'a>(s: *const String) -> &'a str {
    unsafe { &*s }
}

fn main() {
    let soon_dropped = String::from("hello");
    let dangling = get_str(&soon_dropped);
    drop(soon_dropped);
    println!("Invalid str: {}", dangling);
}
$ cargo build -q
```

- `get_str<'a>` takes a raw pointer and returns a `&'a str`. Nothing ties `'a` to the pointer: "any output lifetimes that don’t derive from inputs are unbounded". It "becomes as big as context demands".
- So `dangling` can be used after `soon_dropped` is dropped, and `cargo build` prints nothing: no error, no warning.
- Running it reads freed memory, which is **undefined behaviour**: the program may print garbage, crash, or seem to work.

Miri, an interpreter for Rust's intermediate code that the next module uses, runs the program and checks every memory access. It catches it:

```console runnable
$ cargo +nightly miri run -q
error: Undefined Behavior: constructing invalid value of type &str: encountered a dangling reference (use-after-free)
    --> /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/fmt/mod.rs:2872:71
     |
2872 |             fn fmt(&self, f: &mut Formatter<'_>) -> Result { $tr::fmt(&**self, f) }
     |                                                                       ^^^^^^^ Undefined Behavior occurred here
...
2882 | fmt_refs! { Debug, Display, Octal, Binary, LowerHex, UpperHex, LowerExp, UpperExp }
     | ----------------------------------------------------------------------------------- in this macro invocation
     |
     = help: this indicates a bug in the program: it performed an invalid operation, and caused Undefined Behavior
     = help: see https://doc.rust-lang.org/nightly/reference/behavior-considered-undefined.html for further information
     = note: stack backtrace:
             0: <&str as std::fmt::Display>::fmt
                 at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/fmt/mod.rs:2872:71: 2872:78
             1: core::fmt::rt::Argument::<'_>::fmt
                 at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/fmt/rt.rs:152:76: 152:95
             2: std::fmt::write
                 at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/fmt/mod.rs:1685:17: 1687:80
             3: core::io::write::default_write_fmt::<std::io::StdoutLock<'_>>
                 at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/io/write.rs:402:11: 402:40
             4: <std::io::StdoutLock<'_> as std::io::Write>::write_fmt
                 at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/io/write.rs:335:13: 335:42
             5: <&std::io::Stdout as std::io::Write>::write_fmt
                 at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/io/stdio.rs:870:9: 870:36
             6: <std::io::Stdout as std::io::Write>::write_fmt
                 at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/io/stdio.rs:844:9: 844:33
             7: std::io::stdio::print_to::<std::io::Stdout>
                 at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/io/stdio.rs:1208:21: 1208:47
             8: std::io::_print
                 at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/io/stdio.rs:1316:5: 1316:37
             9: main
                 at /home/learner/.rustup/toolchains/nightly-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/macros.rs:148:9: 148:62
     = note: this error originates in the macro `fmt_refs` (in Nightly builds, run with -Z macro-backtrace for more info)

note: some details are omitted, run with `MIRIFLAGS=-Zmiri-backtrace=full` for a verbose backtrace

error: aborting due to 1 previous error
```

The fix the Rustonomicon gives: "The easiest way to avoid unbounded lifetimes is to use lifetime elision at the function boundary. If an output lifetime is elided, then it must be bounded by an input lifetime."

```console runnable
$ cat src/main.rs
fn get_str(s: &String) -> &str {
    let ptr: *const String = s;
    unsafe { &*ptr }
}

fn main() {
    let soon_dropped = String::from("hello");
    let dangling = get_str(&soon_dropped);
    drop(soon_dropped);
    println!("Invalid str: {}", dangling);
}
$ cargo build -q
error[E0505]: cannot move out of `soon_dropped` because it is borrowed
  --> src/main.rs:9:10
   |
 7 |     let soon_dropped = String::from("hello");
   |         ------------ binding `soon_dropped` declared here
 8 |     let dangling = get_str(&soon_dropped);
   |                            ------------- borrow of `soon_dropped` occurs here
 9 |     drop(soon_dropped);
   |          ^^^^^^^^^^^^ move out of `soon_dropped` occurs here
10 |     println!("Invalid str: {}", dangling);
   |                                 -------- borrow later used here
   |
help: consider cloning the value if the performance cost is acceptable
   |
 8 |     let dangling = get_str(&soon_dropped.clone());
   |                                         ++++++++

For more information about this error, try `rustc --explain E0505`.
error: could not compile `limits` (bin "limits") due to 1 previous error
```

- `get_str(s: &String) -> &str`: the result has the input's lifetime, by elision. The body still goes through a raw pointer, but the signature is what the caller is checked against.
- `drop(soon_dropped)` while `dangling` is still to be used is now an error: E0505, "cannot move out of `soon_dropped` because it is borrowed".
- "Of course it might be bounded by the wrong lifetime, but this will usually just cause a compiler error, rather than allow memory safety to be trivially violated."

## Check yourself

```quiz
id: fields
question: "`let a = &mut x.a; let b = &mut x.b;` compiles. Why doesn't `let a = x.a_mut(); let b = x.b_mut();`?"
options:
  - text: "Each method takes `&mut self`, a borrow of all of `x`, whatever field it returns"
    correct: true
  - text: "Methods can't return `&mut` to a field"
    why: "Each one can on its own. Two at once is what's rejected."
  - text: "`a` and `b` have to be used in the order they were made"
    why: "The error was E0499, a second mutable borrow of `stats` while the first was still in use."
explain: "A signature says what's borrowed. The checker splits field borrows only where it sees the fields, as in `counts_mut`'s body."
```

```quiz
id: slices
question: "Which takes two `&mut`s to elements of one slice `v`?"
options:
  - text: "`v.get_disjoint_mut([i, j])`"
    correct: true
  - text: "`(&mut v[i], &mut v[j])`"
    why: "The checker doesn't tell elements apart: E0499, \"cannot borrow `x[_]` as mutable more than once at a time\"."
  - text: "`(v.get_mut(i), v.get_mut(j))`"
    why: "Each `get_mut` borrows all of `v` mutably, so it's the same E0499."
explain: "It checks at run time that the indices are in bounds and don't overlap, and returns an error if not."
```

```quiz
id: overlap
question: "What does `v.get_disjoint_mut([1, 1])` return?"
options:
  - text: "An error: the indices overlap"
    correct: true
  - text: "Two `&mut`s to the same element"
    why: "That's what it exists to prevent: it returned `OverlappingIndices`."
  - text: "It panics"
    why: "It returns a `Result`. `split_at_mut` is the one that panics, on an index past the end."
explain: "\"Returns an error if any index is out-of-bounds, or if there are overlapping indices.\""
```

```quiz
id: mutate-share
question: "`fn mutate_and_share(&mut self) -> &Self`. Why is `foo.share()` rejected while `loan` is still to be used?"
options:
  - text: "The result has the lifetime of the `&mut self`, so `foo` stays mutably borrowed as long as `loan` is used"
    correct: true
  - text: "A shared reference can't be made from a mutable one"
    why: "`&*self` made one. The problem is how long the mutable borrow lasts."
  - text: "`share` takes `&mut self` too"
    why: "It takes `&self`: E0502, an immutable borrow while a mutable one is live."
explain: "\"the lifetime system is too coarse-grained to handle that\"."
```

```quiz
id: get-or-insert
question: "In `get_default`, why is `map.insert` in the `None` arm rejected, though nothing was found?"
options:
  - text: "The `Some` arm returns the borrow, so it must last for `'m`, and the checker holds it that long on every path"
    correct: true
  - text: "`get_mut` borrows the map until the end of the function, whatever happens to its result"
    why: "Only because the result can be returned. A `get_mut` whose result is never returned ends at its last use."
  - text: "`insert` can't be called inside a `match`"
    why: "It can. The first borrow is what's still live."
explain: "\"This is caused by Rust conservatively falling back to using a whole scope for the first borrow.\""
```

```quiz
id: entry
question: "What does `map.entry(key).or_default()` return?"
options:
  - text: "A `&mut V` to the value that was there, or to a default inserted for the key"
    correct: true
  - text: "The value, copied out of the map"
    why: "It returns a reference: `*get_default(&mut counts, word) += 1` changed the count in the map."
  - text: "`Some(&mut V)` if the key was there, `None` if it was inserted"
    why: "It returns a reference either way, which is why one call can replace the find-or-insert."
explain: "It \"Ensures a value is in the entry by inserting the default value if empty, and returns a mutable reference to the value in the entry\"."
```

```quiz
id: unbounded
question: "`fn get_str<'a>(s: *const String) -> &'a str { unsafe { &*s } }`. What's wrong with it?"
options:
  - text: "`'a` comes from no input, so it's unbounded: the caller can keep the `&str` after the `String` is gone"
    correct: true
  - text: "It doesn't compile: `'a` isn't used in an argument"
    why: "It compiled, and so did `main`, which used the result after a `drop`."
  - text: "Nothing: the `unsafe` block makes it sound"
    why: "`unsafe` turns off checks, it doesn't make the code right. Miri found the read of freed memory."
explain: "\"any output lifetimes that don’t derive from inputs are unbounded\"."
```

```quiz
id: bound
question: "How does the Rustonomicon suggest bounding a lifetime that comes from a raw pointer?"
options:
  - text: "Elide it at the function boundary, so it's tied to an input reference"
    correct: true
  - text: "Write `'static`"
    why: "\"Almost no reference is 'static, so this is probably wrong.\""
  - text: "Run the program under Miri"
    why: "Miri finds the bug in a run that hits it. Bounding the lifetime makes the compiler reject the misuse every time."
explain: "\"If an output lifetime is elided, then it must be bounded by an input lifetime.\""
```

```command
id: explain
question: "Read the compiler's explanation of the error that the bounded `get_str` gave `drop(soon_dropped)`."
accept: [rustc --explain E0505]
pattern: '^rustc --explain[ =]E0505$'
placeholder: rustc …
```

## Practice

```task
id: tally
title: Get it, or insert it
goal: |
  `~/lab/tally` is a library with `Tally`, which reads a text a word at a time and keeps, for each word, how many times it was read and where it was first read, as the number of words read before it. `stats_for(word)` gives a word's stats to change, making them, with a count of 0, the first time a word is asked for.

  `stats_for` doesn't compile: it returns the stats it finds, or inserts new ones, and the borrow checker treats the first `get_mut` as lasting through the insert. Make it compile, with the same behaviour. A word that's already in the tally must not change where it was first read.
hints:
  - "The returned borrow must last as long as the `&mut self`, so the checker extends the `get_mut`'s borrow to the whole function, including the path that doesn't return it."
  - "`self.words.entry(...)` is one borrow that finds or inserts: `.or_insert(...)` returns the `&mut` to the value either way. It takes the key by value, a `String`."
  - "Or ask first, without keeping a borrow: `if !self.words.contains_key(word) { ...insert... }`, then one `get_mut` that's returned."
folder: /home/learner/lab/tally
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/tally/Cargo.toml ]; then
    pkg /home/learner/lab/tally
    cat > /home/learner/lab/tally/src/lib.rs <<'RS'
  use std::collections::HashMap;

  /// How many times a word was read, and how many words were read before it was first read.
  #[derive(Debug, Clone, Copy, PartialEq, Eq)]
  pub struct WordStats {
      pub count: u32,
      pub first: usize,
  }

  /// The stats of each word of a text, read a word at a time.
  #[derive(Default)]
  pub struct Tally {
      words: HashMap<String, WordStats>,
      read: usize,
  }

  impl Tally {
      /// The stats for `word`, made with a count of 0 the first time it's asked for.
      pub fn stats_for(&mut self, word: &str) -> &mut WordStats {
          if let Some(stats) = self.words.get_mut(word) {
              return stats;
          }
          let first = self.read;
          self.words
              .insert(word.to_string(), WordStats { count: 0, first });
          self.words.get_mut(word).unwrap()
      }

      /// Reads each word of `text`, counting it.
      pub fn read(&mut self, text: &str) {
          for word in text.split_whitespace() {
              self.stats_for(word).count += 1;
              self.read += 1;
          }
      }

      pub fn get(&self, word: &str) -> Option<WordStats> {
          self.words.get(word).copied()
      }
  }
  RS
  fi
checks:
  - name: Words are counted, and keep where they were first read
    run: |
      sy-test /home/learner/lab/tally <<'RS'
      use tally::{Tally, WordStats};

      fn stats(count: u32, first: usize) -> Option<WordStats> {
          Some(WordStats { count, first })
      }

      #[test]
      fn counts_words() {
          let mut tally = Tally::default();
          tally.read("the cat saw the dog");
          assert_eq!(tally.get("the"), stats(2, 0));
          assert_eq!(tally.get("cat"), stats(1, 1));
          assert_eq!(tally.get("dog"), stats(1, 4));
          assert_eq!(tally.get("owl"), None);
          tally.read("a dog");
          assert_eq!(tally.get("a"), stats(1, 5));
          assert_eq!(tally.get("dog"), stats(2, 4));
      }

      #[test]
      fn stats_for_makes_and_finds() {
          let mut tally = Tally::default();
          tally.read("one two");
          let owl = tally.stats_for("owl");
          assert_eq!(*owl, WordStats { count: 0, first: 2 });
          owl.count += 5;
          tally.read("owl");
          assert_eq!(tally.get("owl"), stats(6, 2));
          assert_eq!(tally.stats_for("one").first, 0);
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/tally
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/tally
  cat > src/lib.rs <<'RS'
  use std::collections::HashMap;

  /// How many times a word was read, and how many words were read before it was first read.
  #[derive(Debug, Clone, Copy, PartialEq, Eq)]
  pub struct WordStats {
      pub count: u32,
      pub first: usize,
  }

  /// The stats of each word of a text, read a word at a time.
  #[derive(Default)]
  pub struct Tally {
      words: HashMap<String, WordStats>,
      read: usize,
  }

  impl Tally {
      /// The stats for `word`, made with a count of 0 the first time it's asked for.
      pub fn stats_for(&mut self, word: &str) -> &mut WordStats {
          if !self.words.contains_key(word) {
              let first = self.read;
              self.words
                  .insert(word.to_string(), WordStats { count: 0, first });
          }
          self.words.get_mut(word).unwrap()
      }

      /// Reads each word of `text`, counting it.
      pub fn read(&mut self, text: &str) {
          for word in text.split_whitespace() {
              self.stats_for(word).count += 1;
              self.read += 1;
          }
      }

      pub fn get(&self, word: &str) -> Option<WordStats> {
          self.words.get(word).copied()
      }
  }
  RS
  cargo build
```

```task
id: ledger
title: Two accounts at once
goal: |
  `~/lab/ledger` is a library with `Ledger`, a list of accounts, each with a balance in cents and a history of the amounts that went in and out. `transfer(from, to, cents)` moves money from one account to another, recording `-cents` in the first's history and `cents` in the second's.

  `transfer` doesn't compile: it takes a `&mut` to two elements of the same `Vec`. Make it compile, and return:

  - `Err(TransferError::NoAccount(i))` when there's no account `i`: `from`, if it's missing, or else `to`;
  - `Err(TransferError::SameAccount)` when `from` and `to` are the same;
  - `Err(TransferError::Insufficient)` when `from` has less than `cents`.

  A transfer that fails changes nothing. No account may be cloned.
hints:
  - "The borrow checker doesn't tell `self.accounts[from]` from `self.accounts[to]`: both borrow `self.accounts`."
  - "`self.accounts.get_disjoint_mut([from, to])` returns both `&mut`s at once, `Ok([source, target])`, or an error when the indices overlap or one is out of range."
  - "Check that both indices exist first, so that the error from `get_disjoint_mut` can only mean they're the same."
folder: /home/learner/lab/ledger
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/ledger/Cargo.toml ]; then
    pkg /home/learner/lab/ledger
    cat > /home/learner/lab/ledger/src/lib.rs <<'RS'
  /// An account: its owner, its balance in cents, and each amount that went in or out.
  #[derive(Debug, Clone, PartialEq, Eq)]
  pub struct Account {
      pub owner: String,
      pub balance: u64,
      pub history: Vec<i64>,
  }

  #[derive(Debug, PartialEq, Eq)]
  pub enum TransferError {
      NoAccount(usize),
      SameAccount,
      Insufficient,
  }

  pub struct Ledger {
      accounts: Vec<Account>,
  }

  impl Ledger {
      pub fn new(accounts: Vec<Account>) -> Ledger {
          Ledger { accounts }
      }

      pub fn account(&self, i: usize) -> Option<&Account> {
          self.accounts.get(i)
      }

      /// Moves `cents` from account `from` to account `to`, recording it in both histories.
      pub fn transfer(&mut self, from: usize, to: usize, cents: u64) -> Result<(), TransferError> {
          let source = self
              .accounts
              .get_mut(from)
              .ok_or(TransferError::NoAccount(from))?;
          let target = self
              .accounts
              .get_mut(to)
              .ok_or(TransferError::NoAccount(to))?;
          if source.balance < cents {
              return Err(TransferError::Insufficient);
          }
          source.balance -= cents;
          source.history.push(-(cents as i64));
          target.balance += cents;
          target.history.push(cents as i64);
          Ok(())
      }
  }
  RS
  fi
checks:
  - name: Transfers move money, and failed ones change nothing
    run: |
      sy-test /home/learner/lab/ledger <<'RS'
      use ledger::{Account, Ledger, TransferError};

      fn ledger() -> Ledger {
          let account = |owner: &str, balance| Account {
              owner: owner.to_string(),
              balance,
              history: Vec::new(),
          };
          Ledger::new(vec![account("ana", 500), account("bo", 100), account("cy", 0)])
      }

      fn balances(ledger: &Ledger) -> Vec<u64> {
          (0..3).map(|i| ledger.account(i).unwrap().balance).collect()
      }

      #[test]
      fn transfers() {
          let mut ledger = ledger();
          assert_eq!(ledger.transfer(0, 2, 120), Ok(()));
          assert_eq!(ledger.transfer(1, 2, 100), Ok(()));
          assert_eq!(balances(&ledger), [380, 0, 220]);
          assert_eq!(ledger.account(0).unwrap().history, [-120]);
          assert_eq!(ledger.account(2).unwrap().history, [120, 100]);
      }

      #[test]
      fn failures_change_nothing() {
          let mut ledger = ledger();
          assert_eq!(ledger.transfer(1, 0, 101), Err(TransferError::Insufficient));
          assert_eq!(ledger.transfer(1, 1, 10), Err(TransferError::SameAccount));
          assert_eq!(ledger.transfer(7, 0, 10), Err(TransferError::NoAccount(7)));
          assert_eq!(ledger.transfer(0, 9, 10), Err(TransferError::NoAccount(9)));
          assert_eq!(ledger.transfer(8, 9, 10), Err(TransferError::NoAccount(8)));
          assert_eq!(ledger.transfer(5, 5, 10), Err(TransferError::NoAccount(5)));
          assert_eq!(balances(&ledger), [500, 100, 0]);
          assert!(ledger.account(1).unwrap().history.is_empty());
      }
      RS
    expect: ok
    timeout: 120
  - name: No account is cloned
    run: grep -c -E '\.(clone|to_owned)\(' /home/learner/lab/ledger/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/ledger
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/ledger
  cat > src/lib.rs <<'RS'
  /// An account: its owner, its balance in cents, and each amount that went in or out.
  #[derive(Debug, Clone, PartialEq, Eq)]
  pub struct Account {
      pub owner: String,
      pub balance: u64,
      pub history: Vec<i64>,
  }

  #[derive(Debug, PartialEq, Eq)]
  pub enum TransferError {
      NoAccount(usize),
      SameAccount,
      Insufficient,
  }

  pub struct Ledger {
      accounts: Vec<Account>,
  }

  impl Ledger {
      pub fn new(accounts: Vec<Account>) -> Ledger {
          Ledger { accounts }
      }

      pub fn account(&self, i: usize) -> Option<&Account> {
          self.accounts.get(i)
      }

      /// Moves `cents` from account `from` to account `to`, recording it in both histories.
      pub fn transfer(&mut self, from: usize, to: usize, cents: u64) -> Result<(), TransferError> {
          for i in [from, to] {
              if i >= self.accounts.len() {
                  return Err(TransferError::NoAccount(i));
              }
          }
          let [source, target] = self
              .accounts
              .get_disjoint_mut([from, to])
              .map_err(|_| TransferError::SameAccount)?;
          if source.balance < cents {
              return Err(TransferError::Insufficient);
          }
          source.balance -= cents;
          source.history.push(-(cents as i64));
          target.balance += cents;
          target.history.push(cents as i64);
          Ok(())
      }
  }
  RS
  cargo build
```
