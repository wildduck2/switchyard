---
id: insertion-sort
title: Insertion sort
summary: "Sort the way you pick up a hand of cards: take each item in turn and slide it left into its place among the ones before it. Write it with a `while` loop and `swap`, see why it is fast on a list that is nearly sorted, and learn what makes a sort stable."
minutes: 35
objectives:
  - Sort a list in place with an insertion sort that moves each item left past the bigger items before it
  - Count an insertion sort's comparisons in its best and worst case, and say when it beats selection sort
  - Explain what a stable sort is, why insertion sort is one, and how a `>=` instead of `>` breaks that
sources:
  - title: Insertion sort, Wikipedia
    url: https://en.wikipedia.org/wiki/Insertion_sort
  - title: The Rust Reference, Lazy boolean operators
    url: https://doc.rust-lang.org/reference/expressions/operator-expr.html#lazy-boolean-operators
  - title: Primitive type slice, method swap
    url: https://doc.rust-lang.org/std/primitive.slice.html#method.swap
resources:
  - title: Hello Algo, Insertion sort
    url: https://www.hello-algo.com/en/chapter_sorting/insertion_sort/
    kind: book
    note: The card-hand picture drawn step by step, with Rust code and its best and worst cases.
  - title: Hello Algo, Sorting algorithms
    url: https://www.hello-algo.com/en/chapter_sorting/sorting_algorithm/
    kind: book
    note: "What stable and in place mean for a sort, with a picture of equal items keeping their order."
---

You are dealt a hand of cards one at a time. You do not wait for all of them and then search for the smallest. Each time a card arrives, you slide it into its place among the cards already in your hand, which are always in order. When the last card arrives, your hand is sorted. That is the second sorting algorithm, and on a list that is almost in order already it is the fastest of the three you write by hand.

## Insert each item into its place

The **insertion sort** keeps a sorted part on the left, like selection sort, but grows it differently. A list of one item is already sorted, so the sorted part starts as the first item. Then, for each item after it:

1. Take the next item, the first one not yet sorted.
2. While the item to its left is bigger, swap the two: the new item steps one place left.
3. Stop when the item to its left is not bigger, or when it reaches the front. The sorted part is now one item longer.

Here it is on the same five marks as the last lesson. The `|` is the end of the sorted part:

```text
start          [ 29 | 10  14  37  13 ]
insert 10:     10 < 29, swap; at the front, stop
               [ 10  29 | 14  37  13 ]
insert 14:     14 < 29, swap; 14 > 10, stop
               [ 10  14  29 | 37  13 ]
insert 37:     37 > 29, stop at once
               [ 10  14  29  37 | 13 ]
insert 13:     13 < 37, swap; 13 < 29, swap; 13 < 14, swap; 13 > 10, stop
               [ 10  13  14  29  37 ]
```

Each step solves a problem one item bigger than the last, using the answer to the smaller one: sorting the first four items, then inserting the fifth into them. That is decrease and conquer again, as in binary search, shrinking the problem by one item instead of by half.

## Insertion sort in Rust

```rust
fn insertion_sort(list: &mut [u32]) {
    for i in 1..list.len() {
        // move the item at i left until the one before it is not bigger
        let mut j = i;
        while j > 0 && list[j - 1] > list[j] {
            list.swap(j - 1, j);
            j -= 1;
        }
    }
}

fn main() {
    let mut marks = [29, 10, 14, 37, 13];
    println!("before: {:?}", marks);
    insertion_sort(&mut marks);
    println!("after:  {:?}", marks);
}
```

```console
$ cargo run
   Compiling hand v0.1.0 (/home/learner/lab/searching-and-sorting/hand)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/hand`
before: [29, 10, 14, 37, 13]
after:  [10, 13, 14, 29, 37]
```

- `for i in 1..list.len()` takes each item after the first, the one that starts as the sorted part. On an empty list, or a list of one, the range is empty and nothing happens.
- `j` is where the new item is now. It starts at `i` and goes down by one with every swap.
- `while j > 0 && list[j - 1] > list[j]` keeps going while the item has a neighbour on its left, `j > 0`, and that neighbour is bigger. The order of the two tests matters: `&&` checks its right side only when the left side is `true`, the short-circuit evaluation of [[expressions-and-operators]]. `j > 0` is a guard, so `list[j - 1]` is never read when `j` is 0.
- `list.swap(j - 1, j)` steps the item one place left, and `j -= 1` follows it.

The same sort, printing the list after each item is inserted, and where it ended up:

```rust
// insertion sort, printing the list after each item is inserted
fn insertion_sort(list: &mut [u32]) {
    for i in 1..list.len() {
        let mut j = i;
        while j > 0 && list[j - 1] > list[j] {
            list.swap(j - 1, j);
            j -= 1;
        }
        println!("insert index {}: moved to {}: {:?}", i, j, list);
    }
}

