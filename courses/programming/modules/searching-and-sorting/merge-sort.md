---
id: merge-sort
title: Merge sort
summary: "Two sorted lists are easy to combine into one, and that is all merge sort needs: split the list in half, sort each half the same way, and merge them. Write the merge with two indexes, the sort as a recursive function, and count why it needs about n × log₂ n comparisons where the last two sorts needed n²/2."
minutes: 40
objectives:
  - Merge two sorted lists into one sorted list by walking both with two indexes, taking the smaller front item each time
  - Write merge sort as a recursive function with a base case of one item, and trace its splits and merges
  - Explain divide and conquer, count merge sort's work as about n × log₂ n comparisons, and name what it costs in memory
sources:
  - title: Merge sort, Wikipedia
    url: https://en.wikipedia.org/wiki/Merge_sort
  - title: Vec, method extend_from_slice
    url: https://doc.rust-lang.org/std/vec/struct.Vec.html#method.extend_from_slice
  - title: Primitive type slice, method to_vec
    url: https://doc.rust-lang.org/std/primitive.slice.html#method.to_vec
resources:
  - title: Hello Algo, Merge sort
    url: https://www.hello-algo.com/en/chapter_sorting/merge_sort/
    kind: book
    note: The split and merge stages drawn as a tree, with Rust code and its cost worked out.
  - title: CS50x, Lecture 3 notes
    url: https://cs50.harvard.edu/x/notes/3/
    kind: article
    note: Harvard's lecture builds up to merge sort from the same selection and insertion sorts, and compares their running times.
---

Two teachers have each marked a pile of exams and sorted their pile, lowest mark on top. You need one sorted pile. You do not start again from scratch: you look at the top paper of each pile, take the lower of the two, and repeat. Sorted piles combine quickly. Now turn that around: give a huge unsorted pile to two helpers, have each sort half, and combine their halves. They can do the same with their halves, and so on, until every pile is a single paper, which is sorted already. That is merge sort, and it is the first sort in this module fast enough for a million items.

## Merging two sorted lists

To **merge** two sorted lists is to combine them into one sorted list. Keep one finger on the front of each list. Compare the two items under your fingers, take the smaller into the new list, and move that finger on. When one list runs out, everything left in the other is bigger than all you took, and already in order, so it goes on the end as it is:

```text
left:  [12  25  31]          right: [9  18  25  40  44]
        ^                            ^
12 or 9?   take 9 from right    merged: 9
12 or 18?  take 12 from left    merged: 9 12
25 or 18?  take 18 from right   merged: 9 12 18
25 or 25?  take 25 from left    merged: 9 12 18 25
31 or 25?  take 25 from right   merged: 9 12 18 25 25
31 or 40?  take 31 from left    merged: 9 12 18 25 25 31
left has run out: add the rest of right, 40 44
                                merged: 9 12 18 25 25 31 40 44
```

Each comparison places one item, so merging lists with n items between them takes at most n comparisons.

```rust
// merges two sorted lists into one sorted list
fn merge(left: &[u32], right: &[u32]) -> Vec<u32> {
    let mut merged = Vec::new();
    let mut i = 0; // the next item of left to look at
    let mut j = 0; // the next item of right to look at
    while i < left.len() && j < right.len() {
        if left[i] <= right[j] {
            merged.push(left[i]);
            i += 1;
        } else {
            merged.push(right[j]);
            j += 1;
        }
    }
    // one list has run out, and the rest of the other is already in order
    merged.extend_from_slice(&left[i..]);
    merged.extend_from_slice(&right[j..]);
    merged
}

fn main() {
    // two teachers' piles of marked papers, each sorted by mark
    let pile_a = [12, 25, 31];
    let pile_b = [9, 18, 25, 40, 44];
    println!("{:?}", merge(&pile_a, &pile_b));
    println!("{:?}", merge(&[], &pile_b));
}
```

```console
$ cargo run
   Compiling papers v0.1.0 (/home/learner/lab/searching-and-sorting/papers)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/papers`
