---
id: slices
title: Slices
summary: A slice is a view of a run of items inside a list, with no copying. Cut one out with a range, write one function that works on arrays, vectors and parts of either, and stay inside the list's bounds.
minutes: 30
objectives:
  - Take a slice of an array or a vector with a range, such as `&steps[5..]`, and read its items and length
  - Write a function that takes `&[T]`, so that it works on arrays, vectors and slices of both
  - Say what a slice costs, when you need `to_vec` instead, and what happens when a range goes past the end
sources:
  - title: The Rust Programming Language, The Slice Type
    url: https://doc.rust-lang.org/book/ch04-03-slices.html
  - title: Primitive type slice
    url: https://doc.rust-lang.org/std/primitive.slice.html
  - title: Primitive type slice, method to_vec
    url: https://doc.rust-lang.org/std/primitive.slice.html#method.to_vec
resources:
  - title: Rust by Example, Arrays and Slices
    url: https://doc.rust-lang.org/rust-by-example/primitives/array.html
    kind: guide
    note: Arrays and the slices borrowed from them side by side, with a function that takes a slice.
  - title: The Rust Programming Language, String Slices
    url: https://doc.rust-lang.org/book/ch04-03-slices.html#string-slices
    kind: book
    note: How the `&str` you already use is the same idea for text.
---

A step-counting app shows your whole week, then only the weekend. A game shows the top three of its leaderboard. A weather report adds up the rain of one season. Each needs part of a list, and copying those items into a new list every time would be slow and use memory for nothing. Rust lets a program look at part of a list where it already is.

## A view into part of a list

A **slice** is a view of a run of neighbouring items inside a list. It does not hold items of its own: it remembers where the run starts and how many items it covers, and reads them from the list. Two slices of the same week:

```text
steps    index:   0      1      2      3      4       5      6
              +------+------+------+------+------+-------+------+
              | 4200 | 6100 | 5300 | 7000 | 3900 | 12000 | 9800 |
              +------+------+------+------+------+-------+------+
              |<----------- weekdays ----------->|<- weekend -->|
                 &steps[0..5]: from index 0, 5 items     &steps[5..7]: from 5, 2 items
```

Making a slice copies nothing, however long the list is: it is a start and a length, two numbers. That is a difference worth knowing when you meet other languages. In Python, for example, `steps[5:7]` makes a new list with copies of the two items; a Rust slice is a window onto the items that are already there. Looking through the window is just as fast as reading the list itself, and a slice of a million items costs no more to make than a slice of two.

## Slicing in Rust

```rust
fn main() {
    // steps walked each day, Monday to Sunday
    let steps = [4200, 6100, 5300, 7000, 3900, 12000, 9800];

    let weekdays = &steps[0..5];
    let weekend = &steps[5..7];

    println!("weekdays: {:?}, {} days", weekdays, weekdays.len());
    println!("weekend: {:?}, {} days", weekend, weekend.len());
    println!("first three: {:?}", &steps[..3]);
    println!("from Thursday on: {:?}", &steps[3..]);
    println!("Monday to Wednesday, with =: {:?}", &steps[0..=2]);
    println!("weekend[0] is Saturday: {}", weekend[0]);
}
```

```console
$ cargo run
   Compiling steps v0.1.0 (/home/learner/lab/lists/steps)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/steps`
