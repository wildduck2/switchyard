---
id: a-method-for-any-bug
title: A method for any bug
summary: "Prints and debuggers are tools; a method tells you what to do with them. Make the bug happen on purpose, shrink the program until little is left, guess one specific cause, check the guess, and only then fix it and check everything again. This lesson follows the method through a real bug, step by step."
minutes: 35
objectives:
  - Reproduce a bug and write down its input, the expected output and the actual output
  - Shrink a failing program to the smallest one that still fails
  - Make a guess that can be checked, check it with dbg! or the debugger, and fix the cause
  - Confirm a fix against every case, not only the one that failed
sources:
  - title: "The Debugging Book, Introduction to Debugging"
    url: https://www.debuggingbook.org/html/Intro_Debugging.html
  - title: Rubber duck debugging
    url: https://en.wikipedia.org/wiki/Rubber_duck_debugging
resources:
  - title: The Debugging Book
    url: https://www.debuggingbook.org/
    kind: book
    note: "A free book on finding bugs systematically, from the scientific method to tools that shrink a failing input for you; its code is Python, its ideas are for every language."
  - title: The Rust Programming Language, To panic! or Not to panic!
    url: https://doc.rust-lang.org/book/ch09-03-to-panic-or-not-to-panic.html
    kind: guide
    note: When a program should stop with a panic and when it should carry on, for after this module.
---

## Where do you start?

A program gives a wrong answer. You could change things until the answer looks right, but that can take all afternoon, and when it finally works you do not know why, or what else you broke. Every programmer has a routine for this, and they are all much the same: treat the bug like a question in a science class. Watch it happen, make a guess about the cause, test the guess, and let the result decide what you do next.

The Debugging Book calls it the scientific method: "Formulate a question", then "Invent a hypothesis" that may explain what you saw, and from it "formulate a prediction that can support or refute the hypothesis."

```text
 1 reproduce ──> 2 shrink ──> 3 guess ──> 4 check ──> 5 fix and confirm
                                ^            │
                                └── wrong ───┘
```

This lesson walks a real bug through each step.

## The bug

A calendar program prints how many days February has in four years. The rule for leap years has three parts: a year divisible by 4 is a leap year, **except** a year divisible by 100, which is not, **except** a year divisible by 400, which is again. So 2024 is a leap year, 2023 is not, 1900 is not, and 2000 is.

```rust
fn is_leap_year(year: u32) -> bool {
    if year % 100 == 0 {
        false
    } else if year % 400 == 0 {
        true
    } else if year % 4 == 0 {
        true
    } else {
        false
    }
}

fn days_in_february(year: u32) -> u32 {
    if is_leap_year(year) { 29 } else { 28 }
}

fn main() {
    println!("1900: {} days", days_in_february(1900));
    println!("2000: {} days", days_in_february(2000));
    println!("2023: {} days", days_in_february(2023));
    println!("2024: {} days", days_in_february(2024));
}
```

## 1. Reproduce

To **reproduce** a bug is to make it happen on purpose, the same way every time. Until you can, you cannot tell whether a change fixed it or whether it just did not show up that run. Run the program and write down three things for each case: the **input**, the **expected** output (what it should print, worked out by hand from the rule) and the **actual** output (what it does print):

```console
$ cargo run
   Compiling february v0.1.0 (/home/learner/lab/errors-and-debugging/february)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/february`
1900: 28 days
2000: 28 days
2023: 28 days
2024: 29 days
```

| Input | Expected | Actual | |
| --- | --- | --- | --- |
| 1900 | 28 | 28 | right |
| 2000 | 29 | 28 | **wrong** |
| 2023 | 28 | 28 | right |
| 2024 | 29 | 29 | right |

The notes already say a lot. Only 2000 is wrong, and it is the only year divisible by 400. A bug that shows up only for some inputs usually lives in the code that treats those inputs differently.

## 2. Shrink

To **shrink** a bug is to cut the program, or its input, down to the smallest version that still goes wrong. Less code means fewer places to look. Keep only the failing year, and call the function that decides it directly, without `days_in_february` in between:

```rust
fn is_leap_year(year: u32) -> bool {
    if year % 100 == 0 {
        false
    } else if year % 400 == 0 {
        true
    } else if year % 4 == 0 {
        true
    } else {
        false
    }
}

