---
id: breaking-it-down
title: Breaking it down
summary: "A problem too big to plan in one go is a group of smaller problems. Draw them as a tree, split each piece until it is easy, write the top with stubs so the program builds, then fill in and check the smallest pieces first and put them together."
minutes: 40
objectives:
  - Split a big problem into smaller ones, drawn as a tree, until each piece is easy to solve
  - Tell a piece that is small enough from one that still needs splitting
  - Write the top of a program first with todo! stubs, so that it builds before the pieces exist
  - Build and check the smallest pieces first, then put them together
sources:
  - title: Decomposition (computer science) (Wikipedia)
    url: https://en.wikipedia.org/wiki/Decomposition_(computer_science)
  - title: Top-down and bottom-up design (Wikipedia)
    url: https://en.wikipedia.org/wiki/Top-down_and_bottom-up_design
  - title: The standard library, the todo! macro
    url: https://doc.rust-lang.org/std/macro.todo.html
resources:
  - title: The Rust Programming Language, An Example Program Using Structs
    url: https://doc.rust-lang.org/book/ch05-02-example-structs.html
    kind: guide
    note: "The Book takes one small program through several versions, pulling a piece out into its own function and its own struct at each step."
  - title: Exercism, the Rust track
    url: https://exercism.org/tracks/rust
    kind: lab
    note: "Practice problems of every size. The bigger ones are good practice at drawing the tree before writing code."
---

## Too big to plan in one go

A teacher wants the end-of-term report for a class: for each student, their average mark and the letter grade it earns, and at the end, who came top. You could try to plan it the way the last lesson did, step by step, but the steps get long and tangled: for each student, add up their marks, and divide, and then compare with 70, and 60, and then print, and also remember who is best, and... Halfway through you have forgotten the start.

The trick is not to solve one big problem but several small ones. Splitting a problem into smaller problems, each one solved on its own, is called **decomposition**. Every program bigger than a few lines is built this way, and in Rust each small problem usually becomes one function, as in [[functions]].

## Draw the tree

Start with the whole problem at the top, and ask: what smaller problems would I need solved to solve this one? Write each underneath. Then ask the same of each of those, until every piece at the bottom is easy:

```text
print the class report
├── a line for one student
│   ├── the average of their marks
│   └── the letter for that average
└── the name of the best student
    └── the average of their marks   (the same piece again)
```

This is a **problem tree**. Each line is a **piece**, a small problem with its own inputs and output. The pieces at the bottom, with nothing under them, are its **leaves**. Two things show up only when it is drawn:

- **A piece used twice.** "The average of their marks" is needed for the report line and for finding the best student. Written once as a function, it is used in both places, and if it has a bug, fixing it fixes both.
- **Each piece is a small problem of its own**, ready for the last three lessons: you can say what goes in and what comes out, work examples, and plan it in a few steps.

```figure problem-solving-class-report-tree
Drawn with boxes, the piece used twice is one box with two arrows into it: one `average` function serves both pieces above it.
```

## When to stop splitting

A piece is small enough when all of these are true:

- You can name it in a few words, without "and". "The letter for an average" is one piece. "Work out the average and print the line" is two.
- You can work an example of it in your head.
- Its plan is a handful of steps, or a single line.

If a piece fails one of these, split it again. If a piece is a single `+`, you have gone too far, and it can join its parent.

## Top-down with stubs

Now write the program, starting from the top. Write each piece as a function with its signature and a comment, but no real body yet: a **stub**, which stands in for the piece until it is written. In Rust, a stub's body is `todo!()`, the placeholder from [[text]] that builds but stops the program with "not yet implemented" if it ever runs. A message inside it, such as `todo!("the letter for {average}")`, says which stub stopped the program, and uses the parameter so the compiler does not warn that it is unused.

The project for this lesson's programs is `~/lab/problem-solving/report`:

```sh runnable
mkdir -p ~/lab/problem-solving && cd ~/lab/problem-solving && cargo new report && cd report
```

