---
id: list-algorithms
title: Classic list algorithms
summary: "Five small algorithms that most list programs are built from, written by hand: the sum, the largest item, a count, a filter and a reverse. Trace each one, find where it starts, and try it on the awkward lists where bugs hide."
minutes: 35
objectives:
  - Write the sum, the largest item and a count of a list as a loop that carries one answer from turn to turn
  - Filter a list into a new vector, and reverse a list into a new one or in place with `swap`
  - Choose a starting value that cannot give a wrong answer, and test a list function on empty, one-item and all-negative lists
sources:
  - title: The Rust Programming Language, Removing Duplication by Extracting a Function
    url: https://doc.rust-lang.org/book/ch10-00-generics.html#removing-duplication-by-extracting-a-function
  - title: Primitive type slice, method swap
    url: https://doc.rust-lang.org/std/primitive.slice.html#method.swap
  - title: Primitive type slice, method reverse
    url: https://doc.rust-lang.org/std/primitive.slice.html#method.reverse
resources:
  - title: CS50x, Lecture 3 notes
    url: https://cs50.harvard.edu/x/notes/3/
    kind: article
    note: Harvard's beginner course on algorithms over lists, from searching to sorting, which builds on these patterns.
  - title: Exercism's Rust track
    url: https://exercism.org/tracks/rust
    kind: lab
    note: Many small list problems to practise these patterns on, with free feedback.
---

A weather station sends you a week of the lowest temperature of each night. You are asked for a summary: the total, the warmest night, how many nights froze, which ones they were, and the week newest first. Rust's library can already do some of these for you, and [[functions-as-values]] shows how. Writing them by hand first teaches the five patterns almost every list program is made of, and the searching and sorting of [[searching-and-sorting]] are built from them.

## One loop, one answer carried along

An algorithm, as in [[what-programming-is]], is a list of exact steps that solves a problem. Each of this lesson's algorithms is a loop over the list with one variable that carries the answer so far from turn to turn, like the running totals of [[repetition]]. What changes is where that variable starts and what each item does to it:

| Algorithm | Carries | Starts at | For each item |
| --- | --- | --- | --- |
| sum | the total so far | `0` | add the item |
| largest | the largest so far | the first item | keep the item if it is bigger |
| count | how many passed so far | `0` | add 1 if the item passes the test |
| filter | the items that passed so far | an empty vector | push the item if it passes |
| reverse | the reversed list so far | an empty vector | push items from the last to the first |

## Sum, largest and count

```rust
fn total(list: &[i32]) -> i32 {
    let mut sum = 0;
    for x in list {
        sum += x;
    }
    sum
}

fn largest(list: &[i32]) -> i32 {
    let mut best = list[0];
    for x in list {
        if *x > best {
            best = *x;
        }
    }
    best
}

fn count_below(list: &[i32], limit: i32) -> usize {
    let mut count = 0;
    for x in list {
        if *x < limit {
            count += 1;
        }
    }
    count
}

fn main() {
    // the lowest temperature of each night in one week, in degrees Celsius
    let nights = [4, -2, 0, -5, 1, -1, 6];

    println!("nights: {:?}", nights);
    println!("total: {}", total(&nights));
    println!("warmest night: {}", largest(&nights));
    println!("frosty nights: {}", count_below(&nights, 0));
}
```

```console
$ cargo run
   Compiling nights v0.1.0 (/home/learner/lab/lists/nights)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/nights`
nights: [4, -2, 0, -5, 1, -1, 6]
total: 3
warmest night: 6
frosty nights: 3
```

Each function takes a slice, `&[i32]`, so it works on any list, as in the slices lesson.

- `total` starts `sum` at 0 and adds every item. 4 - 2 + 0 - 5 + 1 - 1 + 6 is 3.
- `largest` starts `best` at the first item, then compares every item with it; a bigger one takes its place. `*x` is the number behind the reference `x`, as in the looping lesson.
- `count_below` starts `count` at 0 and adds 1 for each item below `limit`: -2, -5 and -1. Its answer is a `usize`, the type for counts, like `len()`.

Here is `largest` traced by hand in a state table, as in [[variables-and-state]], one row per turn:

```text
turn   x    best before   *x > best?   best after
  1     4        4            no            4
  2    -2        4            no            4
  3     0        4            no            4
  4    -5        4            no            4
  5     1        4            no            4
  6    -1        4            no            4
  7     6        4            yes           6
