---
id: breaking-a-program-into-functions
title: Breaking a program into functions
summary: A long `main` that does everything is hard to read and easy to break. Learn to find the separate jobs inside it, give each one a function with a clear name, inputs and result, and check that the program still does exactly what it did.
minutes: 40
objectives:
  - Find the separate jobs in a long `main`, and say what each one needs and produces
  - Move a job into a function with a name that says what it does, its inputs as parameters and its result as the return value
  - Explain abstraction, and how a function's signature lets a caller use it without reading its body
  - Refactor a program and confirm that its output has not changed
sources:
  - title: The Rust Programming Language, Functions
    url: https://doc.rust-lang.org/book/ch03-03-how-functions-work.html
  - title: The Rust Programming Language, Separation of Concerns for Binary Projects
    url: https://doc.rust-lang.org/book/ch12-03-improving-error-handling-and-modularity.html#separation-of-concerns-for-binary-projects
  - title: Rust API Guidelines, Naming
    url: https://rust-lang.github.io/api-guidelines/naming.html
resources:
  - title: Refactoring catalog, Extract Function
    url: https://refactoring.com/catalog/extractFunction.html
    kind: reference
    note: The step this lesson teaches, as the book Refactoring names and describes it, with its reverse.
  - title: Martin Fowler, Function Length
    url: https://martinfowler.com/bliki/FunctionLength.html
    kind: article
    note: A short essay on when a piece of code deserves a function of its own, and why the name matters most.
---

## A recipe written as one long paragraph

Imagine a recipe written as one paragraph with no steps: "heat the oven to 200 degrees and meanwhile chop two onions
and fry them in oil until soft and then add the tomatoes and while that simmers boil water for the pasta and...". Every
word is there, but you cannot find your place, you cannot see which parts depend on which, and if the sauce goes wrong
you have to reread the whole thing to find out why. A program whose `main` does everything is like that. This lesson
splits one into steps, each a function with a name, so that `main` reads like the list of steps.

## Why split a program

- **It reads like a summary.** A `main` made of calls such as `print_report(1, 72, 85, 91);` tells you what the
  program does in a few lines. You open a function only when you need its details.
- **Each rule lives in one place.** If the grade boundaries change, there is one function to change. Code that is
  copied to several places gets changed in some of them and not others, and that is a bug.
- **A piece can be reused.** Once a job is a function, any other part of the program can call it.
- **A piece can be checked on its own.** You can call a function with chosen inputs and look at the result, without
  running the whole program. [[testing]] makes the computer do that checking for you.

## Abstraction: what, not how

When you call `floor_area(3, 4)`, you do not think about the multiplication inside it. You think "the area of a 3 by 4
room". Using something by what it does, without thinking about how it does it, is called **abstraction**, and
functions are the first tool for it. A function has two sides:

```text
  the outside, for the caller            the inside, for whoever writes the function
  ---------------------------            -------------------------------------------
  /// 90 and up is an A, ...             if average >= 90 {
  fn letter_grade(average: u32) -> char      'A'
                                          } else if average >= 80 {
  what goes in, what comes out,              ...
  and what it means                       how the answer is worked out
```

The doc comment and the signature are a promise: give me an average, and I give you its letter. The caller relies only
on the promise. The body can be rewritten, made faster or fixed, and as long as it keeps the promise, no caller has to
change. That is what lets a large program be built from pieces that one person can each understand.

## How to split a program, step by step

1. **Find a job.** Look for a group of lines that works toward one result you could name. Good signs: a comment above
   the group that says what it does, the same lines written twice, or several lines that only compute one value.
2. **Name it for what it does.** A function that gives back a value is named for the value: `weighted_average`,
   `letter_grade`. A function that does something is named with a verb: `print_report`. If the honest name has "and"
   in it, such as `average_and_print`, it is two jobs.
3. **Decide what goes in and what comes out.** Every variable that the lines read but do not make becomes a
   parameter. The value the lines produce becomes the return value, and its type the return type.
4. **Move the lines, and call.** Put the lines in the body of the new function, and put a call where they were.
5. **Check the output.** Run the program and compare its output with the output from before. It must be exactly the
   same.

Changing how a program is built without changing what it does is called **refactoring**. Step 5 is what makes it a
refactoring and not a new bug.

