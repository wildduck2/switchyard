---
id: common-growth-rates
title: Common growth rates
summary: "Five growth rates describe almost every program you will write: O(1), O(log n), O(n), O(n log n) and O(n²). This lesson shows each one in code you have met, puts them side by side for a million items, and then shows the two that are out of reach, O(2ⁿ) and O(n!), where adding one item doubles the work or worse."
minutes: 40
objectives:
  - Recognize O(1), O(log n), O(n), O(n log n) and O(n²) from the shape of a function's loops
  - Say what a logarithm is as the number of halvings, and why binary search needs only about 20 steps for a million items
  - Explain why trying every choice, O(2ⁿ), or every order, O(n!), is out of reach for more than a few dozen items
  - Find the hidden O(n²) in a loop that calls an O(n) function, and remove it
sources:
  - title: Hello Algo, Time complexity (common complexity classes)
    url: https://www.hello-algo.com/en/chapter_computational_complexity/time_complexity/
  - title: The standard library, slice::sort (its time complexity)
    url: https://doc.rust-lang.org/std/primitive.slice.html#method.sort
  - title: The Clay Mathematics Institute, P vs NP
    url: https://www.claymath.org/millennium/p-vs-np/
resources:
  - title: Wikipedia, Knapsack problem
    url: https://en.wikipedia.org/wiki/Knapsack_problem
    kind: article
    note: The packing problem of this lesson, and the cleverer methods people use when the choices are too many to try.
  - title: Wikipedia, Travelling salesman problem
    url: https://en.wikipedia.org/wiki/Travelling_salesman_problem
    kind: article
    note: The most famous problem where trying every order is hopeless, and what is done instead.
  - title: The standard library, the u64 type (ilog2 and ilog10)
    url: https://doc.rust-lang.org/std/primitive.u64.html#method.ilog2
    kind: reference
    note: Whole-number logarithms built in, for when you need the number of halvings without writing the loop.
---

## Five shapes

A city has a million people. A program that does one thing per person finishes in a blink. A program that compares
every person with every other person makes about 500 billion comparisons and runs for minutes. A program that tries
every way of splitting them into two teams would not finish before the sun burns out. Almost every program you will
write falls into one of five growth rates, and once you can spot them in code, you can tell which kind you are
writing before you run it.

## Side by side

Here are the step counts of the five for growing n. `log2()` is a method of `f64` that gives the **logarithm**, which
the section on O(log n) explains:

```rust
fn main() {
    println!("{:>9} {:>6} {:>10} {:>12} {:>16}", "n", "log n", "n", "n log n", "n²");
    for n in [10.0_f64, 100.0, 1_000.0, 1_000_000.0] {
        let log = n.log2();
        println!("{n:>9} {log:>6.0} {n:>10} {:>12.0} {:>16}", n * log, n * n);
    }
}
```

```console
$ cargo run
   Compiling growth v0.1.0 (/home/learner/lab/efficiency/growth)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/growth`
        n  log n          n      n log n               n²
       10      3         10           33              100
      100      7        100          664            10000
     1000     10       1000         9966          1000000
  1000000     20    1000000     19931569    1000000000000
```

`{log:>6.0}` prints the logarithm with no decimals, rounded. O(1) is not in the table because its column would say
the same number in every row. For a million items, an O(log n) function takes about 20 steps, O(n) a million,
O(n log n) about 20 million, and O(n²) a million million. A computer does very roughly a billion simple steps a
second, so the first four finish in well under a second, and O(n²) takes minutes.

## O(1): constant

The steps do not depend on n. Reading `readings[i]` from a `Vec`, `readings.len()`, a calculation such as the
handshake formula of the lesson Big-O, and looking up a key in a `HashMap`, which [[maps-and-sets]] showed takes
about one step whatever its size.

## O(log n): halving

A **logarithm**, here, answers one question: how many times can you cut n in half before you reach 1? That number is
written **log n**. Cutting 8 in half gives 4, 2, 1: three halvings, so log 8 is 3. Each time n doubles, log n grows by
just one.

```rust
// how many times n can be cut in half, keeping the whole part, before it reaches 1
fn halvings(n: u64) -> u32 {
    let mut left = n;
    let mut steps = 0;
    while left > 1 {
        left /= 2;
        steps += 1;
    }
    steps
}