fn main() {
    println!("{}", is_leap_year(2000));
}
```

```console
$ cargo run
   Compiling february v0.1.0 (/home/learner/lab/errors-and-debugging/february)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/february`
false
```

Still wrong, so the bug is inside `is_leap_year`, ten lines. `days_in_february` is not to blame, and you no longer need to read it. Shrinking works because every cut is a small experiment: if the bug survives the cut, what you removed was not the cause. If it disappears, put that part back, because the cause is in it. Cutting a program roughly in half each time finds the guilty part quickly.

Work on a copy when you shrink, or undo the cuts afterwards: the editor's <kbd>Ctrl</kbd>+<kbd>Z</kbd> undoes, one change at a time.

## 3. Guess

A **hypothesis** is a guess about the cause that you can check. A good one names a line and says what goes wrong there, so that it makes a prediction. Look at `is_leap_year` with 2000 in mind:

- "Something is wrong with the `if`s." That is not a hypothesis: there is nothing to check.
- "For 2000, the first condition, `year % 100 == 0`, is true, so the function answers `false` before the 400 rule is ever checked." That is one. It predicts that `year % 100 == 0` and `year % 400 == 0` are both true for 2000, and that the first one wins.

Read the code slowly, line by line, as if explaining it to someone who has never seen it. That trick has a name, **rubber duck debugging**, after a story of a programmer who carried a rubber duck and explained their code to it, line by line: saying each step out loud makes you notice the step that does not do what you say it does.

## 4. Check

Now test the prediction. Add a `dbg!` that shows both conditions:

```rust
fn is_leap_year(year: u32) -> bool {
    dbg!(year % 100 == 0, year % 400 == 0);
    if year % 100 == 0 {
        false
    } else if year % 400 == 0 {
        true
    } else if year % 4 == 0 {
        true
    } else {
        false
    }
}

fn main() {
    println!("{}", is_leap_year(2000));
}
```

```console
$ cargo run
   Compiling february v0.1.0 (/home/learner/lab/errors-and-debugging/february)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/february`
[src/main.rs:2:5] year % 100 == 0 = true
[src/main.rs:2:5] year % 400 == 0 = true
false
```

Both are true, as predicted. An `else if` chain runs only the first arm whose condition is true, as [[decisions]] showed, so the `false` arm wins and the 400 rule never gets its turn. The guess is confirmed. A debugger would have checked it just as well: in the shrunk program, a breakpoint on line 2 and one `next` go straight to line 3, `false`.

If the prediction had been wrong, say both conditions printed `false`, the guess would be dead, and that is progress too: cross it out in your notes, and make the next guess with what you just learned.

## 5. Fix and confirm

Fix the cause the check found: the most specific rule must be checked first. Put the 400 rule before the 100 rule, take the `dbg!` out, and put `main` back to all four years:

```rust
fn is_leap_year(year: u32) -> bool {
    if year % 400 == 0 {
        true
    } else if year % 100 == 0 {
        false
    } else if year % 4 == 0 {
        true
    } else {
        false
    }
}

fn days_in_february(year: u32) -> u32 {
    if is_leap_year(year) { 29 } else { 28 }
}

fn main() {
    println!("1900: {} days", days_in_february(1900));
    println!("2000: {} days", days_in_february(2000));
    println!("2023: {} days", days_in_february(2023));
    println!("2024: {} days", days_in_february(2024));
}
```

```console
$ cargo run
   Compiling february v0.1.0 (/home/learner/lab/errors-and-debugging/february)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/february`
1900: 28 days
2000: 29 days
2023: 28 days
2024: 29 days
```

