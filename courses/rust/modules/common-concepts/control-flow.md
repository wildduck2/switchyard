---
id: control-flow
title: Control flow
summary: "Branch with `if`, which is an expression with a value, and repeat with Rust's four loops: `loop`, which can return a value with `break`; `while`; `for`, over arrays and ranges; and the labeled block. Labels pick which loop a `break` or `continue` leaves, and rustc's errors show what each construct accepts."
minutes: 35
objectives:
  - Branch with `if`, `else if` and `else`, and use `if` as an expression whose arms have one type
  - Repeat with `loop`, `while` and `for`, and pick the one that fits
  - Return a value from a `loop` with `break`, and say why `while` and `for` cannot
  - Leave or continue an outer loop with a label, and leave a labeled block early with a value
sources:
  - title: The Rust Programming Language, Control Flow
    url: https://doc.rust-lang.org/book/ch03-05-control-flow.html
  - title: The Rust Reference, Loops and other breakable expressions
    url: https://doc.rust-lang.org/reference/expressions/loop-expr.html
resources:
  - title: Rust By Example, Flow of Control
    url: https://doc.rust-lang.org/rust-by-example/flow_control.html
    kind: guide
    note: Short runnable examples of `if`, `loop`, `while` and `for`, with nesting and labels.
  - title: Struct std::ops::Range
    url: https://doc.rust-lang.org/std/ops/struct.Range.html
    kind: reference
    note: "What `a..b` is, and the methods a range has, such as `rev`, `step_by` and `contains`."
---

## `if` expressions

"An `if` expression allows you to branch your code depending on conditions." This lesson's packages are under `~/lab/flow`, starting with the Book's `branches`:

```console runnable
$ cd /home/learner/lab/flow
$ cargo new branches
    Creating binary (application) `branches` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd branches
$ cat src/main.rs
fn main() {
    let number = 3;

    if number < 5 {
        println!("condition was true");
    } else {
        println!("condition was false");
    }
}
$ cargo run -q
condition was true
$ sed -i 's/let number = 3;/let number = 7;/' src/main.rs && cargo run -q
condition was false
```

- `if`, a condition, and a block in curly brackets that runs when the condition is `true`. The blocks of an `if` "are sometimes called _arms_, just like the arms in `match` expressions", the guessing game's.
- `else` and its block run when the condition is `false`. Without an `else`, a `false` condition skips the `if` and goes on to the code after it.
- The `sed` command changes `3` to `7`, and the other arm runs.

The condition "_must_ be a `bool`":

```console runnable
$ cat src/main.rs
fn main() {
    let number = 3;

    if number {
        println!("number was three");
    }
}
$ cargo build
   Compiling branches v0.1.0 (/home/learner/lab/flow/branches)
error[E0308]: mismatched types
 --> src/main.rs:4:8
  |
4 |     if number {
  |        ^^^^^^ expected `bool`, found integer

For more information about this error, try `rustc --explain E0308`.
error: could not compile `branches` (bin "branches") due to 1 previous error
```

"Unlike languages such as Ruby and JavaScript, Rust will not automatically try to convert non-Boolean types to a Boolean." A number is not `true` or `false`; say what you mean with a comparison, `if number != 0`.

`else if` adds conditions, checked in order:

```console runnable
$ cat src/main.rs
fn main() {
    let number = 6;

    if number % 4 == 0 {
        println!("number is divisible by 4");
    } else if number % 3 == 0 {
        println!("number is divisible by 3");
    } else if number % 2 == 0 {
        println!("number is divisible by 2");
    } else {
        println!("number is not divisible by 4, 3, or 2");
    }
}
$ cargo run -q
number is divisible by 3
```

6 is divisible by 3 and by 2, and only the first line prints: "Rust only executes the block for the first `true` condition, and once it finds one, it doesn’t even check the rest." A long chain of `else if` is often clearer as a `match`, which [[enums-and-patterns]] covers.

### `if` has a value

"Because `if` is an expression, we can use it on the right side of a `let` statement to assign the outcome to a variable":

