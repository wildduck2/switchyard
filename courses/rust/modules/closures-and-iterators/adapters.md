---
id: adapters
title: "Adapters"
summary: "An adapter is a method on `Iterator` that takes an iterator and gives back a new one, and it does nothing until something consumes it. This lesson chains `map` and `filter`, follows each item as `collect` pulls it through the chain, then takes the other adapters by what they do: `filter_map` and `flat_map` by what their closure returns, `enumerate`, `zip`, `skip`, `take` and `take_while` to number, pair and cut, `rev` to go backwards, `peekable` to look ahead, and `scan` to carry a running total. On the way: the unused `Map` warning, E0599 on a `Vec`, the double reference in `filter`, E0277 from a `map` that should be a `flat_map` and from `rev` on an endless range, and two of Clippy's suggestions."
minutes: 45
objectives:
  - "Say why an adapter on its own does nothing, and consume a chain with `collect`"
  - "Follow a chain of adapters item by item, in the order `collect` pulls them through"
  - "Choose between `map`, `filter`, `filter_map` and `flat_map` by what the closure returns"
  - "Number, pair and cut iterators with `enumerate`, `zip`, `skip`, `take` and `take_while`, and reverse them with `rev`"
  - "Look ahead with `peekable`, and carry state from item to item with `scan`"
sources:
  - title: The Rust Programming Language, Processing a Series of Items with Iterators
    url: https://doc.rust-lang.org/book/ch13-02-iterators.html
  - title: The standard library, module std::iter
    url: https://doc.rust-lang.org/std/iter/index.html
  - title: The standard library, trait Iterator
    url: https://doc.rust-lang.org/std/iter/trait.Iterator.html
  - title: The standard library, struct Peekable
    url: https://doc.rust-lang.org/std/iter/struct.Peekable.html
  - title: The standard library, trait DoubleEndedIterator
    url: https://doc.rust-lang.org/std/iter/trait.DoubleEndedIterator.html
resources:
  - title: Rust by Example, Iterating over Results
    url: https://doc.rust-lang.org/rust-by-example/error/iter_result.html
    kind: guide
    note: "`filter_map` to skip the strings that don't parse, and three other ways to treat them: keep the errors on the side, stop at the first, or split the two with `partition`."
  - title: The Rust Programming Language, Clarifying Code with Iterator Adapters
    url: https://doc.rust-lang.org/book/ch13-03-improving-our-io-project.html#clarifying-code-with-iterator-adapters
    kind: book
    note: "A search function that pushes each matching line into a vector, rewritten as `filter` and `collect`."
---

## Adapters make new iterators

The last lesson's iterators handed out items with `next`. Most code doesn't call `next` itself. It calls methods that `Iterator` provides, and the first kind is the adapter. The Book: "Iterator adapters are methods defined on the `Iterator` trait that don't consume the iterator. Instead, they produce different iterators by changing some aspect of the original iterator."

`map` is one. It takes a closure, and the new iterator calls it on each item. The Book's Listing 13-14, in a new package, `adapters`:

```console runnable
$ cargo new adapters
    Creating binary (application) `adapters` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn main() {
    let v1: Vec<i32> = vec![1, 2, 3];

    v1.iter().map(|x| x + 1);
}
$ cargo build
   Compiling adapters v0.1.0 (/home/learner/lab/adapters)
warning: unused `Map` that must be used
 --> src/main.rs:4:5
  |
4 |     v1.iter().map(|x| x + 1);
  |     ^^^^^^^^^^^^^^^^^^^^^^^^
  |
  = note: iterators are lazy and do nothing unless consumed
  = note: `#[warn(unused_must_use)]` (part of `#[warn(unused)]`) on by default
help: use `let _ = ...` to ignore the resulting value
  |
4 |     let _ = v1.iter().map(|x| x + 1);
  |     +++++++

warning: `adapters` (bin "adapters") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
```

- It compiles, with a warning: "unused `Map` that must be used". `map` returns a value of type `Map`, a struct that holds the iterator and the closure, and the program drops it.
- The note says why that's worth a warning: "iterators are lazy and do nothing unless consumed". The Book: "The code in Listing 13-14 doesn't do anything; the closure we've specified never gets called."
- Every adapter returns a struct of its own like `Map`. The std docs: "there is one for each iterator and iterator adapter."

To get anything, something has to call `next` on the `Map`. `collect` does, until `None`, and builds a collection from the items, as in the Book's Listing 13-15:

```console runnable
$ cat src/main.rs
fn main() {
    let v1: Vec<i32> = vec![1, 2, 3];

    let v2: Vec<_> = v1.iter().map(|x| x + 1).collect();

    println!("{v2:?}");
}
$ cargo run -q
[2, 3, 4]
```

- `collect` consumes the iterator: it takes it by value and calls `next` until it's used up. The next lesson covers it and the other consumers.
- `Vec<_>` tells `collect` to build a vector, and `_` leaves the item type for rustc to work out: `i32`, what the closure returns.
- `v1` is still there afterwards. `iter()` borrows it, and the closure gets each `&i32`: `x + 1` adds through the reference, as `+=` did in the last lesson.

The std docs' section on laziness adds what to do when you want a closure's side effects, such as a `println!`, rather than new items: "The idiomatic way to write a `map` for its side effects is to use a `for` loop or call the `for_each` method".

Adapters are methods of `Iterator`, so a collection doesn't have them:

```console runnable
$ cat src/main.rs
fn main() {
    let v1: Vec<i32> = vec![1, 2, 3];
    let v2: Vec<i32> = v1.map(|x| x + 1).collect();
    println!("{v2:?}");
}
$ cargo build
   Compiling adapters v0.1.0 (/home/learner/lab/adapters)
