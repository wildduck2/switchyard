---
id: priority-queues
title: Priority queues
summary: "A priority queue gives back the most important item first, whenever it arrived. This lesson uses Rust's `BinaryHeap` for a hospital's waiting list and a train departure board, looks inside at the heap that keeps it fast, and breaks ties fairly."
minutes: 35
objectives:
  - Describe a priority queue by its operations, and tell it apart from a queue
  - Use a BinaryHeap to always take the largest item, and Reverse to take the smallest
  - Say what a heap is, a tree kept in a Vec where every parent is at least as large as its children, and why push and pop are O(log n)
  - Order items by more than one thing with tuples, and break ties by arrival
sources:
  - title: The standard library, BinaryHeap
    url: https://doc.rust-lang.org/std/collections/struct.BinaryHeap.html
  - title: The standard library, Reverse
    url: https://doc.rust-lang.org/std/cmp/struct.Reverse.html
  - title: Hello Algo, Heap
    url: https://www.hello-algo.com/en/chapter_heap/heap/
resources:
  - title: Hello Algo, Top-k problem
    url: https://www.hello-algo.com/en/chapter_heap/top_k/
    kind: guide
    note: The trick behind the second task, keeping the best few with a small heap, drawn step by step.
  - title: Rust by Example, Tuples
    url: https://doc.rust-lang.org/rust-by-example/primitives/tuples.html
    kind: guide
    note: Tuples of every shape, which a heap compares item by item.
---

## The most urgent first

In a hospital's emergency department, patients are not seen in the order they arrive. A nurse checks each one and
gives them an urgency: a small cut can wait, chest pain cannot. The doctor always sees the most urgent patient
waiting, even one who arrived a minute ago. A queue would be wrong here, and so would a stack. The structure that
fits is a **priority queue**.

## The idea: the highest priority leaves first

Each item in a priority queue has a **priority**, a value that says how important it is. The operations are:

- **push**: add an item with its priority.
- **pop**: take the item with the highest priority off, and get it back.
- **peek**: look at the item with the highest priority without taking it off.

The order things arrived in does not matter; only their priorities do. A to-do list sorted by deadline, the
next train to leave a station, and a computer choosing which waiting program to run next all work this way.

You could build one from things you know. Keep the items in a `Vec`, and on each pop look through all of them for
the highest: pop is then O(n), as finding the largest number in [[lists]] was. Or keep the `Vec` sorted, so the
highest is always at the end: pop is then fast, but each push has to find its place and shift the items after it,
O(n) again. The structure in this lesson makes both fast.

## BinaryHeap

Rust's priority queue is `BinaryHeap`, from `std::collections`. Its highest item is the largest one, compared with
`<` and `>`. Here the items are pairs, the urgency and the patient's complaint:

```rust
use std::collections::BinaryHeap;

fn main() {
    let mut waiting = BinaryHeap::new();
    waiting.push((2, "sprained ankle"));
    waiting.push((5, "chest pain"));
    waiting.push((1, "small cut"));
    waiting.push((4, "broken arm"));
    println!("{} waiting, most urgent: {:?}", waiting.len(), waiting.peek());

    while let Some((urgency, patient)) = waiting.pop() {
        println!("treat the {patient} (urgency {urgency})");
    }
}
```

```console
$ cargo run
   Compiling emergency v0.1.0 (/home/learner/lab/data-structures/emergency)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/emergency`
4 waiting, most urgent: Some((5, "chest pain"))
treat the chest pain (urgency 5)
treat the broken arm (urgency 4)
treat the sprained ankle (urgency 2)
treat the small cut (urgency 1)
```

- `peek` gives the most urgent patient without taking them off, as an `Option`.
- `pop` takes the most urgent off each time, so they come out from 5 down to 1, whatever order they went in.
- `while let Some((urgency, patient))` pops until `None` and takes each pair apart, as in [[structs]].

**Tuples compare item by item.** Rust compares two tuples by their first items; only when those are equal does it
look at the second items, and so on, the way a dictionary orders words by their first letter, then the second. So
`(5, "chest pain")` is larger than `(4, "broken arm")` because 5 is larger than 4, and the complaint is never
looked at. Putting the priority first in the tuple is what makes the heap order by it.

## Inside: what a heap is

The word "heap" here has nothing to do with the heap of memory in [[memory-and-ownership]]. It is an old name for a
shape of data, and two different ideas happen to share it.

A **tree**, in programming, is a set of items called **nodes** joined from the top down: one node at the top,
the **root**, and under each node its **children**. A node with no children is a **leaf**. In a **binary tree**,
every node has at most two children. You will build trees of your own in the lesson on binary search trees.

A **heap** is a binary tree with one rule, the **heap property**: every parent is at least as large as each of its
children. So the largest item is always at the root, and peek just reads it. A heap is also filled one row at a
time, left to right, with no gaps, which lets it live in a plain `Vec` in row order:

```text
  the tree:                          the Vec, row by row:

               9                       index:  0   1   2   3   4   5
             /   \                            [9,  8,  7,  3,  1,  5]
            8     7
           / \   /                   the children of index i are at 2i + 1 and 2i + 2,
          3   1 5                    and its parent is at (i - 1) / 2
