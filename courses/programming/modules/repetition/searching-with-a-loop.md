---
id: searching-with-a-loop
title: Searching with a loop
summary: "Use a loop to look for something: stop at the first match with `break`, remember what you found and whether you found anything, skip what does not count with `continue`, keep the best so far, and leave two loops at once with a label."
minutes: 35
objectives:
  - Stop a loop at the first match with `break` and remember the match in a variable made before the loop
  - Use a true-or-false flag to say after the loop whether anything was found
  - Skip the rest of one turn with `continue`
  - Keep the best value so far, and leave nested loops at once with a labelled `break`
sources:
  - title: The Rust Programming Language, Loop Labels to Disambiguate Between Multiple Loops
    url: https://doc.rust-lang.org/book/ch03-05-control-flow.html#loop-labels-to-disambiguate-between-multiple-loops
  - title: Rust by Example, Nesting and labels
    url: https://doc.rust-lang.org/rust-by-example/flow_control/loop/nested.html
  - title: Keyword continue
    url: https://doc.rust-lang.org/std/keyword.continue.html
resources:
  - title: The Rust Reference, Loop labels
    url: https://doc.rust-lang.org/reference/expressions/loop-expr.html#loop-labels
    kind: reference
    note: The exact rules for labels on loops, and for break and continue with a label.
  - title: CS50x, Week 3 notes
    url: https://cs50.harvard.edu/x/notes/3/
    kind: guide
    note: Searching one item at a time, called linear search, explained for beginners; this course comes back to it in its searching module.
---

## Looking for something

You want to know whether there was any frost this week, so you can cover the plants. You want the first time today that your bus and your train leave at the same minute. You want the sunniest month of the year. Each of these is a **search**: a loop that looks at things one at a time, checks each, and keeps what it finds.

A search answers one of three questions, and each has a pattern:

| question | pattern |
| --- | --- |
| Is there one at all? | a **flag**, a `bool` set to `true` when one turns up |
| Which is the first one? | remember it, then `break` |
| Which is the best one? | keep the best so far, and compare every turn |

## The first match: remember it and `break`

A bus leaves every 12 minutes and a train every 20, both at 8:00. When do they next leave at the same minute? Go through the minutes after 8:00 one at a time, and stop at the first one that both timetables share: a minute that divides by 12 and by 20. In a project `meet` in `~/lab/repetition`:

```rust
fn main() {
    // a bus leaves every 12 minutes and a train every 20, both at 8:00;
    // when do they next leave at the same minute?
    let mut found = false;
    let mut minutes_after = 0;

    for minute in 1..=120 {
        if minute % 12 == 0 && minute % 20 == 0 {
            found = true;
            minutes_after = minute;
            break;
        }
    }

    if found {
        println!("They leave together again {} minutes after 8:00.", minutes_after);
    } else {
        println!("They do not leave together again within two hours.");
    }
}
```

```console runnable
$ cd ~/lab/repetition/meet
$ cargo run
   Compiling meet v0.1.0 (/home/learner/lab/repetition/meet)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/meet`
They leave together again 60 minutes after 8:00.
```

- `let mut found = false;` is the **flag**: a `bool` that starts `false`, meaning "nothing found yet", and becomes `true` when something is.
- `let mut minutes_after = 0;` will hold what was found. Both are made **before** the loop, for the reason you saw in the last lesson: a variable made inside the loop is gone after it.
- The `if` is the test. On the first minute that passes it, the program sets the flag, remembers the minute, and `break`s. There is no point looking further: the first match is the answer.
- After the loop, the flag says which message is true. `minutes_after` only means something when `found` is `true`; its starting 0 is only a placeholder.

Why the flag? Because a search can come up empty. Change the train to every 25 minutes (`minute % 25 == 0`) and run it again:

```console
$ cargo run -q
They do not leave together again within two hours.
```

Their next shared minute would be 300, past the 120 minutes the range searched, so the `if` was never true, `found` stayed `false`, and the `else` ran. Without the flag, the program would have printed `They leave together again 0 minutes after 8:00.`, which is wrong. In [[enums-and-options]] you will meet Rust's own way of saying "a value, or nothing found", which does the flag's job.

### Is there one at all?

Sometimes you only need yes or no, and the flag alone is the answer. Did any day this week have frost? In a project `frost_any`, with the week from the last lesson:

```rust
fn main() {
    let mut frost = false;

    for day in 1..=7 {
        let low = match day {
            1 => 3,
            2 => -2,
            3 => -5,
            4 => 1,
            5 => -1,
            6 => 4,
            _ => 7,
        };
        println!("checking day {}: {}", day, low);

        if low < 0 {
            frost = true;
            break;
        }
    }

    if frost {
        println!("There was frost this week: cover the plants.");
    } else {
        println!("No frost this week.");
    }
}
```

```console runnable
$ cd ~/lab/repetition/frost_any
$ cargo run
   Compiling frost_any v0.1.0 (/home/learner/lab/repetition/frost_any)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/frost_any`
checking day 1: 3
checking day 2: -2
There was frost this week: cover the plants.
```

