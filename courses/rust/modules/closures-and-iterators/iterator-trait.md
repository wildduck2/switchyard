---
id: iterator-trait
title: "The Iterator trait"
summary: "An iterator is a value with a `next` method that hands out one item per call, `Some(item)` while there are items and `None` after. This lesson calls `next` by hand, takes a `for` loop apart into the calls it makes, and gets iterators from collections three ways: `iter` for shared references, `iter_mut` for mutable ones, and `into_iter` for the items themselves. Then it implements `Iterator` for its own types, a counter and an iterator over a borrowed slice, and reads the errors on the way: E0596, E0599, E0382, E0308, E0594, E0046, and the one for an `Item` with no lifetime."
minutes: 40
objectives:
  - "Call `next` on an iterator, say what each call returns, and say why the iterator has to be `mut`"
  - "Say what a `for` loop does with `IntoIterator::into_iter` and `next`"
  - "Choose `iter`, `iter_mut` or `into_iter` for what a loop needs, and say what each leaves of the collection"
  - "Implement `Iterator` for your own type, with `type Item` and `next`"
  - "Give the `Item` of an iterator over borrowed data the data's lifetime, so its items outlive the iterator"
sources:
  - title: The Rust Programming Language, Processing a Series of Items with Iterators
    url: https://doc.rust-lang.org/book/ch13-02-iterators.html
  - title: The standard library, module std::iter
    url: https://doc.rust-lang.org/std/iter/index.html
  - title: The standard library, trait Iterator
    url: https://doc.rust-lang.org/std/iter/trait.Iterator.html
  - title: The standard library, trait IntoIterator
    url: https://doc.rust-lang.org/std/iter/trait.IntoIterator.html
  - title: The standard library, struct Vec, trait implementations
    url: https://doc.rust-lang.org/std/vec/struct.Vec.html#impl-IntoIterator-for-Vec%3CT,+A%3E
  - title: The standard library, HashMap::iter_mut
    url: https://doc.rust-lang.org/std/collections/struct.HashMap.html#method.iter_mut
  - title: The Rust Reference, Iterator loops
    url: https://doc.rust-lang.org/reference/expressions/loop-expr.html#iterator-loops
resources:
  - title: Rust by Example, Iterators
    url: https://doc.rust-lang.org/rust-by-example/trait/iter.html
    kind: guide
    note: "A `Fibonacci` iterator that never returns `None`, and how `take` and `skip` make it finite."
  - title: The standard library, trait Iterator, provided methods
    url: https://doc.rust-lang.org/std/iter/trait.Iterator.html#provided-methods
    kind: reference
    note: "Every method an iterator gets for implementing `next`, each with examples."
---

## One item per call

[[generics-and-traits]] took `I: IntoIterator` as a parameter and returned `impl Iterator<Item = u32>`. This lesson opens up the trait. The Book prints its definition:

```rust
pub trait Iterator {
    type Item;

    fn next(&mut self) -> Option<Self::Item>;

    // methods with default implementations elided
}
```

- `type Item` is an **associated type**: each implementation names the type of its items, and the trait calls it `Self::Item`. The Book: "this code says implementing the `Iterator` trait requires that you also define an `Item` type, and this `Item` type is used in the return type of the `next` method."
- `next` "returns one item of the iterator at a time, wrapped in `Some`, and, when iteration is over, returns `None`."
- `next` takes `&mut self`: each call changes the iterator, so the next call can return the next item.

Calling `next` by hand, in a new package, `iters`:

```console runnable
$ cargo new iters
    Creating binary (application) `iters` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn main() {
    let v1 = vec![1, 2, 3];
    let mut v1_iter = v1.iter();

    println!("{:?}", v1_iter.next());
    println!("{:?}", v1_iter.next());
    println!("{:?}", v1_iter.next());
    println!("{:?}", v1_iter.next());
    println!("{:?}", v1_iter.next());

    let mut range = 1..3;
    println!("{:?} {:?} {:?}", range.next(), range.next(), range.next());
}
$ cargo run -q
Some(1)
Some(2)
Some(3)
None
None
Some(1) Some(2) None
```

- `v1.iter()` makes an iterator over the vector, and each `next` returns the next element: `Some(1)`, `Some(2)`, `Some(3)`, then `None`.
- The items are references, `Some(&1)`, as the Book's version of this listing asserts. `{:?}` prints a reference the way it prints the value, so the output says `Some(1)`.
- The fifth call returns `None` again. The std docs leave that to each iterator: "Individual iterators may choose to resume iteration, and so calling `next` again may or may not eventually start returning `Some(Item)` again at some point".
- A range is an iterator itself: `1..3` gives 1 and 2, then `None`. The three `next` calls in one `println!` run left to right.