**Confirm** means running every case from your notes again, not only the one that failed, and comparing each with the expected column. A fix that mends one case and breaks another is common, and a change that breaks something that used to work has a name: a **regression**. All four are right now. In [[testing]] you will make the computer do this comparison for you, every time you change the code.

## Habits that help

- **One change at a time**, then run. Two changes at once, and you cannot tell which one mattered.
- **Write things down**: the cases, each guess and what the check showed. It stops you trying the same idea twice.
- **Read the message first.** A compiler error or a panic often says exactly where to look, as the first three lessons of this module showed.
- **Suspect your own code first.** The compiler and the standard library are used by millions of programs; the code you wrote this morning is used by one.
- **Take a break.** A bug that hid for an hour is often obvious after ten minutes away from it.

## Check yourself

Here is the parking program from the second task below. Parking is free for the first hour, then every hour that has started costs 2:

```rust
fn fee(minutes: u32) -> u32 {
    let hours = minutes / 60;
    let paid_hours = if hours > 1 { hours - 1 } else { 0 };
    let cost = paid_hours * 2;
    if cost > 10 { 10 } else { cost }
}
```

```quiz
id: predict-fee
question: "Trace `fee(61)` by hand. What does it return?"
options:
  - text: "0"
    correct: true
  - text: "2"
    why: "That is what the rule says it should be: 61 minutes have started a second hour. But `61 / 60` is 1, so `paid_hours` is 0."
  - text: "4"
    why: "`hours` is 1, not 2: integer division throws the remaining minute away."
explain: "Expected 2, actual 0: that is a reproduction, and it points at the line that works out `hours`."
```

```quiz
id: predict-fee-150
question: "And `fee(150)`, two and a half hours?"
options:
  - text: "2"
    correct: true
  - text: "4"
    why: "That is the right fee: three hours have started, two of them paid. But `150 / 60` is 2, so the code pays for one."
  - text: "10"
    why: "10 is the most a day can cost; 150 minutes is far below that."
explain: "Two wrong cases, 61 and 150, both with minutes left over after the whole hours. That is a strong hint for the guess."
```

```quiz
id: first-step
question: "A program prints a wrong total, and you have no idea why. What do you do first?"
options:
  - text: Run it and write down the input, the expected output and the actual output
    correct: true
  - text: Change the line you think is most likely wrong and see if the total comes out right
    why: "Without a reproduction, you cannot tell whether a change fixed the bug or hid it."
  - text: Rewrite the program from scratch
    why: "The new program may have the same bug, and you still would not know what it was."
explain: "Reproduce first: every later step compares against these notes."
```

```quiz
id: good-guess
question: "Which of these is a hypothesis you can check?"
options:
  - text: "`total` is reset to 0 inside the loop, so it never gets past one week's amount"
    correct: true
  - text: "The loop is broken"
    why: "It names no line and predicts nothing, so no print or breakpoint can confirm or kill it."
  - text: "Rust is computing the sum wrong"
    why: "Suspect your own code first. And this one predicts nothing you could look at."
explain: "A good guess names a place and predicts what you will see there: a `dbg!(total)` at the top of the loop would show 0 every turn."
```

