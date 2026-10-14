---
id: consumers-and-collect
title: "Consumers and collect"
summary: "A consumer is a method that calls `next` until it has its answer, and returns something that isn't an iterator: a number, a `bool`, an item, or a collection. This lesson adds up and counts with `sum`, `count` and `product`, finds the smallest and largest with `min`, `max` and their `_by` and `_by_key` forms, folds items into one value with `fold` and `reduce`, searches with `any`, `all`, `find` and `position`, and builds a `Vec`, a `String`, a `HashMap` and a `Result` with `collect`. On the way: E0382 after `sum` takes the iterator, E0283 when rustc can't tell what to add up or collect into, and E0277 from `max` on floats."
minutes: 45
objectives:
  - "Say which consumers take the iterator and which only borrow it, and what each leaves behind"
  - "Add up, count, and find the smallest and largest items, floats included, and say what each gives for no items"
  - "Fold items into one value with `fold` or `reduce`"
  - "Search with `any`, `all`, `find` and `position`, and say where each stops"
  - "Collect into a `Vec`, a `String`, a `HashMap` or a `Result`, naming the type with an annotation or a turbofish"
sources:
  - title: The Rust Programming Language, Processing a Series of Items with Iterators
    url: https://doc.rust-lang.org/book/ch13-02-iterators.html
  - title: The standard library, trait Iterator
    url: https://doc.rust-lang.org/std/iter/trait.Iterator.html
  - title: The standard library, trait FromIterator
    url: https://doc.rust-lang.org/std/iter/trait.FromIterator.html
  - title: The standard library, trait Sum
    url: https://doc.rust-lang.org/std/iter/trait.Sum.html
  - title: Rust by Example, Iterator::any
    url: https://doc.rust-lang.org/rust-by-example/fn/closures/closure_examples/iter_any.html
  - title: Rust by Example, Searching through iterators
    url: https://doc.rust-lang.org/rust-by-example/fn/closures/closure_examples/iter_find.html
resources:
  - title: Rust by Example, Iterating over Results
    url: https://doc.rust-lang.org/rust-by-example/error/iter_result.html#fail-the-entire-operation-with-collect
    kind: guide
    note: "`collect` into a `Result` to stop at the first error, and `partition` to keep the numbers and the errors both."
  - title: The standard library, Iterator::collect
    url: https://doc.rust-lang.org/std/iter/trait.Iterator.html#method.collect
    kind: reference
    note: "A `VecDeque`, a `String` from `char`s, and a `Result` from `Result`s, each made with `collect`, with and without a turbofish."
---

## Consumers use up the iterator

The last lesson's adapters each made a new iterator and ran nothing. The methods that run them are the consumers. The Book: "Methods that call `next` are called consuming adapters because calling them uses up the iterator." `collect` was one. `sum` is another, in the Book's Listing 13-13, here in `main` of a new package, `consumers`, with one line added at the end:

```console runnable
$ cargo new consumers
    Creating binary (application) `consumers` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn main() {
    let v1 = vec![1, 2, 3];

    let v1_iter = v1.iter();

    let total: i32 = v1_iter.sum();

    println!("{total}");
    println!("{}", v1_iter.count());
}
$ cargo build
   Compiling consumers v0.1.0 (/home/learner/lab/consumers)
error[E0382]: use of moved value: `v1_iter`
    --> src/main.rs:9:20
     |
   4 |     let v1_iter = v1.iter();
     |         ------- move occurs because `v1_iter` has type `std::slice::Iter<'_, i32>`, which does not implement the `Copy` trait
   5 |
   6 |     let total: i32 = v1_iter.sum();
     |                              ----- `v1_iter` moved due to this method call
...
   9 |     println!("{}", v1_iter.count());
     |                    ^^^^^^^ value used here after move
     |
note: `std::iter::Iterator::sum` takes ownership of the receiver `self`, which moves `v1_iter`
    --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/iter/traits/iterator.rs:3665:15
     |
3665 |     fn sum<S>(self) -> S
     |               ^^^^
help: you can `clone` the value and consume it, but this might not be your desired behavior
     |
   6 |     let total: i32 = v1_iter.clone().sum();
     |                             ++++++++

