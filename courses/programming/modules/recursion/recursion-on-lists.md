---
id: recursion-on-lists
title: Recursion on lists
summary: "A list is either empty, or a first item followed by the rest of the list, which is a smaller list. That makes lists a natural fit for recursion: the empty list is the base case, and the recursive case deals with the first item and hands the rest to a call. Sum, count and search a list this way, and check a word reads the same backwards."
minutes: 35
objectives:
  - Describe a list as empty, or a first item followed by a smaller list
  - Sum, count and search a slice by splitting off its first item with `&list[1..]`
  - Stop early when the answer is found, and avoid indexing an empty list
  - Shrink a list from both ends to check a palindrome
sources:
  - title: The Rust Programming Language, The Slice Type
    url: https://doc.rust-lang.org/book/ch04-03-slices.html
  - title: The standard library, slice method split_first
    url: https://doc.rust-lang.org/std/primitive.slice.html#method.split_first
resources:
  - title: Wikipedia, Recursion (computer science), Recursive data types
    url: https://en.wikipedia.org/wiki/Recursion_(computer_science)#Recursive_data_types
    kind: article
    note: "Why a list, \"empty, or an item and a list\", is the textbook example of data that is defined by recursion."
  - title: Exercism's Rust track
    url: https://exercism.org/tracks/rust
    kind: lab
    note: Practice problems on lists and text to try with recursion, with free mentoring.
---

## Counting a queue

A queue of people at a bus stop wants to know how many of them there are. Nobody can see the whole queue, but each
person can do one thing: ask the person behind them "how many are behind you, counting you?", and add 1 for
themselves to the answer. The last person has nobody behind them and answers 1 at once. Nobody counts more than one
person, and yet the answer comes back up the queue to the front. Lists can be handled the same way.

## The idea: a first item, and the rest

Every list is one of two things:

- **empty**, with no items at all;
- **a first item followed by the rest of the list**, and the rest is a list too, one item shorter.

```text
  [12, 7, 30, 5]   =   12   followed by   [7, 30, 5]
  [7, 30, 5]       =    7   followed by   [30, 5]
  [30, 5]          =   30   followed by   [5]
  [5]              =    5   followed by   []
  []               =   empty
```

That matches the two cases of a recursive function exactly:

- The base case is the empty list. Its answer is usually easy: an empty list adds up to 0, has nothing to count and
  holds nothing you are looking for.
- The recursive case deals with the first item, and hands the rest, a smaller list, to the recursive call.

In Rust, the slices from [[lists]] split off the first item without copying anything:

- `list[0]` is the first item;
- `&list[1..]` is the rest, a slice that starts at index 1 and runs to the end, a window onto the same items;
- `list.is_empty()` is `true` for the base case.

A function that takes a borrowed slice from [[memory-and-ownership]], such as `&[u32]`, can call itself with
`&list[1..]`, because the rest is a slice of the same type.

## Adding up a list

A week of spending: what did it all cost? Make this lesson's project:

```console runnable
$ mkdir -p ~/lab/recursion
$ cd ~/lab/recursion
$ cargo new list_calls
    Creating binary (application) `list_calls` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd list_calls
```

And put this in `src/main.rs`:

```rust
fn total(prices: &[u32]) -> u32 {
    if prices.is_empty() {
        0
    } else {
        prices[0] + total(&prices[1..])
    }
}

fn main() {
    let week = [12, 7, 30, 5];
    println!("spent this week: {}", total(&week));
    println!("spent in the last two days: {}", total(&week[2..]));
    println!("spent on nothing: {}", total(&[]));
}
```

```console runnable
$ cargo run
   Compiling list_calls v0.1.0 (/home/learner/lab/recursion/list_calls)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.10s
     Running `target/debug/list_calls`
spent this week: 54
spent in the last two days: 35
spent on nothing: 0
```

- `if prices.is_empty() { 0 }`: the base case. Nothing bought, nothing spent.
- `prices[0] + total(&prices[1..])`: the first price plus the total of the rest. Trust the smaller call to add up the
  rest; this call only adds its own first item.
- `total(&week[2..])` works too: any slice is a list, so the function adds up part of the week as easily as all of it.
- `total(&[])` is the empty list, and goes straight to the base case.

