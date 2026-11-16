---
id: choosing-among-many
title: Choosing among many
summary: "Many decisions have more than two answers. A chain of `if`, `else if` and `else` asks its questions in order and runs the first block whose condition is true, so the order you write them in decides which one wins."
minutes: 25
objectives:
  - Chain `if`, `else if` and `else` to choose one of many blocks
  - Order the conditions so the right one is checked first
  - Test a chain at the boundary values where one answer turns into the next
  - Tell a chain, where at most one block runs, from separate `if`s, where several can
sources:
  - title: The Rust Programming Language, Handling Multiple Conditions with else if
    url: https://doc.rust-lang.org/book/ch03-05-control-flow.html#handling-multiple-conditions-with-else-if
  - title: The Rust Reference, if expressions
    url: https://doc.rust-lang.org/reference/expressions/if-expr.html
resources:
  - title: Rust by Example, if/else
    url: https://doc.rust-lang.org/rust-by-example/flow_control/if_else.html
    kind: guide
    note: An `if`, `else if` and `else` chain on a number, to edit and run in the browser.
  - title: Boundary-value analysis
    url: https://en.wikipedia.org/wiki/Boundary-value_analysis
    kind: article
    note: Why testers pick the values on each side of an edge, the way this lesson's checks do.
---

## More than two answers

A teacher turns exam scores into grades: 90 and over is an A, 80 to 89 a B, 70 to 79 a C, 60 to 69 a D,
and anything below 60 an F. That is five answers, and `if` with `else` only gives you two paths. A train
ticket machine has the same problem with ages, and a weather app with wind speeds. This lesson shows how
to choose one path out of many, and why the order of the questions matters so much.

## The idea: a ladder of questions

Picture the teacher's rule as a ladder. You start at the top and ask one question on each rung. As soon
as an answer is true you step off with that grade; while the answers are false, you keep going down:

```text
   score >= 90 ?  --true-->  grade A
        |
      false
        v
   score >= 80 ?  --true-->  grade B
        |
      false
        v
   score >= 70 ?  --true-->  grade C
        |
      false
        v
   score >= 60 ?  --true-->  grade D
        |
      false
        v
     grade F
```

Look at the second rung. It only asks "is the score at least 80?", not "is it from 80 to 89?". It does
not need to: you only reach that rung when the first answer was false, so the score is already known to
be below 90. Each question can count on every question above it having said no.

## `else if` in Rust

Make this lesson's project next to the last one:

```console runnable
$ cd ~/lab/decisions
$ cargo new chains
    Creating binary (application) `chains` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd chains
```

Put the ladder in `src/main.rs`:

```rust
fn main() {
    let score = 84;

    if score >= 90 {
        println!("{score} points: grade A");
    } else if score >= 80 {
        println!("{score} points: grade B");
    } else if score >= 70 {
        println!("{score} points: grade C");
    } else if score >= 60 {
        println!("{score} points: grade D");
    } else {
        println!("{score} points: grade F");
    }
}
```

```console runnable
$ cargo run
   Compiling chains v0.1.0 (/home/learner/lab/decisions/chains)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/chains`
84 points: grade B
```

- `else if` is `else` followed straight away by another `if`: "if the last condition was false, ask this
  one". A row of them is called a **chain**.
- Rust asks the questions in order, from the top. `84 >= 90` is `false`, so it moves on; `84 >= 80` is
  `true`, so it runs that block, prints the B, and skips the rest of the chain. It never even asks
  `84 >= 70`, although that is true too.
- The last `else` has no condition. It is the **catch-all**: it runs when every question above it said
  `false`. Because of it, exactly one of the five blocks runs for any score.

## The order decides the winner

Replace `src/main.rs` with the same chain, its questions in the opposite order, and a score of 95:

```rust
fn main() {
    let score = 95;

    if score >= 60 {
        println!("{score} points: grade D");
    } else if score >= 70 {
        println!("{score} points: grade C");
    } else if score >= 80 {
        println!("{score} points: grade B");
    } else if score >= 90 {
        println!("{score} points: grade A");
    } else {
        println!("{score} points: grade F");
    }
}
```

```console runnable
$ cargo run
   Compiling chains v0.1.0 (/home/learner/lab/decisions/chains)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/chains`
95 points: grade D
```