## A worked example: a grade report

Make this lesson's project:

```console runnable
$ cd /home/learner/lab/functions
$ cargo new report
    Creating binary (application) `report` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd report
```

A teacher's program works out two students' grades. Each grade is a **weighted average**: an average in which some
marks count for more than others, here homework 20%, the midterm exam 30% and the final exam 50%. All of it is in
`main`:

```rust
fn main() {
    // the first student
    let homework = 72;
    let midterm = 85;
    let final_exam = 91;
    let average = (homework * 20 + midterm * 30 + final_exam * 50) / 100;
    let letter = if average >= 90 {
        'A'
    } else if average >= 80 {
        'B'
    } else if average >= 70 {
        'C'
    } else {
        'F'
    };
    println!("Student 1: average {}, grade {}", average, letter);

    // the second student
    let homework = 55;
    let midterm = 64;
    let final_exam = 70;
    let average = (homework * 20 + midterm * 30 + final_exam * 50) / 100;
    let letter = if average >= 90 {
        'A'
    } else if average >= 80 {
        'B'
    } else if average >= 70 {
        'C'
    } else {
        'F'
    };
    println!("Student 2: average {}, grade {}", average, letter);
}
```

```console runnable
$ cargo run
   Compiling report v0.1.0 (/home/learner/lab/functions/report)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/report`
Student 1: average 85, grade B
Student 2: average 65, grade F
```

Keep this output: it is what the refactored program must print. Now the steps:

1. **The jobs.** Each student's part has three: the weighted average (one line, one value), the letter for an average
   (one `if`, one value), and printing the line. And the whole part is written twice.
2. **The names.** `weighted_average` and `letter_grade` give back values; `print_report` does something.
3. **In and out.** The average reads `homework`, `midterm` and `final_exam`, and produces a whole number:
   `fn weighted_average(homework: u32, midterm: u32, final_exam: u32) -> u32`. The letter reads only the average and
   produces a `char`. Printing needs the student's number and the three marks, and returns nothing.
4. **Move and call:**

```rust
fn main() {
    print_report(1, 72, 85, 91);
    print_report(2, 55, 64, 70);
}

/// Prints one student's line of the report.
fn print_report(student: u32, homework: u32, midterm: u32, final_exam: u32) {
    let average = weighted_average(homework, midterm, final_exam);
    let letter = letter_grade(average);
    println!("Student {student}: average {average}, grade {letter}");
}

/// The final exam counts for half the grade, the midterm for 30% and homework for 20%.
fn weighted_average(homework: u32, midterm: u32, final_exam: u32) -> u32 {
    (homework * 20 + midterm * 30 + final_exam * 50) / 100
}

/// 90 and up is an A, 80 to 89 a B, 70 to 79 a C, and anything lower an F.
fn letter_grade(average: u32) -> char {
    if average >= 90 {
        'A'
    } else if average >= 80 {
        'B'
    } else if average >= 70 {
        'C'
    } else {
        'F'
    }
}
```

5. **Check:**

```console runnable
$ cargo run
   Compiling report v0.1.0 (/home/learner/lab/functions/report)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/report`
Student 1: average 85, grade B
Student 2: average 65, grade F
```

The same two lines, so the refactoring kept the program's behaviour. What it changed:

- `main` is two lines, one per student, and says what the program does. A third student is one more line.
- The grade boundaries and the weights are each written once, with a doc comment that states the rule. When the
  school adds a D for 60 to 69, only `letter_grade` changes.
- `letter_grade` was the `if` from `main` with `let letter =` and the semicolon taken off, so that the `if` is the
  body's final expression and its value is the return value.
- The comments `// the first student` and `// the second student` are gone. The calls say it now, and a comment that
  marks where a job starts is often a function waiting to be made.

## How big should a function be

There is no exact number of lines. Some useful rules:

- **One job.** You can say what the function does in one short sentence without "and".
- **Visible at once.** A reader can see the whole body on the screen without scrolling.
- **Worth its name.** A function for a single addition, such as `fn add(a: u32, b: u32) -> u32 { a + b }`, gives the
  reader a name to look up and saves them nothing. Make a function when the name says more than the code does.
- **Inputs it really uses.** If a function takes six parameters, it may be doing several jobs. When several values
  always travel together, such as the three marks, [[structs]] groups them into one value.