The trace has the same shape as the tins, with one list item per line instead of one row:

```text
total([12, 7, 30, 5]) = 12 + total([7, 30, 5])
                      = 12 + 7 + total([30, 5])
                      = 12 + 7 + 30 + total([5])
                      = 12 + 7 + 30 + 5 + total([])
                      = 12 + 7 + 30 + 5 + 0
                      = 54
```

A list of 4 items makes 5 calls: one for each item, and one more for the empty list at the end.

```figure recursion-list-slice-windows
Each call's prices is a window onto the same array week, starting one item later than its caller's, until the window is empty.
```

## Counting the items that match

How many days of a week of temperatures were above 20 degrees? The recursive case now has two arms, one for a first
item that counts and one for a first item that does not:

```rust
fn count_warm(temps: &[i32], limit: i32) -> u32 {
    if temps.is_empty() {
        0
    } else if temps[0] > limit {
        1 + count_warm(&temps[1..], limit)
    } else {
        count_warm(&temps[1..], limit)
    }
}

fn main() {
    let temps = [18, 23, 21, 25, 19];
    println!("days above 20: {}", count_warm(&temps, 20));
    println!("days above 24: {}", count_warm(&temps, 24));
}
```

```console runnable
$ cargo run
   Compiling list_calls v0.1.0 (/home/learner/lab/recursion/list_calls)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/list_calls`
days above 20: 3
days above 24: 1
```

Each arm still hands the rest to a call: the first item decides only whether this call adds 1. The `limit` is passed
along unchanged, because every call needs it and only the list gets smaller.

## Searching, and stopping early

Is a book on the shelf? Now a first item can end the search at once:

```rust
fn on_shelf(shelf: &[&str], title: &str) -> bool {
    if shelf.is_empty() {
        false
    } else if shelf[0] == title {
        true
    } else {
        on_shelf(&shelf[1..], title)
    }
}

fn main() {
    let shelf = ["Emma", "Dune", "Matilda"];
    println!("Dune: {}", on_shelf(&shelf, "Dune"));
    println!("Heidi: {}", on_shelf(&shelf, "Heidi"));
}
```

```console runnable
$ cargo run
   Compiling list_calls v0.1.0 (/home/learner/lab/recursion/list_calls)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/list_calls`
Dune: true
Heidi: false
```

There are two base cases. An empty shelf does not have the book: `false`. A shelf whose first book is the one you want
does: `true`, with no call, so the search stops there and never looks at `Matilda`. Only when the first book is a
different one does the search go on into the rest. The search for `Heidi` reaches the empty list after three calls and
answers `false`.

## A first item that cannot panic

`prices[0]` is safe in `total` only because the base case checked `is_empty()` first; on an empty list it would panic,
as [[lists]] showed. Slices have a method that does both at once: `split_first()` answers `None` for an empty slice,
and `Some((first, rest))` otherwise, an `Option` from [[enums-and-options]] holding a pair of the first item and the
rest:

```rust
fn total(prices: &[u32]) -> u32 {
    match prices.split_first() {
        None => 0,
        Some((first, rest)) => first + total(rest),
    }
}

fn main() {
    let week = [12, 7, 30, 5];
    println!("spent: {}", total(&week));
    println!("nothing bought: {}", total(&[]));
}
```

```console runnable
$ cargo run
   Compiling list_calls v0.1.0 (/home/learner/lab/recursion/list_calls)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/list_calls`
spent: 54
nothing bought: 0
```

The two arms of the `match` are the two kinds of list, and the compiler checks both are there. `first` is a borrowed
number, a `&u32`, and `+` follows the reference by itself. Both ways of writing it are fine: `is_empty` with
`[0]` and `[1..]` reads like the picture, and `split_first` cannot be got wrong by forgetting the check.

## Shrinking from both ends

A **palindrome** is a word that reads the same backwards, such as "level" or "noon". A word is a palindrome when its
first and last letters are the same and the letters between them are a palindrome too. Each call takes off two letters,
one from each end, so, as with the dancers in the second lesson, there are two base cases: no letters left, and one
letter left, and both are palindromes. `letters.len() <= 1` catches both at once:

```rust
fn is_palindrome(letters: &[char]) -> bool {
    if letters.len() <= 1 {
        true
    } else if letters[0] != letters[letters.len() - 1] {
        false
    } else {
        is_palindrome(&letters[1..letters.len() - 1])
    }
}

