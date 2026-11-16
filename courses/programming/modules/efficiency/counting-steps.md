---
id: counting-steps
title: Counting steps
summary: Before you time a program with a clock, count the steps it takes. This lesson counts the comparisons a search and an all-pairs check make for an input of size n, and shows why the same function can take one step or a thousand, its best case and its worst case.
minutes: 35
objectives:
  - Say what the input size n of a problem is, and pick the step worth counting in a function
  - Count the steps a loop takes for a list of n items, and the steps of a loop inside a loop
  - Find the best case, the worst case and the average case of a search, and say why the worst case is the one usually given
sources:
  - title: Hello Algo, Time complexity
    url: https://www.hello-algo.com/en/chapter_computational_complexity/time_complexity/
  - title: Hello Algo, Evaluating algorithm efficiency
    url: https://www.hello-algo.com/en/chapter_computational_complexity/performance_evaluation/
  - title: CS50x, Week 3 notes (running time)
    url: https://cs50.harvard.edu/x/notes/3/
resources:
  - title: Wikipedia, Best, worst and average case
    url: https://en.wikipedia.org/wiki/Best,_worst_and_average_case
    kind: article
    note: The three cases for many well-known algorithms side by side, including the searches and sorts of the last module.
  - title: Wikipedia, Time complexity
    url: https://en.wikipedia.org/wiki/Time_complexity
    kind: article
    note: How computer scientists count steps, with the names the next two lessons give to the ways counts grow.
---

## Two programs, one answer

A library has a shelf of books in no order. To find "Persuasion", you look at the books from the left, one at a
time, until you find it. With eight books that takes a moment. With eight thousand it takes all afternoon, and the
library down the road, whose shelves are sorted, finds it in a minute. Two programs can give the same right answer
and still differ like that: one finishes in a blink, the other runs all night. How fast a program does its job, and
how much memory it needs, is its **efficiency**, and this module is about measuring it and choosing well.

You could time a program with a clock, and you will in the lesson Measuring time. But a clock's answer depends on the
computer, on what else it is doing, and on the size of the input you happened to try. So programmers start with
something that depends only on the program: they count its steps.

## The size of the input and what a step is

The **input size** is how much data a function is given, written **n**. For a search through a shelf, n is the number
of books. For a list of runners' bib numbers, n is the number of runners. For a text, it might be the number of
characters.

A **step** is one small action that takes about the same time whatever n is: comparing two numbers, adding one to a
counter, reading the item at one position of a list, setting a variable. Computer scientists call these **primitive
operations**. Counting every one of them in a function is possible, but there is a shortcut that gives the same
picture: find the action inside the loop that repeats most, and count that. In a search, it is the comparison of a
book with the one you want.

To count, you add a counter to the function, a variable that goes up by one each time the step happens, just like
the counters of [[repetition]].

## Counting the steps of a search

Each example in this module is a whole `src/main.rs`. To run one, make a project in `~/lab/efficiency`
(`mkdir -p ~/lab/efficiency` first if the folder is not there) with `cargo new` and the name its `Compiling` line
shows, here `cargo new shelf`. Replace `src/main.rs` with the example, and type the command the block shows, `cargo run`
or `cargo run --release`, in the project's folder. The tasks make their own projects, under other names, so yours never
get in their way.

Here is the shelf search from [[searching-and-sorting]] with a counter. It returns two things in a tuple, from
[[structs]]: where the book is, as an `Option`, and how many books it compared.

```rust
// looks along the shelf from the left: where the book is, and how many books it compared
fn find_book(shelf: &[&str], title: &str) -> (Option<usize>, usize) {
    let mut steps = 0;
    for (i, book) in shelf.iter().enumerate() {
        steps += 1;
        if *book == title {
            return (Some(i), steps);
        }
    }
    (None, steps)
}

fn main() {
    let shelf = ["Emma", "Dune", "Ulysses", "Beloved", "Middlemarch", "Rebecca", "Ivanhoe", "Persuasion"];
    for title in ["Emma", "Beloved", "Persuasion", "Hamlet"] {
        let (place, steps) = find_book(&shelf, title);
        println!("{title:>10}: {place:?}, steps: {steps}");
    }
}
```