```

## Where the answer starts matters

Starting `best` at 0 looks harmless. It works for the week above, and fails for a cold one:

```rust
fn largest(list: &[i32]) -> i32 {
    let mut best = 0;
    for x in list {
        if *x > best {
            best = *x;
        }
    }
    best
}

fn main() {
    let autumn = [4, -2, 0, -5, 1, -1, 6];
    let winter = [-3, -8, -1, -6];
    println!("warmest autumn night: {}", largest(&autumn));
    println!("warmest winter night: {}", largest(&winter));
}
```

```console
$ cargo run
   Compiling nights v0.1.0 (/home/learner/lab/lists/nights)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/nights`
warmest autumn night: 6
warmest winter night: 0
```

No winter night was 0. Every item was below the starting value, so none replaced it, and the made-up start came back as the answer. A program like this runs without any error, and gives a wrong answer quietly. Start from a real item, the first, and the answer is always one of the items.

That raises one more question: what is the largest item of an empty list? There is none, and `list[0]` does not exist:

```rust
fn largest(list: &[i32]) -> i32 {
    let mut best = list[0];
    for x in list {
        if *x > best {
            best = *x;
        }
    }
    best
}

fn main() {
    let none_yet: [i32; 0] = [];
    println!("warmest: {}", largest(&none_yet));
}
```

```console
$ cargo run
   Compiling nights v0.1.0 (/home/learner/lab/lists/nights)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/nights`

thread 'main' (65223) panicked at src/main.rs:2:20:
index out of bounds: the len is 0 but the index is 0
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

For now, a function like `largest` should say in a comment that the list must not be empty, and its callers must keep that promise. [[enums-and-options]] gives it a better answer: return `None` when there is no largest item, as `last()` does.

## Filter: keep the items that pass a test

To **filter** a list is to make a new list of only the items that pass a test. The new vector starts empty and gets a push for each item that passes:

```rust
fn below(list: &[i32], limit: i32) -> Vec<i32> {
    let mut kept = Vec::new();
    for x in list {
        if *x < limit {
            kept.push(*x);
        }
    }
    kept
}

fn reversed(list: &[i32]) -> Vec<i32> {
    let mut out = Vec::new();
    for i in (0..list.len()).rev() {
        out.push(list[i]);
    }
    out
}

fn main() {
    let nights = [4, -2, 0, -5, 1, -1, 6];
    println!("frosty nights: {:?}", below(&nights, 0));
    println!("newest first: {:?}", reversed(&nights));
    println!("still in order: {:?}", nights);
}
```

```console
$ cargo run
   Compiling nights v0.1.0 (/home/learner/lab/lists/nights)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/nights`
frosty nights: [-2, -5, -1]
newest first: [6, -1, 1, -5, 0, -2, 4]
still in order: [4, -2, 0, -5, 1, -1, 6]
```

- `below` pushes `*x`, the number, so `kept` is a `Vec<i32>`, the type the function promises to return. The kept items stay in their original order.
- The function makes a new list and leaves the old one as it was, which the last line shows. The test is fixed inside the function, "below `limit`"; [[functions-as-values]] shows how to hand a function any test you like.

## Reverse

`reversed` above walks the indexes backwards with `(0..list.len()).rev()`, the backwards range from [[repetition]]: 6, 5, 4 and so on down to 0. It pushes `list[6]` first, so the last item becomes the first. Those indexes come from the length, so they can never be out of bounds.

A list can also be reversed **in place**, by changing the list itself instead of making a new one. `swap(i, j)` exchanges the items at two indexes. Swap the first item with the last, the second with the second to last, and stop at the middle:

```rust
fn main() {
    let mut queue = vec!["Ana", "Ben", "Cy", "Dee", "Eve"];
    let n = queue.len();
    for i in 0..n / 2 {
        queue.swap(i, n - 1 - i);
        println!("swapped {} and {}: {:?}", i, n - 1 - i, queue);
    }
}
```

```console
$ cargo run
   Compiling queue v0.1.0 (/home/learner/lab/lists/queue)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/queue`
swapped 0 and 4: ["Eve", "Ben", "Cy", "Dee", "Ana"]
swapped 1 and 3: ["Eve", "Dee", "Cy", "Ben", "Ana"]
```

