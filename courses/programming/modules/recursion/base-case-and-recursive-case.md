---
id: base-case-and-recursive-case
title: The base case and the recursive case
summary: "Every recursive function has a base case, which it answers without calling itself, and a recursive case, which calls itself on a smaller input. Write them with three questions, make sure every call gets closer to the base case, and see what happens when a step jumps over it."
minutes: 35
objectives:
  - Name the base case and the recursive case of a recursive function
  - Write a recursive function by answering three questions about it
  - Check that every call gets closer to a base case, and add a second base case when a step can jump over the first
sources:
  - title: Wikipedia, Recursion (computer science), Structure of a recursive function
    url: https://en.wikipedia.org/wiki/Recursion_(computer_science)#Structure_of_a_recursive_function
  - title: The Rust Programming Language, Control Flow
    url: https://doc.rust-lang.org/book/ch03-05-control-flow.html
resources:
  - title: Wikipedia, Euclidean algorithm
    url: https://en.wikipedia.org/wiki/Euclidean_algorithm
    kind: article
    note: The 2,300-year-old recursive method behind this lesson's floor-tile task, with pictures of the tiles.
  - title: Wikipedia, Matryoshka doll
    url: https://en.wikipedia.org/wiki/Matryoshka_doll
    kind: article
    note: The nesting dolls this lesson opens with, the picture many programmers keep in mind for recursion.
---

## Dolls inside dolls

A set of Russian nesting dolls hides a smaller doll inside each doll. To find the smallest, you follow two rules. If
the doll in your hand does not open, it is the smallest: you are done. Otherwise, open it, and do the same with the
doll inside. You never get lost, because every doll you pick up is smaller than the last, and the dolls cannot get
smaller for ever.

## The idea: two cases

Those two rules are the two parts of every recursive function, and they have names:

- The **base case** is an input small or simple enough to answer straight away, without calling the function again:
  the doll that does not open, the pyramid of 0 rows, the countdown at 0.
- The **recursive case** is every other input. It calls the function on a smaller input, and builds its own answer
  from what comes back: open the doll and search inside; a row of tins plus a smaller pyramid.

A recursive function needs both, and one more promise: every recursive call must get closer to a base case. "Smaller"
means closer to the base case: fewer rows, a number with fewer digits, a doll with fewer dolls inside. If each call
gets closer, the chain of calls has to reach a base case and end.

When you write one, answer three questions in order:

1. **What is the simplest input, and what is its answer?** That is the base case.
2. **If I already had the answer for a slightly smaller input, how would I build the answer for this one?** That is
   the recursive case.
3. **Does every call get closer to a base case, from every input the function can get?** If not, add a base case or
   change the step.

Question 2 asks you to trust the smaller call. While you write the recursive case, do not trace the calls in your
head: assume the call on the smaller input returns the right answer, and only ask how to use it. Tracing is for
checking afterwards, as in the last lesson.

## Counting digits

A till prints a receipt in columns, and needs to know how many digits a number has to line it up. Answer the three
questions:

1. A number below 10 has 1 digit. That is the base case.
2. A bigger number has one more digit than the number with its last digit taken off. Whole-number division by 10
   takes off the last digit, as in [[expressions-and-operators]]: 2024 / 10 is 202. So the answer is
   1 + the digits of `n / 10`.
3. Dividing by 10 makes every number of 10 or more smaller, so the calls reach a number below 10.

Make this lesson's project:

```console runnable
$ mkdir -p ~/lab/recursion
$ cd ~/lab/recursion
$ cargo new cases
    Creating binary (application) `cases` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd cases
```

And put the answers into `src/main.rs`:

```rust
fn digits(n: u64) -> u32 {
    if n < 10 {
        1
    } else {
        1 + digits(n / 10)
    }
}

fn main() {
    println!("7 has {} digit", digits(7));
    println!("2024 has {} digits", digits(2024));
    println!("5550123456 has {} digits", digits(5550123456));
}
```

```console runnable
$ cargo run
   Compiling cases v0.1.0 (/home/learner/lab/recursion/cases)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/cases`
7 has 1 digit
2024 has 4 digits
5550123456 has 10 digits
```

The trace of `digits(2024)` shows the input shrinking towards the base case, one digit per call:

```text
digits(2024) = 1 + digits(202)
             = 1 + 1 + digits(20)
             = 1 + 1 + 1 + digits(2)       2 is below 10: the base case
             = 1 + 1 + 1 + 1
             = 4