The `println!` inside the loop shows how much work the `break` saved: once day 2 had frost, the answer was known, and days 3 to 7 were never looked at.

## Skipping a turn with `continue`

**`continue`** ends the current turn early and goes straight to the next one. Where `break` leaves the loop, `continue` stays in it and only skips the rest of this turn's body. It is the way to say "this one does not count". The working days in the first two weeks of a month that starts on a Monday, in a project `workdays`:

```rust
fn main() {
    // the first two weeks of a month that starts on a Monday
    for day in 1..=14 {
        if day % 7 == 6 || day % 7 == 0 {
            continue;
        }
        print!("{} ", day);
    }
    println!();
}
```

```console runnable
$ cd ~/lab/repetition/workdays
$ cargo run
   Compiling workdays v0.1.0 (/home/learner/lab/repetition/workdays)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/workdays`
1 2 3 4 5 8 9 10 11 12
```

Day 1 is a Monday, so days 6 and 13 are Saturdays and days 7 and 14 are Sundays. `day % 7` is 6 on a Saturday and 0 on a Sunday. On those days `continue` runs and the `print!` below it is skipped; the loop moves on to the next day. `continue` has to come **before** the work it skips: lines above it have already run.

```text
  break      ──► leave the loop now; go to the line after it
  continue   ──► skip the rest of this turn; start the next one
```

## The best so far

To find the sunniest month, you cannot stop early: the sunniest one could be December. Instead you keep two variables, the best value seen so far and where it was, and compare every month against them. In a project `sunny`:

```rust
fn main() {
    // hours of sunshine in each month of one year
    let mut sunniest_month = 1;
    let mut most_hours = 0;

    for month in 1..=12 {
        let hours = match month {
            1 => 62,
            2 => 78,
            3 => 115,
            4 => 168,
            5 => 199,
            6 => 204,
            7 => 212,
            8 => 205,
            9 => 149,
            10 => 109,
            11 => 67,
            _ => 52,
        };

        if hours > most_hours {
            most_hours = hours;
            sunniest_month = month;
            println!("month {}: {} hours, the sunniest so far", month, hours);
        }
    }

    println!("The sunniest month is month {}, with {} hours.", sunniest_month, most_hours);
}
```

```console runnable
$ cd ~/lab/repetition/sunny
$ cargo run
   Compiling sunny v0.1.0 (/home/learner/lab/repetition/sunny)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/sunny`
month 1: 62 hours, the sunniest so far
month 2: 78 hours, the sunniest so far
month 3: 115 hours, the sunniest so far
month 4: 168 hours, the sunniest so far
month 5: 199 hours, the sunniest so far
month 6: 204 hours, the sunniest so far
month 7: 212 hours, the sunniest so far
The sunniest month is month 7, with 212 hours.
```

- Each month, `hours > most_hours` asks "is this better than the best so far?". When it is, **both** variables are updated together: the new best value and the month it belongs to.
- From August on, no month beats 212, so nothing is printed for them, but every one was still checked.
- The starting best, 0, works because no month has fewer than 0 hours of sun, so month 1 always replaces it. Choosing the starting value is the part people get wrong; see the mistakes below.