error[E0599]: no method named `map` found for struct `Vec<i32>` in the current scope
 --> src/main.rs:3:27
  |
3 |     let v2: Vec<i32> = v1.map(|x| x + 1).collect();
  |                           ^^^ `Vec<i32>` is not an iterator
  |
help: call `.into_iter()` first
  |
3 |     let v2: Vec<i32> = v1.into_iter().map(|x| x + 1).collect();
  |                           ++++++++++++

For more information about this error, try `rustc --explain E0599`.
error: could not compile `adapters` (bin "adapters") due to 1 previous error
```

- [E0599](https://doc.rust-lang.org/error_codes/E0599.html), "no method named `map` found for struct `Vec<i32>`", with the label "`Vec<i32>` is not an iterator".
- The help adds `.into_iter()`, which moves the numbers out of `v1`. `.iter()` would work as well and leave `v1` behind: the closure would get `&i32`, and `x + 1` adds through it.

## Pulled through one at a time

A chain is adapters one after another, each taking the iterator before it. Put a `println!` in each closure, and the output shows the order things happen in:

```console runnable
$ cat src/main.rs
fn main() {
    let v = vec![1, 2, 3, 4];
    let big: Vec<i32> = v
        .iter()
        .map(|x| {
            println!("map {x}");
            x * 10
        })
        .filter(|x| {
            println!("  filter {x}");
            *x > 15
        })
        .collect();
    println!("{big:?}");
}
$ cargo run -q
map 1
  filter 10
map 2
  filter 20
map 3
  filter 30
map 4
  filter 40
[20, 30, 40]
```

- The output isn't `map` four times and then `filter` four times. Each number goes through `map` and then `filter` before the next one starts.
- `collect` calls `next` on the `Filter`. To answer, `Filter` calls `next` on the `Map`, and `Map` calls `next` on the slice iterator, gets `&1`, and returns `Some(10)`.
- `10 > 15` is false, so `Filter` drops it and calls `next` on the `Map` again, all inside `collect`'s first call. `20` passes, and that call returns `Some(20)`.
- When the slice iterator returns `None`, `Map` and `Filter` return it too, and `collect` returns the vector: `[20, 30, 40]`.

```diagram iterator-pipeline
collect pulls: each next() call goes down the chain to v.iter(), and one item comes back up through map and filter at a time.
```

The value the chain builds is the adapters' structs, one inside the next. Give it a type it isn't, and rustc names the type it is:

```console runnable
$ cat src/main.rs
fn main() {
    let v = vec![1, 2, 3, 4];
    let chain: () = v.iter().map(|x| x * 10).filter(|x| *x > 15);
}
$ cargo build
   Compiling adapters v0.1.0 (/home/learner/lab/adapters)
error[E0308]: mismatched types
 --> src/main.rs:3:21
  |
3 |     let chain: () = v.iter().map(|x| x * 10).filter(|x| *x > 15);
  |                --   ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ expected `()`, found `Filter<_, {closure@...}>`
  |                |
  |                expected due to this
  |
  = note: expected unit type `()`
                found struct `Filter<Map<std::slice::Iter<'_, {integer}>, {closure@src/main.rs:3:34: 3:37}>, {closure@src/main.rs:3:53: 3:56}>`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `adapters` (bin "adapters") due to 1 previous error
```

- `Filter<Map<std::slice::Iter<'_, {integer}>, {closure@...}>, {closure@...}>`: a `Filter` holding a `Map`, holding the slice iterator. Each closure has a type of its own, written with where it is in the file.
- [[generics-and-traits]] wrote one such type out, `StepBy<Range<u32>>`, and returned it as `impl Iterator<Item = u32>` instead. With a closure in the chain, `impl Iterator` is the only way to return it: a closure's type has no name to write.

## Closures that take references

`filter`'s closure decides whether an item stays. The std docs: "Given an element the closure must return `true` or `false`. The returned iterator will yield only the elements for which the closure returns `true`." It gets each item by reference, so that it can look at the item and pass it on. Its bound: `P: FnMut(&Self::Item) -> bool`.

With `v.iter()`, the items are references already, so the closure gets a reference to a reference:

```console runnable
$ cat src/main.rs
fn main() {
    let v = vec![1, 2, 3, 4];
    let big: Vec<&i32> = v.iter().filter(|x| x > 2).collect();
    println!("{big:?}");
}
$ cargo build
   Compiling adapters v0.1.0 (/home/learner/lab/adapters)
error[E0308]: mismatched types
 --> src/main.rs:3:50
  |
3 |     let big: Vec<&i32> = v.iter().filter(|x| x > 2).collect();
  |                                                  ^ expected `&&_`, found integer
  |
  = note: expected reference `&&_`
                  found type `{integer}`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `adapters` (bin "adapters") due to 1 previous error
```

- E0308, "expected `&&_`, found integer". `x` is a `&&i32`, and comparing it to `2` needs two references on the right too.
- The std docs on `filter`: "Because the closure passed to `filter()` takes a reference, and many iterators iterate over references, this leads to a possibly confusing situation, where the type of the closure is a double reference".

Two ways out:

```console runnable
$ cat src/main.rs
fn main() {
    let v = vec![1, 2, 3, 4];
    let a: Vec<&i32> = v.iter().filter(|x| **x > 2).collect();
    let b: Vec<i32> = v.iter().copied().filter(|&x| x > 2).collect();
    println!("{a:?} {b:?}");
}
$ cargo run -q
[3, 4] [3, 4]
```