fn main() {
    for word in ["level", "racecar", "rotor", "robot", "noon", "a"] {
        let letters: Vec<char> = word.chars().collect();
        println!("{word}: {}", is_palindrome(&letters));
    }
}
```

```console runnable
$ cargo run
   Compiling list_calls v0.1.0 (/home/learner/lab/recursion/list_calls)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.10s
     Running `target/debug/list_calls`
level: true
racecar: true
rotor: true
robot: false
noon: true
a: true
```

- `word.chars().collect()` from [[functions-as-values]] makes a `Vec<char>` of the word's characters, so each letter
  has an index, whatever bytes it takes in UTF-8 ([[text]]).
- `&letters[1..letters.len() - 1]` is the middle: from index 1, stopping before the last index.
- "robot" stops on the way down: `r` and `t` differ, so the answer is `false` with no more calls.

## Check yourself

What does this program print?

```rust
fn count(list: &[u32], wanted: u32) -> u32 {
    if list.is_empty() {
        0
    } else if list[0] == wanted {
        1 + count(&list[1..], wanted)
    } else {
        count(&list[1..], wanted)
    }
}

fn main() {
    println!("{}", count(&[3, 1, 3, 3, 2], 3));
}
```

```quiz
id: predict-count-threes
question: What does the program above print?
options:
  - text: "`3`"
    correct: true
  - text: "`1`"
    why: "Counting does not stop at the first match: the arm that matches still calls itself on the rest."
  - text: "`5`"
    why: "Only the items equal to `wanted` add 1. The 1 and the 2 go to the arm that adds nothing."
explain: "The 3s at index 0, 2 and 3 each add 1, and the empty list at the end adds 0."
```

What does this program print?

```rust
fn show(stops: &[&str]) {
    if !stops.is_empty() {
        show(&stops[1..]);
        println!("{}", stops[0]);
    }
}

fn main() {
    show(&["Leeds", "York", "Durham"]);
}
```

```quiz
id: predict-stops-backwards
question: What does the program above print?
options:
  - text: "`Durham`, `York`, `Leeds`, each on its own line"
    correct: true
  - text: "`Leeds`, `York`, `Durham`, each on its own line"
    why: "The `println!` is after the recursive call, so it runs on the way back up, as in the last lesson."
  - text: "Nothing, because the list ends empty"
    why: "The empty list prints nothing, but every call above it prints its first stop when it gets control back."
explain: "The deepest call with a stop in it has `[\"Durham\"]`, so Durham prints first. Recursion after the call reads a list backwards."
```

What does this program print?

```rust
fn main() {
    let one = [5];
    let rest = &one[1..];
    println!("{} {:?}", rest.len(), rest);
}
```

```quiz
id: predict-rest-of-one
question: What does the program above print?
options:
  - text: "`0 []`"
    correct: true
  - text: "It panics: index 1 is out of bounds"
    why: "A range may start at the length of the list: `1..` on a list of 1 is an empty slice, not an index."
  - text: "`1 [5]`"
    why: "`[1..]` starts after the first item, and a one-item list has nothing after it."
explain: "This is why `total(&prices[1..])` is safe on a list of one item: the rest is the empty list, the base case."
```

```command
id: calls-for-four-prices
question: "How many calls of `total` does `total(&[12, 7, 30, 5])` make in all, counting the first? Type the number."
accept: ["5"]
pattern: '^5$'
placeholder: a number
```

```quiz
id: why-the-search-stops
question: "`on_shelf(&[\"Emma\", \"Dune\", \"Matilda\"], \"Dune\")` makes how many calls of `on_shelf`?"
options:
  - text: "2"
    correct: true
  - text: "4"
    why: "That is how many calls it takes to reach the empty list. The search answers `true` as soon as the first book is `Dune`, with no more calls."
  - text: "3"
    why: "The call with `[\"Dune\", \"Matilda\"]` answers `true` without calling itself, so `Matilda` is never looked at."