fn main() {
    for n in [8, 1_000, 1_000_000, 1_000_000_000] {
        println!("{n:>13}: {:>2} halvings", halvings(n));
    }
}
```

```console
$ cargo run
   Compiling halving v0.1.0 (/home/learner/lab/efficiency/halving)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/halving`
            8:  3 halvings
         1000:  9 halvings
      1000000: 19 halvings
   1000000000: 29 halvings
```

`left /= 2` divides by 2 and keeps the whole part, as in [[expressions-and-operators]], so 1,000 goes 500, 250, 125,
62, 31, 15, 7, 3, 1: nine halvings. A billion takes only 29. A loop like this one is **O(log n)**, said "O of log n",
and its growth is called **logarithmic** time.

That is binary search from [[searching-and-sorting]]: each comparison throws away half of the sorted list that is
left, so a list of a million names needs about 20 comparisons, and a billion about 30. Any loop that cuts what is left
by a fixed fraction each turn is O(log n). Cutting by 10 instead of 2, as when you count the digits of a number,
takes fewer turns, but only by a constant factor, so it is still O(log n): Big-O does not care which number you
divide by.

## O(n): one pass

One loop over the input, a fixed amount of work per item: the search of the lesson Counting steps, a sum, the largest
item, a count. Doubling the input doubles the work. Most programs that read their input once are O(n), and you cannot
do much better when every item has to be looked at.

## O(n log n): sorting

Good sorting algorithms are **O(n log n)**: the merge sort of [[searching-and-sorting]] splits the list in half again
and again, log n levels deep, and merges all n items at every level. Rust's own `sort` is O(n log n) too, and you can
watch it: `sort_by` sorts with a closure, from [[functions-as-values]], that compares two items, and this one counts
each time it is called. `a.cmp(b)` compares `a` with `b` and says which comes first.

```rust
fn main() {
    for n in [1_000, 2_000, 4_000, 8_000] {
        // n different scores below 10,007, in a mixed-up order
        let mut scores: Vec<u32> = (0..n).map(|k| k * 4_219 % 10_007).collect();

        let mut comparisons = 0;
        scores.sort_by(|a, b| {
            comparisons += 1;
            a.cmp(b)
        });

        let n_log_n = n as f64 * (n as f64).log2();
        println!("n = {n}: {comparisons} comparisons, n log n = {n_log_n:.0}, n² = {}", n * n);
    }
}
```

```console
$ cargo run
   Compiling sort_count v0.1.0 (/home/learner/lab/efficiency/sort_count)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/sort_count`
n = 1000: 10635 comparisons, n log n = 9966, n² = 1000000
n = 2000: 23536 comparisons, n log n = 21932, n² = 4000000
n = 4000: 50632 comparisons, n log n = 47863, n² = 16000000
n = 8000: 112144 comparisons, n log n = 103726, n² = 64000000
```

The comparisons stay close to n log n, a little over twice as many each time n doubles, and far below n², which is
what selection sort would make. O(n log n) is only slightly worse than O(n), which is why "sort it first" is so often a
good first step.

## O(n²): every pair

A loop over the input inside another loop over the input: the all-pairs check, selection sort, insertion sort on a
list in reverse order. Doubling n multiplies the work by four. It is fine for a few thousand items and painful for a
million. The most common way to write one by accident is a call inside a loop that hides a loop of its own, such as
`contains` on a `Vec`, or a function that adds up the whole list, called once for every item. This lesson's second
task has one.

Three loops inside each other give **O(n³)**, **cubic** time, such as checking every three numbers in a list to see
whether they add up to zero. O(n), O(n²), O(n³) and every other power of n are together called **polynomial** time.

## Out of reach: O(2ⁿ) and O(n!)

Some problems seem to need every choice tried. You are packing for a hike and can carry 3 kg: which things do you
take to carry as much as you can? Each thing is either packed or left behind, so with n things there are
2 × 2 × ... × 2 = **2ⁿ** ways to choose. This program, which uses recursion from [[recursion]], tries every one of
them and counts:

```rust
// The heaviest load of some of `weights` that is at most `limit`, found by trying every
// choice: each item is either left out or packed. `tries` counts the finished choices.
fn best_load(weights: &[u32], limit: u32, load: u32, tries: &mut u64) -> u32 {
    if weights.is_empty() {
        *tries += 1;
        if load <= limit {
            return load;
        }
        return 0;
    }
    let rest = &weights[1..];
    let without = best_load(rest, limit, load, tries);
    let with = best_load(rest, limit, load + weights[0], tries);
    if with > without { with } else { without }
}

