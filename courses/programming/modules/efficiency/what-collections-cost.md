---
id: what-collections-cost
title: What collections cost
summary: Every collection makes some operations cheap and others expensive. This lesson measures the two differences that matter most, searching a Vec against looking up a HashSet, and pushing onto a Vec against inserting at its front, explains why push is cheap even though a Vec sometimes has to move, and weighs what a faster lookup costs in memory.
minutes: 40
objectives:
  - Give the Big-O of the common operations of Vec, HashSet and BTreeSet, and say what amortized and expected mean
  - Measure Vec::contains against HashSet::contains, and push against insert(0, ...), and explain the difference
  - Explain why a push is O(1) on average even though a growing Vec sometimes moves every item
  - Weigh the extra memory and the cost of building a set against the time it saves
sources:
  - title: The standard library, std::collections (Performance)
    url: https://doc.rust-lang.org/std/collections/index.html#performance
  - title: The standard library, Vec (insert and Capacity and reallocation)
    url: https://doc.rust-lang.org/std/vec/struct.Vec.html
  - title: Hello Algo, Optimizing with hashing
    url: https://www.hello-algo.com/en/chapter_searching/replace_linear_by_hashing/
resources:
  - title: Hello Algo, Space complexity
    url: https://www.hello-algo.com/en/chapter_computational_complexity/space_complexity/
    kind: book
    note: Big-O for memory, worked out the same way as for time, with the trade between the two at the end.
  - title: Wikipedia, Amortized analysis
    url: https://en.wikipedia.org/wiki/Amortized_analysis
    kind: article
    note: The growing array used as the example of an operation that is usually cheap and sometimes expensive.
---

## The box office

A theatre checks tickets at the door. The valid ticket numbers for tonight could be kept in a `Vec` or in a
`HashSet`. Both give the right answer to "is this ticket valid?", and with fifty tickets nobody could tell them
apart. With a million, one of them keeps the queue waiting. [[maps-and-sets]] chose collections by the questions they
answer; this lesson puts a price on each answer, in Big-O and on a clock.

## The price list

Here are the costs of the operations you use most, simplified from the table in the standard library's
documentation, where n is the number of items:

| operation | `Vec` | `HashSet` and `HashMap` | `BTreeSet` and `BTreeMap` |
| --- | --- | --- | --- |
| the item at position i, `v[i]` | O(1) | no positions | no positions |
| add to the end, `push` | O(1)* | | |
| add or remove at position i, `insert(i, x)`, `remove(i)` | O(n - i) | | |
| is x in it?, `contains` | O(n) | O(1)~ | O(log n) |
| add a value or a key, `insert` | | O(1)~* | O(log n) |
| is x in it? in a sorted `Vec`, `binary_search` | O(log n) | | |

Two marks need a word:

- `*` means **amortized**: most single operations are quick, but now and then one is slow, and spread over many
  operations the average is the cost shown. You will see why a `push` is like that below.
- `~` means **expected**: the cost if the hash function spreads the keys well, which a good one almost always does, as
  the lesson How a hash map works in [[maps-and-sets]] explained. In the rare worst case it can be O(n).

`insert(i, x)` costs O(n - i) because every item from position i on has to move one place along to make room: at the
end, i is n and nothing moves; at the front, i is 0 and all n items move.

## Searching a Vec, looking up a HashSet

This program keeps the valid tickets both ways and checks the same 1,000 scanned tickets against each, for three
sizes of list, in a release build as the lesson Measuring time showed:

```rust
use std::collections::HashSet;
use std::time::Instant;

fn main() {
    for n in [10_000, 100_000, 1_000_000] {
        // the n valid ticket numbers for tonight: 0, 2, 4 and so on
        let list: Vec<u32> = (0..n).map(|k| k * 2).collect();
        let set: HashSet<u32> = list.iter().copied().collect();

        // 1,000 tickets scanned at the door; the odd numbers are fakes
        let scanned: Vec<u32> = (0..1_000).map(|k| k * 997 % (2 * n)).collect();

        let start = Instant::now();
        let mut valid = 0;
        for t in &scanned {
            if list.contains(t) {
                valid += 1;
            }
        }
        let list_time = start.elapsed();

        let start = Instant::now();
        let mut also_valid = 0;
        for t in &scanned {
            if set.contains(t) {
                also_valid += 1;
            }
        }
        let set_time = start.elapsed();

        println!("n = {n:>7}: Vec {list_time:>9.2?}, HashSet {set_time:>8.2?} ({valid} and {also_valid} valid)");
    }
}
```