```console runnable
$ cat src/main.rs
fn main() {
    let condition = true;
    let number = if condition { 5 } else { 6 };

    println!("The value of number is: {number}");
}
$ cargo run -q
The value of number is: 5
```

Each arm is a block, and a block's value is its final expression, as in the Functions and comments lesson: `{ 5 }` is 5. Rust has no `? :` operator, since `if` already does its job. The arms must agree on a type:

```console runnable
$ cat src/main.rs
fn main() {
    let condition = true;

    let number = if condition { 5 } else { "six" };

    println!("The value of number is: {number}");
}
$ cargo build
   Compiling branches v0.1.0 (/home/learner/lab/flow/branches)
error[E0308]: `if` and `else` have incompatible types
 --> src/main.rs:4:44
  |
4 |     let number = if condition { 5 } else { "six" };
  |                                 -          ^^^^^ expected integer, found `&str`
  |                                 |
  |                                 expected because of this

For more information about this error, try `rustc --explain E0308`.
error: could not compile `branches` (bin "branches") due to 1 previous error
```

[E0308](https://doc.rust-lang.org/error_codes/E0308.html) again, with "`if` and `else` have incompatible types": the first arm made the type an integer, and `"six"` is a `&str`. The type of a variable cannot depend on which arm runs: "variables must have a single type, and Rust needs to know definitively at compile time what type the `number` variable is." An `if` without an `else` fails for the same reason:

```console runnable
$ cat src/main.rs
fn main() {
    let condition = true;

    let number = if condition { 5 };

    println!("The value of number is: {number}");
}
$ cargo build
   Compiling branches v0.1.0 (/home/learner/lab/flow/branches)
error[E0317]: `if` may be missing an `else` clause
 --> src/main.rs:4:18
  |
4 |     let number = if condition { 5 };
  |                  ^^^^^^^^^^^^^^^-^^
  |                  |              |
  |                  |              found here
  |                  expected integer, found `()`
  |
  = note: `if` expressions without `else` evaluate to `()`
  = help: consider adding an `else` block that evaluates to the expected type

For more information about this error, try `rustc --explain E0317`.
error: could not compile `branches` (bin "branches") due to 1 previous error
```

[E0317](https://doc.rust-lang.org/error_codes/E0317.html): when `condition` is `false`, there is no arm to run, and "`if` expressions without `else` evaluate to `()`". An `if` used for its value needs an `else`.

## Four loops

"Rust supports four loop expressions", the Reference says:

- "A `loop` expression denotes an infinite loop."
- "A `while` expression loops until a predicate is false."
- "A `for` expression extracts values from an iterator, looping until the iterator is empty."
- "A labeled block expression runs a loop exactly once, but allows exiting the loop early with `break`."

### `loop`

"The `loop` keyword tells Rust to execute a block of code over and over again either forever or until you explicitly tell it to stop."

```console runnable
$ cd /home/learner/lab/flow
$ cargo new loops
    Creating binary (application) `loops` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd loops
$ cat src/main.rs
fn main() {
    loop {
        println!("again!");
    }
}
$ cargo build -q
$ timeout -s INT 1 cargo run -q | tail -3
again!
again!
again!
```

This program never stops by itself. In a terminal, <kbd>Ctrl</kbd>+<kbd>C</kbd> stops it; here `timeout -s INT 1` sends the same signal, SIGINT, after one second, and `tail -3` keeps the last three of the many lines it printed. The program is built first so that the second counts from its start, not from the compiler's.

A loop is stopped from inside with `break`, as the guessing game did when the guess was right, and `continue` skips the rest of one turn of the loop and starts the next. A `loop` can also hand a value out: write it after `break`.

```console runnable
$ cat src/main.rs
fn main() {
    let mut counter = 0;

    let result = loop {
        counter += 1;

        if counter == 10 {
            break counter * 2;
        }
    };

    println!("The result is {result}");
}
$ cargo run -q
The result is 20
```

`break counter * 2` ends the loop, and the loop's value, 20, goes into `result`. The semicolon after the loop's closing bracket ends the `let` statement. "One of the uses of a `loop` is to retry an operation you know might fail", and keep its result.

`return` inside a loop leaves the whole function, not only the loop: "While `break` only exits the current loop, `return` always exits the current function."

### Loop labels

"If you have loops within loops, `break` and `continue` apply to the innermost loop at that point." A **label**, a name that starts with a single quote, picks another one:

```console runnable
$ cat src/main.rs
fn main() {
    let mut count = 0;
    'counting_up: loop {
        println!("count = {count}");
        let mut remaining = 10;

        loop {
            println!("remaining = {remaining}");
            if remaining == 9 {
                break;
            }
            if count == 2 {
                break 'counting_up;
            }
            remaining -= 1;
        }

        count += 1;
    }
    println!("End count = {count}");
}
$ cargo run -q
count = 0
remaining = 10
remaining = 9
count = 1
remaining = 10
remaining = 9
count = 2
remaining = 10
End count = 2
```

The outer loop is labeled `'counting_up`. The plain `break` leaves the inner loop when `remaining` is 9, and the outer loop goes on; `break 'counting_up` leaves both when `count` reaches 2. A misspelled label is an error, and rustc suggests the label it can see:

```console runnable
$ cat src/main.rs
fn main() {
    let mut count = 0;
    'outer: loop {
        count += 1;
        if count == 3 {
            break 'outr;
        }
    }
    println!("{count}");
}
$ cargo build
   Compiling loops v0.1.0 (/home/learner/lab/flow/loops)
error[E0426]: use of undeclared label `'outr`
 --> src/main.rs:6:19
  |
3 |     'outer: loop {
  |     ------ a label with a similar name is reachable
...
6 |             break 'outr;
  |                   ^^^^^
  |                   |
  |                   undeclared label `'outr`
  |                   help: try using similarly named label: `'outer`

warning: unused label
 --> src/main.rs:3:5
  |
3 |     'outer: loop {
  |     ^^^^^^
  |
  = note: `#[warn(unused_labels)]` (part of `#[warn(unused)]`) on by default

warning: unreachable statement
 --> src/main.rs:9:5
  |
3 | /     'outer: loop {
4 | |         count += 1;
5 | |         if count == 3 {
6 | |             break 'outr;
7 | |         }
8 | |     }
  | |_____- any code following this expression is unreachable
9 |       println!("{count}");
  |       ^^^^^^^^^^^^^^^^^^^ unreachable statement
  |
  = note: `#[warn(unreachable_code)]` (part of `#[warn(unused)]`) on by default

For more information about this error, try `rustc --explain E0426`.
warning: `loops` (bin "loops") generated 2 warnings
error: could not compile `loops` (bin "loops") due to 1 previous error; 2 warnings emitted
```

[E0426](https://doc.rust-lang.org/error_codes/E0426.html), with two warnings that follow from it: the label `'outer` is never used, since nothing names it correctly, and with no working `break`, the loop never ends, so the `println!` after it can never run.

### `while`

A loop that checks a condition before each turn is so common that it has its own keyword:

```console runnable
$ cat src/main.rs
fn main() {
    let mut number = 3;

    while number != 0 {
        println!("{number}!");

        number -= 1;
    }

    println!("LIFTOFF!!!");
}
$ cargo run -q
3!
2!
1!
LIFTOFF!!!
```

"While a condition evaluates to `true`, the code runs; otherwise, it exits the loop." `while` can walk through an array by its indexes:

```console runnable
$ cat src/main.rs
fn main() {
    let a = [10, 20, 30, 40, 50];
    let mut index = 0;

    while index < 5 {
        println!("the value is: {}", a[index]);

        index += 1;
    }
}
$ cargo run -q
the value is: 10
the value is: 20
the value is: 30
the value is: 40
the value is: 50
```

It works, but "this approach is error-prone; we could cause the program to panic if the index value or test condition is incorrect", such as an array shortened to four elements with the condition left at `index < 5`. "It’s also slow, because the compiler adds runtime code to perform the conditional check of whether the index is within the bounds of the array on every iteration through the loop."

### `for`

`for` takes each element in turn, with no index to get wrong:

```console runnable
$ cat src/main.rs
fn main() {
    let a = [10, 20, 30, 40, 50];

    for element in a {
        println!("the value is: {element}");
    }
}
$ cargo run -q
the value is: 10
the value is: 20
the value is: 30
the value is: 40
the value is: 50
```

"The safety and conciseness of `for` loops make them the most commonly used loop construct in Rust." To repeat something a number of times, loop over a **range**:

```console runnable
$ cat src/main.rs
fn main() {
    for number in (1..4).rev() {
        println!("{number}!");
    }
    println!("LIFTOFF!!!");
}
$ cargo run -q
3!
2!
1!
LIFTOFF!!!
```

`1..4` counts 1, 2 and 3: a range includes its start and stops before its end. `rev` reverses it. Ranges and the other things a `for` can loop over have more ways to shape the loop:

```console runnable
$ cat src/main.rs
fn main() {
    for i in 0..3 {
        print!(" {i}");
    }
    println!();
    for i in 0..=3 {
        print!(" {i}");
    }
    println!();
    for i in (0..10).step_by(3) {
        print!(" {i}");
    }
    println!();
    let a = [10, 20, 30];
    for (i, x) in a.into_iter().enumerate() {
        print!(" {i}:{x}");
    }
    println!();
    for c in "hello".chars().rev() {
        print!("{c}");
    }
    println!();
}
$ cargo run -q
 0 1 2
 0 1 2 3
 0 3 6 9
 0:10 1:20 2:30
olleh
```

- `0..3` is 0, 1 and 2; `0..=3`, with `=`, includes the 3.
- `step_by(3)` takes every third number.
- `enumerate()` numbers the elements from 0, so each turn gets a pair, an index and an element, which the pattern `(i, x)` takes apart as in the Compound types lesson. `a.into_iter()` turns the array into an **iterator**, the thing `enumerate` works on.
- `"hello".chars()` loops over the characters of a string, and `rev` again turns them around.
- `print!` is `println!` without the newline, so each loop prints one line, ended by the empty `println!()`.

[[closures-and-iterators]] explains what a `for` loop calls behind the scenes, and every method like `rev`, `step_by` and `enumerate`.

`continue` skips to the next turn, and with a label, to the next turn of an outer loop:

```console runnable
$ cat src/main.rs
fn main() {
    for n in 1..=10 {
        if n % 3 == 0 {
            continue;
        }
        print!(" {n}");
    }
    println!();

    'rows: for row in 1..=3 {
        for col in 1..=3 {
            if col > row {
                continue 'rows;
            }
            print!(" {row}{col}");
        }
    }
    println!();
}
$ cargo run -q
 1 2 4 5 7 8 10
 11 21 22 31 32 33
```

The first loop skips the multiples of 3. In the second, `continue 'rows` ends a row as soon as the column passes the row number, so row 1 prints one pair, row 2 two and row 3 three.

## `break` with a value: `loop` and labeled blocks only

"Only `loop` and labeled block expressions support evaluation to non-trivial values." A `while` loop's value is always `()`:

```console runnable
$ cat src/main.rs
fn main() {
    let mut n = 0;
    let found = while n < 10 {
        n += 1;
        if n * n > 50 {
            break n;
        }
    };
    println!("{found:?}");
}
$ cargo build
   Compiling loops v0.1.0 (/home/learner/lab/flow/loops)
error[E0571]: `break` with value from a `while` loop
 --> src/main.rs:6:13
  |
3 |     let found = while n < 10 {
  |                 ------------ you can't `break` with a value in a `while` loop
...
6 |             break n;
  |             ^^^^^^^ can only break with a value inside `loop` or breakable block
  |
help: use `break` on its own without a value inside this `while` loop
  |
6 -             break n;
6 +             break;
  |

For more information about this error, try `rustc --explain E0571`.
error: could not compile `loops` (bin "loops") due to 1 previous error
```

[E0571](https://doc.rust-lang.org/error_codes/E0571.html): a `while` loop can end because its condition became `false`, and then no `break` ran to give it a value, so a `break` in it cannot carry one. The help removes the value; to keep it, turn the loop into a `loop`, where every way out goes through a `break`:

```console runnable
$ cat src/main.rs
fn main() {
    let mut n = 0;
    let found = loop {
        n += 1;
        if n * n > 50 {
            break n;
        }
    };
    println!("{found}");
}
$ cargo run -q
8
```

8 is the first number whose square passes 50. A `for` loop is like `while` here: it ends when its elements run out, so its value is `()` too.

The fourth kind, the **labeled block**, is a block with a label: it runs once, and `break 'label value` leaves it early with a value, while reaching the end gives the block's final expression:

```console runnable
$ cat src/main.rs
fn main() {
    for n in [-7, 42, 9] {
        let kind = 'check: {
            if n < 0 {
                break 'check "negative";
            }
            if n % 2 == 0 {
                break 'check "even";
            }
            "odd"
        };
        println!("{n} is {kind}");
    }
}
$ cargo run -q
-7 is negative
42 is even
9 is odd
```

The two `break 'check` lines return early, each with its own answer, and the final `"odd"` is the answer when neither did. A `break` inside a labeled block must name a label: a plain `break` there is error [E0695](https://doc.rust-lang.org/error_codes/E0695.html), even inside a loop, so that it is never unclear which one it leaves.

## Check yourself

```quiz
id: if-condition
question: "`let number = 3;` and then `if number { … }`. What does rustc say?"
options:
  - text: "E0308, expected `bool`, found integer"
    correct: true
  - text: Nothing; any number other than 0 counts as true
    why: That is C's and JavaScript's rule. Rust never converts a number to a `bool` by itself.
  - text: It builds, and the block never runs
    why: The condition must be a `bool`, or the program does not build.
explain: "Compare instead: `if number != 0`."
```

```quiz
id: else-if-order
question: "`number` is 6. The chain checks `number % 4 == 0`, then `number % 3 == 0`, then `number % 2 == 0`. Which arms run?"
options:
  - text: Only the `% 3` arm
    correct: true
  - text: The `% 3` and the `% 2` arms
    why: Rust runs the first arm whose condition is `true` and skips the rest of the chain.
  - text: The `else` arm
    why: "6 % 3 is 0, so a condition is `true` before the `else`."
explain: An `else if` chain runs at most one arm, the first whose condition is `true`.
```

```quiz
id: if-arms
question: "Why does `let number = if condition { 5 } else { \"six\" };` not build?"
options:
  - text: The arms have different types, and `number` must have one type, known when the program is compiled
    correct: true
  - text: "`if` cannot be used on the right side of `let`"
    why: "`if` is an expression; `let number = if condition { 5 } else { 6 };` works."
  - text: "The arms need semicolons"
    why: "A semicolon would turn `5` into a statement, and the arm's value into `()`."
explain: "E0308, \"`if` and `else` have incompatible types\"."
```

```quiz
id: if-without-else
question: "`let number = if condition { 5 };` What does rustc say?"
options:
  - text: "E0317: `if` may be missing an `else` clause"
    correct: true
  - text: Nothing; `number` is 5 or uninitialized
    why: A variable always has a value of its type. Without an `else`, a `false` condition would give `()`.
  - text: Nothing; `number` is 5 or 0
    why: Rust has no default value to fall back on.
explain: "\"`if` expressions without `else` evaluate to `()`\", and `()` is not an integer."
```

```quiz
id: loop-value
question: "`let result = loop { counter += 1; if counter == 10 { break counter * 2; } };` with `counter` starting at 0. What is `result`?"
options:
  - text: "20"
    correct: true
  - text: "10"
    why: "`break` hands out `counter * 2`, the expression after it."
  - text: "`()`"
    why: "A `loop` takes the value its `break` gives."
explain: "`break value` ends a `loop` and makes `value` the loop's value."
```

```quiz
id: while-value
question: "Why can a `while` loop not `break` with a value?"
options:
  - text: It can also end because its condition became `false`, and then there would be no value
    correct: true
  - text: "`while` loops cannot contain `break` at all"
    why: "A plain `break` is fine in a `while`; only `break` with a value is E0571."
  - text: It is allowed, but only for `bool` values
    why: The type does not matter. Use `loop` to get a value out.
explain: "A `while` loop's value is always `()`. `loop` and labeled blocks are the two that can have another."
```

```quiz
id: inner-break
question: "In two nested loops, which loop does a `break` with no label leave?"
options:
  - text: The innermost loop it is in
    correct: true
  - text: Both loops
    why: "Leaving both takes a label on the outer loop and `break 'label`."
  - text: The outermost loop
    why: "`break` and `continue` apply to the innermost loop, unless they name a label."
explain: "Label the outer loop, `'outer: loop { … }`, and leave it with `break 'outer`."
```

```quiz
id: range-end
question: "What does `for n in 1..4 { print!(\" {n}\"); }` print?"
options:
  - text: "` 1 2 3`"
    correct: true
  - text: "` 1 2 3 4`"
    why: "A range stops before its end. `1..=4` includes the 4."
  - text: "` 0 1 2 3`"
    why: The range starts at its first number, 1.
explain: "`a..b` runs from `a` up to, but not including, `b`; `a..=b` includes `b`."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their packages in `~/lab/flow`, if they are not there: `parity`, `countdown` and `readings`.

```task
id: fix-parity
title: Odd or even
goal: |
  `~/lab/flow/parity` should say whether each number from 1 to 6 is odd or even, but it does not build. Fix its condition so that it prints `1 is odd`, `2 is even`, and so on to `6 is even`, with no warnings.
hints:
  - "An `if` condition must be a `bool`, and `number % 2` is a number."
  - "The remainder of an odd number divided by 2 is 1."
folder: /home/learner/lab/flow/parity
setup: |
  @include shared/flow.sh
checks:
  - name: The program prints odd and even for 1 to 6
    run: sy-run /home/learner/lab/flow/parity
    expect: |-
      1 is odd
      2 is even
      3 is odd
      4 is even
      5 is odd
      6 is even
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/flow/parity
    expect: no warnings
solution: |
  cd /home/learner/lab/flow/parity
  sed -i 's/if number % 2 {/if number % 2 == 1 {/' src/main.rs
  cargo run
```

```task
id: countdown-for
title: A countdown with for
goal: |
  `~/lab/flow/countdown` counts down from 5 with a `while` loop and a `mut` variable. Rewrite it with a `for` loop over a range, with no `while` and no `mut` left, so that it still prints `5!`, `4!`, `3!`, `2!` and `1!` on their own lines, then `LIFTOFF!!!`, with no warnings.
hints:
  - "A range counts up and stops before its end: `1..6`, or `1..=5`."
  - "`rev()` turns a range around: `(1..=5).rev()`."
folder: /home/learner/lab/flow/countdown
setup: |
  @include shared/flow.sh
checks:
  - name: The program counts down from 5 and prints LIFTOFF!!!
    run: sy-run /home/learner/lab/flow/countdown
    expect: |-
      5!
      4!
      3!
      2!
      1!
      LIFTOFF!!!
  - name: src/main.rs has a for loop, and no while or mut
    run: |
      grep -c -E '^[[:space:]]*for ' /home/learner/lab/flow/countdown/src/main.rs
      grep -c -w -E 'while|mut' /home/learner/lab/flow/countdown/src/main.rs
    expect: |-
      1
      0
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/flow/countdown
    expect: no warnings
solution: |
  cd /home/learner/lab/flow/countdown
  cat > src/main.rs <<'RS'
  fn main() {
      for number in (1..=5).rev() {
          println!("{number}!");
      }
      println!("LIFTOFF!!!");
  }
  RS
  cargo run
```

```task
id: stop-at-bad-reading
title: Stop at the first bad reading
goal: |
  `~/lab/flow/readings` adds up a sensor's hourly readings, day by day, and should stop at the first negative reading, a sensor failure. It reports the failure, but then goes on adding the following days. Make it stop adding entirely at the first bad reading, so that it prints `bad reading on day 1, hour 1` and then `total before the bad reading: 52`, with no warnings.
hints:
  - "A plain `break` leaves only the loop it is in, the inner one."
  - "Give the outer loop a label, `'days: for …`, and leave it with `break 'days;`."
folder: /home/learner/lab/flow/readings
setup: |
  @include shared/flow.sh
checks:
  - name: The program stops at the bad reading with a total of 52
    run: sy-run /home/learner/lab/flow/readings
    expect: |-
      bad reading on day 1, hour 1
      total before the bad reading: 52
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/flow/readings
    expect: no warnings
solution: |
  cd /home/learner/lab/flow/readings
  sed -i "s/    for (day, hours)/    'days: for (day, hours)/; s/break;/break 'days;/" src/main.rs
  cargo run
```

```exercise
id: fibonacci
title: Fibonacci numbers with a loop
prompt: |
  The Fibonacci numbers start 0, 1, and each one after is the sum of the two before: 0, 1, 1, 2, 3, 5, 8, 13 and so on, so `fib(0)` is 0, `fib(1)` is 1 and `fib(10)` is 55. Write both functions with a loop:

  - `fib(n)` returns the `n`th Fibonacci number, for any `n` from 0 to 93. `fib(93)` is the largest that fits in a `u64`, so the loop must not compute a number past the one it returns.
  - `checked_fib(n)` returns `Some` with the `n`th Fibonacci number, or `None` when it does not fit in a `u64`, from `n` = 94 on. It must never panic.

  The tests call `fib(93)`, which a function that calls itself twice for each number, `fib(n - 1) + fib(n - 2)`, would take far longer than the tests wait to compute; a loop computes it in 93 steps.
file: /home/learner/lab/flow/fib/src/lib.rs
lang: rust
starter: |
  /// The `n`th Fibonacci number, for `n` from 0 to 93.
  pub fn fib(n: u32) -> u64 {
      todo!("compute fib({n}) with a loop")
  }

  /// The `n`th Fibonacci number, or `None` when it does not fit in a `u64`.
  pub fn checked_fib(n: u32) -> Option<u64> {
      todo!("compute fib({n}) with a loop, and stop at the first overflow")
  }
before: |
  @include shared/lib.sh
  lib /home/learner/lab/flow/fib
checks:
  - name: fib gives the first numbers right
    run: |
      sy-test /home/learner/lab/flow/fib <<'RS'
      use fib::fib;
      #[test]
      fn first() { assert_eq!(fib(0), 0); assert_eq!(fib(1), 1); assert_eq!(fib(2), 1); assert_eq!(fib(3), 2); assert_eq!(fib(10), 55); }
      RS
    expect: ok
  - name: fib gives large numbers right, up to fib(93)
    run: |
      sy-test /home/learner/lab/flow/fib <<'RS'
      use fib::fib;
      #[test]
      fn large() { assert_eq!(fib(50), 12_586_269_025); assert_eq!(fib(93), 12_200_160_415_121_876_738); }
      RS
    expect: ok
  - name: checked_fib is Some up to 93 and None from 94
    run: |
      sy-test /home/learner/lab/flow/fib <<'RS'
      use fib::checked_fib;
      #[test]
      fn fits() { assert_eq!(checked_fib(0), Some(0)); assert_eq!(checked_fib(10), Some(55)); assert_eq!(checked_fib(93), Some(12_200_160_415_121_876_738)); }
      #[test]
      fn too_large() { assert_eq!(checked_fib(94), None); assert_eq!(checked_fib(1000), None); }
      RS
    expect: ok
solution: |
  /// The `n`th Fibonacci number, for `n` from 0 to 93.
  pub fn fib(n: u32) -> u64 {
      if n == 0 {
          return 0;
      }
      // a and b are two numbers in a row, starting with fib(0) and fib(1)
      let mut a: u64 = 0;
      let mut b: u64 = 1;
      for _ in 1..n {
          let next = a + b;
          a = b;
          b = next;
      }
      b
  }

  /// The `n`th Fibonacci number, or `None` when it does not fit in a `u64`.
  pub fn checked_fib(n: u32) -> Option<u64> {
      if n == 0 {
          return Some(0);
      }
      let mut a: u64 = 0;
      let mut b: u64 = 1;
      for _ in 1..n {
          let next = match a.checked_add(b) {
              Some(sum) => sum,
              None => return None,
          };
          a = b;
          b = next;
      }
      Some(b)
  }
```