## Searching in two loops at once

A garden bed has whole-metre sides, an area of 48 square metres, and 28 metres of fence around it. How long are its sides? Try every width with every length, which takes one loop inside another. A plain `break` would leave only the inner loop, and the outer one would carry on searching. To leave both, give the outer loop a **label**: a name that starts with a single quote, written before the loop with a colon, like `'search:`. Then `break 'search;` leaves the loop with that name. In a project `garden`:

```rust
fn main() {
    // a garden bed with whole-metre sides, an area of 48 square metres,
    // and 28 metres of fence around it: how long are its sides?
    let mut found = false;
    let mut width = 0;
    let mut length = 0;

    'search: for w in 1..=48 {
        for l in w..=48 {
            if w * l == 48 && 2 * (w + l) == 28 {
                found = true;
                width = w;
                length = l;
                break 'search;
            }
        }
    }

    if found {
        println!("The bed is {} m by {} m.", width, length);
    } else {
        println!("No bed has those measurements.");
    }
}
```

```console runnable
$ cd ~/lab/repetition/garden
$ cargo run
   Compiling garden v0.1.0 (/home/learner/lab/repetition/garden)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/garden`
The bed is 6 m by 8 m.
```

The inner loop starts at `w`, not at 1, so that 6 by 8 and 8 by 6 are not both tried. To see what the label saves, count the tries. With a plain `break`, the program found the bed after 233 tries and then went on to 1136 tries in all; with `break 'search`, it stopped at 233.

## Predict the output

```rust
fn main() {
    for n in 1..=10 {
        if n % 3 == 0 {
            continue;
        }
        print!("{} ", n);
    }
    println!();
}
```

```quiz
id: predict-continue
question: What does the program above print?
options:
  - text: "`1 2 4 5 7 8 10`"
    correct: true
    why: "3, 6 and 9 divide by 3, so `continue` skips their `print!`."
  - text: "`1 2`"
    why: "That is what `break` would do. `continue` only skips one turn and carries on."
  - text: "`3 6 9`"
    why: "The `print!` runs for the numbers the `if` does not catch."
  - text: "`1 2 3 4 5 6 7 8 9 10`"
    why: "`continue` comes before the `print!`, so the skipped numbers are never printed."
explain: "`continue` ends this turn early, and the loop goes on with the next number."
```

```rust
fn main() {
    let mut first = 0;

    for n in 1..=50 {
        if n * n > 200 {
            first = n;
            break;
        }
    }

    println!("{}", first);
}
```

```quiz
id: predict-first-match
question: What does the program above print?
options:
  - text: "`15`"
    correct: true
    why: "14 x 14 is 196, not over 200; 15 x 15 is 225, the first that is."
  - text: "`14`"
    why: "196 is not more than 200, so 14 does not match."
  - text: "`50`"
    why: "`break` stops at the first match, so later numbers are never looked at."
  - text: "`225`"
    why: "It remembers `n`, not `n * n`."
explain: "The loop remembers the first number that passes the test and leaves at once."
```

```rust
fn main() {
    let mut last = 0;

    for n in 1..=30 {
        if n % 7 == 0 {
            last = n;
        }
    }

    println!("{}", last);
}
```

```quiz
id: predict-no-break
question: What does the program above print?
options:
  - text: "`28`"
    correct: true
    why: "With no `break`, every match replaces the one before: 7, 14, 21, then 28."
  - text: "`7`"
    why: "That needs a `break` after `last = n;`, to stop at the first match."
  - text: "`30`"
    why: "30 does not divide by 7, so it is never stored."
  - text: "`0`"
    why: "7 divides by 7, so `last` changes on the seventh turn."
explain: "A search without `break` ends up holding the last match, not the first."
```

```rust
fn main() {
    let mut tries = 0;

    for _ in 1..=3 {
        for b in 1..=3 {
            tries += 1;
            if b == 2 {
                break;
            }
        }
    }

    println!("{}", tries);
}
```