```console
$ cargo run --release
   Compiling lookups v0.1.0 (/home/learner/lab/efficiency/lookups)
    Finished `release` profile [optimized] target(s) in 0.12s
     Running `target/release/lookups`
n =   10000: Vec  206.73µs, HashSet   4.70µs (500 and 500 valid)
n =  100000: Vec    2.22ms, HashSet   9.82µs (500 and 500 valid)
n = 1000000: Vec   23.96ms, HashSet  76.05µs (500 and 500 valid)
```

- `list.iter().copied().collect()` builds the set from the list's numbers, an iterator chain from
  [[functions-as-values]]: `copied()` turns each `&u32` into a `u32`.
- `k * 997 % (2 * n)` makes 1,000 ticket numbers spread over the whole range. Half of them are odd, and so not valid:
  both ways find the same 500.
- `{list_time:>9.2?}` prints a `Duration` with 2 decimals, lined up in 9 places.

Read the times by ratio, not one by one. Each time the list grows ten times, the `Vec` takes about ten times as long:
O(n) per lookup, since `contains` compares the ticket with every number until it finds it. The `HashSet` stays in
microseconds. It does get a little slower as it grows, which Big-O does not predict: a set of a million numbers is too
big for the processor's cache, so more lookups have to wait for the slower main memory. Big-O counts steps; a real
computer adds a little on top. At a million tickets, the set is about 300 times faster, and the gap keeps growing with
n.

## Pushing, and inserting at the front

A weather log wants its newest reading first. One way is to put each new reading at the front with `insert(0, r)`.
Look at what that does to the items already there:

```text
  insert(0, 9) into   [ 5 | 3 | 8 | 1 ]
                        |   |   |   |
                        v   v   v   v
                [ 9 | 5 | 3 | 8 | 1 ]      every item moved one place to the right

  push(9) onto        [ 5 | 3 | 8 | 1 ]
                [ 5 | 3 | 8 | 1 | 9 ]      nothing moved
```

A `Vec` keeps its items side by side in memory, as [[lists]] showed, so the only way to make room at the front is to
move every item along. One `insert(0, ...)` on a list of n items is O(n), and n of them, to build the whole log, are
O(n²). Here is the same log built both ways:

```rust
use std::time::Instant;

fn main() {
    for n in [25_000, 50_000, 100_000, 200_000] {
        let start = Instant::now();
        let mut at_end = Vec::new();
        for k in 0..n {
            at_end.push(k);
        }
        let end_time = start.elapsed();

        let start = Instant::now();
        let mut at_front = Vec::new();
        for k in 0..n {
            at_front.insert(0, k);
        }
        let front_time = start.elapsed();

        println!(
            "n = {n:>6}: push {end_time:>9.2?}, insert at the front {front_time:>9.2?} ({} and {} items)",
            at_end.len(),
            at_front.len()
        );
    }
}
```

```console
$ cargo run --release
   Compiling push_or_insert v0.1.0 (/home/learner/lab/efficiency/push_or_insert)
    Finished `release` profile [optimized] target(s) in 0.05s
     Running `target/release/push_or_insert`
n =  25000: push   26.40µs, insert at the front    8.00ms (25000 and 25000 items)
n =  50000: push   68.30µs, insert at the front   35.01ms (50000 and 50000 items)
n = 100000: push   70.87µs, insert at the front  146.21ms (100000 and 100000 items)
n = 200000: push  265.26µs, insert at the front  548.43ms (200000 and 200000 items)
```

Inserting at the front takes about four times as long each time n doubles, the mark of O(n²), and at 200,000 items it
is about 2,000 times slower than pushing. The push times are small and noisy, but they grow roughly in step with n.
`remove(0)` has the same problem the other way round: every item moves one place to the left.

If you need the newest first, push in the order the readings come and read the list from the end, or turn it round
once at the end with `reverse()`, which is O(n). When a program really needs to add and remove at both ends, the
`VecDeque` of [[data-structures]] does both in O(1).

## Why a push is cheap: amortized cost

There is a catch in "push is O(1)". When a `Vec` is full, a push must find a bigger block of memory and move every item
into it, as [[lists]] showed with `capacity()`. That one push is O(n). This program counts how many items get moved
over many pushes:

```rust
fn main() {
    for n in [1_000, 1_000_000] {
        let mut readings = Vec::new();
        let mut moves = 0;
        let mut grew = 0;
        for k in 0..n {
            if readings.len() == readings.capacity() {
                // full: this push moves every item already there to a bigger block
                moves += readings.len();
                grew += 1;
            }
            readings.push(k);
        }
        println!("{n} pushes: grew {grew} times, moved {moves} items, {:.2} moves per push", moves as f64 / n as f64);
    }
}
```

