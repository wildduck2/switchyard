---
id: more-iterator-tools
title: "More iterator tools"
summary: "`Iterator` is one trait among several in `std::iter`. This lesson takes items from the back with `DoubleEndedIterator`, asks how many are left with `size_hint` and `ExactSizeIterator`, and implements both for an iterator of your own. It makes iterators without a struct, from a closure, with `iter::from_fn` and `iter::successors`, puts them together with `chain`, `once` and `repeat`, and implements `IntoIterator` and `FromIterator` for a collection of your own, so `for` loops and `collect` work on it. On the way: E0277 from `rev` on an iterator that only goes forwards, E0599 from `len` on a `filter`, a `len` that panics, E0271 from a `chain` of two item types, and E0658 from an `IntoIter` type with no name."
minutes: 50
objectives:
  - "Take items from the back of an iterator, and implement `DoubleEndedIterator` so `rev` works on your own"
  - "Read what `size_hint` returns, say which iterators have `len`, and implement `ExactSizeIterator`"
  - "Make an iterator from a closure with `iter::from_fn` and `iter::successors`"
  - "Put iterators together with `chain`, `once` and `repeat`"
  - "Implement `IntoIterator` and `FromIterator` for your own collection, so `for` and `collect` work on it"
sources:
  - title: The standard library, trait DoubleEndedIterator
    url: https://doc.rust-lang.org/std/iter/trait.DoubleEndedIterator.html
  - title: The standard library, trait ExactSizeIterator
    url: https://doc.rust-lang.org/std/iter/trait.ExactSizeIterator.html
  - title: The standard library, function iter::from_fn
    url: https://doc.rust-lang.org/std/iter/fn.from_fn.html
  - title: The standard library, function iter::successors
    url: https://doc.rust-lang.org/std/iter/fn.successors.html
  - title: The standard library, function iter::once
    url: https://doc.rust-lang.org/std/iter/fn.once.html
  - title: The standard library, function iter::repeat
    url: https://doc.rust-lang.org/std/iter/fn.repeat.html
  - title: The standard library, Iterator::chain
    url: https://doc.rust-lang.org/std/iter/trait.Iterator.html#method.chain
  - title: The standard library, trait IntoIterator
    url: https://doc.rust-lang.org/std/iter/trait.IntoIterator.html
  - title: The standard library, trait FromIterator
    url: https://doc.rust-lang.org/std/iter/trait.FromIterator.html
resources:
  - title: The standard library, Iterator::size_hint
    url: https://doc.rust-lang.org/std/iter/trait.Iterator.html#method.size_hint
    kind: reference
    note: "What the two bounds promise, why `(0, None)` is right for any iterator, and how `filter` and `chain` change them."
  - title: The standard library, trait FusedIterator
    url: https://doc.rust-lang.org/std/iter/trait.FusedIterator.html
    kind: reference
    note: "What an iterator may do when `next` is called again after a `None`, and `fuse`, which makes it keep returning `None`."
---

## Taking from the back

An iterator over a slice can give its items from either end. In `main` of a new package, `tools`:

```console runnable
$ cargo new tools
    Creating binary (application) `tools` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn main() {
    let days = ["mon", "tue", "wed", "thu", "fri"];

    let mut it = days.iter();
    println!("{:?}", it.next());
    println!("{:?}", it.next_back());
    println!("{:?}", it.next());
    println!("{:?}", it.next_back());
    println!("{:?}", it.next());
    println!("{:?} {:?}", it.next(), it.next_back());

    println!("{:?}", days.iter().rfind(|d| d.starts_with('t')));
    println!("{:?}", days.iter().nth_back(2));
}
$ cargo run -q
Some("mon")
Some("fri")
Some("tue")
Some("thu")
Some("wed")
None None
Some("thu")
Some("wed")
```