explain: "A base case that answers when the item is found stops the search early: one call for Emma, one for Dune."
```

## Practice

**Prepare the sandbox for this task** makes the libraries `late_trains` and `highest` in `~/lab/recursion`, if they are
not there yet.

```task
id: late-trains
title: Late trains
goal: |
  `~/lab/recursion/late_trains` is a library with two functions over a day's train delays, in minutes, and both bodies are `todo!()`. Write them so that each calls itself on the rest of the list, with no loop and no iterator methods such as `iter`, `filter` or `all`:

  - `count_late(delays, limit)` returns how many delays are more than `limit`. For `[0, 12, 3, 25, 6]` with a limit of 5 it is 3, and a delay equal to the limit does not count.
  - `all_on_time(delays)` returns whether every delay is 0. `[0, 0, 0]` is on time and `[0, 2, 0]` is not, and an empty list is on time, because no train in it was late.
hints:
  - "`count_late` has the shape of `count_warm`: 0 for the empty list, then one arm that adds 1 and one that does not, each calling itself on `&delays[1..]`."
  - "`all_on_time` has the shape of `on_shelf` the other way round: `true` for the empty list, `false` as soon as `delays[0] != 0`, and otherwise the answer for the rest."
folder: /home/learner/lab/recursion/late_trains
setup: |
  @include shared/lists.sh
checks:
  - name: count_late counts the delays over the limit
    run: |
      sy-test /home/learner/lab/recursion/late_trains <<'RS'
      use late_trains::count_late;
      #[test]
      fn counts() {
          assert_eq!(count_late(&[0, 12, 3, 25, 6], 5), 3);
          assert_eq!(count_late(&[0, 12, 3, 25, 6], 25), 0);
          assert_eq!(count_late(&[7], 5), 1);
          assert_eq!(count_late(&[], 5), 0);
      }
      RS
    expect: ok
  - name: all_on_time is true only when every delay is 0
    run: |
      sy-test /home/learner/lab/recursion/late_trains <<'RS'
      use late_trains::all_on_time;
      #[test]
      fn on_time() {
          assert!(all_on_time(&[0, 0, 0]));
          assert!(all_on_time(&[]));
          assert!(!all_on_time(&[0, 2, 0]));
          assert!(!all_on_time(&[4]));
          assert!(!all_on_time(&[0, 0, 1]));
      }
      RS
    expect: ok
  - name: Both functions call themselves, with no loop and no iterator methods
    run: |
      @include shared/calls.sh
      selfcalls /home/learner/lab/recursion/late_trains/src/lib.rs count_late
      selfcalls /home/learner/lab/recursion/late_trains/src/lib.rs all_on_time
      loops /home/learner/lab/recursion/late_trains/src/lib.rs
      chains /home/learner/lab/recursion/late_trains/src/lib.rs
    match: '[1-9][0-9]*\n[1-9][0-9]*\n0\n0'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/recursion/late_trains
    expect: no warnings
solution: |
  cd /home/learner/lab/recursion/late_trains
  cat > src/lib.rs <<'RS'
  /// How many trains were more than `limit` minutes late. Each number in `delays` is one train's
  /// delay in minutes.
  pub fn count_late(delays: &[u32], limit: u32) -> u32 {
      if delays.is_empty() {
          0
      } else if delays[0] > limit {
          1 + count_late(&delays[1..], limit)
      } else {
          count_late(&delays[1..], limit)
      }
  }

  /// Whether every train left on time, with a delay of 0. An empty list is on time: no train in it
  /// was late.
  pub fn all_on_time(delays: &[u32]) -> bool {
      if delays.is_empty() {
          true
      } else if delays[0] != 0 {
          false
      } else {
          all_on_time(&delays[1..])
      }
  }
  RS
