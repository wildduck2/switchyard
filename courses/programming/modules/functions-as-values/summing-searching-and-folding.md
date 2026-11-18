---
id: summing-searching-and-folding
title: Summing, searching and folding
summary: "Many questions about a list have one answer: the total, how many passed, whether anyone failed, the first who did, the best mark. Iterators have a method for each, `sum`, `count`, `any`, `all`, `find`, `min` and `max`, and `fold` for every question that has none of its own."
minutes: 40
objectives:
  - Reduce a list to one answer with `sum`, `count`, `min`, `max`, `any`, `all` and `find`
  - Say what each gives for an empty list, and why `min`, `max` and `find` give an `Option`
  - Write a `fold` with a starting value and a closure, and trace it by hand
  - Find the largest of some decimals, and the struct with the largest field, where `max` alone cannot
sources:
  - title: The Rust Programming Language, Methods that Consume the Iterator
    url: https://doc.rust-lang.org/book/ch13-02-iterators.html#methods-that-consume-the-iterator
  - title: Trait std::iter::Iterator, method fold
    url: https://doc.rust-lang.org/std/iter/trait.Iterator.html#method.fold
  - title: Trait std::iter::Iterator, method any
    url: https://doc.rust-lang.org/std/iter/trait.Iterator.html#method.any
  - title: Trait std::iter::Iterator, method find
    url: https://doc.rust-lang.org/std/iter/trait.Iterator.html#method.find
resources:
  - title: Rust by Example, Searching through iterators
    url: https://doc.rust-lang.org/rust-by-example/fn/closures/closure_examples/iter_find.html
    kind: guide
    note: "`find` and `position` on vectors and arrays, with the references each closure is given."
  - title: Trait std::iter::Iterator, method max_by_key
    url: https://doc.rust-lang.org/std/iter/trait.Iterator.html#method.max_by_key
    kind: reference
    note: The largest item by a key you choose, and the methods next to it for the smallest and for your own comparison.
---

A teacher has the marks of one exam and wants a summary: the total and the average, how many passed, whether anyone failed and who failed first, the best and the worst mark. In [[lists]] each of these was a loop with one variable carrying the answer from turn to turn. Each of those loops has a name and a method of its own, and the method says what the loop only showed.

## One list, one answer

The methods in this lesson are consumers, like `collect` in the last lesson: they ask an iterator for its items and give back a single answer. **Reducing** a list means boiling it down to one answer like this. Each method replaces a loop you already know:

| The question | The method | It gives | The loop it replaces |
| --- | --- | --- | --- |
| What do they add up to? | `sum()` | the total | the running total of [[repetition]] |
| How many pass a test? | `filter(test).count()` | a `usize` | a counter |
| What is the smallest or largest? | `min()`, `max()` | an `Option` | `largest` in [[lists]] |
| Does any item pass? | `any(test)` | `true` or `false` | the search with a flag of [[repetition]] |
| Do all items pass? | `all(test)` | `true` or `false` | the same search, for a failure |
| Which is the first to pass? | `find(test)` | an `Option` | a search that keeps what it found |
| Anything else | `fold(start, closure)` | your own answer | the loop that carries one answer |

## sum and count

```rust
fn main() {
    // one exam's marks, out of 100
    let marks: Vec<u32> = vec![72, 45, 91, 38, 66, 80];
    let total: u32 = marks.iter().sum();
    let average = total as f64 / marks.len() as f64;
    let passed = marks.iter().filter(|m| **m >= 50).count();
    println!("total: {}", total);
    println!("average: {}", average);
    println!("passed: {} of {}", passed, marks.len());
}
```

```console
$ cargo run
   Compiling grades v0.1.0 (/home/learner/lab/functions-as-values/grades)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/grades`
total: 392
average: 65.33333333333333
passed: 4 of 6
```

- `sum()` adds up every item. Like `collect`, it can make more than one type of answer, so the variable says which: `let total: u32`. Without it, rustc says "type annotations needed" (see the mistakes).
- The average divides as decimals, with `as f64` on both numbers, as in [[expressions-and-operators]].
- `count()` counts the items that reach it, here those the `filter` let through: 72, 91, 66 and 80. It gives a `usize`, the type for counts, like `len()`.
- The `filter` test has two `*`, as in the last lesson: it is lent references to the marks.

## min and max

```rust
fn main() {
    let marks: Vec<u32> = vec![72, 45, 91, 38, 66, 80];
    println!("best: {:?}", marks.iter().max());
    println!("worst: {:?}", marks.iter().min());

    let no_marks: Vec<u32> = Vec::new();
    println!("best of none: {:?}", no_marks.iter().max());

    match marks.iter().max() {
        Some(best) => println!("the best mark is {}", best),
        None => println!("there are no marks yet"),
    }
}
```

```console
$ cargo run
   Compiling grades v0.1.0 (/home/learner/lab/functions-as-values/grades)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/grades`
best: Some(91)
worst: Some(38)
best of none: None
the best mark is 91
```