For more information about this error, try `rustc --explain E0382`.
error: could not compile `consumers` (bin "consumers") due to 1 previous error
```

- `v1_iter.sum()` adds up the items, and `total` would be 6. The error is about the line after it.
- [E0382](https://doc.rust-lang.org/error_codes/E0382.html), "use of moved value: `v1_iter`": "`std::iter::Iterator::sum` takes ownership of the receiver `self`, which moves `v1_iter`". The Book: "We aren't allowed to use `v1_iter` after the call to `sum`, because `sum` takes ownership of the iterator we call it on."
- The help suggests `v1_iter.clone().sum()`. Making a second iterator from the vector, `v1.iter().count()`, does the same without one: an iterator is cheap to make, and the vector is still there.

## Adding up and counting

`sum`, `count`, `min`, `max` and `product` on some scores:

```console runnable
$ cat src/main.rs
fn main() {
    let scores = [70, 85, 90, 85];

    let total: i32 = scores.iter().sum();
    let count = scores.iter().count();
    println!(
        "total {total}, count {count}, average {}",
        total / count as i32
    );
    println!(
        "min {:?}, max {:?}",
        scores.iter().min(),
        scores.iter().max()
    );

    let none: [i32; 0] = [];
    let nothing: i32 = none.iter().sum();
    println!("empty: sum {nothing}, max {:?}", none.iter().max());

    let ten_factorial: u64 = (1..=10).product();
    println!("10! = {ten_factorial}");
}
$ cargo run -q
total 330, count 4, average 82
min Some(70), max Some(90)
empty: sum 0, max None
10! = 3628800
```

- `sum` adds the items: 330. `count` returns how many there are, 4, as a `usize`, which the average converts to an `i32` to divide by. Its docs: "Consumes the iterator, counting the number of iterations and returning it."
- `min` and `max` return an `Option`, since there may be no items: `Some(70)` and `Some(90)`.
- On no items, `max` returns `None`, and `sum` returns 0, "the additive identity" of the type, as the docs call it.
- `product` multiplies the items: the numbers from 1 to 10 multiply to 3628800.
- `total` and `ten_factorial` have their types written. `sum` and `product` can return more than one type, and the annotation picks which.

Without one, rustc can't pick:

```console runnable
$ cat src/main.rs
fn main() {
    let scores = [70, 85, 90, 85];
    let average = scores.iter().sum() / scores.len() as i32;
    println!("{average}");
}
$ cargo build
   Compiling consumers v0.1.0 (/home/learner/lab/consumers)
error[E0283]: type annotations needed
    --> src/main.rs:3:33
     |
   3 |     let average = scores.iter().sum() / scores.len() as i32;
     |                                 ^^^ cannot infer type of the type parameter `S` declared on the method `sum`
     |
     = note: the type must implement `Sum<&i32>`
     = help: the following types implement trait `Sum<A>`:
               `Duration` implements `Sum<&'a Duration>`
               `Duration` implements `Sum`
               `Option<T>` implements `Sum<Option<U>>`
               `Result<T, E>` implements `Sum<Result<U, E>>`
               `Saturating<u128>` implements `Sum<&'a Saturating<u128>>`
               `Saturating<u128>` implements `Sum`
               `Saturating<u16>` implements `Sum<&'a Saturating<u16>>`
               `Saturating<u16>` implements `Sum`
             and 88 others
note: required by a bound in `std::iter::Iterator::sum`
    --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/iter/traits/iterator.rs:3668:12
     |
3665 |     fn sum<S>(self) -> S
     |        --- required by a bound in this associated function
...
3668 |         S: [const] Sum<Self::Item>,
     |            ^^^^^^^^^^^^^^^^^^^^^^^ required by this bound in `Iterator::sum`
help: consider specifying a concrete type for the type parameter `S`
     |
   3 |     let average = scores.iter().sum::</* Type */>() / scores.len() as i32;
     |                                    ++++++++++++++

For more information about this error, try `rustc --explain E0283`.
error: could not compile `consumers` (bin "consumers") due to 1 previous error
```

- [E0283](https://doc.rust-lang.org/error_codes/E0283.html), "type annotations needed": "cannot infer type of the type parameter `S` declared on the method `sum`". `sum`'s signature is `fn sum<S>(self) -> S`, with `S: Sum<Self::Item>`.
- The note: "the type must implement `Sum<&i32>`", and the list shows how many do, `Option` and `Result` among them. Dividing by an `i32` afterwards doesn't narrow it down to one.
- The help puts the type on the method with a turbofish, `sum::</* Type */>()`:

```console runnable
$ cat src/main.rs
fn main() {
    let scores = [70, 85, 90, 85];
    let average = scores.iter().sum::<i32>() / scores.len() as i32;
    println!("{average}");
}
$ cargo run -q
82
```

- `sum::<i32>()` names `S`, as `let total: i32` did. The average is 330 / 4 = 82, in whole numbers.

`max` needs items that can be put in order, and floats can't, for the reason [[collections]] gave for float keys:

```console runnable
$ cat src/main.rs
fn main() {
    let temps: [f64; 3] = [21.5, 19.0, 23.25];
    let hottest = temps.iter().max();
    println!("{hottest:?}");
}
$ cargo build
   Compiling consumers v0.1.0 (/home/learner/lab/consumers)
error[E0277]: the trait bound `f64: Ord` is not satisfied
    --> src/main.rs:3:32
     |
   3 |     let hottest = temps.iter().max();
     |                                ^^^ the trait `Ord` is not implemented for `f64`
     |
     = help: the following other types implement trait `Ord`:
               i128
               i16
               i32
               i64
               i8
               isize
               u128
               u16
             and 4 others
     = note: required for `&f64` to implement `Ord`
