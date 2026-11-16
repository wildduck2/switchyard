---
id: linear-search
title: Linear search
summary: "The simplest way to find something in a list: look at each item in turn until you find it or run out. Write it for values, for conditions and for records, count the looks it takes, and meet the standard library's `contains` and `position`."
minutes: 30
objectives:
  - Write a linear search that returns `Some(position)` for the first match or `None`, and stops as soon as it finds one
  - Count the comparisons a linear search makes in its best and worst case, and say how that grows with the list
  - Search for a condition or a field of a struct instead of an exact value, and find the last match or every match
sources:
  - title: Primitive type slice, method contains
    url: https://doc.rust-lang.org/std/primitive.slice.html#method.contains
  - title: Trait Iterator, method position
    url: https://doc.rust-lang.org/std/iter/trait.Iterator.html#method.position
  - title: Linear search, Wikipedia
    url: https://en.wikipedia.org/wiki/Linear_search
resources:
  - title: CS50x, Lecture 3 notes
    url: https://cs50.harvard.edu/x/notes/3/
    kind: article
    note: Harvard's beginner lecture on searching and sorting, with the same lockers-and-doors picture of linear search.
  - title: Rust by Example, Searching through iterators
    url: https://doc.rust-lang.org/rust-by-example/fn/closures/closure_examples/iter_find.html
    kind: guide
    note: "`find` and `position` side by side, the standard library's linear searches."
---

A library's returns trolley holds the books handed back today, in the order they came in. Someone at the desk asks whether *Dune* has come back. Nothing about the trolley's order helps you, so there is only one way to answer: look at the first book, then the next, and keep going until you find *Dune* or reach the end. That is the oldest search there is, and the one every other search is measured against.

## Look at each one in turn

To **search** a list is to find where an item is in it, or to learn that it is not there. The **linear search** starts at the first item, compares it with the one wanted, and moves on one item at a time. It stops at the first match, and if it reaches the end without one, the answer is "not there". It is called linear because it walks along the list in a straight line.

```text
wanted: "Dune"

index:     0          1         2          3           4
       +--------+-----------+--------+-----------+-----------+
       |  Emma  |  Matilda  |  Dune  |  Beloved  |  Ulysses  |
       +--------+-----------+--------+-----------+-----------+
look 1:  Emma? no
look 2:            Matilda? no
look 3:                       Dune? yes: found at index 2, stop
```

A method like this, which tries every possibility without anything clever, is called **brute force**. It needs nothing from the list: the items can be in any order, and the search still always gives the right answer. That makes it the one to reach for first, and the one to compare with when something cleverer comes along, as in the next lesson.

## Linear search in Rust

Each example in this module is a whole `src/main.rs`. To run one, make a project in `~/lab/searching-and-sorting` (`mkdir -p ~/lab/searching-and-sorting` first if the folder is not there) with `cargo new` and the name its `Compiling` line shows, here `cargo new shelf`. Replace `src/main.rs` with the example, and type `cargo run` in the project's folder. The tasks make their own projects, under other names, so yours never get in their way.

```rust
fn find(shelf: &[&str], wanted: &str) -> Option<usize> {
    for i in 0..shelf.len() {
        if shelf[i] == wanted {
            return Some(i);
        }
    }
    None
}

fn main() {
    // the books handed back today, in the order they came in
    let returned = ["Emma", "Matilda", "Dune", "Beloved", "Ulysses"];

    match find(&returned, "Dune") {
        Some(i) => println!("Dune is at position {}", i),
        None => println!("Dune has not come back"),
    }
    match find(&returned, "Persuasion") {
        Some(i) => println!("Persuasion is at position {}", i),
        None => println!("Persuasion has not come back"),
    }
}
```

```console
$ cargo run
   Compiling shelf v0.1.0 (/home/learner/lab/searching-and-sorting/shelf)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/shelf`
Dune is at position 2
Persuasion has not come back
```

You met this function as `find_book` in [[enums-and-options]]. Here is what each part does, seen as an algorithm:

- `shelf: &[&str]` borrows the list as a slice, as in [[lists]], so the function works on an array, a vector or part of either.
- `-> Option<usize>`: the answer is a position, a `usize`, that may not exist. `Some(2)` means "found at index 2", `None` means "not there".
- `for i in 0..shelf.len()` visits every index, from the first to the last.
- `if shelf[i] == wanted` is the **comparison**: one look at one item, the step a search repeats.
- `return Some(i);` leaves the function at once, at the first match. The items after it are never looked at.
- `None` after the loop is reached only when every item was looked at and none matched.

## How much work is it?

A good way to measure a search is to count its comparisons. This version counts them in `looks` and hands the count back beside the answer, in a tuple from [[structs]]:

```rust
// a linear search that also counts how many titles it compared with the wanted one
fn find_counting(shelf: &[&str], wanted: &str) -> (Option<usize>, u32) {
    let mut looks = 0;
    for i in 0..shelf.len() {
        looks += 1;
        if shelf[i] == wanted {
            return (Some(i), looks);
        }
    }
    (None, looks)
}