- `max()` and `min()` give an `Option`. An empty list has no largest item, and `None` says so, as `highest` did in [[enums-and-options]]. The bugs of [[lists]], a made-up start of 0 and a panic on `list[0]`, cannot happen here.
- To use the mark, take it out of the `Option` with a `match`, `if let` or `unwrap_or`, as in [[enums-and-options]].
- With `.iter()`, what is inside the `Some` is a reference into the list. Add `.copied()` to get a copy: `marks.iter().max().copied()` is an `Option<u32>`.

### Decimals and structs

`max` does not work on decimals:

```rust
fn main() {
    let temps: Vec<f64> = vec![12.5, -3.0, 20.25, 8.0];
    println!("warmest: {:?}", temps.iter().max());
}
```

```console
$ cargo run
   Compiling grades v0.1.0 (/home/learner/lab/functions-as-values/grades)
error[E0277]: the trait bound `f64: Ord` is not satisfied
    --> src/main.rs:3:44
     |
   3 |     println!("warmest: {:?}", temps.iter().max());
     |                                            ^^^ the trait `Ord` is not implemented for `f64`
     |
     = help: the following other types implement trait `Ord`:
               i128
               i16
               i32
               i64
               i8
               isize
               u128
               u16
             and 4 others
     = note: required for `&f64` to implement `Ord`
note: required by a bound in `std::iter::Iterator::max`
    --> /home/learner/.rustup/toolchains/1.99.0-x86_64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/iter/traits/iterator.rs:3249:21
     |
3246 |     fn max(self) -> Option<Self::Item>
     |        --- required by a bound in this associated function
...
3249 |         Self::Item: Ord,
     |                     ^^^ required by this bound in `Iterator::max`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `grades` (bin "grades") due to 1 previous error
```

The first lines say it all; the `note:` below points into Rust's own library, where `max` asks for `Ord`, and you can skip it.

**`Ord`** is the ability to put any two values in order, and the whole numbers have it. An `f64` does not, because of the special value "not a number" from [[how-computers-store-data]], which is neither bigger nor smaller than anything. An ability like `Ord` is a trait, the promise a type keeps that [[errors-as-values]] mentioned, and the last lesson of this module shows how traits work. For decimals, `fold`, below, does the job.

For a list of structs, `max_by_key` finds the item whose field is largest. Its closure picks the field to compare, the **key**:

```rust
struct Student {
    name: String,
    mark: u32,
}

fn main() {
    let class = vec![
        Student { name: String::from("Ada"), mark: 72 },
        Student { name: String::from("Ben"), mark: 91 },
        Student { name: String::from("Cy"), mark: 45 },
    ];
    match class.iter().max_by_key(|s| s.mark) {
        Some(top) => println!("top of the class: {} with {}", top.name, top.mark),
        None => println!("the class is empty"),
    }
    match class.iter().min_by_key(|s| s.mark) {
        Some(s) => println!("needs help: {} with {}", s.name, s.mark),
        None => println!("the class is empty"),
    }
}
```

```console
$ cargo run
   Compiling grades v0.1.0 (/home/learner/lab/functions-as-values/grades)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/grades`
top of the class: Ben with 91
needs help: Cy with 45
```

`max_by_key` gives the whole student, not only the mark, so you can print the name too.

## any, all and find

```rust
fn main() {
    let marks: Vec<u32> = vec![72, 45, 91, 38, 66, 80];
    println!("did anyone fail? {}", marks.iter().any(|m| *m < 50));
    println!("did everyone pass? {}", marks.iter().all(|m| *m >= 50));
    println!("is every mark at least 30? {}", marks.iter().all(|m| *m >= 30));
    println!("the first fail: {:?}", marks.iter().find(|m| **m < 50));
    println!("a mark of 100: {:?}", marks.iter().find(|m| **m == 100));
}
```

```console
$ cargo run
   Compiling grades v0.1.0 (/home/learner/lab/functions-as-values/grades)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/grades`
did anyone fail? true
did everyone pass? false
is every mark at least 30? true
the first fail: Some(45)
a mark of 100: None
```