```rust
struct Student {
    name: String,
    marks: Vec<u32>,
}

// The average of `marks`, rounded down.
fn average(marks: &[u32]) -> u32 {
    todo!("the average of {marks:?}")
}

// The letter for an average mark.
fn letter(average: u32) -> char {
    todo!("the letter for {average}")
}

// One line of the report: the student's name, average and letter.
fn report_line(student: &Student) -> String {
    todo!("the line for {}", student.name)
}

// The name of the student with the highest average.
fn best_student(class: &[Student]) -> Option<String> {
    todo!("the best of {} students", class.len())
}

fn main() {
    let class = vec![
        Student { name: String::from("Ama"), marks: vec![72, 65, 80] },
        Student { name: String::from("Ben"), marks: vec![55, 48, 61] },
        Student { name: String::from("Chen"), marks: vec![90, 85, 88] },
        Student { name: String::from("Dara"), marks: vec![40, 35, 52] },
    ];
    println!("Class report");
    for student in &class {
        println!("{}", report_line(student));
    }
    match best_student(&class) {
        Some(name) => println!("Top of the class: {name}"),
        None => println!("No students yet"),
    }
}
```

```console
$ cargo run
   Compiling report v0.1.0 (/home/learner/lab/problem-solving/report)
warning: field `marks` is never read
 --> src/main.rs:3:5
  |
1 | struct Student {
  |        ------- field in this struct
2 |     name: String,
3 |     marks: Vec<u32>,
  |     ^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

warning: function `average` is never used
 --> src/main.rs:7:4
  |
7 | fn average(marks: &[u32]) -> u32 {
  |    ^^^^^^^

warning: function `letter` is never used
  --> src/main.rs:12:4
   |
12 | fn letter(average: u32) -> char {
   |    ^^^^^^

warning: `report` (bin "report") generated 3 warnings
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/report`
Class report

thread 'main' (663181) panicked at src/main.rs:18:5:
not yet implemented: the line for Ama
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

It builds, which is already worth something: the signatures fit together. `main` passes a `&Student` to `report_line` and a slice of students to `best_student`, and the compiler agrees with every call. The warnings say that `average`, `letter` and the `marks` field are not used yet, which is true: only the stubs that will call them exist. The run stops at the first stub it reaches, and the message names it.

Writing the top first, as if the pieces already existed, is called **top-down** design. It is sometimes called **wishful thinking**: you write `report_line(student)` because you wish there were such a function, and then you make the wish come true.

## Bottom-up: the leaves first

Fill the pieces in from the bottom of the tree, the leaves, because they need nothing else, and each one can be checked on its own before anything depends on it. This is **bottom-up** building. While you work on the leaves, `main` checks only them, with a small `check` function that prints `ok` or `WRONG` for any example that is true or false, whatever type the piece returns. The two upper pieces are left out of the file for now:

```rust
struct Student {
    name: String,
    marks: Vec<u32>,
}

// The average of `marks`, rounded down. No marks yet counts as 0.
fn average(marks: &[u32]) -> u32 {
    if marks.is_empty() {
        return 0;
    }
    let mut total = 0;
    for mark in marks {
        total += *mark;
    }
    total / marks.len() as u32
}

// The letter for an average mark: A from 70, B from 60, C from 50, F below 50.
fn letter(average: u32) -> char {
    if average >= 70 {
        'A'
    } else if average >= 60 {
        'B'
    } else if average >= 50 {
        'C'
    } else {
        'F'
    }
}

fn check(example: &str, ok: bool) {
    if ok {
        println!("ok     {example}");
    } else {
        println!("WRONG  {example}");
    }
}

fn main() {
    check("the average of 72, 65 and 80 is 72", average(&[72, 65, 80]) == 72);
    check("the average of 49 and 50 is 49", average(&[49, 50]) == 49);
    check("the average of no marks is 0", average(&[]) == 0);
    check("70 is an A", letter(70) == 'A');
    check("69 is a B", letter(69) == 'B');
    check("50 is a C", letter(50) == 'C');
    check("49 is an F", letter(49) == 'F');
}
```