fn main() {
    let returned = ["Emma", "Matilda", "Dune", "Beloved", "Ulysses"];

    for wanted in ["Emma", "Dune", "Ulysses", "Persuasion"] {
        let (answer, looks) = find_counting(&returned, wanted);
        println!("{}: {:?}, looks: {}", wanted, answer, looks);
    }
}
```

```console
$ cargo run
   Compiling shelf v0.1.0 (/home/learner/lab/searching-and-sorting/shelf)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/shelf`
Emma: Some(0), looks: 1
Dune: Some(2), looks: 3
Ulysses: Some(4), looks: 5
Persuasion: None, looks: 5
```

- *Emma* is first, so one look finds it. The luckiest input an algorithm can get is called its **best case**: here, one comparison.
- *Ulysses* is last, and *Persuasion* is missing. Both take a look at every one of the 5 books. The unluckiest input is the **worst case**: for a linear search, as many comparisons as there are items.

The worst case is the one that matters when you plan, because you cannot choose your luck. For a linear search it grows in step with the list:

| Items in the list | Looks in the worst case |
| --- | --- |
| 10 | 10 |
| 1,000 | 1,000 |
| 1,000,000 | 1,000,000 |

Twice the list means twice the work. [[efficiency]] gives this a name, O(n), said "order n", where n is the number of items. A computer does a million comparisons in a blink, so a linear search is fine for a shopping list or a class of thirty. It gets slow when you search a big list many times, and that is what the next lesson's binary search fixes.

## Searching for a condition

A search does not have to look for one exact value. Any test that answers yes or no for an item will do: the first hour a greenhouse gets too hot, the first price under a budget. And the same loop, changed a little, finds the last match or every match:

```rust
// the first hour whose temperature is above the limit
fn first_above(temps: &[i32], limit: i32) -> Option<usize> {
    for i in 0..temps.len() {
        if temps[i] > limit {
            return Some(i);
        }
    }
    None
}

// the last such hour: the same search, walking from the end
fn last_above(temps: &[i32], limit: i32) -> Option<usize> {
    for i in (0..temps.len()).rev() {
        if temps[i] > limit {
            return Some(i);
        }
    }
    None
}

// every such hour: the search does not stop at the first one
fn all_above(temps: &[i32], limit: i32) -> Vec<usize> {
    let mut hours = Vec::new();
    for i in 0..temps.len() {
        if temps[i] > limit {
            hours.push(i);
        }
    }
    hours
}

fn main() {
    // a greenhouse thermometer, one reading an hour from 8:00
    let temps = [18, 21, 26, 31, 33, 29, 32, 27, 22];

    println!("first above 30: {:?}", first_above(&temps, 30));
    println!("last above 30: {:?}", last_above(&temps, 30));
    println!("all above 30: {:?}", all_above(&temps, 30));
    println!("first above 40: {:?}", first_above(&temps, 40));
}
```

```console
$ cargo run
   Compiling shelf v0.1.0 (/home/learner/lab/searching-and-sorting/shelf)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/shelf`
first above 30: Some(3)
last above 30: Some(6)
all above 30: [3, 4, 6]
first above 40: None
```

- `first_above` is the same search with `temps[i] > limit` as its test. Index 3, 11:00, is the first reading above 30.
- `last_above` walks the indexes backwards with `rev()`, from [[repetition]], so the first match it meets is the last one in the list: index 6.
- `all_above` cannot stop early, because it has to see every item, so it always does the worst case's work. It pushes each matching index onto a vector, like the filter of [[lists]], and an empty vector means no match.

## Searching a list of records

Most real lists hold records, such as the structs of [[structs]], and you search them by one of their fields. The loop is the same; only the comparison reaches into the struct:

```rust
struct Book {
    title: String,
    author: String,
}

