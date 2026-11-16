---
id: choosing-by-cost
title: Choosing by cost
summary: "The best algorithm depends on the size of the problem. This lesson turns growth rates into a budget of what fits in a second, solves one problem three ways and times them, and shows three strategies worth knowing by name: sort first, take the greedy choice, and keep a table of answers already worked out."
minutes: 40
objectives:
  - Estimate whether an algorithm is fast enough from its growth rate and the largest n it will meet
  - Choose between all pairs, sorting first and a set for one problem, from the size of the input and the memory to spare
  - Describe transform-and-conquer, greedy and dynamic programming with one example each, and say when a greedy choice can be wrong
  - Keep a table of answers to turn an exponential recursion into an O(n) loop
sources:
  - title: The standard library, std::collections (When Should You Use Which Collection?)
    url: https://doc.rust-lang.org/std/collections/index.html#when-should-you-use-which-collection
  - title: Hello Algo, Search algorithms revisited
    url: https://www.hello-algo.com/en/chapter_searching/searching_algorithm_revisited/
  - title: Wikipedia, Change-making problem
    url: https://en.wikipedia.org/wiki/Change-making_problem
resources:
  - title: Wikipedia, Dynamic programming
    url: https://en.wikipedia.org/wiki/Dynamic_programming
    kind: article
    note: Where the name comes from, and many more problems solved by keeping a table of smaller answers.
  - title: Wikipedia, Greedy algorithm
    url: https://en.wikipedia.org/wiki/Greedy_algorithm
    kind: article
    note: Problems where taking the best-looking step every time is right, and problems where it is not.
  - title: The Rust Performance Book
    url: https://nnethercote.github.io/perf-book/
    kind: book
    note: What to try when you have measured, found the slow part, and the right algorithm is already in place.
---

## Fifty, fifty thousand, fifty million

A village fun run has 50 runners, a city marathon 50,000, and a country's register of race results 50 million. All
three ask the same question: has any bib number been given out twice? For 50 runners, the simplest program you can
write is the right one. For 50,000, the all-pairs check makes more than a billion comparisons. For 50 million, even
some of the good programs need more memory than you might have. There is no single best algorithm, only the best one
for a size, so the first question when you choose is always: **how big is n, now and later?**

## A budget of one second

A release build does very roughly a billion simple steps a second, as the doubling experiment of the lesson Measuring
time suggested. So you can turn a growth rate into the largest n that fits in about a second:

| growth | the largest n in about a second | for example |
| --- | --- | --- |
| O(log n) | any n you can store | binary search |
| O(n) | about a billion | one pass over the input |
| O(n log n) | about 40 million | sorting |
| O(n²) | about 30,000 | all pairs |
| O(n³) | about 1,000 | all triples |
| O(2ⁿ) | about 30 | every choice |
| O(n!) | about 12 | every order |

Treat these as a first guess, good to within ten times either way, and then measure. Two more questions change the
budget. **How often does it run?** A report made once a month can take a minute; a lookup on every click of a website
has to take a millisecond. **What else does it cost?** Memory, and your time: a fast algorithm that is hard to get right
is a bad choice for 50 runners.

## One problem, three ways

Here is the bib question answered three ways, timed on lists where no bib repeats, so that every way has to look at
everything:

