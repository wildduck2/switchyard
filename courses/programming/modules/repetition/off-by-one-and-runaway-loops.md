---
id: off-by-one-and-runaway-loops
title: Off-by-one errors and runaway loops
summary: "The two bugs every loop can have: running one turn too many or too few, and never stopping. Count a loop's turns exactly, test its smallest inputs, find the reason a loop runs away, and stop it with Ctrl+C while you look."
minutes: 30
objectives:
  - Count exactly how many turns a range or a `while` loop makes, and spot one that is off by one
  - Check a loop by tracing its smallest inputs and its first and last turns
  - Name the three ways a loop runs away, and find which one a program has
  - Stop a runaway program with Ctrl+C, and read the overflow panic that sometimes stops it first
sources:
  - title: The Rust Programming Language, Repetition with Loops
    url: https://doc.rust-lang.org/book/ch03-05-control-flow.html#repetition-with-loops
  - title: The Rust Programming Language, Integer Overflow
    url: https://doc.rust-lang.org/book/ch03-02-data-types.html#integer-overflow
  - title: Wikipedia, Off-by-one error
    url: https://en.wikipedia.org/wiki/Off-by-one_error
resources:
  - title: Wikipedia, Infinite loop
    url: https://en.wikipedia.org/wiki/Infinite_loop
    kind: article
    note: Loops that never end, on purpose and by accident, with examples from many languages.
  - title: Rust lint unused_comparisons
    url: https://doc.rust-lang.org/rustc/lints/listing/warn-by-default.html#unused-comparisons
    kind: reference
    note: The warning rustc gives for a comparison that is always true, such as an unsigned number being 0 or more.
---

## A puzzle about fences

A fence is 4 metres long, with a post every metre. How many posts does it need? Most people say 4. Count them on a drawing:

```text
  |-----|-----|-----|-----|
  0     1     2     3     4   metres
  ↑     ↑     ↑     ↑     ↑
  5 posts, 4 gaps between them
```

It needs 5: one at each end and one at every metre between. The 4 is the number of **gaps**, not posts. This puzzle is so old that the mistake has a name, the **fencepost error**, and it is the most common bug in loops. Programmers call it an **off-by-one error**: a loop that runs one turn too many, or one too few.

The other bug every loop can have is worse: a loop that never stops at all. This lesson is about finding both.

## Off by one

Here is the fence as a program, with the mistake most people make. In a project `posts` in `~/lab/repetition`:

```rust
fn main() {
    // a fence 4 metres long, with a post every metre
    let length = 4;
    let mut posts = 0;

    for metre in 0..length {
        println!("post at {} m", metre);
        posts += 1;
    }

    println!("{} posts", posts);
}
```

```console runnable
$ cd ~/lab/repetition/posts
$ cargo run
   Compiling posts v0.1.0 (/home/learner/lab/repetition/posts)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/posts`
post at 0 m
post at 1 m
post at 2 m
post at 3 m
4 posts
```

There is no post at 4 m, at the far end of the fence. The program builds, runs and prints something that looks reasonable, which is why off-by-one errors survive: nothing complains. `0..length` stops **before** 4. The fence needs the end included, `0..=length`:

```console
$ cargo run -q
post at 0 m
post at 1 m
post at 2 m
post at 3 m
post at 4 m
5 posts
```

Off-by-one errors come from a few places, and it helps to know them:

- **`..` against `..=`**: whether the end of a range is included.
- **`<` against `<=`**: the same question in a `while` condition.
- **Starting at 0 or at 1**: counting days from 1 but minutes from 0.
- **Things against gaps**: posts against the metres between them, floors against the stairs between them.

### Counting turns exactly

You do not have to guess how many turns a loop makes. For a range, there is a rule:

| loop | numbers it goes through | turns |
| --- | --- | --- |
| `for i in a..b` | `a` up to `b - 1` | `b - a` |
| `for i in a..=b` | `a` up to `b` | `b - a + 1` |
| `while i < n`, `i` from 0, `i += 1` | 0 up to `n - 1` | `n` |
| `while i <= n`, `i` from 0, `i += 1` | 0 up to `n` | `n + 1` |

To be sure, count them with the program itself. In a project `turns`:

```rust
fn main() {
    let mut i = 0;
    let mut turns = 0;
    while i <= 5 {
        turns += 1;
        i += 1;
    }
    println!("while i <= 5, from 0: {} turns", turns);

    let mut turns = 0;
    for _ in 3..7 {
        turns += 1;
    }
    println!("3..7: {} turns", turns);

    let mut turns = 0;
    for _ in 3..=7 {
        turns += 1;
    }
    println!("3..=7: {} turns", turns);
}
```

```console runnable
$ cd ~/lab/repetition/turns
$ cargo run
   Compiling turns v0.1.0 (/home/learner/lab/repetition/turns)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/turns`
while i <= 5, from 0: 6 turns
3..7: 4 turns
3..=7: 5 turns
```

