---
id: big-o
title: Big-O
summary: Exact step counts such as n + 2 or n(n - 1) / 2 are more detail than anyone needs. Big-O keeps only how the count grows as n gets large, so that O(n) and O(n²) say at a glance what doubling the input does to the work. This lesson simplifies counts to Big-O, reads Big-O off code, and turns an O(n) function into an O(1) one.
minutes: 35
objectives:
  - Simplify a step count to its Big-O by keeping the fastest-growing term and dropping constant factors
  - Say what doubling n does to the work of an O(1), an O(n) and an O(n²) function
  - Read the Big-O of a function from its loops, including a loop hidden inside a call
sources:
  - title: Hello Algo, Time complexity (asymptotic upper bounds)
    url: https://www.hello-algo.com/en/chapter_computational_complexity/time_complexity/
  - title: CS50x, Week 3 notes (big O, omega and theta)
    url: https://cs50.harvard.edu/x/notes/3/
  - title: The standard library, Performance of the collections
    url: https://doc.rust-lang.org/std/collections/index.html#performance
resources:
  - title: Wikipedia, Big O notation
    url: https://en.wikipedia.org/wiki/Big_O_notation
    kind: article
    note: The exact definition, with the family of related notations such as Ω and Θ, for when you want the mathematics.
  - title: Hello Algo, Evaluating algorithm efficiency
    url: https://www.hello-algo.com/en/chapter_computational_complexity/performance_evaluation/
    kind: book
    note: Why counting how steps grow tells you more than timing one run, with pictures.
---

## Too much detail

The last lesson counted exactly: a search of n books takes n steps in the worst case, and the all-pairs check of n
runners takes n × (n - 1) / 2. Counts like these quickly get messy. A function that sums a list and then looks at its
first and last items takes n + 2 steps. If it also counted setting up the total, it would be n + 3. Two people
counting the same function can get different numbers, depending on what they call a step.

What matters, and what both people agree on, is how the count **grows** as n gets large. A shop with ten customers can
use almost any program. A shop with a million cannot, and the question then is: when the input gets ten times bigger,
does the work get ten times bigger, a hundred times bigger, or not bigger at all? Big-O is the way programmers write
the answer.

## What survives as n grows

Here are four step counts worked out for growing n:

```rust
fn main() {
    println!("{:>8} {:>8} {:>13} {:>10} {:>14}", "n", "n + 2", "n(n - 1) / 2", "100n", "n²");
    for n in [10_u64, 100, 1_000, 1_000_000] {
        println!("{n:>8} {:>8} {:>13} {:>10} {:>14}", n + 2, n * (n - 1) / 2, 100 * n, n * n);
    }
}
```

```console
$ cargo run
   Compiling growth_table v0.1.0 (/home/learner/lab/efficiency/growth_table)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/growth_table`
       n    n + 2  n(n - 1) / 2       100n             n²
      10       12            45       1000            100
     100      102          4950      10000          10000
    1000     1002        499500     100000        1000000
 1000000  1000002  499999500000  100000000  1000000000000
```

`10_u64` makes the numbers `u64`, so that a million squared fits. Read the columns:

- **n + 2**: the 2 matters when n is 10, and is lost in the noise when n is a million. A part of the count that
  grows more slowly than another part stops mattering as n grows.
- **n(n - 1) / 2**: the "- 1" and the "/ 2" change the number, but not how it grows. Each time n gets 10 times bigger,
  the count gets about 100 times bigger, just like the n² column next to it.
- **100n against n²**: 100n is the bigger count while n is under 100, they are equal at 100, and after that n² races
  away: at a million, n² is ten thousand times bigger. However large the number in front of n, n² passes it at some n
  and never looks back.

## Two rules for simplifying

So, to describe how a count grows, programmers keep only what decides it for large n:

1. **Keep the fastest-growing part and drop the rest.** n + 2 becomes n. n²/2 - n/2 becomes n²/2.
2. **Drop the number it is multiplied by**, the **constant factor**. n²/2 becomes n². 100n becomes n.

What is left is written inside **O( )** and read "big O of": n + 2 steps is **O(n)**, said "O of n" (or "order n",
as [[searching-and-sorting]] said it); n(n - 1) / 2 is **O(n²)**, "O of n squared"; and a count that does not depend
on n at all, such as 1 or 40, is **O(1)**, "O of one". This way of writing growth is called **Big-O notation**, and the
Big-O of a function is also called its **time complexity**.

These three have names of their own. O(1) is **constant time**, because the steps stay the same. O(n) is **linear
time**, because the steps grow in a straight line with n. O(n²) is **quadratic time**, from the Latin word for a
square.

Why is it fair to drop the constant factor? Because it describes the computer and the details of a step, not the
algorithm: a computer twice as fast halves every count's time, but an O(n²) function still does four times the work
when n doubles. And, as the table showed, a bigger kind of growth always wins in the end.

Strictly, O(n) means "grows no faster than n, give or take a constant factor": past some size, the steps are never more
than a fixed number times n. It is an upper bound, and it is usually given for the worst case. Computer scientists
have two more letters you may see: **Ω** (Big-Omega) for "grows at least as fast as", and **Θ** (Big-Theta) for "grows
exactly as fast as". This course only uses O, which is also what most programmers say in everyday talk.

## What doubling n does

Big-O tells you what happens to the work when the input grows. Here are three functions with a counter in each: one
looks at the first reading, one visits every reading, and one visits every pair of readings.

```rust
// one step: look at the first reading
fn first_steps(readings: &[u32]) -> u64 {
    let mut steps = 0;
    if !readings.is_empty() {
        steps += 1;
    }
    steps
}