```console
$ cargo run
   Compiling shelf v0.1.0 (/home/learner/lab/efficiency/shelf)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/shelf`
      Emma: Some(0), steps: 1
   Beloved: Some(3), steps: 4
Persuasion: Some(7), steps: 8
    Hamlet: None, steps: 8
```

- `steps` starts at 0, and `steps += 1` sits inside the loop, right before the comparison, so it counts one step for
  every book compared.
- "Emma" is the first book, so the search stops after 1 step.
- "Beloved" is at position 3, the fourth book, so it takes 4 steps: the position plus one.
- "Persuasion" is last, 8 steps, as many as there are books.
- "Hamlet" is not on the shelf. The search has to compare all 8 books before it can say `None`.

The same function took 1 step for one title and 8 for another, on the same shelf. So "how many steps does it take?"
has more than one answer, and the next part names them.

## The best case, the worst case and the average case

The **best case** is the input of size n that makes a function take the fewest steps. For a search, it is the book
being first: 1 step, however long the shelf. The **worst case** is the input that makes it take the most: the book
being last, or not there at all, n steps. The **average case** is what you expect over many searches: if every book
is as likely to be asked for as any other, a search goes about halfway along, about n / 2 steps.

This program measures all three on shelves of 10, 100 and 1,000 books. The books are numbers, so the program can make a
big shelf with `(0..n).collect()`, which gathers a range into a `Vec` as in [[functions-as-values]]:

```rust
// how many books a search from the left compares before it stops
fn search_steps(shelf: &[u32], wanted: u32) -> usize {
    let mut steps = 0;
    for book in shelf {
        steps += 1;
        if *book == wanted {
            break;
        }
    }
    steps
}

fn main() {
    for n in [10, 100, 1000] {
        // n books, numbered 0 to n - 1
        let shelf: Vec<u32> = (0..n).collect();

        let best = search_steps(&shelf, 0);
        let worst = search_steps(&shelf, n);

        // search for every book once, and share out the steps
        let mut total = 0;
        for book in &shelf {
            total += search_steps(&shelf, *book);
        }
        let average = total as f64 / n as f64;

        println!("n = {n:>4}: best {best}, worst {worst:>4}, average {average}");
    }
}
```

```console
$ cargo run
   Compiling shelf_sizes v0.1.0 (/home/learner/lab/efficiency/shelf_sizes)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/shelf_sizes`
n =   10: best 1, worst   10, average 5.5
n =  100: best 1, worst  100, average 50.5
n = 1000: best 1, worst 1000, average 500.5
```

- `best` searches for book 0, the first one: 1 step at every size.
- `worst` searches for book `n`, which is not on the shelf, since the books go from 0 to n - 1: n steps.
- The average searches for every book once and divides the total by n. Book 0 takes 1 step, book 1 takes 2, and so
  on up to n, so the average is (n + 1) / 2: 5.5 for 10 books.

Read the table down each column. The best case never changes. The worst and the average grow in step with n: ten
times the books, ten times the steps.

```text
                 best        average        worst
  shelf     [*] . . . . .  . . [*] . . .  . . . . . [*]  or not there
  steps         1            (n + 1) / 2        n
```

When people say how fast an algorithm is, they usually mean its worst case. The best case is luck: nobody can
promise the book will be first. The worst case is a promise: whatever you search for, it never takes more than n
steps. The average is useful too, but it depends on guessing what inputs will come, and a guess can be wrong.

## A loop inside a loop

A race organizer wants to check that no two runners got the same bib number. One way is to compare every runner with
every runner after them: the first with all the others, the second with all those after it, and so on. Each
comparison is one step:

```rust
// whether two runners got the same bib number, and how many pairs it compared
fn has_repeat(bibs: &[u32]) -> (bool, usize) {
    let mut steps = 0;
    for i in 0..bibs.len() {
        for j in i + 1..bibs.len() {
            steps += 1;
            if bibs[i] == bibs[j] {
                return (true, steps);
            }
        }
    }
    (false, steps)
}

fn main() {
    println!("{:?}", has_repeat(&[7, 7, 3, 9]));
    println!("{:?}", has_repeat(&[3, 9, 4, 7]));

    for n in [10, 100, 1000] {
        // n runners, every bib different: the worst case
        let bibs: Vec<u32> = (0..n).collect();
        let (_, steps) = has_repeat(&bibs);
        println!("n = {n:>4}: {steps:>6} steps");
    }
}
```