- `**x > 2` follows both references to the `i32`. The items stay `&i32`, so `a` is a `Vec<&i32>`.
- `copied()` turns the `&i32` items into `i32` copies first. Its docs: "This is useful when you have an iterator over `&T`, but you need an iterator over `T`." `filter`'s closure then gets a `&i32`, and the pattern `|&x|` takes the `i32` out of it.
- The std docs show the same with patterns only: `|&x| *x > 1` and `|&&x| x > 1`.
- `map` has no such layer: its bound is `FnMut(Self::Item) -> B`, so its closure gets the item itself.

Like any closure, these can use variables from around them. The Book's Listing 13-16 filters a vector of shoes by a size that's passed in:

```console runnable
$ cat src/main.rs
struct Shoe {
    size: u32,
    style: String,
}

fn shoes_in_size(shoes: Vec<Shoe>, shoe_size: u32) -> Vec<Shoe> {
    shoes.into_iter().filter(|s| s.size == shoe_size).collect()
}

fn main() {
    let shoes = vec![
        Shoe {
            size: 10,
            style: String::from("sneaker"),
        },
        Shoe {
            size: 13,
            style: String::from("sandal"),
        },
        Shoe {
            size: 10,
            style: String::from("boot"),
        },
    ];

    for shoe in shoes_in_size(shoes, 10) {
        println!("{} {}", shoe.size, shoe.style);
    }
}
$ cargo run -q
10 sneaker
10 boot
```

- `shoes.into_iter()` takes ownership of the vector, so `filter` gets each `Shoe`, by reference, and the kept ones are moved into the new vector.
- The closure uses `shoe_size`, a parameter of `shoes_in_size`. The Book: "The closure captures the `shoe_size` parameter from the environment and compares the value with each shoe's size, keeping only shoes of the size specified."
- The bounds say `FnMut`, so an adapter's closure may change what it captures as well, such as a count of the items it has seen.

## What the closure returns

Four adapters differ in what their closure gives back:

| Adapter | Its closure returns | The new iterator gives |
|---|---|---|
| `map(f)` | any value | each value `f` returns |
| `filter(p)` | `bool`, given `&item` | the items `p` returned `true` for |
| `filter_map(f)` | an `Option` | the value in each `Some`, skipping each `None` |
| `flat_map(f)` | anything iterable | each item of each |

`filter_map` "Creates an iterator that both filters and maps." Parsing is the usual case: `parse` returns a `Result`, and `ok()` turns it into an `Option`:

```console runnable
$ cat src/main.rs
fn main() {
    let words = ["3", "seven", "11", "-2", "4.5"];
    let numbers: Vec<i32> = words.iter().filter_map(|w| w.parse().ok()).collect();
    println!("{numbers:?}");
}
$ cargo run -q
[3, 11, -2]
```

- `"seven"` isn't a number, and `"4.5"` isn't an `i32`, so their closures return `None`, and they're skipped. The rest come out as numbers: `[3, 11, -2]`.
- Nothing says `i32` in the closure. `collect` into a `Vec<i32>` means `filter_map` gives `i32`s, so the `Option` holds an `i32`, so `parse` parses one.

A closure that returns an iterator is where `map` goes wrong. `split_whitespace` returns an iterator over a line's words:

```console runnable
$ cat src/main.rs
fn main() {
    let lines = ["the quick fox", "", "jumps over"];
    let words: Vec<&str> = lines.iter().map(|line| line.split_whitespace()).collect();
    println!("{words:?}");
}
$ cargo build
   Compiling adapters v0.1.0 (/home/learner/lab/adapters)
error[E0277]: a value of type `Vec<&str>` cannot be built from an iterator over elements of type `SplitWhitespace<'_>`
    --> src/main.rs:3:77
     |
   3 |     let words: Vec<&str> = lines.iter().map(|line| line.split_whitespace()).collect();
     |                                                                             ^^^^^^^ value of type `Vec<&str>` cannot be built from `std::iter::Iterator<Item=SplitWhitespace<'_>>`
     |
help: the trait `FromIterator<SplitWhitespace<'_>>` is not implemented for `Vec<&str>`
      but trait `FromIterator<&str>` is implemented for it
    --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/vec/mod.rs:3993:1
     |