fn main() {
    // the weights of the things you could take on a hike, in grams
    let kit = [900, 450, 1200, 300, 650, 800, 150, 700, 1100, 500,
               350, 950, 250, 600, 1000, 400, 850, 200, 750, 550];
    for n in [5, 10, 15, 20] {
        let mut tries = 0;
        let best = best_load(&kit[..n], 3000, 0, &mut tries);
        println!("{n:>2} items: best load {best} g, {tries:>7} choices tried");
    }
}
```

```console
$ cargo run
   Compiling backpack v0.1.0 (/home/learner/lab/efficiency/backpack)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/backpack`
 5 items: best load 2850 g,      32 choices tried
10 items: best load 3000 g,    1024 choices tried
15 items: best load 3000 g,   32768 choices tried
20 items: best load 3000 g, 1048576 choices tried
```

- Each call decides about the first item: once without it, once with it, each time handing the rest of the list to
  another call. When no items are left, one whole choice has been made, and `tries` goes up.
- `tries: &mut u64` lends the counter to every call, a mutable borrow from [[memory-and-ownership]], so they all add
  to the same one; `*tries += 1` changes the counter itself.
- `&kit[..n]` is the first n items, a slice from [[lists]].
- Five more items multiply the tries by 32. Each single extra item doubles them. That is **O(2ⁿ)**, **exponential**
  time.

Worse still is trying every **order**. A delivery van has n addresses to visit and wants the shortest round trip.
There are n choices for the first stop, n - 1 for the second, and so on: n × (n - 1) × ... × 1 orders, a number
written **n!** and called "n factorial". Trying them all is **O(n!)**.

How long do 2ⁿ and n! steps take, at a billion steps a second? This program works it out, and `format!` from
[[text]] builds each answer:

```rust
// how long a number of steps takes at a billion steps a second
fn how_long(steps: f64) -> String {
    let seconds = steps / 1e9;
    let days = seconds / (24.0 * 3600.0);
    let years = days / 365.0;
    if seconds < 1.0 {
        String::from("under a second")
    } else if seconds < 60.0 {
        format!("{seconds:.1} seconds")
    } else if seconds < 3600.0 {
        format!("{:.0} minutes", seconds / 60.0)
    } else if days < 365.0 {
        format!("{days:.0} days")
    } else if years < 1e6 {
        format!("{years:.0} years")
    } else {
        format!("{years:.0e} years")
    }
}

fn main() {
    println!("{:>3} {:>16} {:>16}", "n", "2ⁿ steps", "n! steps");
    let mut power = 1.0; // 2 to the power n: 2 times 2 times ... n times
    let mut factorial = 1.0; // n!: 1 times 2 times ... times n
    for n in 1..=60 {
        power *= 2.0;
        factorial *= n as f64;
        if n % 10 == 0 {
            println!("{n:>3} {:>16} {:>16}", how_long(power), how_long(factorial));
        }
    }
}
```

```console
$ cargo run
   Compiling exponential v0.1.0 (/home/learner/lab/efficiency/exponential)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/exponential`
  n         2ⁿ steps         n! steps
 10   under a second   under a second
 20   under a second         77 years
 30      1.1 seconds       8e15 years
 40       18 minutes       3e31 years
 50          13 days       1e48 years
 60         37 years       3e65 years
