---
id: while-loops
title: While a condition holds
summary: "Repeat while a condition is true with `while`, which checks before every turn, and make sure something in the body moves the condition towards false so that the loop ends."
minutes: 25
objectives:
  - Repeat a block of code with `while` and say when the condition is checked
  - Say why a `while` loop can run zero times, and when you need a `loop` that runs at least once
  - Find the line in a loop's body that makes its condition become false
  - Rewrite a `loop` with a `break` at the top as a `while`
sources:
  - title: The Rust Programming Language, Conditional Loops with while
    url: https://doc.rust-lang.org/book/ch03-05-control-flow.html#conditional-loops-with-while
  - title: Rust by Example, while
    url: https://doc.rust-lang.org/rust-by-example/flow_control/while.html
  - title: The Rust Reference, Predicate loops
    url: https://doc.rust-lang.org/reference/expressions/loop-expr.html#predicate-loops
resources:
  - title: Keyword while
    url: https://doc.rust-lang.org/std/keyword.while.html
    kind: reference
    note: The while keyword in the standard library's docs, with examples.
  - title: Error code E0571
    url: https://doc.rust-lang.org/error_codes/E0571.html
    kind: reference
    note: Why a while loop cannot hand out a value with break, and what to use instead.
---

## Keep going while you can

A travel card has 20 on it and every ride costs 3. You can keep riding **while** the card has at least 3 left; the moment it has less, you have to stop. Many repeated jobs sound like that: keep pouring while there is water in the jug, keep calling while the battery has charge. The question is asked **before** each go, and the answer decides whether there is one.

## The idea: check, then do

A **`while` loop** repeats its body while a condition is true. A condition, as in [[decisions]], is a question whose answer is `true` or `false`. Before every turn the loop asks it again:

```text
  ┌──► is the condition true? ── no ──► the line after the loop
  │            │ yes
  │            ▼
  └─── do the body (one turn)
```

If the answer is `true`, the body runs once and the loop goes back to the question. If it is `false`, the loop is over and the program carries on below it. There is no `break` here: the condition is the way out.

## `while` in Rust

In `~/lab/repetition`, make a project `card` with `cargo new card`, and give it this `src/main.rs`:

```rust
fn main() {
    // a travel card with 20 on it, and every ride costs 3
    let mut balance = 20;
    let mut rides = 0;

    while balance >= 3 {
        balance -= 3;
        rides += 1;
        println!("ride {}: {} left on the card", rides, balance);
    }

    println!("{} rides, and {} is left over.", rides, balance);
}
```

```console runnable
$ cd ~/lab/repetition/card
$ cargo run
   Compiling card v0.1.0 (/home/learner/lab/repetition/card)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/card`