// one step for each reading: add it to a total
fn total_steps(readings: &[u32]) -> u64 {
    let mut steps = 0;
    for _ in readings {
        steps += 1;
    }
    steps
}

// one step for each pair of readings: compare them
fn pair_steps(readings: &[u32]) -> u64 {
    let mut steps = 0;
    for i in 0..readings.len() {
        for _ in i + 1..readings.len() {
            steps += 1;
        }
    }
    steps
}

fn main() {
    for n in [1_000, 2_000, 4_000] {
        let readings: Vec<u32> = (0..n).collect();
        println!(
            "n = {n}: first {}, total {}, pairs {}",
            first_steps(&readings),
            total_steps(&readings),
            pair_steps(&readings)
        );
    }
}
```

```console
$ cargo run
   Compiling doubling_steps v0.1.0 (/home/learner/lab/efficiency/doubling_steps)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/doubling_steps`
n = 1000: first 1, total 1000, pairs 499500
n = 2000: first 1, total 2000, pairs 1999000
n = 4000: first 1, total 4000, pairs 7998000
```

Each row doubles n:

| function | Big-O | when n doubles, the steps |
| --- | --- | --- |
| `first_steps` | O(1) | stay the same: 1, 1, 1 |
| `total_steps` | O(n) | double: 1000, 2000, 4000 |
| `pair_steps` | O(n²) | grow four times: 499500, 1999000, 7998000 |

An O(n) function given twice the data does twice the work, which feels fair. An O(n²) function given twice the data
does four times the work, and ten times the data a hundred times the work. That is the difference between a program
that copes when a shop grows and one that grinds to a halt.

## Reading Big-O from code

You rarely need to count exactly. Look at the loops:

- **No loop over the input**, and no call to something that loops over it: **O(1)**. `readings[0]`,
  `readings.len()`, a calculation.
- **One loop over the input**: **O(n)**. A search, a sum, the largest item.
- **A loop over the input inside another loop over the input**: **O(n²)**. The all-pairs check.
- **Two loops one after the other**: their steps add up, n + n = 2n, which is still **O(n)**. Only a loop *inside* a
  loop multiplies.
- **A loop that always runs a fixed number of times**, such as 7 for the days of a week, is a constant factor: a loop
  over n readings with a 7-turn loop inside is 7n steps, **O(n)**.
- **Two different inputs**: a loop over n tickets inside a loop over m seats is n × m steps, written **O(n × m)**.

Watch for the loop you cannot see. `list.contains(&x)` looks like one step, but inside it searches the list from the
start, as in [[lists]]: it is O(n) by itself. So a loop over n guests that calls `contains` on a list of n names is
O(n) × O(n) = O(n²). The standard library's documentation gives the Big-O of each collection's methods, and the lesson
What collections cost puts them to use.

## From O(n) to O(1)

Sometimes a little thinking removes a loop altogether. At a party of n guests, every guest shakes hands once with
every other guest. Counting the handshakes one by one is the all-pairs loop, O(n²). But the lesson Counting steps
already worked out what that loop adds up to, n × (n - 1) / 2, and a formula is a few steps whatever n is:

```rust
// every guest shakes hands once with every other guest: count the handshakes one by one
fn handshakes_counted(guests: u64) -> u64 {
    let mut count = 0;
    for i in 0..guests {
        for _ in i + 1..guests {
            count += 1;
        }
    }
    count
}

// the same number from the formula of the lesson Counting steps
fn handshakes_formula(guests: u64) -> u64 {
    guests * (guests - 1) / 2
}

fn main() {
    for guests in [2, 10, 1_000, 20_000] {
        println!(
            "{guests:>6} guests: {} counted, {} from the formula",
            handshakes_counted(guests),
            handshakes_formula(guests)
        );
    }
}
```

```console
$ cargo run
   Compiling handshakes v0.1.0 (/home/learner/lab/efficiency/handshakes)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/handshakes`
     2 guests: 1 counted, 1 from the formula
    10 guests: 45 counted, 45 from the formula
  1000 guests: 499500 counted, 499500 from the formula
 20000 guests: 199990000 counted, 199990000 from the formula
```

Both give the same answers, and when you run it you will notice the pause before the last line: counting 20,000
guests one pair at a time takes almost 200 million steps, while the formula takes three, a subtraction, a
multiplication and a division. The formula is O(1).

## Check yourself

Read each program and work out what it prints before you pick an answer.

```rust
fn steps(n: u32) -> u32 {
    let mut steps = 0;
    for _ in 0..n {
        for _ in 0..n {
            steps += 1;
        }
    }
    steps
}

fn main() {
    println!("{} {}", steps(3), steps(6));
}
```

```quiz
id: predict-doubling
question: What does the program above print?
options:
  - text: "`9 36`"
    correct: true
  - text: "`9 18`"
    why: "That is what an O(n) function would do. Both loops run n times, so doubling n multiplies the steps by 4."
  - text: "`6 12`"
    why: "The loops are inside each other, so their turns multiply, 3 × 3, not add."
explain: "The function is O(n²): 3 × 3 = 9, and doubling n to 6 gives 6 × 6 = 36, four times as many."
```

```rust
let n = 1000;
let mut steps = 0;
for _ in 0..n {
    for _ in 0..7 {
        steps += 1;
    }
}
println!("{steps}");
```

```quiz
id: predict-fixed-inner
question: What does the program above print, and what is its Big-O in n?
options:
  - text: "`7000`, and it is O(n)"
    correct: true
  - text: "`1000000`, and it is O(n²)"
    why: "The inner loop runs 7 times, not n times. A fixed number of turns is a constant factor."
  - text: "`1007`, and it is O(n)"
    why: "The inner loop is inside the outer one, so its 7 turns happen on each of the 1000 outer turns: they multiply."
explain: "1000 × 7 = 7000 steps, which is 7n. Dropping the constant factor 7 leaves O(n)."
```

```rust
for n in [50, 200] {
    println!("{} {}", 100 * n, n * n);
}
```

```quiz
id: predict-crossover
question: What does the program above print?
options:
  - text: "`5000 2500` and then `20000 40000`"
    correct: true
  - text: "`5000 2500` and then `20000 20000`"
    why: "200 × 200 is 40000."
  - text: "`2500 5000` and then `40000 20000`"
    why: "The first number is 100n and the second n². At 50, 100n is the bigger one; at 200, n² has passed it."
explain: "100n is ahead while n is under 100 and behind after that. For large n, n² always wins, whatever the constant in front of n."
```

```quiz
id: hidden-loop
question: "`guests` and `invited` are both `Vec`s of n names. What is the Big-O of `for g in &guests { if invited.contains(g) { count += 1; } }`?"
options:
  - text: O(n²), because `contains` searches the whole list each time
    correct: true
  - text: O(n), because there is only one loop
    why: "`contains` is a loop too, inside the `for`. It searches `invited` from the start for every guest."
  - text: O(1), because `contains` is one method call
    why: A method call is one step only when the method itself does not loop over its input.
explain: "n guests times up to n comparisons each: O(n²). [[maps-and-sets]] showed the fix, a set whose `contains` is about one step."
```

```command
id: big-o-linear
question: "A function takes 3n + 2 steps. Type its Big-O, such as `O(n)`."
accept: ["O(n)"]
pattern: '^O\(n\)$'
placeholder: O(…)
```

```command
id: big-o-quadratic
question: "A function takes n²/2 + n/2 + 7 steps. Type its Big-O. Write n² as `n²` or `n^2`."
accept: ["O(n²)", "O(n^2)"]
pattern: '^O\(n(²|\^2)\)$'
placeholder: O(…)
```

```command
id: big-o-constant
question: "A function takes 40 steps whatever n is. Type its Big-O."
accept: ["O(1)"]
pattern: '^O\(1\)$'
placeholder: O(…)
```

## Practice

The task's **Prepare the sandbox for this task** button makes its package in `~/lab/efficiency`, if it is not there:
`seats`.

```task
id: seats-in-one-step
title: Count the seats without a loop
goal: |
  A theatre's first row has 1 seat, its second row 2, and so on: row r has r seats. `~/lab/efficiency/seats` is a
  library project whose `seats(rows)` adds the rows up one at a time, which is O(n) in the number of rows: for a
  theatre with 4 billion rows (a big theatre), it takes seconds. Rewrite `seats` with a formula instead of a loop, so
  that it is O(1) and answers `seats(4_000_000_000)` in a moment. It must still give `seats(0)` = 0, `seats(1)` = 1,
  `seats(4)` = 10 and `seats(100)` = 5050, with no warnings.
