---
id: selection-sort
title: Selection sort
summary: "The first sorting algorithm most people invent: find the smallest item, put it first, then find the smallest of the rest, and so on. Write it in place on a `&mut` slice with `swap`, trace its passes, and count why it always takes about n²/2 comparisons."
minutes: 35
objectives:
  - Sort a list in place with a selection sort, using a `&mut` slice, two nested loops and `swap`
  - Trace a selection sort pass by pass, keeping track of the sorted part and the part left to sort
  - Count the comparisons a selection sort makes for n items, and say why doubling the list makes it four times slower
sources:
  - title: Primitive type slice, method swap
    url: https://doc.rust-lang.org/std/primitive.slice.html#method.swap
  - title: Selection sort, Wikipedia
    url: https://en.wikipedia.org/wiki/Selection_sort
  - title: The Rust Programming Language, Mutable References
    url: https://doc.rust-lang.org/book/ch04-02-references-and-borrowing.html#mutable-references
resources:
  - title: Hello Algo, Selection sort
    url: https://www.hello-algo.com/en/chapter_sorting/selection_sort/
    kind: book
    note: The same passes drawn one picture per step, with Rust code.
  - title: VisuAlgo, Sorting
    url: https://visualgo.net/en/sorting
    kind: tool
    note: Watch selection sort, and the next lessons' insertion and merge sort, run on a list you type in.
---

A teacher has just marked a pile of exam papers and wants them in order, lowest mark first, to see who needs help. Most people do it the same way without thinking: find the lowest paper and put it on the table, find the lowest of the ones left and put it next, and keep going until the pile is gone. That way has a name, and it is the first sorting algorithm in this module.

## Sorting

To **sort** a list is to put its items in order. Smallest first is **ascending** order, the order a sorted list had in the binary search lesson; largest first is **descending**. Sorting is one of the jobs programs do most: a leaderboard, a timetable, a contact list, and every binary search needs a list sorted first.

## Pick the smallest, again and again

The **selection sort** splits the list into two parts: a sorted part on the left, which starts empty, and the part still to sort on the right, which starts as the whole list. Each **pass**, one trip through the part still to sort:

1. Find the smallest item in the part still to sort, with the linear search of the first lesson.
2. **Swap** it with the first item of that part: exchange the two, so each takes the other's place.
3. Now the sorted part is one item longer.

Here it is on five marks out of 40. The `|` is the line between the sorted part and the rest:

```text
start            [ 29  10  14  37  13 ]
pass 0: smallest of 29 10 14 37 13 is 10, swap it with 29
                 [ 10 | 29  14  37  13 ]
pass 1: smallest of 29 14 37 13 is 13, swap it with 29
                 [ 10  13 | 14  37  29 ]
pass 2: smallest of 14 37 29 is 14, already first: it stays
                 [ 10  13  14 | 37  29 ]
pass 3: smallest of 37 29 is 29, swap it with 37
                 [ 10  13  14  29 | 37 ]
pass 4: only 37 is left, the largest, already in its place
                 [ 10  13  14  29  37 ]
```

Every pass selects the smallest of what is left, which is where the name comes from. Each pass is a brute-force search through everything not yet sorted, so selection sort is a brute-force algorithm too, like the linear search.

## Selection sort in Rust

A sort like this changes the list itself instead of making a new one, which is called sorting **in place**. A function that changes a list it is lent needs a mutable borrow, `&mut`, from [[memory-and-ownership]]: here a `&mut [u32]`, a slice whose items the function may change.

```rust
fn selection_sort(list: &mut [u32]) {
    let n = list.len();
    for i in 0..n {
        // find the smallest item from index i to the end
        let mut smallest = i;
        for j in i + 1..n {
            if list[j] < list[smallest] {
                smallest = j;
            }
        }
        // and put it at index i
        list.swap(i, smallest);
    }
}

fn main() {
    // five exam marks, out of 40, in the order the papers were marked
    let mut marks = [29, 10, 14, 37, 13];
    println!("before: {:?}", marks);
    selection_sort(&mut marks);
    println!("after:  {:?}", marks);
}
```

```console
$ cargo run
   Compiling marks v0.1.0 (/home/learner/lab/searching-and-sorting/marks)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/marks`