```console
$ cargo run
   Compiling report v0.1.0 (/home/learner/lab/problem-solving/report)
warning: struct `Student` is never constructed
 --> src/main.rs:1:8
  |
1 | struct Student {
  |        ^^^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

warning: `report` (bin "report") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/report`
ok     the average of 72, 65 and 80 is 72
ok     the average of 49 and 50 is 49
ok     the average of no marks is 0
ok     70 is an A
ok     69 is a B
ok     50 is a C
ok     49 is an F
```

- `average` has the gap from the first lesson of this module, a student with no marks, decided as 0, and checked first so the division never sees a 0.
- `marks.len()` is a `usize`, and `total` a `u32`, so `as u32` converts the length before dividing, as in [[expressions-and-operators]].
- `letter` checks from the top grade down, so each `else if` only has to test the lower edge.
- `check` takes a description and a `bool`. `average(&[72, 65, 80]) == 72` is `true` or `false`, so one `check` works for numbers, letters and anything else that can be compared.
- The one warning says `Student` is not used yet, which goes away when `main` uses it again.

## Putting it together

With the leaves known to work, the upper pieces are short, because they only combine them. Add them below `letter`, and put the first `main` back in place of the checks. Take `check` out too, or the compiler warns that it is never used:

```rust
// One line of the report: the student's name, average and letter.
fn report_line(student: &Student) -> String {
    let avg = average(&student.marks);
    format!("{:<6}{:>4}  {}", student.name, avg, letter(avg))
}

// The name of the student with the highest average; None for an empty class.
fn best_student(class: &[Student]) -> Option<String> {
    if class.is_empty() {
        return None;
    }
    let mut best = &class[0];
    for student in class {
        if average(&student.marks) > average(&best.marks) {
            best = student;
        }
    }
    Some(best.name.clone())
}
```

```console
$ cargo run
   Compiling report v0.1.0 (/home/learner/lab/problem-solving/report)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/report`
Class report
Ama     72  A
Ben     54  C
Chen    87  A
Dara    42  F
Top of the class: Chen
```

- `report_line` works out the average once, keeps it in `avg`, and uses it twice: printed, and passed to `letter`. `{:<6}` and `{:>4}` line the columns up, as in [[values-and-types]].
- `best_student` borrows the first student as the best so far, then looks at each in turn and keeps a better one, the "best so far" plan from the last lesson. `best` is a reference into the class, and `clone` makes the answer a `String` of its own, as in [[memory-and-ownership]].
- No warnings: every piece is used. Each piece is a few lines, and none of them was hard. The hard part was the whole, and it went away when it was split.

````quiz
id: predict-report-line
question: |
  With the finished pieces, what does this print?

  ```rust
  fn main() {
      let eve = Student { name: String::from("Eve"), marks: vec![59, 60] };
      println!("{}", report_line(&eve));
  }
  ```
options:
  - text: "`Eve     59  C`"
    correct: true
  - text: "`Eve     59.5  C`"
    why: "`average` works in whole numbers: 119 / 2 is 59, rounded down."
  - text: "`Eve     60  B`"
    why: "Integer division does not round to the nearest; it drops the half."
explain: "59 + 60 is 119, and 119 / 2 is 59. 59 is at least 50 but under 60, so it is a C."
````

````quiz
id: predict-pieces
question: |
  What does this print?

  ```rust
  fn main() {
      println!("{} {}", letter(average(&[69, 70])), average(&[1, 2]));
  }
  ```
options:
  - text: "`B 1`"
    correct: true
  - text: "`A 1`"
    why: "The average of 69 and 70 is 139 / 2, which is 69 in whole numbers, a B."
  - text: "`B 1.5`"
    why: "`average` returns a `u32`, so 3 / 2 is 1."
explain: "The inner call runs first: `average(&[69, 70])` is 69, and `letter(69)` is `'B'`."
````

````quiz
id: predict-tie
question: |
  Ama and Ben both average 80. What does this print?

  ```rust
  fn main() {
      let pair = vec![
          Student { name: String::from("Ama"), marks: vec![80] },
          Student { name: String::from("Ben"), marks: vec![70, 90] },
      ];
      println!("{:?}", best_student(&pair));
  }
  ```
options:
  - text: "`Some(\"Ama\")`"
    correct: true
  - text: "`Some(\"Ben\")`"
    why: "Ben replaces the best only if his average is greater, `>`, and 80 is not greater than 80."
  - text: "`None`"
    why: "`None` is only for an empty class."
explain: "With `>`, the first of the tied students stays the best. A tie is a gap the problem did not mention; the code decided it, which is worth writing in the comment."
````

```quiz
id: too-big
question: "Which of these pieces should be split again?"
options:
  - text: "Read the readings, remove the broken ones and work out the weekly averages"
    correct: true
  - text: "The average of a list of readings"
    why: "One input, one output, a few steps: it is small enough."
  - text: "Whether a reading is broken"
    why: "One reading in, a `bool` out: small enough."
explain: "A piece whose name needs \"and\" is two or three pieces. Each of them can be named, checked and reused alone."
```