```

`1e9` is a billion written the short way, 1 followed by 9 zeros, and `{:.0e}` prints a number that way too: `8e15`
years is 8 followed by 15 zeros, about half a million times the age of the universe. Packing 60 things by trying every
choice takes 37 years; a delivery round of 20 addresses by trying every order takes 77. A computer a thousand times
faster would only move each row's limit a little: for 2ⁿ, ten more items.

Problems like these are called **intractable** when nobody knows a way to solve them that is not exponential. Computer
scientists sort problems into classes: **P** is the problems a computer can solve in polynomial time, and **NP** is the
problems whose answers can at least be *checked* in polynomial time, such as "is this packing under 3 kg and over 2.9
kg?". Packing and the delivery round, asked as yes-or-no questions like that one, are in NP. Whether every NP
problem is also in P is the most famous open question in computer science, with a million-dollar prize. In practice,
programmers solve such problems with shortcuts that find a good answer rather than the best one, which a course on
algorithms teaches.

## Telling them apart in code

| the shape of the code | growth | example |
| --- | --- | --- |
| no loop over the input | O(1) | `v[i]`, `v.len()`, a formula, a `HashMap` lookup |
| a loop that halves what is left | O(log n) | binary search, counting halvings or digits |
| one loop over the input | O(n) | a search, a sum, the largest item |
| split in halves, then a pass over all n at each level | O(n log n) | merge sort, `sort` |
| a loop inside a loop | O(n²) | all pairs, selection sort, `contains` inside a loop |
| try both choices for each item | O(2ⁿ) | every subset, packing by trying everything |
| try every order | O(n!) | every route through n places |

## Check yourself

Read each program and work out what it prints before you pick an answer. `halvings` and `best_load` are the
functions from this lesson.

```rust
println!("{} {} {}", halvings(63), halvings(64), halvings(1_000_000_000_000));
```

```quiz
id: predict-halvings
question: What does the line above print?
options:
  - text: "`5 6 39`"
    correct: true
  - text: "`6 6 39`"
    why: "63 goes 31, 15, 7, 3, 1: five halvings. 64 is a power of 2 and takes one more."
  - text: "`5 6 40`"
    why: "A million million is a thousand times a billion, and a thousand is about 10 halvings: 29 + 10 = 39."
explain: "Each halving keeps the whole part. A thousand times the number adds only about 10 halvings, because 2 to the 10th is 1024."
```

```rust
let n = 100;
let mut k = 1;
let mut steps = 0;
while k < n {
    k *= 2;
    steps += 1;
}
println!("{steps} {k}");
```

```quiz
id: predict-doubling-loop
question: What does the program above print, and what is its growth rate?
options:
  - text: "`7 128`, and it is O(log n)"
    correct: true
  - text: "`100 100`, and it is O(n)"
    why: "`k` doubles each turn, 1, 2, 4 and so on, rather than going up by one."
  - text: "`6 64`, and it is O(log n)"
    why: "64 is still below 100, so the loop runs once more, to 128."
explain: "Doubling up from 1 to n takes as many turns as halving down from n to 1: about log n."
```

```rust
let n = 8;
let mut steps = 0;
for _ in 0..n {
    let mut k = n;
    while k > 1 {
        k /= 2;
        steps += 1;
    }
}
println!("{steps}");
```

```quiz
id: predict-n-log-n
question: What does the program above print, and what is its growth rate?
options:
  - text: "`24`, and it is O(n log n)"
    correct: true
  - text: "`64`, and it is O(n²)"
    why: "The inner loop halves `k`, so it runs log 8 = 3 times, not 8 times."
  - text: "`3`, and it is O(log n)"
    why: "The halving loop runs once for each of the 8 turns of the outer loop."
explain: "8 turns of the outer loop, each with 3 halvings: n × log n = 8 × 3 = 24."
```

```rust
let mut tries = 0;
let best = best_load(&[300, 500, 400, 900], 1000, 0, &mut tries);
println!("{best} {tries}");
```

```quiz
id: predict-backpack
question: What does the program above print?
options:
  - text: "`900 16`"
    correct: true
  - text: "`800 16`"
    why: "500 + 400 is 900, and so is 900 alone, both within 1000."
  - text: "`900 4`"
    why: "With 4 items there are 2 × 2 × 2 × 2 = 16 ways to choose, and every one is tried."
explain: "The best load within 1000 g is 900 g, and trying every choice of 4 items makes 2⁴ = 16 tries."
```

```quiz
id: name-the-growth
question: "A function loops over a list of n prices, and for each price it calls `sort` on a copy of the whole list. What is its growth rate?"
options:
  - text: O(n² log n)
    correct: true
  - text: O(n log n)
    why: That is one sort. Here there are n sorts, one for each price.
  - text: O(n)
    why: "The loop is O(n), but each turn calls something that is O(n log n) by itself."
