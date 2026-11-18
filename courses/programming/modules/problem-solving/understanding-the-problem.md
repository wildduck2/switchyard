---
id: understanding-the-problem
title: Understanding the problem
summary: "Most wrong programs are right answers to a question nobody asked. Before writing code, say the problem again in your own words, name what goes in and what comes out, with a type for each, and hunt for the questions the problem leaves unsaid, then write your answers down where the code will be."
minutes: 35
objectives:
  - Restate a problem in your own words in a sentence or two
  - Name a problem's inputs and its output, with the type, unit and range of each
  - Find the questions a problem leaves unsaid, decide an answer to each and write it down
  - Turn the inputs and the output into a function's signature
sources:
  - title: How to Design Programs, Preface, Systematic Program Design
    url: https://htdp.org/2026-5-28/Book/part_preface.html
  - title: The Rust Programming Language, Functions
    url: https://doc.rust-lang.org/book/ch03-03-how-functions-work.html
  - title: The standard library, Option
    url: https://doc.rust-lang.org/std/option/index.html
resources:
  - title: How to Solve It (Wikipedia)
    url: https://en.wikipedia.org/wiki/How_to_Solve_It
    kind: article
    note: "A summary of George Pólya's classic book on problem solving, whose first step is this lesson: understand the problem, by asking what is unknown, what is given and what links them."
  - title: Rust by Example, Functions
    url: https://doc.rust-lang.org/rust-by-example/fn.html
    kind: guide
    note: Short runnable functions with parameters and return types, to practise reading signatures.
---

## A question that looks easy

Four friends finish dinner and the bill comes to £100.00. One of them asks you to write a program that splits it. Easy: divide by four, £25.00 each. The next week there are three of them, and the program says £33.33 each, which adds up to £99.99. The waiter wants the missing penny. The week after, someone types 0 for the number of people by mistake, and the program crashes.

The program did exactly what it was told. It was told the wrong thing, because nobody stopped to ask what "split the bill" means when it does not divide evenly, or when there is nobody to split it between. Most programs that give wrong answers are not badly written; they answer a slightly different question from the one that was asked. This module is about the work that comes before and around the code, starting with the first step: understanding the problem.

## Four questions before any code

A **problem statement** is the problem as someone gave it to you, in their words: "split the bill evenly". Before you write a line of code, ask four questions about it, and write the answers down.

1. **Can I say it in my own words?** To **restate** a problem is to say it again, shorter and more exactly, as if explaining it to a friend. If you cannot, you do not understand it yet.
2. **What goes in?** The **inputs** are the information the program is given. For each one: what it is, its type, its unit (pence, minutes, kilograms) and its **range**, the smallest and largest values it can have.
3. **What comes out?** The **output** is what the program must produce. The same again: what it is, its type and its unit.
4. **What does it leave unsaid?** Every problem statement has **gaps**: cases it does not mention, and words that can be read two ways. Find them, and decide an answer for each. A **decision** written down is an answer to a gap, chosen by you or by whoever gave you the problem. An **assumption** is a decision you made without noticing, and assumptions are where wrong programs come from.

The mathematician George Pólya put the same thing as three questions in his book *How to Solve It*: "What is the unknown?", "What are the data?" and "What is the condition?". The unknown is your output, the data are your inputs, and the condition is the rule that links them.

## The bill, question by question

**Restated:** given the total of a bill and the number of people at the table, work out what each person pays, so that everyone pays the same or as near as possible, and the shares add up to the total.

Writing it down already found something: "the shares add up to the total" was never said, but the waiter will insist on it.

**Inputs:**

| Input | What it is | Type | Unit and range |
| --- | --- | --- | --- |
| `total` | the amount on the bill | `u32` | pence, 0 and up |
| `people` | how many people pay | `u32` | people, 0 and up |

Money is counted in whole pence, not in pounds as a decimal, because decimals are not exact in binary, as [[how-computers-store-data]] showed. The project for this lesson's programs is `~/lab/problem-solving/bill`; make it once, then paste each example into its `src/main.rs`:

```sh runnable
mkdir -p ~/lab/problem-solving && cd ~/lab/problem-solving && cargo new bill && cd bill
```