// the position of the first book by `author`, or None
fn first_by(shelf: &[Book], author: &str) -> Option<usize> {
    for i in 0..shelf.len() {
        if shelf[i].author == author {
            return Some(i);
        }
    }
    None
}

fn main() {
    let shelf = vec![
        Book { title: String::from("Emma"), author: String::from("Jane Austen") },
        Book { title: String::from("Dune"), author: String::from("Frank Herbert") },
        Book { title: String::from("Persuasion"), author: String::from("Jane Austen") },
    ];

    match first_by(&shelf, "Frank Herbert") {
        Some(i) => println!("found {} at position {}", shelf[i].title, i),
        None => println!("no book by Frank Herbert"),
    }
    match first_by(&shelf, "Toni Morrison") {
        Some(i) => println!("found {} at position {}", shelf[i].title, i),
        None => println!("no book by Toni Morrison"),
    }
}
```

```console
$ cargo run
   Compiling shelf v0.1.0 (/home/learner/lab/searching-and-sorting/shelf)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/shelf`
found Dune at position 1
no book by Toni Morrison
```

`shelf[i].author == author` compares a `String` field with a `&str`, which Rust allows. The search gives back a position, and the caller uses it to read the rest of the record, `shelf[i].title`.

## The standard library's linear searches

Rust's lists come with linear searches already written. `contains` answers whether an item is there, and `position` gives the index of the first item that passes a test you hand it as a closure, from [[functions-as-values]]:

```rust
fn main() {
    let returned = ["Emma", "Matilda", "Dune", "Beloved", "Ulysses"];

    println!("{}", returned.contains(&"Dune"));
    println!("{:?}", returned.iter().position(|t| *t == "Dune"));
    println!("{:?}", returned.iter().position(|t| *t == "Persuasion"));

    let temps = [18, 21, 26, 31, 33, 29, 32, 27, 22];
    println!("{:?}", temps.iter().position(|t| *t > 30));
}
```

```console
$ cargo run
   Compiling shelf v0.1.0 (/home/learner/lab/searching-and-sorting/shelf)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/shelf`
true
Some(2)
None
Some(3)
```

- `contains(&"Dune")` takes a reference to the item it looks for, and answers `true` or `false`.
- `iter().position(|t| *t == "Dune")` asks each item the closure's question in turn and stops at the first `true`, with the same `Some(2)` as `find`. `t` is a reference to an item, so `*t` is the item.
- The last line is `first_above` in one line.

These do exactly what your loops did, one look per item, so they cost the same. Use them in real programs; write the loop when you need to see or change how it works.

## Check yourself

```rust
fn find(list: &[i32], wanted: i32) -> Option<usize> {
    let mut found = None;
    for i in 0..list.len() {
        if list[i] == wanted {
            found = Some(i);
        }
    }
    found
}

fn main() {
    let rolls = [4, 6, 2, 6, 1];
    println!("{:?} {:?}", find(&rolls, 6), find(&rolls, 3));
}
```

```quiz
id: predict-no-early-return
question: What does this program print?
options:
  - text: "`Some(3) None`"
    correct: true
  - text: "`Some(1) None`"
    why: "Nothing stops the loop at the first 6. It goes on, and the 6 at index 3 replaces the answer."
  - text: "`Some(6) None`"
    why: "The answer is a position, not the item itself: the 6s are at indexes 1 and 3."
  - text: "`Some(3) Some(0)`"
    why: "No roll is 3, so `found` is never changed from `None`."
explain: "Without a `return` or `break`, this search looks at every item and keeps the last match, not the first."
```

```rust
fn main() {
    let queue = ["Ana", "Ben", "Cy", "Dee", "Eve"];
    let mut looks = 0;
    for name in queue {
        looks += 1;
        if name == "Cy" {
            break;
        }
    }
    println!("Cy: {}", looks);

    looks = 0;
    for name in queue {
        looks += 1;
        if name == "Zoe" {
            break;
        }
    }
    println!("Zoe: {}", looks);
}
```

```quiz
id: predict-looks
question: What does this program print? (Two lines.)
options:
  - text: "`Cy: 3` and `Zoe: 5`"
    correct: true
  - text: "`Cy: 2` and `Zoe: 5`"
    why: "`looks` goes up before the comparison, so the look at Cy itself counts: Ana, Ben, Cy."
  - text: "`Cy: 3` and `Zoe: 0`"
    why: "Zoe is not in the queue, so the search looks at all 5 names before it gives up."
  - text: "`Cy: 3` and `Zoe: 6`"
    why: "There are only 5 names to look at; the loop ends after the last one."