```quiz
id: why-shrink
question: "Only year 2000 is wrong, so you cut `main` down to `println!(\"{}\", is_leap_year(2000));`. It still prints `false`. What have you learned?"
options:
  - text: "The bug is inside `is_leap_year`, and the code you cut away was not the cause"
    correct: true
  - text: Nothing; the program is still wrong
    why: "The bug survived the cut, so it is in what is left: ten lines instead of twenty."
  - text: "The bug is in `days_in_february`"
    why: "`days_in_february` is not called any more, and the answer is still wrong."
explain: "Every cut the bug survives clears the code you removed."
```

```quiz
id: confirm
question: "Your fix makes the failing case right. What is left to do?"
options:
  - text: Run every case from your notes again, and remove the dbg! lines you added
    correct: true
  - text: Nothing; the case that failed now works
    why: "A fix can break a case that used to work, a regression. Only running them all shows it did not."
  - text: Keep the dbg! lines in case the bug comes back
    why: "They are clutter for every reader. A test, from [[testing]] on, is how you guard against a bug coming back."
explain: "Confirming is part of the fix, not an extra."
```

## Practice

Each task's **Prepare the sandbox for this task** button makes the lesson's packages in `~/lab/errors-and-debugging`, `fines` and `parking`, if they are not there yet. For each one, follow the method: reproduce, shrink, guess, check, fix, confirm.

```task
id: library-fines
title: Library fines
goal: |
  `~/lab/errors-and-debugging/fines` works out the fine for a library book returned late. The rule, in the comment at the top: 20 cents a day for the first 7 days, then 50 cents for each day after that, and never more than 1000 cents in all. So 8 days late is 7 × 20 + 1 × 50 = 190 cents. Some of the fines it prints are wrong. Find the bug with the method and fix `fine`, so that the program prints `0`, `20`, `140`, `190`, `290` and `1000` cents for 0, 1, 7, 8, 10 and 30 days, in the same format as now. `fine` must follow the rule for any number of days, and the program must have no `dbg!` left and no warnings.
hints:
  - "Write down the expected fine for each of the six cases first, from the rule. Which ones are wrong?"
  - "The wrong ones are all past day 7. Which branch of the `if` computes them?"
  - "Past day 7, the first 7 days still cost 20 each: `7 * 20 + (days - 7) * 50`."
folder: /home/learner/lab/errors-and-debugging/fines
setup: |
  @include shared/method.sh
checks:
  - name: The program prints the right fine for each case
    run: sy-run /home/learner/lab/errors-and-debugging/fines
    expect: |-
      days late: 0, fine: 0 cents
      days late: 1, fine: 20 cents
      days late: 7, fine: 140 cents
      days late: 8, fine: 190 cents
      days late: 10, fine: 290 cents
      days late: 30, fine: 1000 cents
  - name: fine follows the rule for other numbers of days too
    run: |
      @include shared/hidden.sh
      hidden /home/learner/lab/errors-and-debugging/fines <<'RS'
      #[test]
      fn other_days() {
          assert_eq!(fine(3), 60);
          assert_eq!(fine(9), 240);
          assert_eq!(fine(20), 790);
          assert_eq!(fine(24), 990);
          assert_eq!(fine(25), 1000);
      }
      RS
    expect: ok
  - name: No dbg! is left and the build has no warnings
    run: |
      @include shared/warns.sh
      echo "dbg left: $(grep -c 'dbg!' /home/learner/lab/errors-and-debugging/fines/src/main.rs)"
      warns /home/learner/lab/errors-and-debugging/fines
    expect: |-
      dbg left: 0
      no warnings
solution: |
  cd /home/learner/lab/errors-and-debugging/fines
  cat > src/main.rs <<'RS'
  // A late book costs 20 cents a day for the first 7 days, then 50 cents
  // for each day after that, and never more than 1000 cents in all.
  fn fine(days: u32) -> u32 {
      let cents = if days <= 7 {
          days * 20
      } else {
          7 * 20 + (days - 7) * 50
      };
      if cents > 1000 {
          1000
      } else {
          cents
      }
  }

  fn show(days: u32) {
      println!("days late: {}, fine: {} cents", days, fine(days));
  }

  fn main() {
      show(0);
      show(1);
      show(7);
      show(8);
      show(10);
      show(30);
  }
  RS
  cargo run
```

```task
id: parking-fee
title: Every started hour
goal: |
  `~/lab/errors-and-debugging/parking` works out what parking costs. The rule, in the comment at the top: the first hour is free; after that, every hour that has started costs 2, so 61 minutes cost 2 and 150 minutes cost 4; and a day never costs more than 10. Find the bug with the method and fix `fee`, so that the program prints `30 minutes: 0`, `60 minutes: 0`, `61 minutes: 2`, `150 minutes: 4` and `600 minutes: 10`. `fee` must follow the rule for any number of minutes, and the program must have no `dbg!` left and no warnings.
hints:
  - "Which cases are wrong? What do their minutes have in common?"
  - "`dbg!(hours)` for 61 minutes shows how many hours the code thinks have started."
  - "An hour has started when there are minutes left over: `minutes % 60 > 0` means one more hour. `(minutes + 59) / 60` counts the same in one step."
folder: /home/learner/lab/errors-and-debugging/parking
setup: |
  @include shared/method.sh
checks:
  - name: The program prints the right fee for each case
    run: sy-run /home/learner/lab/errors-and-debugging/parking
    expect: |-
      30 minutes: 0
      60 minutes: 0
      61 minutes: 2
      150 minutes: 4
      600 minutes: 10
  - name: fee follows the rule for other lengths of stay too
    run: |
      @include shared/hidden.sh
      hidden /home/learner/lab/errors-and-debugging/parking <<'RS'
      #[test]
      fn other_stays() {
          assert_eq!(fee(0), 0);
          assert_eq!(fee(59), 0);
          assert_eq!(fee(120), 2);
          assert_eq!(fee(121), 4);
          assert_eq!(fee(181), 6);
          assert_eq!(fee(359), 10);
          assert_eq!(fee(1000), 10);
      }
      RS
    expect: ok
  - name: No dbg! is left and the build has no warnings
    run: |
      @include shared/warns.sh
      echo "dbg left: $(grep -c 'dbg!' /home/learner/lab/errors-and-debugging/parking/src/main.rs)"
      warns /home/learner/lab/errors-and-debugging/parking
    expect: |-
      dbg left: 0
      no warnings
solution: |
  cd /home/learner/lab/errors-and-debugging/parking
  cat > src/main.rs <<'RS'
  // Parking is free for the first hour. After that, every hour that has
  // started costs 2, and a day never costs more than 10.
  fn fee(minutes: u32) -> u32 {
      let hours = (minutes + 59) / 60;
      let paid_hours = if hours > 1 { hours - 1 } else { 0 };
      let cost = paid_hours * 2;
      if cost > 10 { 10 } else { cost }
  }

  fn show(minutes: u32) {
      println!("{} minutes: {}", minutes, fee(minutes));
  }

  fn main() {
      show(30);
      show(60);
      show(61);
      show(150);
      show(600);
  }
  RS
  cargo run
```

```mistakes Common mistakes
- **Fixing before reproducing.** Without the expected and actual columns, a change that makes one case look right can leave the bug in place for the others. In the parking program, `61 minutes: 0` and `150 minutes: 2` are both wrong, for one reason.
- **A guess that predicts nothing.** "The maths is off" cannot be checked. "`hours` is 1 for 61 minutes" can: a `dbg!(hours);` on the line after `let hours` prints `[src/main.rs:5:5] hours = 1` for 61 minutes, and that settles it.
- **Changing two things at once.** If the output comes out right, you do not know which change did it, and the other one may have broken a case you did not run.
- **Patching the symptom.** An `if minutes == 61 { 2 }` makes one line of output right and leaves every stay from 62 to 119 minutes still wrong. The hidden checks in these tasks try other inputs for that reason.
- **Leaving the shrunk program behind.** After shrinking, put back the rest of `main`, remove every `dbg!`, and run all the cases again.
```

## Words from this lesson

- **reproduce**: make a bug happen on purpose, the same way every time.
- **expected and actual**: what a program should do, worked out from the rule, and what it really does.
- **shrink**: cut a failing program or its input down to the smallest version that still fails.
- **hypothesis**: a guess about a bug's cause that names a place and predicts what you will see there.
- **rubber duck debugging**: explaining code out loud, line by line, to find the step that does not do what you say.
- **confirm**: run every case again after a fix, and compare each with what was expected.
- **regression**: a change that breaks something that used to work.
