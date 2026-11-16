---
id: map-filter-collect
title: Map, filter and collect
summary: "Three methods do most of the work of a list program: `map` changes every item, `filter` keeps the items that pass a test, and `collect` gathers what comes out into a new collection. Joined into a chain, each item goes through the whole line in turn, and nothing happens until something asks for the result."
minutes: 40
objectives:
  - Change every item of a list with `map`, and keep only some with `filter`, each with a closure
  - Gather a chain's items into a `Vec` or a `String` with `collect`, and tell it which to build
  - Trace a chain one item at a time, and say why a chain with nothing at its end does nothing
  - Count the `*` a test needs, and turn references into copies with `copied`
sources:
  - title: The Rust Programming Language, Methods that Produce Other Iterators
    url: https://doc.rust-lang.org/book/ch13-02-iterators.html#methods-that-produce-other-iterators
  - title: Trait std::iter::Iterator, method map
    url: https://doc.rust-lang.org/std/iter/trait.Iterator.html#method.map
  - title: Trait std::iter::Iterator, method filter
    url: https://doc.rust-lang.org/std/iter/trait.Iterator.html#method.filter
  - title: Trait std::iter::Iterator, method collect
    url: https://doc.rust-lang.org/std/iter/trait.Iterator.html#method.collect
resources:
  - title: Rust by Example, Examples in std
    url: https://doc.rust-lang.org/rust-by-example/fn/closures/closure_examples.html
    kind: guide
    note: Short programs that pass closures to the standard library's iterator methods.
  - title: Trait std::iter::Iterator, method copied
    url: https://doc.rust-lang.org/std/iter/trait.Iterator.html#method.copied
    kind: reference
    note: "What `copied` does to each item, and its cousin `cloned` for items that are not simply copied."
---

A shop keeps its prices in cents. The owner wants three new lists from it: every price with tax added, only the cheap items, and the names of the products in capitals for the sign in the window. Each is a loop that makes a new vector, as in [[lists]], with a `mut` vector, a `push` and maybe an `if`. Each answer can also be written as one line that says what it does: take the prices, change each one, keep some of them, gather them up.

## A chain of steps

The iterators of the last lesson have methods that take a closure, and three of them build most new lists:

- `map(closure)` changes every item: the closure gets one item and gives back what goes on in its place.
- `filter(closure)` keeps some items: the closure gets one item and says `true` to keep it or `false` to drop it.
- `collect()` gathers every item that reaches it into a new collection, such as a `Vec`.

Written one after another, they make a **chain**: each step works on what the step before it hands out. Think of an assembly line in a factory. The list's items go in at one end, each station does one job, and the finished items are packed into a box at the other end.

```text
prices   250   1200   480   99
           |      |     |    |
  map      v      v     v    v      add 20% tax
          300   1440   576  118
           |      |     |    |
  filter   v      x     v    v      keep those under 1000
          300          576  118
           |            |    |
  collect  v            v    v
         [300, 576, 118]             a new Vec
```

`map` and `filter` are adapters, like the ones in the last lesson. `collect` is different: it is a **consumer**, a method that asks an iterator for all of its items and gives back one result. A `for` loop is a consumer too.

## map: change every item

```rust
fn main() {
    // the shop's prices, in cents
    let prices = vec![250, 1200, 480, 99];
    let with_tax: Vec<i32> = prices.iter().map(|p| p * 120 / 100).collect();
    println!("prices:   {:?}", prices);
    println!("with tax: {:?}", with_tax);
}
```

```console
$ cargo run
   Compiling shop v0.1.0 (/home/learner/lab/functions-as-values/shop)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/shop`
prices:   [250, 1200, 480, 99]
with tax: [300, 1440, 576, 118]
```

- `prices.iter()` lends each price, so `p` is a reference, `&i32`. Arithmetic on a reference to a number works as it does on the number, as [[lists]] showed when adding one to a total, so `p * 120 / 100` is a plain `i32`.
- `* 120 / 100` adds 20%. 99 with tax is 118.8, and whole-number division drops the part after the point, as in [[expressions-and-operators]], so it gives 118.
- `collect()` gathers the four new numbers into the `Vec<i32>` that `with_tax` says it is.
- `prices` is unchanged. A chain makes a new collection; it does not change the old one.

## filter: keep the items that pass

`filter` asks its closure about each item and lets through those that get `true`. There is one thing to get used to. `filter` must hand the items it keeps on unchanged, so it does not give them to the test; it only lends them. When the items are already references, as they are after `.iter()`, the test is lent a reference to a reference, written `&&i32`, and it takes two `*` to reach the number:

```text
prices          the list holds     250
.iter()         lends it           &250       one &
filter's test   is lent that       &&250      two &s
**p             follows both back  250
```

```rust
fn main() {
    let prices = vec![250, 1200, 480, 99];
    let cheap: Vec<i32> = prices.iter().filter(|p| **p < 500).copied().collect();
    println!("cheap: {:?}", cheap);
    println!("prices: {:?}", prices);
}
```

```console
$ cargo run
   Compiling shop v0.1.0 (/home/learner/lab/functions-as-values/shop)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/shop`
cheap: [250, 480, 99]
prices: [250, 1200, 480, 99]
```