fn main() {
    let mut marks = [29, 10, 14, 37, 13];
    println!("start:          {:?}", marks);
    insertion_sort(&mut marks);
}
```

```console
$ cargo run
   Compiling hand v0.1.0 (/home/learner/lab/searching-and-sorting/hand)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/hand`
start:          [29, 10, 14, 37, 13]
insert index 1: moved to 0: [10, 29, 14, 37, 13]
insert index 2: moved to 1: [10, 14, 29, 37, 13]
insert index 3: moved to 3: [10, 14, 29, 37, 13]
insert index 4: moved to 1: [10, 13, 14, 29, 37]
```

The 37 at index 3 does not move at all: one comparison with 29 shows it is already in place. The 13 travels three places left.

## Best case and worst case

How far each item travels depends on the list, so unlike selection sort, insertion sort's work changes with the input. This version counts both:

```rust
// insertion sort that counts its comparisons and its swaps
fn insertion_sort(list: &mut [u32]) -> (u32, u32) {
    let mut comparisons = 0;
    let mut swaps = 0;
    for i in 1..list.len() {
        let mut j = i;
        while j > 0 {
            comparisons += 1;
            if list[j - 1] > list[j] {
                list.swap(j - 1, j);
                swaps += 1;
                j -= 1;
            } else {
                break;
            }
        }
    }
    (comparisons, swaps)
}

fn main() {
    let mut in_order = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10];
    let mut backwards = [10, 9, 8, 7, 6, 5, 4, 3, 2, 1];
    let mut nearly = [1, 2, 4, 3, 5, 6, 7, 9, 8, 10];
    println!("in order:  {:?}", insertion_sort(&mut in_order));
    println!("backwards: {:?}", insertion_sort(&mut backwards));
    println!("nearly:    {:?}", insertion_sort(&mut nearly));

    let mut big_in_order = Vec::new();
    let mut big_backwards = Vec::new();
    for x in 1..=1000 {
        big_in_order.push(x);
        big_backwards.push(1001 - x);
    }
    println!("1000 in order:  {:?}", insertion_sort(&mut big_in_order));
    println!("1000 backwards: {:?}", insertion_sort(&mut big_backwards));
}
```

```console
$ cargo run
   Compiling hand v0.1.0 (/home/learner/lab/searching-and-sorting/hand)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/hand`
in order:  (9, 0)
backwards: (45, 45)
nearly:    (11, 2)
1000 in order:  (999, 0)
1000 backwards: (499500, 499500)
```

The `while` is written out here with an `if` and a `break`, so that the comparison that ends each insertion is counted too.

- **Best case, already in order:** every new item is compared once with its left neighbour and stays. 10 items take 9 comparisons, 1000 take 999: one per item, the way a linear search grows.
- **Worst case, backwards:** every new item travels all the way to the front. That is 1 + 2 + ... + 9 = 45 comparisons and as many swaps, the same n × (n - 1) / 2 as selection sort, O(n²) again.
- **Nearly sorted:** two pairs out of place cost two extra comparisons and two swaps.

Selection sort took 45 comparisons on every one of these lists, and 499,500 on a thousand sorted items where insertion sort needs 999. Lists that are nearly in order are common in real programs: yesterday's leaderboard with a few new scores, a log where a few lines arrived late. Insertion sort is also hard to beat on short lists, which is why Rust's own sorts, in this module's last lesson, use an insertion sort for any list of 20 items or fewer.

## Stable sorts

A class register is in alphabetical order, and the teacher sorts it by mark. Ana and Cy both have 70. Should Ana stay before Cy? Usually yes: nobody asked to change their order, and keeping it means the students with the same mark are still alphabetical. A sort that keeps items with equal keys in the order they came in is called **stable**. The **key** is the part of an item the sort compares, here the mark.

Insertion sort is stable, because an item only steps left past a neighbour that is *bigger*. When it meets an equal one, it stops behind it. Change `>` to `>=`, and it steps past equal items too:

```rust
// sorts the students by their mark, which is the second part of each tuple
fn sort_by_mark(list: &mut [(&str, u32)]) {
    for i in 1..list.len() {
        let mut j = i;
        while j > 0 && list[j - 1].1 > list[j].1 {
            list.swap(j - 1, j);
            j -= 1;
        }
    }
}