```

```task
id: highest-reading
title: The highest reading
goal: |
  `~/lab/recursion/highest` is a library whose `highest(readings)` should return the highest of a list of temperature readings, as `Some(reading)`, or `None` when the list is empty. Its body is `todo!()`. Write it so that it calls itself on the rest of the list, with no loop and no iterator, such as `readings.iter().max()`.

  Answer the three questions from the second lesson. The empty list has no highest reading. For a longer list, trust the call on the rest: it answers `None` when the rest is empty, so the first reading is the highest, or `Some` with the highest of the rest, to compare with the first. Readings can be below 0: the highest of `[-5, -2, -9]` is -2.
hints:
  - "Start with `if readings.is_empty() { return None; }`, then `match highest(&readings[1..])` with two arms, `None` and `Some(best)`."
  - "In the `Some(best)` arm, answer `Some(readings[0])` when `readings[0] > best`, and `Some(best)` otherwise."
folder: /home/learner/lab/recursion/highest
setup: |
  @include shared/lists.sh
checks:
  - name: An empty list has no highest reading, and one reading is the highest
    run: |
      sy-test /home/learner/lab/recursion/highest <<'RS'
      use highest::highest;
      #[test]
      fn short() {
          assert_eq!(highest(&[]), None);
          assert_eq!(highest(&[7]), Some(7));
          assert_eq!(highest(&[-3]), Some(-3));
      }
      RS
    expect: ok
  - name: The highest is found wherever it is, below 0 too
    run: |
      sy-test /home/learner/lab/recursion/highest <<'RS'
      use highest::highest;
      #[test]
      fn longer() {
          assert_eq!(highest(&[3, -2, 8, 1]), Some(8));
          assert_eq!(highest(&[8, 3, 1]), Some(8));
          assert_eq!(highest(&[1, 3, 8]), Some(8));
          assert_eq!(highest(&[-5, -2, -9]), Some(-2));
          assert_eq!(highest(&[4, 4]), Some(4));
      }
      RS
    expect: ok
  - name: highest calls itself, with no loop and no iterator methods
    run: |
      @include shared/calls.sh
      selfcalls /home/learner/lab/recursion/highest/src/lib.rs highest
      loops /home/learner/lab/recursion/highest/src/lib.rs
      chains /home/learner/lab/recursion/highest/src/lib.rs
    match: '[1-9][0-9]*\n0\n0'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/recursion/highest
    expect: no warnings
solution: |
  cd /home/learner/lab/recursion/highest
  cat > src/lib.rs <<'RS'
  /// The highest of the readings, or `None` when there are none.
  pub fn highest(readings: &[i32]) -> Option<i32> {
      if readings.is_empty() {
          return None;
      }
      match highest(&readings[1..]) {
          None => Some(readings[0]),
          Some(best) => {
              if readings[0] > best {
                  Some(readings[0])
              } else {
                  Some(best)
              }
          }
      }
  }
  RS
```

```mistakes
- **Forgetting the `&` on the rest.** `total(prices[1..])` is `error[E0308]: mismatched types`, with
  ``expected `&[u32]`, found `[u32]` `` and `help: consider borrowing here`. `prices[1..]` names the items themselves;
  `&prices[1..]` is the slice that lends them, which is what the function takes.
- **A base case of one item instead of none.** With `if prices.len() == 1 { prices[0] }` as the only base case, the
  empty list falls through to `prices[0]` and panics: `index out of bounds: the len is 0 but the index is 0`. Make the
  empty list the base case, so every list, empty or not, ends there.
- **Indexing before checking.** `prices[0]` above the `if prices.is_empty()` check panics the same way on the empty
  list. Check first, or use `split_first`, which cannot be got wrong.
- **Searching on after the answer is found.** A search whose matching arm still calls itself returns the right answer,
  but does work for nothing, and on a long list that adds up. Answer `true` in the arm that finds it.
- **Starting the highest at 0.** A version that compares with 0 instead of trusting the rest answers 0 for
  `[-5, -2, -9]`. The answer for one reading is that reading.
```

## Words from this lesson

- **empty list**: a list with no items; the base case of most recursion on lists.
- **first item**: `list[0]`, the item a recursive call on a list deals with itself.
- **the rest**: `&list[1..]`, the list without its first item, one item shorter, handed to the recursive call.
- **`split_first`**: the slice method that answers `None` for an empty slice and `Some((first, rest))` otherwise.
- **palindrome**: a word that reads the same backwards, such as "level".