```rust
use std::collections::HashSet;
use std::time::Instant;

// compares every pair: O(n²) time, no extra memory
fn repeat_by_pairs(bibs: &[u32]) -> bool {
    for i in 0..bibs.len() {
        for j in i + 1..bibs.len() {
            if bibs[i] == bibs[j] {
                return true;
            }
        }
    }
    false
}

// sorts a copy, then a repeat sits next to itself: O(n log n) time, a copy of the list
fn repeat_by_sorting(bibs: &[u32]) -> bool {
    let mut sorted = bibs.to_vec();
    sorted.sort();
    for i in 1..sorted.len() {
        if sorted[i - 1] == sorted[i] {
            return true;
        }
    }
    false
}

// remembers every bib seen so far: O(n) time, a set as big as the list
fn repeat_by_set(bibs: &[u32]) -> bool {
    let mut seen = HashSet::new();
    for bib in bibs {
        if !seen.insert(*bib) {
            return true;
        }
    }
    false
}

fn main() {
    for n in [1_000, 10_000, 100_000] {
        // every bib different, so each way has to look at everything; the order is mixed up
        let bibs: Vec<u32> = (0..n).map(|k| k * 7_919 % n).collect();

        let start = Instant::now();
        let a = repeat_by_pairs(&bibs);
        let pairs = start.elapsed();

        let start = Instant::now();
        let b = repeat_by_sorting(&bibs);
        let sorting = start.elapsed();

        let start = Instant::now();
        let c = repeat_by_set(&bibs);
        let set = start.elapsed();

        println!("n = {n:>6} ({a} {b} {c}): pairs {pairs:>9.2?}  sorting {sorting:>9.2?}  set {set:>9.2?}");
    }
}
```

```console
$ cargo run --release
   Compiling repeats v0.1.0 (/home/learner/lab/efficiency/repeats)
    Finished `release` profile [optimized] target(s) in 0.36s
     Running `target/release/repeats`
n =   1000 (false false false): pairs  279.70µs  sorting   36.51µs  set   74.92µs
n =  10000 (false false false): pairs   22.17ms  sorting  291.03µs  set  396.14µs
n = 100000 (false false false): pairs     1.97s  sorting    1.87ms  set    2.82ms
```

- `k * 7_919 % n` puts the numbers 0 to n - 1 in a mixed-up order: 7,919 shares no factor with n, so no number comes
  out twice. All three ways agree: `false false false`.
- `repeat_by_sorting` uses `to_vec()` to sort a copy, so the caller's list keeps its order. After sorting, equal bibs
  are next to each other, so one pass comparing neighbours finds any repeat.
- `seen.insert(*bib)` returns `false` when the bib was already in the set, as the lesson What collections cost showed.

What the numbers say:

- **For 1,000 runners, all three take under a millisecond.** Any of them is fine; the all-pairs check is the easiest to
  read and needs no extra memory.
- **For 100,000, all pairs takes about two seconds**, nearly a hundred times as long as for 10,000: O(n²). The other
  two take a couple of milliseconds.
- **Sorting beat the set**, even though O(n log n) grows faster than O(n). Big-O hides constant factors, and sorting a
  list of numbers that sit side by side in memory is very fast work for a processor, while every set insert computes a
  hash and jumps to a bucket. Big-O says the set must pull ahead for some big enough n, because log n keeps growing,
  but at these sizes it has not. This is why you measure.

And memory: all pairs needs O(1) extra, the sorting way a copy of the list, O(n), or nothing extra if you are allowed
to sort the list itself, and the set O(n) with a bigger constant. With 50 million bibs and little memory to spare, sort
in place. If the program must also say *which* bib repeats first, in the order they were given out, the set is the
natural choice, as this lesson's first task shows.

## Questions to ask before you choose

1. **How big is n now, and how big can it get?** Check the budget table.
2. **How often does the code run?** Once, or a million times a day?
3. **Which operations happen most?** Lookups want a set or a map; adding at the end wants a `Vec`; things in order want
   a `BTreeMap` or a sorted `Vec`.
4. **How much memory is there?** A set or a table of answers trades memory for time.
5. **Is the simple way fast enough?** If n stays small, it is, and simple code has fewer bugs.

The last question is the most important. Write the clear version first, measure it on realistic input, and change only
the part that is too slow. Making code faster before you know it is slow is called **premature optimization**: it
costs your time and the code's clarity, and often speeds up a part that was never the problem.

## Three strategies worth knowing

Algorithms come in families, and three of them are worth knowing by name already.