- `any(test)` is `true` when at least one item passes the test: 45 is below 50.
- `all(test)` is `true` when every item passes. 45 and 38 fail "at least 50", and every mark passes "at least 30".
- `find(test)` gives the first item that passes, in `Some`, or `None` when none does. 45 comes before 38, so 45 is the answer.

Look at the stars. `any` and `all` give back only `true` or `false`, so they hand each item to the test: one `*`. `find` gives an item back to you, so, like `filter`, it only lends it to the test: two `*`. You do not need to remember this; rustc says how many it expected, as the mistakes show.

### They stop as soon as they know

`any`, `all` and `find` stop asking for items the moment they have their answer:

```rust
fn main() {
    let marks: Vec<u32> = vec![72, 45, 91, 38, 66, 80];
    let anyone_failed = marks.iter().any(|m| {
        println!("looking at {}", m);
        *m < 50
    });
    println!("did anyone fail? {}", anyone_failed);
}
```

```console
$ cargo run
   Compiling grades v0.1.0 (/home/learner/lab/functions-as-values/grades)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/grades`
looking at 72
looking at 45
did anyone fail? true
```

Once 45 failed, the answer was `true`, and the other four marks were never looked at. Stopping early once the answer is known is called **short-circuiting**, the same word as for `&&` and `||` in [[expressions-and-operators]]. A search with a flag and a `break` did the same in [[repetition]]; here the method does it for you.

### The empty list

For a list with nothing in it, `sum` is 0, `count` is 0, `max`, `min` and `find` are `None`, and `any` is `false`: nothing passed. `all` is `true`. That one surprises people, but it is the useful answer: "did every student pass?" with no students has no student who failed, so nothing breaks the rule. A check like "every reading is in range" should pass on a day with no readings.

## fold: carry your own answer

When no method has your question's name, `fold` does the general job. It takes two things: the answer to start from, and a closure that gets the answer so far and one item, and gives back the new answer so far. The answer being carried along is called the **accumulator**.

```text
marks.iter().fold(0, |so_far, m| so_far + m)

item     so_far before    so_far + m     so_far after
 72            0              72              72
 45           72             117             117
 91          117             208             208
 38          208             246             246
 66          246             312             312
 80          312             392             392      the answer
```

```rust
fn main() {
    let marks: Vec<u32> = vec![72, 45, 91, 38, 66, 80];
    let total = marks.iter().fold(0, |so_far, m| so_far + m);
    println!("total: {}", total);

    let temps: Vec<f64> = vec![12.5, -3.0, 20.25, 8.0];
    let warmest = temps.iter().fold(temps[0], |best, t| if *t > best { *t } else { best });
    println!("warmest: {}", warmest);

    let words = vec!["tea", "biscuits", "jam"];
    let letters = words.iter().fold(0, |so_far, w| so_far + w.len());
    println!("letters: {}", letters);
}
```

```console
$ cargo run
   Compiling grades v0.1.0 (/home/learner/lab/functions-as-values/grades)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/grades`
total: 392
warmest: 20.25
letters: 14
```

- The first `fold` is `sum` written out: start at 0, add each mark.
- The second finds the warmest decimal, which `max` could not. It starts from a real reading, `temps[0]`, as [[lists]] taught, and keeps whichever is bigger, the best so far or this reading. The closure is the body of the old loop, turned into an expression with the `if` of [[decisions]]. Like that loop, it needs a list that is not empty.
- The third adds up the lengths of the words, 3 + 8 + 3.

Every method in this lesson could be written as a `fold`. Use the named one when there is one: `sum()` says at a glance what `fold(0, |so_far, m| so_far + m)` makes you read.

## Check yourself

```rust
fn main() {
    let marks: Vec<u32> = Vec::new();
    let anyone_failed = marks.iter().any(|m| *m < 50);
    let everyone_passed = marks.iter().all(|m| *m >= 50);
    println!("{} {}", anyone_failed, everyone_passed);
}
```