note: required by a bound in `std::iter::Iterator::max`
    --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/iter/traits/iterator.rs:3249:21
     |
3246 |     fn max(self) -> Option<Self::Item>
     |        --- required by a bound in this associated function
...
3249 |         Self::Item: Ord,
     |                     ^^^ required by this bound in `Iterator::max`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `consumers` (bin "consumers") due to 1 previous error
```

- [E0277](https://doc.rust-lang.org/error_codes/E0277.html), "the trait bound `f64: Ord` is not satisfied", from `max`'s bound `Self::Item: Ord`.
- The docs: "Note that `f32`/`f64` doesn't implement `Ord` due to NaN being incomparable."

`max_by` and `min_by` take the comparison as a closure, and `total_cmp`, from [[collections]], gives one for floats:

```console runnable
$ cat src/main.rs
fn main() {
    let temps: [f64; 3] = [21.5, 19.0, 23.25];
    let hottest = temps.iter().max_by(|a, b| a.total_cmp(b));
    let coldest = temps.iter().min_by(|a, b| a.total_cmp(b));
    println!("{hottest:?} {coldest:?}");
}
$ cargo run -q
Some(23.25) Some(19.0)
```

- The closure gets two items, here two `&f64`s, and returns which is greater as an `Ordering`. `total_cmp` orders every float, NaN included.

## By a key

`max_by_key` and `min_by_key` compare the items by a value the closure picks out of each:

```console runnable
$ cat src/main.rs
fn main() {
    let players = [("ada", 90), ("grace", 60), ("ferris", 90), ("bob", 60)];

    let best = players.iter().max_by_key(|p| p.1);
    let worst = players.iter().min_by_key(|p| p.1);
    let longest_name = players.iter().max_by_key(|p| p.0.len());
    println!("best {best:?}");
    println!("worst {worst:?}");
    println!("longest name {longest_name:?}");
}
$ cargo run -q
best Some(("ferris", 90))
worst Some(("grace", 60))
longest name Some(("ferris", 90))
```

- `max_by_key(|p| p.1)` compares the scores. ada and ferris both have 90, and the result is ferris: "If several elements are equally maximum, the last element is returned."
- `min_by_key` goes the other way on ties: "If several elements are equally minimum, the first element is returned." grace and bob both have 60, and grace is first.
- The key can be anything with `Ord`: `p.0.len()` finds the longest name.
- The key has `Ord` as its bound too, so `min_by_key(|r| r.time)` on an `f64` field gets the same E0277 as `max` did. `min_by` with `total_cmp` works for that.

## Folding into one value

`sum` and `product` are two ways of turning many items into one. `fold` is the general one. Its docs: "`fold()` takes two arguments: an initial value, and a closure with two arguments: an 'accumulator', and an element. The closure returns the value that the accumulator should have for the next iteration."

```console runnable
$ cat src/main.rs
fn main() {
    let points = [3, 4, 5];

    let total = points.iter().fold(0, |acc, p| acc + p);
    println!("{total}");

    let shown = points
        .iter()
        .fold(String::from("0"), |acc, p| format!("({acc} + {p})"));
    println!("{shown}");

    let biggest = points.iter().copied().reduce(|a, b| a.max(b));
    let none: [i32; 0] = [];
    println!(
        "{biggest:?} {:?}",
        none.iter().copied().reduce(|a, b| a.max(b))
    );
}
$ cargo run -q
12
(((0 + 3) + 4) + 5)
Some(5) None
```

- `fold(0, |acc, p| acc + p)` starts at 0 and adds each point: 12, the same as `sum`.
- The second fold builds a `String` instead, and shows the order the closure runs in: `(((0 + 3) + 4) + 5)`. The first call gets the initial value, and each call after gets what the one before returned.
- `reduce` is a `fold` that starts from the first item. Here it keeps the larger of each two, with `max`, and returns `Some(5)`. With no items there's no first one: "If the iterator is empty, returns `None`; otherwise, returns the result of the reduction."
- `scan`, from the last lesson, returns each step's value, as an iterator. `fold` returns only the last.

## Searching: any, all, find and position

`any` asks whether some item passes, and `all` whether every item does. A `println!` in each closure shows how far each one looks:

```console runnable
$ cat src/main.rs
fn main() {
    let temps = [18, 22, 31, 25];

    let hot = temps.iter().any(|&t| {
        println!("any looks at {t}");
        t > 30
    });
    println!("any over 30: {hot}");

    let mild = temps.iter().all(|&t| {
        println!("all looks at {t}");
        t < 30
    });
    println!("all under 30: {mild}");

    let none: [i32; 0] = [];
    println!(
        "empty: any {}, all {}",
        none.iter().any(|&t| t > 30),
        none.iter().all(|&t| t > 30)
    );
}
$ cargo run -q
any looks at 18
any looks at 22
any looks at 31
any over 30: true
all looks at 18
all looks at 22
all looks at 31
all under 30: false
empty: any false, all true
```

- `any` stops at 31, the first item over 30: "`any()` is short-circuiting; in other words, it will stop processing as soon as it finds a `true`, given that no matter what else happens, the result will also be `true`." 25 is never looked at.
- `all` stops at 31 as well, the first item that isn't under 30, for the same reason the other way round.
- On no items, `any` returns `false` and `all` returns `true`: "An empty iterator returns `true`." No item fails.
- Their closures get the item itself, `FnMut(Self::Item) -> bool`, so `|&t|` takes the `i32` out of `iter()`'s `&i32`.

Unlike `sum`, these take `&mut self`. They stop where they found their answer, and the iterator keeps the rest:

```console runnable
$ cat src/main.rs
fn main() {
    let temps = [18, 22, 31, 25];
    let mut it = temps.iter();

    println!("{}", it.any(|&t| t > 30));
    println!("{:?}", it.next());
    println!("{:?}", it.next());
}
$ cargo run -q
true
Some(25)
None
```

- `any` used up 18, 22 and 31. The first `next` after it returns 25, and the second `None`.

`find` returns the first item that passes, and `position` its index:

```console runnable
$ cat src/main.rs
fn main() {
    let names = ["ada", "grace", "ferris"];

    let long = names.iter().find(|name| name.len() > 4);
    let at = names.iter().position(|&name| name == "ferris");
    let missing = names.iter().position(|&name| name == "bob");
    println!("{long:?} {at:?} {missing:?}");

    let words = ["x", "12", "7"];
    let first_number = words.iter().find_map(|w| w.parse::<i32>().ok());
    println!("{first_number:?}");
}
$ cargo run -q
Some("grace") Some(2) None
Some(12)
```

- `find(|name| name.len() > 4)` returns `Some("grace")`, the first name longer than four letters. Its closure gets a reference to each item, as `filter`'s does, so `name` is a `&&&str`: a reference to the item, which is a reference to one of the array's `&str`s. The docs on `find` warn of this: "this leads to a possibly confusing situation where the argument is a double reference", and an array of `&str`s adds a third. `name.len()` works all the same: a method call follows the references.
- `position` returns `Some(2)` for ferris, counting from 0, and `None` for a name that isn't there. Its closure gets the item itself, like `any`'s.
- `find_map` is `find` and `map` in one: the first `Some` its closure returns, here the first word that parses, `Some(12)`.
- All three stop at the first item that passes, as `any` does.

## collect

`collect` builds whatever type it's asked for. The std docs: "The iterator itself carries no knowledge of the eventual container; the target collection is chosen entirely by the type you ask `collect()` to return." So something has to ask:

```console runnable
$ cat src/main.rs
fn main() {
    let v = vec![1, 2, 3];
    let doubled = v.iter().map(|x| x * 2).collect();
    println!("{doubled:?}");
}
$ cargo build
   Compiling consumers v0.1.0 (/home/learner/lab/consumers)