weekdays: [4200, 6100, 5300, 7000, 3900], 5 days
weekend: [12000, 9800], 2 days
first three: [4200, 6100, 5300]
from Thursday on: [7000, 3900, 12000, 9800]
Monday to Wednesday, with =: [4200, 6100, 5300]
weekend[0] is Saturday: 12000
```

- `&steps[0..5]` is a slice: `&`, the list, and a range in square brackets. The ranges are the ones from [[repetition]]: `0..5` starts at index 0 and stops before index 5, so it covers indexes 0 to 4, five items.
- `5..7` covers indexes 5 and 6, the weekend. The length of a slice is always the end minus the start.
- `..3` leaves out the start, so it starts at 0. `3..` leaves out the end, so it goes to the end of the list. `..` alone would be the whole list.
- `0..=2`, with `=`, includes its end: indexes 0, 1 and 2.
- A slice has a length and indexes of its own, counted from the start of the slice: `weekend[0]` is Saturday, which is `steps[5]` in the whole list.

The `&` is part of a slice. It lends the items: the slice looks at them inside `steps`, the way the loop over `&shopping` did in the looping lesson. The type of `weekdays` is written `&[i32]`: a reference to a run of `i32`s. Unlike an array's `[i32; 7]`, it has no length in it, because a slice can be any length.

## One function for any list

The best use of a slice is as a parameter. A function that takes `&[u32]` works on a whole array, a whole vector, or any part of either:

```rust
fn total(days: &[u32]) -> u32 {
    let mut sum = 0;
    for d in days {
        sum += d;
    }
    sum
}

fn main() {
    let steps = [4200, 6100, 5300, 7000, 3900, 12000, 9800];
    let last_week = vec![3000, 3500, 4000];

    println!("whole week: {}", total(&steps));
    println!("weekend: {}", total(&steps[5..]));
    println!("last week: {}", total(&last_week));
    println!("last week, first two days: {}", total(&last_week[..2]));
    println!("no days: {}", total(&[]));
}
```

```console
$ cargo run
   Compiling steps v0.1.0 (/home/learner/lab/lists/steps)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/steps`
whole week: 48300
weekend: 21800
last week: 10500
last week, first two days: 6500
no days: 0
```

`total(&steps)` lends the whole array, and Rust turns it into a slice of all seven days; `total(&last_week)` does the same for the vector. `&[]` is an empty slice, and the loop simply runs no turns. Inside `total`, a `for` over the slice works as it did over a list, and each `d` is a reference, which `sum += d` accepts.

Write the parameter as `&Vec<u32>` instead, and the function only accepts a vector:

```rust
fn total(days: &Vec<u32>) -> u32 {
    let mut sum = 0;
    for d in days {
        sum += d;
    }
    sum
}

fn main() {
    let steps = [4200, 6100, 5300, 7000, 3900, 12000, 9800];
    println!("whole week: {}", total(&steps));
}
```

```console
$ cargo run
   Compiling steps v0.1.0 (/home/learner/lab/lists/steps)
error[E0308]: mismatched types
  --> src/main.rs:11:38
   |
11 |     println!("whole week: {}", total(&steps));
   |                                ----- ^^^^^^ expected `&Vec<u32>`, found `&[{integer}; 7]`
   |                                |
   |                                arguments to this function are incorrect
   |
   = note: expected reference `&Vec<u32>`
              found reference `&[{integer}; 7]`
note: function defined here
  --> src/main.rs:1:4
   |
 1 | fn total(days: &Vec<u32>) -> u32 {
   |    ^^^^^ ---------------

For more information about this error, try `rustc --explain E0308`.
error: could not compile `steps` (bin "steps") due to 1 previous error
```

An array is not a vector, so `&steps` does not fit `&Vec<u32>`. Nor does a slice of either. Take `&[T]` (a slice of items of type `T`) whenever a function only reads a list.

## Text slices: the &str you already know

In [[text]] you met `&str`, a piece of text you look at without owning it, and its other name, string slice. It is a slice in exactly this lesson's sense, a view of a run of the bytes of a piece of text:

```rust
fn main() {
    let title = String::from("Programming fundamentals");
    let first_word = &title[0..11];
    println!("{}", first_word);

    let steps = [4200, 6100, 5300, 7000, 3900, 12000, 9800];
    let weekend = &steps[5..];
    let mut my_copy = weekend.to_vec();
    my_copy.push(8000);
    println!("slice: {:?}", weekend);
    println!("copy:  {:?}", my_copy);
}
```