// the same, but it also moves an item past one with an equal mark
fn sort_by_mark_ge(list: &mut [(&str, u32)]) {
    for i in 1..list.len() {
        let mut j = i;
        while j > 0 && list[j - 1].1 >= list[j].1 {
            list.swap(j - 1, j);
            j -= 1;
        }
    }
}

fn main() {
    // the class register, in alphabetical order, with each student's mark
    let register = [("Ana", 70), ("Ben", 85), ("Cy", 70), ("Dee", 60), ("Eve", 85)];

    let mut a = register;
    sort_by_mark(&mut a);
    println!("with > : {:?}", a);

    let mut b = register;
    sort_by_mark_ge(&mut b);
    println!("with >=: {:?}", b);
}
```

```console
$ cargo run
   Compiling hand v0.1.0 (/home/learner/lab/searching-and-sorting/hand)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/hand`
with > : [("Dee", 60), ("Ana", 70), ("Cy", 70), ("Ben", 85), ("Eve", 85)]
with >=: [("Dee", 60), ("Cy", 70), ("Ana", 70), ("Eve", 85), ("Ben", 85)]
```

- Each student is a tuple from [[structs]], `(name, mark)`, and `.1` is the mark, the key. The type of the list is `&mut [(&str, u32)]`.
- `let mut a = register;` copies the whole array, since tuples of a `&str` and a number are `Copy`, as in [[memory-and-ownership]], so both sorts start from the same register.
- With `>`, Ana stays before Cy and Ben before Eve, as in the register: stable. With `>=`, both pairs are reversed. Both lists are sorted by mark, but the second lost the alphabetical order, and it did extra swaps to do it.

Selection sort is not stable at all: its long-distance swap can throw an item past others equal to it, as the runners Ana and Ben showed in the last lesson's quiz.

## Check yourself

```rust
fn main() {
    let mut list = [4, 1, 3, 2];
    for i in 1..list.len() {
        let mut j = i;
        while j > 0 && list[j - 1] > list[j] {
            list.swap(j - 1, j);
            j -= 1;
        }
        println!("{:?}", list);
    }
}
```

```quiz
id: predict-insertions
question: What does this program print? (Three lines.)
options:
  - text: "`[1, 4, 3, 2]`, `[1, 3, 4, 2]`, `[1, 2, 3, 4]`"
    correct: true
  - text: "`[1, 4, 3, 2]`, `[1, 2, 3, 4]`, `[1, 2, 3, 4]`"
    why: "Each turn of the `for` loop inserts only one item: the second turn moves the 3, and the 2 waits for the third."
  - text: "`[1, 4, 3, 2]`, `[1, 3, 4, 2]`, `[1, 3, 2, 4]`"
    why: "The 2 does not stop after one swap: it keeps stepping left while the item before it is bigger, past 4 and 3."
  - text: "`[1, 2, 3, 4]`, `[1, 2, 3, 4]`, `[1, 2, 3, 4]`"
    why: "Insertion sort grows the sorted part by one item per turn, so the list is only sorted after the last turn."
explain: "1 steps to the front, 3 steps past the 4, and 2 steps past the 4 and the 3."
```

```rust
fn swaps_to_sort(list: &mut [u32]) -> u32 {
    let mut swaps = 0;
    for i in 1..list.len() {
        let mut j = i;
        while j > 0 && list[j - 1] > list[j] {
            list.swap(j - 1, j);
            swaps += 1;
            j -= 1;
        }
    }
    swaps
}

fn main() {
    let mut a = [4, 3, 2, 1];
    let mut b = [1, 2, 3, 4];
    let mut c = [2, 1, 4, 3];
    println!("{} {} {}", swaps_to_sort(&mut a), swaps_to_sort(&mut b), swaps_to_sort(&mut c));
}
```