[9, 12, 18, 25, 25, 31, 40, 44]
[9, 18, 25, 40, 44]
```

- `i` and `j` are the two fingers: the index of the next item to look at in each list.
- `while i < left.len() && j < right.len()` goes on while both lists have items left.
- `left[i] <= right[j]` compares the two front items. The smaller is pushed onto `merged`, and only its finger moves on.
- On a tie, `<=` takes from the left list first. That keeps equal items in the order they came in, so a merge sort built on it is stable, like insertion sort.
- `extend_from_slice` adds a copy of every item of a slice to the end of a vector, like a `push` for each. `&left[i..]` is what is left of `left`, a slice from [[lists]]; one of the two leftovers is always empty, and adding an empty slice does nothing.
- The second call shows a list merged with an empty one: the loop never runs, and the leftovers are the whole of `pile_b`.

## Split, sort, merge

Now the sort. A list of one item, or none, is already sorted. Any longer list is split in half; each half is sorted by merge sort itself; and the two sorted halves are merged. A function that calls itself is **recursive**, from [[recursion]], and merge sort has both parts every recursive function needs:

- the **base case**, which answers without calling itself: a list of 0 or 1 items is returned as it is;
- the **recursive case**, which calls itself on smaller lists: the two halves.

```rust
fn merge_sort(list: &[u32]) -> Vec<u32> {
    // a list of none or one item is already sorted
    if list.len() <= 1 {
        return list.to_vec();
    }
    let mid = list.len() / 2;
    let left = merge_sort(&list[..mid]);
    let right = merge_sort(&list[mid..]);
    merge(&left, &right)
}

fn main() {
    let marks = [38, 27, 43, 3, 9, 82, 10];
    let sorted = merge_sort(&marks);
    println!("{:?}", sorted);
    println!("{:?}", marks);
}
```

With the same `merge` function above it in `src/main.rs`:

```console
$ cargo run
   Compiling papers v0.1.0 (/home/learner/lab/searching-and-sorting/papers)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/papers`
[3, 9, 10, 27, 38, 43, 82]
[38, 27, 43, 3, 9, 82, 10]
```

- `list.to_vec()` copies the short list into a new vector, because the function promises to return a `Vec<u32>`, a list of its own.
- `mid = list.len() / 2` is where to split. For 7 items it is 3: `&list[..3]` is the first three, `&list[3..]` the other four. The slices copy nothing, as in [[lists]].
- `merge_sort(&list[..mid])` sorts the left half by calling the function again, on a list half as long. Each call keeps going down until it reaches the base case, then returns its sorted vector.
- `merge(&left, &right)` combines the two sorted halves, and that is the answer.
- Unlike selection and insertion sort, this merge sort is not in place: it borrows the list with `&`, never changes it, and returns a new sorted vector. `marks` is printed unchanged.

Splitting a problem into smaller problems of the same kind, solving each, and combining their answers is called **divide and conquer**. Here is merge sort's whole run on seven marks, first all the splitting, then all the merging:

```text
split                [38 27 43 3 9 82 10]
                    /                    \
            [38 27 43]                  [3 9 82 10]
            /        \                  /          \
        [38]      [27 43]           [3 9]        [82 10]
                  /     \           /    \       /     \
               [27]    [43]       [3]    [9]  [82]    [10]

merge          [27]    [43]       [3]    [9]  [82]    [10]
                  \     /           \    /       \     /
        [38]      [27 43]           [3 9]        [10 82]
            \        /                  \          /
            [27 38 43]                  [3 9 10 82]
                    \                    /
                 [3 9 10 27 38 43 82]
```

The computer does not do all the splits first, though. It finishes the left half completely before it starts on the right, the way the call stack of [[functions]] runs one call to its end before the next. This version prints every call, indented by how deep it is. It uses the same `merge`, so keep that above it:

```rust
// merge sort, printing each call indented by how deep it is
fn merge_sort(list: &[u32], depth: usize) -> Vec<u32> {
    let indent = "    ".repeat(depth);
    if list.len() <= 1 {
        println!("{}{:?} is sorted already", indent, list);
        return list.to_vec();
    }
    let mid = list.len() / 2;
    println!("{}split {:?} into {:?} and {:?}", indent, list, &list[..mid], &list[mid..]);
    let left = merge_sort(&list[..mid], depth + 1);
    let right = merge_sort(&list[mid..], depth + 1);
    let merged = merge(&left, &right);
    println!("{}merge {:?} and {:?} into {:?}", indent, left, right, merged);
    merged
}

fn main() {
    let marks = [38, 27, 43, 3, 9, 82, 10];
    merge_sort(&marks, 0);
}
```

```console
$ cargo run
   Compiling papers v0.1.0 (/home/learner/lab/searching-and-sorting/papers)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
     Running `target/debug/papers`
split [38, 27, 43, 3, 9, 82, 10] into [38, 27, 43] and [3, 9, 82, 10]
    split [38, 27, 43] into [38] and [27, 43]
        [38] is sorted already
        split [27, 43] into [27] and [43]
            [27] is sorted already
            [43] is sorted already
        merge [27] and [43] into [27, 43]
    merge [38] and [27, 43] into [27, 38, 43]
    split [3, 9, 82, 10] into [3, 9] and [82, 10]
        split [3, 9] into [3] and [9]
            [3] is sorted already
            [9] is sorted already
        merge [3] and [9] into [3, 9]
        split [82, 10] into [82] and [10]
            [82] is sorted already
            [10] is sorted already
        merge [82] and [10] into [10, 82]
    merge [3, 9] and [10, 82] into [3, 9, 10, 82]
merge [27, 38, 43] and [3, 9, 10, 82] into [3, 9, 10, 27, 38, 43, 82]
```

`"    ".repeat(depth)` is four spaces `depth` times, the `repeat` of [[text]], and `depth + 1` is passed down to each half. Read down the left edge: the first call splits, then its left half is sorted completely, down to single items and back up, before the right half starts.

## Why it is so fast

Look at the merge rows of the drawing. Each row merges every item once, and merging costs at most one comparison per item, so each row costs at most n comparisons. The number of rows is how many times n can be halved down to 1: log₂ n, as in binary search. So merge sort takes about n × log₂ n comparisons. Counted, on mixed-up lists, with the comparisons added up in a `&mut` counter passed down every call:

```rust
// merge and merge sort, counting every comparison in `count`
fn merge(left: &[u32], right: &[u32], count: &mut u64) -> Vec<u32> {
    let mut merged = Vec::new();
    let mut i = 0;
    let mut j = 0;
    while i < left.len() && j < right.len() {
        *count += 1;
        if left[i] <= right[j] {
            merged.push(left[i]);
            i += 1;
        } else {
            merged.push(right[j]);
            j += 1;
        }
    }
    merged.extend_from_slice(&left[i..]);
    merged.extend_from_slice(&right[j..]);
    merged
}

fn merge_sort(list: &[u32], count: &mut u64) -> Vec<u32> {
    if list.len() <= 1 {
        return list.to_vec();
    }
    let mid = list.len() / 2;
    let left = merge_sort(&list[..mid], count);
    let right = merge_sort(&list[mid..], count);
    merge(&left, &right, count)
}

fn main() {
    for n in [10, 1000, 1_000_000] {
        // the numbers 0 to n - 1, well mixed up
        let mut mixed = Vec::new();
        for x in 0..n {
            mixed.push(x * 4271 % n);
        }
        let mut count = 0;
        let sorted = merge_sort(&mixed, &mut count);
        let n = n as u64;
        println!(
            "{:>7} items, last is {:>6}: {:>8} comparisons; selection sort makes {:>12}",
            n,
            sorted[sorted.len() - 1],
            count,
            n * (n - 1) / 2
        );
    }
}
```

```console
$ cargo run
   Compiling papers v0.1.0 (/home/learner/lab/searching-and-sorting/papers)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/papers`
     10 items, last is      9:       15 comparisons; selection sort makes           45
   1000 items, last is    999:     8816 comparisons; selection sort makes       499500