**Transform and conquer: change the problem first.** The sorting way above did this: instead of "is any pair equal?",
it answered the easier "are any neighbours equal?" after sorting. Sorting first is the most common transformation, as
the lesson Common growth rates said.

**Greedy: take the best-looking step, and never look back.** To pay an amount in coins, a greedy program takes the
biggest coin that still fits, again and again:

```rust
// Pays `amount` greedily: always the biggest coin that still fits. `coins` is biggest first.
fn greedy_change(amount: u32, coins: &[u32]) -> Vec<u32> {
    let mut left = amount;
    let mut paid = Vec::new();
    for coin in coins {
        while left >= *coin {
            left -= coin;
            paid.push(*coin);
        }
    }
    paid
}

fn main() {
    let euro = [200, 100, 50, 20, 10, 5, 2, 1];
    println!("{:?}", greedy_change(289, &euro));

    let odd = [4, 3, 1];
    println!("{:?}", greedy_change(6, &odd));
}
```

```console
$ cargo run
   Compiling change v0.1.0 (/home/learner/lab/efficiency/change)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/change`
[200, 50, 20, 10, 5, 2, 2]
[4, 1, 1]
```

The amounts are in cents. With euro coins, 2.89 euros comes out in 7 coins, the fewest possible, and the program
is fast: one pass over the coins. But with coins of 4, 3 and 1, greedy pays 6 as 4 + 1 + 1, three coins, when 3 + 3
is two. A greedy algorithm is quick and simple, and right only for problems where the best-looking step is always part
of a best answer. Euro coins happen to have that property; not every set of coins does.

**Dynamic programming: keep a table of answers.** How many ways are there to climb n stairs, taking 1 or 2 at a time?
The last step was either 1 stair, after climbing n - 1, or 2 stairs, after climbing n - 2, so the answer is
ways(n - 1) + ways(n - 2). A recursive function from [[recursion]] can say exactly that, and works the same smaller
answers out again and again. Keeping each answer in a table, and building the table from the bottom up, works each one
out once:

```rust
// The number of ways to climb `n` stairs taking 1 or 2 at a time, by trying both every time.
fn ways_slow(n: u64) -> u64 {
    if n <= 1 {
        return 1;
    }
    ways_slow(n - 1) + ways_slow(n - 2)
}

// The same answer from a table: ways[k] is the number of ways to climb k stairs, and each
// one is worked out once, from the two before it.
fn ways_table(n: u64) -> u64 {
    let mut ways = vec![1, 1];
    for k in 2..=n as usize {
        let next = ways[k - 1] + ways[k - 2];
        ways.push(next);
    }
    ways[n as usize]
}