```

The base case is `n < 10`, not `n == 0`. Both 0 and 7 have one digit, and "below 10" covers every one-digit number
at once.

## Two base cases

At a dance class, the teacher sends couples off the floor two at a time, to see whether anyone is left without a
partner. Answer the three questions:

1. With 0 dancers left, everyone had a partner: `true`. With 1 left, that one has none: `false`. There are two simplest
   inputs, so there are two base cases.
2. With more, send one couple off: the answer is the same as for 2 fewer dancers.
3. Taking 2 away from any number of 2 or more lands on 0 or on 1 in the end, and both are base cases.

Replace `src/main.rs`:

```rust
fn everyone_paired(dancers: u32) -> bool {
    if dancers == 0 {
        true
    } else if dancers == 1 {
        false
    } else {
        everyone_paired(dancers - 2)
    }
}

fn main() {
    println!("6 dancers: {}", everyone_paired(6));
    println!("7 dancers: {}", everyone_paired(7));
    println!("0 dancers: {}", everyone_paired(0));
}
```

```console runnable
$ cargo run
   Compiling cases v0.1.0 (/home/learner/lab/recursion/cases)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/cases`
6 dancers: true
7 dancers: false
0 dancers: true
```

Six dancers go 6, 4, 2, 0, and stop at the base case 0. Seven go 7, 5, 3, 1, and stop at the base case 1. The recursive
case here returns the smaller call's answer as it is, with nothing added: the answer for 7 dancers is the answer for 5.

## A step that jumps over the base case

Why does it need the second base case? Delete the `else if dancers == 1` arm, so that only `dancers == 0` is left:

```rust
fn everyone_paired(dancers: u32) -> bool {
    if dancers == 0 {
        true
    } else {
        everyone_paired(dancers - 2)
    }
}

fn main() {
    println!("6 dancers: {}", everyone_paired(6));
    println!("7 dancers: {}", everyone_paired(7));
}
```

```console runnable
$ cargo run
   Compiling cases v0.1.0 (/home/learner/lab/recursion/cases)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/cases`
6 dancers: true

thread 'main' (728361) panicked at src/main.rs:5:25:
attempt to subtract with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

Six dancers still work: 6, 4, 2, 0. Seven go 7, 5, 3, 1, and 1 is not 0, so the recursive case runs once more and
tries `1 - 2`. A `u32` cannot be below 0, so the program panics, stopping at once with a message, as in
[[expressions-and-operators]]: `attempt to subtract with overflow`, at line 5, column 25, the `dancers - 2`. The step
of 2 jumped over the base case: from 1 it goes past 0 instead of landing on it. The number in brackets after
`thread 'main'` changes from run to run.

That is question 3 failing for odd numbers. There are two ways to fix it, and both answer question 3 again:

- Add a base case for every place the step can land on last. A step of 2 can end on 0 or on 1, so both are base cases.
- Write a base case that catches a range instead of one number, such as `n < 10` in `digits`. The step cannot jump over
  a whole range.

Put the `dancers == 1` arm back before you go on.

## Check yourself

```quiz
id: name-the-cases
question: "In `digits`, which part is the base case?"
options:
  - text: "`if n < 10 { 1 }`"
    correct: true
  - text: "`1 + digits(n / 10)`"
    why: "That arm calls `digits` again, on a smaller number. It is the recursive case."
  - text: "`digits(5550123456)` in `main`"
    why: "That is the first call, from outside. The base case is the input the function answers without calling itself."
explain: "Numbers below 10 are answered at once with 1; every other number is answered by a call on `n / 10`."
```

What does this program print?

```rust
fn digit_sum(n: u32) -> u32 {
    if n < 10 {
        n
    } else {
        n % 10 + digit_sum(n / 10)
    }
}

fn main() {
    println!("{}", digit_sum(4096));
}
```

```quiz
id: predict-digit-sum
question: What does the program above print?
options:
  - text: "`19`"
    correct: true
  - text: "`4`"
    why: "That is the number of digits. This function adds the digits: `n % 10` is the last digit, as in [[expressions-and-operators]]."
  - text: "`15`"
    why: "The base case returns `n` itself, so the first digit, 4, is added too: 6 + 9 + 0 + 4."
explain: "`digit_sum(4096)` = 6 + `digit_sum(409)` = 6 + 9 + `digit_sum(40)` = 6 + 9 + 0 + `digit_sum(4)` = 6 + 9 + 0 + 4 = 19."
```

What does this program print? Money in a savings scheme doubles every year.

```rust
fn grow(amount: u32, years: u32) -> u32 {
    if years == 0 {
        amount
    } else {
        grow(amount * 2, years - 1)
    }
}

fn main() {
    println!("{}", grow(100, 3));
}
```