explain: "n turns, each with an O(n log n) sort: n × n log n. Sorting once, before the loop, would make it O(n log n)."
```

```quiz
id: why-exponential-hopeless
question: A program that tries every choice of 40 items takes 18 minutes. About how long would 41 items take?
options:
  - text: About 36 minutes
    correct: true
  - text: About 18 and a half minutes
    why: "One more item doubles the number of choices: every old choice, with the new item and without it."
  - text: About 18 hours
    why: "That would be a thousand times as long. One more item only doubles it, and ten more multiply it by about a thousand."
explain: "O(2ⁿ): each extra item doubles the work. Ten more items would take about 13 days, as the table shows."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their packages in `~/lab/efficiency`, if they are not
there: `log_steps` and `above_average`.

```task
id: halvings-and-digits
title: Two O(log n) loops
goal: |
  `~/lab/efficiency/log_steps` is a library project. Replace both `todo!(...)`s with a loop that cuts the number down
  each turn:

  - `halvings(n)` returns how many times `n` can be cut in half, keeping the whole part, before it reaches 1:
    `halvings(1000)` is 9, and `halvings(0)` and `halvings(1)` are 0.
  - `digits(n)` returns how many digits `n` has in decimal: `digits(7)` is 1, `digits(1_000_000)` is 7, and
    `digits(0)` is 1.

  Both must work up to `u64::MAX`, the largest `u64`, without overflowing: `halvings(u64::MAX)` is 63 and
  `digits(u64::MAX)` is 20.
hints:
  - "`halvings` is the function from the lesson: a `while` loop that divides a copy of `n` by 2 while it is above 1."
  - "For `digits`, divide by 10 instead, and count the turns while the number is 10 or more. Start the count at 1, since every number has at least one digit."
  - "Dividing never overflows; multiplying up to `n` can, so divide down rather than multiply up."
folder: /home/learner/lab/efficiency/log_steps
setup: |
  @include shared/growth.sh
checks:
  - name: halvings counts the halvings down to 1
    run: |
      sy-test /home/learner/lab/efficiency/log_steps <<'RS'
      use log_steps::halvings;
      #[test]
      fn halves() {
          assert_eq!(halvings(0), 0);
          assert_eq!(halvings(1), 0);
          assert_eq!(halvings(2), 1);
          assert_eq!(halvings(3), 1);
          assert_eq!(halvings(8), 3);
          assert_eq!(halvings(1000), 9);
          assert_eq!(halvings(1_000_000), 19);
          assert_eq!(halvings(u64::MAX), 63);
      }
      RS
    expect: ok
  - name: digits counts the decimal digits
    run: |
      sy-test /home/learner/lab/efficiency/log_steps <<'RS'
      use log_steps::digits;
      #[test]
      fn counts() {
          assert_eq!(digits(0), 1);
          assert_eq!(digits(7), 1);
          assert_eq!(digits(10), 2);
          assert_eq!(digits(99), 2);
          assert_eq!(digits(100), 3);
          assert_eq!(digits(1_000_000), 7);
          assert_eq!(digits(u64::MAX), 20);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/efficiency/log_steps
    expect: no warnings
solution: |
  cd /home/learner/lab/efficiency/log_steps
  cat > src/lib.rs <<'RS'
  // How many times `n` can be cut in half, keeping only the whole part, before it reaches 1.
  // 0 and 1 cannot be halved at all.
  pub fn halvings(n: u64) -> u32 {
      let mut left = n;
      let mut steps = 0;
      while left > 1 {
          left /= 2;
          steps += 1;
      }
      steps
  }

  // How many digits `n` has when written in decimal. 0 has one digit.
  pub fn digits(n: u64) -> u32 {
      let mut left = n;
      let mut count = 1;
      while left >= 10 {
          left /= 10;
          count += 1;
      }
      count
  }
  RS
```