explain: "A found item costs the looks up to and including it; a missing one costs a look at every item, the worst case."
```

```rust
fn main() {
    let prices = [120, 85, 300, 85, 40];
    println!("{:?}", prices.iter().position(|p| *p < 100));
    println!("{:?}", prices.iter().position(|p| *p > 500));
    println!("{}", prices.contains(&40));
}
```

```quiz
id: predict-position
question: What does this program print? (Three lines.)
options:
  - text: "`Some(1)`, `None`, `true`"
    correct: true
  - text: "`Some(85)`, `None`, `true`"
    why: "`position` gives the index of the first match, not the item."
  - text: "`Some(3)`, `None`, `true`"
    why: "`position` stops at the first match, the 85 at index 1."
  - text: "`Some(1)`, `Some(0)`, `true`"
    why: "No price is above 500, and `position` answers `None` when nothing passes."
explain: "`position` is a linear search that stops at the first item its closure says `true` for."
```

```quiz
id: worst-case-count
question: "A linear search looks for a name in a list of 800 names, and the name is not there. How many comparisons does it make?"
options:
  - text: "800"
    correct: true
  - text: "400"
    why: "That is about the average for a name that is there. A missing name is only known to be missing after every name was checked."
  - text: "1"
    why: "One look is the best case, when the name is first."
  - text: "10"
    why: "That is about what a binary search needs, on a sorted list, in the next lesson."
explain: "A missing item is the worst case: one comparison for every item in the list."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their packages in `~/lab/searching-and-sorting`, if they are not there: `first_frost` and `trains`.

```task
id: fix-first-frost
title: The first frost
goal: |
  `~/lab/searching-and-sorting/first_frost` should say on which night of a month the temperature first went below zero. For November it prints `first frost on night 7`, but nights 4 and 6 were already below zero: its search keeps going after a match and reports the last one. Make `first_frost` stop at the first match, so the program prints `November: first frost on night 4` and `October: no frost`, with no warnings.
hints:
  - "Trace it on `[6, 4, 1, -2, 3, -4, -1, 2]`: what is `found` after index 3, and after index 6?"
  - "Leave the function as soon as you find a match: `return Some(i);` inside the `if`."
  - "Once the loop returns, `found` is no longer needed: end the function with `None`, and the warning about `mut` goes away with it."
folder: /home/learner/lab/searching-and-sorting/first_frost
setup: |
  @include shared/linear.sh
checks:
  - name: The program reports night 4 for November and no frost for October
    run: sy-run /home/learner/lab/searching-and-sorting/first_frost
    expect: |-
      November: first frost on night 4
      October: no frost
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/searching-and-sorting/first_frost
    expect: no warnings
solution: |
  cd /home/learner/lab/searching-and-sorting/first_frost
  cat > src/main.rs <<'RS'
  // the position of the first night whose temperature is below zero, or None
  fn first_frost(nights: &[i32]) -> Option<usize> {
      for i in 0..nights.len() {
          if nights[i] < 0 {
              return Some(i);
          }
      }
      None
  }

  fn main() {
      // the lowest temperature of each night, from the 1st of the month
      let november = [6, 4, 1, -2, 3, -4, -1, 2];
      let october = [12, 9, 10, 7, 8];

      match first_frost(&november) {
          Some(i) => println!("November: first frost on night {}", i + 1),
          None => println!("November: no frost"),
      }
      match first_frost(&october) {
          Some(i) => println!("October: first frost on night {}", i + 1),
          None => println!("October: no frost"),
      }
  }
  RS
  cargo run
```