hints:
  - "Pair the first row with the last: 1 + rows. The second with the one before last: 2 + (rows - 1). Every pair has rows + 1 seats."
  - "There are rows / 2 such pairs, so the total is rows × (rows + 1) / 2. Multiply before you divide, or the whole-number division loses the half."
  - "`rows * (rows + 1) / 2` fits in a `u64` for 4 billion rows."
folder: /home/learner/lab/efficiency/seats
setup: |
  @include shared/bigo.sh
checks:
  - name: seats gives the right totals for small theatres
    run: |
      sy-test /home/learner/lab/efficiency/seats <<'RS'
      use seats::seats;
      #[test]
      fn small() {
          assert_eq!(seats(0), 0);
          assert_eq!(seats(1), 1);
          assert_eq!(seats(2), 3);
          assert_eq!(seats(3), 6);
          assert_eq!(seats(4), 10);
          assert_eq!(seats(100), 5050);
          assert_eq!(seats(101), 5151);
      }
      RS
    expect: ok
  - name: seats answers for 4 billion rows within 2 seconds
    run: |
      sy-test /home/learner/lab/efficiency/seats <<'RS'
      use seats::seats;
      use std::sync::mpsc;
      use std::thread;
      use std::time::Duration;
      #[test]
      fn four_billion_rows() {
          let (tx, rx) = mpsc::channel();
          thread::spawn(move || {
              let _ = tx.send(seats(4_000_000_000));
          });
          let got = rx
              .recv_timeout(Duration::from_secs(2))
              .expect("seats(4_000_000_000) took more than 2 seconds: is there still a loop?");
          assert_eq!(got, 8_000_000_002_000_000_000);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/efficiency/seats
    expect: no warnings
solution: |
  cd /home/learner/lab/efficiency/seats
  cat > src/lib.rs <<'RS'
  // A theatre's first row has 1 seat, its second row 2 seats, and so on: row r has r seats.

  // How many seats a theatre with `rows` rows has. Pairing the first row with the last, the
  // second with the one before last and so on gives rows / 2 pairs of rows + 1 seats each.
  pub fn seats(rows: u64) -> u64 {
      rows * (rows + 1) / 2
  }
  RS
```

```mistakes
- **A formula that overflows.** With `u32`, `rows * (rows + 1) / 2` is fine for 1,000 rows and panics for 70,000:
  `attempt to multiply with overflow`. The answer, 2,450,035,000, fits in a `u32`, but 70,000 × 70,001 does not,
  and the multiplication happens before the division. Pick a type big enough for the middle of the calculation, not
  only for the answer, as in [[expressions-and-operators]].
- **Dividing before multiplying.** `rows / 2 * (rows + 1)` gives `3 rows: 4 seats` and `5 rows: 12 seats`, because
  `3 / 2` is 1 in whole numbers. Multiply first, then divide: `rows * (rows + 1)` is always even.
- **Keeping the constants.** O(2n) and O(n² + n) are not wrong, but they are not simplified: say O(n) and O(n²).
- **Thinking O(1) means fast.** O(1) means the time does not grow with n. A step that takes a whole second is O(1), and
  for small n an O(n) function can beat it. Big-O describes growth, not speed.
```

## Words from this lesson

- **Big-O notation**: a way to write how a step count grows as n gets large, keeping only the fastest-growing part
  without its constant factor, such as O(n).
- **time complexity**: the Big-O of the steps a function takes.
- **constant factor**: the number a count is multiplied by, such as the 3 in 3n; Big-O drops it.
- **O(1)**: constant time; the steps do not depend on n.
- **O(n)**: linear time; doubling n doubles the steps.
- **O(n²)**: quadratic time; doubling n multiplies the steps by four.
- **Ω (Big-Omega) and Θ (Big-Theta)**: "grows at least as fast as" and "grows exactly as fast as"; named here, not
  used in this course.