1000000 items, last is 999999: 16406288 comparisons; selection sort makes 499999500000
```

- `x * 4271 % n` jumbles the numbers 0 to n - 1, each exactly once, so every list has a known answer: its last item, once sorted, is n - 1.
- `count: &mut u64` is one counter lent to every call, so they all add to the same number. `u64` holds the big counts, and `n as u64` turns `n` into one too, the conversion from [[how-computers-store-data]].
- A thousand items take 8,816 comparisons, close to 1000 × log₂ 1000, about 10,000. Selection sort needed 499,500.
- A million items take about 16 million comparisons, a fraction of a second. Selection sort would need half a million million: minutes of work.

[[efficiency]] writes this as O(n log n). It is the best a sort that only compares items can do, and Rust's own sorts, in the next lesson, are built around the same idea. The price is memory: this merge sort builds new vectors as it merges, so it needs room for another copy of the list, where selection and insertion sort needed none.

## Check yourself

```rust
fn main() {
    let left = [2, 7, 9];
    let right = [3, 4, 10, 11];
    let mut merged = Vec::new();
    let mut i = 0;
    let mut j = 0;
    while i < left.len() && j < right.len() {
        if left[i] <= right[j] {
            print!("L{} ", left[i]);
            merged.push(left[i]);
            i += 1;
        } else {
            print!("R{} ", right[j]);
            merged.push(right[j]);
            j += 1;
        }
    }
    merged.extend_from_slice(&left[i..]);
    merged.extend_from_slice(&right[j..]);
    println!("{:?}", merged);
}
```

```quiz
id: predict-merge-steps
question: "This merge prints where each item it takes inside the loop comes from, then the merged list. What does it print?"
options:
  - text: "`L2 R3 R4 L7 L9 [2, 3, 4, 7, 9, 10, 11]`"
    correct: true
  - text: "`L2 R3 R4 L7 L9 R10 R11 [2, 3, 4, 7, 9, 10, 11]`"
    why: "The loop stops as soon as `left` runs out after the 9. The 10 and 11 are added by `extend_from_slice`, which prints nothing."
  - text: "`L2 L7 L9 R3 R4 R10 R11 [2, 7, 9, 3, 4, 10, 11]`"
    why: "Each turn compares the two front items, so the lists are interleaved, not joined end to end."
  - text: "`R3 L2 R4 L7 L9 [2, 3, 4, 7, 9, 10, 11]`"
    why: "2 is smaller than 3, so the first item taken is the 2 from the left."
explain: "Five items are taken by comparing; the rest of `right` is already in order and goes on the end."
```

```rust
fn main() {
    let list = [5, 1, 4, 2, 3];
    let mid = list.len() / 2;
    println!("{:?} {:?}", &list[..mid], &list[mid..]);
}
```

```quiz
id: predict-split
question: "How does merge sort split this list of 5? What does the program print?"
options:
  - text: "`[5, 1] [4, 2, 3]`"
    correct: true
  - text: "`[5, 1, 4] [2, 3]`"
    why: "`5 / 2` is 2 in whole-number division, so the left half gets two items."
  - text: "`[5, 1] [2, 3]`"
    why: "`..mid` stops before index 2 and `mid..` starts at it, so the 4 at index 2 is in the right half."
  - text: "`[1, 5] [2, 3, 4]`"
    why: "Splitting only cuts the list; nothing is sorted until the halves are merged."
explain: "An odd length gives the right half the extra item; every item is in exactly one half."
```

```rust
fn merge_sort(list: &[u32], calls: &mut u32) -> Vec<u32> {
    *calls += 1;
    if list.len() <= 1 {
        return list.to_vec();
    }
    let mid = list.len() / 2;
    let left = merge_sort(&list[..mid], calls);
    let right = merge_sort(&list[mid..], calls);
    // put the two halves together without comparing: enough to count the calls
    let mut both = left;
    both.extend_from_slice(&right);
    both
}