```quiz
id: predict-grow
question: What does the program above print?
options:
  - text: "`800`"
    correct: true
  - text: "`600`"
    why: "The amount doubles each year, it does not grow by 100: 100, 200, 400, 800."
  - text: "`100`"
    why: "Each call hands on `amount * 2`, so when `years` reaches 0, the amount it returns has been doubled three times."
explain: "The calls are `grow(100, 3)`, `grow(200, 2)`, `grow(400, 1)` and `grow(800, 0)`, the base case, which returns 800."
```

What does this program print?

```rust
fn reaches_ten(n: u32) -> bool {
    if n == 10 {
        true
    } else if n > 10 {
        false
    } else {
        reaches_ten(n + 3)
    }
}

fn main() {
    println!("{} {} {}", reaches_ten(1), reaches_ten(2), reaches_ten(4));
}
```

```quiz
id: predict-reaches-ten
question: What does the program above print?
options:
  - text: "`true false true`"
    correct: true
  - text: "`true true true`"
    why: "From 2, the steps go 5, 8, 11: they jump over 10. The base case `n > 10` catches 11 and answers `false`."
  - text: "It panics for `reaches_ten(2)`"
    why: "The second base case, `n > 10`, is a range, so no step can jump over it. Without it, the calls from 2 would never end."
explain: "1 goes 4, 7, 10; 2 goes 5, 8, 11; 4 goes 7, 10. Here the input grows, and \"closer to a base case\" means closer to 10."
```

```command
id: calls-for-a-year
question: "How many times is `digits` called in all for `digits(2024)`, counting the first call? Type the number."
accept: ["4"]
pattern: '^4$'
placeholder: a number
```

## Practice

**Prepare the sandbox for this task** makes the libraries `egg_boxes` and `tiles` in `~/lab/recursion`, if they are
not there yet.

```task
id: fix-the-egg-boxes
title: Count the egg boxes
goal: |
  A box holds 6 eggs, and a box that is only partly full still counts. `~/lab/recursion/egg_boxes` is a library whose `boxes_needed(eggs)` works for 0, 6 and 12 eggs, but panics with `attempt to subtract with overflow` for 13: the step of 6 jumps over its only base case. Fix the base cases so that `boxes_needed` gives the right count for any number of eggs, while still calling itself and with no loop: 13 eggs need 3 boxes, 1 egg needs 1 box, and 0 eggs need 0 boxes.
hints:
  - "Trace 13 eggs: 13, 7, 1, and then `1 - 6`. Where should the calls have stopped, and with what answer?"
  - "Keep `eggs == 0` answering 0, and add a base case for 1 to 6 eggs, one partly full or full box: `else if eggs <= 6 { 1 }`."
folder: /home/learner/lab/recursion/egg_boxes
setup: |
  @include shared/cases.sh
checks:
  - name: A box that is only partly full counts as a box
    run: |
      sy-test /home/learner/lab/recursion/egg_boxes <<'RS'
      use egg_boxes::boxes_needed;
      #[test]
      fn part_full() {
          assert_eq!(boxes_needed(13), 3);
          assert_eq!(boxes_needed(1), 1);
          assert_eq!(boxes_needed(5), 1);
          assert_eq!(boxes_needed(7), 2);
      }
      RS
    expect: ok
  - name: Every number of eggs from 0 to 200 needs the right number of boxes
    run: |
      sy-test /home/learner/lab/recursion/egg_boxes <<'RS'
      use egg_boxes::boxes_needed;
      #[test]
      fn up_to_200() {
          for eggs in 0..=200 {
              assert_eq!(boxes_needed(eggs), (eggs + 5) / 6, "for {} eggs", eggs);
          }
      }
      RS
    expect: ok
  - name: boxes_needed still calls itself, and there is no loop
    run: |
      @include shared/calls.sh
      selfcalls /home/learner/lab/recursion/egg_boxes/src/lib.rs boxes_needed
      loops /home/learner/lab/recursion/egg_boxes/src/lib.rs
    match: '[1-9][0-9]*\n0'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/recursion/egg_boxes
    expect: no warnings
solution: |
  cd /home/learner/lab/recursion/egg_boxes
  cat > src/lib.rs <<'RS'
  /// How many egg boxes this many eggs need. A box holds 6 eggs, and a box that is only partly full
  /// still counts as a box.
  pub fn boxes_needed(eggs: u32) -> u32 {
      if eggs == 0 {
          0
      } else if eggs <= 6 {
          1
      } else {
          1 + boxes_needed(eggs - 6)
      }
  }
  RS
```