```quiz
id: predict-any-all-empty
question: What does this program print?
options:
  - text: "`false true`"
    correct: true
  - text: "`false false`"
    why: "With no marks, there is no mark that fails, so `all` is `true`."
  - text: "`true true`"
    why: "`any` needs at least one item that passes; there are none."
  - text: It panics, because the list is empty
    why: "`any` and `all` work on any list. On an empty one they give `false` and `true`."
explain: "No mark is below 50, so `any` is `false`; no mark breaks \"at least 50\", so `all` is `true`."
```

```rust
fn main() {
    let numbers = vec![3, 1, 4];
    let result = numbers.iter().fold(10, |so_far, n| so_far - n);
    println!("{}", result);
}
```

```quiz
id: predict-fold-subtract
question: What does this program print?
options:
  - text: "`2`"
    correct: true
  - text: "`8`"
    why: "The fold starts from 10 and takes away every item: 10 - 3 - 1 - 4."
  - text: "`-8`"
    why: "The starting value is 10, not 0."
  - text: "`10`"
    why: "The closure's result becomes the new answer so far each turn."
explain: "10 - 3 is 7, 7 - 1 is 6, 6 - 4 is 2."
```

```rust
fn main() {
    let marks = vec![55, 72, 90, 64];
    println!("{:?}", marks.iter().find(|m| **m > 60));
}
```

```quiz
id: predict-find-first
question: What does this program print?
options:
  - text: "`Some(72)`"
    correct: true
  - text: "`Some(90)`"
    why: "`find` gives the first item that passes, not the largest."
  - text: "`[72, 90, 64]`"
    why: "That would be a `filter` and a `collect`. `find` stops at the first match."
  - text: "`72`"
    why: "`find` might find nothing, so its answer is an `Option`, printed with `Some`."
explain: "55 fails, 72 passes, and `find` stops there."
```

```rust
fn main() {
    let scores = vec![3, 9, 9, 2];
    let none: Vec<i32> = Vec::new();
    println!("{:?} {:?}", scores.iter().max(), none.iter().min());
}
```

```quiz
id: predict-max-min-empty
question: What does this program print?
options:
  - text: "`Some(9) None`"
    correct: true
  - text: "`Some(9) Some(0)`"
    why: "An empty list has no smallest item, and Rust does not make one up."
  - text: "`9 0`"
    why: "`max` and `min` give an `Option`."
  - text: It panics, because `none` is empty
    why: "`min` on an empty list gives `None`; there is no index to go out of bounds."
explain: "Two 9s are still one largest value, 9. The empty list's `min` is `None`."
```

```rust
fn main() {
    let marks = vec![72, 45, 91, 38];
    let everyone_passed = marks.iter().all(|m| {
        println!("checking {}", m);
        *m >= 50
    });
    println!("{}", everyone_passed);
}
```

```quiz
id: predict-all-stops-early
question: What does this program print?
options:
  - text: "`checking 72`, `checking 45`, `false`"
    correct: true
  - text: "`checking 72`, `checking 45`, `checking 91`, `checking 38`, `false`"
    why: "`all` stops at the first failure: after 45, the answer cannot be `true` any more."
  - text: "`checking 72`, `checking 45`, `checking 91`, `checking 38`, `true`"
    why: "45 and 38 are below 50, so not every mark passed."
  - text: "`false` only"
    why: "The closure prints each mark it is given, and it is given marks until one fails."
explain: "`all` short-circuits: 72 passes, 45 fails, and the answer is `false` without looking further."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their packages in `~/lab/functions-as-values`, if they are not there yet: two libraries, `gradebook` and `thermometer`.

```task
id: gradebook
title: A grade book
goal: |
  `~/lab/functions-as-values/gradebook` is a library with four functions whose bodies are `todo!()`. A mark of 50 or more is a pass. Write each body as a chain, with no loop, and with no warnings:

  - `passed(marks)` gives how many marks are passes;
  - `everyone_passed(marks)` says whether every mark is a pass, and is `true` for no marks;
  - `first_fail(marks)` gives the first mark below 50, or `None`;
  - `best(marks)` gives the highest mark, or `None` for no marks.
hints:
  - "`passed` is a `filter` and a `count`; `everyone_passed` is an `all`."
  - "`find` and `max` give an `Option` of a reference. `.copied()` turns it into an `Option<u32>`, as in [[maps-and-sets]]."
  - "`find`'s test is lent a reference to a reference: `**m < 50`. `all`'s test gets the reference itself: `*m >= 50`."
folder: /home/learner/lab/functions-as-values/gradebook
setup: |
  @include shared/folding.sh