## Readable code is a habit

Splitting into functions is the biggest step toward code that people can read, and a few habits go with it:

- `main` first, then the functions it calls, then the functions those call, so the file reads from the summary down
  to the details.
- Names that say what a value means, `final_exam` and not `f`, as in [[variables-and-state]].
- A `///` doc comment on every function that states its rule or its promise, as above.
- One layout for all the code. The editor in your sandbox reformats a file in Rust's standard layout every time you
  save it, and [[organizing-code]] shows the tool behind that, `rustfmt`.

## Check yourself

```rust
fn main() {
    let total = add_tax(subtotal(2, 5));
    println!("{}", total);
}

fn subtotal(items: u32, price: u32) -> u32 {
    items * price
}

fn add_tax(amount: u32) -> u32 {
    amount + amount / 10
}
```

```quiz
id: predict-subtotal-and-tax
question: What does the program above print?
options:
  - text: "11"
    correct: true
  - text: "10"
    why: "`subtotal(2, 5)` is 10, and `add_tax` adds a tenth of it: 10 + 10 / 10 is 11."
  - text: "7"
    why: "`subtotal` multiplies: 2 items at 5 each is 10, not 2 + 5."
explain: The inner call runs first and its return value, 10, is the argument of `add_tax`, which returns 11.
```

```rust
fn main() {
    for score in (55..=65).step_by(5) {
        println!("{} {}", score, describe(score));
    }
}

fn describe(score: u32) -> char {
    if is_passing(score) { 'P' } else { 'F' }
}

fn is_passing(score: u32) -> bool {
    score >= 60
}
```

```quiz
id: predict-passing
question: What does the program above print?
options:
  - text: "`55 F`, `60 P`, `65 P`"
    correct: true
  - text: "`55 F`, `60 F`, `65 P`"
    why: "`is_passing` uses `>=`, so a score of exactly 60 passes."
  - text: "`55 P`, `60 P`, `65 P`"
    why: "55 is below 60, so `is_passing(55)` is `false` and `describe` gives `'F'`."
explain: "`is_passing` returns a `bool`, so its call can be the condition of an `if` directly."
```

```rust
fn main() {
    let homework = 72;
    let midterm = 85;
    let final_exam = 91;
    println!("{}", weighted_average(final_exam, midterm, homework));
}

/// The final exam counts for half the grade, the midterm for 30% and homework for 20%.
fn weighted_average(homework: u32, midterm: u32, final_exam: u32) -> u32 {
    (homework * 20 + midterm * 30 + final_exam * 50) / 100
}
```

```quiz
id: predict-swapped-arguments
question: What does the program above print?
options:
  - text: "79, with no error or warning"
    correct: true
  - text: "85"
    why: "The arguments are in the wrong order: the parameter `homework` gets 91 and `final_exam` gets 72, so 72 counts for half."
  - text: It does not build, because the arguments are in the wrong order
    why: "All three are `u32`, so rustc cannot tell they are swapped. It only checks the number and the types."
explain: "Arguments go to parameters by position. When they all have the same type, a swap is a silent bug, so check the order against the signature."
```

```quiz
id: what-refactoring-keeps
question: You split a long `main` into four functions. What must be true for it to be a refactoring?
options:
  - text: The program prints exactly what it printed before
    correct: true
  - text: The program has fewer lines than before
    why: "Splitting often adds lines: signatures, doc comments, calls. What counts is that the behaviour is the same."
  - text: Every function has exactly one parameter
    why: A function takes as many parameters as its job needs.
explain: "Refactoring changes how a program is built, never what it does. Compare the output before and after."
```

```quiz
id: name-for-a-value
question: A function works out how much a parcel costs to post from its weight, and returns the cost. Which name follows this lesson's advice?
options:
  - text: "`postage_cost`"
    correct: true
  - text: "`do_postage`"
    why: A function that gives back a value is named for the value, so the call reads as what it is.
  - text: "`calculate_and_print_postage`"
    why: "\"and\" in a name means two jobs. Return the cost, and let the caller decide whether to print it."
  - text: "`pc`"
    why: A short name saves typing once and costs every reader time. Say what the value is.
explain: "`let cost = postage_cost(weight);` reads as a sentence."
```