```console
$ cargo run
   Compiling bibs v0.1.0 (/home/learner/lab/efficiency/bibs)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/bibs`
(true, 1)
(false, 6)
n =   10:     45 steps
n =  100:   4950 steps
n = 1000: 499500 steps
```

- The inner loop starts at `i + 1`, so each pair is compared once, and no bib is compared with itself.
- `[7, 7, 3, 9]` is the best case: the very first pair is a repeat, 1 step.
- `[3, 9, 4, 7]` has no repeat, so every pair is compared: 6 steps for 4 runners.
- `let (_, steps)` takes the tuple apart and ignores the first part with `_`.

Here are the 6 steps for 4 runners traced in a table, one row per turn of the outer loop:

```text
  i    the inner loop compares bibs[i] with    steps in this turn    steps so far
  0    bibs[1], bibs[2], bibs[3]                       3                   3
  1    bibs[2], bibs[3]                                2                   5
  2    bibs[3]                                         1                   6
  3    nothing: the range 4..4 is empty                0                   6
```

```figure efficiency-pairs-half-square
The pairs compared fill the squares above the diagonal, about half of the n × n grid, which is where n × (n - 1) / 2 comes from.
```

The counts are 3 + 2 + 1. For n runners they are (n - 1) + (n - 2) + ... + 1, which adds up to n × (n - 1) / 2: for
10 runners, 10 × 9 / 2 = 45. Now read the worst-case table: ten times the runners gives about a **hundred** times the
steps. That is what a loop inside a loop does, and it is why the lesson Common growth rates calls it the one to watch
for.

## Steps that do not depend on n

Some functions take the same number of steps whatever the size of their input. Reading the first book on the shelf,
`shelf[0]`, is one step for a shelf of 8 or of 8 million, because a `Vec` goes straight to a position, as in
[[lists]]. So is `shelf.len()`, because a `Vec` keeps its length written down. A function with no loop over its
input, and no call to one that loops, usually takes a fixed number of steps.

## Check yourself

Read each program and work out what it prints before you pick an answer.

```rust
let mut steps = 0;
for _ in 0..4 {
    for _ in 0..3 {
        steps += 1;
    }
}
println!("{steps}");
```

```quiz
id: predict-nested
question: What does the program above print?
options:
  - text: "`12`"
    correct: true
  - text: "`7`"
    why: "That would be one loop after the other, 4 + 3. The inner loop runs all 3 turns for each of the 4 outer turns."
  - text: "`16`"
    why: "The inner range is `0..3`, three turns, not four."
explain: "The inner loop runs 3 times on each of the 4 turns of the outer loop: 4 × 3 = 12 steps."
```

```rust
let shelf = [4, 8, 15, 16, 23, 42];
println!("{} {}", search_steps(&shelf, 16), search_steps(&shelf, 5));
```

```quiz
id: predict-search-steps
question: "`search_steps` is the function from the lesson. What does the program above print?"
options:
  - text: "`4 6`"
    correct: true
  - text: "`3 0`"
    why: "16 is at position 3, but it takes 4 comparisons to reach it. And a search for a book that is not there compares every book."
  - text: "`4 0`"
    why: "5 is not on the shelf, so the search compares all 6 books before it gives up."
explain: "16 is the fourth book, so 4 steps. 5 is not there, so all 6 books are compared: the worst case."
```

```rust
let bibs = [5, 1, 5, 2];
println!("{:?}", has_repeat(&bibs));
```

```quiz
id: predict-pairs
question: "`has_repeat` is the function from the lesson. What does the program above print?"
options:
  - text: "`(true, 2)`"
    correct: true
  - text: "`(true, 3)`"
    why: "The search stops at the first repeat it finds. bibs[0] is compared with bibs[1], then with bibs[2], which is also 5."
  - text: "`(false, 6)`"
    why: "5 appears twice, at positions 0 and 2."