```console
$ cargo run
   Compiling steps v0.1.0 (/home/learner/lab/lists/steps)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/steps`
Programming
slice: [12000, 9800]
copy:  [12000, 9800, 8000]
```

`&title[0..11]` is the first 11 bytes of the text, `Programming`. The range counts bytes, as `len()` does for text, so with letters outside plain English it can cut a character in half; [[text]] showed how to walk text by character instead.

## When you need your own copy: to_vec

A slice is a view, so it cannot grow: there is no `push` on it. When you need a list of your own to change, `to_vec()` copies the slice's items into a new vector, as the second half of the program above does. The copy can grow (`my_copy.push(8000)`), and the slice still shows the original two days. A copy takes time and memory for every item, so copy only when you need to change the items; to read them, a slice is enough.

## Staying inside the list

A range that goes past the end of the list panics, as an index does:

```rust
fn main() {
    let steps = vec![4200, 6100, 5300, 7000, 3900, 12000, 9800];
    let days = 10;
    println!("the first {} days: {:?}", days, &steps[..days]);
}
```

```console
$ cargo run
   Compiling steps v0.1.0 (/home/learner/lab/lists/steps)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/steps`

thread 'main' (66829) panicked at src/main.rs:4:53:
range end index 10 out of range for slice of length 7
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

So does a range whose start comes after its end, `&steps[5..3]`, with `slice index starts at 5 but ends at 3`. The compiler does not catch either, even for an array, so a program that slices with numbers it did not choose itself must check them first: if `days` is bigger than `steps.len()`, use the whole list instead.

While a slice is in use, the list cannot change, for the same reason a loop's list cannot: a `push` might move the items away from under the slice.

```rust
fn main() {
    let mut steps = vec![4200, 6100, 5300, 7000, 3900, 12000, 9800];
    let weekend = &steps[5..];
    steps.push(8000);
    println!("{:?}", weekend);
}
```

```console
$ cargo run
   Compiling steps v0.1.0 (/home/learner/lab/lists/steps)
error[E0502]: cannot borrow `steps` as mutable because it is also borrowed as immutable
 --> src/main.rs:4:5
  |
3 |     let weekend = &steps[5..];
  |                    ----- immutable borrow occurs here
4 |     steps.push(8000);
  |     ^^^^^^^^^^^^^^^^ mutable borrow occurs here
5 |     println!("{:?}", weekend);
  |                      ------- immutable borrow later used here

For more information about this error, try `rustc --explain E0502`.
error: could not compile `steps` (bin "steps") due to 1 previous error
```

The three labels tell the story: the slice is made on line 3, the push on line 4 would change the list, and the slice is used after that, on line 5. Print the slice before the push, and the program builds.

## Check yourself

```rust
fn main() {
    let a = [10, 20, 30, 40, 50];
    let s = &a[1..4];
    println!("{:?} {} {}", s, s[0], s.len());
}
```

```quiz
id: predict-slice
question: What does this program print?
options:
  - text: "`[20, 30, 40] 20 3`"
    correct: true
  - text: "`[20, 30, 40, 50] 20 4`"
    why: "A range stops before its end, so `1..4` covers indexes 1, 2 and 3."
  - text: "`[10, 20, 30, 40] 10 4`"
    why: "The range starts at index 1, which holds 20."
  - text: "`[20, 30, 40] 10 3`"
    why: "A slice counts its indexes from its own start: `s[0]` is 20."
explain: "`&a[1..4]` is three items, 20, 30 and 40, and its index 0 is the 20."
```

```rust
fn count_big(list: &[i32]) -> i32 {
    let mut n = 0;
    for x in list {
        if *x > 25 {
            n += 1;
        }
    }
    n
}