before: [29, 10, 14, 37, 13]
after:  [10, 13, 14, 29, 37]
```

- `list: &mut [u32]`: the function borrows the list and may change its items, and `selection_sort(&mut marks)` lends it that way. `marks` itself must be `mut`, or it cannot be lent for changing.
- The outer loop, `for i in 0..n`, is one pass for each place in the list. At the start of pass `i`, indexes `0` to `i - 1` are the sorted part.
- `smallest` holds the index of the smallest item seen so far in this pass. It starts at `i`, the first index of the part still to sort, the way the largest-item search of [[lists]] started from the first item.
- The inner loop, `for j in i + 1..n`, looks at every other item of that part, and `list[j] < list[smallest]` is one comparison. A smaller item takes over `smallest`.
- `list.swap(i, smallest)` exchanges the two items, the same `swap` that reversed a list in [[lists]]. When the smallest is already at `i`, it swaps the item with itself, which changes nothing.
- The function returns nothing: its work is the change it made to `marks`, which `main` prints.

The same program, printing the list after every pass:

```rust
// selection sort, printing the list after every pass
fn selection_sort(list: &mut [u32]) {
    let n = list.len();
    for i in 0..n {
        let mut smallest = i;
        for j in i + 1..n {
            if list[j] < list[smallest] {
                smallest = j;
            }
        }
        list.swap(i, smallest);
        println!("pass {}: put {} at index {}: {:?}", i, list[i], i, list);
    }
}

fn main() {
    let mut marks = [29, 10, 14, 37, 13];
    println!("start:  {:?}", marks);
    selection_sort(&mut marks);
}
```

```console
$ cargo run
   Compiling marks v0.1.0 (/home/learner/lab/searching-and-sorting/marks)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/marks`
start:  [29, 10, 14, 37, 13]
pass 0: put 10 at index 0: [10, 29, 14, 37, 13]
pass 1: put 13 at index 1: [10, 13, 14, 37, 29]
pass 2: put 14 at index 2: [10, 13, 14, 37, 29]
pass 3: put 29 at index 3: [10, 13, 14, 29, 37]
pass 4: put 37 at index 4: [10, 13, 14, 29, 37]
```

The lines match the drawing. Pass 4 has nothing to do: the inner loop `5..5` is empty, and the last item is already the largest. `for i in 0..n - 1` would skip it, but on an empty list `0 - 1` does not fit in a `usize` and panics, so `0..n` is the safer way to write it.

## Largest first, and other types

For descending order, select the largest instead: the only change is `>` where there was `<`.

```rust
// selection sort, largest first: the only change is > where there was <
fn largest_first(list: &mut [u32]) {
    let n = list.len();
    for i in 0..n {
        let mut largest = i;
        for j in i + 1..n {
            if list[j] > list[largest] {
                largest = j;
            }
        }
        list.swap(i, largest);
    }
}

fn main() {
    let mut marks = [29, 10, 14, 37, 13];
    largest_first(&mut marks);
    println!("{:?}", marks);
}
```

```console
$ cargo run
   Compiling marks v0.1.0 (/home/learner/lab/searching-and-sorting/marks)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/marks`
[37, 29, 14, 13, 10]
```

Nothing in the algorithm is about numbers: it only asks whether one item is smaller than another. With the generic functions of [[functions-as-values]], one function sorts any type whose values can be compared with `<`. `PartialOrd` is the trait, the promise a type keeps, that says `<` works on it:

```rust
// one selection sort for any type whose values can be compared with <
fn selection_sort<T: PartialOrd>(list: &mut [T]) {
    let n = list.len();
    for i in 0..n {
        let mut smallest = i;
        for j in i + 1..n {
            if list[j] < list[smallest] {
                smallest = j;
            }
        }
        list.swap(i, smallest);
    }
}

fn main() {
    let mut names = ["Mia", "Ben", "Zoe", "Ana", "Leo"];
    let mut temps = [21.5, -3.0, 18.25, 7.0];
    selection_sort(&mut names);
    selection_sort(&mut temps);
    println!("{:?}", names);
    println!("{:?}", temps);
}
```

```console
$ cargo run
   Compiling marks v0.1.0 (/home/learner/lab/searching-and-sorting/marks)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/marks`
["Ana", "Ben", "Leo", "Mia", "Zoe"]
[-3.0, 7.0, 18.25, 21.5]
```

Text compares in dictionary order, as `cmp` did in the binary search lesson, so the names come out alphabetical.

## How much work is it?