explain: "Step 1 compares 5 with 1, step 2 compares 5 with 5 and returns at once."
```

```rust
let mut steps = 0;
for _ in 0..5 {
    steps += 1;
}
for _ in 0..5 {
    steps += 1;
}
println!("{steps}");
```

```quiz
id: predict-one-after-another
question: What does the program above print?
options:
  - text: "`10`"
    correct: true
  - text: "`25`"
    why: "That would be one loop inside the other. Here the second loop starts after the first has finished."
  - text: "`5`"
    why: "Both loops run, and both add to the same counter."
explain: "Two loops one after the other add their steps: 5 + 5. Only a loop inside a loop multiplies them."
```

```quiz
id: why-worst-case
question: Why is an algorithm's speed usually given for its worst case?
options:
  - text: It is a promise that holds for every input of that size
    correct: true
  - text: The worst case is the input that comes most often
    why: It can be rare. It is chosen because no input of that size takes longer.
  - text: The best case is always 1 step, so it says nothing
    why: Not always; summing a list takes n steps in every case. The best case is left out because it depends on luck.
explain: The best case is luck and the average case depends on guessing the inputs; the worst case is a bound you can rely on.
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their packages in `~/lab/efficiency`, if they are not
there: `pair_count` and `step_count`.

```task
id: fix-the-counter
title: Count every comparison
goal: |
  `~/lab/efficiency/pair_count` counts how many pairs the all-pairs check compares for 2, 4, 8 and 16 runners, but its
  counter is in the wrong place: it prints `2 runners, steps: 2`, `4 runners, steps: 4` and so on, one step per
  runner. Move the counter so that it counts every comparison of two bibs, and the program prints
  `2 runners, steps: 1`, `4 runners, steps: 6`, `8 runners, steps: 28` and `16 runners, steps: 120`, one per line,
  with no warnings.
hints:
  - "The step to count is `bibs[i] == bibs[j]`. Which loop runs once for each comparison?"
  - "Move `steps += 1;` into the inner loop, on the line before the `if`."
folder: /home/learner/lab/efficiency/pair_count
setup: |
  @include shared/counting.sh
checks:
  - name: The program prints the comparisons for 2, 4, 8 and 16 runners
    run: sy-run /home/learner/lab/efficiency/pair_count
    expect: |-
      2 runners, steps: 1
      4 runners, steps: 6
      8 runners, steps: 28
      16 runners, steps: 120
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/efficiency/pair_count
    expect: no warnings
solution: |
  cd /home/learner/lab/efficiency/pair_count
  cat > src/main.rs <<'RS'
  // how many pairs the all-pairs check compares when every bib is different
  fn pair_steps(bibs: &[u32]) -> usize {
      let mut steps = 0;
      for i in 0..bibs.len() {
          for j in i + 1..bibs.len() {
              steps += 1;
              if bibs[i] == bibs[j] {
                  return steps;
              }
          }
      }
      steps
  }

  fn main() {
      for n in [2, 4, 8, 16] {
          // n runners, every bib different
          let bibs: Vec<u32> = (0..n).collect();
          println!("{n} runners, steps: {}", pair_steps(&bibs));
      }
  }
  RS
  cargo run
```