```task
id: next-train
title: The next train
goal: |
  `~/lab/searching-and-sorting/trains` is a library for a station's departures board. A `Train` has a destination, `to`, and a time it leaves, `leaves`, written as hhmm (so 905 is 09:05 and 1410 is 14:10). The board lists its trains in the order they leave. Write `next_train(trains, to, now)`: the position of the first train on the board that goes to `to` and leaves at `now` or later, or `None` when there is none. On a board of York at 805, Leeds at 820 and York at 905, `next_train(&board, "York", 806)` is `Some(2)`. Write it as a linear search with a loop, with no warnings.
hints:
  - "A train matches when both are true: `trains[i].to == to && trains[i].leaves >= now`."
  - "Return `Some(i)` at the first match, and `None` after the loop."
  - "At or after `now` means `>=`: a train leaving at exactly `now` still counts."
folder: /home/learner/lab/searching-and-sorting/trains
setup: |
  @include shared/linear.sh
checks:
  - name: next_train finds the first matching train, and None when no train is left
    run: |
      sy-test /home/learner/lab/searching-and-sorting/trains <<'RS'
      use trains::{next_train, Train};

      fn board() -> Vec<Train> {
          vec![
              Train { to: String::from("York"), leaves: 805 },
              Train { to: String::from("Leeds"), leaves: 820 },
              Train { to: String::from("York"), leaves: 905 },
              Train { to: String::from("Hull"), leaves: 930 },
              Train { to: String::from("York"), leaves: 1010 },
          ]
      }

      #[test]
      fn the_next_one() {
          let b = board();
          assert_eq!(next_train(&b, "York", 800), Some(0));
          assert_eq!(next_train(&b, "York", 806), Some(2));
          assert_eq!(next_train(&b, "Hull", 0), Some(3));
          assert_eq!(next_train(&b, "York", 1000), Some(4));
      }

      #[test]
      fn leaving_right_now_counts() {
          let b = board();
          assert_eq!(next_train(&b, "York", 905), Some(2));
          assert_eq!(next_train(&b, "Leeds", 820), Some(1));
      }

      #[test]
      fn none_left() {
          let b = vec![
              Train { to: String::from("York"), leaves: 805 },
              Train { to: String::from("Leeds"), leaves: 820 },
          ];
          assert_eq!(next_train(&b, "York", 806), None);
          assert_eq!(next_train(&b, "Bath", 0), None);
          assert_eq!(next_train(&[], "York", 0), None);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/searching-and-sorting/trains
    expect: no warnings
solution: |
  cd /home/learner/lab/searching-and-sorting/trains
  cat > src/lib.rs <<'RS'
  // One train on the departures board. Times are written as hhmm: 905 is 09:05.
  pub struct Train {
      pub to: String,
      pub leaves: u32,
  }

  // The position of the first train on the board that goes to `to` and leaves at
  // `now` or later, or None when there is no such train.
  pub fn next_train(trains: &[Train], to: &str, now: u32) -> Option<usize> {
      for i in 0..trains.len() {
          if trains[i].to == to && trains[i].leaves >= now {
              return Some(i);
          }
      }
      None
  }
  RS
  cargo build
```

````mistakes Common mistakes in a linear search
- **Forgetting the `None` at the end.** A function that promises an `Option` must give one on every path, and a loop that runs out gives `()`. The first help is the fix:

  ```text
  error[E0308]: mismatched types
   --> src/main.rs:2:5
    |
  1 |   fn find(shelf: &[&str], wanted: &str) -> Option<usize> {
    |                                            ------------- expected `Option<usize>` because of return type
  2 | /     for i in 0..shelf.len() {
  3 | |         if shelf[i] == wanted {
  4 | |             return Some(i);
  5 | |         }
  6 | |     }
    | |_____^ expected `Option<usize>`, found `()`
    |
    = note:   expected enum `Option<usize>`
            found unit type `()`
    = note: `for` loops evaluate to unit type `()`
  help: try adding an expression at the end of the block
    |
  6 ~     }
  7 +     None
    |
  6 ~     }
  7 +     Some(())
    |
  ```
- **Returning the bare index.** `return i;` is `E0308: mismatched types`, "expected `Option<usize>`, found `usize`", and the help says `try wrapping the expression in Some`.
- **Giving up after the first item.** An `else { return None; }` inside the loop answers "not there" as soon as one item does not match. It finds *Emma*, the first book, and nothing else: the first program prints `Dune has not come back`. The `None` belongs after the loop, once every item was looked at.
- **Not stopping at a match.** Without `return` or `break`, the loop goes on and a later match replaces the first, as in the first frost task.
````

## Words from this lesson

- **search**: finding where an item is in a list, or learning that it is not there.
- **linear search**: looking at each item in turn, from the first, until one matches or the list runs out.
- **brute force**: solving a problem by trying every possibility, with nothing clever; slow on big inputs, but simple and always right.
- **comparison**: one check of one item against what you want, the step a search repeats.
- **best case**: the input that makes an algorithm do the least work, such as the wanted item being first.
- **worst case**: the input that makes it do the most, such as the item being last or missing; for a linear search, one comparison per item.
- **`contains`**: the standard library's linear search that answers `true` or `false`.
- **`position`**: the standard library's linear search that gives the index of the first item passing a test, as an `Option<usize>`.