```

The children of 8, at index 1, are at indexes 3 and 4: the 3 and the 1. Each parent is at least as large as its
children, so this is a heap, even though the `Vec` itself is not sorted.

**Push** adds the new item at the end of the `Vec`, the next free place in the bottom row. Then, while it is larger
than its parent, it swaps places with it, climbing towards the root. **Pop** takes the root, moves the last item
into its place, and swaps that item down with its larger child until both its children are smaller. Here is the
push of 9 into the heap `[8, 3, 5]`:

```text
  add 9 at the end:          [8, 3, 5, 9]     9 is at index 3, its parent (index 1) is 3
  9 > 3, swap:               [8, 9, 5, 3]     9 is at index 1, its parent (index 0) is 8
  9 > 8, swap:               [9, 8, 5, 3]     9 is at the root: done
```

The program below does exactly that by hand with `swap` from [[lists]], and pushes the same items into a
`BinaryHeap`, so you can compare:

```rust
use std::collections::BinaryHeap;

fn heap_push(heap: &mut Vec<u32>, item: u32) {
    heap.push(item);
    let mut i = heap.len() - 1;
    while i > 0 {
        let parent = (i - 1) / 2;
        if heap[parent] >= heap[i] {
            break;
        }
        heap.swap(parent, i);
        i = parent;
    }
}

fn main() {
    let mut mine = Vec::new();
    let mut theirs = BinaryHeap::new();
    for item in [3, 8, 5, 9, 1, 7] {
        heap_push(&mut mine, item);
        theirs.push(item);
        println!("push {item}: {mine:?}");
    }
    println!("BinaryHeap: {theirs:?}");
    let top = theirs.pop();
    println!("pop gives {top:?}, leaving {theirs:?}");
    println!("sorted: {:?}", theirs.into_sorted_vec());
}
```

```console
$ cargo run
   Compiling heap_inside v0.1.0 (/home/learner/lab/data-structures/heap_inside)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/heap_inside`
push 3: [3]
push 8: [8, 3]
push 5: [8, 3, 5]
push 9: [9, 8, 5, 3]
push 1: [9, 8, 5, 3, 1]
push 7: [9, 8, 7, 3, 1, 5]
BinaryHeap: [9, 8, 7, 3, 1, 5]
pop gives Some(9), leaving [8, 5, 7, 3, 1]
sorted: [1, 3, 5, 7, 8]
```

- The hand-made heap and the `BinaryHeap` hold the same items in the same order: `{:?}` on a `BinaryHeap` shows
  its `Vec` in row order, not sorted.
- The pop took the 9 from the root. The last item, 5, moved to the root, swapped with its larger child 8, and
  stopped above 3 and 1.
- `into_sorted_vec()` turns the heap into a sorted `Vec`, smallest first.

A push or a pop swaps at most once per row of the tree, and a tree filled row by row with n items has about log₂ n
rows: each row holds twice as many as the one above. For a million patients that is about 20 swaps. Push and pop
are O(log n), and peek is O(1), in the words of [[efficiency]].

## The smallest first: Reverse

A `BinaryHeap` always gives the largest item. For the smallest, such as the train that leaves soonest, wrap each
item in `Reverse`, from `std::cmp`. `Reverse(x)` holds `x` and compares the opposite way: `Reverse(840)` counts as
larger than `Reverse(915)`, so the heap gives the earliest time first. A heap that gives the smallest first is
called a **min-heap**, and the usual kind a **max-heap**.

```rust
use std::cmp::Reverse;
use std::collections::BinaryHeap;

fn main() {
    println!("{} {}", 840 < 915, Reverse(840) < Reverse(915));

    let mut departures = BinaryHeap::new();
    for time in [915, 840, 1005, 900] {
        departures.push(Reverse(time));
    }
    println!("next train: {:?}", departures.peek());
    while let Some(Reverse(time)) = departures.pop() {
        println!("leaves at {time}");
    }
}
```