```mistakes
- **A moved line that still uses a variable of `main`.** Moving the average into `weighted_average` without making
  `homework` a parameter is `E0425`, "cannot find value `homework` in this scope". Every variable the moved lines read
  must come in as a parameter.
- **A moved `let` that never becomes the return value.** Moving `let letter = if ... { ... };` into `letter_grade` as it
  is gives `E0308`, "expected `char`, found `()`", with "help: consider returning the local binding `letter`". Add
  `letter` as the last line, or drop the `let` and the semicolon so the `if` is the final expression.
- **Arguments in the wrong order.** When the parameters have the same type, rustc cannot catch a swap, and the program
  prints a wrong number. Compare every call with the signature.
- **The old lines left in place.** If `main` still does the work itself, the new function is never called and rustc
  warns "function `letter_grade` is never used". Replace the lines with the call.
- **Not checking the output.** A refactoring that changes the output is a bug. Save the output before you start and
  compare it after every step.
```

## Practice

**Prepare the sandbox for this task** makes this lesson's projects in `~/lab/functions`, if they are not there yet:
`grades` and `bill`.

```task
id: one-letter-grade
title: One rule for every grade
goal: |
  `~/lab/functions/grades` gives a letter for three exam scores, with the same `if` chain copied three times. One copy has a copy-and-paste bug, so History gets the wrong letter. Do not fix the copy: write one function, `fn letter_grade(score: u32) -> char`, with the rule in it once (90 and up is an A, 80 to 89 a B, 70 to 79 a C, 60 to 69 a D, below 60 an F), and use it for all three subjects. The program must then print exactly this, with no warnings:

  ```text
  Maths: 93 (A)
  Science: 78 (C)
  History: 61 (D)
  ```

  The checks also call `letter_grade` with scores of their own.
hints:
  - "Copy one correct chain, the one for Maths, into the body of `letter_grade`, and rename `maths` to `score` in it. Take off the `let ... =` and the final semicolon, so that the `if` is the return value."
  - "In `main`, each subject is then two lines, for example `let maths = 93;` and `println!(\"Maths: {} ({})\", maths, letter_grade(maths));`."
folder: /home/learner/lab/functions/grades
setup: |
  @include shared/splitting.sh
checks:
  - name: The program prints the right letter for each subject, with no warnings
    run: |
      @include shared/warns.sh
      sy-run /home/learner/lab/functions/grades
      warns /home/learner/lab/functions/grades
    expect: |-
      Maths: 93 (A)
      Science: 78 (C)
      History: 61 (D)
      no warnings
  - name: "src/main.rs defines letter_grade, and the code has the letter 'A' once"
    run: |
      grep -c 'fn letter_grade(' /home/learner/lab/functions/grades/src/main.rs
      grep -v '^ *//' /home/learner/lab/functions/grades/src/main.rs | grep -c "'A'"
    expect: |-
      1
      1
  - name: letter_grade is right on both sides of every boundary
    run: |
      @include shared/probe.sh
      probe /home/learner/lab/functions/grades <<'RS'
      #[test]
      fn a_and_b() { assert_eq!(letter_grade(100), 'A'); assert_eq!(letter_grade(90), 'A'); assert_eq!(letter_grade(89), 'B'); assert_eq!(letter_grade(80), 'B'); }
      #[test]
      fn c_and_d() { assert_eq!(letter_grade(79), 'C'); assert_eq!(letter_grade(70), 'C'); assert_eq!(letter_grade(69), 'D'); assert_eq!(letter_grade(60), 'D'); }
      #[test]
      fn f() { assert_eq!(letter_grade(59), 'F'); assert_eq!(letter_grade(0), 'F'); }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/functions/grades
  cat > src/main.rs <<'RS'
  fn main() {
      let maths = 93;
      println!("Maths: {} ({})", maths, letter_grade(maths));
      let science = 78;
      println!("Science: {} ({})", science, letter_grade(science));
      let history = 61;
      println!("History: {} ({})", history, letter_grade(history));
  }

  /// 90 and up is an A, 80 to 89 a B, 70 to 79 a C, 60 to 69 a D, and anything lower an F.
  fn letter_grade(score: u32) -> char {
      if score >= 90 {
          'A'
      } else if score >= 80 {
          'B'
      } else if score >= 70 {
          'C'
      } else if score >= 60 {
          'D'
      } else {
          'F'
      }
  }
  RS
  cargo run
```

```task
id: split-the-bill
title: Split the electricity bill
goal: |
  `~/lab/functions/bill` works out an electricity bill, all in `main`. Refactor it: move each of its three calculations into a function of its own, with exactly these signatures, and make `main` call them:

  - `fn units_used(previous: u32, current: u32) -> u32`: the units used between two meter readings.
  - `fn energy_cost(units: u32) -> u32`: the first 100 units cost 15 cents each, and every unit after that 20 cents.
  - `fn standing_charge(days: u32) -> u32`: 25 cents for every day.

  Give each one a `///` doc comment. The output must stay exactly the same, with no warnings. The checks also call the three functions with numbers of their own.
hints:
  - "Write down the output before you start, and compare it after: `Units used: 280`, `Energy: 5100 cents`, `Standing charge: 750 cents`, `Total: 5850 cents`."
  - "Each comment in `main` sits above one job. Each job's lines become one function's body, and its variable in `main` becomes a call: `let units = units_used(previous_reading, current_reading);`."
  - "The `if` for the energy cost becomes the body of `energy_cost` with no `let` and no semicolon after it."
folder: /home/learner/lab/functions/bill
setup: |
  @include shared/splitting.sh
checks:
  - name: The program prints the same bill, and the three functions are defined
    run: |
      sy-run /home/learner/lab/functions/bill
      grep -c -E '^fn (units_used|energy_cost|standing_charge)\(' /home/learner/lab/functions/bill/src/main.rs
    expect: |-
      Units used: 280
      Energy: 5100 cents
      Standing charge: 750 cents
      Total: 5850 cents
      3
  - name: units_used, energy_cost and standing_charge give the right numbers
    run: |
      @include shared/probe.sh
      probe /home/learner/lab/functions/bill <<'RS'
      #[test]
      fn units() { assert_eq!(units_used(500, 620), 120); assert_eq!(units_used(7, 7), 0); }
      #[test]
      fn energy() { assert_eq!(energy_cost(0), 0); assert_eq!(energy_cost(60), 900); assert_eq!(energy_cost(100), 1500); assert_eq!(energy_cost(101), 1520); assert_eq!(energy_cost(250), 4500); }
      #[test]
      fn standing() { assert_eq!(standing_charge(1), 25); assert_eq!(standing_charge(31), 775); }
      RS
    expect: ok
  - name: Each of the three functions has a /// doc comment, and the build has no warnings
    run: |
      @include shared/warns.sh
      grep -B1 -E '^fn (units_used|energy_cost|standing_charge)\(' /home/learner/lab/functions/bill/src/main.rs | grep -c '^///'
      warns /home/learner/lab/functions/bill
    expect: |-
      3
      no warnings
solution: |
  cd /home/learner/lab/functions/bill
  cat > src/main.rs <<'RS'
  fn main() {
      let previous_reading = 10250;
      let current_reading = 10530;
      let days = 30;

      let units = units_used(previous_reading, current_reading);
      let energy = energy_cost(units);
      let standing = standing_charge(days);

      println!("Units used: {}", units);
      println!("Energy: {} cents", energy);
      println!("Standing charge: {} cents", standing);
      println!("Total: {} cents", energy + standing);
  }

  /// The units of electricity the meter counted between two readings.
  fn units_used(previous: u32, current: u32) -> u32 {
      current - previous
  }

  /// The first 100 units cost 15 cents each, and every unit after that 20 cents.
  fn energy_cost(units: u32) -> u32 {
      if units <= 100 {
          units * 15
      } else {
          100 * 15 + (units - 100) * 20
      }
  }

  /// 25 cents for every day of the bill, however much is used.
  fn standing_charge(days: u32) -> u32 {
      days * 25
  }
  RS
  cargo run
```

## Words from this lesson

- **abstraction**: using something by what it does, without thinking about how it does it; a function's signature and
  doc comment are its outside, its body the inside.
- **refactoring**: changing how a program is built without changing what it does.
- **weighted average**: an average in which some values count for more than others.
- **job**: in this lesson, a part of a program that works toward one result you can name, the right size for one
  function.