```console
$ cargo run
   Compiling growing v0.1.0 (/home/learner/lab/efficiency/growing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/growing`
1000 pushes: grew 9 times, moved 1020 items, 1.02 moves per push
1000000 pushes: grew 19 times, moved 1048572 items, 1.05 moves per push
```

A million pushes, and the `Vec` grew only 19 times, because it doubles its capacity each time. The moves add up to
4 + 8 + 16 + ... , which is never more than about twice the final length, so on average each push moved about one
item. That is what **amortized** O(1) means: the expensive pushes are rare enough that, spread over all of them, each
push costs a fixed amount. If you know the size in advance, `Vec::with_capacity(n)` from [[memory-and-ownership]]
avoids the moves altogether.

## What a set costs in memory

Speed is one cost. Memory is the other. The memory an algorithm needs, as n grows, is its **space complexity**, and it
is written in Big-O too: the all-pairs check of the lesson Counting steps needs O(1) extra memory, two counters,
whatever the size of the list; keeping a set of every bib seen so far needs O(n).

Both a `Vec` and a `HashSet` of n numbers are O(n) in space, but the constant factor differs:

```rust
use std::collections::HashSet;

fn main() {
    let list: Vec<u32> = (0..1_000_000).collect();
    let set: HashSet<u32> = (0..1_000_000).collect();
    println!("Vec:     {} numbers, room for {}", list.len(), list.capacity());
    println!("HashSet: {} numbers, room for {}", set.len(), set.capacity());
}
```

```console
$ cargo run
   Compiling room v0.1.0 (/home/learner/lab/efficiency/room)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
     Running `target/debug/room`
Vec:     1000000 numbers, room for 1000000
HashSet: 1000000 numbers, room for 1835008
```

The `Vec` holds exactly its million numbers, 4 bytes each. The `HashSet` keeps empty buckets so that its buckets stay
short, as the lesson How a hash map works in [[maps-and-sets]] showed: it has room for 1,835,008 numbers, almost
twice the memory of the `Vec`, and a little bookkeeping for each bucket on top, for the same million numbers. Trading
memory for speed is the **space-time tradeoff** of that lesson: usually a good deal, but not free.

Building the set costs time too: n inserts before the first lookup. For a single lookup, searching the `Vec` once,
about n steps, is cheaper than building a set, also about n steps, and then looking up. A set pays off when you look up
many times: k lookups cost about k × n in a `Vec`, and about n + k with a set built once.

A sorted `Vec` is a third choice: sort it once, O(n log n), then answer each lookup with `binary_search` from
[[searching-and-sorting]] in O(log n), with no extra memory beyond the list itself.

## Check yourself

Read each program and work out what it prints before you pick an answer. The ones with `HashSet` have
`use std::collections::HashSet;` at the top.

```rust
let mut v = Vec::new();
for k in 1..=4 {
    v.insert(0, k);
}
println!("{v:?}");
```

```quiz
id: predict-insert-front
question: What does the program above print?
options:
  - text: "`[4, 3, 2, 1]`"
    correct: true
  - text: "`[1, 2, 3, 4]`"
    why: "That is what `push` would give. `insert(0, k)` puts each new number in front of the ones before it."
  - text: "`[1, 4, 3, 2]`"
    why: "Position 0 is the front, so each insert goes before everything, including the 1."
explain: "Each insert at position 0 moves the earlier numbers along, so the newest is first. Building a list this way is O(n²)."
```

```rust
let mut seen = HashSet::new();
println!("{} {} {} {}", seen.insert(7), seen.insert(3), seen.insert(7), seen.len());
```

```quiz
id: predict-set-insert
question: What does the program above print?
options:
  - text: "`true true false 2`"
    correct: true
  - text: "`true true true 3`"
    why: "A set keeps each value once. The second `insert(7)` finds 7 already there, so it adds nothing and returns `false`."
  - text: "`false false true 2`"
    why: "`insert` returns `true` when the value was new."
explain: "`insert` answers \"was it new?\" in O(1) on average, which is what makes a set good at spotting repeats."
```

```rust
let sorted = vec![3, 8, 15, 21, 40];
println!("{:?} {:?}", sorted.binary_search(&21), sorted.binary_search(&10));
```

```quiz
id: predict-binary-search
question: What does the program above print?
options:
  - text: "`Ok(3) Err(2)`"
    correct: true
  - text: "`Ok(4) Err(0)`"
    why: "Positions count from 0, so 21 is at 3. 10 is missing; `Err` says where it would go to keep the list sorted, after 3 and 8."
  - text: "`true false`"
    why: "`binary_search` returns a `Result`: `Ok` with the position, or `Err` with where the value would go."