```quiz
id: predict-swaps
question: What does this program print?
options:
  - text: "`6 0 2`"
    correct: true
  - text: "`3 0 2`"
    why: "In the backwards list, 3 steps one place, 2 steps two places and 1 steps three places: 1 + 2 + 3."
  - text: "`6 3 2`"
    why: "A list in order needs no swaps: each item is already not smaller than its left neighbour."
  - text: "`6 0 4`"
    why: "Only two pairs are out of order in `[2, 1, 4, 3]`, and each takes one swap."
explain: "Each swap fixes exactly one pair that is out of order: a backwards list of four has 6 such pairs, a sorted one none."
```

```rust
fn main() {
    // books and the year each came out, in the order they sit on the shelf
    let mut books = [("Emma", 1815), ("Dune", 1965), ("Persuasion", 1817), ("Ivanhoe", 1815)];
    for i in 1..books.len() {
        let mut j = i;
        while j > 0 && books[j - 1].1 > books[j].1 {
            books.swap(j - 1, j);
            j -= 1;
        }
    }
    for (title, year) in books {
        println!("{} {}", year, title);
    }
}
```

```quiz
id: predict-stable-books
question: What does this program print? (Four lines.)
options:
  - text: "`1815 Emma`, `1815 Ivanhoe`, `1817 Persuasion`, `1965 Dune`"
    correct: true
  - text: "`1815 Ivanhoe`, `1815 Emma`, `1817 Persuasion`, `1965 Dune`"
    why: "Ivanhoe steps left past Dune and Persuasion, then stops behind Emma: 1815 is not bigger than 1815."
  - text: "`1815 Emma`, `1817 Persuasion`, `1815 Ivanhoe`, `1965 Dune`"
    why: "Ivanhoe keeps stepping left while the book before it came out later, so it passes Persuasion's 1817."
  - text: "`1965 Dune`, `1817 Persuasion`, `1815 Emma`, `1815 Ivanhoe`"
    why: "The sort puts the smallest year first."
explain: "The sort is stable: Emma and Ivanhoe share 1815 and keep their shelf order."
```

```quiz
id: which-sort-sorted
question: "A list of 1,000 items is already sorted except for one item near the end. Which takes fewer comparisons to sort it?"
options:
  - text: "Insertion sort, at around a thousand comparisons"
    correct: true
  - text: "Selection sort, because it makes fewer swaps"
    why: "It makes fewer swaps, but it always makes 499,500 comparisons, whatever the order."
  - text: "They take the same, because both are O(n²)"
    why: "Both are O(n²) in the worst case, but insertion sort's best case is one comparison per item."
explain: "Every item but one stops after one comparison; the one out of place costs a few more."
```

## Practice

The tasks' **Prepare** buttons make their packages in `~/lab/searching-and-sorting`, if they are not there: `race` and `relay`.

```task
id: fix-race
title: The podium
goal: |
  `~/lab/searching-and-sorting/race` sorts a race's times with an insertion sort to print the podium, but it panics with `attempt to subtract with overflow` before printing anything. Fix the loop's condition, without adding any other line, so that it prints `gold 57 s, silver 58 s, bronze 59 s` and `all: [57, 58, 59, 61, 64, 70]`, with no warnings.
hints:
  - "The panic is at the `while` line. What is `j - 1` when `j` is 0?"
  - "`&&` only checks its right side when its left side is `true`. Which test must come first so that `times[j - 1]` is never read at `j == 0`?"
folder: /home/learner/lab/searching-and-sorting/race
setup: |
  @include shared/insertion.sh
checks:
  - name: The program prints the podium and every time, fastest first
    run: sy-run /home/learner/lab/searching-and-sorting/race
    expect: |-
      gold 57 s, silver 58 s, bronze 59 s
      all: [57, 58, 59, 61, 64, 70]
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/searching-and-sorting/race
    expect: no warnings
solution: |
  cd /home/learner/lab/searching-and-sorting/race
  sed -i 's/while times\[j - 1\] > times\[j\] && j > 0 {/while j > 0 \&\& times[j - 1] > times[j] {/' src/main.rs
  cargo run
```