```console
$ cargo run
   Compiling trains v0.1.0 (/home/learner/lab/data-structures/trains)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/trains`
true false
next train: Some(Reverse(840))
leaves at 840
leaves at 900
leaves at 915
leaves at 1005
```

- The times are written as hours times 100 plus minutes: 840 is 8:40.
- `Reverse(840) < Reverse(915)` is `false`: wrapped, the order is turned around.
- `while let Some(Reverse(time))` unwraps two layers at once: the `Some`, then the `Reverse`, so `time` is the plain
  number. `peek` shows the wrapper too, `Some(Reverse(840))`.

## Breaking ties fairly

Three patients have the same urgency, 3. Ana arrived first, then Bo, then Dee. Who goes first?

```rust
use std::collections::BinaryHeap;

fn main() {
    // in the order they arrived
    let arrivals = [("Ana", 3), ("Bo", 3), ("Cy", 5), ("Dee", 3)];

    let mut waiting = BinaryHeap::new();
    for (name, urgency) in arrivals {
        waiting.push((urgency, name));
    }
    while let Some((urgency, name)) = waiting.pop() {
        println!("{name} ({urgency})");
    }
}
```

```console
$ cargo run
   Compiling ties v0.1.0 (/home/learner/lab/data-structures/ties)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/ties`
Cy (5)
Dee (3)
Bo (3)
Ana (3)
```

Cy, at 5, goes first, which is right. But among the threes, Dee goes next and Ana, who has waited longest, goes
last. The urgencies tie, so the tuples are compared by their second items, the names, and the largest name in
dictionary order, "Dee", wins. That is a **tie-break**, as in [[maps-and-sets]], and here a wrong one.

The fair rule is "among equals, whoever arrived first". Give each patient a ticket number as they arrive, and put
it second in the tuple, wrapped in `Reverse` so that the smallest ticket counts as the largest:

```rust
use std::cmp::Reverse;
use std::collections::BinaryHeap;

fn main() {
    // in the order they arrived
    let arrivals = [("Ana", 3), ("Bo", 3), ("Cy", 5), ("Dee", 3)];

    let mut waiting = BinaryHeap::new();
    let mut ticket = 0;
    for (name, urgency) in arrivals {
        waiting.push((urgency, Reverse(ticket), name));
        ticket += 1;
    }
    while let Some((urgency, _, name)) = waiting.pop() {
        println!("{name} ({urgency})");
    }
}
```

```console
$ cargo run
   Compiling ties v0.1.0 (/home/learner/lab/data-structures/ties)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/ties`
Cy (5)
Ana (3)
Bo (3)
Dee (3)
```

The tuple is now urgency, then ticket, then name. The ticket numbers are all different, so the names are never
compared at all. `_` in the pattern skips the ticket, which the printing does not need.

## Check yourself

Read each program and work out what it prints before you pick an answer.

```rust
let mut heap = BinaryHeap::new();
for n in [4, 9, 2, 7] {
    heap.push(n);
}
let a = heap.pop();
heap.push(5);
println!("{:?} {:?} {}", a, heap.pop(), heap.len());
```

```quiz
id: predict-heap-pops
question: What does the program above print?
options:
  - text: "`Some(9) Some(7) 3`"
    correct: true
  - text: "`Some(4) Some(9) 3`"
    why: "A `BinaryHeap` gives the largest item, not the first one pushed."
  - text: "`Some(9) Some(5) 3`"
    why: "5 was pushed last, but 7 is larger, and a heap ignores arrival order."
explain: "The first pop takes 9. Then the heap holds 4, 2, 7 and 5, so the second pop takes 7, leaving three."
```

```rust
let mut prices = BinaryHeap::new();
for p in [30, 10, 20] {
    prices.push(Reverse(p));
}
prices.pop();
println!("{:?}", prices.peek());
```

```quiz
id: predict-reverse-peek
question: What does the program above print?
options:
  - text: "`Some(Reverse(20))`"
    correct: true
  - text: "`Some(Reverse(10))`"
    why: "The `pop` already took 10, the smallest, off."
  - text: "`Some(20)`"
    why: "The heap holds `Reverse` values, and `peek` shows the wrapper."
explain: "With `Reverse`, the heap gives the smallest first. 10 was popped, so 20 is the smallest left."
```

```rust
println!("{} {}", (2, "zoo") < (3, "ant"), (3, "bee") < (3, "ant"));
```

```quiz
id: predict-tuple-order
question: What does the line above print?
options:
  - text: "`true false`"
    correct: true
  - text: "`false false`"
    why: "The first items decide when they differ: 2 is less than 3, so \"zoo\" is never compared."
  - text: "`true true`"
    why: "The first items are equal, both 3, so the second items decide, and \"bee\" comes after \"ant\"."