```task
id: largest-square-tile
title: The largest square tile
goal: |
  A floor of 12 by 18 centimetres can be covered exactly, with no tile cut, by square tiles of 1, 2, 3 or 6 centimetres, and 6 is the largest. `~/lab/recursion/tiles` is a library whose `largest_tile(width, length)` should return that largest tile's side for any floor, but its body is `todo!()`. Write it so that it calls itself, with no loop. Answer the three questions with this fact:

  - On a square floor, where `width` equals `length`, the largest tile is the whole floor.
  - On any other floor, cut a square as wide as the shorter side off the longer side. The tile that fits the floor also fits what is left, and the other way round: 12 by 18 needs the same tile as 12 by 6, which needs the same tile as 6 by 6.

  So `largest_tile(12, 18)` is 6, `largest_tile(7, 7)` is 7 and `largest_tile(5, 3)` is 1.
hints:
  - "The base case is `width == length`, and its answer is `width`."
  - "There are two recursive cases: when `width > length`, call `largest_tile(width - length, length)`; otherwise call `largest_tile(width, length - width)`. Each call makes one side smaller, and neither side ever reaches 0."
folder: /home/learner/lab/recursion/tiles
setup: |
  @include shared/cases.sh
checks:
  - name: Square floors and the 12 by 18 floor
    run: |
      sy-test /home/learner/lab/recursion/tiles <<'RS'
      use tiles::largest_tile;
      #[test]
      fn square_and_example() {
          assert_eq!(largest_tile(7, 7), 7);
          assert_eq!(largest_tile(12, 18), 6);
          assert_eq!(largest_tile(18, 12), 6);
      }
      RS
    expect: ok
  - name: Other floors, long and short
    run: |
      sy-test /home/learner/lab/recursion/tiles <<'RS'
      use tiles::largest_tile;
      #[test]
      fn others() {
          assert_eq!(largest_tile(5, 3), 1);
          assert_eq!(largest_tile(400, 300), 100);
          assert_eq!(largest_tile(360, 210), 30);
          assert_eq!(largest_tile(1, 1000), 1);
          assert_eq!(largest_tile(1000, 1), 1);
      }
      RS
    expect: ok
  - name: largest_tile calls itself, and there is no loop
    run: |
      @include shared/calls.sh
      selfcalls /home/learner/lab/recursion/tiles/src/lib.rs largest_tile
      loops /home/learner/lab/recursion/tiles/src/lib.rs
    match: '[1-9][0-9]*\n0'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/recursion/tiles
    expect: no warnings
solution: |
  cd /home/learner/lab/recursion/tiles
  cat > src/lib.rs <<'RS'
  /// The side of the largest square tile that covers a floor of `width` by `length` exactly, with no
  /// tile cut. Both sides are whole numbers of centimetres, at least 1.
  pub fn largest_tile(width: u32, length: u32) -> u32 {
      if width == length {
          width
      } else if width > length {
          largest_tile(width - length, length)
      } else {
          largest_tile(width, length - width)
      }
  }
  RS
```

```mistakes
- **A step that jumps over the base case.** With only `dancers == 0`, seven dancers go 7, 5, 3, 1 and then `1 - 2`,
  which panics with `attempt to subtract with overflow`. Add a base case where the step can land last, or test a range,
  such as `n < 10` or `n <= 6`.
- **A base case that gives the wrong answer.** If `digits` answered 0 for numbers below 10, every answer would be one
  short, because every chain of calls ends in the base case. Check the base case on its own first: what is the answer
  for the simplest input, worked out by hand?
- **Calling itself before checking the base case.** `let rest = digits(n / 10);` as the first line, above the `if`,
  makes the call for every input, even 7, and `digits(0)` calls `digits(0)` again for ever. rustc warns
  `function cannot return without recursing`, and the program stops with `thread 'main' has overflowed its stack`. The
  base case must be checked before the recursive call; the last lesson of this module explains that message.
- **A recursive case that does not get smaller.** `digits(n)` instead of `digits(n / 10)` asks the same question
  again, and never gets closer to the base case. Question 3 catches it before you run anything.
```

## Words from this lesson

- **base case**: an input a recursive function answers straight away, without calling itself.
- **recursive case**: an input a recursive function answers by calling itself on a smaller input and using that answer.
- **smaller**: closer to a base case; it can mean fewer rows, fewer digits or fewer dancers, and even a bigger number
  when the base case is above it.