```quiz
id: predict-inner-break
question: What does the program above print?
options:
  - text: "`6`"
    correct: true
    why: "The `break` leaves only the inner loop, after 2 tries. The outer loop runs 3 times: 3 x 2 is 6."
  - text: "`2`"
    why: "That would need `break` to leave both loops, which takes a label on the outer one."
  - text: "`9`"
    why: "The inner loop never reaches its third turn: it breaks at `b == 2`."
  - text: "`3`"
    why: "`tries += 1` comes before the check, so the turn with `b == 2` counts too."
explain: "A plain `break` leaves the innermost loop it is in. The outer loop goes on to its next turn."
```

```quiz
id: why-flag
question: "A search loop remembers what it found in `minutes_after`, which starts at 0. Why does it also need `found`?"
options:
  - text: "So that after the loop it can tell \"found at 0\" apart from \"never found\""
    correct: true
  - text: "Because `break` only works when a `bool` is set"
    why: "`break` works anywhere in a loop. The flag is for the code after the loop."
  - text: "Because Rust does not allow a number to start at 0"
    why: "It allows that; the trouble is that 0 is then not a real answer."
explain: "Without the flag, a search that found nothing would report its placeholder, 0, as if it were the answer."
```

## Practice

Each task's **Prepare the sandbox for this task** button makes its project in `~/lab/repetition`, if it is not there yet.

```task
id: prime-search
title: Is it prime?
goal: |
  A **prime** number is a whole number above 1 that no number divides except 1 and itself: 7 is prime, 221 is not. `~/lab/repetition/prime` tries every number `d` from 2 to `number - 1`, but its loop body is only a `TODO`, so it always says `221 is prime.` Fill in the body: when `d` divides `number`, set `found`, remember `d` in `divisor`, and stop looking. The program should then print `221 is not prime: 13 divides it.` Keep the line `let number = 221;` as it is: a check changes it to try other numbers. No warnings.
hints:
  - "`d` divides `number` when `number % d == 0`."
  - "Stop at the first divisor with `break`. Without it, `divisor` ends up holding the last one, 17."
folder: /home/learner/lab/repetition/prime
setup: |
  @include shared/search.sh
checks:
  - name: The program finds the first divisor of 221
    run: timeout 10 sy-run /home/learner/lab/repetition/prime | head -n 20
    expect: "221 is not prime: 13 divides it."
  - name: It finds the first divisor of 91, and says 97 is prime
    run: |
      for n in 91 97; do
        rm -rf /tmp/repetition-prime
        cp -r /home/learner/lab/repetition/prime /tmp/repetition-prime
        sed -i "s/let number = 221;/let number = $n;/" /tmp/repetition-prime/src/main.rs
        timeout 10 sy-run /tmp/repetition-prime | head -n 20
      done
    expect: |-
      91 is not prime: 7 divides it.
      97 is prime.
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/repetition/prime
    expect: no warnings
solution: |
  cd /home/learner/lab/repetition/prime
  cat > src/main.rs <<'RS'
  fn main() {
      let number = 221;
      let mut found = false;
      let mut divisor = 0;

      for d in 2..number {
          if number % d == 0 {
              found = true;
              divisor = d;
              break;
          }
      }

      if found {
          println!("{} is not prime: {} divides it.", number, divisor);
      } else {
          println!("{} is prime.", number);
      }
  }
  RS
  cargo run
```

```task
id: lift-buttons
title: A lift with no floor 13
goal: |
  `~/lab/repetition/lift` prints the buttons of a hotel's lift, floors 1 to 15 on one line. The hotel has no floor 13. Use `continue` to skip it, so that the program prints `1 2 3 4 5 6 7 8 9 10 11 12 14 15`, with no warnings.
hints:
  - "Put an `if` that checks for floor 13 at the top of the loop's body, before the `print!`."
  - "Inside the `if`, `continue;` skips the `print!` for that floor only."
folder: /home/learner/lab/repetition/lift
setup: |
  @include shared/search.sh
checks:
  - name: The program prints every floor except 13
    run: timeout 10 sy-run /home/learner/lab/repetition/lift | head -n 20
    expect: 1 2 3 4 5 6 7 8 9 10 11 12 14 15
  - name: src/main.rs uses continue
    run: grep -c -w continue /home/learner/lab/repetition/lift/src/main.rs
    match: '[1-9][0-9]*'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/repetition/lift
    expect: no warnings
solution: |
  cd /home/learner/lab/repetition/lift
  cat > src/main.rs <<'RS'
  fn main() {
      // the buttons in a hotel's lift, which has no floor 13
      for floor in 1..=15 {
          if floor == 13 {
              continue;
          }
          print!("{} ", floor);
      }
      println!();
  }
  RS
  cargo run
```