```task
id: relay-times
title: Sort the relay team, ties kept in order
goal: |
  `~/lab/searching-and-sorting/relay` is a library. Write `sort_by_time(runners)`, which sorts runners by their time in seconds, the second part of each `(name, time)` tuple, fastest first, with an insertion sort written by hand: no `.sort` method. It must be stable: runners with the same time keep the order they were in. So `[("Ana", 300), ("Ben", 280), ("Cy", 300), ("Dee", 250)]` becomes `[("Dee", 250), ("Ben", 280), ("Ana", 300), ("Cy", 300)]`. No warnings.
hints:
  - "Start from the lesson's `sort_by_mark`: the key is `.1` here too."
  - "Step left only past a runner who is strictly slower: `runners[j - 1].1 > runners[j].1`. With `>=`, Ana and Cy would change places."
folder: /home/learner/lab/searching-and-sorting/relay
setup: |
  @include shared/insertion.sh
checks:
  - name: sort_by_time sorts fastest first
    run: |
      sy-test /home/learner/lab/searching-and-sorting/relay <<'RS'
      use relay::sort_by_time;

      #[test]
      fn fastest_first() {
          let mut r = [("Mo", 310), ("Kai", 290), ("Lu", 305), ("Jo", 280)];
          sort_by_time(&mut r);
          assert_eq!(r, [("Jo", 280), ("Kai", 290), ("Lu", 305), ("Mo", 310)]);
      }

      #[test]
      fn short_teams() {
          let mut one = [("Ana", 300)];
          sort_by_time(&mut one);
          assert_eq!(one, [("Ana", 300)]);
          let mut none: [(&str, u32); 0] = [];
          sort_by_time(&mut none);
          assert_eq!(none.len(), 0);
      }
      RS
    expect: ok
  - name: Runners with the same time keep their order
    run: |
      sy-test /home/learner/lab/searching-and-sorting/relay <<'RS'
      use relay::sort_by_time;

      #[test]
      fn ties_keep_their_order() {
          let mut r = [("Ana", 300), ("Ben", 280), ("Cy", 300), ("Dee", 250)];
          sort_by_time(&mut r);
          assert_eq!(r, [("Dee", 250), ("Ben", 280), ("Ana", 300), ("Cy", 300)]);
          let mut all_same = [("A", 60), ("B", 60), ("C", 60), ("D", 59), ("E", 60)];
          sort_by_time(&mut all_same);
          assert_eq!(all_same, [("D", 59), ("A", 60), ("B", 60), ("C", 60), ("E", 60)]);
      }
      RS
    expect: ok
  - name: src/lib.rs calls no .sort method
    run: grep -c -F '.sort' /home/learner/lab/searching-and-sorting/relay/src/lib.rs
    expect: "0"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/searching-and-sorting/relay
    expect: no warnings
solution: |
  cd /home/learner/lab/searching-and-sorting/relay
  cat > src/lib.rs <<'RS'
  // Sorts the runners by their time in seconds, the second part of each tuple,
  // fastest first, with an insertion sort written by hand. Runners with the same
  // time keep the order they were in.
  pub fn sort_by_time(runners: &mut [(&str, u32)]) {
      for i in 1..runners.len() {
          let mut j = i;
          while j > 0 && runners[j - 1].1 > runners[j].1 {
              runners.swap(j - 1, j);
              j -= 1;
          }
      }
  }
  RS
  cargo build
```

````mistakes Common mistakes in an insertion sort
- **Testing the neighbour before testing `j > 0`.** `while list[j - 1] > list[j] && j > 0` reads `list[j - 1]` first, so when an item reaches the front, `0 - 1` panics:

  ```text
  thread 'main' (1290839) panicked at src/main.rs:5:20:
  attempt to subtract with overflow
  ```

  Put `j > 0` first: `&&` then never looks at its right side when `j` is 0.
- **Forgetting `j -= 1`.** The item takes one step left and the loop ends, because after the swap the item before position `j` is no longer bigger. Each item moves at most one place, and the list comes out half sorted: `[10, 14, 29, 13, 37]`. The compiler drops a hint, since `j` never changes:

  ```text
  warning: variable does not need to be mutable
   --> src/main.rs:4:13
    |
  4 |         let mut j = i;
    |             ----^
    |             |
    |             help: remove this `mut`
  ```

  Removing the `mut` silences the warning but not the bug: put `j -= 1;` back after the swap.
- **`>=` instead of `>`.** The list is still sorted, but items with equal keys trade places, so the sort is no longer stable, and it does extra swaps for nothing.
````

## Words from this lesson

- **insertion sort**: sorting by taking each item in turn and moving it left past the bigger items before it, into its place in the sorted part.
- **stable sort**: a sort that keeps items with equal keys in the order they came in.
- **key**: the part of an item a sort compares, such as a student's mark or a book's year.
- **nearly sorted**: a list with only a few items out of place, which insertion sort handles in about one comparison per item.