explain: Tuples compare their first items, and only on a tie move on to the next.
```

```quiz
id: is-it-a-heap
question: "Which of these `Vec`s is a heap, with every parent at least as large as its children (the children of index i at 2i + 1 and 2i + 2)?"
options:
  - text: "`[9, 5, 7, 1, 3]`"
    correct: true
  - text: "`[9, 5, 7, 6, 3]`"
    why: "Index 3 holds 6, and its parent, index 1, holds 5, which is smaller."
  - text: "`[5, 9, 7, 1, 3]`"
    why: "The root must be the largest item, and 9 is larger than 5."
explain: "In `[9, 5, 7, 1, 3]`, 9 is above 5 and 7, and 5 is above 1 and 3. A heap need not be sorted: 7 comes after 5."
```

```quiz
id: heap-cost
question: A BinaryHeap holds about a million items. About how many swaps can one push take at most?
options:
  - text: About 20, one per row of the tree
    correct: true
  - text: About a million, one per item
    why: The new item only climbs from the bottom row to the root, one row at a time.
  - text: Always exactly one
    why: It keeps swapping while it is larger than its parent, up to the root.
explain: "A heap filled row by row with n items has about log₂ n rows, and 2 to the power 20 is about a million."
```

## Practice

**Prepare the sandbox for this task** makes `triage` and `top_scores` in `~/lab/data-structures`, if they are not
there yet.

```task
id: fix-triage
title: The most urgent patient first
goal: |
  `~/lab/data-structures/triage` treats patients in the order they arrived. Make it keep them in a `BinaryHeap`
  and treat the most urgent first, so that `cargo run` prints:

      treat Bo (urgency 5)
      treat Dee (urgency 4)
      treat Eve (urgency 3)
      treat Ana (urgency 2)
      treat Cy (urgency 1)

  with no warnings.
hints:
  - "Add `use std::collections::BinaryHeap;` and make `waiting` with `BinaryHeap::new()`. The pairs already have the urgency first."
  - "A `for` loop over a heap goes through it in its `Vec`'s order, not by priority. Take patients out with `while let Some((urgency, name)) = waiting.pop()`."
folder: /home/learner/lab/data-structures/triage
setup: |
  @include shared/priority-queues.sh
checks:
  - name: The program treats patients from most to least urgent
    run: sy-run /home/learner/lab/data-structures/triage
    expect: |-
      treat Bo (urgency 5)
      treat Dee (urgency 4)
      treat Eve (urgency 3)
      treat Ana (urgency 2)
      treat Cy (urgency 1)
  - name: The patients wait in a BinaryHeap
    run: grep -c 'BinaryHeap::new' /home/learner/lab/data-structures/triage/src/main.rs
    match: '[1-9][0-9]*'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/data-structures/triage
    expect: no warnings
solution: |
  cd /home/learner/lab/data-structures/triage
  cat > src/main.rs <<'RS'
  use std::collections::BinaryHeap;

  fn main() {
      // patients in the order they arrived, with how urgent each one is, from 1 (can wait) to 5
      let arrivals = [("Ana", 2), ("Bo", 5), ("Cy", 1), ("Dee", 4), ("Eve", 3)];

      let mut waiting = BinaryHeap::new();
      for (name, urgency) in arrivals {
          waiting.push((urgency, name));
      }

      while let Some((urgency, name)) = waiting.pop() {
          println!("treat {name} (urgency {urgency})");
      }
  }
  RS
  cargo run
```

```task
id: top-scores
title: The best scores with a small heap
goal: |
  A game keeps the scores of every round played and shows the best few on its board. `~/lab/data-structures/top_scores`
  is a library package: replace the `todo!(...)` in `top_scores(scores, k)` so that it returns the `k` highest
  scores, highest first. With `[70, 95, 80, 60, 95, 85]` and `k` = 3 that is `[95, 95, 85]`; with fewer than `k`
  scores, it is all of them, highest first; with `k` = 0 or no scores, an empty list.

  Do it with a `BinaryHeap` that keeps only the best `k` seen so far, as a min-heap: push each score wrapped in
  `Reverse`, and whenever the heap holds more than `k`, pop, which throws out the smallest. At the end the heap holds
  the `k` highest. For a million scores and a board of 10, it never holds more than 11.