The program builds and runs without a word of complaint, and it is wrong. `95 >= 60` is true, so the
first block wins, and the A is never reached. In fact no score can ever get an A, a B or a C here: any
score that is at least 70 is also at least 60, so the first rung catches it.

The rule to remember: **the first true condition wins**, so put the **narrowest** question first, the one
that the fewest values pass. With `>=`, that means starting from the highest number and going down. With
`<`, as in `score < 60`, you would start from the lowest and go up.

## Boundaries: where one answer turns into the next

Draw the scores on a line, and the grades become stretches of it:

```text
   0            60        70        80        90        100
   |-----F------|----D----|----C----|----B----|----A-----|
                ^         ^         ^         ^
             60 is D   70 is C   80 is B   90 is A
```

Each place where one grade turns into the next is a **boundary**. Mistakes collect there: write
`score > 90` where you meant `score >= 90`, and a score of exactly 90 slips down to a B. So when you
test a chain, try the values on both sides of every boundary, not just one value from the middle of each
stretch. These are the real outputs of the correct program above, run once for each score:

| `score` | What it printed |
| --- | --- |
| 100 | `100 points: grade A` |
| 90 | `90 points: grade A` |
| 89 | `89 points: grade B` |
| 80 | `80 points: grade B` |
| 79 | `79 points: grade C` |
| 70 | `70 points: grade C` |
| 69 | `69 points: grade D` |
| 60 | `60 points: grade D` |
| 59 | `59 points: grade F` |
| 0 | `0 points: grade F` |

Each boundary value lands on exactly one side. That is what "right on every input" looks like.

## One chain, or separate decisions?

A chain runs **at most one** block. Sometimes that is not what you want. Here are three wind warnings as
three separate `if`s, with a wind speed of 75. Put them in `src/main.rs` and run it:

```rust
fn main() {
    let wind_speed = 75;

    if wind_speed > 60 {
        println!("Storm warning.");
    }
    if wind_speed > 40 {
        println!("Do not open an umbrella.");
    }
    if wind_speed > 20 {
        println!("It is windy.");
    }
}
```

```console runnable
$ cargo run
   Compiling chains v0.1.0 (/home/learner/lab/decisions/chains)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/chains`
Storm warning.
Do not open an umbrella.
It is windy.
```

Each `if` is its own decision, made whatever the others said, and all three conditions are true. Join
them into a chain by putting `else` before the second and third `if`:

```rust
fn main() {
    let wind_speed = 75;

    if wind_speed > 60 {
        println!("Storm warning.");
    } else if wind_speed > 40 {
        println!("Do not open an umbrella.");
    } else if wind_speed > 20 {
        println!("It is windy.");
    }
}
```

```console runnable
$ cargo run
   Compiling chains v0.1.0 (/home/learner/lab/decisions/chains)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/chains`
Storm warning.
```

Now only the first true one runs. Neither version is wrong; they answer different questions. Ask
yourself: "if two of these are true, should both happen?" If yes, use separate `if`s; if only one
should, use a chain.

This chain has no final `else`. Change `75` to `10` and run it:

```console runnable
$ cargo run
   Compiling chains v0.1.0 (/home/learner/lab/decisions/chains)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/chains`