Count the comparisons. With n items, pass 0 compares each of the n - 1 items after index 0 with the smallest so far, pass 1 the n - 2 items after index 1, and so on down to 0 in the last pass. For 5 items that is 4 + 3 + 2 + 1 + 0 = 10. In general it adds up to n × (n - 1) / 2, and nothing about the list changes that. This version counts the comparisons and the swaps that really moved something:

```rust
// selection sort that counts its comparisons and its swaps
fn selection_sort(list: &mut [u32]) -> (u32, u32) {
    let mut comparisons = 0;
    let mut swaps = 0;
    let n = list.len();
    for i in 0..n {
        let mut smallest = i;
        for j in i + 1..n {
            comparisons += 1;
            if list[j] < list[smallest] {
                smallest = j;
            }
        }
        if smallest != i {
            list.swap(i, smallest);
            swaps += 1;
        }
    }
    (comparisons, swaps)
}

fn main() {
    let mut in_order = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10];
    let mut backwards = [10, 9, 8, 7, 6, 5, 4, 3, 2, 1];
    let mut mixed = [7, 2, 9, 4, 10, 1, 6, 3, 8, 5];
    println!("in order:  {:?}", selection_sort(&mut in_order));
    println!("backwards: {:?}", selection_sort(&mut backwards));
    println!("mixed:     {:?}", selection_sort(&mut mixed));

    // a thousand numbers, from 1000 down to 1
    let mut big = Vec::new();
    for x in (1..=1000).rev() {
        big.push(x);
    }
    println!("1000 items: {:?}", selection_sort(&mut big));
}
```

```console
$ cargo run
   Compiling marks v0.1.0 (/home/learner/lab/searching-and-sorting/marks)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/marks`
in order:  (45, 0)
backwards: (45, 5)
mixed:     (45, 5)
1000 items: (499500, 500)
```

- Ten items always take 45 comparisons, 10 × 9 / 2, even when they are already in order. Selection sort cannot tell that the list is sorted until it has looked at every item in every pass: its best case is as slow as its worst.
- It makes very few swaps: never more than one a pass, and for the backwards list only 5, because swapping 10 with 1 puts both in their places at once. That makes it a good choice when moving an item is costly and comparing is cheap.
- A thousand items take 499,500 comparisons.

n × (n - 1) / 2 is about half of n × n, so the work grows with the square of the length:

| Items | Comparisons |
| --- | --- |
| 10 | 45 |
| 100 | 4,950 |
| 1,000 | 499,500 |
| 1,000,000 | 499,999,500,000 |

Twice the items means about four times the work. [[efficiency]] writes this as O(n²), "order n squared". A million items would take half a million million comparisons, which is minutes of work even for a fast computer. Selection sort is fine for a class's marks and hopeless for a city's phone book; the merge sort lesson does far better.

## Check yourself

```rust
fn main() {
    let mut list = [5, 1, 4, 2, 3];
    let n = list.len();
    // only the first two passes of selection sort
    for i in 0..2 {
        let mut smallest = i;
        for j in i + 1..n {
            if list[j] < list[smallest] {
                smallest = j;
            }
        }
        list.swap(i, smallest);
        println!("{:?}", list);
    }
}
```

```quiz
id: predict-two-passes
question: What does this program print? (Two lines.)
options:
  - text: "`[1, 5, 4, 2, 3]` and `[1, 2, 4, 5, 3]`"
    correct: true
  - text: "`[1, 5, 4, 2, 3]` and `[1, 2, 5, 4, 3]`"
    why: "A swap exchanges only two items: the 2 at index 3 and the 5 at index 1. The 4 does not move."
  - text: "`[1, 2, 3, 4, 5]` and `[1, 2, 3, 4, 5]`"
    why: "Each pass places one item; after two passes only the first two places are sure."
  - text: "`[5, 1, 4, 2, 3]` and `[1, 5, 4, 2, 3]`"
    why: "The first pass already swaps the 1 into index 0 before the first `println!`."
explain: "Pass 0 swaps the 1 to the front; pass 1 finds 2 at index 3 and swaps it with the 5 at index 1."
```

```rust
fn main() {
    let mut list = [8, 6, 7, 5];
    let n = list.len();
    let mut comparisons = 0;
    for i in 0..n {
        let mut smallest = i;
        for j in i + 1..n {
            comparisons += 1;
            if list[j] < list[smallest] {
                smallest = j;
            }
        }
        list.swap(i, smallest);
    }
    println!("{:?} after {} comparisons", list, comparisons);
}
```

```quiz
id: predict-comparisons
question: What does this program print?
options:
  - text: "`[5, 6, 7, 8] after 6 comparisons`"
    correct: true
  - text: "`[5, 6, 7, 8] after 16 comparisons`"
    why: "The inner loop starts at `i + 1`, so the passes compare 3, 2, 1 and 0 times."
  - text: "`[5, 6, 7, 8] after 4 comparisons`"
    why: "There are 4 passes, but most make more than one comparison: the first makes 3."
  - text: "`[5, 6, 7, 8] after 12 comparisons`"
    why: "That is 4 × 3. Each pass compares only with the items after it: 3 + 2 + 1 + 0."