- `**p < 500` compares the price itself with 500. With one `*`, or none, rustc stops you and says how many it expected (see the mistakes).
- What comes out of `filter` is what went in: references into `prices`. `.copied()` turns each `&i32` into a copy of the number, as it turned an `Option<&i32>` into an `Option<i32>` in [[maps-and-sets]]. Then `collect` can build a `Vec<i32>`, a list of numbers of its own.
- The kept prices stay in their order. 1200 is the only one dropped.

You do not have to count stars in every chain. After a `map`, the items are new values the chain made, not references, so a `filter` after a `map` is lent them only once and needs one `*`. Fields and methods reach through references by themselves, so a test that asks about a field needs none:

```rust
struct Book {
    title: String,
    pages: u32,
}

fn main() {
    let shelf = vec![
        Book { title: String::from("Dune"), pages: 412 },
        Book { title: String::from("Matilda"), pages: 240 },
        Book { title: String::from("Middlemarch"), pages: 880 },
        Book { title: String::from("Coraline"), pages: 162 },
    ];
    let long: Vec<String> = shelf
        .iter()
        .filter(|book| book.pages > 300)
        .map(|book| book.title.clone())
        .collect();
    println!("long books: {:?}", long);
    let pages: Vec<u32> = shelf.iter().map(|book| book.pages).collect();
    println!("pages: {:?}", pages);
}
```

```console
$ cargo run
   Compiling shop v0.1.0 (/home/learner/lab/functions-as-values/shop)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/shop`
long books: ["Dune", "Middlemarch"]
pages: [412, 240, 880, 162]
```

- A long chain reads best one step per line, each line starting with its `.`. Rust does not mind the line breaks.
- `book.pages > 300` reaches the field through both references, so the test needs no `*`.
- `map(|book| book.title.clone())` changes each kept book into a copy of its title, the `clone` of [[memory-and-ownership]]: the titles belong to the books on the shelf, and the new list needs titles of its own.
- `map(|book| book.pages)` copies each book's page count, a number.

## collect: say what to build

`collect` can fill many kinds of collection, so it needs to be told which one. There are three ways to tell it:

```rust
fn main() {
    let phone = "+44 (20) 7946-0018";
    let digits: String = phone.chars().filter(|c| c.is_ascii_digit()).collect();
    println!("{}", digits);

    let items = vec!["bread", "milk", "eggs"];
    let shouted = items.iter().map(|item| item.to_uppercase()).collect::<Vec<String>>();
    println!("{:?}", shouted);
    let lengths: Vec<_> = items.iter().map(|item| item.len()).collect();
    println!("{:?}", lengths);
}
```

```console
$ cargo run
   Compiling shop v0.1.0 (/home/learner/lab/functions-as-values/shop)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/shop`
442079460018
["BREAD", "MILK", "EGGS"]
[5, 4, 4]
```

- `let digits: String = ...collect();` says it on the variable. `chars()` hands out characters, `filter` keeps the digits, and collecting `char`s into a `String` joins them into text.
- `.collect::<Vec<String>>()` says it on the method. The `::<...>` after a method's name gives it a type; people call this the **turbofish**, for its shape.
- `let lengths: Vec<_> = ...` says "a `Vec`, of whatever the items are". The `_` asks Rust to fill in the part it can work out, here `usize`.

Without any of the three, rustc cannot know what you want and says "type annotations needed" (in the mistakes below).

## One item at a time

A chain does not finish its first step for every item before it starts the second. Each item goes through the whole chain before the next one starts. Printing inside the closures shows the order:

```rust
fn main() {
    let prices = vec![250, 1200, 480];
    let result: Vec<i32> = prices
        .iter()
        .map(|p| {
            println!("map {}", p);
            p * 120 / 100
        })
        .filter(|p| {
            println!("  filter {}", p);
            *p < 1000
        })
        .collect();
    println!("{:?}", result);
}
```