The `let mut turns = 0;` lines after the first one shadow the old `turns`, as in [[variables-and-state]], so each loop counts from 0.

### Testing the edges

The best way to catch an off-by-one error is to try the **edges**: the smallest inputs, and the first and last turn of a loop. Bugs hide there, because the middle turns are usually right.

1. **Try the smallest inputs by hand.** A fence of 0 metres needs 1 post; of 1 metre, 2 posts. Does the loop agree? For `0..length` with `length` 0, the range is empty and you get 0 posts: wrong.
2. **Write down the first turn.** What is the loop variable, and is that the first value you wanted?
3. **Write down the last turn.** Is the end included or not, and should it be?

Thirty seconds with a pencil on the edges finds most of these bugs before you run anything.

## Runaway loops

A loop that goes on and on when you meant it to stop is called a **runaway loop**. Some run until you press Ctrl+C, like the infinite loop in the first lesson; others go on until the program crashes. Every runaway has the same cause: the way out is never reached. That happens in three ways.

### 1. Nothing moves towards the way out

You met this in the `while` lesson: a body that never changes what the condition reads. rustc often notices, with warning: variable does not need to be mutable on the variable the condition reads.

### 2. The loop jumps over its stopping point

The kettle from the first lesson, with `!=` ("is not equal") in place of `>=`, in a project `skip`:

```rust
fn main() {
    let mut temperature = 20;
    let mut minutes = 0;

    while temperature != 100 {
        temperature += 15;
        minutes += 1;
        println!("minute {}: {} degrees", minutes, temperature);
    }

    println!("The water boils after {} minutes.", minutes);
}
```

```console
$ cd ~/lab/repetition/skip
$ cargo run
   Compiling skip v0.1.0 (/home/learner/lab/repetition/skip)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/skip`
minute 1: 35 degrees
minute 2: 50 degrees
minute 3: 65 degrees
minute 4: 80 degrees
minute 5: 95 degrees
minute 6: 110 degrees
minute 7: 125 degrees
minute 8: 140 degrees
minute 9: 155 degrees
minute 10: 170 degrees
...
minute 1949595: 29243945 degrees
^C
```

The temperature goes 95, then 110. It is never exactly 100, so `temperature != 100` is always true, and the loop runs until Ctrl+C. The `...` stands for nearly two million lines left out here. rustc cannot warn about this one: `temperature` does change, but never to 100. When a value moves in steps, stop when it **reaches or passes** the target (`>=`, `<=`, `<` or `>`), never when it is **exactly** equal to it.

### 3. The stopping point cannot exist

A kitchen timer counts down from 3 to 0, with an unsigned type, `u32`, which from [[values-and-types]] holds only 0 and the numbers above it. In a project `timer`:

```rust
fn main() {
    let mut seconds: u32 = 3;

    while seconds >= 0 {
        println!("{}", seconds);
        seconds -= 1;
    }

    println!("Beep!");
}
```

```console runnable
$ cd ~/lab/repetition/timer
$ cargo run
   Compiling timer v0.1.0 (/home/learner/lab/repetition/timer)
warning: comparison is useless due to type limits
 --> src/main.rs:4:11
  |