```task
id: count-search-steps
title: Count the steps of a search
goal: |
  `~/lab/efficiency/step_count` is a library project. Replace both `todo!(...)`s:

  - `search_steps(shelf, wanted)` returns how many books a search from the left compares before it stops. It stops
    at the first book equal to `wanted`, so `search_steps(&[7, 3, 7], 7)` is 1, and it compares every book when
    none is equal, so `search_steps(&[4, 8, 15], 5)` is 3. An empty shelf takes 0 steps.
  - `average_steps(shelf)` searches for each book on the shelf in turn, adds up their steps, and returns the total
    divided by the number of books, as an `f64`. For `[4, 8, 15, 16]` the searches take 1, 2, 3 and 4 steps, so it
    returns 2.5. An empty shelf gives 0.0.
hints:
  - "In `search_steps`, count one step for every book you compare, before you compare it, and `break` (or return) at the first match."
  - "In `average_steps`, call `search_steps(shelf, *book)` for every `book` in `shelf` and add up the results."
  - "Return `0.0` early when `shelf.is_empty()`, then `total as f64 / shelf.len() as f64`."
folder: /home/learner/lab/efficiency/step_count
setup: |
  @include shared/counting.sh
checks:
  - name: search_steps counts up to and including the first match, or every book
    run: |
      sy-test /home/learner/lab/efficiency/step_count <<'RS'
      use step_count::search_steps;
      #[test]
      fn counts() {
          let shelf = [4, 8, 15, 16, 23, 42];
          assert_eq!(search_steps(&shelf, 4), 1, "the first book");
          assert_eq!(search_steps(&shelf, 16), 4, "the fourth book");
          assert_eq!(search_steps(&shelf, 42), 6, "the last book");
          assert_eq!(search_steps(&shelf, 5), 6, "a book that is not there");
          assert_eq!(search_steps(&[7, 3, 7], 7), 1, "it stops at the first match");
          assert_eq!(search_steps(&[], 7), 0, "an empty shelf");
      }
      RS
    expect: ok
  - name: average_steps averages one search for each book
    run: |
      sy-test /home/learner/lab/efficiency/step_count <<'RS'
      use step_count::average_steps;
      #[test]
      fn averages() {
          assert_eq!(average_steps(&[4, 8, 15, 16]), 2.5);
          assert_eq!(average_steps(&[9]), 1.0);
          assert_eq!(average_steps(&[5, 5]), 1.0, "both searches stop at the first 5");
          assert_eq!(average_steps(&[]), 0.0, "an empty shelf");
          let big: Vec<u32> = (0..1000).collect();
          assert_eq!(average_steps(&big), 500.5);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/efficiency/step_count
    expect: no warnings
solution: |
  cd /home/learner/lab/efficiency/step_count
  cat > src/lib.rs <<'RS'
  // How many books a search from the left compares before it stops. It stops at the first book
  // equal to `wanted`, and compares every book when none is.
  pub fn search_steps(shelf: &[u32], wanted: u32) -> usize {
      let mut steps = 0;
      for book in shelf {
          steps += 1;
          if *book == wanted {
              break;
          }
      }
      steps
  }

  // The average number of comparisons over one search for each book on the shelf, in turn, or
  // 0.0 for an empty shelf.
  pub fn average_steps(shelf: &[u32]) -> f64 {
      if shelf.is_empty() {
          return 0.0;
      }
      let mut total = 0;
      for book in shelf {
          total += search_steps(shelf, *book);
      }
      total as f64 / shelf.len() as f64
  }
  RS
```

```mistakes
- **Forgetting `mut` on the counter.** `let steps = 0;` and then `steps += 1;` does not build:
  ``error[E0384]: cannot assign twice to immutable variable `steps` ``, with the help
  `consider making this binding mutable`. A counter changes, so it needs `let mut`.
- **Counting in the wrong loop.** A `steps += 1` in the outer loop of the all-pairs check counts runners, not
  comparisons, and gives n instead of n × (n - 1) / 2. Put the counter right next to the step it counts.
- **Comparing an item with itself.** With `for j in 0..bibs.len()` instead of `i + 1..bibs.len()`, the first
  comparison is `bibs[0] == bibs[0]`, so `has_repeat(&[3, 9, 4, 7])` prints `(true, 1)`: every list seems to have a
  repeat. Start the inner loop after `i`.
- **Measuring only one input.** One run on one shelf tells you one case. Try the first item, the last, and one that is
  not there, as the lesson did, before you say how many steps a function takes.
```

## Words from this lesson

- **efficiency**: how much time and memory a program needs to do its job.
- **input size (n)**: how much data a function is given, such as the number of items in a list.
- **step**: one small action that takes about the same time whatever n is, such as one comparison.
- **primitive operation**: the computer-science name for such a step.
- **best case**: the input of size n that takes the fewest steps.
- **worst case**: the input of size n that takes the most steps; the usual way to state an algorithm's speed.
- **average case**: the steps you expect over many inputs, when you know or guess how likely each is.