error[E0283]: type annotations needed
    --> src/main.rs:3:9
     |
   3 |     let doubled = v.iter().map(|x| x * 2).collect();
     |         ^^^^^^^                           ------- type must be known at this point
     |
     = note: the type must implement `FromIterator<i32>`
note: required by a bound in `collect`
    --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/iter/traits/iterator.rs:2073:19
     |
2073 |     fn collect<B: FromIterator<Self::Item>>(self) -> B
     |                   ^^^^^^^^^^^^^^^^^^^^^^^^ required by this bound in `Iterator::collect`
help: consider giving `doubled` an explicit type
     |
   3 |     let doubled: Vec<_> = v.iter().map(|x| x * 2).collect();
     |                ++++++++

For more information about this error, try `rustc --explain E0283`.
error: could not compile `consumers` (bin "consumers") due to 1 previous error
```

- E0283 again: "the type must implement `FromIterator<i32>`". `collect`'s bound is `B: FromIterator<Self::Item>`, and plenty of types implement it.
- The help gives `doubled` a type, `Vec<_>`: a vector, with the item type left for rustc to fill in.

A few of the types that implement `FromIterator`, each picked by the type `collect` is asked for:

```console runnable
$ cat src/main.rs
use std::collections::HashMap;

fn main() {
    let names = ["ada", "grace", "ferris"];
    let scores = [90, 60, 98];

    let doubled = scores.iter().map(|x| x * 2).collect::<Vec<_>>();
    println!("{doubled:?}");

    let initials: String = names.iter().filter_map(|n| n.chars().next()).collect();
    println!("{initials}");

    let table: HashMap<&str, i32> = names.iter().copied().zip(scores).collect();
    println!(
        "{} players, grace has {:?}",
        table.len(),
        table.get("grace")
    );

    let votes = [("ada", 1), ("bob", 2), ("ada", 3)];
    let last: HashMap<&str, i32> = votes.into_iter().collect();
    println!("{} keys, ada has {:?}", last.len(), last.get("ada"));
}
$ cargo run -q
[180, 120, 196]
agf
3 players, grace has Some(60)
2 keys, ada has Some(3)
```

- `collect::<Vec<_>>()` is the turbofish form of `let doubled: Vec<_>`. It names the type on the method, which is handy in the middle of an expression.
- A `String` can be built from `char`s: the first letter of each name, `agf`. It can be built from `&str`s or `String`s too, joined with nothing between.
- A `HashMap` is built from pairs. `zip` makes the pairs, a name and a score each: three players, and grace has 60.
- A key that comes twice keeps the value it came with last: `ada` was given 1, then 3, and has 3. Each pair is inserted in turn, as [[collections]] did by hand.

`collect` can also build a `Result` from `Result`s. The docs: "If you have a list of `Result<T, E>`s, you can use `collect()` to see if any of them failed":

```console runnable
$ cat src/main.rs
fn main() {
    let good = ["3", "11", "-2"];
    let bad = ["3", "seven", "11", "4.5"];

    let a: Result<Vec<i32>, _> = good.iter().map(|s| s.parse::<i32>()).collect();
    println!("{a:?}");

    let b: Result<Vec<i32>, _> = bad
        .iter()
        .map(|s| {
            println!("parsing {s}");
            s.parse::<i32>()
        })
        .collect();
    println!("{b:?}");
}
$ cargo run -q
Ok([3, 11, -2])
parsing 3
parsing seven
Err(ParseIntError { kind: InvalidDigit })
```

- All three of `good` parse, and `a` is `Ok` of the vector: `Ok([3, 11, -2])`.
- In `bad`, `"seven"` doesn't parse. `collect` stops there, as the output shows: `"11"` and `"4.5"` are never parsed. `b` is the first error, `Err(ParseIntError { kind: InvalidDigit })`.

With `?` after it, a function gets the vector or returns the first error, as [[error-handling]] did with a loop:

```console runnable
$ cat src/main.rs
use std::num::ParseIntError;