explain: "4 × 3 / 2 is 6, whatever order the four items start in."
```

```rust
fn main() {
    // runners and the lap they finished in
    let mut runners = [("Ana", 2), ("Ben", 2), ("Cy", 1)];
    let n = runners.len();
    for i in 0..n {
        let mut smallest = i;
        for j in i + 1..n {
            if runners[j].1 < runners[smallest].1 {
                smallest = j;
            }
        }
        runners.swap(i, smallest);
    }
    println!("{:?}", runners);
}
```

```quiz
id: predict-equal-items
question: "The runners are tuples, from [[structs]], sorted by their lap, `.1`. What does this program print?"
options:
  - text: "`[(\"Cy\", 1), (\"Ben\", 2), (\"Ana\", 2)]`"
    correct: true
  - text: "`[(\"Cy\", 1), (\"Ana\", 2), (\"Ben\", 2)]`"
    why: "Pass 0 swaps Cy, at index 2, with Ana, at index 0, which sends Ana behind Ben."
  - text: "`[(\"Ana\", 2), (\"Ben\", 2), (\"Cy\", 1)]`"
    why: "Cy's lap, 1, is the smallest, so pass 0 moves Cy to the front."
explain: "Ana and Ben tie on lap 2, and the long-distance swap changed their order. The insertion sort lesson gives this a name: selection sort is not stable."
```

```quiz
id: sorted-input-cost
question: "A list of 100 items is already sorted. How many comparisons does selection sort make on it?"
options:
  - text: "4,950"
    correct: true
  - text: "99"
    why: "Selection sort never notices that the list is sorted: every pass still searches all the items after it."
  - text: "0"
    why: "It only finds out that the smallest is already in place by comparing it with all the others."
  - text: "10,000"
    why: "Each pass compares only the items after its place: 99 + 98 + ... + 1 + 0."
explain: "100 × 99 / 2 = 4,950, the same as for any other order."
```

## Practice

The tasks' **Prepare** buttons make their packages in `~/lab/searching-and-sorting`, if they are not there: `exam_marks` and `leaderboard`.

```task
id: fix-exam-marks
title: Fix the marks sort
goal: |
  `~/lab/searching-and-sorting/exam_marks` sorts a class's marks with a selection sort, but prints `sorted: [37, 10, 13, 14, 18, 29, 22, 35]` and `lowest 37, highest 35`. One line in each pass starts from the wrong place. Fix it, so that the program prints `sorted: [10, 13, 14, 18, 22, 29, 35, 37]` and `lowest 10, highest 37`, with no warnings.
hints:
  - "Trace pass 1 by hand: which item is `smallest` compared with first, and is that item still in the part to sort?"
  - "The search for the smallest must start inside the part still to sort, at index `i`, not at 0."
folder: /home/learner/lab/searching-and-sorting/exam_marks
setup: |
  @include shared/selection.sh
checks:
  - name: The program prints the marks sorted, lowest 10 and highest 37
    run: sy-run /home/learner/lab/searching-and-sorting/exam_marks
    expect: |-
      sorted: [10, 13, 14, 18, 22, 29, 35, 37]
      lowest 10, highest 37
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/searching-and-sorting/exam_marks
    expect: no warnings
solution: |
  cd /home/learner/lab/searching-and-sorting/exam_marks
  sed -i 's/let mut smallest = 0;/let mut smallest = i;/' src/main.rs
  cargo run
```

```task
id: high-to-low
title: A leaderboard, highest first
goal: |
  `~/lab/searching-and-sorting/leaderboard` is a library. Write `sort_high_to_low(scores)`, which sorts a game's scores from the highest to the lowest, in place, with a selection sort written by hand: no `.sort` method from the standard library. So `[3, 9, 4, 12, 7]` becomes `[12, 9, 7, 4, 3]`. It must work for an empty list, one score, and scores that tie. No warnings.
