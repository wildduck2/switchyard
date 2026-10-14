---
id: other-collections
title: Other collections
summary: "Beyond `Vec` and `HashMap`, std has a map that keeps its keys sorted, `BTreeMap`, two sets that remember values without duplicates, `HashSet` and `BTreeSet`, a queue that is fast at both ends, `VecDeque`, and a heap that hands out its largest value first, `BinaryHeap`. Each one is fast at different operations. The std docs give the cost of each, and two measurements show what the difference looks like."
minutes: 40
objectives:
  - Keep a map in key order with `BTreeMap`, and read ranges and the first and last keys out of it
  - Remember values without duplicates with `HashSet` and `BTreeSet`, and combine sets into their intersection, union and difference
  - Use a `VecDeque` as a queue, and see the ring buffer behind it with `as_slices`
  - Take values largest first from a `BinaryHeap`, and smallest first with `Reverse`
  - Pick a collection by the cost of the operations a program does most, and measure the difference
sources:
  - title: The standard library, std::collections
    url: https://doc.rust-lang.org/std/collections/index.html
  - title: The standard library, BTreeMap
    url: https://doc.rust-lang.org/std/collections/struct.BTreeMap.html
  - title: The standard library, HashSet
    url: https://doc.rust-lang.org/std/collections/struct.HashSet.html
  - title: The standard library, VecDeque
    url: https://doc.rust-lang.org/std/collections/struct.VecDeque.html
  - title: The standard library, BinaryHeap
    url: https://doc.rust-lang.org/std/collections/struct.BinaryHeap.html
resources:
  - title: The standard library, std::collections, Correct and Efficient Usage of Collections
    url: https://doc.rust-lang.org/std/collections/index.html#correct-and-efficient-usage-of-collections
    kind: reference
    note: "Advice that holds for every collection: managing capacity, the three ways to iterate, and the entry API, with a character count and a bar tab as examples."
  - title: The standard library, std::cmp::Reverse
    url: https://doc.rust-lang.org/std/cmp/struct.Reverse.html
    kind: reference
    note: "The wrapper that turns a type's order around. It makes a `BinaryHeap` a min-heap, and sorts in descending order with `sort_by_key`."
---

## A map in key order

The std docs start their tour of the collections with advice: "To get this out of the way: you should probably just use Vec or HashMap. These two collections cover most use cases for generic data storage and processing." This lesson is about the cases they don't cover. The first is a map whose order matters. A new package, `colls`, in `~/lab`:

```console runnable
$ cargo new colls
    Creating binary (application) `colls` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::collections::BTreeMap;

fn main() {
    let mut scores = BTreeMap::new();
    for (team, score) in [("Yellow", 50), ("Blue", 10), ("Red", 30), ("Green", 20)] {
        scores.insert(team, score);
    }
    println!("{scores:?}");
    for (team, score) in &scores {
        println!("{team}: {score}");
    }
    println!(
        "{:?} {:?}",
        scores.first_key_value(),
        scores.last_key_value()
    );
}
$ cargo run -q
{"Blue": 10, "Green": 20, "Red": 30, "Yellow": 50}
Blue: 10
Green: 20
Red: 30
Yellow: 50
Some(("Blue", 10)) Some(("Yellow", 50))
```

- A `BTreeMap` is used like a `HashMap`: `new`, `insert` and the rest work the same way. The std docs: "An ordered map based on a B-Tree."
- It keeps its keys sorted. `{:?}` prints them in order, and so does a `for` loop over `&scores`. The std docs: iterators such as `iter`, `keys` and `values` "produce their items in key order". Strings are sorted by their bytes, so `Blue` comes before `Green`, and `Yellow` last.
- The order doesn't change from run to run, and doesn't depend on the order of the inserts.
- `first_key_value()` is the pair with the smallest key, and `last_key_value()` the pair with the largest, each inside `Some`: `Some(("Blue", 10))` and `Some(("Yellow", 50))`. They are `None` for an empty map.

The word count from the hash maps lesson, with `BTreeMap` in place of `HashMap`:

```console runnable
$ cat src/main.rs
use std::collections::BTreeMap;

fn main() {
    let mut counts = BTreeMap::new();
    for word in "the cat sat on the mat".split_whitespace() {
        *counts.entry(word).or_insert(0) += 1;
    }
    println!("{counts:?}");
}
$ cargo run -q
{"cat": 1, "mat": 1, "on": 1, "sat": 1, "the": 2}
```

- The entry API is the same: only the `use` and the type changed. The counts print in alphabetical order, the same every run.
- A `BTreeMap`'s keys are compared to sort them, so their type needs `Ord` instead of `Hash`. The std docs: "keys must be of a type that implements the Ord trait, such that two keys can always be compared". The lesson after this one is about what that takes.

### Ranges of keys

A sorted map can hand out the keys between two values:

```console runnable
$ cat src/main.rs
use std::collections::BTreeMap;

fn main() {
    let temps = BTreeMap::from([(6, 11), (9, 15), (12, 21), (15, 23), (18, 19), (21, 14)]);
    for (hour, temp) in temps.range(9..=15) {
        println!("{hour}:00 {temp}°");
    }
    println!("{:?}", temps.range(..13).next_back());
    println!("{:?}", temps.range(13..).next());
}
$ cargo run -q
9:00 15°
12:00 21°
15:00 23°
Some((12, 21))
Some((15, 23))
```

- `temps` maps an hour to a temperature. `BTreeMap::from` builds it from an array of pairs, as `HashMap::from` does.
- `range(9..=15)` walks the pairs with keys from 9 to 15, both included: the 9, 12 and 15 o'clock readings. It skips the rest of the map without looking at it.
- `range(..13)` is every pair with a key below 13, and `next_back()` takes the last of them: the largest key below 13, `(12, 21)`.
- `range(13..)` starts at 13, and `next()` takes the first pair: the smallest key from 13 up, `(15, 23)`.
- The std docs list this among the reasons to use a `BTreeMap`: "You want to find the largest or smallest key that is smaller or larger than something."

A `HashMap` can't do any of this without looking at every key, because its keys are in no order.

### How a B-tree works

A `BTreeMap` keeps its pairs sorted in a tree of nodes on the heap. The std docs: "A B-tree is (like) a binary search tree, but adapted to the natural granularity that modern machines like to consume data at. This means that each node contains an entire array of elements, instead of just a single element." Finding a key starts at the root node and walks down one level at a time, comparing keys along the way. Twice as many keys add about one step, so a map of millions of keys is only a few levels deep. That cost is written O(log(n)), and the last section compares it with the other collections.

## Sets

A set is a collection of values without duplicates: like a map's keys, with no values attached. The std docs: "A hash set implemented as a HashMap where the value is ()."

```console runnable
$ cat src/main.rs
use std::collections::HashSet;

fn main() {
    let mut seen = HashSet::new();
    println!("{} {}", seen.insert("apple"), seen.insert("apple"));
    seen.insert("pear");
    println!(
        "{} {} {}",
        seen.len(),
        seen.contains("pear"),
        seen.contains("fig")
    );
    println!("{seen:?}");
    println!("{} {}", seen.remove("pear"), seen.remove("pear"));
    let words = ["b", "a", "b", "c", "a"];
    let unique: HashSet<&str> = words.into_iter().collect();
    println!("{} unique of {}", unique.len(), words.len());
}
$ cargo run -q
true false
2 true false
{"pear", "apple"}
true false
3 unique of 5
```

- `insert` returns whether the value is new. The std docs: "If the set did not previously contain this value, true is returned. If the set already contained this value, false is returned, and the set is not modified". The first `apple` is new, `true`, and the second isn't, `false`.
- `len` counts the values, 2. `contains` answers whether a value is there: `pear` is, `fig` isn't.
- A `HashSet` stores its values the way a `HashMap` stores its keys, so `{:?}` prints them in arbitrary order: `{"pear", "apple"}`.
- `remove` returns whether the value was there: `true`, then `false`.
- `collect` into a `HashSet` drops the duplicates: `words` has 5 strings and 3 different ones. It is a quick way to count the different values in a list.

A set has no positions to index:

```console runnable
$ cat src/main.rs
use std::collections::HashSet;

fn main() {
    let seen = HashSet::from(["apple", "pear"]);
    println!("{}", seen[0]);
}
$ cargo build -q
error[E0608]: cannot index into a value of type `HashSet<&str>`
 --> src/main.rs:5:24
  |
5 |     println!("{}", seen[0]);
  |                        ^^^

For more information about this error, try `rustc --explain E0608`.
error: could not compile `colls` (bin "colls") due to 1 previous error
```

- [E0608](https://doc.rust-lang.org/error_codes/E0608.html): `cannot index into a value of type HashSet<&str>`. A set implements no `Index` trait: `contains` asks about a value, and a `for` loop walks all of them.

A `BTreeSet` is to a `HashSet` what a `BTreeMap` is to a `HashMap`: sorted, with `Ord` instead of `Hash`. Both can be combined with other sets:

```console runnable
$ cat src/main.rs
use std::collections::BTreeSet;

fn main() {
    let rust = BTreeSet::from(["cy", "ana", "bo"]);
    let go = BTreeSet::from(["bo", "cy", "di"]);
    println!("{rust:?} {:?}", rust.first());
    let both: Vec<&&str> = rust.intersection(&go).collect();
    println!("{both:?}");
    println!("{:?}", &rust | &go);
    println!("{:?}", &rust - &go);
    println!("{:?}", &rust ^ &go);
    println!("{} {}", rust.is_subset(&go), rust.contains("ana"));
}
$ cargo run -q
{"ana", "bo", "cy"} Some("ana")
["bo", "cy"]
{"ana", "bo", "cy", "di"}
{"ana"}
{"ana", "di"}
false true
```

- `rust` and `go` are the names of the people who know each language. `BTreeSet::from` takes the names in any order, and `{:?}` prints them sorted. `first()` is the smallest, `ana`.
- `intersection` walks the values in both sets, `bo` and `cy`. It hands out references to the values, so collecting them gives a `Vec<&&str>`.
- `&rust | &go` is the union, a new set with the values in either set. `&rust - &go` is the difference, the values in `rust` and not in `go`: `ana`. `&rust ^ &go` is the symmetric difference, the values in one set but not both: `ana` and `di`.
- The operators take references and return a new `BTreeSet`, cloning the values into it. The methods `union`, `difference` and `symmetric_difference` return iterators instead, like `intersection`.
- `is_subset` answers whether every value of `rust` is in `go`: `ana` isn't, so `false`. `HashSet` has the same methods and operators, with its values in arbitrary order.

## A queue

A `VecDeque` is a sequence like a `Vec`, fast to change at both ends. The std docs: "A double-ended queue implemented with a growable ring buffer."

```console runnable
$ cat src/main.rs
use std::collections::VecDeque;

fn main() {
    let mut queue = VecDeque::new();
    queue.push_back("first");
    queue.push_back("second");
    queue.push_front("urgent");
    println!("{queue:?} {} {:?}", queue.len(), queue.front());
    println!("{}", queue[1]);
    while let Some(job) = queue.pop_front() {
        println!("doing {job}");
    }
}
$ cargo run -q
["urgent", "first", "second"] 3 Some("urgent")
first
doing urgent
doing first
doing second
```

- `push_back` adds to the back and `push_front` to the front: `urgent` jumps the queue. The std docs: "The “default” usage of this type as a queue is to use push_back to add to the queue, and pop_front to remove from the queue."
- `len` is 3, `front()` is a reference to the first element, inside `Some`, and indexing counts from the front: `queue[1]` is `first`.
- `pop_front` takes the first element out, inside `Some`, and `while let` takes them out until the queue is empty and `pop_front` returns `None`. They come out in the order they stand in the queue.

### The ring buffer

A `VecDeque` keeps its elements in one block of memory, like a `Vec`, but they don't have to start at the beginning of the block:

```console runnable
$ cat src/main.rs
use std::collections::VecDeque;

fn main() {
    let mut ring = VecDeque::with_capacity(4);
    ring.extend([1, 2, 3]);
    println!("{:?} capacity {}", ring.as_slices(), ring.capacity());
    ring.pop_front();
    ring.push_back(4);
    ring.push_back(5);
    println!(
        "{ring:?} {:?} capacity {}",
        ring.as_slices(),
        ring.capacity()
    );
    ring.make_contiguous();
    println!("{:?}", ring.as_slices());
}
$ cargo run -q
([1, 2, 3], []) capacity 4
[2, 3, 4, 5] ([2, 3, 4], [5]) capacity 4
([2, 3, 4, 5], [])
```

- `as_slices` returns the elements as two slices. The std docs: "Returns a pair of slices which contain, in order, the contents of the deque." After `extend([1, 2, 3])`, the elements fill the start of a block with room for 4. The first slice holds them all, and the second is empty.
- `pop_front` takes the 1 out of the first slot, and nothing moves: the deque now starts at the second slot. `push_back(4)` fills the last slot.
- `push_back(5)` finds no room after the 4, so it wraps around to the first slot, the one the 1 left free. The deque is `[2, 3, 4, 5]`, but in memory the 5 comes first: the slices are `[2, 3, 4]` and `[5]`. The capacity stayed 4: nothing was reallocated.
- `make_contiguous` moves the elements so they form one slice again. The std docs: "Rearranges the internal storage of this deque so it is one contiguous slice, which is then returned."

A `Vec` can be used as a queue too, with `remove(0)` to take the first element. It is much slower:

```console runnable
$ cat src/main.rs
use std::collections::VecDeque;
use std::time::Instant;

fn main() {
    let n = 50_000;
    let mut vec: Vec<u64> = (0..n).collect();
    let start = Instant::now();
    let mut sum = 0;
    while !vec.is_empty() {
        sum += vec.remove(0);
    }
    println!(
        "Vec::remove(0), {n} times: sum {sum} in {:?}",
        start.elapsed()
    );

    let mut deque: VecDeque<u64> = (0..n).collect();
    let start = Instant::now();
    let mut sum = 0;
    while let Some(x) = deque.pop_front() {
        sum += x;
    }
    println!(
        "VecDeque::pop_front, {n} times: sum {sum} in {:?}",
        start.elapsed()
    );
}
$ cargo run -q
Vec::remove(0), 50000 times: sum 1249975000 in 201.636917ms
VecDeque::pop_front, 50000 times: sum 1249975000 in 330.291µs
```

- Both loops take 50,000 numbers off the front and add them up, and both sums are the same.
- `remove(0)` moves every element after the first one down a slot, so each call takes time in proportion to the length. The `Vec` took about 200 milliseconds, and the `VecDeque`, which only moves where its front is, about a third of a millisecond: some 600 times faster.
- The times depend on the machine and change from run to run. The difference grows with the length: twice the numbers make the `Vec` loop about four times slower.

## The largest first

A `BinaryHeap` hands out its largest value first. The std docs: "A priority queue implemented with a binary heap. This will be a max-heap."

```console runnable
$ cat src/main.rs
use std::collections::BinaryHeap;

fn main() {
    let mut heap = BinaryHeap::new();
    for n in [3, 1, 4, 1, 5, 9, 2, 6] {
        heap.push(n);
    }
    println!("{heap:?}");
    println!("{:?} {}", heap.peek(), heap.len());
    println!("{:?}", heap.clone().into_sorted_vec());
    while let Some(n) = heap.pop() {
        print!("{n} ");
    }
    println!();
}
$ cargo run -q
[9, 6, 5, 4, 1, 3, 2, 1]
Some(9) 8
[1, 1, 2, 3, 4, 5, 6, 9]
9 6 5 4 3 2 1 1 
```

- `{:?}` prints the heap's elements in the order they are stored in its array, `[9, 6, 5, 4, 1, 3, 2, 1]`: not sorted. A heap only keeps each element at least as large as the two below it in the tree it forms, the ones at index `2 × i + 1` and `2 × i + 2`. The 9 at index 0 is above the 6 and the 5, and the 6 at index 1 is above the 4 and the 1. So the largest element is always at index 0.
- `peek()` reads the largest, 9, inside `Some`, without taking it out. The std docs: "Cost is O(1) in the worst case."
- `into_sorted_vec` turns a heap into a `Vec` in ascending order. It uses the heap up, so it runs on a `clone` here.
- Each `pop` takes the largest element out and moves another element into its place, which then sinks down the tree. The values come out from 9 to 1. The std docs: "The worst case cost of pop on a heap containing n elements is O(log(n))."

For the smallest first, wrap the values in `Reverse`:

```console runnable
$ cat src/main.rs
use std::cmp::Reverse;
use std::collections::BinaryHeap;

fn main() {
    let mut heap = BinaryHeap::new();
    for n in [3, 1, 4] {
        heap.push(Reverse(n));
    }
    println!("{:?}", heap.pop());
    if let Some(Reverse(n)) = heap.pop() {
        println!("{n}");
    }
    let mut jobs = BinaryHeap::new();
    jobs.push((2, "write docs"));
    jobs.push((5, "fix the build"));
    jobs.push((1, "tidy up"));
    while let Some((priority, job)) = jobs.pop() {
        println!("{priority} {job}");
    }
}
$ cargo run -q
Some(Reverse(1))
3
5 fix the build
2 write docs
1 tidy up
```

- `std::cmp::Reverse` wraps a value and turns its order around: `Reverse(1)` is larger than `Reverse(3)`. The std docs on `BinaryHeap`: "Either core::cmp::Reverse or a custom Ord implementation can be used to make BinaryHeap a min-heap."
- `pop` returns `Some(Reverse(1))`, the smallest number in its wrapper. `if let Some(Reverse(n))` takes it out of both: 3.
- Tuples compare by their first field, and by the next only when the first ones are equal. So a heap of `(priority, job)` pairs hands out the job with the highest priority first: 5, then 2, then 1.

## Picking a collection

The std docs give the cost of each collection's operations in a table. `n` is the number of elements, and `i` the index of the element the operation works on:

| | get | insert | remove |
| --- | --- | --- | --- |
| `Vec` | O(1) | O(n-i)* | O(n-i) |
| `VecDeque` | O(1) | O(min(i, n-i))* | O(min(i, n-i)) |
| `HashMap` | O(1)~ | O(1)~* | O(1)~ |
| `BTreeMap` | O(log(n)) | O(log(n)) | O(log(n)) |

- O(1) means the time stays about the same however many elements there are. O(log(n)) grows by about one step each time `n` doubles. O(n-i) grows with the number of elements after index `i`: the elements that have to move.
- `*` marks an amortized cost: the occasional reallocation is spread over all the inserts, as Vec in depth showed. `~` marks an expected cost. The std docs: "It is theoretically possible, though very unlikely, for HashMap to experience significantly worse performance than the expected cost."
- A set costs what its map costs. The std docs: "For Sets, all operations have the cost of the equivalent Map operation."
- `Vec`'s insert and remove are cheap at the end, where `i` is `n`, and dear at the front. `VecDeque`'s are cheap at both ends: `min(i, n-i)` is small near either one.

Looking a value up shows the difference between O(n) and O(1). `contains` on a `Vec` checks the elements one by one, and on a `HashSet` it hashes the value and checks one bucket:

```console runnable
$ cat src/main.rs
use std::collections::HashSet;
use std::time::Instant;

fn main() {
    let n = 20_000;
    let vec: Vec<u64> = (0..n).collect();
    let set: HashSet<u64> = (0..n).collect();

    let start = Instant::now();
    let mut found = 0;
    for x in 0..n {
        if vec.contains(&x) {
            found += 1;
        }
    }
    println!(
        "Vec::contains, {n} times: {found} found in {:?}",
        start.elapsed()
    );

    let start = Instant::now();
    let mut found = 0;
    for x in 0..n {
        if set.contains(&x) {
            found += 1;
        }
    }
    println!(
        "HashSet::contains, {n} times: {found} found in {:?}",
        start.elapsed()
    );
}
$ cargo run -q
Vec::contains, 20000 times: 20000 found in 1.147484626s
HashSet::contains, 20000 times: 20000 found in 3.875667ms
```

- Both find all 20,000 numbers. The `Vec` took over a second, and the `HashSet` about 4 milliseconds: some 300 times faster. Each `Vec::contains` checks, on average, half of the 20,000 elements.
- The std docs' advice on which to use, in short:
  - `Vec` for a sequence, a stack, or values to process later.
  - `VecDeque` for "a queue" or "a double-ended queue".
  - `HashMap` to "associate arbitrary keys with an arbitrary value" or for "a cache".
  - `BTreeMap` for "a map sorted by its keys", ranges, and the smallest and largest keys.
  - A set when "There is no meaningful value to associate with your keys".
  - `BinaryHeap` when you "only ever want to process the “biggest” or “most important” one at any given time".
- std also has a `LinkedList`, a list of separately allocated nodes. Its docs: "It is almost always better to use Vec or VecDeque because array-based containers are generally faster, more memory efficient, and make better use of CPU cache."

## Check yourself

```quiz
id: btreemap-order
question: "A program inserts the keys `\"b\"`, `\"c\"` and `\"a\"` into a `BTreeMap`, then prints it with `{:?}`. In what order are the keys printed?"
options:
  - text: "`a`, `b`, `c`, the same every run"
    correct: true
  - text: "`b`, `c`, `a`: the order they were inserted in"
    why: "A `BTreeMap` keeps its keys sorted, whatever order they came in."
  - text: "An arbitrary order that changes between runs"
    why: "That is a `HashMap`. A `BTreeMap` compares its keys instead of hashing them."
explain: "Iterating a `BTreeMap` hands out its pairs in key order."
```

```quiz
id: set-insert-twice
question: "`seen` is a `HashSet<&str>` that holds `\"apple\"`. What does `seen.insert(\"apple\")` return?"
options:
  - text: "`false`, and the set stays as it was"
    correct: true
  - text: "`true`, and the set holds `apple` twice"
    why: "A set holds each value at most once."
  - text: "`Some(\"apple\")`, the value it replaced"
    why: "That is a map's `insert`. A set's `insert` returns a `bool`: whether the value is new."
explain: "`if !seen.insert(x)` is a common way to spot a value seen before."
```

```quiz
id: range-next-back
question: "`m` is a `BTreeMap` with the keys 6, 9, 12 and 15. What does `m.range(..13).next_back()` return?"
options:
  - text: "The pair with key 12: the largest key below 13"
    correct: true
  - text: "The pair with key 15: the smallest key from 13 up"
    why: "That is `m.range(13..).next()`. `..13` stops before 13."
  - text: "The pair with key 6: the first key in the range"
    why: "`next()` would give that. `next_back()` takes from the end of the range."
explain: "A `range` walks only the keys in it, from either end."
```

```quiz
id: queue-front
question: "Why is a `VecDeque` a better queue than a `Vec` with `remove(0)`?"
options:
  - text: "`remove(0)` moves every other element down a slot, and `pop_front` moves none"
    correct: true
  - text: "A `Vec` can't remove its first element"
    why: "It can, with `remove(0)`. It is slow, not impossible."
  - text: "A `VecDeque` keeps its elements sorted"
    why: "A `VecDeque` keeps them in the order they were pushed. It moves its front instead of its elements."
explain: "In the lesson, 50,000 `remove(0)` calls took about 600 times as long as 50,000 `pop_front` calls."
```

```quiz
id: heap-debug-order
question: "A `BinaryHeap` prints as `[9, 6, 5, 4, 1, 3, 2, 1]`. What does `pop()` return next?"
options:
  - text: "`Some(9)`"
    correct: true
  - text: "`Some(1)`"
    why: "A `BinaryHeap` is a max-heap: `pop` takes the largest value. Wrap the values in `Reverse` for the smallest."
  - text: "It can't be known from the printed order"
    why: "The largest element is always at index 0, the first one printed."
explain: "Only the first element is in its final order. The rest just keep each element at least as large as the two below it."
```

```quiz
id: set-difference
question: "`a` is the `BTreeSet` `{1, 2, 3}`, and `b` is `{2, 3, 4}`. What is `&a - &b`?"
options:
  - text: "`{1}`"
    correct: true
  - text: "`{1, 4}`"
    why: "That is `&a ^ &b`, the values in one set but not both."
  - text: "`{-1, -1, -1}`"
    why: "`-` on sets doesn't subtract numbers: it keeps the values of `a` that aren't in `b`."
explain: "`&a & &b` is the intersection, `&a | &b` the union, `&a - &b` the difference and `&a ^ &b` the symmetric difference."
```

```quiz
id: pick-recent-lines
question: "A program keeps the last 100 lines of a log: each new line goes in, and once there are 100, the oldest comes out. Which collection fits?"
options:
  - text: "`VecDeque`: `push_back` the new line and `pop_front` the oldest"
    correct: true
  - text: "`Vec`: `push` the new line and `remove(0)` the oldest"
    why: "It works, but every `remove(0)` moves the other 99 lines down a slot."
  - text: "`BinaryHeap`: it hands out the oldest line first"
    why: "A heap hands out its largest value first, not the one that went in first."
explain: "A queue adds at one end and takes from the other, both cheap in a `VecDeque`."
```

```command
id: explain-e0608
question: Print rustc's full explanation of E0608, the error for indexing a value whose type has no `Index` impl, such as a set.
accept: [rustc --explain E0608]
pattern: '^rustc --explain E0608$'
placeholder: rustc …
```

## Practice

```task
id: word-index
title: Index the words
goal: |
  `~/lab/crates/wordindex` is a library with one function left as `todo!()`: `index` lists each word of a text, in lower case, with the numbers of the lines it appears on, counting from 1. The words and the line numbers come in order, and a line counts once for a word, however many times the word is on it: `"a b\nB c"` gives `{"a": {1}, "b": {1, 2}, "c": {2}}`.
hints:
  - "`text.lines().enumerate()` hands out each line with its index, which starts at 0, so the line number is `i + 1`."
  - "A `BTreeMap<String, BTreeSet<usize>>` keeps the words sorted, and each word's set keeps its line numbers sorted and without duplicates."
  - "`words.entry(word.to_lowercase()).or_default().insert(i + 1);` adds a line number to a word, with an empty set the first time."
folder: /home/learner/lab/crates/wordindex
setup: |
  @include shared/other-collections.sh
checks:
  - name: index passes the tests
    run: |
      sy-test /home/learner/lab/crates/wordindex <<'RS'
      use std::collections::{BTreeMap, BTreeSet};
      use wordindex::index;

      #[test]
      fn words_with_their_lines() {
          let expected = BTreeMap::from([
              (String::from("cat"), BTreeSet::from([1])),
              (String::from("mat"), BTreeSet::from([3])),
              (String::from("on"), BTreeSet::from([2])),
              (String::from("sat"), BTreeSet::from([2])),
              (String::from("the"), BTreeSet::from([1, 3])),
          ]);
          assert_eq!(index("the cat\nsat on\nthe mat"), expected);
      }

      #[test]
      fn a_line_counts_once_in_any_case() {
          let found = index("Go go GO\n\nstop");
          let words: Vec<&String> = found.keys().collect();
          assert_eq!(words, ["go", "stop"]);
          assert_eq!(found["go"], BTreeSet::from([1]));
          assert_eq!(found["stop"], BTreeSet::from([3]));
      }

      #[test]
      fn no_text_no_words() {
          assert!(index("").is_empty());
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/wordindex
    expect: ok
solution: |
  cd /home/learner/lab/crates/wordindex
  cat > src/lib.rs <<'RS'
  use std::collections::{BTreeMap, BTreeSet};

  /// Each word in `text`, in lower case, with the numbers of the lines it is on, counting from 1:
  /// "a b\nB c" gives {"a": {1}, "b": {1, 2}, "c": {2}}.
  pub fn index(text: &str) -> BTreeMap<String, BTreeSet<usize>> {
      let mut words: BTreeMap<String, BTreeSet<usize>> = BTreeMap::new();
      for (i, line) in text.lines().enumerate() {
          for word in line.split_whitespace() {
              words.entry(word.to_lowercase()).or_default().insert(i + 1);
          }
      }
      words
  }
  RS
  cargo build
```

```task
id: first-repeat
title: The first repeat
goal: |
  `~/lab/crates/repeats` is a library with one function left as `todo!()`: `first_repeat` finds the first word of a text that already appeared earlier in it, in any case, and returns it as it is written the second time. In `"To be or not to be"`, `to` is the first word to come up a second time, so the result is `Some("to")`. A text with no repeated word gives `None`.
hints:
  - "Keep the words seen so far in a `HashSet<String>`, in lower case."
  - "`seen.insert(word.to_lowercase())` returns `false` when the word was already there: that word is the answer."
  - "Clippy calls a `for` loop that returns the first match `manual_find`. `find` on the words does the same in one line: `text.split_whitespace().find(|word| !seen.insert(word.to_lowercase()))`."
folder: /home/learner/lab/crates/repeats
setup: |
  @include shared/other-collections.sh
checks:
  - name: first_repeat passes the tests
    run: |
      sy-test /home/learner/lab/crates/repeats <<'RS'
      use repeats::first_repeat;

      #[test]
      fn the_first_word_seen_twice() {
          assert_eq!(first_repeat("to be or not to be"), Some("to"));
          assert_eq!(first_repeat("a b c b a"), Some("b"));
      }

      #[test]
      fn case_does_not_matter() {
          assert_eq!(first_repeat("To be or not to be"), Some("to"));
          assert_eq!(first_repeat("Go GO"), Some("GO"));
      }

      #[test]
      fn no_repeat() {
          assert_eq!(first_repeat("one two three"), None);
          assert_eq!(first_repeat(""), None);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/repeats
    expect: ok
solution: |
  cd /home/learner/lab/crates/repeats
  cat > src/lib.rs <<'RS'
  use std::collections::HashSet;

  /// The first word in `text` that already appeared earlier in it, in any case, as it is written
  /// the second time: "To be or not to be" gives Some("to").
  pub fn first_repeat(text: &str) -> Option<&str> {
      let mut seen = HashSet::new();
      text.split_whitespace()
          .find(|word| !seen.insert(word.to_lowercase()))
  }
  RS
  cargo build
```

```task
id: take-turns
title: Take turns
goal: |
  `~/lab/crates/rounds` is a library with one function left as `todo!()`: `finish_order` runs jobs that take turns, and returns their names in the order they finish. Each job is a name and the units of work it needs. On each turn, the job at the front of the line does up to `slice` units; if it has work left, it goes to the back of the line. With the jobs `[("a", 3), ("b", 1), ("c", 2)]` and a slice of 1, `b` finishes first, then `c`, then `a`.
hints:
  - "`VecDeque::from(jobs.to_vec())` makes a queue of the jobs, in order."
  - "`while let Some((name, work)) = line.pop_front()` takes a turn. When `work <= slice` the job is done; otherwise `push_back((name, work - slice))`."
folder: /home/learner/lab/crates/rounds
setup: |
  @include shared/other-collections.sh
checks:
  - name: finish_order passes the tests
    run: |
      sy-test /home/learner/lab/crates/rounds <<'RS'
      use rounds::finish_order;

      #[test]
      fn a_slice_of_one() {
          assert_eq!(finish_order(&[("a", 3), ("b", 1), ("c", 2)], 1), ["b", "c", "a"]);
      }

      #[test]
      fn bigger_slices() {
          assert_eq!(finish_order(&[("a", 3), ("b", 1), ("c", 2)], 2), ["b", "c", "a"]);
          assert_eq!(finish_order(&[("a", 5), ("b", 2), ("c", 4)], 3), ["b", "a", "c"]);
      }

      #[test]
      fn a_slice_that_fits_every_job() {
          assert_eq!(finish_order(&[("a", 3), ("b", 1), ("c", 2)], 5), ["a", "b", "c"]);
      }

      #[test]
      fn no_jobs() {
          assert!(finish_order(&[], 1).is_empty());
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/rounds
    expect: ok
solution: |
  cd /home/learner/lab/crates/rounds
  cat > src/lib.rs <<'RS'
  use std::collections::VecDeque;

  /// The names of `jobs`, each a name and the units of work it needs, in the order they finish
  /// when they take turns: each turn, the job at the front does up to `slice` units, and goes to
  /// the back of the line if it has work left. `slice` is at least 1.
  pub fn finish_order(jobs: &[(&str, u32)], slice: u32) -> Vec<String> {
      let mut line = VecDeque::from(jobs.to_vec());
      let mut done = Vec::new();
      while let Some((name, work)) = line.pop_front() {
          if work <= slice {
              done.push(name.to_string());
          } else {
              line.push_back((name, work - slice));
          }
      }
      done
  }
  RS
  cargo build
```