fn total(text: &str) -> Result<i32, ParseIntError> {
    let numbers = text
        .split(',')
        .map(|s| s.trim().parse::<i32>())
        .collect::<Result<Vec<_>, _>>()?;
    Ok(numbers.iter().sum())
}

fn main() {
    println!("{:?}", total("3, 4, 5"));
    println!("{:?}", total("3, four, 5"));

    let sum: Result<i32, ParseIntError> = "1,2,3".split(',').map(|s| s.parse::<i32>()).sum();
    println!("{sum:?}");

    let all_some: Option<Vec<char>> = ["ada", "", "bob"]
        .iter()
        .map(|n| n.chars().next())
        .collect();
    println!("{all_some:?}");
}
$ cargo run -q
Ok(12)
Err(ParseIntError { kind: InvalidDigit })
Ok(6)
None
```

- `collect::<Result<Vec<_>, _>>()?` collects into a `Result`, and `?` takes the `Vec` out of the `Ok`, or returns the `Err` from `total`. `total("3, four, 5")` returns the error from `"four"`.
- `sum` works on `Result`s the same way, and returns `Ok(6)`, or the first error. The docs: "`sum()` can be used to sum any type implementing `Sum`, including `Option` and `Result`."
- An `Option<Vec<_>>` is `None` if any item is `None`. `""` has no first character, so the whole result is `None`.

## Check yourself

```quiz
id: sum-takes-the-iterator
question: "`let it = v.iter(); let total: i32 = it.sum(); let n = it.count();` Why doesn't it compile?"
options:
  - text: "`sum` takes the iterator by value, `self`, so `it` is moved and can't be used for `count`"
    correct: true
  - text: "`count` needs `let mut it`"
    why: "`count` takes `self` too, and a moved-into parameter doesn't need `mut` at the call. The error is E0382, use of a moved value."
  - text: "`sum` empties the vector"
    why: "`iter()` only borrows the vector. `v.iter().count()` on a new iterator works."
explain: "Consumers like `sum`, `count` and `collect` take `self`. Make a new iterator for each."
```

```quiz
id: sum-needs-a-type
question: "`let average = v.iter().sum() / 4;` gets E0283, \"type annotations needed\". Which fixes it?"
options:
  - text: "`v.iter().sum::<i32>() / 4`"
    correct: true
  - text: "`v.iter().sum() / 4_i32`"
    why: "The `/` doesn't tell rustc what `sum` returns: many types can be divided by an `i32`."
  - text: "`v.iter().sum().unwrap() / 4`"
    why: "`sum` returns the total itself, not an `Option`, and the type is still unknown."