explain: "A sorted `Vec` answers \"is it in?\" in O(log n) without the extra memory of a set."
```

```rust
let mut readings = Vec::new();
let mut moves = 0;
let mut grew = 0;
for k in 0..8 {
    if readings.len() == readings.capacity() {
        moves += readings.len();
        grew += 1;
    }
    readings.push(k);
}
println!("{grew} {moves}");
```

```quiz
id: predict-growth-moves
question: "A new `Vec` has room for nothing, and its first push makes room for 4. What does the program above print?"
options:
  - text: "`2 4`"
    correct: true
  - text: "`8 28`"
    why: "It only moves items when it is full: at the first push, when it is empty, and at the fifth, when it holds 4."
  - text: "`1 0`"
    why: "After 4 pushes it is full again, so the fifth push grows it to room for 8 and moves the 4 items."
explain: "It grew at the first push, moving nothing, and at the fifth, moving 4 items. 8 pushes, 4 moves: amortized O(1)."
```

```quiz
id: which-is-o-n
question: "`v` is a `Vec` of n items and `s` is a `HashSet` of n items. Which of these is O(n)?"
options:
  - text: "`v.contains(&x)`"
    correct: true
  - text: "`v[n / 2]`"
    why: "A `Vec` goes straight to a position: O(1)."
  - text: "`s.contains(&x)`"
    why: "A set goes straight to one bucket: O(1) expected."
  - text: "`v.push(x)`"
    why: "Amortized O(1): it only moves the items when it is full, and then rarely."
explain: "`contains` on a `Vec` compares `x` with each item in turn until it finds it, so it is a search."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their packages in `~/lab/efficiency`, if they are not
there: `valid_tickets` and `newest_first`.

```task
id: tickets-with-a-set
title: Check tickets with a set
goal: |
  `~/lab/efficiency/valid_tickets` is a library project whose `count_valid(valid, scanned)` counts how many scanned
  tickets have a number in `valid`. It calls `valid.contains(ticket)` once for every scanned ticket, so with 200,000
  valid numbers and 200,000 scanned tickets it makes billions of comparisons. Make it fast with a `HashSet`, so that it
  answers for 200,000 of each in a moment, with the same answers and no warnings. A ticket scanned twice still counts
  twice.
hints:
  - "Build the set once, before the loop: `let set: HashSet<u32> = valid.iter().copied().collect();`, with `use std::collections::HashSet;` at the top."
  - "Then ask `set.contains(ticket)` inside the loop instead of `valid.contains(ticket)`."
folder: /home/learner/lab/efficiency/valid_tickets
setup: |
  @include shared/costs.sh
checks:
  - name: count_valid counts the valid tickets
    run: |
      sy-test /home/learner/lab/efficiency/valid_tickets <<'RS'
      use valid_tickets::count_valid;
      #[test]
      fn counts() {
          assert_eq!(count_valid(&[12, 40, 7], &[40, 13, 7, 12]), 3);
          assert_eq!(count_valid(&[12, 40, 7], &[40, 40]), 2, "a ticket scanned twice counts twice");
          assert_eq!(count_valid(&[], &[1, 2]), 0);
          assert_eq!(count_valid(&[1, 2], &[]), 0);
      }
      RS
    expect: ok
  - name: count_valid answers for 200,000 valid and 200,000 scanned tickets within 2 seconds
    run: |
      sy-test /home/learner/lab/efficiency/valid_tickets <<'RS'
      use valid_tickets::count_valid;
      use std::sync::mpsc;
      use std::thread;
      use std::time::Duration;
      #[test]
      fn a_big_night() {
          let mut valid = Vec::new();
          let mut scanned = Vec::new();
          for k in 0..200_000_u32 {
              valid.push(k * 2);
              scanned.push(k * 997 % 400_000);
          }
          let (tx, rx) = mpsc::channel();
          thread::spawn(move || {
              let _ = tx.send(count_valid(&valid, &scanned));
          });
          let got = rx
              .recv_timeout(Duration::from_secs(2))
              .expect("200,000 tickets took more than 2 seconds: is it still searching the Vec for each one?");
          assert_eq!(got, 100_000);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/efficiency/valid_tickets
    expect: no warnings
solution: |
  cd /home/learner/lab/efficiency/valid_tickets
  cat > src/lib.rs <<'RS'
  use std::collections::HashSet;

  // How many of the scanned tickets are valid, that is, have a number that is in `valid`. A
  // ticket scanned twice counts twice. The set is built once, so each check is O(1).
  pub fn count_valid(valid: &[u32], scanned: &[u32]) -> usize {
      let set: HashSet<u32> = valid.iter().copied().collect();
      let mut count = 0;
      for ticket in scanned {
          if set.contains(ticket) {
              count += 1;
          }
      }
      count
  }
  RS
```