A third of £100 in an `f64` is not something anyone can pay:

```rust
fn main() {
    let total = 100.0;
    let share = total / 3.0;
    println!("each pays {share}");
    println!("together {}", share * 3.0);
    println!("{}", 0.1 + 0.2);
}
```

```console
$ cargo run
   Compiling bill v0.1.0 (/home/learner/lab/problem-solving/bill)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/bill`
each pays 33.333333333333336
together 100
0.30000000000000004
```

Multiplied back by 3 it even looks right, but nobody can hand over £33.333333333333336, and `0.1 + 0.2` shows that the rounding is real. In whole pence, every amount is exact.

The type answered a question too: a `u32` cannot be negative, so "what if the bill is minus £5?" cannot happen, and the code never has to deal with it.

**Output:** what each person pays. One number, or a list? Here the first gap shows.

**What it leaves unsaid:**

- **It does not divide evenly.** 10000 pence between 3 people is 3333.33... pence, and there is no third of a penny. Decision: everyone pays 3333, and the 1 penny left over goes to the first person, so the shares are 3334, 3333 and 3333. In general the first `total % people` people pay one penny more. So the output is not one number but a list of shares, a `Vec<u32>`.
- **There are 0 people.** Dividing by 0 has no answer. Decision: there is no split at all, and the function says so with `None`, as in [[enums-and-options]]. So the output is an `Option<Vec<u32>>`.
- **There are more people than pence.** 2 pence between 3 people: the rule above still works, and gives 1, 1 and 0. Decision: that is fine.
- **A tip.** The statement does not mention one. Decision: no tip; the total is what the bill says.

## Write it down where the code goes

Put the restated problem and the decisions in a comment above the function, so the next person to read it, which is often you a month later, does not have to rediscover them. The inputs become the function's parameters, and the output its return type. Together they are the function's signature, its first line, as in [[functions]]:

```rust
// Splits a bill of `total` pence between `people` people as evenly as possible.
// Everyone pays total / people pence, and the first total % people of them pay
// one penny more, so the shares always add up to the total. No people: None.
fn split_bill(total: u32, people: u32) -> Option<Vec<u32>> {
```

The signature is the restated problem in Rust: two whole numbers that cannot be negative go in, and maybe a list of shares comes out. Anyone who reads only this line knows that the function can say "no split" and that it gives one share per person.

## What the first version did

Here is the program someone writes when they skip the four questions:

```rust
fn split_bill(total: u32, people: u32) -> u32 {
    total / people
}

fn main() {
    println!("{}", split_bill(10000, 4));
    println!("{}", split_bill(10000, 3));
    println!("{}", split_bill(10000, 0));
}
```

```console
$ cargo run
   Compiling bill v0.1.0 (/home/learner/lab/problem-solving/bill)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/bill`
2500
3333

thread 'main' (422272) panicked at src/main.rs:2:5:
attempt to divide by zero
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `10000 / 4` is 2500: right, the one case everybody thinks of.
- `10000 / 3` is 3333: integer division drops the remainder, as in [[expressions-and-operators]], and three shares of 3333 lose a penny.
- `10000 / 0` panics: the program stops with `attempt to divide by zero`, the 0-people gap nobody decided.

## The version that answers the questions

With the decisions made, the code follows from them:

```rust
// Splits a bill of `total` pence between `people` people as evenly as possible.
// Everyone pays total / people pence, and the first total % people of them pay
// one penny more, so the shares always add up to the total. No people: None.
fn split_bill(total: u32, people: u32) -> Option<Vec<u32>> {
    if people == 0 {
        return None;
    }
    let share = total / people;
    let left_over = total % people;
    let mut shares = Vec::new();
    for person in 0..people {
        if person < left_over {
            shares.push(share + 1);
        } else {
            shares.push(share);
        }
    }
    Some(shares)
}

fn main() {
    let tables = [(10000, 4), (10000, 3), (2, 3), (10000, 0)];
    for (total, people) in tables {
        println!("{total} pence, {people} people: {:?}", split_bill(total, people));
    }
}
```

```console
$ cargo run
   Compiling bill v0.1.0 (/home/learner/lab/problem-solving/bill)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/bill`
10000 pence, 4 people: Some([2500, 2500, 2500, 2500])
10000 pence, 3 people: Some([3334, 3333, 3333])
2 pence, 3 people: Some([1, 1, 0])
10000 pence, 0 people: None
```

- `if people == 0 { return None; }` is the 0-people decision, checked first, so the division below never sees a 0.
- `share` is what everyone pays, and `left_over` is the pence that do not divide evenly: 1 for 10000 between 3.
- The loop numbers the people from 0. Person 0 is less than `left_over`, 1, so they pay `share + 1`; the others pay `share`.
- `Some(shares)` wraps the list, because the return type says the answer is an `Option`.
- `main` runs it on the four restaurant tables from the gaps above, each a tuple of a total and a number of people, as in [[structs]]. Every line is now an answer someone decided on purpose.

## Words to watch

Some ordinary words hide a decision at the edge. "Children under 12 pay half" means a 12-year-old pays the full price, and "children 12 and under" means they pay half. Read quickly, the two sound the same:

```rust
fn main() {
    for age in [11, 12, 13] {
        let under_12 = if age < 12 { "child" } else { "adult" };
        let up_to_12 = if age <= 12 { "child" } else { "adult" };
        println!("age {age}: \"under 12\" says {under_12}, \"12 and under\" says {up_to_12}");
    }
}
```

```console
$ cargo run
   Compiling bill v0.1.0 (/home/learner/lab/problem-solving/bill)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/bill`
age 11: "under 12" says child, "12 and under" says child
age 12: "under 12" says adult, "12 and under" says child
age 13: "under 12" says adult, "12 and under" says adult
```

The two readings agree everywhere except at 12, which is the one place a bug would hide. When a statement uses one of these words, turn it into a comparison and check the value at the edge:

| The statement says | In Rust | The value at the edge |
| --- | --- | --- |
| under 12, less than 12 | `age < 12` | 12 is not included |
| 12 and under, up to 12, at most 12 | `age <= 12` | 12 is included |
| over 65, more than 65 | `age > 65` | 65 is not included |
| 18 and over, at least 18 | `age >= 18` | 18 is included |
| between 1 and 20 | ask: `n >= 1 && n <= 20`, or `n > 1 && n < 20`? | both ends are a gap |
| each hour or part of an hour | round up | 61 minutes is 2 hours |

The last row is a calculation, not a comparison. To **round up** is to turn a division with a remainder into the next whole number: 61 minutes is 1 hour and 1 minute, and "each hour or part of an hour" counts that as 2. Integer division does the opposite, and drops the part. The next lesson rounds up in Rust.

````quiz
id: predict-split-ten
question: |
  With the finished `split_bill` above, what does this print?

  ```rust
  fn main() {
      println!("{:?}", split_bill(10, 4));
      println!("{:?}", split_bill(3, 5));
  }
  ```
options:
  - text: "`Some([3, 3, 2, 2])`, then `Some([1, 1, 1, 0, 0])`"
    correct: true
  - text: "`Some([2, 2, 2, 2])`, then `Some([0, 0, 0, 0, 0])`"
    why: "That drops the remainder, which the decision gives out a penny at a time. 10 % 4 is 2, so two people pay one more."
  - text: "`Some([2, 2, 3, 3])`, then `Some([0, 0, 1, 1, 1])`"
    why: "The people numbered below `left_over` pay the extra, and the loop counts from 0, so the extra pennies go first."
  - text: "`Some([3, 3, 2, 2])`, then `None`"
    why: "`None` is only for 0 people. 3 pence between 5 people is 1, 1, 1, 0 and 0."
explain: "10 / 4 is 2 with 2 left over, so the first two pay 3. 3 / 5 is 0 with 3 left over, so the first three pay 1."
````

````quiz
id: predict-lost-penny
question: |
  What does this print?

  ```rust
  fn main() {
      let share = 10000 / 3;
      println!("{} {}", share, share * 3);
  }
  ```
options:
  - text: "`3333 9999`"
    correct: true
  - text: "`3333.33 10000`"
    why: "Both numbers are integers, so `/` is integer division: it drops what is left over."
  - text: "`3334 10002`"
    why: "Integer division never rounds up; it drops the fraction."
  - text: "`3333 10000`"
    why: "`share * 3` multiplies the 3333 that was kept, and 3333 times 3 is 9999. The lost penny stays lost."
explain: "This is the gap the decision fills: integer division loses the remainder, so a careful split gives it out."
````

````quiz
id: predict-free-delivery
question: |
  The shop's rule is "orders over £50 get free delivery; otherwise delivery costs £3.99". What does this print?

  ```rust
  fn delivery(order: u32) -> u32 {
      if order > 5000 { 0 } else { 399 }
  }

  fn main() {
      for order in [4999, 5000, 5001] {
          print!("{} ", delivery(order));
      }
      println!();
  }
  ```
options:
  - text: "`399 399 0`"
    correct: true
  - text: "`399 0 0`"
    why: "That would be `>=`, \"£50 or more\". \"Over £50\" leaves out £50 itself."
  - text: "`0 0 0`"
    why: "The amounts are in pence: 4999 is £49.99, under the line."
  - text: "`399 399 399`"
    why: "5001 pence is £50.01, which is over £50."
explain: "\"Over\" is `>`, and an order of exactly £50 pays for delivery. If the shop meant otherwise, that is a question to ask them."
````

```quiz
id: find-the-gap
question: "A gym says: \"Members who visit more than 10 times a month get a free drink.\" Which question does this statement leave unsaid?"
options:
  - text: "Whether \"a month\" is a calendar month or the last 30 days"
    correct: true
  - text: Whether 11 visits gets a drink
    why: "It says: 11 is more than 10. The statement decides that one."
  - text: Whether 10 visits gets a drink
    why: "\"More than 10\" leaves out 10, so it does not. Words like \"over\" and \"more than\" are decided; check each one, but this one is clear."
  - text: Whether a member with 0 visits gets a drink
    why: "0 is not more than 10, so no."
explain: "A visit on 31 January and one on 1 February are in different calendar months but within 30 days. The statement never says which it means, so the program would have to guess."
```

```quiz
id: output-type
question: "\"Find the reading on the thermometer log that is closest to 20 degrees.\" The log may have no readings yet. Which return type fits?"
options:
  - text: "`Option<f64>`: a reading, or `None` when the log is empty"
    correct: true
  - text: "`f64`, returning 0.0 when the log is empty"
    why: "0.0 is a real temperature. A caller could not tell \"the closest was 0.0 degrees\" from \"there were no readings\"."
  - text: "`bool`"
    why: "The output is a reading, not a yes or no."
explain: "The empty log is a gap, and `Option` puts the decision into the type, so nobody can forget it."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their packages in `~/lab/problem-solving`, if they are not there: `late_fees` and `school_trip`. Both are libraries, as in [[text]]: packages with a `src/lib.rs` and no `main`. The checks call their functions with hidden tests, so the function names and types must stay as they are.

```task
id: late-fees
title: The librarian's rule
goal: |
  `~/lab/problem-solving/late_fees` has the library's rule for late books in a comment, and a `late_fee` that was written from its first half only. Before changing it, answer the gaps on paper: what does a book cost that comes back after 10 days? After exactly 21? After 2 years? What does a person who keeps a book for `u32::MAX` days pay? Then fix `late_fee` so that it follows the whole rule for every `days_out` a `u32` can hold: 0 pence up to 21 days, 25 pence for each day after that, and never more than 500 pence. It must never panic.
hints:
  - "The code builds, so the trouble shows only when it runs. Think about `days_out - 21` when `days_out` is 10: a `u32` cannot go below 0, so that subtraction panics."
  - "Check `days_out <= 21` first and return 0. After that, `days_out - 21` is safe."
  - "Multiplying a huge number of days by 25 overflows. 20 days late already costs 500, so check the days late before you multiply."
folder: /home/learner/lab/problem-solving/late_fees
setup: |
  @include shared/understanding.sh
checks:
  - name: A book back within 21 days costs nothing
    run: |
      sy-test /home/learner/lab/problem-solving/late_fees <<'RS'
      use late_fees::late_fee;
      #[test]
      fn on_time() { for days in [0, 1, 10, 20, 21] { assert_eq!(late_fee(days), 0, "{days} days out"); } }
      RS
    expect: ok
  - name: Each day late costs 25 pence, and no fine is more than 500 pence
    run: |
      sy-test /home/learner/lab/problem-solving/late_fees <<'RS'
      use late_fees::late_fee;
      #[test]
      fn late() { assert_eq!(late_fee(22), 25); assert_eq!(late_fee(25), 100); assert_eq!(late_fee(40), 475); }
      #[test]
      fn capped() { for days in [41, 42, 365, 730] { assert_eq!(late_fee(days), 500, "{days} days out"); } }
      RS
    expect: ok
  - name: The longest loans a u32 can hold cost 500 pence too, with no panic
    run: |
      sy-test /home/learner/lab/problem-solving/late_fees <<'RS'
      use late_fees::late_fee;
      #[test]
      fn huge() { for days in [1_000_000, 200_000_000, u32::MAX] { assert_eq!(late_fee(days), 500, "{days} days out"); } }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/problem-solving/late_fees
  cat > src/lib.rs <<'RS'
  // The library's rule, as the librarian said it: "Books are lent for 21 days.
  // Each day late costs 25 pence, and no fine is ever more than 500 pence."
  //
  // `days_out` counts the days from the day a book was taken to the day it came
  // back, so a book brought back the next day was out for 1 day.
  pub fn late_fee(days_out: u32) -> u32 {
      if days_out <= 21 {
          return 0;
      }
      let days_late = days_out - 21;
      // 20 days late already costs the most a fine can be
      if days_late >= 20 {
          return 500;
      }
      days_late * 25
  }
  RS
  cargo build
```

```task
id: school-trip
title: Coaches for the school trip
goal: |
  `~/lab/problem-solving/school_trip` has the school's problem in a comment and two functions to write. You asked the school about the gaps, and they answered:

  - "Every 10 pupils" means each 10 pupils **or part of 10**: 11 pupils need 2 teachers.
  - Teachers come only for the pupils; nobody else goes. 0 pupils means no trip: no teachers and no coaches.
  - Every pupil and every teacher needs a seat, and a coach that is only partly full still has to be booked.

  Write `teachers_needed(pupils)` and `coaches_needed(pupils)`. Work out a few by hand first: 45 pupils need 5 teachers and fill one coach exactly; 46 pupils do not fit in one.
hints:
  - "To round up a division, divide and then add 1 when there is a remainder: `let mut teachers = pupils / 10; if pupils % 10 > 0 { teachers += 1; }`."
  - "`coaches_needed` can call `teachers_needed`: the people on the trip are the pupils plus their teachers, and the coaches are that number divided by 50, rounded up the same way."
folder: /home/learner/lab/problem-solving/school_trip
setup: |
  @include shared/understanding.sh
checks:
  - name: One teacher for every 10 pupils or part of 10
    run: |
      sy-test /home/learner/lab/problem-solving/school_trip <<'RS'
      use school_trip::teachers_needed;
      #[test]
      fn teachers() { assert_eq!(teachers_needed(0), 0); assert_eq!(teachers_needed(1), 1); assert_eq!(teachers_needed(10), 1); assert_eq!(teachers_needed(11), 2); assert_eq!(teachers_needed(100), 10); }
      RS
    expect: ok
  - name: Enough 50-seat coaches for every pupil and teacher
    run: |
      sy-test /home/learner/lab/problem-solving/school_trip <<'RS'
      use school_trip::coaches_needed;
      #[test]
      fn coaches() { assert_eq!(coaches_needed(0), 0); assert_eq!(coaches_needed(1), 1); assert_eq!(coaches_needed(45), 1); assert_eq!(coaches_needed(46), 2); assert_eq!(coaches_needed(90), 2); assert_eq!(coaches_needed(91), 3); assert_eq!(coaches_needed(100), 3); }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/problem-solving/school_trip
  cat > src/lib.rs <<'RS'
  // The school's problem: "We are taking pupils on a trip by coach. Every 10
  // pupils need a teacher with them. Each coach has 50 seats. How many coaches
  // do we book?"

  // How many teachers go on a trip with `pupils` pupils: one for every 10 pupils
  // or part of 10.
  pub fn teachers_needed(pupils: u32) -> u32 {
      let mut teachers = pupils / 10;
      if pupils % 10 > 0 {
          teachers += 1;
      }
      teachers
  }

  // How many 50-seat coaches a trip with `pupils` pupils needs: every pupil and
  // teacher has a seat, and a coach that is partly full is still booked.
  pub fn coaches_needed(pupils: u32) -> u32 {
      let people = pupils + teachers_needed(pupils);
      let mut coaches = people / 50;
      if people % 50 > 0 {
          coaches += 1;
      }
      coaches
  }
  RS
  cargo build
```

````mistakes
- **Coding the first sentence and stopping.** The librarian's rule had two halves, and `late_fee` was written from the first. Read the whole statement, then restate it, before you start.
- **Leaving a gap to the compiler.** Nobody decided what 0 people means, so the program decided: it panicked with `attempt to divide by zero`. A gap you do not fill becomes whatever the code happens to do.
- **Forgetting that the output type is part of the answer.** Once the decisions say "maybe a list", the function must return `Some(...)`, and returning the bare list does not build:

  ```console
  $ cargo run
     Compiling bill v0.1.0 (/home/learner/lab/problem-solving/bill)
  error[E0308]: mismatched types
    --> src/main.rs:18:5
     |
   4 | fn split_bill(total: u32, people: u32) -> Option<Vec<u32>> {
     |                                           ---------------- expected `Option<Vec<u32>>` because of return type
  ...
  18 |     shares
     |     ^^^^^^ expected `Option<Vec<u32>>`, found `Vec<u32>`
     |
     = note: expected enum `Option<Vec<_>>`
              found struct `Vec<_>`
  help: try wrapping the expression in `Some`
     |
  18 |     Some(shares)
     |     +++++      +

  For more information about this error, try `rustc --explain E0308`.
  error: could not compile `bill` (bin "bill") due to 1 previous error
  ```

- **A type too small for the range.** A `u8` for the number of people looks plenty for a table, until the program is used for a wedding:

  ```console
  $ cargo run
     Compiling bill v0.1.0 (/home/learner/lab/problem-solving/bill)
  error: literal out of range for `u8`
   --> src/main.rs:6:38
    |
  6 |     println!("{}", split_bill(90000, 300));
    |                                      ^^^
    |
    = note: the literal `300` does not fit into the type `u8` whose range is `0..=255`
    = note: `#[deny(overflowing_literals)]` on by default

  error: could not compile `bill` (bin "bill") due to 1 previous error
  ```

  Ask what the largest input could be, and pick a type that holds it.
- **Calling a function with fewer inputs than its signature has.** The signature lists every input; a call that leaves one out does not build, and the help shows where it goes:

  ```console
  $ cargo run
     Compiling bill v0.1.0 (/home/learner/lab/problem-solving/bill)
  error[E0061]: this function takes 2 arguments but 1 argument was supplied
   --> src/main.rs:6:20
    |
  6 |     println!("{}", split_bill(10000));
    |                    ^^^^^^^^^^------- argument #2 of type `u32` is missing
    |
  note: function defined here
   --> src/main.rs:1:4
    |
  1 | fn split_bill(total: u32, people: u32) -> u32 {
    |    ^^^^^^^^^^             -----------
  help: provide the argument
    |
  6 |     println!("{}", split_bill(10000, /* u32 */));
    |                                    +++++++++++

  For more information about this error, try `rustc --explain E0061`.
  error: could not compile `bill` (bin "bill") due to 1 previous error
  ```

- **Money in an `f64`.** `100.0 / 3.0` is `33.333333333333336`, which nobody can pay. Count money in whole pence or cents.
````

## Words from this lesson

- **problem statement**: a problem as someone gave it to you, in their words.
- **restate**: say a problem again in your own words, shorter and more exactly.
- **input**: information a program or function is given; in a function, a parameter.
- **output**: what a program or function must produce; in a function, its return value.
- **range**: the smallest and largest values an input or output can have.
- **gap**: a case or a word that a problem statement leaves unsaid or open to two readings.
- **decision**: an answer to a gap, chosen on purpose and written down.
- **assumption**: a decision made without noticing, and so never checked.
- **round up**: turn a division with a remainder into the next whole number, as "part of an hour" asks.