hints:
  - "Add `use std::cmp::Reverse;` and `use std::collections::BinaryHeap;`. In `for score in scores`, each `score` is a `&u32`: push `Reverse(*score)`."
  - "`if best.len() > k { best.pop(); }` keeps the heap at `k` scores."
  - "Popping a min-heap gives the smallest first. Pop them all into a `Vec` with `while let Some(Reverse(score)) = best.pop()`, then `reverse()` it."
folder: /home/learner/lab/data-structures/top_scores
setup: |
  @include shared/priority-queues.sh
checks:
  - name: It returns the k highest scores, highest first
    run: |
      sy-test /home/learner/lab/data-structures/top_scores <<'RS'
      use top_scores::top_scores;
      #[test]
      fn best_three() {
          assert_eq!(top_scores(&[70, 95, 80, 60, 95, 85], 3), vec![95, 95, 85]);
          assert_eq!(top_scores(&[70, 95, 80, 60, 95, 85], 1), vec![95]);
          assert_eq!(top_scores(&[5, 1, 4, 2, 3], 4), vec![5, 4, 3, 2]);
      }
      RS
    expect: ok
  - name: Fewer scores than k, k of 0, and no scores
    run: |
      sy-test /home/learner/lab/data-structures/top_scores <<'RS'
      use top_scores::top_scores;
      #[test]
      fn fewer_than_k() {
          assert_eq!(top_scores(&[70, 95, 80], 10), vec![95, 80, 70]);
      }
      #[test]
      fn nothing() {
          assert_eq!(top_scores(&[70, 95, 80], 0), Vec::<u32>::new());
          assert_eq!(top_scores(&[], 3), Vec::<u32>::new());
      }
      RS
    expect: ok
  - name: src/lib.rs uses a BinaryHeap
    run: grep -c 'BinaryHeap::new' /home/learner/lab/data-structures/top_scores/src/lib.rs
    match: '[1-9][0-9]*'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/data-structures/top_scores
    expect: no warnings
solution: |
  cd /home/learner/lab/data-structures/top_scores
  cat > src/lib.rs <<'RS'
  use std::cmp::Reverse;
  use std::collections::BinaryHeap;

  // The `k` highest scores, highest first; all of them, highest first, when there are fewer
  // than `k`.
  pub fn top_scores(scores: &[u32], k: usize) -> Vec<u32> {
      // a min-heap of the best k so far: its smallest is the one a new score has to beat
      let mut best = BinaryHeap::new();
      for score in scores {
          best.push(Reverse(*score));
          if best.len() > k {
              best.pop();
          }
      }
      let mut result = Vec::new();
      while let Some(Reverse(score)) = best.pop() {
          result.push(score);
      }
      result.reverse();
      result
  }
  RS
```

```mistakes Common mistakes
- **Decimals in a heap.** Pushing `21.5` into a `BinaryHeap` gives
  ``error[E0277]: the trait bound `{float}: Ord` is not satisfied``. A heap needs the promise `Ord`, "any two values
  can be put in order", and decimals cannot keep it because of NaN, as in [[maps-and-sets]]. Store whole numbers
  instead, such as tenths of a degree: 215 for 21.5.
- **Forgetting where `Reverse` lives.** `Reverse(915)` alone gives
  ``error[E0425]: cannot find function, tuple struct or tuple variant `Reverse` in this scope``, and the help shows
  `use std::cmp::Reverse;`. `BinaryHeap` is in `std::collections`, `Reverse` in `std::cmp`.
- **Reading a heap with `for` or `{:?}`.** Both go through its `Vec` in row order, which is not sorted. Only `pop`,
  `peek` and `into_sorted_vec` give the priority order.
- **Putting the priority second.** `(name, urgency)` makes the heap order by name, since tuples compare their first
  items first. Put what decides the order first.
- **A tie-break by accident.** When priorities tie, the next item in the tuple decides. If that is a name, the
  patients are served in reverse alphabetical order. Add an arrival ticket, wrapped in `Reverse`.
```

## Words from this lesson

- **priority queue**: a collection that always gives back the item with the highest priority first.
- **priority**: a value that says how important an item is.
- **`BinaryHeap`**: Rust's priority queue, which gives the largest item first.
- **tree**: items called nodes joined from the top down, from one root.
- **root**, **child**, **leaf**: the node at the top of a tree, a node just below another, and a node with no
  children.
- **binary tree**: a tree where every node has at most two children.
- **heap** (the data structure): a binary tree, filled row by row, where every parent is at least as large as its
  children; not the same thing as the heap of memory.
- **heap property**: the rule that every parent is at least as large as its children.
- **max-heap** and **min-heap**: a heap that gives the largest first, and one that gives the smallest first.
- **`Reverse`**: a wrapper from `std::cmp` that turns the order of comparing around.