```console
$ cargo run
   Compiling shop v0.1.0 (/home/learner/lab/functions-as-values/shop)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/shop`
map 250
  filter 300
map 1200
  filter 1440
map 480
  filter 576
[300, 576]
```

- `collect` asks the `filter` for an item, the `filter` asks the `map`, and the `map` asks `iter()` for 250. The 250 becomes 300, the test keeps it, and it goes into the vector.
- Only then does `collect` ask again, and 1200 makes the same trip. It becomes 1440 and the test drops it.
- The test here is `*p < 1000`, with one `*`: it comes after a `map`, so it is lent new numbers, not references into `prices`.

## Nothing happens without a consumer

Leave the consumer off a chain, and nothing at all happens:

```rust
fn main() {
    let prices = vec![250, 1200, 480];
    prices.iter().map(|p| {
        println!("map {}", p);
        p * 120 / 100
    });
    println!("done");
}
```

```console
$ cargo run
   Compiling shop v0.1.0 (/home/learner/lab/functions-as-values/shop)
warning: unused `Map` that must be used
 --> src/main.rs:3:5
  |
3 | /     prices.iter().map(|p| {
4 | |         println!("map {}", p);
5 | |         p * 120 / 100
6 | |     });
  | |______^
  |
  = note: iterators are lazy and do nothing unless consumed
  = note: `#[warn(unused_must_use)]` (part of `#[warn(unused)]`) on by default
help: use `let _ = ...` to ignore the resulting value
  |