```text
index:     0      1      2      3      4
start:    Ana    Ben    Cy     Dee    Eve
i = 0:    Eve    Ben    Cy     Dee    Ana      swap 0 and 4
i = 1:    Eve    Dee    Cy     Ben    Ana      swap 1 and 3
                        Cy stays in the middle
```

`n - 1 - i` is the partner of index `i` counted from the end: 4 for 0, 3 for 1. `n / 2` is 2 with the integer division of [[expressions-and-operators]], so the loop swaps two pairs, and Cy, in the middle, stays where it is. Nothing new is made, so this costs no extra memory; Rust's own `reverse()` method does exactly this.

## Try the awkward lists

The bug in `largest` hid until a list of negative numbers came along. The inputs at the edges of what a function accepts are called **edge cases**, and that is where bugs live. For every list function, try at least:

- an empty list, `[]`
- a list of one item
- a list where every item is the same
- a list of only negative numbers, or only numbers above the limit
- a list where the answer is the first item, and one where it is the last

[[testing]] turns these into tests that run every time you change the code.

## Check yourself

```rust
fn main() {
    let scores = [3, 9, 4, 12, 7];
    let mut best = scores[0];
    for s in scores {
        if s > best {
            best = s;
            println!("new best {}", best);
        }
    }
    println!("best {}", best);
}
```

```quiz
id: predict-new-best
question: "What does this program print? (Three lines.)"
options:
  - text: "`new best 9`, `new best 12`, `best 12`"
    correct: true
  - text: "`new best 3`, `new best 9`, `new best 12`"
    why: "`best` starts at 3, and 3 is not bigger than itself, so the first turn prints nothing. Then the last line prints `best 12`."
  - text: "`new best 9`, `new best 12`, `new best 7`"
    why: "7 is not bigger than 12, the best by then."
  - text: "`best 12` only"
    why: "The `println!` inside the `if` runs each time a bigger score is found."
explain: "Only 9 and 12 beat the best so far; 4 and 7 come after something bigger."
```

```rust
fn main() {
    let list = [1, 2, 3];
    let mut out = Vec::new();
    for i in (0..list.len() - 1).rev() {
        out.push(list[i]);
    }
    println!("{:?}", out);
}
```

```quiz
id: predict-reverse-off-by-one
question: What does this program print?
options:
  - text: "`[2, 1]`"
    correct: true
  - text: "`[3, 2, 1]`"
    why: "`0..list.len() - 1` is `0..2`, so index 2, the last item, is never visited."
  - text: "`[3, 2]`"
    why: "The range starts at the index 1 and goes down to 0: `list[1]`, then `list[0]`."
  - text: "It panics: index out of bounds"
    why: "Every index the range gives is 0 or 1, both inside the list."
explain: "The `- 1` cut off the last index. `(0..list.len()).rev()` visits all three."
```

```rust
fn main() {
    let marks = [55, 40, 70, 40, 90];
    let mut count = 0;
    let mut kept = Vec::new();
    for m in marks {
        if m >= 50 {
            count += 1;
        } else {
            kept.push(m);
        }
    }
    println!("{} {:?}", count, kept);
}
```

```quiz
id: predict-count-and-filter
question: What does this program print?
options:
  - text: "`3 [40, 40]`"
    correct: true
  - text: "`2 [55, 70, 90]`"
    why: "The count is of the marks at or above 50, and the vector keeps the others."
  - text: "`3 [40]`"
    why: "A filter keeps every item that passes, both 40s."
  - text: "`5 [40, 40]`"
    why: "Only three marks, 55, 70 and 90, add 1 to the count."
explain: "55, 70 and 90 are counted; the two 40s go into `kept`, in order."
```

```rust
fn main() {
    let mut v = vec![1, 2, 3, 4];
    let n = v.len();
    for i in 0..n {
        v.swap(i, n - 1 - i);
    }
    println!("{:?}", v);
}
```