checks:
  - name: passed and everyone_passed are right
    run: |
      sy-test /home/learner/lab/functions-as-values/gradebook <<'RS'
      use gradebook::{everyone_passed, passed};

      #[test]
      fn counts_passes() {
          assert_eq!(passed(&[72, 45, 91, 38, 66, 80]), 4);
          assert_eq!(passed(&[50, 49]), 1);
          assert_eq!(passed(&[]), 0);
      }

      #[test]
      fn everyone() {
          assert!(everyone_passed(&[50, 72, 91]));
          assert!(!everyone_passed(&[72, 45, 91]));
          assert!(everyone_passed(&[]));
      }
      RS
    expect: ok
  - name: first_fail and best are right, with None for no answer
    run: |
      sy-test /home/learner/lab/functions-as-values/gradebook <<'RS'
      use gradebook::{best, first_fail};

      #[test]
      fn first() {
          assert_eq!(first_fail(&[72, 45, 91, 38]), Some(45));
          assert_eq!(first_fail(&[72, 91]), None);
          assert_eq!(first_fail(&[]), None);
      }

      #[test]
      fn highest() {
          assert_eq!(best(&[72, 45, 91, 38]), Some(91));
          assert_eq!(best(&[7]), Some(7));
          assert_eq!(best(&[]), None);
      }
      RS
    expect: ok
  - name: src/lib.rs has no loop
    run: grep -c -E '^[[:space:]]*(for|while|loop)[[:space:](]' /home/learner/lab/functions-as-values/gradebook/src/lib.rs
    expect: "0"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/functions-as-values/gradebook
    expect: no warnings
solution: |
  cd /home/learner/lab/functions-as-values/gradebook
  cat > src/lib.rs <<'RS'
  // How many marks are 50 or more.
  pub fn passed(marks: &[u32]) -> usize {
      marks.iter().filter(|m| **m >= 50).count()
  }

  // Whether every mark is 50 or more. With no marks, no one failed, so it is true.
  pub fn everyone_passed(marks: &[u32]) -> bool {
      marks.iter().all(|m| *m >= 50)
  }

  // The first mark below 50, or None when no mark is below 50.
  pub fn first_fail(marks: &[u32]) -> Option<u32> {
      marks.iter().find(|m| **m < 50).copied()
  }

  // The highest mark, or None when there are no marks.
  pub fn best(marks: &[u32]) -> Option<u32> {
      marks.iter().max().copied()
  }
  RS
  cargo build
```

```task
id: thermometer-fold
title: The warmest reading and the spread
goal: |
  `~/lab/functions-as-values/thermometer` is a library for a thermometer's readings, which are decimals, so `max` and `min` do not work on them. Write both bodies with `fold`, with no loop, and with no warnings:

  - `warmest(temps)` gives the warmest reading: for `[12.5, -3.0, 20.25, 8.0]` it is `20.25`;
  - `spread(temps)` gives how far apart the warmest and the coldest readings are: for the same readings, `20.25 - -3.0`, which is `23.25`.

  There is always at least one reading.
hints:
  - "Start from a real reading, `temps[0]`, and keep the bigger of the best so far and each reading: `|best, t| if *t > best { *t } else { best }`."
  - "`spread` needs the coldest reading too: another `fold`, which keeps the smaller one. Then subtract."
folder: /home/learner/lab/functions-as-values/thermometer
setup: |
  @include shared/folding.sh
checks:
  - name: warmest gives the warmest reading
    run: |
      sy-test /home/learner/lab/functions-as-values/thermometer <<'RS'
      use thermometer::warmest;

      #[test]
      fn warmest_reading() {
          assert_eq!(warmest(&[12.5, -3.0, 20.25, 8.0]), 20.25);
          assert_eq!(warmest(&[-4.5, -1.25, -9.0]), -1.25);
          assert_eq!(warmest(&[7.0]), 7.0);
      }
      RS
    expect: ok
  - name: spread gives the distance from the coldest to the warmest
    run: |
      sy-test /home/learner/lab/functions-as-values/thermometer <<'RS'
      use thermometer::spread;

      #[test]
      fn spread_of_readings() {
          assert_eq!(spread(&[12.5, -3.0, 20.25, 8.0]), 23.25);
          assert_eq!(spread(&[-4.5, -1.25, -9.0]), 7.75);
          assert_eq!(spread(&[7.0]), 0.0);
      }
      RS
    expect: ok
  - name: src/lib.rs uses fold and has no loop
    run: |
      grep -c 'fold(' /home/learner/lab/functions-as-values/thermometer/src/lib.rs | sed 's/^[1-9][0-9]*$/uses fold/'
      grep -c -E '^[[:space:]]*(for|while|loop)[[:space:](]' /home/learner/lab/functions-as-values/thermometer/src/lib.rs
    expect: |-
      uses fold
      0
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/functions-as-values/thermometer
    expect: no warnings