- `next` takes from the front, and `next_back` from the back: mon, then fri, then tue and thu, then wed in the middle.
- After wed, both return `None`. The docs: "It is important to note that both back and forth work on the same range, and do not cross: iteration is over when they meet in the middle."
- `next_back` belongs to [`DoubleEndedIterator`](https://doc.rust-lang.org/std/iter/trait.DoubleEndedIterator.html), "An iterator able to yield elements from both ends." The `rev` from the last lessons is built on it, and so are `rfind`, `find` from the back, which finds thu, and `nth_back(2)`, the third from the back, wed.

The last lessons' `rev` worked on ranges, slices and `chars()`. On an iterator of your own, one that counts from `front` up to `back` the way `front..back` does, it doesn't:

```console runnable
$ cat src/main.rs
/// The numbers from `front` up to, not including, `back`, as `front..back` gives them
struct Span {
    front: u32,
    back: u32,
}

impl Iterator for Span {
    type Item = u32;

    fn next(&mut self) -> Option<u32> {
        if self.front < self.back {
            self.front += 1;
            Some(self.front - 1)
        } else {
            None
        }
    }
}

fn main() {
    let forwards: Vec<u32> = Span { front: 1, back: 6 }.collect();
    println!("{forwards:?}");
    let backwards: Vec<u32> = Span { front: 1, back: 6 }.rev().collect();
    println!("{backwards:?}");
}
$ cargo build
   Compiling tools v0.1.0 (/home/learner/lab/tools)
error[E0277]: the trait bound `Span: DoubleEndedIterator` is not satisfied
    --> src/main.rs:23:58
     |
  23 |     let backwards: Vec<u32> = Span { front: 1, back: 6 }.rev().collect();
     |                                                          ^^^ unsatisfied trait bound
     |
help: the trait `DoubleEndedIterator` is not implemented for `Span`
    --> src/main.rs:2:1
     |
   2 | struct Span {
     | ^^^^^^^^^^^
note: required by a bound in `rev`
    --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/iter/traits/iterator.rs:3441:23
     |
3439 |     fn rev(self) -> Rev<Self>
     |        --- required by a bound in this associated function
3440 |     where
3441 |         Self: Sized + DoubleEndedIterator,
     |                       ^^^^^^^^^^^^^^^^^^^ required by this bound in `Iterator::rev`

error[E0599]: the method `collect` exists for struct `Rev<Span>`, but its trait bounds were not satisfied
  --> src/main.rs:23:64
   |
 2 | struct Span {
   | ----------- doesn't satisfy `Span: DoubleEndedIterator`
...
23 |     let backwards: Vec<u32> = Span { front: 1, back: 6 }.rev().collect();
   |                                                                ^^^^^^^ method cannot be called on `Rev<Span>` due to unsatisfied trait bounds
   |
  ::: /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/iter/adapters/rev.rs:15:1
   |
15 | pub struct Rev<T> {
   | ----------------- doesn't satisfy `Rev<Span>: Iterator`
   |
   = note: the following trait bounds were not satisfied:
           `Span: DoubleEndedIterator`
           which is required by `Rev<Span>: Iterator`
           `Rev<Span>: Iterator`
           which is required by `&mut Rev<Span>: Iterator`
note: the trait `DoubleEndedIterator` must be implemented
  --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/iter/traits/double_ended.rs:44:1
   |
44 | pub const trait DoubleEndedIterator: [const] Iterator {
   | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

Some errors have detailed explanations: E0277, E0599.
For more information about an error, try `rustc --explain E0277`.
error: could not compile `tools` (bin "tools") due to 2 previous errors
```

- [E0277](https://doc.rust-lang.org/error_codes/E0277.html), "the trait bound `Span: DoubleEndedIterator` is not satisfied". `rev`'s bound, in the note, is `Self: Sized + DoubleEndedIterator`.
- The second error, E0599, is the same problem seen from `collect`: a `Rev<Span>` is only an iterator if `Span` is double-ended, so it has no `collect`.
- The last note shows the trait's first line in the standard library's source. `DoubleEndedIterator: Iterator` makes `Iterator` a supertrait: a type implements `Iterator` first. `const` and `[const]` belong to an unstable feature for using traits in constants, and can be ignored here.

`Span` already knows where its back is, so `next_back` is `next` the other way round:

```console runnable
$ cat src/main.rs
/// The numbers from `front` up to, not including, `back`, as `front..back` gives them
struct Span {
    front: u32,
    back: u32,
}

impl Iterator for Span {
    type Item = u32;

    fn next(&mut self) -> Option<u32> {
        if self.front < self.back {
            self.front += 1;
            Some(self.front - 1)
        } else {
            None
        }
    }
}

impl DoubleEndedIterator for Span {
    fn next_back(&mut self) -> Option<u32> {
        if self.front < self.back {
            self.back -= 1;
            Some(self.back)
        } else {
            None
        }
    }
}

fn main() {
    let backwards: Vec<u32> = Span { front: 1, back: 6 }.rev().collect();
    println!("{backwards:?}");

    let mut s = Span { front: 1, back: 6 };
    println!("{:?} {:?} {:?}", s.next(), s.next_back(), s.next());
    println!("left: {:?}", s.collect::<Vec<_>>());
}
$ cargo run -q
[5, 4, 3, 2, 1]
Some(1) Some(5) Some(2)
left: [3, 4]
```

- `next_back` takes 1 from `back` and returns it: 5 first, since `back` starts one past the last number.
- `rev` now works, and gives 5 down to 1.
- Both methods check `front < back`, which is what makes them stop where they meet. After 1, 5 and 2, `collect` gets 3 and 4, and nothing is given twice.

## How many are left

Every iterator has a `size_hint`. Its docs: "Returns the bounds on the remaining length of the iterator." and "Specifically, `size_hint()` returns a tuple where the first element is the lower bound, and the second element is the upper bound."

```console runnable
$ cat src/main.rs
fn main() {
    let v = vec![10, 20, 30];

    println!("{:?}", v.iter().size_hint());
    println!("{:?}", v.iter().filter(|x| **x > 15).size_hint());
    println!("{:?}", "héllo".chars().size_hint());
    println!("{:?}", (1..).size_hint());

    println!("{} {}", v.iter().len(), v.iter().map(|x| x * 2).len());
}
$ cargo run -q
(3, Some(3))
(0, Some(3))
(2, Some(6))
(18446744073709551615, None)
3 3
```

- `v.iter()` knows: `(3, Some(3))`, at least 3 and at most 3.
- A `filter` can't know how many pass until its closure has run on each item: at least 0, at most 3.
- `chars()` knows the string's bytes, 6 here, since `é` takes two. A character is 1 to 4 bytes, so there are at least 2 and at most 6.
- `1..` never ends: the lower bound is `usize::MAX`, and the upper is `None`. "A `None` here means that either there is no known upper bound, or the upper bound is larger than `usize`."
- `len` gives the exact count, 3, for `v.iter()`, and for a `map` over it, since `map` gives one item for each.

`len` comes from [`ExactSizeIterator`](https://doc.rust-lang.org/std/iter/trait.ExactSizeIterator.html), "An iterator that knows its exact length.", and `filter` isn't one:

```console runnable
$ cat src/main.rs
fn main() {
    let v = vec![10, 20, 30];
    println!("{}", v.iter().filter(|x| **x > 15).len());
}
$ cargo build
   Compiling tools v0.1.0 (/home/learner/lab/tools)
error[E0599]: no method named `len` found for struct `Filter<I, P>` in the current scope
    --> src/main.rs:3:50
     |
   3 |     println!("{}", v.iter().filter(|x| **x > 15).len());
     |                    -                             ^^^
     |                    |
     |                    method `len` is available on `&[{integer}]`
     |
help: there is a method `le` with a similar name, but with different arguments
    --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/iter/traits/iterator.rs:3973:5
     |
3973 | /     fn le<I>(self, other: I) -> bool
3974 | |     where
3975 | |         I: IntoIterator,
3976 | |         Self::Item: PartialOrd<I::Item>,
3977 | |         Self: Sized,
     | |____________________^

For more information about this error, try `rustc --explain E0599`.
error: could not compile `tools` (bin "tools") due to 1 previous error
```

- [E0599](https://doc.rust-lang.org/error_codes/E0599.html), "no method named `len` found for struct `Filter<I, P>`".
- Both suggestions miss: `len` on `&[{integer}]` is `v.len()`, the vector's length, 3, not the number that pass, and `le` is a comparison of two iterators, less than or equal.
- `count()` gives the number that pass, by running the filter to the end.

`len` has a default body, and an empty `impl` gives a type the trait:

```console runnable
$ cat src/main.rs
struct Span {
    front: u32,
    back: u32,
}

impl Iterator for Span {
    type Item = u32;

    fn next(&mut self) -> Option<u32> {
        if self.front < self.back {
            self.front += 1;
            Some(self.front - 1)
        } else {
            None
        }
    }
}

impl ExactSizeIterator for Span {}

fn main() {
    let s = Span { front: 1, back: 6 };
    println!("{:?}", s.size_hint());
    println!("{}", s.len());
}
$ cargo run -q
(0, None)

thread 'main' (110081) panicked at /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/iter/traits/exact_size.rs:122:9:
assertion `left == right` failed
  left: None
 right: Some(0)
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `Span` has no `size_hint` of its own, so it has the default, `(0, None)`: "The default implementation returns `(0, None)` which is correct for any iterator."
- The default `len` checks that the two bounds agree, and panics when they don't. `left` is the upper bound, `None`, and `right` is the lower bound, 0, as `Some(0)`.
- The docs: "When implementing an `ExactSizeIterator`, you must also implement `Iterator`. When doing so, the implementation of `Iterator::size_hint` must return the exact size of the iterator."

`Span` can work out how many are left, `back - front`:

```console runnable
$ cat src/main.rs
struct Span {
    front: u32,
    back: u32,
}

impl Iterator for Span {
    type Item = u32;

    fn next(&mut self) -> Option<u32> {
        if self.front < self.back {
            self.front += 1;
            Some(self.front - 1)
        } else {
            None
        }
    }

    fn size_hint(&self) -> (usize, Option<usize>) {
        let n = self.back.saturating_sub(self.front) as usize;
        (n, Some(n))
    }
}

impl DoubleEndedIterator for Span {
    fn next_back(&mut self) -> Option<u32> {
        if self.front < self.back {
            self.back -= 1;
            Some(self.back)
        } else {
            None
        }
    }
}

impl ExactSizeIterator for Span {}

fn main() {
    let mut s = Span { front: 1, back: 6 };
    println!("{}", s.len());
    s.next();
    s.next_back();
    println!("{} left, size_hint {:?}", s.len(), s.size_hint());
    println!("{}", Span { front: 6, back: 1 }.len());

    let numbered: Vec<(usize, u32)> = Span { front: 1, back: 4 }.enumerate().rev().collect();
    println!("{numbered:?}");
}
$ cargo run -q
5
3 left, size_hint (3, Some(3))
0
[(2, 3), (1, 2), (0, 1)]
```

- `size_hint` returns `(n, Some(n))`, the same number twice, and `len` returns it: 5 at the start, and 3 after `next` and `next_back` took one each.
- `saturating_sub` stops at 0 instead of overflowing, for a `Span` whose `front` is past its `back`: it has no numbers, and `len` is 0.
- `len` itself isn't written: "The `len` method has a default implementation, so you usually shouldn't implement it."
- `enumerate().rev()` needs both traits: the numbers `enumerate` gives count from the front, so going backwards it has to know how many there are. The last item, 3, is numbered 2.

## Iterators from a closure

A struct and an `impl Iterator` are a lot of code for a small iterator. `iter::from_fn` takes the `next` method as a closure: "This allows creating a custom iterator with any behavior without using the more verbose syntax of creating a dedicated type and implementing the `Iterator` trait for it."

```console runnable
$ cat src/main.rs
use std::iter;

fn main() {
    let mut count = 0;
    let counter = iter::from_fn(move || {
        count += 1;
        if count < 6 { Some(count) } else { None }
    });
    println!("{:?}", counter.size_hint());
    println!("{:?}", counter.collect::<Vec<_>>());

    let mut words = "the quick brown fox jumps".split(' ');
    let pairs = iter::from_fn(|| Some((words.next()?, words.next()?)));
    println!("{:?}", pairs.collect::<Vec<_>>());
}
$ cargo run -q
(0, None)
[1, 2, 3, 4, 5]
[("the", "quick"), ("brown", "fox")]
```

- The first is the `Counter` from the `Iterator` trait lesson, again: the closure is its `next`, and `count` is its state, moved into the closure. It gives 1 to 5.
- `from_fn` knows nothing about its closure, so its `size_hint` is the default, `(0, None)`.
- The second takes two words a call. `?` on `words.next()` returns `None` from the closure, which ends the iterator, so the fifth word, `jumps`, which has no partner, is never given.
- This closure isn't `move`: it borrows `words` mutably for as long as `pairs` lives, which is enough here. "Depending on how the iterator is used, this may require specifying the `move` keyword on the closure."

`iter::successors` makes each item from the one before: "Creates an iterator which, starting from an initial item, computes each successive item from the preceding one."

```console runnable
$ cat src/main.rs
use std::iter::successors;
use std::path::Path;

fn main() {
    let powers_of_10: Vec<u16> = successors(Some(1_u16), |n| n.checked_mul(10)).collect();
    println!("{powers_of_10:?}");

    let dir = Path::new("/home/learner/lab/tools/src");
    for p in successors(Some(dir), |p| p.parent()) {
        println!("{}", p.display());
    }
}
$ cargo run -q
[1, 10, 100, 1000, 10000]
/home/learner/lab/tools/src
/home/learner/lab/tools
/home/learner/lab
/home/learner
/home
/
```

- The first item is `Some(1)`, and the closure gets a reference to each item and returns the next. `checked_mul` returns `None` when 100000 doesn't fit in a `u16`, and the iterator ends with 10000.
- `Path::parent` already returns an `Option`, the folder a path is in, or `None` at the top, so a path's folders up to `/` take one line.

## Putting iterators together

`iter::once` gives one item, and `iter::repeat` gives one item over and over. Both are made to be put together with other iterators:

```console runnable
$ cat src/main.rs
use std::iter;

fn main() {
    let rows = ["ada 90", "grace 60"];
    let table: Vec<&str> = iter::once("name score")
        .chain(rows)
        .chain(iter::once("2 players"))
        .collect();
    println!("{table:?}");

    let rule: String = iter::repeat('=').take(12).collect();
    println!("{rule}");

    let zeros: Vec<u8> = iter::repeat(0).take(4).collect();
    println!("{zeros:?}");
}
$ cargo run -q
["name score", "ada 90", "grace 60", "2 players"]
============
[0, 0, 0, 0]
```

- `once` "Creates an iterator that yields an element exactly once." "This is commonly used to adapt a single value into a `chain()` of other kinds of iteration.": a header line before the rows, and a count after.
- `repeat` "Creates a new iterator that endlessly repeats a single element.", and `take(12)` stops it. Collecting it without the `take` would never end.

Clippy has a shorter way to write each:

```console runnable
$ cargo clippy -q
warning: manual implementation of `str::repeat` using iterators
  --> src/main.rs:11:24
   |
11 |     let rule: String = iter::repeat('=').take(12).collect();
   |                        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ help: try: `"=".repeat(12)`
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#manual_str_repeat
   = note: `#[warn(clippy::manual_str_repeat)]` on by default

warning: this `repeat().take()` can be written more concisely
  --> src/main.rs:11:24
   |
11 |     let rule: String = iter::repeat('=').take(12).collect();
   |                        ^^^^^^^^^^^^^^^^^^^^^^^^^^ help: consider using `repeat_n()` instead: `std::iter::repeat_n('=', 12)`
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#manual_repeat_n
   = note: `#[warn(clippy::manual_repeat_n)]` on by default

warning: this `repeat().take()` can be written more concisely
  --> src/main.rs:14:26
   |
14 |     let zeros: Vec<u8> = iter::repeat(0).take(4).collect();
   |                          ^^^^^^^^^^^^^^^^^^^^^^^ help: consider using `repeat_n()` instead: `std::iter::repeat_n(0, 4)`
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#manual_repeat_n
```

- `manual_str_repeat`: for a `String`, `"=".repeat(12)` repeats a string slice. The `repeat` docs say the same: "Use `str::repeat()` instead of this function if you just want to repeat a char/string n times."
- `manual_repeat_n`: `iter::repeat_n(0, 4)` is `repeat` and `take` in one, "more efficient and conveys the intent more clearly".

`chain` "Takes two iterators and creates a new iterator over both in sequence.":

```console runnable
$ cat src/main.rs
fn main() {
    let morning = [1, 2, 3];
    let evening = vec![4, 5];

    let both: Vec<i32> = morning.iter().chain(&evening).copied().collect();
    println!("{both:?}");

    let backwards: Vec<i32> = morning.iter().chain(&evening).rev().copied().collect();
    println!("{backwards:?}");

    println!("{:?}", morning.iter().chain(&evening).size_hint());
}
$ cargo run -q
[1, 2, 3, 4, 5]
[5, 4, 3, 2, 1]
(5, Some(5))
```

- The items of `morning`, then the items of `evening`. `chain` takes anything with `IntoIterator`, "not just an `Iterator` itself", so `&evening` goes in as it is, and gives `&i32`s, as `morning.iter()` does.
- A chain of two double-ended iterators is double-ended: `rev` starts at the end of `evening`.
- Its `size_hint` adds the two: `(5, Some(5))`. It has no `len` all the same: "This is why `Chain<A, B>` isn't `ExactSizeIterator`, even when `A` and `B` are both `ExactSizeIterator`." Two lengths added together could be more than a `usize` holds.

The two sides have to give the same type of item:

```console runnable
$ cat src/main.rs
fn main() {
    let morning = [1, 2, 3];
    let evening = vec![4, 5];
    let both: Vec<i32> = morning.iter().chain(evening).copied().collect();
    println!("{both:?}");
}
$ cargo build
   Compiling tools v0.1.0 (/home/learner/lab/tools)
error[E0271]: type mismatch resolving `<Vec<{integer}> as IntoIterator>::Item == &{integer}`
   --> src/main.rs:4:47
    |
  4 |     let both: Vec<i32> = morning.iter().chain(evening).copied().collect();
    |                                         ----- ^^^^^^^ expected `&{integer}`, found integer
    |                                         |
    |                                         required by a bound introduced by this call
    |
note: required by a bound in `std::iter::Iterator::chain`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/iter/traits/iterator.rs:513:33
    |
510 |     fn chain<U>(self, other: U) -> Chain<Self, U::IntoIter>
    |        ----- required by a bound in this associated function
...
513 |         U: [const] IntoIterator<Item = Self::Item>,
    |                                 ^^^^^^^^^^^^^^^^^ required by this bound in `Iterator::chain`

error[E0599]: the method `copied` exists for struct `std::iter::Chain<std::slice::Iter<'_, {integer}>, std::vec::IntoIter<{integer}>>`, but its trait bounds were not satisfied
  --> src/main.rs:4:56
   |
 4 |       let both: Vec<i32> = morning.iter().chain(evening).copied().collect();
   |                                                          ^^^^^^ method cannot be called due to unsatisfied trait bounds
   |
  ::: /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/iter/adapters/chain.rs:23:1
   |
23 |   pub struct Chain<A, B> {
   |   ---------------------- doesn't satisfy `_: Iterator`
   |
  ::: /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/vec/into_iter.rs:45:1
   |
45 | / pub struct IntoIter<
46 | |     T,
47 | |     #[unstable(feature = "allocator_api", issue = "32838")] A: Allocator = Global,
48 | | > {
   | |_- doesn't satisfy `<_ as Iterator>::Item = &{integer}`
   |
   = note: the following trait bounds were not satisfied:
           `<std::vec::IntoIter<{integer}> as Iterator>::Item = &{integer}`
           which is required by `std::iter::Chain<std::slice::Iter<'_, {integer}>, std::vec::IntoIter<{integer}>>: Iterator`
           `std::iter::Chain<std::slice::Iter<'_, {integer}>, std::vec::IntoIter<{integer}>>: Iterator`
           which is required by `&mut std::iter::Chain<std::slice::Iter<'_, {integer}>, std::vec::IntoIter<{integer}>>: Iterator`

Some errors have detailed explanations: E0271, E0599.
For more information about an error, try `rustc --explain E0271`.
error: could not compile `tools` (bin "tools") due to 2 previous errors
```

- [E0271](https://doc.rust-lang.org/error_codes/E0271.html), "type mismatch resolving `<Vec<{integer}> as IntoIterator>::Item == &{integer}`": `chain`'s bound is `U: IntoIterator<Item = Self::Item>`. `morning.iter()` gives `&{integer}`, and the vector, taken by value, gives integers.
- The E0599 after it follows from the first: the `Chain` isn't an iterator, so it has no `copied`.
- `chain(&evening)` gives references, as in the example before, and so does `chain(evening.iter())`.

## Your own collection in a for loop

A type of your own that holds a collection doesn't get a `for` loop from it:

```console runnable
$ cat src/main.rs
struct Playlist {
    songs: Vec<String>,
}

fn main() {
    let p = Playlist {
        songs: vec![String::from("intro"), String::from("theme")],
    };
    for song in &p {
        println!("{song}");
    }
}
$ cargo build
   Compiling tools v0.1.0 (/home/learner/lab/tools)
error[E0277]: `&Playlist` is not an iterator
 --> src/main.rs:9:17
  |
9 |     for song in &p {
  |                 ^^ `&Playlist` is not an iterator
  |
  = help: the trait `Iterator` is not implemented for `&Playlist`
  = note: required for `&Playlist` to implement `IntoIterator`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `tools` (bin "tools") due to 1 previous error
```

- E0277, "`&Playlist` is not an iterator". The note says what the `for` needs: "required for `&Playlist` to implement `IntoIterator`".
- The `IntoIterator` docs: "By implementing `IntoIterator` for a type, you define how it will be converted to an iterator. This is common for types which describe a collection of some kind." "One benefit of implementing `IntoIterator` is that your type will work with Rust's `for` loop syntax."

A `Vec` implements `IntoIterator` for itself, for `&Vec` and for `&mut Vec`, as the `Iterator` trait lesson showed. `Playlist` gets two of them, and `FromIterator`, for `collect`:

```console runnable
$ cat src/main.rs
struct Playlist {
    songs: Vec<String>,
}

impl Playlist {
    fn iter(&self) -> std::slice::Iter<'_, String> {
        self.songs.iter()
    }
}

impl<'a> IntoIterator for &'a Playlist {
    type Item = &'a String;
    type IntoIter = std::slice::Iter<'a, String>;

    fn into_iter(self) -> Self::IntoIter {
        self.iter()
    }
}

impl IntoIterator for Playlist {
    type Item = String;
    type IntoIter = std::vec::IntoIter<String>;

    fn into_iter(self) -> Self::IntoIter {
        self.songs.into_iter()
    }
}

impl FromIterator<String> for Playlist {
    fn from_iter<I: IntoIterator<Item = String>>(iter: I) -> Self {
        Playlist {
            songs: iter.into_iter().collect(),
        }
    }
}

fn main() {
    let p: Playlist = ["intro", "theme", "outro"]
        .iter()
        .map(|s| s.to_string())
        .collect();

    for song in &p {
        println!("{song}");
    }
    println!("{:?}", p.iter().rev().next());

    let loud: Vec<String> = p.into_iter().map(|s| s.to_uppercase()).collect();
    println!("{loud:?}");
}
$ cargo run -q
intro
theme
outro
Some("outro")
["INTRO", "THEME", "OUTRO"]
$ cargo clippy -q
warning: manual backwards iteration
  --> src/main.rs:46:30
   |
46 |     println!("{:?}", p.iter().rev().next());
   |                              ^^^^^^^^^^^^^ help: use: `.next_back()`
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#manual_next_back
   = note: `#[warn(clippy::manual_next_back)]` on by default
```

- `iter` is the method most collections have, and `impl IntoIterator for &'a Playlist` calls it. `type Item = &'a String`, the item, and `type IntoIter = std::slice::Iter<'a, String>`, the iterator, are both named, with `'a`, the lifetime of the borrow.
- `impl IntoIterator for Playlist` gives the `String`s themselves, from `std::vec::IntoIter<String>`, the vector's own: `p.into_iter()` uses `p` up, as `for song in p` would.
- `FromIterator<String>` makes a `Playlist` from `String`s: "By implementing `FromIterator` for a type, you define how it will be created from an iterator." `from_iter` takes anything with `IntoIterator`, and here collects it into the vector.
- Each `IntoIter` is the vector's iterator, so a `Playlist`'s iterators go both ways, like a vector's: `rev` works.
- Clippy points out that `rev().next()` is `next_back()`.

`IntoIter` has to be a type you can name, and a `map` with a closure in it doesn't have one:

```console runnable
$ cat src/main.rs
struct Playlist {
    songs: Vec<String>,
}

impl<'a> IntoIterator for &'a Playlist {
    type Item = &'a str;
    type IntoIter = impl Iterator<Item = &'a str>;

    fn into_iter(self) -> Self::IntoIter {
        self.songs.iter().map(|s| s.as_str())
    }
}

fn main() {
    let p = Playlist {
        songs: vec![String::from("intro"), String::from("theme")],
    };
    for song in &p {
        println!("{song}");
    }
}
$ cargo build
   Compiling tools v0.1.0 (/home/learner/lab/tools)
error[E0658]: `impl Trait` in associated types is unstable
 --> src/main.rs:7:21
  |
7 |     type IntoIter = impl Iterator<Item = &'a str>;
  |                     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |
  = note: see issue #63063 <https://github.com/rust-lang/rust/issues/63063> for more information

For more information about this error, try `rustc --explain E0658`.
error: could not compile `tools` (bin "tools") due to 1 previous error
```

- [E0658](https://doc.rust-lang.org/error_codes/E0658.html), "`impl Trait` in associated types is unstable": stable Rust doesn't allow `impl Iterator` there yet, and the issue in the note tracks it.
- Each closure has its own type, with no name, and a `Map` holds it.

A box gives the iterator a type that can be named, as `Box<dyn Fn>` did for closures:

```console runnable
$ cat src/main.rs
struct Playlist {
    songs: Vec<String>,
}

impl<'a> IntoIterator for &'a Playlist {
    type Item = &'a str;
    type IntoIter = Box<dyn Iterator<Item = &'a str> + 'a>;

    fn into_iter(self) -> Self::IntoIter {
        Box::new(self.songs.iter().map(|s| s.as_str()))
    }
}

fn main() {
    let p = Playlist {
        songs: vec![String::from("intro"), String::from("theme")],
    };
    for song in &p {
        println!("{song}");
    }
}
$ cargo run -q
intro
theme
```

- `Box<dyn Iterator<Item = &'a str> + 'a>` is any iterator of `&str`s, behind a pointer. `+ 'a` lets it borrow the playlist.
- A `dyn Iterator` has only `Iterator`'s methods. A struct of your own, like `Span`, can be named, and has whatever traits you implement for it.

## Check yourself

```quiz
id: rev-needs-next-back
question: "`counter.rev()` on your own iterator gets E0277, \"the trait bound `Counter: DoubleEndedIterator` is not satisfied\". What fixes it?"
options:
  - text: "`impl DoubleEndedIterator for Counter`, with a `next_back` method"
    correct: true
  - text: "Calling `counter.collect::<Vec<_>>()` first, then `rev()` on the vector"
    why: "A `Vec` has no `rev` method. `.iter().rev()` on it works, but it collects everything first."
  - text: "Writing `counter.rev::<Counter>()`"
    why: "The type isn't the problem. `rev` needs an iterator that can take from the back."
explain: "`rev` is built on `next_back`, which `DoubleEndedIterator` adds to `Iterator`."
```

```quiz
id: both-ends-meet
question: "`let mut it = [1, 2, 3].iter();` then `it.next_back()`, `it.next_back()`, `it.next()`. What does a fourth call, `it.next()`, return?"
options:
  - text: "`None`: the three items were 3, 2 and 1, and the two ends have met"
    correct: true
  - text: "`Some(&2)`, the next item from the front"
    why: "2 was already taken from the back. Both ends take from the same items, and nothing is given twice."
  - text: "`Some(&3)`: the front starts again"
    why: "\"both back and forth work on the same range, and do not cross\"."
explain: "Taking from either end uses the same items up."
```

```quiz
id: len-on-filter
question: "Why does `v.iter().filter(|x| **x > 0).len()` get E0599?"
options:
  - text: "`len` is an `ExactSizeIterator` method, and a `filter` can't know how many items pass without running its closure"
    correct: true
  - text: "`filter` returns a vector, and the method is `size`"
    why: "`filter` returns an iterator, a `Filter`. `count()` gives the number that pass."
  - text: "`len` needs `mut`"
    why: "`len` takes `&self`. The method doesn't exist for `Filter` at all."
explain: "`count()` runs the filter and counts. `size_hint` gives `(0, Some(n))`, bounds and not a count."
```

```quiz
id: exact-size-without-hint
question: "`impl ExactSizeIterator for Counter {}`, and `Counter` has no `size_hint` of its own. What does `Counter::new().len()` do?"
options:
  - text: "It panics: the default `size_hint` is `(0, None)`, and the default `len` checks that the bounds agree"
    correct: true
  - text: "It returns 0, the lower bound"
    why: "The default `len` asserts that the upper bound is `Some` of the lower, and `None` isn't."
  - text: "It doesn't compile: `len` must be written"
    why: "`len` has a default body. It's `size_hint` that must return the exact size."
explain: "Write `size_hint` to return `(n, Some(n))`, and the empty `impl` is enough."
```

```quiz
id: from-fn-question-mark
question: "`let mut w = \"a b c\".split(' '); let pairs = iter::from_fn(|| Some((w.next()?, w.next()?)));` What does `pairs.collect::<Vec<_>>()` give?"
options:
  - text: "`[(\"a\", \"b\")]`: the second call gets `\"c\"`, then `?` returns `None` and the iterator ends"
    correct: true
  - text: "`[(\"a\", \"b\"), (\"c\", \"\")]`"
    why: "`?` on a `None` returns `None` from the closure. It doesn't fill in an empty word."
  - text: "It never ends"
    why: "The closure returns `None` once `w` is used up, and `None` ends a `from_fn` iterator."
explain: "A `from_fn` iterator gives what its closure returns, and ends at the first `None`."
```

```quiz
id: successors-count
question: "How many items does `iter::successors(Some(1_u8), |n| n.checked_mul(2))` give?"
options:
  - text: "8: 1, 2, 4, 8, 16, 32, 64 and 128. 256 doesn't fit in a `u8`, so `checked_mul` returns `None`"
    correct: true
  - text: "It never ends"
    why: "`checked_mul` returns `None` on overflow, and the closure returning `None` ends the iterator."
  - text: "It panics at 256"
    why: "That's `n * 2` in a debug build. `checked_mul` returns `None` instead of overflowing."
explain: "`successors` gives the first item, then each one its closure makes from the one before, until it returns `None`."
```

```quiz
id: chain-item-types
question: "`let a = [1, 2]; let b = vec![3];` Which compiles?"
options:
  - text: "`a.iter().chain(&b)`"
    correct: true
  - text: "`a.iter().chain(b)`"
    why: "E0271: `a.iter()` gives `&i32`, and `b` taken by value gives `i32`. `chain` needs the same item type on both sides."
  - text: "`a.iter().chain(3)`"
    why: "An integer isn't `IntoIterator`. `iter::once(&3)` is one item that can be chained."
explain: "`chain` takes anything with `IntoIterator<Item = Self::Item>`."
```

```quiz
id: for-over-a-reference
question: "What makes `for song in &playlist` compile, for your own `Playlist`?"
options:
  - text: "`impl<'a> IntoIterator for &'a Playlist`, with an `Item`, an `IntoIter` type and `into_iter`"
    correct: true
  - text: "An `iter` method on `Playlist`"
    why: "`for` doesn't call `iter`. It calls `IntoIterator::into_iter` on `&playlist`, and the impl can call `iter`."
  - text: "`impl Iterator for Playlist`"
    why: "That makes `for song in playlist` work, by value, and makes the playlist its own iterator, used up as it goes."
explain: "`for x in e` calls `IntoIterator::into_iter(e)`. For `&playlist`, that's the impl for `&Playlist`."
```

```command
id: explain-e0271
question: "Print rustc's explanation of E0271, the error from `chain` when the two sides give different item types."
accept: [rustc --explain E0271]
pattern: '^rustc --explain E0271$'
placeholder: rustc …
```

## Practice

```task
id: tiles-both-ends
title: Tiles from both ends
goal: |
  `~/lab/crates/tiles` has `Tiles`, an iterator over the tiles of a floor, as `(x, y)`, row by row: `Tiles::new(3, 2)` gives `(0, 0)`, `(1, 0)`, `(2, 0)`, `(0, 1)`, `(1, 1)` and `(2, 1)`. It implements `Iterator`, with `next`, and nothing else, so the tests' `rev()` gets E0277, "the trait bound `Tiles: DoubleEndedIterator` is not satisfied", and their `len()` gets E0599. Implement `DoubleEndedIterator` and `ExactSizeIterator` for it, so:

  - `next_back` gives the tiles from the last one back, and `rev()` gives them all in the reverse order
  - `next` and `next_back` take from the same tiles and stop when they meet: no tile is given twice
  - `len()` is the number of tiles not yet given, from either end, and a floor 0 tiles wide or deep has none
hints:
  - "`front` is the number of the next tile from the front, and `back` is one more than the number of the next tile from the back. `next_back` is `next` the other way round: take 1 from `back`, and return that tile with `self.tile(self.back)`."
  - "Check `self.front < self.back` in `next_back` too, as `next` does: that's how the two ends stop where they meet."
  - "`ExactSizeIterator`'s `len` comes from `size_hint`, which returns `(0, None)` unless you write one, and `len` panics on that. Write `size_hint` in `impl Iterator` to return `(n, Some(n))`, with `n` the tiles left, then add `impl ExactSizeIterator for Tiles {}`."
folder: /home/learner/lab/crates/tiles
setup: |
  @include shared/more-iterator-tools.sh
checks:
  - name: tiles passes the tests
    run: |
      sy-test /home/learner/lab/crates/tiles <<'RS'
      use tiles::Tiles;

      #[test]
      fn row_by_row_from_the_front() {
          let all: Vec<_> = Tiles::new(3, 2).collect();
          assert_eq!(all, [(0, 0), (1, 0), (2, 0), (0, 1), (1, 1), (2, 1)]);
      }

      #[test]
      fn backwards_from_the_last_tile() {
          let back: Vec<_> = Tiles::new(3, 2).rev().collect();
          assert_eq!(back, [(2, 1), (1, 1), (0, 1), (2, 0), (1, 0), (0, 0)]);
          assert_eq!(Tiles::new(4, 3).next_back(), Some((3, 2)));
      }

      #[test]
      fn both_ends_meet_in_the_middle() {
          let mut t = Tiles::new(3, 1);
          assert_eq!(t.next(), Some((0, 0)));
          assert_eq!(t.next_back(), Some((2, 0)));
          assert_eq!(t.next_back(), Some((1, 0)));
          assert_eq!(t.next(), None);
          assert_eq!(t.next_back(), None);
      }

      #[test]
      fn knows_how_many_are_left() {
          let mut t = Tiles::new(3, 2);
          assert_eq!(t.len(), 6);
          t.next();
          t.next_back();
          assert_eq!(t.len(), 4);
          assert_eq!(Tiles::new(0, 5).len(), 0);
          assert_eq!(Tiles::new(5, 0).rev().count(), 0);
      }

      #[test]
      fn numbered_from_the_back() {
          let last_two: Vec<_> = Tiles::new(2, 2).enumerate().rev().take(2).collect();
          assert_eq!(last_two, [(3, (1, 1)), (2, (0, 1))]);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/tiles
    expect: ok
solution: |
  cd /home/learner/lab/crates/tiles
  cat > src/lib.rs <<'RS'
  /// The tiles of a floor `width` tiles wide and `height` tiles deep, as `(x, y)`, row by row:
  /// `(0, 0)`, `(1, 0)`, and so on to `(width - 1, height - 1)`.
  pub struct Tiles {
      width: u32,
      /// the number of the next tile from the front, counting row by row from 0
      front: u32,
      /// one more than the number of the next tile from the back
      back: u32,
  }

  impl Tiles {
      pub fn new(width: u32, height: u32) -> Tiles {
          Tiles {
              width,
              front: 0,
              back: width * height,
          }
      }

      /// The tile numbered `i`, counting row by row from 0
      fn tile(&self, i: u32) -> (u32, u32) {
          (i % self.width, i / self.width)
      }
  }

  impl Iterator for Tiles {
      type Item = (u32, u32);

      fn next(&mut self) -> Option<(u32, u32)> {
          if self.front < self.back {
              self.front += 1;
              Some(self.tile(self.front - 1))
          } else {
              None
          }
      }

      fn size_hint(&self) -> (usize, Option<usize>) {
          let n = (self.back - self.front) as usize;
          (n, Some(n))
      }
  }

  impl DoubleEndedIterator for Tiles {
      fn next_back(&mut self) -> Option<(u32, u32)> {
          if self.front < self.back {
              self.back -= 1;
              Some(self.tile(self.back))
          } else {
              None
          }
      }
  }

  impl ExactSizeIterator for Tiles {}
  RS
  cargo build
```

```task
id: framed-and-wrapped
title: Frames, halvings and wrapped lines
goal: |
  `~/lab/crates/banner` has three functions whose bodies are `todo!()`. Write each with the tools from this lesson, so:

  - `framed(lines)` returns `lines` in a frame: a border, each line between `| ` and ` |`, padded with spaces to the longest line's length, and the border again. The border is a `+`, a `-` for each column between the two `|`s, and a `+`: `framed(&["hi", "there"])` is `["+-------+", "| hi    |", "| there |", "+-------+"]`.
  - `halvings(n)` returns `n`, then each number half the one before, rounded down, down to 1: `halvings(20)` is `[20, 10, 5, 2, 1]`, and `halvings(0)` is empty
  - `wrap(text, width)` gives the words of `text`, separated by whitespace, in lines of at most `width` characters, with one space between the words on a line. A word longer than `width` gets a line of its own.
hints:
  - "For `framed`, `iter::once(border.clone())`, then `chain` the padded lines, then `chain(iter::once(border))`. `\"-\".repeat(n)` makes the border's dashes, and `format!(\"| {line:<width$} |\")` pads a line with spaces to `width`."
  - "`iter::successors(Some(n), |&n| Some(n / 2))` halves forever, 0 included: `take_while` can stop it at the first 0, which also leaves nothing for `halvings(0)`."
  - "In `wrap`, make `let mut words = text.split_whitespace().peekable();` and move it into the `from_fn` closure. Each call takes one word with `words.next()?`, which ends the iterator when there are none, then adds words with `words.next_if(...)` while they fit."
folder: /home/learner/lab/crates/banner
setup: |
  @include shared/more-iterator-tools.sh
checks:
  - name: banner passes the tests
    run: |
      sy-test /home/learner/lab/crates/banner <<'RS'
      use banner::{framed, halvings, wrap};

      #[test]
      fn a_frame_around_the_lines() {
          assert_eq!(
              framed(&["hi", "there"]),
              ["+-------+", "| hi    |", "| there |", "+-------+"]
          );
          assert_eq!(framed(&["x"]), ["+---+", "| x |", "+---+"]);
          assert_eq!(framed(&[]), ["+--+", "+--+"]);
      }

      #[test]
      fn halving_down_to_one() {
          assert_eq!(halvings(20), [20, 10, 5, 2, 1]);
          assert_eq!(halvings(1), [1]);
          assert!(halvings(0).is_empty());
      }

      #[test]
      fn words_wrapped_into_lines() {
          let lines: Vec<String> = wrap("the quick brown fox jumps", 10).collect();
          assert_eq!(lines, ["the quick", "brown fox", "jumps"]);
          let lines: Vec<String> = wrap("a  extraordinary\tb", 5).collect();
          assert_eq!(lines, ["a", "extraordinary", "b"]);
          let lines: Vec<String> = wrap("one two", 7).collect();
          assert_eq!(lines, ["one two"]);
          let lines: Vec<String> = wrap("ab cd", 4).collect();
          assert_eq!(lines, ["ab", "cd"]);
          assert_eq!(wrap("   ", 10).count(), 0);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/banner
    expect: ok
solution: |
  cd /home/learner/lab/crates/banner
  cat > src/lib.rs <<'RS'
  use std::iter;

  /// `lines` in a frame: a border, then each line between `| ` and ` |`, padded with spaces to the
  /// longest line's length, then the border again. The border is a `+`, a `-` for each column
  /// between the two `|`s, and a `+`.
  pub fn framed(lines: &[&str]) -> Vec<String> {
      let width = lines.iter().map(|line| line.len()).max().unwrap_or(0);
      let border = format!("+{}+", "-".repeat(width + 2));
      iter::once(border.clone())
          .chain(lines.iter().map(|line| format!("| {line:<width$} |")))
          .chain(iter::once(border))
          .collect()
  }

  /// `n`, then each number half the one before, rounded down, down to 1: `20` gives
  /// `[20, 10, 5, 2, 1]`. `0` gives none.
  pub fn halvings(n: u32) -> Vec<u32> {
      iter::successors(Some(n), |&n| Some(n / 2))
          .take_while(|&n| n > 0)
          .collect()
  }

  /// The words of `text`, separated by whitespace, in lines of at most `width` characters, with one
  /// space between the words on a line. A word longer than `width` gets a line of its own.
  pub fn wrap(text: &str, width: usize) -> impl Iterator<Item = String> {
      let mut words = text.split_whitespace().peekable();
      iter::from_fn(move || {
          let mut line = words.next()?.to_string();
          while let Some(word) = words.next_if(|word| line.len() + 1 + word.len() <= width) {
              line.push(' ');
              line.push_str(word);
          }
          Some(line)
      })
  }
  RS
  cargo build
```

```task
id: trail-collection
title: A trail you can loop over
goal: |
  `~/lab/crates/trail` has `Trail`, a hiking trail's stops in a `Vec<String>`, with an `iter` method and nothing else. The tests' `collect` gets E0277, "a value of type `Trail` cannot be built from an iterator over elements of type `&str`", and their `for` loops get E0277 too, "`&Trail` is not an iterator". Implement the traits that make them work, so:

  - `collect` builds a `Trail` from `&str`s, one stop each, in order
  - `for stop in &trail` gives each stop as a `&String`, in order, and leaves `trail` to use again. The iterator it uses goes both ways, so `(&trail).into_iter().rev()` gives the stops from the last.
  - `for stop in trail` gives each stop as a `String`, in order, and uses up `trail`
hints:
  - "`impl<'a> FromIterator<&'a str> for Trail` needs one method, `fn from_iter<I: IntoIterator<Item = &'a str>>(iter: I) -> Self`. Make each `&str` a `String` and `collect` them into the `Vec`."
  - "`for stop in &trail` calls `IntoIterator::into_iter(&trail)`, so it needs `impl<'a> IntoIterator for &'a Trail`, with `type Item = &'a String;`. `type IntoIter` names the iterator `into_iter` returns: `iter` already returns a `std::slice::Iter<'a, String>`, which goes both ways."
  - "`for stop in trail` needs a second impl, `IntoIterator for Trail`, with `type Item = String;`. A `Vec<String>`'s own `into_iter` returns a `std::vec::IntoIter<String>`."
folder: /home/learner/lab/crates/trail
setup: |
  @include shared/more-iterator-tools.sh
checks:
  - name: trail passes the tests
    run: |
      sy-test /home/learner/lab/crates/trail <<'RS'
      use trail::Trail;

      fn trail() -> Trail {
          "car park,bridge,falls,summit".split(',').collect()
      }

      #[test]
      fn collects_stops_in_order() {
          let t = trail();
          let stops: Vec<&String> = t.iter().collect();
          assert_eq!(stops, ["car park", "bridge", "falls", "summit"]);
          let empty: Trail = std::iter::empty::<&str>().collect();
          assert_eq!(empty.iter().count(), 0);
      }

      #[test]
      fn loops_over_a_borrowed_trail() {
          let t = trail();
          let mut seen: Vec<&str> = Vec::new();
          for stop in &t {
              seen.push(stop.as_str());
          }
          assert_eq!(seen, ["car park", "bridge", "falls", "summit"]);
          let back: Vec<&String> = (&t).into_iter().rev().collect();
          assert_eq!(back, ["summit", "falls", "bridge", "car park"]);
          assert_eq!(t.iter().count(), 4);
      }

      #[test]
      fn loops_over_an_owned_trail() {
          let mut names: Vec<String> = Vec::new();
          for stop in trail() {
              names.push(stop);
          }
          assert_eq!(names, ["car park", "bridge", "falls", "summit"]);
          let longest = trail().into_iter().max_by_key(|stop| stop.len());
          assert_eq!(longest.as_deref(), Some("car park"));
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/trail
    expect: ok
solution: |
  cd /home/learner/lab/crates/trail
  cat > src/lib.rs <<'RS'
  /// A hiking trail: its stops, in order.
  pub struct Trail {
      stops: Vec<String>,
  }

  impl Trail {
      /// The stops, in order.
      pub fn iter(&self) -> std::slice::Iter<'_, String> {
          self.stops.iter()
      }
  }

  impl<'a> IntoIterator for &'a Trail {
      type Item = &'a String;
      type IntoIter = std::slice::Iter<'a, String>;

      fn into_iter(self) -> Self::IntoIter {
          self.iter()
      }
  }

  impl IntoIterator for Trail {
      type Item = String;
      type IntoIter = std::vec::IntoIter<String>;

      fn into_iter(self) -> Self::IntoIter {
          self.stops.into_iter()
      }
  }

  impl<'a> FromIterator<&'a str> for Trail {
      fn from_iter<I: IntoIterator<Item = &'a str>>(iter: I) -> Self {
          Trail {
              stops: iter.into_iter().map(String::from).collect(),
          }
      }
  }
  RS
  cargo build
```