4 |     while seconds >= 0 {
  |           ^^^^^^^^^^^^
  |
  = note: `#[warn(unused_comparisons)]` on by default

warning: `timer` (bin "timer") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/timer`
3
2
1
0

thread 'main' (195614) panicked at src/main.rs:6:9:
attempt to subtract with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

Read the warning first: "comparison is useless due to type limits". A `u32` is always 0 or more, so `seconds >= 0` is always true, and the loop can never end by its condition. What stopped it is the line after: after printing 0, `seconds -= 1` asks for -1, which a `u32` cannot hold. That is overflow, from [[expressions-and-operators]], and a debug build stops the program with a panic, at `src/main.rs:6`, the line with `-= 1`. `Beep!` is never printed. The fix is to make the stop reachable: count down with a range and `rev`, or check for 0 before you subtract and `break` there.

## Stopping a runaway, and the safety net

When a program seems stuck, press <kbd>Ctrl</kbd>+<kbd>C</kbd> in its terminal. You get your prompt back, and nothing is harmed. Then read the program with this lesson's three causes in mind.

A runaway that does not print can look like a program that hangs and does nothing. Sometimes overflow catches it first. Take the `skip` kettle and delete its `println!` from the loop, so the loop is quiet:

```console
$ cargo run
   Compiling skip v0.1.0 (/home/learner/lab/repetition/skip)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/skip`

thread 'main' (202024) panicked at src/main.rs:6:9:
attempt to add with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

Without the printing to slow it down, the loop added 15 over a hundred million times in about a tenth of a second, until `temperature` was too big for an `i32`. The panic is not the bug; it is a clue. "attempt to add with overflow" on a line inside a loop usually means the loop went on far longer than you meant.

## A checklist for every loop

Before you trust a loop, answer four questions:

1. **What makes it stop?** Point at the condition, or at the `break`.
2. **Does every turn move towards that?** Point at the line that does it.
3. **Can the stop be reached exactly?** No `==` or `!=` on a value that moves in steps; no `>= 0` on an unsigned type.
4. **Are the first and last turns right?** Trace them, and the smallest inputs.

## Predict the output

```rust
fn main() {
    let mut i = 1;
    let mut turns = 0;

    while i < 10 {
        turns += 1;
        i += 2;
    }

    println!("{} {}", turns, i);
}
```

```quiz
id: predict-odd-steps
question: What does the program above print?
options:
  - text: "`5 11`"
    correct: true
    why: "`i` is 1, 3, 5, 7 and 9 on the five turns, then 11, which fails `11 < 10`."
  - text: "`5 9`"
    why: "The last turn adds 2 to 9 before the check fails, so `i` ends at 11."
  - text: "`4 9`"
    why: "9 is still below 10, so there is a fifth turn."
  - text: "`10 10`"
    why: "`i` goes up by 2, so it skips 10 and stops at 11."
explain: "Count with a state table: the condition is true for 1, 3, 5, 7 and 9, so five turns, and `i` ends one step past the last one."
```

```rust
fn main() {
    // a fence 20 metres long, with a post every 5 metres
    let mut posts = 0;

    for metre in (0..=20).step_by(5) {
        println!("post at {} m", metre);
        posts += 1;
    }

    println!("{} posts", posts);
}
```

```quiz
id: predict-posts-every-five
question: What is the last line the program above prints?
options:
  - text: "`5 posts`"
    correct: true
    why: "Posts at 0, 5, 10, 15 and 20 metres: four gaps of 5 metres and five posts."
  - text: "`4 posts`"
    why: "That is the number of gaps. `..=` includes the post at 20 m."
  - text: "`20 posts`"
    why: "`step_by(5)` takes every fifth number, so it is not one post per metre."
  - text: "`21 posts`"
    why: "That would be a post every metre from 0 to 20."
explain: "The fencepost rule: a fence of 4 gaps has 5 posts. Counting the posts and the gaps separately avoids the off-by-one."
```

```quiz
id: which-runs-away
question: "Each loop starts with `n` at 0. Which one never ends?"
options:
  - text: "`while n != 10 { n += 3; }`"
    correct: true
    why: "`n` goes 0, 3, 6, 9, 12 and so on. It is never exactly 10, so `n != 10` stays true."
  - text: "`while n < 10 { n += 3; }`"
    why: "At 12 the condition `12 < 10` is false and the loop ends."
  - text: "`for _ in 0..10 { n += 3; }`"
    why: "A `for` over a range always ends when the range runs out: 10 turns."
  - text: "`while n <= 10 { n += 3; }`"
    why: "At 12 the condition `12 <= 10` is false and the loop ends."
explain: "A value that moves in steps can jump over an exact target. Compare with `<`, `<=`, `>` or `>=` instead of `==` or `!=`."
```

```quiz
id: unsigned-countdown
question: "`let mut seconds: u32 = 3; while seconds >= 0 { println!(\"{}\", seconds); seconds -= 1; }` What happens when it runs?"
options:
  - text: "It prints 3, 2, 1 and 0, then panics with attempt to subtract with overflow"
    correct: true
  - text: "It prints 3, 2, 1 and 0, then the loop ends"
    why: "A `u32` is always 0 or more, so `seconds >= 0` never becomes false."
  - text: "It prints 3, 2, 1, 0, -1, -2 and so on forever"
    why: "A `u32` cannot hold -1, and a debug build stops the program instead of going on."
  - text: "It does not build"
    why: "It builds, with warning: comparison is useless due to type limits."
explain: "The warning says the condition is always true. Overflow stops the program when it tries to go below 0."
```

```quiz
id: count-range-turns
question: "How many times does the body of `for day in 1..31 { ... }` run?"
options:
  - text: "30"
    correct: true
    why: "31 - 1 is 30: the days 1 to 30. For all 31 days of a month, write `1..=31`."
  - text: "31"
    why: "`..` leaves the end out, so day 31 is missing."
  - text: "32"
    why: "That would be `0..=31`."
explain: "`a..b` runs `b - a` times. When a loop over a month's days is one short, look for `..` where `..=` was meant."
```

## Practice

Each task's **Prepare the sandbox for this task** button makes its project in `~/lab/repetition`, if it is not there yet. If a program in them runs away, press Ctrl+C to stop it.

```task
id: fence-posts
title: Posts for a fence
goal: |
  A fence needs a post at its start, one at its end, and one at every metre between. `~/lab/repetition/fence` should print where each post of a 12-metre fence goes, from `post at 0 m` to `post at 12 m`, then `13 posts for 12 metres of fence`. It prints only 11 posts, from `post at 1 m` to `post at 11 m`: its range is off by one at both ends. Fix it. Keep the line `let length = 12;` as it is: a check changes it to try a shorter fence. No warnings.
hints:
  - "Write down the first and last post the fence needs, then the first and last number of `1..length`."
  - "The posts go from metre 0 up to and including metre `length`."
folder: /home/learner/lab/repetition/fence
setup: |
  @include shared/runaway.sh
checks:
  - name: The program places 13 posts from 0 m to 12 m
    run: timeout 10 sy-run /home/learner/lab/repetition/fence | head -n 40
    expect: |-
      post at 0 m
      post at 1 m
      post at 2 m
      post at 3 m
      post at 4 m
      post at 5 m
      post at 6 m
      post at 7 m
      post at 8 m
      post at 9 m
      post at 10 m
      post at 11 m
      post at 12 m
      13 posts for 12 metres of fence
  - name: It places the posts of a 3-metre fence too
    run: |
      rm -rf /tmp/repetition-fence
      cp -r /home/learner/lab/repetition/fence /tmp/repetition-fence
      sed -i 's/let length = 12;/let length = 3;/' /tmp/repetition-fence/src/main.rs
      timeout 10 sy-run /tmp/repetition-fence | head -n 40
    expect: |-
      post at 0 m
      post at 1 m
      post at 2 m
      post at 3 m
      4 posts for 3 metres of fence
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/repetition/fence
    expect: no warnings
solution: |
  cd /home/learner/lab/repetition/fence
  cat > src/main.rs <<'RS'
  fn main() {
      // a fence needs a post at the start, one at the end, and one at every metre between
      let length = 12;
      let mut posts = 0;

      for metre in 0..=length {
          println!("post at {} m", metre);
          posts += 1;
      }

      println!("{} posts for {} metres of fence", posts, length);
  }
  RS
  cargo run
```

```task
id: boiling-runaway
title: A kettle that never boils
goal: |
  `~/lab/repetition/boiling` heats water from 20 degrees, 15 degrees a minute, and should stop at the first minute the water is at 100 degrees or more. It runs away instead: it prints minutes forever (press Ctrl+C to stop it). Fix its check so that it prints `minute 1: 35 degrees` to `minute 6: 110 degrees` and then `The water boils after 6 minutes, at 110 degrees.`, with no warnings.
hints:
  - "Write down the temperatures: 35, 50, 65, 80, 95, 110. Which of them makes `temperature == 100` true?"
  - "Stop when the water reaches or passes 100: `>=`."
folder: /home/learner/lab/repetition/boiling
setup: |
  @include shared/runaway.sh
checks:
  - name: The program stops at the first minute of 100 degrees or more
    run: timeout 10 sy-run /home/learner/lab/repetition/boiling | head -n 40
    expect: |-
      minute 1: 35 degrees
      minute 2: 50 degrees
      minute 3: 65 degrees
      minute 4: 80 degrees
      minute 5: 95 degrees
      minute 6: 110 degrees
      The water boils after 6 minutes, at 110 degrees.
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/repetition/boiling
    expect: no warnings
solution: |
  cd /home/learner/lab/repetition/boiling
  cat > src/main.rs <<'RS'
  fn main() {
      // water at 20 degrees that gets 15 degrees hotter every minute
      let mut temperature = 20;
      let mut minutes = 0;

      loop {
          temperature += 15;
          minutes += 1;
          println!("minute {}: {} degrees", minutes, temperature);
          if temperature >= 100 {
              break;
          }
      }

      println!("The water boils after {} minutes, at {} degrees.", minutes, temperature);
  }
  RS
  cargo run
```

```task
id: microwave-countdown
title: A microwave that beeps
goal: |
  `~/lab/repetition/microwave` should count down from 5 to 0, one number per line, and then print `Beep!`. It prints 5 down to 0 and then panics with attempt to subtract with overflow, and rustc warns that its comparison is useless. Fix it so that it prints `5`, `4`, `3`, `2`, `1` and `0`, then `Beep!`, with no warnings.
hints:
  - "A `u32` is never below 0, so `seconds >= 0` is always true. The loop can only end by crashing."
  - "One fix: `for seconds in (0..=5).rev()`, which needs no `mut` and no subtraction. Another: a `loop` that prints, `break`s when `seconds == 0`, and only then subtracts."
folder: /home/learner/lab/repetition/microwave
setup: |
  @include shared/runaway.sh
checks:
  - name: The program counts down from 5 to 0 and beeps
    run: timeout 10 sy-run /home/learner/lab/repetition/microwave | head -n 40
    expect: |-
      5
      4
      3
      2
      1
      0
      Beep!
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/repetition/microwave
    expect: no warnings
solution: |
  cd /home/learner/lab/repetition/microwave
  cat > src/main.rs <<'RS'
  fn main() {
      for seconds in (0..=5).rev() {
          println!("{}", seconds);
      }

      println!("Beep!");
  }
  RS
  cargo run
```

````mistakes Common mistakes
- **`..` where the end belongs in the loop.** `0..length` leaves out the last post; `1..31` leaves out day 31. The program runs without a word. Trace the last turn.
- **Counting gaps when you wanted things.** 4 metres of fence have 4 gaps and 5 posts. Ask which one the loop is counting.
- **Stopping on an exact value.** `while temperature != 100` or `if temperature == 100 { break; }` never stops if the value jumps over 100. Use `>=`.
- **`>= 0` on an unsigned type.** rustc warns:

  ```text
  warning: comparison is useless due to type limits
   --> src/main.rs:4:11
    |
  4 |     while seconds >= 0 {
    |           ^^^^^^^^^^^^
  ```

  and the program panics with attempt to subtract with overflow when it goes below 0. Count down with `(0..=n).rev()`.
- **Ignoring an overflow panic in a loop.** attempt to add with overflow, or attempt to multiply with overflow, on a line inside a loop usually means the loop ran far longer than you meant. Look for the way out.
- **Thinking a stuck program must be waited for.** It will not finish. Press Ctrl+C, then read the loop.
````

## Words from this lesson

- **off-by-one error**: a loop that runs one turn too many or one too few, often from `..` against `..=` or `<` against `<=`.
- **fencepost error**: the off-by-one error of counting the gaps between things when you meant the things themselves, like fence posts.
- **edges**: a loop's smallest inputs and its first and last turns, where its bugs usually hide.
- **runaway loop**: a loop that goes on when you meant it to stop, because its way out is never reached.