```task
id: above-average-fast
title: Work out the average once
goal: |
  `~/lab/efficiency/above_average` is a library project whose `count_above_average(readings)` counts the readings that
  are above the average of all of them. It gives the right answers, but it calls `average(readings)`, a loop over every
  reading, once for every reading: O(n²). For 300,000 readings that is 90 billion additions. Make it O(n), so that it
  answers for 300,000 readings in a moment, with the same answers and no warnings.
hints:
  - "Which value is the same on every turn of the loop in `count_above_average`?"
  - "Work out `let avg = average(readings);` once, before the loop, and compare each reading with `avg`."
folder: /home/learner/lab/efficiency/above_average
setup: |
  @include shared/growth.sh
checks:
  - name: count_above_average gives the right counts
    run: |
      sy-test /home/learner/lab/efficiency/above_average <<'RS'
      use above_average::count_above_average;
      #[test]
      fn counts() {
          assert_eq!(count_above_average(&[1, 2, 3, 4]), 2);
          assert_eq!(count_above_average(&[5, 5, 5]), 0);
          assert_eq!(count_above_average(&[-3, 0, 9]), 1);
          assert_eq!(count_above_average(&[]), 0);
      }
      RS
    expect: ok
  - name: count_above_average answers for 300,000 readings within 2 seconds
    run: |
      sy-test /home/learner/lab/efficiency/above_average <<'RS'
      use above_average::count_above_average;
      use std::sync::mpsc;
      use std::thread;
      use std::time::Duration;
      #[test]
      fn many_readings() {
          let readings: Vec<i32> = (0..300_000).collect();
          let (tx, rx) = mpsc::channel();
          thread::spawn(move || {
              let _ = tx.send(count_above_average(&readings));
          });
          let got = rx
              .recv_timeout(Duration::from_secs(2))
              .expect("300,000 readings took more than 2 seconds: is the average still worked out inside the loop?");
          assert_eq!(got, 150_000);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/efficiency/above_average
    expect: no warnings
solution: |
  cd /home/learner/lab/efficiency/above_average
  cat > src/lib.rs <<'RS'
  // The average of the readings, or 0.0 when there are none.
  fn average(readings: &[i32]) -> f64 {
      if readings.is_empty() {
          return 0.0;
      }
      let mut sum = 0.0;
      for r in readings {
          sum += *r as f64;
      }
      sum / readings.len() as f64
  }

  // How many readings are above the average of all the readings. The average is the same for
  // every reading, so it is worked out once.
  pub fn count_above_average(readings: &[i32]) -> usize {
      let avg = average(readings);
      let mut count = 0;
      for r in readings {
          if *r as f64 > avg {
              count += 1;
          }
      }
      count
  }
  RS
```

```mistakes
- **`log2` on a whole number.** `books.log2()` with `books` a `u64` gives
  ``error[E0599]: no method named `log2` found for type `u64` in the current scope``, with the help
  ``there is a method `ilog2` with a similar name``. `log2` is for decimals; whole numbers have `ilog2`, which rounds
  down.
- **`ilog2` of 0.** There is no number of halvings that takes 0 to 1, so `0_u64.ilog2()` panics:
  `argument of integer logarithm must be positive`. Your own loop can choose an answer for 0 instead.
- **A power of a bare number.** `let choices = 2.pow(20);` gives
  ``error[E0689]: can't call method `pow` on ambiguous numeric type `{integer}` ``. Rust needs to know which kind of
  number 2 is before it can call a method on it: write `2_u64.pow(20)`.
- **Repeating the same work in a loop.** Calling a function that loops over the whole list on every turn of a loop over
  the list turns O(n) into O(n²). If its answer is the same on every turn, work it out once, before the loop.
```

## Words from this lesson

- **logarithm (log n)**: how many times n can be cut in half before it reaches 1; it grows by one each time n doubles.
- **O(log n)**: logarithmic time; a loop that halves what is left each turn, such as binary search.
- **O(n log n)**: the growth of good sorting algorithms, a little more than O(n).
- **O(n³)**: cubic time; three loops over the input inside each other.
- **polynomial time**: O(n), O(n²), O(n³) or any other power of n.
- **exponential time, O(2ⁿ)**: each extra item doubles the work, as when every choice is tried.
- **factorial (n!)**: n × (n - 1) × ... × 1, the number of orders of n things; O(n!) is trying every order.
- **intractable**: a problem with no known way to solve it that is faster than exponential.
- **P and NP**: the problems that can be solved in polynomial time, and those whose answers can be checked in
  polynomial time; whether they are the same is an open question.