fn main() {
    let a = [10, 20, 30, 40, 50];
    let v = vec![26, 5];
    println!("{} {} {}", count_big(&a), count_big(&a[..3]), count_big(&v));
}
```

```quiz
id: predict-slice-function
question: What does this program print?
options:
  - text: "`3 1 1`"
    correct: true
  - text: "`3 3 1`"
    why: "`&a[..3]` is only the first three items, 10, 20 and 30, and only 30 is above 25."
  - text: "`2 0 1`"
    why: "30, 40 and 50 are all above 25."
  - text: "It does not compile: `count_big` cannot take a vector"
    why: "It takes `&[i32]`, and `&v` becomes a slice of the whole vector."
explain: "The same function counts a whole array, part of it and a whole vector."
```

```rust
fn main() {
    let a = [10, 20, 30, 40, 50];
    println!("{:?}", &a[3..]);
    println!("{:?}", &a[3..6]);
}
```

```quiz
id: predict-slice-past-end
question: What happens when this program runs?
options:
  - text: "It prints `[40, 50]`, then panics: range end index 6 out of range for slice of length 5"
    correct: true
  - text: "It prints `[40, 50]` twice"
    why: "A range is not cut short at the end of the list; one that goes past it panics."
  - text: "It does not compile"
    why: "The compiler does not check ranges, even on an array."
  - text: "It prints `[40, 50, 0]` for the second line"
    why: "Rust never makes up items past the end of a list."
explain: "`3..` stops at the end by itself; `3..6` asks for an index 5 that is not there."
```

```quiz
id: slice-parameter
question: "Why is `fn total(days: &[u32]) -> u32` a better signature than `fn total(days: &Vec<u32>) -> u32`?"
options:
  - text: "The slice version also accepts arrays and parts of lists, and a vector still fits it"
    correct: true
  - text: "The slice version makes a copy, so the function cannot change the list"
    why: "A slice copies nothing; it is a view of the items where they are."
  - text: "`&Vec<u32>` does not compile as a parameter type"
    why: "It compiles, but then only a whole vector can be passed."
explain: "Take `&[T]` when a function only reads a list: arrays, vectors and slices of both all fit."
```

## Practice

```task
id: rainfall-seasons
title: Rain by the season
goal: |
  `~/lab/lists/rainfall` adds up a year of rainfall, and parts of it, with a function `total`, but it does not build. Make `total` take a slice so every call works, then add a fifth line that prints the rain of the second half of the year, July to December, with a slice from index 6 to the end. The program should print `whole year: 723 mm`, `first quarter: 190 mm`, `summer: 128 mm`, `last quarter: 255 mm` and `second half: 397 mm`, with no warnings and no `&Vec` left.
hints:
  - "The errors all say the same: `total` expected `&Vec<u32>`, and got an array or a slice."
  - "Change the parameter's type to `&[u32]`."
  - "July is index 6, and `6..` goes to the end."
folder: /home/learner/lab/lists/rainfall
setup: |
  @include shared/slices.sh
checks:
  - name: The program prints the year, three seasons and the second half
    run: sy-run /home/learner/lab/lists/rainfall
    expect: |-
      whole year: 723 mm
      first quarter: 190 mm
      summer: 128 mm
      last quarter: 255 mm
      second half: 397 mm
  - name: No &Vec is left
    run: grep -c -F '&Vec' /home/learner/lab/lists/rainfall/src/main.rs
    expect: "0"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/lists/rainfall
    expect: no warnings
solution: |
  cd /home/learner/lab/lists/rainfall
  cat > src/main.rs <<'RS'
  // adds up the millimetres of rain in some months
  fn total(months: &[u32]) -> u32 {
      let mut sum = 0;
      for m in months {
          sum += m;
      }
      sum
  }

  fn main() {
      // millimetres of rain each month, January to December
      let rain = [78, 52, 60, 45, 50, 41, 38, 49, 55, 80, 90, 85];

      println!("whole year: {} mm", total(&rain));
      println!("first quarter: {} mm", total(&rain[0..3]));
      println!("summer: {} mm", total(&rain[5..8]));
      println!("last quarter: {} mm", total(&rain[9..]));
      println!("second half: {} mm", total(&rain[6..]));
  }
  RS
  cargo run