```

Nothing after Cargo's lines: no condition was true, and with no catch-all, no block ran. A chain without
an `else` may run none of its blocks. That is fine when "do nothing" is the right answer, as it is for a
calm day, but it is a bug when every value should get an answer, as every score should get a grade.

## Check yourself

````quiz
id: score-ninety
question: |
  What does this program print?

  ```rust
  fn main() {
      let score = 90;

      if score > 90 {
          println!("A");
      } else if score > 80 {
          println!("B");
      } else {
          println!("C");
      }
  }
  ```
options:
  - text: "`B`"
    correct: true
  - text: "`A`"
    why: "`90 > 90` is `false`: `>` leaves the boundary value out."
  - text: "`A` and then `B`"
    why: "A chain runs at most one block, and `A`'s condition is false anyway."
  - text: "`C`"
    why: "`90 > 80` is `true`, so the second block runs before the `else` is reached."
explain: "A boundary bug in action: with `>` instead of `>=`, a score of exactly 90 slips down a grade."
````

````quiz
id: wrong-order
question: |
  What does this program print?

  ```rust
  fn main() {
      let score = 75;

      if score >= 60 {
          println!("D");
      } else if score >= 70 {
          println!("C");
      } else {
          println!("F");
      }
  }
  ```
options:
  - text: "`D`"
    correct: true
  - text: "`C`"
    why: "Rust checks `score >= 60` first, and it is true, so the chain stops there."
  - text: "`D` and then `C`"
    why: The first true condition wins and the rest of the chain is skipped.
explain: "The narrowest condition must come first. Here `score >= 70` can never be reached by any score that would pass it."
````

````quiz
id: separate-ifs
question: |
  What does this program print?

  ```rust
  fn main() {
      let wind_speed = 50;

      if wind_speed > 60 {
          println!("Storm warning.");
      }
      if wind_speed > 40 {
          println!("Do not open an umbrella.");
      }
      if wind_speed > 20 {
          println!("It is windy.");
      }
  }
  ```
options:
  - text: "`Do not open an umbrella.`, then `It is windy.`"
    correct: true
  - text: "Only `Do not open an umbrella.`"
    why: There is no `else` between them, so these are three separate decisions, and two of them are true.
  - text: "All three lines"
    why: "`50 > 60` is `false`, so the storm warning is skipped."
explain: Separate `if`s are each decided on their own. Only a chain, joined with `else`, stops at the first true one.
````

````quiz
id: no-catch-all
question: |
  What does this program print?

  ```rust
  fn main() {
      let minutes_late = 0;

      if minutes_late > 15 {
          println!("Very late");
      } else if minutes_late > 0 {
          println!("A little late");
      }
      println!("Train arrived");
  }
  ```
options:
  - text: "Only `Train arrived`"
    correct: true
  - text: "`A little late`, then `Train arrived`"
    why: "`0 > 0` is `false`. Neither condition is true."
  - text: Nothing at all
    why: "`println!(\"Train arrived\");` is after the chain, so it runs every time."
explain: A chain with no final `else` can run none of its blocks, and the program simply carries on after it.
````

````mistakes Mistakes beginners make here
- **Writing `elif` or `elseif`.** Those are other languages' spellings. Rust only knows `else if`, two
  words, and says:
  ```text
  error: expected one of `!`, `.`, `::`, `;`, `?`, `{`, `}`, or an operator, found `score`
  6 |     } elif score >= 80 {
    |            ^^^^^ expected one of 8 possible tokens
  ```
  The message is confusing because Rust does not know `elif` is meant to be a keyword: it reads it as a
  name, and then cannot make sense of `score` after it.
- **An `else if` after the `else`.** The catch-all must come last. With it in the middle, Rust stops at
  the next `else`:
  ```text
  error: expected expression, found keyword `else`
  8 |     } else if score >= 80 {
    |       ^^^^ expected expression
  ```
- **The wide condition first.** `if score >= 60` before `if score >= 90` builds without a warning and
  gives everyone a D. The compiler cannot know what you meant, so only testing finds this.
- **`>` where the boundary belongs inside.** "90 and over" is `>= 90`. Test the boundary value itself.
- **Separate `if`s where you meant one chain.** Without `else`, several blocks can run, and a 95 can be
  told "grade A", "grade B", "grade C" and "grade D" one after the other.
````

## Practice

As in the last lesson, the checks change the number in the program's `let` line and run each copy, so
keep that line. They try the values on both sides of every boundary.

```task
id: fix-grade-order
title: Put the grades in order
goal: |
  `~/lab/decisions/grade_order` gives every passing score a D, because its chain asks the questions in the wrong order. Reorder it so that 90 and over prints grade A, 80 to 89 grade B, 70 to 79 grade C, 60 to 69 grade D, and below 60 grade F, each as `95 points: grade A` and so on. Keep the line `let score = 95;` and leave no warnings.
hints:
  - "The first true condition wins. Which of `score >= 60` and `score >= 90` lets the fewest scores through?"
  - "Start with `if score >= 90`, then `else if score >= 80`, and work down. The `else` stays last."
folder: /home/learner/lab/decisions/grade_order
setup: |
  @include shared/choosing-among-many.sh
checks:
  - name: 95 points is grade A
    run: sy-run /home/learner/lab/decisions/grade_order
    expect: "95 points: grade A"
  - name: Every score gets its grade, on both sides of every boundary
    run: |
      @include shared/cases.sh
      cases /home/learner/lab/decisions/grade_order score=100 score=90 score=89 score=80 score=79 score=70 score=69 score=60 score=59 score=0
    expect: |-
      when score is 100: 100 points: grade A
      when score is 90: 90 points: grade A
      when score is 89: 89 points: grade B
      when score is 80: 80 points: grade B
      when score is 79: 79 points: grade C
      when score is 70: 70 points: grade C
      when score is 69: 69 points: grade D
      when score is 60: 60 points: grade D
      when score is 59: 59 points: grade F
      when score is 0: 0 points: grade F
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/decisions/grade_order
    expect: no warnings
solution: |
  cd /home/learner/lab/decisions/grade_order
  cat > src/main.rs <<'RS'
  fn main() {
      let score = 95;

      if score >= 90 {
          println!("{score} points: grade A");
      } else if score >= 80 {
          println!("{score} points: grade B");
      } else if score >= 70 {
          println!("{score} points: grade C");
      } else if score >= 60 {
          println!("{score} points: grade D");
      } else {
          println!("{score} points: grade F");
      }
  }
  RS
  cargo run
```

```task
id: fix-train-fare
title: The right ticket for every age
goal: |
  The railway's rule: children under 5 travel free, ages 5 to 15 need a child ticket, ages 16 to 64 an adult ticket, and 65 and over a senior ticket. `~/lab/decisions/train_fare` sells a 15-year-old an adult ticket. Find the boundary that is wrong and fix it, so the program prints `age 15: child ticket` and is right for every age. Keep the line `let age = 15;` and leave no warnings.
hints:
  - "Try the program in your head with each age at an edge: 4 and 5, 15 and 16, 64 and 65."
  - "\"5 to 15\" includes 15. `age < 15` does not."
folder: /home/learner/lab/decisions/train_fare
setup: |
  @include shared/choosing-among-many.sh
checks:
  - name: A 15-year-old gets a child ticket
    run: sy-run /home/learner/lab/decisions/train_fare
    expect: "age 15: child ticket"
  - name: Every age gets the right ticket, on both sides of every boundary
    run: |
      @include shared/cases.sh
      cases /home/learner/lab/decisions/train_fare age=0 age=4 age=5 age=14 age=15 age=16 age=64 age=65 age=90
    expect: |-
      when age is 0: age 0: travels free
      when age is 4: age 4: travels free
      when age is 5: age 5: child ticket
      when age is 14: age 14: child ticket
      when age is 15: age 15: child ticket
      when age is 16: age 16: adult ticket
      when age is 64: age 64: adult ticket
      when age is 65: age 65: senior ticket
      when age is 90: age 90: senior ticket
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/decisions/train_fare
    expect: no warnings
solution: |
  cd /home/learner/lab/decisions/train_fare
  cat > src/main.rs <<'RS'
  fn main() {
      let age = 15;

      if age < 5 {
          println!("age {age}: travels free");
      } else if age <= 15 {
          println!("age {age}: child ticket");
      } else if age < 65 {
          println!("age {age}: adult ticket");
      } else {
          println!("age {age}: senior ticket");
      }
  }
  RS
  cargo run
```

## Words from this lesson

- **`else if`**: `else` followed by another `if`; its condition is asked only when every one before it was false.
- **chain**: an `if` followed by `else if`s and maybe an `else`; it runs at most one of its blocks, the first whose condition is true.
- **catch-all**: a final `else`, which runs when no condition in the chain was true.
- **narrowest condition**: the one the fewest values pass; in a chain it goes first.
- **boundary**: a value where one answer turns into the next, such as a score of 90; test both sides of it.