hints:
  - "Start from the lesson's `selection_sort` and turn it into a largest-first sort."
  - "Each pass looks for the largest score left, and `list[j] > list[largest]` is the comparison."
  - "Keep `for i in 0..n`, so an empty list just runs no passes."
folder: /home/learner/lab/searching-and-sorting/leaderboard
setup: |
  @include shared/selection.sh
checks:
  - name: sort_high_to_low sorts the scores, highest first
    run: |
      sy-test /home/learner/lab/searching-and-sorting/leaderboard <<'RS'
      use leaderboard::sort_high_to_low;

      #[test]
      fn mixed_scores() {
          let mut s = [3, 9, 4, 12, 7];
          sort_high_to_low(&mut s);
          assert_eq!(s, [12, 9, 7, 4, 3]);
      }

      #[test]
      fn already_in_order_and_backwards() {
          let mut a = [50, 40, 30, 20];
          sort_high_to_low(&mut a);
          assert_eq!(a, [50, 40, 30, 20]);
          let mut b = vec![1, 2, 3, 4, 5, 6];
          sort_high_to_low(&mut b);
          assert_eq!(b, vec![6, 5, 4, 3, 2, 1]);
      }

      #[test]
      fn ties_and_short_lists() {
          let mut t = [5, 8, 5, 8, 1];
          sort_high_to_low(&mut t);
          assert_eq!(t, [8, 8, 5, 5, 1]);
          let mut one = [42];
          sort_high_to_low(&mut one);
          assert_eq!(one, [42]);
          let mut none: [u32; 0] = [];
          sort_high_to_low(&mut none);
          assert_eq!(none, []);
      }
      RS
    expect: ok
  - name: src/lib.rs calls no .sort method
    run: grep -c -F '.sort' /home/learner/lab/searching-and-sorting/leaderboard/src/lib.rs
    expect: "0"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/searching-and-sorting/leaderboard
    expect: no warnings
solution: |
  cd /home/learner/lab/searching-and-sorting/leaderboard
  cat > src/lib.rs <<'RS'
  // Sorts a game's scores from the highest to the lowest, in place,
  // with a selection sort written by hand.
  pub fn sort_high_to_low(scores: &mut [u32]) {
      let n = scores.len();
      for i in 0..n {
          let mut largest = i;
          for j in i + 1..n {
              if scores[j] > scores[largest] {
                  largest = j;
              }
          }
          scores.swap(i, largest);
      }
  }
  RS
  cargo build
```

````mistakes Common mistakes in a selection sort
- **Lending the list without `mut`.** A sort changes the list, so it needs `&mut`. Pass `&marks` and rustc says the types "differ in mutability":

  ```text
  error[E0308]: mismatched types
    --> src/main.rs:20:20
     |
  20 |     selection_sort(&marks);
     |     -------------- ^^^^^^ types differ in mutability
     |     |
     |     arguments to this function are incorrect
     |
     = note: expected mutable reference `&mut [u32]`
                        found reference `&[{integer}; 5]`
  note: function defined here
    --> src/main.rs:1:4
     |
   1 | fn selection_sort(list: &mut [u32]) {
     |    ^^^^^^^^^^^^^^ ----------------
  ```
- **A list that is not `mut`.** `selection_sort(&mut marks)` with `let marks = ...` is `E0596: cannot borrow marks as mutable, as it is not declared as mutable`, and the help adds the `mut`: `let mut marks = [29, 10, 14, 37, 13];`.
- **Starting the search for the smallest at 0.** `let mut smallest = 0;` compares with the item already sorted into place, which no later item beats, so later passes swap it back out: `[37, 10, 13, 14, ...]`. Start at `i`.
- **Looping to `n - 1` on a list that may be empty.** `for i in 0..n - 1` panics on an empty list with `attempt to subtract with overflow`, before it sorts anything. `0..n` costs one empty pass and never panics.
````

## Words from this lesson

- **sort**: put a list's items in order.
- **ascending** and **descending**: smallest first, and largest first.
- **selection sort**: sorting by finding the smallest item left and swapping it into the next place, one pass for each place.
- **pass**: one trip of an algorithm through the part of the list it still has to handle.
- **swap**: exchange two items, so each takes the other's place; `list.swap(i, j)`.
- **in place**: changing the list itself, rather than building a new one.
- **`&mut [T]`**: a slice the function may change the items of, lent with `&mut`.
- **`PartialOrd`**: the trait that promises values of a type can be compared with `<` and `>`.