explain: "`sum<S>` can return any `S: Sum<Self::Item>`. Name it with a turbofish or an annotation."
```

```quiz
id: float-max
question: "`temps: Vec<f64>`. Which finds the largest temperature?"
options:
  - text: "`temps.iter().max_by(|a, b| a.total_cmp(b))`"
    correct: true
  - text: "`temps.iter().max()`"
    why: "E0277: `f64` doesn't implement `Ord`, because NaN can't be compared with other numbers."
  - text: "`temps.iter().max_by_key(|t| **t)`"
    why: "`max_by_key`'s key needs `Ord` too, and the key is an `f64`."
explain: "`max_by` takes the comparison as a closure, and `total_cmp` orders every float."
```

```quiz
id: ties-by-key
question: "`[(\"ada\", 90), (\"ferris\", 90)].iter().max_by_key(|p| p.1)` returns which?"
options:
  - text: "`Some((\"ferris\", 90))`: on a tie, `max_by_key` returns the last"
    correct: true
  - text: "`Some((\"ada\", 90))`: the first one wins"
    why: "That's `min_by_key` on a tie. `max_by_key`: \"If several elements are equally maximum, the last element is returned.\""
  - text: "`None`, since there's no single maximum"
    why: "`None` is only for no items at all."
explain: "`max` and its forms return the last of equal items, `min` and its forms the first."
```

```quiz
id: fold-order
question: "What does `[1, 2, 3].iter().fold(String::from(\"x\"), |acc, n| format!(\"{acc}{n}\"))` return?"
options:
  - text: "`\"x123\"`"
    correct: true
  - text: "`\"123x\"`"
    why: "The initial value goes into the first call, and each item is added after what came before."
  - text: "`\"321x\"`"
    why: "`fold` takes the items front to back."
explain: "Each call gets the accumulator so far and the next item, and returns the new accumulator."
```

```quiz
id: all-on-empty
question: "What does `[0_i32; 0].iter().all(|&x| x > 100)` return?"
options:
  - text: "`true`: with no items, none fails"
    correct: true
  - text: "`false`: no item is over 100"
    why: "That's `any` on no items. `all` asks whether any item fails, and none does."
  - text: "It panics"
    why: "\"An empty iterator returns `true`.\""
explain: "`any` on no items is `false`, `all` is `true`."
```

```quiz
id: collect-result-stops
question: "`[\"1\", \"x\", \"3\"].iter().map(|s| s.parse::<i32>()).collect::<Result<Vec<_>, _>>()` returns what, and is `\"3\"` parsed?"
options:
  - text: "The `Err` from `\"x\"`, and `\"3\"` is never parsed"
    correct: true
  - text: "`Ok([1, 3])`, skipping the `\"x\"`"
    why: "That's `filter_map` with `ok()`. Collecting into a `Result` stops at the first `Err`."
  - text: "The `Err` from `\"x\"`, after parsing all three"
    why: "`collect` stops pulling items at the first `Err`, so `map`'s closure never runs on `\"3\"`."
explain: "A `Result<Vec<_>, _>` is the vector of all the values, or the first error."
```

```command
id: explain-e0283-sum
question: "Print rustc's explanation of E0283, the error for a `sum` or `collect` whose type rustc can't infer."
accept: [rustc --explain E0283]
pattern: '^rustc --explain E0283$'
placeholder: rustc …
```

## Practice

```task
id: race-results
title: Race results
goal: |
  `~/lab/crates/race` has a race's results, a `Runner` for each runner with their name and time in seconds, and four functions. `winner` gets E0277, "the trait bound `f64: Ord` is not satisfied", `average_time` gets E0283, "type annotations needed", and `place` and `all_within` are `todo!()`. Fix the first two and write the others with consumers, so:

  - `winner(runners)` returns the runner with the smallest time, the first of them if several tie, and `None` for no runners
  - `average_time(runners)` returns the average of the times, and `None` for no runners
  - `place(runners, name)` returns the place of the runner called `name`: 1 plus the number of runners with a smaller time, so runners with the same time share a place. `None` if no runner has that name.
  - `all_within(runners, limit)` returns whether every runner's time is `limit` or less, and `true` for no runners
hints:
  - "`min_by_key`'s key needs `Ord`, which `f64` doesn't have. `min_by` takes a closure that compares two runners, and `a.time.total_cmp(&b.time)` compares their times. On a tie, `min_by` returns the first."
  - "`sum` needs to be told what it adds up into: `sum::<f64>()`. Dividing by zero runners gives NaN, not an error, so check `runners.is_empty()` first."
  - "In `place`, `find` gives the runner with that name, and `?` returns `None` if there's none. Then `filter` the runners with a smaller time and `count` them."
folder: /home/learner/lab/crates/race
setup: |
  @include shared/consumers-and-collect.sh