ride 1: 17 left on the card
ride 2: 14 left on the card
ride 3: 11 left on the card
ride 4: 8 left on the card
ride 5: 5 left on the card
ride 6: 2 left on the card
6 rides, and 2 is left over.
```

- `while balance >= 3 {` is the keyword `while`, the condition, and the body in braces. The condition must be a `bool`, as an `if` condition must.
- `balance -= 3;` takes the fare off the card. This is the line that matters most: it is the one that moves the condition towards `false`.
- `rides += 1;` counts the ride, and `println!` shows the state after the turn.
- After six rides `balance` is 2. The loop asks `2 >= 3`, gets `false`, and the program goes on to the last `println!`.

The state table, one row per check of the condition:

| check | `balance` | `rides` | `balance >= 3` |
| --- | --- | --- | --- |
| 1 | 20 | 0 | true, ride |
| 2 | 17 | 1 | true, ride |
| 3 | 14 | 2 | true, ride |
| 4 | 11 | 3 | true, ride |
| 5 | 8 | 4 | true, ride |
| 6 | 5 | 5 | true, ride |
| 7 | 2 | 6 | false, stop |

Notice that the condition was checked seven times for six turns. The last check is the one that says no.

### A `while` can run zero times

Change `let mut balance = 20;` to `let mut balance = 2;` and run it again:

```console
$ cargo run
   Compiling card v0.1.0 (/home/learner/lab/repetition/card)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
     Running `target/debug/card`
0 rides, and 2 is left over.
```

The first check, `2 >= 3`, was already `false`, so the body never ran. That is right for a travel card: with 2 on it, you get no rides at all.

### `while` is `loop` with the check at the top

You could write the same program with the last lesson's `loop` and a `break` at the top of the body:

```rust
    loop {
        if balance < 3 {
            break;
        }
        balance -= 3;
        rides += 1;
        println!("ride {}: {} left on the card", rides, balance);
    }
```

It prints exactly the same six rides. Notice that the condition is turned around: `while` says when to **keep going** (`balance >= 3`), and the `if` with the `break` says when to **stop** (`balance < 3`). `while` is shorter and says what it means on its first line, so when the check belongs at the top, use `while`.

## Make sure the condition becomes false

A `while` loop ends only when its condition becomes `false`, and nothing outside the loop can change it while the loop runs. So something **inside the body** has to. Here is the card program with the fare line left out:

```rust
fn main() {
    let mut balance = 20;
    let mut rides = 0;

    while balance >= 3 {
        rides += 1;
        println!("ride {}: {} left on the card", rides, balance);
    }

    println!("{} rides, and {} is left over.", rides, balance);
}
```

In a project `stuck`, it builds with a warning, then runs until you press <kbd>Ctrl</kbd>+<kbd>C</kbd>:

```console
$ cd ~/lab/repetition/stuck
$ cargo run
   Compiling stuck v0.1.0 (/home/learner/lab/repetition/stuck)
warning: variable does not need to be mutable
 --> src/main.rs:2:9
  |
2 |     let mut balance = 20;
  |         ----^^^^^^^
  |         |
  |         help: remove this `mut`
  |
  = note: `#[warn(unused_mut)]` (part of `#[warn(unused)]`) on by default

warning: `stuck` (bin "stuck") generated 1 warning (run `cargo fix --bin "stuck" -p stuck` to apply 1 suggestion)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/stuck`
ride 1: 20 left on the card
ride 2: 20 left on the card
ride 3: 20 left on the card
...
ride 1609837: 20 left on the card
ride 1609838: 20 left on the card
^C
```

The real run got past ride 1,600,000 in one second; the `...` stands for the lines left out here. The warning is the clue. "variable does not need to be mutable" means nothing ever changes `balance`, and `balance` is the only thing the condition looks at. So `balance >= 3` is `true` on the first check and on every check after it.

Before you run any `while` loop, ask two questions:

1. Which variables does the condition read? Here, `balance`.
2. Which line in the body changes one of them, and does it move the condition towards `false`? Here, `balance -= 3` makes `balance` smaller, so `balance >= 3` must become `false` in the end.

If you cannot point at that line, the loop will not end.

## When the body must run at least once

Counting the digits of a number is a classic `while` loop. `rest % 10` is the last digit of `rest`, and `rest / 10` drops it, both from [[expressions-and-operators]]. So you can keep dropping digits while some are left, and count them. Make a project `digits`:

```rust
fn main() {
    let number = 40961;
    let mut rest = number;
    let mut digits = 0;

    while rest > 0 {
        rest = rest / 10;
        digits += 1;
        println!("rest: {}, digits counted: {}", rest, digits);
    }

    println!("digits in {}: {}", number, digits);
}
```

```console runnable
$ cd ~/lab/repetition/digits
$ cargo run
   Compiling digits v0.1.0 (/home/learner/lab/repetition/digits)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/digits`
rest: 4096, digits counted: 1
rest: 409, digits counted: 2
rest: 40, digits counted: 3
rest: 4, digits counted: 4
rest: 0, digits counted: 5
digits in 40961: 5
```

`rest / 10` makes `rest` smaller on every turn, so it reaches 0 and `rest > 0` becomes `false`. Now try the smallest number, 0: change `40961` to `0` and run it.

```console
$ cargo run -q
digits in 0: 0
```

`-q`, quiet, from [[expressions-and-operators]], hides Cargo's own lines. And the answer is wrong: 0 is written with one digit. The condition was `false` before the first turn, so nothing was counted. Every number has at least one digit, so this body must run **at least once**, and that is the job for a `loop` with the check at the bottom:

```rust
    loop {
        rest = rest / 10;
        digits += 1;
        if rest == 0 {
            break;
        }
    }
```

```console
$ cargo run -q
digits in 0: 1
```

With `40961` it still says 5. The rule from the last lesson again: a check at the top (every `while`) can skip the body; a check at the bottom always runs it once. Testing the smallest input, here 0, is how you find out which one you need.

## Predict the output

Trace each program by hand before you answer. A state table with one row per check of the condition makes it easy.

```rust
fn main() {
    let mut n = 100;

    while n > 10 {
        n = n / 3;
    }

    println!("{}", n);
}
```

```quiz
id: predict-divide-by-three
question: What does the program above print?
options:
  - text: "`3`"
    correct: true
    why: "`n` goes 100, 33, 11, 3. Each check before that was true; `3 > 10` is false."
  - text: "`11`"
    why: "`11 > 10` is still true, so there is one more turn: 11 / 3 is 3."
  - text: "`10`"
    why: "Whole-number division by 3 never lands on 10 from 100: it goes 33, 11, 3."
  - text: "It never stops"
    why: "Dividing by 3 makes `n` smaller every turn, so the condition becomes false."
explain: "`100 / 3` is 33, `33 / 3` is 11, `11 / 3` is 3, all whole-number division. At 3 the condition is false and the loop ends."
```

```rust
fn main() {
    let mut cups = 5;

    while cups < 5 {
        println!("pouring cup {}", cups);
        cups += 1;
    }

    println!("cups: {}", cups);
}
```

```quiz
id: predict-zero-turns
question: What does the program above print?
options:
  - text: "`cups: 5` only"
    correct: true
    why: "The first check, `5 < 5`, is false, so the body never runs."
  - text: "`pouring cup 5`, then `cups: 6`"
    why: "That would happen if the check came after the body. `while` checks first."
  - text: "`pouring cup 0` up to `pouring cup 4`, then `cups: 5`"
    why: "`cups` starts at 5, not 0."
explain: "A `while` loop whose condition is false at the start runs zero times."
```

```rust
fn main() {
    let mut step = 1;
    let mut total = 0;

    while step < 20 {
        total += step;
        step *= 2;
    }

    println!("{} {}", step, total);
}
```

```quiz
id: predict-two-variables
question: What does the program above print?
options:
  - text: "`32 31`"
    correct: true
    why: "`total` gets 1, 2, 4, 8 and 16 added, which is 31, and `step` doubles to 32, which ends the loop."
  - text: "`16 15`"
    why: "`16 < 20` is true, so 16 is added and `step` becomes 32 before the loop ends."
  - text: "`32 63`"
    why: "32 is never added: the check `32 < 20` is false, so the body does not run again."
  - text: "`20 31`"
    why: "`step` doubles each turn, so it jumps from 16 to 32 and is never 20."
explain: "Five turns: `step` is 1, 2, 4, 8 and 16 when it is added, then 32 fails the check."
```

```quiz
id: which-line-ends-it
question: "`while balance >= 3 { balance -= 3; rides += 1; }` Which line makes this loop end?"
options:
  - text: "`balance -= 3;`"
    correct: true
  - text: "`rides += 1;`"
    why: "The condition does not read `rides`, so changing it cannot make the condition false."
  - text: "Neither; a `while` loop ends by itself after a while"
    why: "It ends only when its condition is false, and only the body can make it so."
explain: "Find the variables the condition reads, then the line in the body that moves them towards false. Here `balance` shrinks by 3 each turn."
```

```quiz
id: at-least-once
question: "Which loop fits a job whose body must run at least once, like counting the digits of 0?"
options:
  - text: "A `loop` with the `if ... { break; }` at the bottom of the body"
    correct: true
  - text: "A `while` loop"
    why: "A `while` checks first, so it can run zero times. That gave `digits in 0: 0`."
  - text: "A `loop` with the `if ... { break; }` at the top of the body"
    why: "That works exactly like a `while`, and can also run zero times."
explain: "The check at the bottom runs after the work, so the work always happens once."
```

## Practice

Each task's **Prepare the sandbox for this task** button makes its project in `~/lab/repetition`, if it is not there yet.

```task
id: digit-sum
title: Add up the digits
goal: |
  `~/lab/repetition/digit_sum` should add up the digits of 2026, which is 2 + 0 + 2 + 6, and print `The digits of 2026 add up to 10.` Its `while` loop has an empty body, so the loop never ends (press Ctrl+C if you run it). Fill in the body so that each turn adds the last digit of `rest` to `sum` and then takes that digit off `rest`. Keep the line `let number = 2026;` as it is: a check changes the number to try your loop on others. No warnings.
hints:
  - "`rest % 10` is the last digit of `rest`; `sum += rest % 10;` adds it to the sum."
  - "`rest = rest / 10;` takes the last digit off, and it is the line that makes `rest > 0` become false."
folder: /home/learner/lab/repetition/digit_sum
setup: |
  @include shared/while.sh
checks:
  - name: The program prints the sum of the digits of 2026
    run: timeout 10 sy-run /home/learner/lab/repetition/digit_sum | head -n 20
    expect: The digits of 2026 add up to 10.
  - name: It adds up the digits of 98765 and of 7 too
    run: |
      for n in 98765 7; do
        rm -rf /tmp/repetition-digit-sum
        cp -r /home/learner/lab/repetition/digit_sum /tmp/repetition-digit-sum
        sed -i "s/let number = 2026;/let number = $n;/" /tmp/repetition-digit-sum/src/main.rs
        timeout 10 sy-run /tmp/repetition-digit-sum | head -n 20
      done
    expect: |-
      The digits of 98765 add up to 35.
      The digits of 7 add up to 7.
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/repetition/digit_sum
    expect: no warnings
solution: |
  cd /home/learner/lab/repetition/digit_sum
  cat > src/main.rs <<'RS'
  fn main() {
      let number = 2026;
      let mut rest = number;
      let mut sum = 0;

      while rest > 0 {
          sum += rest % 10;
          rest = rest / 10;
      }

      println!("The digits of {} add up to {}.", number, sum);
  }
  RS
  cargo run
```

```task
id: battery-while
title: Rewrite a loop as a while
goal: |
  `~/lab/repetition/battery` counts the video calls a phone can make, at 18% of its battery each, while at least 25% is left. It works, but it is written as a `loop` with an `if` and a `break` at the top. Rewrite it as a `while` loop, with no `loop` and no `break` left in the file, so that it prints exactly what it prints now: `call 1: 82% left` to `call 5: 10% left`, then `5 calls, and the battery is at 10%.`, with no warnings.
hints:
  - "The `if` says when to stop, `battery < 25`. A `while` says when to keep going, which is the opposite."
  - "The body of the `while` is the three lines that come after the `if` in the loop now."
folder: /home/learner/lab/repetition/battery
setup: |
  @include shared/while.sh
checks:
  - name: The program prints the five calls and what is left
    run: timeout 10 sy-run /home/learner/lab/repetition/battery | head -n 20
    expect: |-
      call 1: 82% left
      call 2: 64% left
      call 3: 46% left
      call 4: 28% left
      call 5: 10% left
      5 calls, and the battery is at 10%.
  - name: src/main.rs has a while, and no loop or break
    run: |
      grep -c -w while /home/learner/lab/repetition/battery/src/main.rs
      grep -c -w -E 'loop|break' /home/learner/lab/repetition/battery/src/main.rs
    expect: |-
      1
      0
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/repetition/battery
    expect: no warnings
solution: |
  cd /home/learner/lab/repetition/battery
  cat > src/main.rs <<'RS'
  fn main() {
      // a phone at 100% battery, and every video call uses 18% of it
      let mut battery = 100;
      let mut calls = 0;

      while battery >= 25 {
          battery -= 18;
          calls += 1;
          println!("call {}: {}% left", calls, battery);
      }

      println!("{} calls, and the battery is at {}%.", calls, battery);
  }
  RS
  cargo run
```

````mistakes Common mistakes
- **A condition that is not true or false.** `while balance {` is an error, because a number is not a `bool`:

  ```text
  error[E0308]: mismatched types
   --> src/main.rs:4:11
    |
  4 |     while balance {
    |           ^^^^^^^ expected `bool`, found integer
  ```

  Say what you mean with a comparison: `while balance > 0`.
- **`=` where you meant `==`.** `while balance = 0 {` gives the same error, E0308, with expected `bool`, found `()`, and a help line: "you might have meant to compare for equality". One `=` gives a variable a value; two compare.
- **Nothing in the body changes the condition.** The loop runs until you press Ctrl+C. Look for warning: variable does not need to be mutable on a variable the condition reads: it means the loop never changes it.
- **`break` with a value in a `while`.** Only `loop` can hand out a value. `let total = while ... { ... break rides; };` gives error[E0571]: `break` with value from a `while` loop. A `while` can also end because its condition became false, and then there would be no value to hand out. Use `loop` when you need one.
- **Forgetting the smallest input.** A `while` whose condition is false at the start runs zero times. Try 0, or an empty card, by hand before you trust the loop.
````

## Words from this lesson

- **`while` loop**: a loop that checks a condition before every turn, runs the body while it is true, and ends when it is false.
- **zero turns**: what a `while` loop does when its condition is false the first time it is checked: it skips its body completely.
- **at least once**: a body that must always run one time goes in a `loop` with its `break` at the bottom.