```

```task
id: leaderboard-top
title: The top of the leaderboard
goal: |
  `~/lab/lists/leaderboard` is a library. Its function `top(scores, n)` takes a leaderboard's scores, sorted from best to worst, and should give a slice of the best `n`, so `top(&[90, 85, 70, 60], 2)` is `[90, 85]`. A board with fewer than `n` scores should give all of them, and right now it panics instead: `top(&[90, 85], 5)` asks for a range past the end. Make `top` never panic, still returning a slice of `scores` (no copying), with no warnings.
hints:
  - "Compare `n` with `scores.len()` before you slice."
  - "When `n` is too big, the answer is the whole board: `scores` itself is already a slice."
  - "`if n > scores.len() { scores } else { &scores[..n] }`"
folder: /home/learner/lab/lists/leaderboard
setup: |
  @include shared/slices.sh
checks:
  - name: top gives the best n scores, or all of a short board
    run: |
      sy-test /home/learner/lab/lists/leaderboard <<'RS'
      use leaderboard::top;

      #[test]
      fn the_best_few() {
          assert_eq!(top(&[90, 85, 70, 60], 2), &[90, 85]);
          assert_eq!(top(&[90, 85, 70, 60], 4), &[90, 85, 70, 60]);
      }

      #[test]
      fn a_short_board() {
          assert_eq!(top(&[90, 85], 5), &[90, 85]);
          assert!(top(&[], 3).is_empty());
      }

      #[test]
      fn none_asked_for() {
          assert!(top(&[50], 0).is_empty());
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/lists/leaderboard
    expect: no warnings
solution: |
  cd /home/learner/lab/lists/leaderboard
  cat > src/lib.rs <<'RS'
  // The best `n` scores of a leaderboard whose scores are sorted from best to worst.
  // A board with fewer than `n` scores gives all of them.
  pub fn top(scores: &[u32], n: usize) -> &[u32] {
      if n > scores.len() {
          scores
      } else {
          &scores[..n]
      }
  }
  RS
  cargo build
```

````mistakes Common mistakes with slices
- **Leaving out the `&`.** `steps[0..5]` without `&` asks for the items themselves, a run whose length is not known ahead of time, which a variable cannot hold. The help adds the `&`:

  ```text
  error[E0277]: the size for values of type `[{integer}]` cannot be known at compilation time
   --> src/main.rs:3:9
    |
  3 |     let weekdays = steps[0..5];
    |         ^^^^^^^^ doesn't have a size known at compile-time
  ...
  help: consider borrowing here
    |
  3 |     let weekdays = &steps[0..5];
    |                    +
  ```
- **Passing a vector without `&` to a slice parameter.** `total(last_week)` is `E0308: mismatched types`, "expected `&[u32]`, found `Vec<{integer}>`". The help, `consider borrowing here`, adds the `&`: `total(&last_week)`.
- **Taking `&Vec<T>` as a parameter.** It works only for whole vectors: `expected &Vec<u32>, found &[{integer}; 7]` for an array. Take `&[T]`.
- **A range past the end.** `range end index 10 out of range for slice of length 7`. The end of a range may equal the length, never more: check the number first.
- **Changing a list while a slice of it is in use.** `E0502: cannot borrow steps as mutable because it is also borrowed as immutable`. Finish with the slice first, or copy it with `to_vec()`.
````

## Words from this lesson

- **slice**: a view of a run of neighbouring items inside a list, made with `&list[range]`; it copies nothing.
- **`&[T]`**: the type of a slice of items of type `T`, such as `&[i32]`; it has no length in it.
- **`to_vec()`**: copies a slice's items into a new vector of your own.
- **string slice**: the `&str` you met in [[text]], seen as what it is: a slice of the bytes of a piece of text.