checks:
  - name: race passes the tests
    run: |
      sy-test /home/learner/lab/crates/race <<'RS'
      use race::{Runner, all_within, average_time, place, winner};

      fn heat() -> Vec<Runner> {
          [("ada", 12.5), ("grace", 11.75), ("ferris", 13.0), ("bob", 11.75)]
              .iter()
              .map(|&(name, time)| Runner { name: name.to_string(), time })
              .collect()
      }

      #[test]
      fn the_first_of_the_fastest_wins() {
          assert_eq!(winner(&heat()).map(|r| r.name.as_str()), Some("grace"));
          assert!(winner(&[]).is_none());
      }

      #[test]
      fn average_of_the_times() {
          assert_eq!(average_time(&heat()), Some(12.25));
          assert_eq!(average_time(&[]), None);
      }

      #[test]
      fn place_counts_the_faster_runners() {
          let runners = heat();
          assert_eq!(place(&runners, "grace"), Some(1));
          assert_eq!(place(&runners, "bob"), Some(1));
          assert_eq!(place(&runners, "ada"), Some(3));
          assert_eq!(place(&runners, "ferris"), Some(4));
          assert_eq!(place(&runners, "nobody"), None);
      }

      #[test]
      fn the_limit_itself_is_within() {
          let runners = heat();
          assert!(all_within(&runners, 13.0));
          assert!(!all_within(&runners, 12.9));
          assert!(all_within(&[], 1.0));
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/race
    expect: ok
solution: |
  cd /home/learner/lab/crates/race
  cat > src/lib.rs <<'RS'
  /// A runner and their time, in seconds.
  pub struct Runner {
      pub name: String,
      pub time: f64,
  }

  /// The runner with the best time, the smallest, or the first of them if several tie. `None` for
  /// no runners.
  pub fn winner(runners: &[Runner]) -> Option<&Runner> {
      runners.iter().min_by(|a, b| a.time.total_cmp(&b.time))
  }

  /// The average time, or `None` for no runners.
  pub fn average_time(runners: &[Runner]) -> Option<f64> {
      if runners.is_empty() {
          return None;
      }
      Some(runners.iter().map(|r| r.time).sum::<f64>() / runners.len() as f64)
  }

  /// The place of the runner named `name`, counting from 1 for the fastest: one more than the
  /// number of runners with a better time. `None` if no runner has that name.
  pub fn place(runners: &[Runner], name: &str) -> Option<usize> {
      let me = runners.iter().find(|r| r.name == name)?;
      Some(runners.iter().filter(|r| r.time < me.time).count() + 1)
  }

  /// Whether every runner finished within `limit` seconds, `limit` included. With no runners,
  /// `true`.
  pub fn all_within(runners: &[Runner], limit: f64) -> bool {
      runners.iter().all(|r| r.time <= limit)
  }
  RS
  cargo build
```

```task
id: config-file
title: Settings, ports and initials
goal: |
  `~/lab/crates/config` reads a small config file. `ports` doesn't compile: E0277, "a value of type `Vec<u16>` cannot be built from an iterator over elements of type `Result<u16, ParseIntError>`", and E0308. `settings` and `initials` are `todo!()`. Write each as one chain that ends in `collect`, so:

  - `settings(text)` returns a `HashMap` of the `key=value` lines in `text`: the key is what comes before the first `=`, and the value what comes after it, so `url=a=b` sets `url` to `a=b`. Lines without an `=` are skipped, and a key that comes twice keeps its last value.
  - `ports(text)` returns `Ok` of the port numbers, one to a line, in order, or the error from the first line that isn't one
  - `initials(text)` returns the first letter of each word, as a `String`: words are separated by whitespace, so `"portable network graphics"` gives `"png"`
hints:
  - "`split_once('=')` splits a line at its first `=`, and returns `None` if there's none, so `filter_map` with it keeps the lines that have one. `collect` builds a `HashMap` from `(String, String)` pairs, inserting each in turn."
  - "`collect` can build the `Result` itself: a `Result<Vec<u16>, ParseIntError>`, the type `ports` returns, from the `Result<u16, ParseIntError>` items."
  - "A `String` can be collected from `char`s. `word.chars().next()` is a word's first character, as an `Option<char>`."
folder: /home/learner/lab/crates/config
setup: |
  @include shared/consumers-and-collect.sh
checks:
  - name: config passes the tests
    run: |
      sy-test /home/learner/lab/crates/config <<'RS'
      use config::{initials, ports, settings};

      #[test]
      fn settings_from_key_value_lines() {
          let s = settings("name=ferris\nport=8080\n# comment\nname=crab\nurl=a=b");
          assert_eq!(s.len(), 3);
          assert_eq!(s["name"], "crab");
          assert_eq!(s["port"], "8080");
          assert_eq!(s["url"], "a=b");
          assert!(settings("").is_empty());
      }

      #[test]
      fn ports_or_the_first_error() {
          assert_eq!(ports("80\n443\n8080"), Ok(vec![80, 443, 8080]));
          let err = ports("80\nhttp\n99999").unwrap_err();
          assert_eq!(err.to_string(), "invalid digit found in string");
          assert!(ports("70000").is_err());
          assert_eq!(ports(""), Ok(vec![]));
      }

      #[test]
      fn first_letter_of_each_word() {
          assert_eq!(initials("portable network graphics"), "png");
          assert_eq!(initials("  hyper\ttext  markup\nlanguage "), "html");
          assert_eq!(initials(""), "");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/config
    expect: ok
solution: |
  cd /home/learner/lab/crates/config
  cat > src/lib.rs <<'RS'
  use std::collections::HashMap;
  use std::num::ParseIntError;

  /// The settings in `text`, one `key=value` to a line: the key is what comes before the first `=`,
  /// and the value what comes after it. Lines without an `=` are skipped, and a key set twice keeps
  /// its last value.
  pub fn settings(text: &str) -> HashMap<String, String> {
      text.lines()
          .filter_map(|line| line.split_once('='))
          .map(|(key, value)| (key.to_string(), value.to_string()))
          .collect()
  }

  /// The ports in `text`, one to a line: all of them, in order, or the error from the first line
  /// that isn't a port number.
  pub fn ports(text: &str) -> Result<Vec<u16>, ParseIntError> {
      text.lines().map(|line| line.parse::<u16>()).collect()
  }

  /// The first letter of each word, in order: `"portable network graphics"` gives `"png"`.
  pub fn initials(text: &str) -> String {
      text.split_whitespace()
          .filter_map(|word| word.chars().next())
          .collect()
  }
  RS
  cargo build
```

```task
id: robot-walk
title: A robot's walk
goal: |
  `~/lab/crates/robot` moves a robot on a grid. `step(at, m)` is written: it returns where the robot is after one move, `N`, `S`, `E` or `W`, from `at`. `walk` and `farthest` are `todo!()`. Write each as one chain over `moves.chars()`, with no loop, so:

  - `walk(moves)` returns where the robot ends up after `moves`, starting at (0, 0)
  - `farthest(moves)` returns the farthest the robot gets from (0, 0) along the way, counted in steps along the grid, `|x| + |y|`: `"NNNSSS"` goes 3 steps out and back, and gives 3. No moves give 0.
hints:
  - "`fold((0, 0), ...)` starts at (0, 0) and calls its closure with where the robot is and each move. `step` already takes the two arguments that closure gets, so it can be passed by name: `fold((0, 0), step)`."
  - "`farthest` needs every position along the way, not only the last: `scan((0, 0), ...)` keeps the position, and can return each one's distance. `unsigned_abs()` gives an `i32`'s size as a `u32`."
  - "`max` returns an `Option`, `None` for no moves. `unwrap_or(0)` turns that into 0."
folder: /home/learner/lab/crates/robot
setup: |
  @include shared/consumers-and-collect.sh
checks:
  - name: robot passes the tests
    run: |
      sy-test /home/learner/lab/crates/robot <<'RS'
      use robot::{farthest, walk};

      #[test]
      fn ends_where_the_moves_take_it() {
          assert_eq!(walk("NNE"), (1, 2));
          assert_eq!(walk("NESW"), (0, 0));
          assert_eq!(walk("SSWx?"), (-1, -2));
          assert_eq!(walk(""), (0, 0));
      }

      #[test]
      fn farthest_along_the_way() {
          assert_eq!(farthest("NNE"), 3);
          assert_eq!(farthest("NNNSSS"), 3);
          assert_eq!(farthest("SSWW"), 4);
          assert_eq!(farthest("EEEWWWWW"), 3);
          assert_eq!(farthest(""), 0);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/robot
    expect: ok
solution: |
  cd /home/learner/lab/crates/robot
  cat > src/lib.rs <<'RS'
  /// Where the robot is after one move from `at`: `N` adds 1 to y, `S` takes 1 from y, `E` adds 1 to
  /// x and `W` takes 1 from x. Any other character leaves it where it is.
  pub fn step(at: (i32, i32), m: char) -> (i32, i32) {
      let (x, y) = at;
      match m {
          'N' => (x, y + 1),
          'S' => (x, y - 1),
          'E' => (x + 1, y),
          'W' => (x - 1, y),
          _ => (x, y),
      }
  }

  /// Where the robot ends up after `moves`, starting at (0, 0).
  pub fn walk(moves: &str) -> (i32, i32) {
      moves.chars().fold((0, 0), step)
  }

  /// The farthest the robot gets from (0, 0) along the way, counted in steps along the grid,
  /// `|x| + |y|`. Starting at (0, 0), it's at least 0.
  pub fn farthest(moves: &str) -> u32 {
      moves
          .chars()
          .scan((0, 0), |at, m| {
              *at = step(*at, m);
              Some(at.0.unsigned_abs() + at.1.unsigned_abs())
          })
          .max()
          .unwrap_or(0)
  }
  RS
  cargo build
```