solution: |
  cd /home/learner/lab/functions-as-values/thermometer
  cat > src/lib.rs <<'RS'
  // The warmest of the readings. There is always at least one reading.
  pub fn warmest(temps: &[f64]) -> f64 {
      temps.iter().fold(temps[0], |best, t| if *t > best { *t } else { best })
  }

  // How far apart the warmest and the coldest readings are. There is always at least one reading.
  pub fn spread(temps: &[f64]) -> f64 {
      let coldest = temps.iter().fold(temps[0], |low, t| if *t < low { *t } else { low });
      warmest(temps) - coldest
  }
  RS
  cargo build
```

````mistakes Common mistakes when reducing a list
- **`sum` with no type to aim for.** `sum` can make many types of total:

  ```text
  error[E0283]: type annotations needed
      --> src/main.rs:3:9
       |
     3 |     let total = marks.iter().sum();
       |         ^^^^^                --- type must be known at this point
       |
       = note: the type must implement `Sum<&u32>`
  ...
  help: consider giving `total` an explicit type
       |
     3 |     let total: /* Type */ = marks.iter().sum();
       |              ++++++++++++
  ```

  Write the type: `let total: u32 = marks.iter().sum();`, or `sum::<u32>()`.
- **Using the answer of `max` as a number.** It is an `Option`, because the list might be empty:

  ```text
  error[E0308]: mismatched types
   --> src/main.rs:3:21
    |
  3 |     let best: u32 = marks.iter().max();
    |               ---   ^^^^^^^^^^^^^^^^^^ expected `u32`, found `Option<&u32>`
    |               |
    |               expected due to this
  ```

  Handle the `None` with a `match`, or give a fallback: `marks.iter().max().copied().unwrap_or(0)`, if 0 really is the right answer for no marks.
- **`max` on decimals.** "the trait bound `f64: Ord` is not satisfied": decimals cannot always be put in order. Use a `fold` that keeps the bigger one.
- **One `*` too few in `find`.** `find`, like `filter`, lends a reference to the item:

  ```text
  error[E0308]: mismatched types
   --> src/main.rs:3:49
    |
  3 |     println!("{:?}", marks.iter().find(|m| *m < 50));
    |                                                 ^^ expected `&u32`, found integer
    |
  help: consider dereferencing the borrow
    |
  3 |     println!("{:?}", marks.iter().find(|m| **m < 50));
    |                                            +
  ```
- **One `*` too many in `any` or `all`.** They hand the item itself to the test, so after `.iter()` it is one reference, and the second `*` reaches a plain number:

  ```text
  error[E0614]: type `u32` cannot be dereferenced
   --> src/main.rs:3:41
    |
  3 |     println!("{}", marks.iter().any(|m| **m < 50));
    |                                         ^^^ can't be dereferenced
  ```
- **Expecting `all` to be `false` for no items.** It is `true`. If an empty list should fail your check, test for it first, with `marks.len() == 0`.
````

## Words from this lesson

- **reduce**: boil a list down to one answer, such as a total or a yes or no.
- **`sum`** and **`count`**: add up the items, and count them.
- **`min`** and **`max`**: the smallest and largest item, in `Some`, or `None` for no items.
- **key**: the value a closure picks out of each item to compare by, such as a field.
- **`max_by_key`**: the item whose key is largest; `min_by_key` for the smallest.
- **`any`** and **`all`**: whether at least one item, or every item, passes a test.
- **`find`**: the first item that passes a test, in `Some`, or `None`.
- **short-circuit**: stop as soon as the answer is known, as `any`, `all` and `find` do.
- **`fold`**: carry an answer through the items, from a starting value, with a closure that makes the next answer from the last one and an item.
- **accumulator**: the answer a `fold`, or a loop, carries from item to item.
- **`Ord`**: the ability to put any two values in order, which whole numbers have and decimals do not.