Without `mut`, the calls don't compile:

```console runnable
$ grep -n "let v1_iter" src/main.rs
3:    let v1_iter = v1.iter();
$ cargo build
   Compiling iters v0.1.0 (/home/learner/lab/iters)
error[E0596]: cannot borrow `v1_iter` as mutable, as it is not declared as mutable
 --> src/main.rs:3:9
  |
3 |     let v1_iter = v1.iter();
  |         ^^^^^^^ not mutable
4 |
5 |     println!("{:?}", v1_iter.next());
  |                      ------- cannot borrow as mutable
6 |     println!("{:?}", v1_iter.next());
  |                      ------- cannot borrow as mutable
7 |     println!("{:?}", v1_iter.next());
  |                      ------- cannot borrow as mutable
8 |     println!("{:?}", v1_iter.next());
  |                      ------- cannot borrow as mutable
9 |     println!("{:?}", v1_iter.next());
  |                      ------- cannot borrow as mutable
  |
help: consider changing this to be mutable
  |
3 |     let mut v1_iter = v1.iter();
  |         +++

For more information about this error, try `rustc --explain E0596`.
error: could not compile `iters` (bin "iters") due to 1 previous error
```

- [E0596](https://doc.rust-lang.org/error_codes/E0596.html), "cannot borrow `v1_iter` as mutable, as it is not declared as mutable", with each call marked. `next` borrows the iterator mutably.
- The Book: "Calling the `next` method on an iterator changes internal state that the iterator uses to keep track of where it is in the sequence. In other words, this code consumes, or uses up, the iterator."

A `for` loop calls `next` for you, and its variable needs no `mut`. The Reference gives what a `for` loop means:

```rust
{
    let result = match IntoIterator::into_iter(iter_expr) {
        mut iter => 'label: loop {
            let mut next;
            match Iterator::next(&mut iter) {
                Option::Some(val) => next = val,
                Option::None => break,
            };
            let PATTERN = next;
            let () = { /* loop body */ };
        },
    };
    result
}
```

- `IntoIterator::into_iter(iter_expr)` turns what follows `in` into an iterator, and binds it as `mut iter`: that's the `mut` the loop adds for you.
- `loop` calls `next` until it returns `None`, and `break` leaves.
- `let PATTERN = next` binds each item to the loop's pattern, such as `x` or `(i, x)`, and the body runs.

## Collections make iterators

A `Vec` holds items. It isn't an iterator, so it has no `next`:

```console runnable
$ cat src/main.rs
fn main() {
    let v = vec![1, 2, 3];
    println!("{:?}", v.next());
}
$ cargo build
   Compiling iters v0.1.0 (/home/learner/lab/iters)
error[E0599]: no method named `next` found for struct `Vec<{integer}>` in the current scope
   --> src/main.rs:3:24
    |
  3 |     println!("{:?}", v.next());
    |                        ^^^^
    |
help: there is a method `ne` with a similar name, but with different arguments
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/cmp.rs:275:5
    |
275 |     fn ne(&self, other: &Rhs) -> bool {
    |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0599`.
error: could not compile `iters` (bin "iters") due to 1 previous error
```

- [E0599](https://doc.rust-lang.org/error_codes/E0599.html), "no method named `next` found for struct `Vec<{integer}>` in the current scope".
- The help guesses at a typo: `ne`, the not-equal method from `PartialEq`, whose source it points at. It's no use here.

A collection makes iterators instead. The std docs:

- "`iter()`, which iterates over `&T`."
- "`iter_mut()`, which iterates over `&mut T`."
- "`into_iter()`, which iterates over `T`."

All three on one vector:

```console runnable
$ cat src/main.rs
fn main() {
    let mut scores = vec![70, 85, 90];

    let mut total = 0;
    for s in scores.iter() {
        total += s;
    }
    println!("total {total}");

    for s in scores.iter_mut() {
        *s += 5;
    }
    println!("{scores:?}");

    let mut kept = Vec::new();
    for s in scores.into_iter() {
        if s > 80 {
            kept.push(s);
        }
    }
    println!("{kept:?}");
}
$ cargo run -q
total 245
[75, 90, 95]
[90, 95]
```

- `scores.iter()` gives a `&i32` for each score. `total += s` adds through the reference: `i32` implements `+=` for `&i32` too. The total is 70 + 85 + 90 = 245.
- `scores.iter_mut()` gives a `&mut i32`, and `*s += 5` changes the score where it is in the vector: `[75, 90, 95]`.
- `scores.into_iter()` gives each `i32` itself, and `kept.push(s)` moves it into another vector: the two over 80. Vec's docs for it: "Creates a consuming iterator, that is, one that moves each value out of the vector (from start to end). The vector cannot be used after calling this."

Use `scores` after that, and it's gone:

```console runnable
$ grep -n "from" src/main.rs
21:    println!("{kept:?} from {scores:?}");
$ cargo build
   Compiling iters v0.1.0 (/home/learner/lab/iters)
error[E0382]: borrow of moved value: `scores`
   --> src/main.rs:21:30
    |
  2 |     let mut scores = vec![70, 85, 90];
    |         ---------- move occurs because `scores` has type `Vec<i32>`, which does not implement the `Copy` trait
...
 16 |     for s in scores.into_iter() {
    |                     ----------- `scores` moved due to this method call
...
 21 |     println!("{kept:?} from {scores:?}");
    |                              ^^^^^^ value borrowed here after move
    |
note: `std::iter::IntoIterator::into_iter` takes ownership of the receiver `self`, which moves `scores`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/iter/traits/collect.rs:312:18
    |
312 |     fn into_iter(self) -> Self::IntoIter;
    |                  ^^^^
help: you can `clone` the value and consume it, but this might not be your desired behavior
    |
 16 |     for s in scores.clone().into_iter() {
    |                    ++++++++

For more information about this error, try `rustc --explain E0382`.
error: could not compile `iters` (bin "iters") due to 1 previous error
```

- [E0382](https://doc.rust-lang.org/error_codes/E0382.html), "borrow of moved value: `scores`", "`scores` moved due to this method call".
- The note shows why: `into_iter` takes `self`, "which moves `scores`". [[collections]] met the same note from a `for` loop over a vector, which calls `into_iter` for you.

The items' types follow the method. Ask for an `i32` from `iter()`, and rustc says what it gives:

```console runnable
$ cat src/main.rs
fn main() {
    let scores = vec![70, 85, 90];
    let first: i32 = scores.iter().next().unwrap();
    println!("{first}");
}
$ cargo build
   Compiling iters v0.1.0 (/home/learner/lab/iters)
error[E0308]: mismatched types
 --> src/main.rs:3:22
  |
3 |     let first: i32 = scores.iter().next().unwrap();
  |                ---   ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ expected `i32`, found `&{integer}`
  |                |
  |                expected due to this
  |
help: consider dereferencing the borrow
  |
3 |     let first: i32 = *scores.iter().next().unwrap();
  |                      +

For more information about this error, try `rustc --explain E0308`.
error: could not compile `iters` (bin "iters") due to 1 previous error
```

- E0308, "expected `i32`, found `&{integer}`": `next` returned `Some(&70)`, and `unwrap` the `&70` inside.
- The help adds `*`, which copies the `i32` out of the reference.

The `for` loops in [[collections]], `for i in &v` and `for i in &mut v`, are these methods too. The `for` calls `into_iter` on the reference, and a vector has an `IntoIterator` implementation for each of the three:

| `for x in ...` | Implementation, from Vec's docs | `x` is | Same as |
|---|---|---|---|
| `v` | `impl<T, A> IntoIterator for Vec<T, A>` | `T` | `v.into_iter()` |
| `&v` | `impl<'a, T, A> IntoIterator for &'a Vec<T, A>` | `&'a T` | `v.iter()` |
| `&mut v` | `impl<'a, T, A> IntoIterator for &'a mut Vec<T, A>` | `&'a mut T` | `v.iter_mut()` |

The std docs: "If a collection type `C` provides `iter()`, it usually also implements `IntoIterator` for `&C`, with an implementation that just calls `iter()`."

So `into_iter()` on a reference gives references, and moves nothing:

```console runnable
$ cat src/main.rs
fn total(scores: &[i32]) -> i32 {
    let mut sum = 0;
    for s in scores.into_iter() {
        sum += s;
    }
    sum
}

fn main() {
    let scores = vec![70, 85, 90];
    println!("{}", total(&scores));
    println!("{scores:?}");
}
$ cargo run -q
245
[70, 85, 90]
$ cargo clippy
    Checking iters v0.1.0 (/home/learner/lab/iters)
warning: this `.into_iter()` call is equivalent to `.iter()` and will not consume the `slice`
 --> src/main.rs:3:21
  |
3 |     for s in scores.into_iter() {
  |                     ^^^^^^^^^ help: call directly: `iter`
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#into_iter_on_ref
  = note: `#[warn(clippy::into_iter_on_ref)]` on by default

warning: `iters` (bin "iters") generated 1 warning (run `cargo clippy --fix --bin "iters" -p iters -- ` to apply 1 suggestion)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
```

- `scores` in `total` is a `&[i32]`, and `scores.into_iter()` gives a `&i32` for each, as `iter()` would. `main` still has its vector after the call.
- Clippy's `into_iter_on_ref`, "on by default", says to write `iter`, which says what happens: "this `.into_iter()` call is equivalent to `.iter()` and will not consume the `slice`".

A `HashMap` makes the same three, with pairs for items:

```console runnable
$ cat src/main.rs
use std::collections::HashMap;

fn main() {
    let mut stock = HashMap::from([("apples", 3), ("pears", 0)]);
    for (_, count) in stock.iter_mut() {
        *count += 10;
    }
    let mut pairs: Vec<(&str, i32)> = stock.into_iter().collect();
    pairs.sort();
    println!("{pairs:?}");
}
$ cargo run -q
[("apples", 13), ("pears", 10)]
```

- `stock.iter_mut()` gives `(&K, &mut V)` pairs. Its docs: "An iterator visiting all key-value pairs in arbitrary order, with mutable references to the values." `*count += 10` adds to each count.
- `stock.into_iter()` moves the `(&str, i32)` pairs out, as [[collections]] did to sort them.

The keys stay behind shared references:

```console runnable
$ cat src/main.rs
use std::collections::HashMap;

fn main() {
    let mut stock = HashMap::from([("apples", 3), ("pears", 0)]);
    for (name, count) in stock.iter_mut() {
        *name = "plums";
        *count += 10;
    }
    println!("{stock:?}");
}
$ cargo build
   Compiling iters v0.1.0 (/home/learner/lab/iters)
error[E0594]: cannot assign to `*name`, which is behind a `&` reference
 --> src/main.rs:6:9
  |
5 |     for (name, count) in stock.iter_mut() {
  |                          ---------------- this iterator yields `&` references
6 |         *name = "plums";
  |         ^^^^^^^^^^^^^^^ `name` is a `&` reference, so it cannot be written to

For more information about this error, try `rustc --explain E0594`.
error: could not compile `iters` (bin "iters") due to 1 previous error
```

- [E0594](https://doc.rust-lang.org/error_codes/E0594.html), "cannot assign to `*name`, which is behind a `&` reference", with "this iterator yields `&` references" on `iter_mut()`.
- A key decides where its pair is stored, by its hash, so changing it in place would leave the pair in the wrong spot. The std docs say the same of a `HashSet`: "mutating the keys of a `HashSet<T>` could put the collection into an inconsistent state if the key hashes change, so this collection only offers `iter()`."

## Your own iterator

The std docs: "Creating an iterator of your own involves two steps: creating a struct to hold the iterator's state, and then implementing `Iterator` for that struct." Their example, `Counter`, counts from 1 to 5:

```console runnable
$ cat src/main.rs
/// An iterator which counts from one to five
struct Counter {
    count: usize,
}

impl Counter {
    fn new() -> Counter {
        Counter { count: 0 }
    }
}

impl Iterator for Counter {
    type Item = usize;

    fn next(&mut self) -> Option<Self::Item> {
        self.count += 1;

        if self.count < 6 {
            Some(self.count)
        } else {
            None
        }
    }
}

fn main() {
    let mut counter = Counter::new();
    println!("{:?} {:?}", counter.next(), counter.next());

    for n in counter {
        println!("the for loop got {n}");
    }

    let total: usize = Counter::new().sum();
    println!("sum {total}");
}
$ cargo run -q
Some(1) Some(2)
the for loop got 3
the for loop got 4
the for loop got 5
sum 15
```

- `Counter` holds one number, the count so far. `new` starts it at 0.
- `type Item = usize` says what the iterator gives. `next` adds 1 to the count and returns it while it's under 6, then `None`.
- `counter.next()` twice gives `Some(1)` and `Some(2)`. The `for` loop then takes `counter` and carries on from there: 3, 4 and 5.
- `Counter::new().sum()` adds up a fresh counter: 15. `sum` is one of the methods `Iterator` provides, built on `next`, and an implementation gets all of them. The trait's page lists 75, a few of them nightly-only, and the next lessons cover the common ones.

`next` is required, and so is `type Item`:

```console runnable
$ sed -n 12,15p src/main.rs
impl Iterator for Counter {
    fn next(&mut self) -> Option<usize> {
        self.count += 1;

$ cargo build
   Compiling iters v0.1.0 (/home/learner/lab/iters)
error[E0046]: not all trait items implemented, missing: `Item`
  --> src/main.rs:12:1
   |
12 | impl Iterator for Counter {
   | ^^^^^^^^^^^^^^^^^^^^^^^^^ missing `Item` in implementation
   |
   = help: implement the missing item: `type Item = /* Type */;`

For more information about this error, try `rustc --explain E0046`.
error: could not compile `iters` (bin "iters") due to 1 previous error
```

- [E0046](https://doc.rust-lang.org/error_codes/E0046.html), "not all trait items implemented, missing: `Item`". `next` returns `Option<usize>`, which is right, but the trait asks for `Item` to be named, and rustc doesn't take it from `next`.
- The help gives the line to add, `type Item = /* Type */;`.

A `println!` in `next` shows each call a `for` loop makes:

```console runnable
$ cat src/main.rs
struct Counter {
    count: usize,
}

impl Iterator for Counter {
    type Item = usize;

    fn next(&mut self) -> Option<Self::Item> {
        self.count += 1;
        println!("  next, count is {}", self.count);
        if self.count < 6 {
            Some(self.count)
        } else {
            None
        }
    }
}

fn main() {
    let counter = Counter { count: 0 };
    println!("made a counter");
    for n in counter {
        println!("got {n}");
    }
    println!("done");
}
$ cargo run -q
made a counter
  next, count is 1
got 1
  next, count is 2
got 2
  next, count is 3
got 3
  next, count is 4
got 4
  next, count is 5
got 5
  next, count is 6
done
```

- Making the counter calls nothing: "made a counter" comes first. Nothing happens until something calls `next`.
- The loop calls `next` six times for five items. The sixth call returns `None`, and the loop ends without running its body.

## Iterators over borrowed data

An iterator can hold a reference into data it doesn't own, as the string splitters in [[lifetimes]] do. `Pairs` hands out each two neighbors of a slice:

```console runnable
$ cat src/main.rs
struct Pairs<'a> {
    items: &'a [i32],
}

impl<'a> Iterator for Pairs<'a> {
    type Item = (&'a i32, &'a i32);

    fn next(&mut self) -> Option<Self::Item> {
        if self.items.len() < 2 {
            return None;
        }
        let pair = (&self.items[0], &self.items[1]);
        self.items = &self.items[1..];
        Some(pair)
    }
}

fn main() {
    let temps = vec![12, 15, 11, 18];
    let pairs = Pairs { items: &temps };
    for (a, b) in pairs {
        println!("{a} -> {b}: {}", b - a);
    }
}
$ cargo run -q
12 -> 15: 3
15 -> 11: -4
11 -> 18: 7
```

- `items` is the part of the slice still to go. Each `next` returns the first two items as a pair of references, then drops the first item: `self.items = &self.items[1..]`.
- `type Item = (&'a i32, &'a i32)`: the references borrow the slice, for `'a`, the lifetime `Pairs` was made with.
- Four temperatures give three pairs, and the loop prints each change.

Leave the lifetime off `Item`, as you could in a function's signature, and rustc stops:

```console runnable
$ grep -n "type Item" src/main.rs
6:    type Item = (&i32, &i32);
$ cargo build
   Compiling iters v0.1.0 (/home/learner/lab/iters)
error: associated type `Iterator::Item` is declared without lifetime parameters, so using a borrowed type for them requires that lifetime to come from the implemented type
 --> src/main.rs:6:18
  |
6 |     type Item = (&i32, &i32);
  |                  ^
  |
note: you can't create an `Iterator` that borrows each `Item` from itself, but you can instead create a new type that borrows your existing type and implement `Iterator` for that new type
 --> src/main.rs:5:23
  |
5 | impl<'a> Iterator for Pairs<'a> {
  |                       ^^^^^^^^^

error: associated type `Iterator::Item` is declared without lifetime parameters, so using a borrowed type for them requires that lifetime to come from the implemented type
 --> src/main.rs:6:24
  |
6 |     type Item = (&i32, &i32);
  |                        ^
  |
note: you can't create an `Iterator` that borrows each `Item` from itself, but you can instead create a new type that borrows your existing type and implement `Iterator` for that new type
 --> src/main.rs:5:23
  |
5 | impl<'a> Iterator for Pairs<'a> {
  |                       ^^^^^^^^^

error: could not compile `iters` (bin "iters") due to 2 previous errors
```

- "associated type `Iterator::Item` is declared without lifetime parameters, so using a borrowed type for them requires that lifetime to come from the implemented type". The elision rules from [[lifetimes]] cover functions. `type Item` has nothing to elide from, so it names `'a`.
- The note: "you can't create an `Iterator` that borrows each `Item` from itself". `next` takes `&mut self` for one call only, and the item it returns can't hold on to that borrow. The items have to borrow something that outlives the iterator, as `Pairs` borrows the slice.

So the items can outlive the iterator:

```console runnable
$ sed -n 18,25p src/main.rs
fn main() {
    let temps = vec![12, 15, 11, 18];
    let first = {
        let mut pairs = Pairs { items: &temps };
        pairs.next()
    };
    println!("{first:?}");
}
$ cargo run -q
Some((12, 15))
```

- `pairs` is made and dropped inside the block, and `first` keeps the pair it returned: `Some((12, 15))`. The pair borrows `temps`, not `pairs`.
- The standard library has this iterator already: `temps.windows(2)` gives each two neighbors as a slice.

## Check yourself

```quiz
id: next-after-none
question: "`let mut it = vec![1, 2].iter();` What do three calls to `it.next()` return?"
options:
  - text: "`Some(&1)`, `Some(&2)`, `None`"
    correct: true
  - text: "`Some(1)`, `Some(2)`, `None`"
    why: "`iter()` gives references. `{:?}` prints them like the values, but the items are `&i32`."
  - text: "`Some(&1)`, `Some(&2)`, then a panic"
    why: "An iterator says it's finished by returning `None`. It doesn't panic."
explain: "`next` returns `Some(item)` while there are items, then `None`."
```

```quiz
id: for-needs-no-mut
question: "Why does `let it = v.iter(); for x in it { }` compile, when `it.next()` needs `let mut it`?"
options:
  - text: "The loop moves `it` into a binding of its own, `mut iter`, and calls `next` on that"
    correct: true
  - text: "A `for` loop calls a version of `next` that takes `&self`"
    why: "There's one `next`, and it takes `&mut self`. The loop calls it on its own mutable binding."
  - text: "`for` copies the iterator"
    why: "`into_iter` takes the iterator by value: it's moved into the loop, and can't be used after."
explain: "A `for` loop is `match IntoIterator::into_iter(it) { mut iter => loop { ... } }`."
```

```quiz
id: pick-the-form
question: "A loop has to double every number in `v: Vec<i32>` in place, and keep `v` for later. Which does it use?"
options:
  - text: "`for x in v.iter_mut() { *x *= 2; }`, or `for x in &mut v`"
    correct: true
  - text: "`for x in v.iter() { *x *= 2; }`"
    why: "`iter()` gives `&i32`, and you can't assign through a shared reference: E0594."
  - text: "`for x in v.into_iter() { x *= 2; }`"
    why: "`into_iter()` moves the numbers out and uses up `v`, so there's nothing to keep."
explain: "`iter` for `&T`, `iter_mut` for `&mut T`, `into_iter` for `T`."
```

```quiz
id: into-iter-on-a-ref
question: "`fn total(scores: &[i32]) -> i32` loops `for s in scores.into_iter()`. What is `s`, and what happens to the caller's vector?"
options:
  - text: "`s` is a `&i32`, and the vector is untouched: `into_iter` on a reference gives references"
    correct: true
  - text: "`s` is an `i32`, and the caller's vector is moved"
    why: "`total` only has a reference. Clippy's `into_iter_on_ref`: \"will not consume the `slice`\"."
  - text: "It doesn't compile: slices have no `into_iter`"
    why: "`&[i32]` implements `IntoIterator`. That's what `for s in scores` uses."
explain: "Write `scores.iter()`: it does the same, and says so."
```

```quiz
id: item-required
question: "`impl Iterator for Counter { fn next(&mut self) -> Option<usize> { ... } }` gets E0046. What's missing?"
options:
  - text: "`type Item = usize;`: the trait requires the associated type to be named, even though `next` already says `usize`"
    correct: true
  - text: "`fn new() -> Self`"
    why: "`new` is a convention for making the struct, not part of `Iterator`."
  - text: "A `for` loop implementation"
    why: "Every `Iterator` gets `IntoIterator`, and so `for`, from the standard library."
explain: "\"not all trait items implemented, missing: `Item`\"."
```

```quiz
id: item-lifetime
question: "`struct Words<'a> { rest: &'a str }` implements `Iterator`. Which `Item` lets callers keep the words after the iterator is gone?"
options:
  - text: "`type Item = &'a str;`"
    correct: true
  - text: "`type Item = &str;`"
    why: "That doesn't compile: `Item` \"is declared without lifetime parameters\", so there's no elision to fill it in."
  - text: "`type Item = String;`"
    why: "That works, but each word is a new `String`, copied out of the text. `&'a str` borrows it."
explain: "With `'a`, each word borrows the text the iterator was made from, not the iterator."
```

```command
id: explain-e0594
question: "Print rustc's explanation of E0594, the error for assigning through a shared reference, as `iter()` and a map's keys give."
accept: [rustc --explain E0594]
pattern: '^rustc --explain E0594$'
placeholder: rustc …
```

## Practice

```task
id: collatz-iterator
title: The Collatz sequence
goal: |
  `~/lab/crates/collatz` has a `Collatz` struct and an `impl Iterator for Collatz` that doesn't compile: E0046, "not all trait items implemented, missing: `Item`". Its `next` is a `todo!()`. Finish the iterator, so `collatz(start)` gives the Collatz sequence from `start`:

  - each number is followed by its half if it's even, or by three times it plus one if it's odd: 6 gives 6, 3, 10, 5, 16, 8, 4, 2, 1
  - the sequence ends at the first 1, which it includes, and `next` returns `None` from then on
  - `collatz(0)` gives nothing
hints:
  - "E0046's help gives the line to add. The numbers are `u64`s."
  - "`upcoming` holds the number `next` returns next, or `None` once the sequence is over. `let current = self.upcoming?;` returns `None` for you when it's `None`."
  - "Work out what comes after `current` and store it in `upcoming`, `None` after a 1, then return `Some(current)`."
folder: /home/learner/lab/crates/collatz
setup: |
  @include shared/iterator-trait.sh
checks:
  - name: collatz passes the tests
    run: |
      sy-test /home/learner/lab/crates/collatz <<'RS'
      use collatz::collatz;

      #[test]
      fn from_six() {
          let numbers: Vec<u64> = collatz(6).collect();
          assert_eq!(numbers, [6, 3, 10, 5, 16, 8, 4, 2, 1]);
      }

      #[test]
      fn ends_at_one() {
          let numbers: Vec<u64> = collatz(1).collect();
          assert_eq!(numbers, [1]);
          assert_eq!(collatz(27).count(), 112);
          assert_eq!(collatz(27).max(), Some(9232));
      }

      #[test]
      fn zero_gives_nothing() {
          assert_eq!(collatz(0).next(), None);
      }

      #[test]
      fn stays_finished() {
          let mut c = collatz(2);
          assert_eq!(c.next(), Some(2));
          assert_eq!(c.next(), Some(1));
          assert_eq!(c.next(), None);
          assert_eq!(c.next(), None);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/collatz
    expect: ok
solution: |
  cd /home/learner/lab/crates/collatz
  cat > src/lib.rs <<'RS'
  /// The Collatz sequence from a number: each number is followed by its half if it's even, or by
  /// three times it plus one if it's odd, and the sequence ends at the first 1.
  pub struct Collatz {
      upcoming: Option<u64>,
  }

  /// The Collatz sequence that starts at `start`. Starting at 0 gives nothing.
  pub fn collatz(start: u64) -> Collatz {
      Collatz {
          upcoming: if start == 0 { None } else { Some(start) },
      }
  }

  impl Iterator for Collatz {
      type Item = u64;

      fn next(&mut self) -> Option<u64> {
          let current = self.upcoming?;
          self.upcoming = if current == 1 {
              None
          } else if current % 2 == 0 {
              Some(current / 2)
          } else {
              Some(3 * current + 1)
          };
          Some(current)
      }
  }
  RS
  cargo build
```

```task
id: runs-of-characters
title: Runs of a character
goal: |
  `~/lab/crates/runs` has an iterator over a borrowed `&str`, `Runs<'a>`, that doesn't compile: its `type Item = &str` is "declared without lifetime parameters". Its `next` is a `todo!()`. Finish it, so `runs(text)` gives the runs of one character repeated in `text`, in order:

  - `runs("aaabcc")` gives `"aaa"`, `"b"` and `"cc"`, and `runs("")` gives nothing
  - a run is of characters, not bytes: `runs("héé!!")` gives `"h"`, `"éé"` and `"!!"`
  - each run borrows `text`, so it can be kept after the iterator is gone
hints:
  - "`Item` takes its lifetime from the impl: `type Item = &'a str;`."
  - "`self.rest.chars().next()?` is the first character of what's left, or returns `None` when nothing is. `self.rest.find(|c| c != first)` is the byte index of the first character that differs, if any."
  - "`self.rest.split_at(end)` splits at a byte index into the run and the rest. Keep the rest in `self.rest` and return the run."
folder: /home/learner/lab/crates/runs
setup: |
  @include shared/iterator-trait.sh
checks:
  - name: runs passes the tests
    run: |
      sy-test /home/learner/lab/crates/runs <<'RS'
      use runs::runs;

      #[test]
      fn runs_in_order() {
          let all: Vec<&str> = runs("aaabcc").collect();
          assert_eq!(all, ["aaa", "b", "cc"]);
      }

      #[test]
      fn empty_text_has_no_runs() {
          assert_eq!(runs("").next(), None);
      }

      #[test]
      fn characters_not_bytes() {
          let all: Vec<&str> = runs("héé!!").collect();
          assert_eq!(all, ["h", "éé", "!!"]);
      }

      fn longest_run(text: &str) -> &str {
          let mut best = "";
          for run in runs(text) {
              if run.len() > best.len() {
                  best = run;
              }
          }
          best
      }

      #[test]
      fn runs_borrow_the_text() {
          let text = String::from("abbccc");
          assert_eq!(longest_run(&text), "ccc");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/runs
    expect: ok
solution: |
  cd /home/learner/lab/crates/runs
  cat > src/lib.rs <<'RS'
  /// The runs of one character repeated in a text, in order: `"aaabcc"` gives `"aaa"`, `"b"` and
  /// `"cc"`.
  pub struct Runs<'a> {
      rest: &'a str,
  }

  /// The runs of `text`.
  pub fn runs(text: &str) -> Runs<'_> {
      Runs { rest: text }
  }

  impl<'a> Iterator for Runs<'a> {
      type Item = &'a str;

      fn next(&mut self) -> Option<Self::Item> {
          let first = self.rest.chars().next()?;
          let end = self.rest.find(|c| c != first).unwrap_or(self.rest.len());
          let (run, rest) = self.rest.split_at(end);
          self.rest = rest;
          Some(run)
      }
  }
  RS
  cargo build
```

```task
id: three-ways-through
title: Three ways through a team
goal: |
  `~/lab/crates/roster` loops over players three times, each with the wrong iterator. `add_bonus` is E0594, "cannot assign to `p.score`, which is behind a `&` reference", and `keep_at_least` is E0308 on the `kept` it returns. `total` compiles, but Clippy rejects it. Fix each loop, so:

  - `total(players)` returns the sum of the scores, and leaves `players` as it was
  - `add_bonus(players, bonus)` adds `bonus` to every score, up to at most 100
  - `keep_at_least(players, min)` returns the players scoring at least `min`, in order, moved out of `players`: `Player` can't be cloned
hints:
  - "`iter()` gives `&Player`, `iter_mut()` gives `&mut Player`, and `into_iter()` on a `Vec<Player>` gives each `Player`."
  - "`add_bonus` changes the players where they are: `iter_mut()`. `keep_at_least` owns its vector and hands players on: `into_iter()`."
  - "In `total`, `players` is a `&[Player]`, so `into_iter()` gives references, the same as `iter()`. Clippy's `into_iter_on_ref` asks for `iter()`."
folder: /home/learner/lab/crates/roster
setup: |
  @include shared/iterator-trait.sh
checks:
  - name: roster passes the tests
    run: |
      sy-test /home/learner/lab/crates/roster <<'RS'
      use roster::{Player, add_bonus, keep_at_least, total};

      fn team() -> Vec<Player> {
          vec![
              Player { name: String::from("ada"), score: 90 },
              Player { name: String::from("grace"), score: 60 },
              Player { name: String::from("ferris"), score: 98 },
          ]
      }

      #[test]
      fn total_of_the_scores() {
          let players = team();
          assert_eq!(total(&players), 248);
          assert_eq!(players.len(), 3);
          assert_eq!(total(&[]), 0);
      }

      #[test]
      fn bonus_up_to_100() {
          let mut players = team();
          add_bonus(&mut players, 5);
          let scores: Vec<u32> = players.iter().map(|p| p.score).collect();
          assert_eq!(scores, [95, 65, 100]);
      }

      #[test]
      fn keeps_the_best_in_order() {
          let kept = keep_at_least(team(), 90);
          let names: Vec<&str> = kept.iter().map(|p| p.name.as_str()).collect();
          assert_eq!(names, ["ada", "ferris"]);
          assert!(keep_at_least(team(), 100).is_empty());
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/roster
    expect: ok
solution: |
  cd /home/learner/lab/crates/roster
  cat > src/lib.rs <<'RS'
  /// A player and their score.
  pub struct Player {
      pub name: String,
      pub score: u32,
  }

  /// The total of the players' scores.
  pub fn total(players: &[Player]) -> u32 {
      let mut sum = 0;
      for p in players.iter() {
          sum += p.score;
      }
      sum
  }

  /// Adds `bonus` to every player's score, up to at most 100.
  pub fn add_bonus(players: &mut [Player], bonus: u32) {
      for p in players.iter_mut() {
          p.score = (p.score + bonus).min(100);
      }
  }

  /// The players scoring at least `min`, in order, taken out of `players`.
  pub fn keep_at_least(players: Vec<Player>, min: u32) -> Vec<Player> {
      let mut kept = Vec::new();
      for p in players.into_iter() {
          if p.score >= min {
              kept.push(p);
          }
      }
      kept
  }
  RS
  cargo build
```