fn main() {
    for n in [4, 10, 30] {
        println!("{n} stairs: {} ways, {} from the table", ways_slow(n), ways_table(n));
    }
    println!("80 stairs: {} ways from the table", ways_table(80));
}
```

```console
$ cargo run
   Compiling climbing v0.1.0 (/home/learner/lab/efficiency/climbing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
     Running `target/debug/climbing`
4 stairs: 5 ways, 5 from the table
10 stairs: 89 ways, 89 from the table
30 stairs: 1346269 ways, 1346269 from the table
80 stairs: 37889062373143906 ways from the table
```

- `ways_slow` calls itself twice for each stair, so its calls grow exponentially: 10 stairs take 177 calls, 20 take
  21,891, and 30 take 2,692,537. For 80 stairs it would make about 76 million billion calls, more than two years at a
  billion a second.
- `ways_table` starts the table with the answers for 0 and 1 stairs, which are both 1, and adds each new entry from the
  two before it: n steps, O(n), with an O(n) table. 80 stairs take 79 additions.
- `n as usize` turns the `u64` into a `usize`, the type a `Vec` is indexed with, as in [[lists]].

```figure efficiency-stairs-call-tree
`ways_slow(5)` makes 15 calls to answer only 6 different questions; the table answers each of those 6 once.
```

That is **dynamic programming**: solve a problem from the answers to smaller ones, and store each smaller answer so it
is worked out only once. It is another space-time tradeoff: a table of n numbers in exchange for going from exponential
to linear time.

## Check yourself

Read each program and work out what it prints before you pick an answer. `greedy_change` and `ways_table` are the
functions from this lesson.

```rust
println!("{:?}", greedy_change(68, &[200, 100, 50, 20, 10, 5, 2, 1]));
println!("{:?}", greedy_change(8, &[6, 4, 1]));
```

```quiz
id: predict-greedy
question: What does the program above print?
options:
  - text: "`[50, 10, 5, 2, 1]` and then `[6, 1, 1]`"
    correct: true
  - text: "`[50, 10, 5, 2, 1]` and then `[4, 4]`"
    why: "4 + 4 is the best answer, but greedy takes the biggest coin that fits first, the 6, and is left with 2."
  - text: "`[20, 20, 20, 5, 2, 1]` and then `[6, 1, 1]`"
    why: "Greedy starts with the biggest coin that fits: 50 fits in 68."
explain: "For euro coins greedy gives the fewest coins. For coins of 6, 4 and 1 it pays 8 with three coins when two would do."
```

```rust
println!("{} {}", ways_table(5), ways_table(6));
```

```quiz
id: predict-stairs
question: What does the line above print?
options:
  - text: "`8 13`"
    correct: true
  - text: "`5 6`"
    why: "There is more than one way per stair: each answer is the sum of the two before it."
  - text: "`8 16`"
    why: "ways(6) is ways(5) + ways(4), 8 + 5, not twice ways(5)."
explain: "The table runs 1, 1, 2, 3, 5, 8, 13: each entry is the sum of the two before it."
```

```rust
let mut sorted = vec![3, 1, 4, 1, 5];
sorted.sort();
let mut found = false;
for i in 1..sorted.len() {
    if sorted[i - 1] == sorted[i] {
        found = true;
    }
}
println!("{sorted:?} {found}");
```

```quiz
id: predict-sorted-neighbours
question: What does the program above print?
options:
  - text: "`[1, 1, 3, 4, 5] true`"
    correct: true
  - text: "`[3, 1, 4, 1, 5] false`"
    why: "`sort` changes the vector itself, and after sorting the two 1s are next to each other."
  - text: "`[1, 3, 4, 5] true`"
    why: "Sorting keeps every item, repeats included. Only a set drops them."
explain: "After sorting, equal values are neighbours, so comparing each item with the one before it finds any repeat in one pass."
```

```quiz
id: choose-for-size
question: "A program checks a club's 40 members for a repeated phone number once a year. Which way should it use?"
options:
  - text: The simplest one that is correct, such as the all-pairs check
    correct: true
  - text: A HashSet, because it is O(n)
    why: "For 40 items, 780 comparisons once a year take no time at all. Big-O matters when n is large."
  - text: Sorting, because it beat the set in the lesson
    why: "It would work, but for 40 members the clearest code wins, and nothing is faster enough to notice."
explain: Check how big n is first. Small inputs that rarely run want the clearest code, not the cleverest.
```

```quiz
id: choose-for-budget
question: "A program must handle 5 million items in about a second. Which growth rate is too slow?"
options:
  - text: O(n²)
    correct: true
  - text: O(n log n)
    why: "5 million × about 22 is around 110 million steps, well within a second."
  - text: O(n)
    why: "5 million steps take a few milliseconds."
explain: "O(n²) is 25 million million steps, hours of work. The budget table puts O(n²) at about 30,000 items a second."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their packages in `~/lab/efficiency`, if they are not
there: `first_repeat` and `three_steps`.

```task
id: first-repeat
title: The first bib given out twice
goal: |
  `~/lab/efficiency/first_repeat` is a library project with one function to write, `first_repeat(bibs)`. Reading the
  list from the start, it returns `Some` with the first bib number that turns up for the second time, or `None` when
  every bib is different. For `[4, 7, 1, 7, 4]` it is `Some(7)`: the second 7 comes before the second 4. It must
  answer for half a million bibs in a moment, so choose a way that is not O(n²), and it must have no warnings.
hints:
  - "Keep a `HashSet` of the bibs seen so far, with `use std::collections::HashSet;` at the top."
  - "For each bib, `seen.contains(bib)` says whether it was seen before: if so, it is the first repeat. If not, `seen.insert(*bib)` remembers it."
  - "Return `Some(*bib)` at the first repeat, and `None` after the loop."
folder: /home/learner/lab/efficiency/first_repeat
setup: |
  @include shared/choosing.sh
checks:
  - name: first_repeat finds the first bib seen twice, or None
    run: |
      sy-test /home/learner/lab/efficiency/first_repeat <<'RS'
      use first_repeat::first_repeat;
      #[test]
      fn finds() {
          assert_eq!(first_repeat(&[4, 7, 1, 7, 4]), Some(7));
          assert_eq!(first_repeat(&[5, 5]), Some(5));
          assert_eq!(first_repeat(&[2, 9, 9, 2]), Some(9));
          assert_eq!(first_repeat(&[3, 8, 1, 6, 3]), Some(3));
      }
      #[test]
      fn none() {
          assert_eq!(first_repeat(&[1, 2, 3]), None);
          assert_eq!(first_repeat(&[]), None);
      }
      RS
    expect: ok
  - name: first_repeat answers for half a million bibs within 3 seconds
    run: |
      sy-test /home/learner/lab/efficiency/first_repeat <<'RS'
      use first_repeat::first_repeat;
      use std::sync::mpsc;
      use std::thread;
      use std::time::Duration;
      #[test]
      fn a_big_race() {
          let mut bibs: Vec<u32> = (1..=500_000).collect();
          bibs.push(1);
          let (tx, rx) = mpsc::channel();
          thread::spawn(move || {
              let _ = tx.send(first_repeat(&bibs));
          });
          let got = rx
              .recv_timeout(Duration::from_secs(3))
              .expect("half a million bibs took more than 3 seconds: is it comparing every pair?");
          assert_eq!(got, Some(1));
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/efficiency/first_repeat
    expect: no warnings
solution: |
  cd /home/learner/lab/efficiency/first_repeat
  cat > src/lib.rs <<'RS'
  use std::collections::HashSet;

  // The first bib number that turns up a second time, reading the list from the start, or None
  // when every bib is different. A set of the bibs seen so far makes each check O(1).
  pub fn first_repeat(bibs: &[u32]) -> Option<u32> {
      let mut seen = HashSet::new();
      for bib in bibs {
          if seen.contains(bib) {
              return Some(*bib);
          }
          seen.insert(*bib);
      }
      None
  }
  RS
```

```task
id: stairs-with-a-table
title: Climb with a table
goal: |
  `~/lab/efficiency/three_steps` is a library project whose `ways(stairs)` counts the ways to climb that many stairs
  taking 1, 2 or 3 at a time: `ways(0)` is 1, `ways(3)` is 4 (1+1+1, 1+2, 2+1 and 3), `ways(4)` is 7 and `ways(10)` is
  274. It is right, but it calls itself up to three times for every stair, so `ways(70)` would take longer than you
  will live. Rewrite it with a table of answers, as in the lesson, so that `ways(70)` is answered in a moment, with no
  warnings.
hints:
  - "The last step was 1, 2 or 3 stairs, so `ways(k)` is `ways(k - 1) + ways(k - 2) + ways(k - 3)`, leaving out the ones below 0 stairs."
  - "Start the table with `let mut table: Vec<u64> = vec![1];`, the answer for 0 stairs, and push one entry for each `k` in `1..=stairs as usize`."
  - "Add `table[k - 2]` only when `k >= 2`, and `table[k - 3]` only when `k >= 3`. Return `table[stairs as usize]`."
folder: /home/learner/lab/efficiency/three_steps
setup: |
  @include shared/choosing.sh
checks:
  - name: ways gives the right counts for small staircases
    run: |
      sy-test /home/learner/lab/efficiency/three_steps <<'RS'
      use three_steps::ways;
      #[test]
      fn small() {
          assert_eq!(ways(0), 1);
          assert_eq!(ways(1), 1);
          assert_eq!(ways(2), 2);
          assert_eq!(ways(3), 4);
          assert_eq!(ways(4), 7);
          assert_eq!(ways(5), 13);
          assert_eq!(ways(10), 274);
      }
      RS
    expect: ok
  - name: ways answers for 70 stairs within 2 seconds
    run: |
      sy-test /home/learner/lab/efficiency/three_steps <<'RS'
      use three_steps::ways;
      use std::sync::mpsc;
      use std::thread;
      use std::time::Duration;
      #[test]
      fn seventy_stairs() {
          let (tx, rx) = mpsc::channel();
          thread::spawn(move || {
              let _ = tx.send(ways(70));
          });
          let got = rx
              .recv_timeout(Duration::from_secs(2))
              .expect("ways(70) took more than 2 seconds: is it still trying every way?");
          assert_eq!(got, 2_073_693_258_389_777_176);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/efficiency/three_steps
    expect: no warnings
solution: |
  cd /home/learner/lab/efficiency/three_steps
  cat > src/lib.rs <<'RS'
  // The number of ways to climb `stairs` stairs taking 1, 2 or 3 at a time. There is one way to
  // climb no stairs: do nothing. table[k] is the answer for k stairs, worked out once from the
  // three before it.
  pub fn ways(stairs: u64) -> u64 {
      let mut table: Vec<u64> = vec![1];
      for k in 1..=stairs as usize {
          let mut total = table[k - 1];
          if k >= 2 {
              total += table[k - 2];
          }
          if k >= 3 {
              total += table[k - 3];
          }
          table.push(total);
      }
      table[stairs as usize]
  }
  RS
```

```mistakes
- **Returning the value without `Some`.** `return *bib;` in a function that returns `Option<u32>` gives
  ``error[E0308]: mismatched types``, ``expected `Option<u32>`, found `u32` ``, with the help
  ``try wrapping the expression in `Some` ``. Write `return Some(*bib);`.
- **Indexing a `Vec` with a `u64`.** `for k in 2..=n` with `n` a `u64` makes `k` a `u64`, and `ways[k - 1]` gives
  ``error[E0277]: the type `[{integer}]` cannot be indexed by `u64` ``, with
  ``slice indices are of type `usize` or ranges of `usize` ``. Loop over `2..=n as usize`.
- **A table whose numbers outgrow their type.** The stairs table for 1 or 2 steps fits a `u64` up to 92 stairs; at 93
  it panics with `attempt to add with overflow`. A fast algorithm still needs a type big enough for its answers.
- **Choosing by Big-O alone.** O(n) is not always faster than O(n log n) at the sizes you have, as the set and the sort
  showed. Use Big-O to rule out what cannot work, then measure what is left.
- **Trusting greedy without checking.** Taking the biggest coin is right for euro coins and wrong for coins of 4, 3 and
  1. Before using a greedy algorithm, try it on small cases where you can work out the best answer by hand.
```

## Words from this lesson

- **transform and conquer**: changing a problem into an easier one first, such as sorting so that repeats become
  neighbours.
- **greedy algorithm**: one that takes the best-looking step each time and never goes back; fast, but right only for
  some problems.
- **dynamic programming**: solving a problem from the answers to smaller ones, keeping each smaller answer in a table so
  that it is worked out only once.
- **premature optimization**: making code faster before measuring shows it is too slow.