3993 | impl<T> FromIterator<T> for Vec<T> {
     | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
     = help: for that trait implementation, expected `&str`, found `SplitWhitespace<'_>`
note: the method call chain might not have had the expected associated types
    --> src/main.rs:3:41
     |
   2 |     let lines = ["the quick fox", "", "jumps over"];
     |                 ----------------------------------- this expression has type `[&str; 3]`
   3 |     let words: Vec<&str> = lines.iter().map(|line| line.split_whitespace()).collect();
     |                                  ------ ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `Iterator::Item` changed to `SplitWhitespace<'_>` here
     |                                  |
     |                                  `Iterator::Item` is `&&str` here
note: required by a bound in `collect`
    --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/iter/traits/iterator.rs:2073:19
     |
2073 |     fn collect<B: FromIterator<Self::Item>>(self) -> B
     |                   ^^^^^^^^^^^^^^^^^^^^^^^^ required by this bound in `Iterator::collect`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `adapters` (bin "adapters") due to 1 previous error
```

- [E0277](https://doc.rust-lang.org/error_codes/E0277.html), "a value of type `Vec<&str>` cannot be built from an iterator over elements of type `SplitWhitespace<'_>`". `map` made one item per line, and each item is an iterator, not a word.
- The note follows the item type down the chain: "`Iterator::Item` is `&&str` here", after `iter()`, then "`Iterator::Item` changed to `SplitWhitespace<'_>` here", after `map`.

`flat_map` takes the items out of each iterator the closure returns. Its docs: "map's closure returns one item for each element, and `flat_map()`'s closure returns an iterator for each element."

```console runnable
$ cat src/main.rs
fn main() {
    let lines = ["the quick fox", "", "jumps over"];
    let words: Vec<&str> = lines
        .iter()
        .flat_map(|line| line.split_whitespace())
        .collect();
    println!("{words:?}");

    let nested = vec![vec![1, 2], vec![], vec![3]];
    let flat: Vec<i32> = nested.into_iter().flatten().collect();
    println!("{flat:?}");
}
$ cargo run -q
["the", "quick", "fox", "jumps", "over"]
[1, 2, 3]
```

- Each line's words come out in order, and the empty line adds none: five words.
- `flatten` does the same for items that are iterable already: a `Vec` of vectors becomes their numbers, `[1, 2, 3]`, and the empty vector adds nothing. The docs: "You can think of `flat_map(f)` as the semantic equivalent of mapping, and then flattening as in `map(f).flatten()`."

Clippy knows these pairs. Write the `map` and the `flatten` out, and it suggests the one adapter:

```console runnable
$ cat src/main.rs
fn main() {
    let lines = ["the quick fox", "", "jumps over"];
    let words: Vec<&str> = lines
        .iter()
        .map(|line| line.split_whitespace())
        .flatten()
        .collect();
    println!("{words:?}");
}
$ cargo clippy
    Checking adapters v0.1.0 (/home/learner/lab/adapters)
warning: called `map(..).flatten()` on `Iterator`
 --> src/main.rs:5:10
  |
5 |           .map(|line| line.split_whitespace())
  |  __________^
6 | |         .flatten()
  | |__________________^ help: try replacing `map` with `flat_map` and remove the `.flatten()`: `flat_map(|line| line.split_whitespace())`
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#map_flatten
  = note: `#[warn(clippy::map_flatten)]` on by default

warning: `adapters` (bin "adapters") generated 1 warning (run `cargo clippy --fix --bin "adapters" -p adapters -- ` to apply 1 suggestion)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
```

- `map_flatten`, on by default: "called `map(..).flatten()` on `Iterator`", and the help gives the `flat_map` to write instead.

It does the same for a `filter` that keeps the `Ok`s and a `map` that unwraps them:

```console runnable
$ cat src/main.rs
fn main() {
    let words = ["3", "seven", "11", "-2", "4.5"];
    let numbers: Vec<i32> = words
        .iter()
        .map(|w| w.parse::<i32>())
        .filter(|r| r.is_ok())
        .map(|r| r.unwrap())
        .collect();
    println!("{numbers:?}");
}
$ cargo clippy
    Checking adapters v0.1.0 (/home/learner/lab/adapters)
warning: `filter` for `Ok` followed by `unwrap`
 --> src/main.rs:6:10
  |
6 |           .filter(|r| r.is_ok())
  |  __________^
7 | |         .map(|r| r.unwrap())
  | |____________________________^ help: consider using `flatten` instead: `flatten()`
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#result_filter_map
  = note: `#[warn(clippy::result_filter_map)]` on by default

warning: `adapters` (bin "adapters") generated 1 warning (run `cargo clippy --fix --bin "adapters" -p adapters -- ` to apply 1 suggestion)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.01s
```

- `result_filter_map`: "`filter` for `Ok` followed by `unwrap`", with the help "consider using `flatten` instead". A `Result` is iterable, with one item for `Ok` and none for `Err`, so `flatten` keeps the `Ok` values. An `Option` works the same way, one item for `Some`.

## Numbering, pairing and cutting

`enumerate` numbers the items, and `zip` pairs two iterators:

```console runnable
$ cat src/main.rs
fn main() {
    let names = ["ada", "grace", "ferris"];
    let scores = [90, 60];

    for (i, name) in names.iter().enumerate() {
        println!("{i}: {name}");
    }
    for (name, score) in names.iter().zip(scores.iter()) {
        println!("{name} scored {score}");
    }
}
$ cargo run -q
0: ada
1: grace
2: ferris
ada scored 90
grace scored 60
```

- `enumerate` gives `(i, val)` pairs: "where `i` is the current index of iteration and `val` is the value returned by the iterator". It counts from 0, in a `usize`.
- `zip` takes an item from each iterator at a time, and gives the two as a pair. "If either iterator returns `None`, `next` from the zipped iterator will return `None`." `scores` has two numbers, so the pairs stop at two, and ferris isn't printed.
- `zip` takes anything iterable: `names.iter().zip(&scores)` would do the same.

`skip(n)` drops the first `n` items, `take(n)` keeps the first `n`, and `take_while` keeps items while its closure returns `true`:

```console runnable
$ cat src/main.rs
fn main() {
    let log = ["# log v2", "# started", "load", "parse", "", "stray"];
    let body: Vec<&str> = log
        .iter()
        .skip(2)
        .take_while(|line| !line.is_empty())
        .copied()
        .collect();
    println!("{body:?}");

    let readings = [1, 2, 5, 1];
    let low_start: Vec<i32> = readings.iter().copied().take_while(|&r| r < 3).collect();
    let low: Vec<i32> = readings.iter().copied().filter(|&r| r < 3).collect();
    println!("take_while {low_start:?}, filter {low:?}");

    let some: Vec<u32> = (1..).skip(2).take(3).collect();
    println!("{some:?}");
}
$ cargo run -q
["load", "parse"]
take_while [1, 2], filter [1, 2, 1]
[3, 4, 5]
```

- The first chain skips the two header lines, then takes lines up to the empty one. "After `false` is returned, `take_while()`'s job is over, and the rest of the elements are ignored." `"stray"` is never looked at. `copied()` turns the `&&str` items into `&str`.
- On `[1, 2, 5, 1]`, `take_while` stops at the 5: `[1, 2]`. `filter` looks at every item, and keeps the last 1 too.
- `(1..)` counts up without end. `skip(2).take(3)` makes it finite: `[3, 4, 5]`. The std docs: "It is common to use the `take` iterator adapter to turn an infinite iterator into a finite one".
- `skip_while` is the other half of `take_while`: it drops items while its closure returns `true`, and gives the rest. `step_by(n)`, from [[generics-and-traits]], gives every `n`th item, starting with the first.

## Backwards

`rev` turns an iterator around:

```console runnable
$ cat src/main.rs
fn main() {
    let word = "stressed";
    let backwards: String = word.chars().rev().collect();
    println!("{backwards}");

    for n in (1..=3).rev() {
        print!("{n} ");
    }
    println!("liftoff");
}
$ cargo run -q
desserts
3 2 1 liftoff
```

- `chars().rev()` gives the characters last to first, and `collect` into a `String` joins them: `stressed` backwards is `desserts`.
- `(1..=3).rev()` counts down: 3, 2, 1.

An iterator can only go backwards if it has an end:

```console runnable
$ cat src/main.rs
fn main() {
    let last: Vec<u32> = (1..).rev().take(3).collect();
    println!("{last:?}");
}
$ cargo build
   Compiling adapters v0.1.0 (/home/learner/lab/adapters)
error[E0277]: the trait bound `std::ops::RangeFrom<{integer}>: DoubleEndedIterator` is not satisfied
    --> src/main.rs:2:27
     |
   2 |     let last: Vec<u32> = (1..).rev().take(3).collect();
     |                           ^^^  --- required by a bound introduced by this call
     |                           |
     |                           the trait `DoubleEndedIterator` is not implemented for `std::ops::RangeFrom<{integer}>`
     |
note: required by a bound in `rev`
    --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/iter/traits/iterator.rs:3441:23
     |
3439 |     fn rev(self) -> Rev<Self>
     |        --- required by a bound in this associated function
3440 |     where
3441 |         Self: Sized + DoubleEndedIterator,
     |                       ^^^^^^^^^^^^^^^^^^^ required by this bound in `Iterator::rev`

error[E0599]: the method `take` exists for struct `Rev<std::ops::RangeFrom<{integer}>>`, but its trait bounds were not satisfied
   --> src/main.rs:2:38
    |
  2 |     let last: Vec<u32> = (1..).rev().take(3).collect();
    |                                      ^^^^ method cannot be called on `Rev<std::ops::RangeFrom<{integer}>>` due to unsatisfied trait bounds
    |
   ::: /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/ops/range.rs:197:1
    |
197 | pub struct RangeFrom<Idx> {
    | ------------------------- doesn't satisfy `_: DoubleEndedIterator`
    |
   ::: /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/iter/adapters/rev.rs:15:1
    |
 15 | pub struct Rev<T> {
    | ----------------- doesn't satisfy `Rev<std::ops::RangeFrom<{integer}>>: Iterator`
    |
    = note: the following trait bounds were not satisfied:
            `std::ops::RangeFrom<{integer}>: DoubleEndedIterator`
            which is required by `Rev<std::ops::RangeFrom<{integer}>>: Iterator`
            `Rev<std::ops::RangeFrom<{integer}>>: Iterator`
            which is required by `&mut Rev<std::ops::RangeFrom<{integer}>>: Iterator`

Some errors have detailed explanations: E0277, E0599.
For more information about an error, try `rustc --explain E0277`.
error: could not compile `adapters` (bin "adapters") due to 2 previous errors
```

- E0277, "the trait bound `std::ops::RangeFrom<{integer}>: DoubleEndedIterator` is not satisfied". `rev`'s bound, in the note, is `Self: Sized + DoubleEndedIterator`.
- The E0599 after it on `take` follows from the first: without the bound, `Rev<RangeFrom<..>>` isn't an `Iterator`, so it has no `take`. Fix the first error, and the second goes with it.
- The docs: "This is only possible if the iterator has an end, so `rev()` only works on `DoubleEndedIterator`s." A `DoubleEndedIterator` is "An iterator able to yield elements from both ends.", with a `next_back` method. The next lessons come back to it.

## Looking ahead, and carrying state

`peekable` lets you look at the next item before you take it. `peek` "Returns a reference to the `next()` value without advancing the iterator.", and `next_if` takes the next item only if a closure accepts it. Splitting `12+345-6` into numbers and signs:

```console runnable
$ cat src/main.rs
fn main() {
    let text = "12+345-6";
    let mut chars = text.chars().peekable();
    let mut tokens = Vec::new();

    while let Some(&c) = chars.peek() {
        if c.is_ascii_digit() {
            let mut number = 0;
            while let Some(d) = chars.next_if(|c| c.is_ascii_digit()) {
                number = number * 10 + d.to_digit(10).unwrap();
            }
            tokens.push(number.to_string());
        } else {
            tokens.push(c.to_string());
            chars.next();
        }
    }
    println!("{tokens:?}");
}
$ cargo run -q
["12", "+", "345", "-", "6"]
```

- `while let Some(&c) = chars.peek()` looks at the next character without taking it. `peek` returns an `Option<&char>`, and the pattern `&c` copies the `char` out of the reference.
- On a digit, the inner loop takes characters with `next_if` while they're digits, and builds the number from them. At the `+`, `next_if` returns `None` and leaves the `+` where it is.
- On anything else, the character is a token of its own, and `chars.next()` takes it.
- Without `peek`, the inner loop would have to take the `+` to find out it isn't a digit, and then put it somewhere.

`scan` carries a value from one item to the next. Its docs: "An iterator adapter which, like `fold`, holds internal state, but unlike `fold`, produces a new iterator." Running totals:

```console runnable
$ cat src/main.rs
fn main() {
    let points = [3, 4, 5];

    let totals: Vec<i32> = points
        .iter()
        .scan(0, |total, p| {
            *total += p;
            Some(*total)
        })
        .collect();
    println!("{totals:?}");

    let under_ten: Vec<i32> = points
        .iter()
        .scan(0, |total, p| {
            *total += p;
            if *total < 10 { Some(*total) } else { None }
        })
        .collect();
    println!("{under_ten:?}");
}
$ cargo run -q
[3, 7, 12]
[3, 7]
```

- `scan(0, ...)` starts the state at 0. The closure gets `&mut` the state and each item, adds the item, and returns `Some(*total)`: `[3, 7, 12]`. The practice in this module's first lesson built the same totals with a closure and a loop.
- The closure's `Option` decides when to stop: "the closure can return `Some(value)` to yield `value`, or `None` to end the iteration." In the second chain, the total reaches 12 at the 5, the closure returns `None`, and the iterator ends: `[3, 7]`.

## Check yourself

```quiz
id: lazy-map
question: "`v.iter().map(|x| println!(\"{x}\"));` is a statement on its own in `main`. What does the program print?"
options:
  - text: "Nothing, and rustc warns that the `Map` is unused: iterators are lazy and do nothing unless consumed"
    correct: true
  - text: "Each item of `v`"
    why: "`map` only builds a `Map`. The closure runs when something calls `next`, and nothing does."
  - text: "It doesn't compile"
    why: "It compiles, with the warning \"unused `Map` that must be used\"."
explain: "Use a `for` loop or `for_each` for side effects, and a consumer such as `collect` for new items."
```

```quiz
id: chain-order
question: "`[1, 2].iter().map(|x| { print!(\"m{x} \"); x }).filter(|x| { print!(\"f{x} \"); true }).collect::<Vec<_>>();` What does it print?"
options:
  - text: "`m1 f1 m2 f2`"
    correct: true
  - text: "`m1 m2 f1 f2`"
    why: "Each `next` from `collect` pulls one item through the whole chain before the next item starts."
  - text: "`f1 f2 m1 m2`"
    why: "`filter` asks `map` for each item, so `map`'s closure runs first for each one."
explain: "`collect` calls `next` on `Filter`, which calls `next` on `Map`, which calls `next` on the slice iterator: one item at a time."
```

```quiz
id: filter-double-ref
question: "`v.iter().filter(|x| x > 2)` gets E0308, \"expected `&&_`, found integer\". Why `&&`?"
options:
  - text: "`iter()` gives `&i32` items, and `filter`'s closure gets a reference to each item"
    correct: true
  - text: "`filter` always adds two references"
    why: "It adds one: `P: FnMut(&Self::Item) -> bool`. The other comes from `iter()`."
  - text: "`2` has to be written `&&2`"
    why: "That compiles, but the usual fix is on the closure's side: `**x > 2`, `|&&x| x > 2`, or `copied()` first."
explain: "One reference from the iterator's items, one from `filter`."
```

```quiz
id: which-adapter
question: "Each line of a text holds numbers separated by spaces. Which turns `text.lines()` into an iterator over every number's string?"
options:
  - text: "`flat_map(|line| line.split_whitespace())`"
    correct: true
  - text: "`map(|line| line.split_whitespace())`"
    why: "That gives one `SplitWhitespace` per line: an iterator of iterators."
  - text: "`filter_map(|line| line.split_whitespace())`"
    why: "`filter_map`'s closure has to return an `Option`, not an iterator."
explain: "`map`'s closure returns one item per element, `flat_map`'s returns an iterator per element."
```

```quiz
id: take-while-stops
question: "Which items does `[1, 2, 5, 1].iter().take_while(|&&r| r < 3)` give?"
options:
  - text: "1 and 2"
    correct: true
  - text: "1, 2 and 1"
    why: "That's `filter`. `take_while` stops at the first `false`, at the 5, and never looks at the last 1."
  - text: "All four"
    why: "`take_while` gives items only while its closure returns `true`."
explain: "After `false` is returned, `take_while()`'s job is over, and the rest of the elements are ignored."
```

```quiz
id: rev-needs-an-end
question: "Why doesn't `(1..).rev()` compile, when `(1..=3).rev()` does?"
options:
  - text: "`1..` has no end, so it isn't a `DoubleEndedIterator`, and `rev` requires one"
    correct: true
  - text: "`rev` only works on vectors"
    why: "`(1..=3).rev()` works, and so does `chars().rev()`: any `DoubleEndedIterator`."
  - text: "It compiles, but never finishes"
    why: "It doesn't compile: E0277, \"the trait bound `std::ops::RangeFrom<{integer}>: DoubleEndedIterator` is not satisfied\"."
explain: "Going backwards starts from the last item, and an endless range has none."
```

```quiz
id: scan-stops
question: "`[4, 4, 4].iter().scan(0, |t, x| { *t += x; if *t < 10 { Some(*t) } else { None } })` gives which items?"
options:
  - text: "4, 8"
    correct: true
  - text: "4, 8, 12"
    why: "The closure returns `None` once the total reaches 12, and that ends the iterator."
  - text: "4, 4"
    why: "The closure returns the total so far, `*t`, not the item."
explain: "`scan`'s closure returns `Some(value)` to give a value, or `None` to end the iteration."
```

```command
id: run-clippy-adapters
question: "Run Clippy over the `adapters` package, from inside it, to get suggestions such as `flat_map` for `map(..).flatten()`."
accept: [cargo clippy]
pattern: '^cargo clippy$'
placeholder: cargo …
```

## Practice

```task
id: three-broken-chains
title: Three broken chains
goal: |
  `~/lab/crates/chains` has three functions, each one adapter chain, and none of them compiles: `positives` gets E0308, "expected `&&_`, found integer", and E0277, `words` gets E0599, "no method named `to_lowercase` found for struct `SplitWhitespace<'a>`", and `countdown` gets E0277 twice, for `DoubleEndedIterator` and `ExactSizeIterator`. Fix each chain, keeping it a chain, so:

  - `positives(v)` returns the numbers in `v` greater than zero, in order, as `i32`s
  - `words(lines)` returns every word of every line, in order, in lowercase: a line's words are separated by whitespace, and an empty line has none
  - `countdown(from)` returns the numbers from `from` down to 1, and `countdown(0)` returns none
hints:
  - "In `positives`, the closure gets a `&&i32`, and the vector wants `i32`s. `copied()` before `filter` fixes both: the items become `i32`s, and the closure gets `&i32`, which the pattern `|&x|` unpacks."
  - "In `words`, the first `map` gives one `SplitWhitespace` per line, so the second `map` gets iterators, not words. Which adapter takes the items out of each iterator its closure returns?"
  - "`rev` needs an iterator with an end, and `1..` has none. A range that stops at `from` has one: `(1..=from).rev()`."
folder: /home/learner/lab/crates/chains
setup: |
  @include shared/adapters.sh
checks:
  - name: chains passes the tests
    run: |
      sy-test /home/learner/lab/crates/chains <<'RS'
      use chains::{countdown, positives, words};

      #[test]
      fn only_positives() {
          assert_eq!(positives(&[3, -1, 0, 7, -5]), [3, 7]);
          assert!(positives(&[-2, 0]).is_empty());
      }

      #[test]
      fn every_word_in_lowercase() {
          let lines = ["The Quick fox", "", "  JUMPS over  "];
          assert_eq!(words(&lines), ["the", "quick", "fox", "jumps", "over"]);
          assert!(words(&[]).is_empty());
      }

      #[test]
      fn counts_down_to_one() {
          assert_eq!(countdown(3), [3, 2, 1]);
          assert_eq!(countdown(1), [1]);
          assert!(countdown(0).is_empty());
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/chains
    expect: ok
solution: |
  cd /home/learner/lab/crates/chains
  cat > src/lib.rs <<'RS'
  /// The numbers in `v` that are greater than zero, in order.
  pub fn positives(v: &[i32]) -> Vec<i32> {
      v.iter().copied().filter(|&x| x > 0).collect()
  }

  /// Every word of every line, in order, in lowercase.
  pub fn words(lines: &[&str]) -> Vec<String> {
      lines
          .iter()
          .flat_map(|line| line.split_whitespace())
          .map(|word| word.to_lowercase())
          .collect()
  }

  /// The numbers from `from` down to 1.
  pub fn countdown(from: u32) -> Vec<u32> {
      (1..=from).rev().collect()
  }
  RS
  cargo build
```

```task
id: sensor-log
title: A sensor's log
goal: |
  `~/lab/crates/sensorlog` reads a sensor's log: a title on the first line, then one reading per line, up to the first empty line. Lines after the empty line aren't part of the log. Its three functions are `todo!()`. Write each as one adapter chain, so:

  - `readings(log)` returns the readings, in order: each line after the title, up to the first empty line, that parses as a `u32`. Lines that don't are skipped.
  - `bad_lines(log)` returns the line numbers of the lines between the title and the first empty line that don't parse, counting from 1 at the title, as an editor does
  - `changes(readings)` returns the change from each reading to the next: `[12, 15, 9]` gives `[3, -6]`, and fewer than two readings give none
hints:
  - "`log.lines()` gives the lines. `skip(1)` passes the title, `take_while` stops at the empty line, and `filter_map` with `line.parse().ok()` keeps the numbers."
  - "For `bad_lines`, number the lines before skipping the title, so the numbers count from the title: `enumerate()`, then `skip(1)`. The closures then get `(i, line)` pairs, and `i` counts from 0."
  - "For `changes`, `zip` the readings with themselves, one item ahead: `readings.iter().zip(readings.iter().skip(1))` gives each reading with the next. `i64::from` widens a `u32`, so the difference can be negative."
folder: /home/learner/lab/crates/sensorlog
setup: |
  @include shared/adapters.sh
checks:
  - name: sensorlog passes the tests
    run: |
      sy-test /home/learner/lab/crates/sensorlog <<'RS'
      use sensorlog::{bad_lines, changes, readings};

      const LOG: &str = "boiler, morning\n12\n15\nerr\n9\n\n40\nstray";

      #[test]
      fn readings_up_to_the_empty_line() {
          assert_eq!(readings(LOG), [12, 15, 9]);
          assert_eq!(readings("7\n8"), [8]);
          assert!(readings("boiler").is_empty());
          assert!(readings("").is_empty());
      }

      #[test]
      fn bad_lines_count_from_the_title() {
          assert_eq!(bad_lines(LOG), [4]);
          assert_eq!(bad_lines("title\nx\n1\n-3\n\nnope"), [2, 4]);
          assert!(bad_lines("title\n1\n2").is_empty());
      }

      #[test]
      fn change_from_each_reading_to_the_next() {
          assert_eq!(changes(&[12, 15, 9]), [3, -6]);
          assert_eq!(changes(&[0, 4_000_000_000]), [4_000_000_000]);
          assert!(changes(&[5]).is_empty());
          assert!(changes(&[]).is_empty());
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/sensorlog
    expect: ok
solution: |
  cd /home/learner/lab/crates/sensorlog
  cat > src/lib.rs <<'RS'
  //! A sensor's log: a title on the first line, then one reading per line, up to the first empty
  //! line. Lines after that aren't part of the log.

  /// The readings in the log, in order: each line after the title, up to the first empty line, that
  /// is a whole number. Other lines are skipped.
  pub fn readings(log: &str) -> Vec<u32> {
      log.lines()
          .skip(1)
          .take_while(|line| !line.is_empty())
          .filter_map(|line| line.parse().ok())
          .collect()
  }

  /// The line numbers, counting from 1 at the title, of the lines between the title and the first
  /// empty line that aren't whole numbers.
  pub fn bad_lines(log: &str) -> Vec<usize> {
      log.lines()
          .enumerate()
          .skip(1)
          .take_while(|(_, line)| !line.is_empty())
          .filter(|(_, line)| line.parse::<u32>().is_err())
          .map(|(i, _)| i + 1)
          .collect()
  }

  /// The change from each reading to the next: `[12, 15, 9]` gives `[3, -6]`.
  pub fn changes(readings: &[u32]) -> Vec<i64> {
      readings
          .iter()
          .zip(readings.iter().skip(1))
          .map(|(a, b)| i64::from(*b) - i64::from(*a))
          .collect()
  }
  RS
  cargo build
```

```task
id: balances-and-numbers
title: Running balances and numbers in text
goal: |
  `~/lab/crates/wallet` has two functions that are `todo!()`. Write them, so:

  - `balances(start, moves)` returns the balance after each move, in order, starting from `start`: `balances(10, &[5, -12, 4])` is `[15, 3, 7]`
  - a move that would take the balance below zero is refused, and ends the list: neither it nor any move after it is applied
  - `numbers(text)` returns the whole numbers written in `text`, in order: `"room 12, floor 3a"` gives `[12, 3]`, and leading zeros don't count, so `"007"` gives `[7]`
hints:
  - "`scan(start, |balance, m| ...)` carries the balance from move to move. The closure gets `&mut` the balance and each move, and returning `None` ends the iterator."
  - "Work out the new balance first, and return `None` before changing `*balance` if it's below zero. Otherwise store it and return `Some` of it."
  - "For `numbers`, `text.chars().peekable()` lets the loop look ahead: on a digit, keep taking characters with `next_if(|c| c.is_ascii_digit())` and build the number with `n * 10 + d`. `to_digit(10)` gives a digit's value."
folder: /home/learner/lab/crates/wallet
setup: |
  @include shared/adapters.sh
checks:
  - name: wallet passes the tests
    run: |
      sy-test /home/learner/lab/crates/wallet <<'RS'
      use wallet::{balances, numbers};

      #[test]
      fn balance_after_each_move() {
          assert_eq!(balances(10, &[5, -12, 4]), [15, 3, 7]);
          assert!(balances(10, &[]).is_empty());
      }

      #[test]
      fn stops_at_the_first_refused_move() {
          assert_eq!(balances(10, &[5, -12, 4, -20, 3]), [15, 3, 7]);
          assert_eq!(balances(5, &[-5, -1, 10]), [0]);
          assert!(balances(0, &[-1, 4]).is_empty());
      }

      #[test]
      fn numbers_in_order() {
          assert_eq!(numbers("room 12, floor 3a"), [12, 3]);
          assert_eq!(numbers("1+2=3"), [1, 2, 3]);
          assert_eq!(numbers("007 and 42"), [7, 42]);
          assert!(numbers("no digits here").is_empty());
          assert!(numbers("").is_empty());
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/wallet
    expect: ok
solution: |
  cd /home/learner/lab/crates/wallet
  cat > src/lib.rs <<'RS'
  /// The balance after each move, in order, starting from `start`. A move that would take the
  /// balance below zero is refused, and stops the list: it and the moves after it aren't applied.
  pub fn balances(start: i64, moves: &[i64]) -> Vec<i64> {
      moves
          .iter()
          .scan(start, |balance, m| {
              let next = *balance + m;
              if next < 0 {
                  return None;
              }
              *balance = next;
              Some(next)
          })
          .collect()
  }

  /// The whole numbers written in `text`, in order: `"room 12, floor 3a"` gives `[12, 3]`.
  pub fn numbers(text: &str) -> Vec<u32> {
      let mut chars = text.chars().peekable();
      let mut found = Vec::new();
      while let Some(c) = chars.next() {
          if let Some(first) = c.to_digit(10) {
              let mut n = first;
              while let Some(d) = chars.next_if(|c| c.is_ascii_digit()) {
                  n = n * 10 + d.to_digit(10).unwrap();
              }
              found.push(n);
          }
      }
      found
  }
  RS
  cargo build
```