```task
id: newest-first-fast
title: Newest first without moving everything
goal: |
  `~/lab/efficiency/newest_first` is a library project whose `newest_first(readings)` returns the readings, which come
  oldest first, turned round so that the newest is first: `[3, 1, 2]` gives `[2, 1, 3]`. It puts every reading at the
  front with `insert(0, ...)`, which moves all the readings already there, so a million readings take minutes. Make it
  O(n), so that a million readings take a moment, with the same answers and no warnings.
hints:
  - "Pushing is O(1). Push the readings in the order they come, then turn the whole list round once."
  - "`let mut log = readings.to_vec();` copies the readings into a `Vec`, and `log.reverse();` turns it round in O(n)."
folder: /home/learner/lab/efficiency/newest_first
setup: |
  @include shared/costs.sh
checks:
  - name: newest_first puts the newest reading first
    run: |
      sy-test /home/learner/lab/efficiency/newest_first <<'RS'
      use newest_first::newest_first;
      #[test]
      fn turns_round() {
          assert_eq!(newest_first(&[3, 1, 2]), vec![2, 1, 3]);
          assert_eq!(newest_first(&[7]), vec![7]);
          assert_eq!(newest_first(&[-4, 0, 9, 9]), vec![9, 9, 0, -4]);
          assert_eq!(newest_first(&[]), Vec::<i32>::new());
      }
      RS
    expect: ok
  - name: newest_first turns a million readings round within 2 seconds
    run: |
      sy-test /home/learner/lab/efficiency/newest_first <<'RS'
      use newest_first::newest_first;
      use std::sync::mpsc;
      use std::thread;
      use std::time::Duration;
      #[test]
      fn a_million_readings() {
          let readings: Vec<i32> = (0..1_000_000).collect();
          let (tx, rx) = mpsc::channel();
          thread::spawn(move || {
              let _ = tx.send(newest_first(&readings));
          });
          let got = rx
              .recv_timeout(Duration::from_secs(2))
              .expect("a million readings took more than 2 seconds: is it still inserting at the front?");
          assert_eq!(got.len(), 1_000_000);
          assert_eq!(got[0], 999_999);
          assert_eq!(got[999_999], 0);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/efficiency/newest_first
    expect: no warnings
solution: |
  cd /home/learner/lab/efficiency/newest_first
  cat > src/lib.rs <<'RS'
  // The readings, oldest first, turned round so that the newest comes first. Copying and
  // turning round once is O(n); inserting each one at the front would be O(n²).
  pub fn newest_first(readings: &[i32]) -> Vec<i32> {
      let mut log = readings.to_vec();
      log.reverse();
      log
  }
  RS
```

```mistakes
- **Passing a value where `contains` wants a reference.** `valid.contains(t)` with `t` a number gives
  ``error[E0308]: mismatched types``, ``expected `&{integer}`, found integer``, and the help `consider borrowing here`, which shows `&t`.
  `contains` borrows the value it looks for; write `valid.contains(&t)`.
- **Giving a set a position.** `seen.insert(0, 42)` on a `HashSet` gives
  `error[E0061]: this method takes 1 argument but 2 arguments were supplied`. A set has no positions, so its
  `insert` takes only the value.
- **Building the set inside the loop.** A set built afresh for every ticket costs n inserts each time, which is worse
  than the `Vec` search it replaced. Build it once, before the loop.
- **Inserting at the front of a `Vec` in a loop.** Each `insert(0, ...)` moves every item, so a loop of them is O(n²).
  Push, then `reverse()` once, or read the list from the end.
```

## Words from this lesson

- **amortized cost**: the average cost of an operation over many of them, when most are cheap and a few are
  expensive, such as `push`.
- **expected cost**: the cost when a hash function spreads the keys well, as a good one almost always does.
- **space complexity**: the Big-O of the memory an algorithm needs as n grows.
- **space-time tradeoff**: spending memory to save time, as a set does, or the other way round.