3 |     let _ = prices.iter().map(|p| {
  |     +++++++

warning: `shop` (bin "shop") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/shop`
done
```

The program prints only `done`. The closure never ran, because nothing asked the `map` for an item: "iterators are lazy and do nothing unless consumed". `Map` is the name of the iterator `map` makes. The help offers to silence the warning, but the warning is right, and the fix is a consumer at the end, such as `collect`. A chain is a description of work, and the consumer is what makes it happen. Use `map` and `filter` to make new values; for something to happen to each item, such as a line printed, a `for` loop says it best.

## Check yourself

```rust
fn main() {
    let numbers = vec![1, 2, 3, 4, 5];
    let result: Vec<i32> = numbers.iter().filter(|n| **n % 2 == 1).map(|n| n * 10).collect();
    println!("{:?}", result);
}
```

```quiz
id: predict-odd-times-ten
question: What does this program print?
options:
  - text: "`[10, 30, 50]`"
    correct: true
  - text: "`[20, 40]`"
    why: "`**n % 2 == 1` keeps the odd numbers, 1, 3 and 5."
  - text: "`[10, 20, 30, 40, 50]`"
    why: "The `filter` drops 2 and 4 before the `map` sees them."
  - text: "`[1, 3, 5]`"
    why: "The `map` multiplies each kept number by 10 before `collect` gathers them."
explain: "The filter keeps 1, 3 and 5, and the map turns them into 10, 30 and 50."
```

```rust
fn main() {
    let numbers = vec![1, 2, 3, 4];
    let a: Vec<i32> = numbers.iter().map(|n| n * 3).filter(|n| *n > 6).collect();
    let b: Vec<i32> = numbers.iter().filter(|n| **n > 6).map(|n| n * 3).collect();
    println!("{:?} {:?}", a, b);
}
```

```quiz
id: predict-order-of-steps
question: What does this program print?
options:
  - text: "`[9, 12] []`"
    correct: true
  - text: "`[9, 12] [9, 12]`"
    why: "In `b`, the test runs on the original numbers, and none of 1, 2, 3 and 4 is above 6."
  - text: "`[] []`"
    why: "In `a`, the test runs after the `map`, on 3, 6, 9 and 12, and 9 and 12 pass."
  - text: "`[3, 6, 9, 12] []`"
    why: "In `a`, the `filter` drops 3 and 6, which are not above 6."
explain: "Each step works on what the step before it hands out, so the same two steps in another order give another answer."
```

```rust
fn main() {
    let prices = vec![250, 1200, 480];
    let result: Vec<i32> = prices
        .iter()
        .filter(|p| {
            println!("check {}", p);
            **p < 1000
        })
        .map(|p| {
            println!("tax {}", p);
            p * 120 / 100
        })
        .collect();
    println!("{:?}", result);
}
```

```quiz
id: predict-trace-the-chain
question: What are the first four lines this program prints?
options:
  - text: "`check 250`, `tax 250`, `check 1200`, `check 480`"
    correct: true
  - text: "`check 250`, `check 1200`, `check 480`, `tax 250`"
    why: "A chain does not check every item before it taxes any. Each item goes through the whole chain in turn."
  - text: "`check 250`, `tax 250`, `check 1200`, `tax 1200`"
    why: "1200 fails the test, so the `filter` drops it and the `map` never sees it."
  - text: "`tax 250`, `check 300`, `tax 1200`, `check 1440`"
    why: "Here the `filter` comes first, so each price is checked before it is taxed."
explain: "250 is checked and taxed; 1200 is checked and dropped; then 480 is checked. The fifth line is `tax 480`, and the last is `[300, 576]`."
```

```quiz
id: predict-no-consumer
question: "A program's `main` is `let v = vec![1, 2, 3]; v.iter().map(|n| { println!(\"{}\", n); n * 2 }); println!(\"end\");`. What does it print when it runs?"
options:
  - text: "Only `end`, with a warning when it builds"
    correct: true
  - text: "`1`, `2`, `3`, then `end`"
    why: "Nothing asks the `map` for an item, so its closure never runs."
  - text: "`2`, `4`, `6`, then `end`"
    why: "The closure prints `n`, not `n * 2`, and it never runs anyway: there is no consumer."
  - text: Nothing; it does not build
    why: "It builds, with the warning \"unused `Map` that must be used\"."
explain: "Iterators are lazy and do nothing unless consumed. A `collect` or a `for` loop at the end would make the closure run."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their packages in `~/lab/functions-as-values`, if they are not there yet: a library, `tax`, and a program, `long_books`.

```task
id: tax-and-cheap
title: Prices with chains
goal: |
  `~/lab/functions-as-values/tax` is a library with two functions whose bodies are `todo!()`. Write each one as a single chain, with no loop, and with no warnings:

  - `with_tax(prices)` gives every price with 20% added, rounded down: `with_tax(&[250, 99])` is `[300, 118]`;
  - `under(prices, limit)` gives the prices below `limit`, in the order they came: `under(&[250, 1200, 480], 500)` is `[250, 480]`.
hints:
  - "`prices.iter().map(|p| p * 120 / 100).collect()` is the whole of `with_tax`: the function's return type tells `collect` what to build."
  - "In `under`, the test is lent a `&&u32`, so compare `**p < limit`, then `.copied()` before `.collect()` for a `Vec<u32>`."
folder: /home/learner/lab/functions-as-values/tax
setup: |
  @include shared/map-filter-collect.sh
checks:
  - name: with_tax adds 20% to every price
    run: |
      sy-test /home/learner/lab/functions-as-values/tax <<'RS'
      use tax::with_tax;

      #[test]
      fn adds_tax() {
          assert_eq!(with_tax(&[250, 1200, 480, 99]), vec![300, 1440, 576, 118]);
          assert_eq!(with_tax(&[]), Vec::<u32>::new());
      }
      RS
    expect: ok
  - name: under keeps the prices below the limit, in order
    run: |
      sy-test /home/learner/lab/functions-as-values/tax <<'RS'
      use tax::under;

      #[test]
      fn keeps_the_cheap_ones() {
          assert_eq!(under(&[250, 1200, 480, 99], 500), vec![250, 480, 99]);
          assert_eq!(under(&[500, 501], 500), Vec::<u32>::new());
          assert_eq!(under(&[], 10), Vec::<u32>::new());
      }
      RS
    expect: ok
  - name: src/lib.rs has no loop
    run: grep -c -E '^[[:space:]]*(for|while|loop)[[:space:](]' /home/learner/lab/functions-as-values/tax/src/lib.rs
    expect: "0"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/functions-as-values/tax
    expect: no warnings
solution: |
  cd /home/learner/lab/functions-as-values/tax
  cat > src/lib.rs <<'RS'
  // Every price with 20% tax added, in cents, rounded down.
  pub fn with_tax(prices: &[u32]) -> Vec<u32> {
      prices.iter().map(|p| p * 120 / 100).collect()
  }

  // The prices below the limit, in the order they came.
  pub fn under(prices: &[u32], limit: u32) -> Vec<u32> {
      prices.iter().filter(|p| **p < limit).copied().collect()
  }
  RS
  cargo build
```

```task
id: fix-long-books
title: The long books
goal: |
  `~/lab/functions-as-values/long_books` should list the titles of the books longer than 300 pages, but it prints `long books: Map { iter: Filter { ... } }`. Make it print the list, then add a second line with the page counts of the other books, those of 300 pages or fewer, so that it prints:

      long books: ["Dune", "Middlemarch"]
      short pages: [240, 162]

  with no warnings.
hints:
  - "`{:?}` printed the chain itself, which no one asked for an item. A chain needs a consumer at its end."
  - "Add `.collect()`, and tell it what to build: `let long: Vec<String> = ...`."
  - "The second line is another chain: `filter` on `book.pages <= 300`, `map` to `book.pages`, then `collect` into a `Vec<u32>`."
folder: /home/learner/lab/functions-as-values/long_books
setup: |
  @include shared/map-filter-collect.sh
checks:
  - name: The program lists the long titles and the short page counts
    run: sy-run /home/learner/lab/functions-as-values/long_books
    expect: |-
      long books: ["Dune", "Middlemarch"]
      short pages: [240, 162]
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/functions-as-values/long_books
    expect: no warnings
solution: |
  cd /home/learner/lab/functions-as-values/long_books
  cat > src/main.rs <<'RS'
  #[derive(Debug)]
  struct Book {
      title: String,
      pages: u32,
  }

  fn main() {
      let shelf = vec![
          Book { title: String::from("Dune"), pages: 412 },
          Book { title: String::from("Matilda"), pages: 240 },
          Book { title: String::from("Middlemarch"), pages: 880 },
          Book { title: String::from("Coraline"), pages: 162 },
      ];
      let long: Vec<String> = shelf
          .iter()
          .filter(|book| book.pages > 300)
          .map(|book| book.title.clone())
          .collect();
      println!("long books: {:?}", long);
      let short: Vec<u32> = shelf
          .iter()
          .filter(|book| book.pages <= 300)
          .map(|book| book.pages)
          .collect();
      println!("short pages: {:?}", short);
  }
  RS
  cargo run
```

````mistakes Common mistakes with map, filter and collect
- **Too few `*` in a `filter` after `iter()`.** The test is lent a reference to a reference:

  ```text
  error[E0308]: mismatched types
   --> src/main.rs:3:56
    |
  3 |     let cheap: Vec<i32> = prices.iter().filter(|p| p < 500).copied().collect();
    |                                                        ^^^ expected `&&_`, found integer
    |
    = note: expected reference `&&_`
                    found type `{integer}`
  ```

  "expected `&&_`" counts the `&`s for you: two, so write `**p < 500`.
- **Collecting references into a list of numbers.** `filter` hands on the references it was given, and a `Vec<i32>` cannot be built from them:

  ```text
  error[E0277]: a value of type `Vec<i32>` cannot be built from an iterator over elements of type `&{integer}`
      --> src/main.rs:3:63
       |
     3 |     let cheap: Vec<i32> = prices.iter().filter(|p| **p < 500).collect();
       |                                                               ^^^^^^^ value of type `Vec<i32>` cannot be built from `std::iter::Iterator<Item=&{integer}>`
  ```

  The message goes on for many lines about traits; the first line is the one to read. Add `.copied()` before `.collect()`.
- **`collect` with no type to aim for.**

  ```text
  error[E0283]: type annotations needed
      --> src/main.rs:3:9
       |
     3 |     let with_tax = prices.iter().map(|p| p * 120 / 100).collect();
       |         ^^^^^^^^                                        ------- type must be known at this point
  ...
  help: consider giving `with_tax` an explicit type
       |
     3 |     let with_tax: Vec<_> = prices.iter().map(|p| p * 120 / 100).collect();
       |                 ++++++++
  ```

  Do what the help says, or use `collect::<Vec<i32>>()`. In a function that returns a `Vec`, the return type is enough.
- **No consumer at all.** A chain on a line by itself does nothing, and rustc warns: "unused `Map` that must be used" and "iterators are lazy and do nothing unless consumed". Put `collect`, or another consumer, at its end.
- **Printing the chain instead of its result.** `println!("{:?}", chain)` on a chain with no consumer prints the iterator itself, such as `Map { iter: Filter { iter: Iter([...]) } }`, as in the second task. Collect first, then print.
````

## Words from this lesson

- **chain**: methods called one after another on an iterator, each working on what the one before it hands out.
- **`map`**: an adapter that changes every item with a closure.
- **`filter`**: an adapter that keeps the items its closure says `true` to and drops the rest.
- **`collect`**: a consumer that gathers every item into a new collection, such as a `Vec` or a `String`.
- **consumer**: a method, or a `for` loop, that asks an iterator for its items and so makes a chain do its work.
- **`copied`**: an adapter that turns each reference to a number into a copy of the number.
- **turbofish**: the `::<...>` after a method's name that tells it a type, as in `collect::<Vec<String>>()`.