```quiz
id: why-leaves-first
question: "Why fill in and check the leaves of the tree first?"
options:
  - text: "They need no other piece, so each can be checked alone, and the pieces above them are built on parts known to work"
    correct: true
  - text: "The compiler compiles functions from the bottom of the file up"
    why: "The order of functions in a file does not matter to the compiler."
  - text: "The upper pieces do not need checking"
    why: "They do, but when they go wrong, you know the bug is in them and not in the leaves underneath."
explain: "A bug in a leaf shows up everywhere the leaf is used. Find it while the leaf is on its own."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their packages in `~/lab/problem-solving`, if they are not there: the program `receipt` and the library `password_check`.

````task
id: receipt
title: Fill in the pieces
goal: |
  `~/lab/problem-solving/receipt` prints a till receipt. Its `main` is written, and the three pieces it calls are stubs. Draw the tree first: which piece is a leaf, and which uses another? Then fill in each piece from the bottom up, checking each as you go, until the program prints, with no warnings:

  ```text
  bread    1 x  £1.45    £1.45
  eggs     6 x  £0.32    £1.92
  yoghurt  4 x  £0.65    £1.95
  apples   5 x  £0.40    £2.00
  soup     3 x  £1.20    £2.40
  TOTAL                  £9.72
  ```

  Leave `main` as it is.
hints:
  - "`pounds` is a leaf: the pounds are `pence / 100` and the pence `pence % 100`, and `{:02}` prints a number in two places with a leading zero: `format!(\"£{}.{:02}\", pence / 100, pence % 100)`."
  - "In `line_total`, three for two means one in every three is free: 4 yoghurts are paid as `4 - 4 / 3`, which is 3."
  - "`basket_total` is a running total over the basket, calling `line_total` for each item."
folder: /home/learner/lab/problem-solving/receipt
setup: |
  @include shared/breaking.sh
checks:
  - name: The receipt prints every line and the total
    run: sy-run /home/learner/lab/problem-solving/receipt
    expect: |-
      bread    1 x  £1.45    £1.45
      eggs     6 x  £0.32    £1.92
      yoghurt  4 x  £0.65    £1.95
      apples   5 x  £0.40    £2.00
      soup     3 x  £1.20    £2.40
      TOTAL                  £9.72
  - name: No todo! is left
    run: grep -c 'todo!' /home/learner/lab/problem-solving/receipt/src/main.rs
    expect: "0"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/problem-solving/receipt
    expect: no warnings
solution: |
  cd /home/learner/lab/problem-solving/receipt
  cat > src/main.rs <<'RS'
  // A till receipt, built from three small pieces.
  struct Item {
      name: String,
      price: u32, // pence for one
      quantity: u32,
      three_for_two: bool,
  }

  // Pence as pounds for the receipt: 1405 is "£14.05" and 5 is "£0.05".
  fn pounds(pence: u32) -> String {
      format!("£{}.{:02}", pence / 100, pence % 100)
  }

  // What one line costs: the price times the quantity, except that on three for
  // two, every third one is free.
  fn line_total(item: &Item) -> u32 {
      let mut paid = item.quantity;
      if item.three_for_two {
          paid -= item.quantity / 3;
      }
      item.price * paid
  }

  // What the whole basket costs: all its lines added up.
  fn basket_total(basket: &[Item]) -> u32 {
      let mut total = 0;
      for item in basket {
          total += line_total(item);
      }
      total
  }

  fn main() {
      let basket = vec![
          Item { name: String::from("bread"), price: 145, quantity: 1, three_for_two: false },
          Item { name: String::from("eggs"), price: 32, quantity: 6, three_for_two: false },
          Item { name: String::from("yoghurt"), price: 65, quantity: 4, three_for_two: true },
          Item { name: String::from("apples"), price: 40, quantity: 5, three_for_two: false },
          Item { name: String::from("soup"), price: 120, quantity: 3, three_for_two: true },
      ];
      for item in &basket {
          println!("{:<8} {} x {:>6} {:>8}", item.name, item.quantity, pounds(item.price), pounds(line_total(item)));
      }
      println!("{:<8} {:>19}", "TOTAL", pounds(basket_total(&basket)));
  }
  RS
  cargo run
````

```task
id: strong-passwords
title: Break the rule into pieces
goal: |
  `~/lab/problem-solving/password_check` has a sign-up page's password rule in a comment, and one stub, `is_strong`. Break the rule into one piece for each of its parts, each a `pub fn` that takes `password: &str` and returns a `bool`:

  - `long_enough`: at least 12 characters (characters, not bytes: `é` is one character);
  - `has_lowercase`: at least one letter `a` to `z`;
  - `has_capital`: at least one letter `A` to `Z`;
  - `has_digit`: at least one digit `0` to `9`.

  Then write `is_strong` from the four pieces. The checks call every piece on its own, and then `is_strong`.
hints:
  - "`password.chars().count()` counts characters; `password.len()` counts bytes, which is more for `é`."
  - "Each `has_` piece is a search, as in [[repetition]], written with an early `return`: for each `c` in `password.chars()`, return `true` at the first one that fits, and `false` after the loop. `c.is_ascii_lowercase()`, `c.is_ascii_uppercase()` and `c.is_ascii_digit()` are `true` for `a` to `z`, `A` to `Z` and `0` to `9`."
  - "`is_strong` is one line: the four pieces joined with `&&`."
folder: /home/learner/lab/problem-solving/password_check
setup: |
  @include shared/breaking.sh
checks:
  - name: long_enough counts at least 12 characters
    run: |
      sy-test /home/learner/lab/problem-solving/password_check <<'RS'
      use password_check::long_enough;
      #[test]
      fn length() { assert!(!long_enough("")); assert!(!long_enough("abcdefghijk")); assert!(long_enough("abcdefghijkl")); assert!(long_enough("éééééééééééé")); assert!(!long_enough("ééééééé"), "7 characters, 14 bytes"); }
      RS
    expect: ok
  - name: has_lowercase, has_capital and has_digit each find their kind of character
    run: |
      sy-test /home/learner/lab/problem-solving/password_check <<'RS'
      use password_check::{has_capital, has_digit, has_lowercase};
      #[test]
      fn lowercase() { assert!(has_lowercase("ABc123")); assert!(!has_lowercase("ABC123")); assert!(!has_lowercase("")); }
      #[test]
      fn capital() { assert!(has_capital("abC123")); assert!(!has_capital("abc123")); assert!(!has_capital("")); }
      #[test]
      fn digit() { assert!(has_digit("abc5")); assert!(!has_digit("abcDEF")); assert!(!has_digit("")); }
      RS
    expect: ok
  - name: is_strong needs all four parts of the rule
    run: |
      sy-test /home/learner/lab/problem-solving/password_check <<'RS'
      use password_check::is_strong;
      #[test]
      fn strong() { assert!(is_strong("correct Horse 7")); assert!(is_strong("Abcdefghijk1")); }
      #[test]
      fn weak() { for p in ["Tr0ub4dor&3", "alllowercase12", "ALLCAPITALS123", "NoDigitsAtAllHere", ""] { assert!(!is_strong(p), "{p:?} is not strong"); } }
      RS
    expect: ok
  - name: src/lib.rs defines each of the four pieces and calls it
    run: grep -o -E '\b(long_enough|has_lowercase|has_capital|has_digit)\(' /home/learner/lab/problem-solving/password_check/src/lib.rs | wc -l
    match: '[8-9]|[1-9][0-9]+'
solution: |
  cd /home/learner/lab/problem-solving/password_check
  cat > src/lib.rs <<'RS'
  // The sign-up page's rule: "A strong password has at least 12 characters, with
  // at least one lowercase letter a to z, one capital letter A to Z and one digit
  // 0 to 9."

  // Whether `password` has at least 12 characters.
  pub fn long_enough(password: &str) -> bool {
      password.chars().count() >= 12
  }

  // Whether `password` has a letter a to z.
  pub fn has_lowercase(password: &str) -> bool {
      for c in password.chars() {
          if c.is_ascii_lowercase() {
              return true;
          }
      }
      false
  }

  // Whether `password` has a letter A to Z.
  pub fn has_capital(password: &str) -> bool {
      for c in password.chars() {
          if c.is_ascii_uppercase() {
              return true;
          }
      }
      false
  }

  // Whether `password` has a digit 0 to 9.
  pub fn has_digit(password: &str) -> bool {
      for c in password.chars() {
          if c.is_ascii_digit() {
              return true;
          }
      }
      false
  }

  // Whether `password` follows the whole rule.
  pub fn is_strong(password: &str) -> bool {
      long_enough(password) && has_lowercase(password) && has_capital(password) && has_digit(password)
  }
  RS
  cargo build
```

````mistakes
- **Splitting too little.** A piece named with "and" is two pieces. Each part on its own is easier to write, to check and to reuse.
- **Building from the top and checking only at the end.** When the whole report is wrong, the bug could be in any piece. Check each leaf with its own examples before using it.
- **Calling a piece that has not been written, not even as a stub.** The compiler cannot find it:

  ```console
  $ cargo run
     Compiling report v0.1.0 (/home/learner/lab/problem-solving/report)
  error[E0425]: cannot find function `letter` in this scope
    --> src/main.rs:21:50
     |
  21 |     format!("{:<6}{:>4}  {}", student.name, avg, letter(avg))
     |                                                  ^^^^^^ not found in this scope

  For more information about this error, try `rustc --explain E0425`.
  error: could not compile `report` (bin "report") due to 1 previous error
  ```

  Write its signature with a `todo!` body first, and the rest of the program builds.
- **Handing a piece the whole thing instead of lending it.** `average` takes a slice, `&[u32]`, and a `Vec` passed without `&` is not one:

  ```console
  $ cargo run
     Compiling report v0.1.0 (/home/learner/lab/problem-solving/report)
  error[E0308]: mismatched types
    --> src/main.rs:33:23
     |
  33 |     let avg = average(student.marks);
     |               ------- ^^^^^^^^^^^^^ expected `&[u32]`, found `Vec<u32>`
     |               |
     |               arguments to this function are incorrect
     |
     = note: expected reference `&[u32]`
                   found struct `Vec<u32>`
  note: function defined here
    --> src/main.rs:7:4
     |
   7 | fn average(marks: &[u32]) -> u32 {
     |    ^^^^^^^ -------------
  help: consider borrowing here
     |
  33 |     let avg = average(&student.marks);
     |                       +

  For more information about this error, try `rustc --explain E0308`.
  error: could not compile `report` (bin "report") due to 1 previous error
  ```

- **Mixing a `usize` length with `u32` marks.** `len()` is always a `usize`, and Rust does not mix number types by itself:

  ```console
  $ cargo run
     Compiling report v0.1.0 (/home/learner/lab/problem-solving/report)
  error[E0308]: mismatched types
    --> src/main.rs:15:13
     |
  15 |     total / marks.len()
     |             ^^^^^^^^^^^ expected `u32`, found `usize`

  error[E0277]: cannot divide `u32` by `usize`
    --> src/main.rs:15:11
     |
  15 |     total / marks.len()
     |           ^ no implementation for `u32 / usize`
     |
     = help: the trait `Div<usize>` is not implemented for `u32`
     = help: the following other types implement trait `Div<Rhs>`:
               `&u32` implements `Div<u32>`
               `&u32` implements `Div`
               `u32` implements `Div<&u32>`
               `u32` implements `Div<NonZero<u32>>`
               `u32` implements `Div`

  Some errors have detailed explanations: E0277, E0308.
  For more information about an error, try `rustc --explain E0277`.
  error: could not compile `report` (bin "report") due to 2 previous errors
  ```

  Both errors are the same mistake; `marks.len() as u32` fixes both.
- **Leaving a stub in.** A `todo!` builds, so it is easy to forget, and the program panics with `not yet implemented` the first time it reaches it. Search the file for `todo!` before you call it done.
````

## Words from this lesson

- **decomposition**: splitting a problem into smaller problems, each solved on its own.
- **problem tree**: a drawing of a problem with the smaller problems it needs underneath it.
- **piece**: one small problem in the tree, usually one function.
- **leaf**: a piece with nothing under it, which needs no other piece.
- **stub**: a function with its signature and a placeholder body, `todo!()`, standing in until it is written.
- **top-down design**: writing the big picture first, calling pieces as if they existed.
- **wishful thinking**: another name for top-down design: write the call you wish you had, then write it.
- **bottom-up building**: filling in and checking the leaves first, then the pieces that use them.