```quiz
id: predict-swap-too-far
question: What does this program print?
options:
  - text: "`[1, 2, 3, 4]`"
    correct: true
  - text: "`[4, 3, 2, 1]`"
    why: "The loop goes past the middle: turns 2 and 3 swap the same pairs back."
  - text: "It panics: index out of bounds"
    why: "`n - 1 - i` runs 3, 2, 1, 0, all valid indexes."
  - text: "`[4, 2, 3, 1]`"
    why: "Every pair is swapped twice, not just the outer one."
explain: "Swapping each pair twice undoes the reverse. Stop at `n / 2`."
```

## Practice

Each task is a library, as in the vectors lesson: write the function in `src/lib.rs`, check it with `cargo build`, and the checks call it with their own lists, including the awkward ones above.

```task
id: fix-coldest
title: The coldest night
goal: |
  In `~/lab/lists/coldest`, `coldest(temps)` should give the lowest of some temperatures. It is right for a cold week, but `coldest(&[12, 15, 9, 11])` gives 0, a temperature that is not in the list. Fix where the answer starts, so it is right for any list that is not empty, with no warnings.
hints:
  - "Trace it by hand on `[12, 15, 9, 11]`: does any item ever replace the starting 0?"
  - "Start from a real temperature: the first one, `temps[0]`."
folder: /home/learner/lab/lists/coldest
setup: |
  @include shared/algorithms.sh
checks:
  - name: coldest is right for warm, cold and one-item lists
    run: |
      sy-test /home/learner/lab/lists/coldest <<'RS'
      use coldest::coldest;

      #[test]
      fn a_warm_week() {
          assert_eq!(coldest(&[12, 15, 9, 11]), 9);
          assert_eq!(coldest(&[2, 5, 1]), 1);
      }

      #[test]
      fn a_cold_week() {
          assert_eq!(coldest(&[-3, -8, -1]), -8);
      }

      #[test]
      fn awkward_lists() {
          assert_eq!(coldest(&[7]), 7);
          assert_eq!(coldest(&[4, 4, 4]), 4);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/lists/coldest
    expect: no warnings
solution: |
  cd /home/learner/lab/lists/coldest
  cat > src/lib.rs <<'RS'
  // The coldest (lowest) of some temperatures. The list is never empty.
  pub fn coldest(temps: &[i32]) -> i32 {
      let mut lowest = temps[0];
      for t in temps {
          if *t < lowest {
              lowest = *t;
          }
      }
      lowest
  }
  RS
  cargo build
```

```task
id: frosty-nights
title: Count and keep the frosty nights
goal: |
  `~/lab/lists/frost` has two functions to finish. `count_frosty(temps)` gives how many temperatures are below 0, and `frosty(temps)` gives a new vector of those temperatures, in the order they came. For `[4, -2, 0, -5, 1, -1, 6]`, `count_frosty` is 3 and `frosty` is `[-2, -5, -1]`. A night of exactly 0 is not frosty. Write both with a loop, with no warnings.
hints:
  - "Both loop over `temps` and test `*t < 0`."
  - "`count_frosty` adds 1 to a `mut` counter; `frosty` pushes `*t` onto a `mut` vector."
  - "Push `*t`, the number, not `t`, the reference, or the vector's type will not match."
folder: /home/learner/lab/lists/frost
setup: |
  @include shared/algorithms.sh
checks:
  - name: count_frosty counts the nights below 0
    run: |
      sy-test /home/learner/lab/lists/frost <<'RS'
      use frost::count_frosty;

      #[test]
      fn a_week() {
          assert_eq!(count_frosty(&[4, -2, 0, -5, 1, -1, 6]), 3);
      }

      #[test]
      fn awkward_lists() {
          assert_eq!(count_frosty(&[]), 0);
          assert_eq!(count_frosty(&[0, 0]), 0);
          assert_eq!(count_frosty(&[-1, -1]), 2);
      }
      RS
    expect: ok
  - name: frosty keeps the nights below 0, in order
    run: |
      sy-test /home/learner/lab/lists/frost <<'RS'
      use frost::frosty;

      #[test]
      fn a_week() {
          assert_eq!(frosty(&[4, -2, 0, -5, 1, -1, 6]), vec![-2, -5, -1]);
      }

      #[test]
      fn awkward_lists() {
          assert_eq!(frosty(&[3, 0]), Vec::<i32>::new());
          assert_eq!(frosty(&[-4]), vec![-4]);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/lists/frost
    expect: no warnings
solution: |
  cd /home/learner/lab/lists/frost
  cat > src/lib.rs <<'RS'
  // How many of the temperatures are below 0.
  pub fn count_frosty(temps: &[i32]) -> usize {
      let mut count = 0;
      for t in temps {
          if *t < 0 {
              count += 1;
          }
      }
      count
  }

  // The temperatures below 0, in the order they came.
  pub fn frosty(temps: &[i32]) -> Vec<i32> {
      let mut found = Vec::new();
      for t in temps {
          if *t < 0 {
              found.push(*t);
          }
      }
      found
  }
  RS
  cargo build
```