fn main() {
    let mut calls = 0;
    merge_sort(&[40, 10, 30, 20], &mut calls);
    println!("{}", calls);
}
```

```quiz
id: predict-calls
question: "This program counts how many times `merge_sort` is called while it splits a list of 4. What does it print?"
options:
  - text: "`7`"
    correct: true
  - text: "`4`"
    why: "There are 4 calls on single items, but also one on the whole list and one on each half."
  - text: "`3`"
    why: "That counts only the calls that split. The calls on single items count too: they are the base case."
  - text: "`2`"
    why: "Each of the two halves is split again, down to single items."
explain: "One call on 4 items, two on 2 items, four on 1 item: 1 + 2 + 4 = 7."
```

```quiz
id: base-case
question: "Why is merge sort's base case `list.len() <= 1` and not `list.len() == 0`?"
options:
  - text: "A list of 1 splits into an empty list and the same list of 1, so with `== 0` that call would repeat forever"
    correct: true
  - text: "A list of 1 cannot be sliced"
    why: "`&list[..0]` and `&list[0..]` are both fine; the trouble is that the right one is the same list again."
  - text: "It is only faster; `== 0` gives the same answer"
    why: "With `== 0`, a one-item list never reaches the base case, and the program overflows its stack."
explain: "Every recursive call must be on a smaller list. Splitting one item does not make it smaller."
```

## Practice

The tasks' **Prepare** buttons make their packages in `~/lab/searching-and-sorting`, if they are not there: `platforms` and `rainfall`.

```task
id: merge-platforms
title: Merge two platforms' departures
goal: |
  `~/lab/searching-and-sorting/platforms` is a library for a station with two platforms. Each platform's departure times, written as hhmm, are already in order. Write `merge(a, b)`, which gives one list of every departure, in order, by merging: walk both lists with two indexes and take the earlier time each time, with no `.sort` method. Times that appear on both platforms appear twice. So `merge(&[605, 720, 845], &[630, 720, 900, 1015])` is `[605, 630, 720, 720, 845, 900, 1015]`. No warnings.
hints:
  - "Start from the lesson's `merge`: two indexes, a `while` that runs while both lists have items left, and `<=` to choose."
  - "When one list runs out, add what is left of the other with `extend_from_slice(&b[j..])`."
  - "A platform with no departures is an empty slice; your loop should simply not run."
folder: /home/learner/lab/searching-and-sorting/platforms
setup: |
  @include shared/merge.sh
checks:
  - name: merge combines two platforms' times in order
    run: |
      sy-test /home/learner/lab/searching-and-sorting/platforms <<'RS'
      use platforms::merge;

      #[test]
      fn interleaved() {
          assert_eq!(merge(&[605, 720, 845], &[630, 720, 900, 1015]), vec![605, 630, 720, 720, 845, 900, 1015]);
          assert_eq!(merge(&[1, 3, 5, 7], &[2, 4, 6, 8]), vec![1, 2, 3, 4, 5, 6, 7, 8]);
      }

      #[test]
      fn one_after_the_other() {
          assert_eq!(merge(&[600, 610], &[1200, 1300, 1400]), vec![600, 610, 1200, 1300, 1400]);
          assert_eq!(merge(&[1200, 1300, 1400], &[600, 610]), vec![600, 610, 1200, 1300, 1400]);
      }

      #[test]
      fn empty_platforms() {
          assert_eq!(merge(&[], &[700, 800]), vec![700, 800]);
          assert_eq!(merge(&[700, 800], &[]), vec![700, 800]);
          assert_eq!(merge(&[], &[]), Vec::<u32>::new());
      }
      RS
    expect: ok
  - name: src/lib.rs calls no .sort method
    run: grep -c -F '.sort' /home/learner/lab/searching-and-sorting/platforms/src/lib.rs
    expect: "0"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/searching-and-sorting/platforms
    expect: no warnings