```task
id: wettest-month
title: Remember the wettest month
goal: |
  `~/lab/repetition/wettest` goes through a year's rainfall, month by month, and keeps the most rain so far. It finds the right amount, 102 mm, but it forgets which month that was and prints `The wettest month is month 0, with 102 mm.` Make it remember the month too, so that it prints `The wettest month is month 11, with 102 mm.`, with no warnings.
hints:
  - "rustc's warning says `wettest_month` never changes. Where should it?"
  - "When a month beats the best so far, update both variables together, as the sunniest-month program did."
folder: /home/learner/lab/repetition/wettest
setup: |
  @include shared/search.sh
checks:
  - name: The program names the wettest month and its rain
    run: timeout 10 sy-run /home/learner/lab/repetition/wettest | head -n 20
    expect: The wettest month is month 11, with 102 mm.
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/repetition/wettest
    expect: no warnings
solution: |
  cd /home/learner/lab/repetition/wettest
  cat > src/main.rs <<'RS'
  fn main() {
      // rain in millimetres in each month of one year
      let mut wettest_month = 0;
      let mut most_rain = 0;

      for month in 1..=12 {
          let rain = match month {
              1 => 79,
              2 => 61,
              3 => 58,
              4 => 52,
              5 => 55,
              6 => 60,
              7 => 48,
              8 => 66,
              9 => 63,
              10 => 94,
              11 => 102,
              _ => 88,
          };

          if rain > most_rain {
              most_rain = rain;
              wettest_month = month;
          }
      }

      println!("The wettest month is month {}, with {} mm.", wettest_month, most_rain);
  }
  RS
  cargo run
```

````mistakes Common mistakes
- **Forgetting the `break`.** The search goes on past the first match and ends up holding the last one. Without its `break`, the bus and train program printed `They leave together again 120 minutes after 8:00.`, the second shared minute, not the first.
- **A starting "best" that is already better than everything.** Looking for the coldest night of a warm week, with `let mut coldest = 0;`, no night is below 0, so nothing ever replaces it, and the program printed `The coldest night was day 0, at 0 degrees.` Start from a value every real one beats, or from the first real value.
- **`continue` after the work.** With the `print!` above the `if` and its `continue`, every day is printed anyway: `1 2 3 4 5 6 7 8 9 10 11 12 13 14`. `continue` only skips the lines below it.
- **A plain `break` in nested loops.** It leaves the inner loop only, and the outer one keeps going. Label the outer loop and `break` with its label.
- **A misspelled label.** `break 'serach;` gives:

  ```text
  error[E0426]: use of undeclared label `'serach`
  ...
  6 |                 break 'serach;
    |                       ^^^^^^^
    |                       |
    |                       undeclared label `'serach`
    |                       help: try using similarly named label: `'search`
  ```

  with a second message, warning: unused label, for the label nothing names correctly.
- **Using the found value without the flag.** If nothing matched, the variable still holds its placeholder. Check the flag first.
````

## Words from this lesson

- **search**: a loop that looks at things one at a time and keeps what it finds.
- **flag**: a `bool` that starts `false` and is set to `true` when something happens, so the code after the loop can tell whether it did.
- **first match**: the first thing that passes a search's test; remember it and `break`.
- **`continue`**: ends the current turn early; the loop goes on with the next turn.
- **best so far**: the best value a search has seen up to this turn, kept in a variable and replaced whenever a better one turns up.
- **label**: a name for a loop, starting with a single quote, such as `'search`; `break 'search` leaves that loop even from inside another.
- **prime**: a whole number above 1 that only 1 and itself divide.