```task
id: reverse-by-hand
title: Newest first
goal: |
  In `~/lab/lists/reversed`, `reversed(list)` should give a new vector with the same items, last first: `reversed(&[1, 2, 3])` is `[3, 2, 1]`. Right now it copies them in the same order. Fix it by hand, by visiting the indexes from the last to the first, without Rust's `reverse()` method, and with no warnings.
hints:
  - "`(0..list.len()).rev()` gives the indexes from the last down to 0."
  - "Push `list[i]` for each of those indexes."
folder: /home/learner/lab/lists/reversed
setup: |
  @include shared/algorithms.sh
checks:
  - name: reversed puts the last item first
    run: |
      sy-test /home/learner/lab/lists/reversed <<'RS'
      use reversed::reversed;

      #[test]
      fn a_few_items() {
          assert_eq!(reversed(&[1, 2, 3]), vec![3, 2, 1]);
          assert_eq!(reversed(&[4, -2, 0, -5]), vec![-5, 0, -2, 4]);
      }

      #[test]
      fn awkward_lists() {
          assert_eq!(reversed(&[]), Vec::<i32>::new());
          assert_eq!(reversed(&[5]), vec![5]);
      }
      RS
    expect: ok
  - name: src/lib.rs does not call reverse()
    run: grep -c -F 'reverse()' /home/learner/lab/lists/reversed/src/lib.rs
    expect: "0"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/lists/reversed
    expect: no warnings
solution: |
  cd /home/learner/lab/lists/reversed
  cat > src/lib.rs <<'RS'
  // A new list with the same items, last first.
  pub fn reversed(list: &[i32]) -> Vec<i32> {
      let mut out = Vec::new();
      for i in (0..list.len()).rev() {
          out.push(list[i]);
      }
      out
  }
  RS
  cargo build
```

````mistakes Common mistakes in list algorithms
- **Starting the largest or smallest at 0.** It compiles, runs, and gives 0 for a list that has no 0 in it. Start from the first item.
- **Pushing the reference instead of the number.** In a `for x in list` over a slice, `kept.push(x)` makes a `Vec<&i32>`, and the function promised a `Vec<i32>`:

  ```text
  error[E0308]: mismatched types
   --> src/main.rs:8:5
    |
  1 | fn below(list: &[i32], limit: i32) -> Vec<i32> {
    |                                       -------- expected `Vec<i32>` because of return type
  ...
  5 |             kept.push(x);
    |             ----      - this argument has type `&i32`...
    |             |
    |             ... which causes `kept` to have type `Vec<&i32>`
  ...
  8 |     kept
    |     ^^^^ expected `Vec<i32>`, found `Vec<&i32>`
  ...
  help: consider dereferencing the borrow
    |
  5 |             kept.push(*x);
    |                       +
  ```
- **A range one short.** `0..list.len() - 1` misses the last item. A range already stops before its end, so `0..list.len()` is every index.
- **Swapping past the middle.** Reversing in place with `for i in 0..n` swaps every pair twice and leaves the list as it was. Stop at `n / 2`.
- **Forgetting the empty list.** `list[0]` on an empty list panics with `index out of bounds: the len is 0 but the index is 0`. Say in a comment that the list must not be empty, or handle it first.
````

## Words from this lesson

- **filter**: make a new list of only the items that pass a test.
- **in place**: changing a list itself instead of making a new one.
- **`swap(i, j)`**: exchanges the items at two indexes of a list.
- **edge case**: an input at the edge of what a function accepts, such as an empty list, where bugs tend to hide.