solution: |
  cd /home/learner/lab/searching-and-sorting/platforms
  cat > src/lib.rs <<'RS'
  // Merges the departure times of two platforms, each list already in order,
  // into one list in order that keeps every time, repeated times included.
  pub fn merge(a: &[u32], b: &[u32]) -> Vec<u32> {
      let mut merged = Vec::new();
      let mut i = 0;
      let mut j = 0;
      while i < a.len() && j < b.len() {
          if a[i] <= b[j] {
              merged.push(a[i]);
              i += 1;
          } else {
              merged.push(b[j]);
              j += 1;
          }
      }
      merged.extend_from_slice(&a[i..]);
      merged.extend_from_slice(&b[j..]);
      merged
  }
  RS
  cargo build
```

```task
id: fix-rainfall
title: Stop the endless split
goal: |
  `~/lab/searching-and-sorting/rainfall` sorts a fortnight of rainfall with a merge sort, but it crashes with `thread 'main' has overflowed its stack` before printing anything. Its base case is wrong. Fix it, so the program prints `sorted: [0, 0, 0, 1, 2, 3, 4, 6, 7, 8, 9, 12, 15, 25]` and `driest 0 mm, wettest 25 mm`, with no warnings.
hints:
  - "Follow a list of one item through `merge_sort`: what are `&list[..mid]` and `&list[mid..]` when the length is 1?"
  - "The right half of a one-item list is the same one-item list, so the calls never get smaller. Which lists are already sorted?"
  - "A list of 0 or 1 items is sorted: `if list.len() <= 1`."
folder: /home/learner/lab/searching-and-sorting/rainfall
setup: |
  @include shared/merge.sh
checks:
  - name: The program prints the sorted rainfall, driest and wettest
    run: sy-run /home/learner/lab/searching-and-sorting/rainfall
    expect: |-
      sorted: [0, 0, 0, 1, 2, 3, 4, 6, 7, 8, 9, 12, 15, 25]
      driest 0 mm, wettest 25 mm
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/searching-and-sorting/rainfall
    expect: no warnings
solution: |
  cd /home/learner/lab/searching-and-sorting/rainfall
  sed -i 's/if list.len() == 0 {/if list.len() <= 1 {/' src/main.rs
  cargo run
```

````mistakes Common mistakes in a merge sort
- **A base case that a list never reaches.** With `if list.len() == 0`, a one-item list splits into an empty list and itself, and calls `merge_sort` on itself again, forever. Every call takes a frame on the stack, from [[recursion]], until it runs out:

  ```text
  thread 'main' (817223) has overflowed its stack
  fatal runtime error: stack overflow, aborting
  ```

  Every recursive call must be on a smaller list: stop at `len() <= 1`.
- **Forgetting the leftovers.** A merge that stops when one list runs out, with no `extend_from_slice` after the loop, loses the rest of the other list: merging `[12, 25, 31]` and `[9, 18, 25, 40, 44]` gives `[9, 12, 18, 25, 25, 31]`, with 40 and 44 gone. No error; just missing items.
- **Splitting around the middle instead of at it.** `&list[mid + 1..]` for the right half skips the item at `mid`. A sort of seven marks comes back with four, `[9, 10, 38, 43]`. The halves are `..mid` and `mid..`, which between them hold every index once.
- **`<` instead of `<=` in the merge.** The result is still sorted, but on a tie the item from the right half goes first, so items with equal keys can change order, and the sort is no longer stable.
````

## Words from this lesson

- **merge**: combine two sorted lists into one sorted list, by taking the smaller front item again and again.
- **merge sort**: sorting by splitting the list in half, sorting each half with merge sort, and merging the two.
- **divide and conquer**: solving a problem by splitting it into smaller problems of the same kind, solving those, and combining their answers.
- **base case** and **recursive case**: the input a recursive function answers directly, and the inputs it answers by calling itself on something smaller.
- **`extend_from_slice`**: adds a copy of every item of a slice to the end of a vector.
- **n × log₂ n**: about how many comparisons merge sort makes for n items: about 10,000 for a thousand, about 20 million for a million.
