---
id: if-and-else
title: If and else
summary: "A program that does the same thing every time cannot react to what it finds. `if` runs a block of code only when a condition is true, and `else` gives the program something else to do when it is false."
minutes: 25
objectives:
  - Run a block of code only when a condition is true, with `if`
  - Give the false case its own block with `else`
  - Say why a condition in Rust must be a `bool`, and read the error when it is not
  - Trace which lines of a program with `if` and `else` run for a given value
sources:
  - title: The Rust Programming Language, Control Flow
    url: https://doc.rust-lang.org/book/ch03-05-control-flow.html
  - title: The Rust Reference, if expressions
    url: https://doc.rust-lang.org/reference/expressions/if-expr.html
resources:
  - title: Rust by Example, if/else
    url: https://doc.rust-lang.org/rust-by-example/flow_control/if_else.html
    kind: guide
    note: A short example of `if` and `else` that you can edit and run in the browser.
  - title: Error code E0308
    url: https://doc.rust-lang.org/error_codes/E0308.html
    kind: reference
    note: "The long explanation of \"mismatched types\", the error a condition that is not true or false gives."
---

## A program that reacts

A thermostat on the wall checks the room every few minutes. When the room is colder than 18 degrees, it
turns the heating on; when it is not, it leaves the heating alone. Every program you have written so far
ran each of its lines once, from top to bottom, the same way every time. A thermostat cannot work like
that: it has to look at a value and then choose what to do.

Choosing what to do is called making a **decision**. This lesson teaches the first and most common way to
write one, in Rust and in nearly every other language: `if` and `else`.

## The idea: a question with a yes or no answer

A decision starts with a **condition**: a question whose answer is either true or false. "Is the room
colder than 18 degrees?" is a condition. In a program, a condition is a `bool` value, the type you met
in [[values-and-types]], and you usually make it with a comparison from [[expressions-and-operators]],
such as `temperature < 18`.

The program asks the question, and the answer sends it down one of two paths. Each path is called a
**branch**, because the program splits like a branch of a tree:

```text
             let temperature = 15
                      |
                      v
           is temperature < 18 ?
            /                 \
         true                 false
          |                     |
   print "Too cold:             |
    heating on."                |
           \                   /
            v                 v
            print "Check done."
```

When the answer is true, the program runs the extra step on the left. When it is false, it skips that
step. Either way, both paths meet again and the program carries on with "Check done.".

## `if` in Rust

Make a project for this lesson's examples. `mkdir -p` makes the folder, and says nothing if it is
already there:

```console runnable
$ mkdir -p ~/lab/decisions
$ cd ~/lab/decisions
$ cargo new branches
    Creating binary (application) `branches` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd branches
```

Open `src/main.rs` in the editor, replace what is in it with this program, and save:

```rust
fn main() {
    let temperature = 15;
    println!("The room is {temperature} degrees.");

    if temperature < 18 {
        println!("Too cold: heating on.");
    }

    println!("Check done.");
}
```

```console runnable
$ cargo run
   Compiling branches v0.1.0 (/home/learner/lab/decisions/branches)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/branches`
The room is 15 degrees.
Too cold: heating on.
Check done.
```

The first three lines are Cargo's, as in [[what-programming-is]]: it compiled the program, finished, and
started it. The last three are the program's own. Here is what each part of the new code does:

- `if` is a **keyword**, like `let` in [[variables-and-state]]: a word Rust keeps for its own meaning, so
  you cannot use it as a variable's name. It says "a decision starts here".
- `temperature < 18` is the condition. Rust works it out first: 15 is less than 18, so it is `true`.
- `{` and `}` mark a **block**, as in [[expressions-and-operators]]: the lines between a pair of curly
  brackets. The block after the condition runs only when the condition is `true`. Here it holds one line,
  but it can hold as many as you like.
- After the block's `}`, the program goes on with the next line, `println!("Check done.");`, whatever the
  answer was.

The lines inside the block are pushed four spaces to the right. That is **indentation**, as in
[[what-programming-is]], and it is for people: it shows at a glance which lines belong to the `if`. Rust
itself goes by the curly brackets.

Now change `15` to `21` in the line `let temperature = 15;`, save, and run it again:

```console runnable
$ cargo run
   Compiling branches v0.1.0 (/home/learner/lab/decisions/branches)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/branches`
The room is 21 degrees.
Check done.
```

`21 < 18` is `false`, so the block was skipped and "Too cold: heating on." never printed. The same
program now behaves differently, because its data changed. That is the whole point of a decision.

## `else`: the other path

Often the false answer needs its own work too. A card machine in a shop takes the payment when there is
enough money in the account, and declines it when there is not. `else` gives the false case a block of
its own. Replace `src/main.rs` with:

```rust
fn main() {
    let mut balance = 120;
    let price = 45;

    if price <= balance {
        balance = balance - price;
        println!("Paid {price}. Balance left: {balance}.");
    } else {
        println!("Declined: {price} is more than the balance of {balance}.");
    }

    println!("Have a nice day.");
}
```

```console runnable
$ cargo run
   Compiling branches v0.1.0 (/home/learner/lab/decisions/branches)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/branches`
Paid 45. Balance left: 75.
Have a nice day.
```

Change `45` to `200` and run it again:

```console runnable
$ cargo run
   Compiling branches v0.1.0 (/home/learner/lab/decisions/branches)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/branches`
Declined: 200 is more than the balance of 120.
Have a nice day.
```

- `else` comes straight after the `if` block's closing `}`, and its own block runs when the condition is
  `false`.
- **Exactly one** of the two blocks runs: never both, and never neither. The condition is either true or
  false, so one block always gets its turn.
- A block can do anything a program can: here the first one changes `balance`, which is why `balance` is
  `mut` (you met `mut` in [[variables-and-state]]). The balance changes only on the path where the payment
  goes through.
- `println!("Have a nice day.");` is outside both blocks, so it runs every time.

A state table, the tool from [[variables-and-state]], shows both runs side by side. Each row is a line of
the program, and each column is one run:

| Line | `price` is 45 | `price` is 200 |
| --- | --- | --- |
| `if price <= balance` | `45 <= 120` is `true` | `200 <= 120` is `false` |
| `balance = balance - price;` | runs: `balance` becomes 75 | skipped |
| `println!("Paid ...")` | prints `Paid 45. Balance left: 75.` | skipped |
| `println!("Declined: ...")` in the `else` block | skipped | prints `Declined: 200 is more than ...` |
| `println!("Have a nice day.");` | prints | prints |

## The condition must be true or false

Many languages let you write a number as a condition, and treat 0 as false and any other number as true.
Rust does not: a condition must be a `bool`. Put this in `src/main.rs`:

```rust
fn main() {
    let temperature = 15;

    if temperature {
        println!("Too cold: heating on.");
    }
}
```

```console runnable
$ cargo run
   Compiling branches v0.1.0 (/home/learner/lab/decisions/branches)
error[E0308]: mismatched types
 --> src/main.rs:4:8
  |
4 |     if temperature {
  |        ^^^^^^^^^^^ expected `bool`, found integer

For more information about this error, try `rustc --explain E0308`.
error: could not compile `branches` (bin "branches") due to 1 previous error
```

Read it from the top:

- `error[E0308]: mismatched types` says a value has a different type from the one Rust needs here.
  `E0308` is the error's code, which you can look up.
- `--> src/main.rs:4:8` is the place: the file, line 4, the eighth character on that line.
- The `^^^^^^^^^^^` marks `temperature`, and the message under it says what is wrong: Rust "expected
  `bool`", because `if` needs true or false, but "found integer", a whole number.

`15` is not an answer to a question, so say which question you mean: `if temperature < 18`, or
`if temperature != 0` if you really did mean "is it anything but zero?". Rust makes you write it out,
and the reader of your program never has to guess.

A close cousin of this mistake is writing `=` where you meant `==`. Change the condition to
`temperature = 18` and run it again:

```console runnable
$ cargo run
   Compiling branches v0.1.0 (/home/learner/lab/decisions/branches)
error[E0308]: mismatched types
 --> src/main.rs:4:8
  |
4 |     if temperature = 18 {
  |        ^^^^^^^^^^^^^^^^ expected `bool`, found `()`
  |
help: you might have meant to compare for equality
  |
4 |     if temperature == 18 {
  |                     +

For more information about this error, try `rustc --explain E0308`.
error: could not compile `branches` (bin "branches") due to 1 previous error
```

One `=` gives a variable a new value, as in [[variables-and-state]]; it does not ask a question, so its
result is `()`, the unit value from [[expressions-and-operators]], Rust's way of writing "no value at
all". The `help:` part shows the fix, with a `+` under the character to add: `==` asks "are these equal?".

## Check yourself

Each of these is a short program to trace by hand, the way a computer would: one line at a time, keeping
track of every variable.

````quiz
id: speed-limit
question: |
  What does this program print?

  ```rust
  fn main() {
      let speed = 50;
      let limit = 50;

      if speed > limit {
          println!("Slow down!");
      }
      println!("Drive on.");
  }
  ```
options:
  - text: "`Drive on.`"
    correct: true
  - text: "`Slow down!` and then `Drive on.`"
    why: "`50 > 50` is `false`: 50 is not more than itself. The block is skipped."
  - text: Nothing at all
    why: "`println!(\"Drive on.\");` is after the `if` block's `}`, so it runs whatever the answer was."
explain: "`>` means strictly greater. `speed >= limit` would be `true` here."
````

````quiz
id: card-declined
question: |
  What does this program print?

  ```rust
  fn main() {
      let mut balance = 30;
      let price = 45;

      if price <= balance {
          balance = balance - price;
          println!("paid");
      } else {
          println!("declined");
      }
      println!("balance: {balance}");
  }
  ```
options:
  - text: "`declined`, then `balance: 30`"
    correct: true
  - text: "`declined`, then `balance: -15`"
    why: "The subtraction is inside the `if` block, which did not run, so `balance` never changed."
  - text: "`paid`, then `balance: -15`"
    why: "`45 <= 30` is `false`, so the `else` block runs instead."
explain: "Only one block runs. The `else` block prints `declined` and changes nothing, so `balance` is still 30."
````

````quiz
id: library-book
question: |
  What does this program print?

  ```rust
  fn main() {
      let days_borrowed = 21;

      if days_borrowed > 21 {
          println!("The book is late.");
      } else {
          println!("The book is on time.");
      }

      if days_borrowed >= 21 {
          println!("Return it today.");
      }
  }
  ```
options:
  - text: "`The book is on time.`, then `Return it today.`"
    correct: true
  - text: "`The book is late.`, then `Return it today.`"
    why: "`21 > 21` is `false`, so the first decision takes its `else` block."
  - text: "Only `The book is on time.`"
    why: "The second `if` is a separate decision, and `21 >= 21` is `true`."
explain: "There are two decisions here, one after the other, and each is made on its own. `>` leaves 21 out; `>=` lets it in."
````

```quiz
id: number-as-condition
question: "`let items = 3;` and then `if items { println!(\"You have items.\"); }`. What happens when you run it?"
options:
  - text: "It does not build: error E0308, expected `bool`, found integer"
    correct: true
  - text: "It prints `You have items.`, since any number other than 0 counts as true"
    why: That is the rule in C and JavaScript. Rust never turns a number into true or false by itself.
  - text: It builds, and the block never runs
    why: The condition must be a `bool`, or the program does not build at all.
explain: "Ask the question you mean: `if items > 0`."
```

````mistakes Mistakes beginners make here
- **A number or text as the condition.** `if temperature {` stops the build with
  ```text
  error[E0308]: mismatched types
  4 |     if temperature {
    |        ^^^^^^^^^^^ expected `bool`, found integer
  ```
  Write the comparison you mean, such as `if temperature < 18`.
- **`=` instead of `==`.** `if temperature = 18 {` gives `` expected `bool`, found `()` ``, with
  `help: you might have meant to compare for equality`. One `=` changes a variable; two ask a question.
- **Leaving out the curly brackets.** Some languages let a one-line `if` go without them. Rust does not:
  ```text
  error: expected `{`, found `println`
  note: the `if` expression is missing a block after this condition
  ```
- **A condition after `else`.** `} else temperature >= 18 {` gives
  ```text
  error: expected `{`, found `temperature`
  6 |     } else temperature >= 18 {
    |       ---- ^^^^^^^^^^^
    |       |
    |       expected an `if` or a block after this `else`
  help: add an `if` if this is the condition of a chained `else if` statement
  ```
  `else` already means "when the condition was false", so it takes no condition of its own. The next
  lesson, on `else if`, is the help's suggestion.
- **Parentheses around the condition, out of habit from C or Java.** `if (temperature < 18) {` builds, but
  with ``warning: unnecessary parentheses around `if` condition`` and `help: remove these parentheses`.
- **Code you meant to run every time, put inside a block.** It then runs only on one path. Check the
  indentation: lines inside the block are pushed to the right, lines after it are not.
````

## Practice

A decision has to be right for every value, not only for the one written in the program. So the checks
in these tasks try your program with other values as well: they copy it, change the number in its `let`
line (such as `let temperature = 21;`), and run each copy. Keep that line in your program, with the same
name, and change the code around it. Values right at the edge, such as 18 for "below 18", are the ones
the checks care most about, because that is where mistakes hide.

The **Prepare the sandbox for this task** button makes each task's project in `~/lab/decisions`, if it
is not there already, so pressing it again never throws away your work. **Open in the editor** opens the
project in VS Code.

```task
id: heating-switch
title: Switch the heating on and off
goal: |
  `~/lab/decisions/heating` should print `heating on` when `temperature` is below 18, and `heating off` otherwise. Right now it has the comparison the wrong way round and prints nothing at all for a warm room. Fix the condition and add an `else`, so that it prints `heating off` for the 21 degrees in the program, with no warnings. Keep the line `let temperature = 21;`: the checks change its number to try other temperatures, 18 itself included.
hints:
  - "\"Below 18\" is `temperature < 18`. Is 18 itself below 18?"
  - "`else` goes straight after the `if` block's `}`, with a block of its own: `} else { println!(\"heating off\"); }`"
folder: /home/learner/lab/decisions/heating
setup: |
  @include shared/if-and-else.sh
checks:
  - name: With 21 degrees it prints heating off
    run: sy-run /home/learner/lab/decisions/heating
    expect: heating off
  - name: It is right for other temperatures, 18 included
    run: |
      @include shared/cases.sh
      cases /home/learner/lab/decisions/heating temperature=-5 temperature=0 temperature=17 temperature=18 temperature=19 temperature=30
    expect: |-
      when temperature is -5: heating on
      when temperature is 0: heating on
      when temperature is 17: heating on
      when temperature is 18: heating off
      when temperature is 19: heating off
      when temperature is 30: heating off
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/decisions/heating
    expect: no warnings
solution: |
  cd /home/learner/lab/decisions/heating
  cat > src/main.rs <<'RS'
  fn main() {
      let temperature = 21;

      if temperature < 18 {
          println!("heating on");
      } else {
          println!("heating off");
      }
  }
  RS
  cargo run
```

```task
id: pay-or-decline
title: Pay only when there is enough money
goal: |
  `~/lab/decisions/card_payment` takes the price off the balance every time, even when the balance is too small. Make it pay only when `price` is at most `balance`, and print `paid 20, balance 30` as it does now. When the price is more than the balance, it must change nothing and print `declined, balance 50` instead, with the balance it has. Keep the lines `let mut balance = 50;` and `let price = 20;`, since the checks change the price, and leave no warnings.
hints:
  - "\"At most\" is `<=`: a price equal to the balance can still be paid, and leaves 0."
  - "Move the subtraction and its `println!` into the `if` block, and give the `else` block its own `println!(\"declined, balance {balance}\");`."
folder: /home/learner/lab/decisions/card_payment
setup: |
  @include shared/if-and-else.sh
checks:
  - name: A price of 20 is paid
    run: sy-run /home/learner/lab/decisions/card_payment
    expect: paid 20, balance 30
  - name: It pays when it can and declines when it cannot
    run: |
      @include shared/cases.sh
      cases /home/learner/lab/decisions/card_payment price=20 price=49 price=50 price=51 price=80
    expect: |-
      when price is 20: paid 20, balance 30
      when price is 49: paid 49, balance 1
      when price is 50: paid 50, balance 0
      when price is 51: declined, balance 50
      when price is 80: declined, balance 50
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/decisions/card_payment
    expect: no warnings
solution: |
  cd /home/learner/lab/decisions/card_payment
  cat > src/main.rs <<'RS'
  fn main() {
      let mut balance = 50;
      let price = 20;

      if price <= balance {
          balance = balance - price;
          println!("paid {price}, balance {balance}");
      } else {
          println!("declined, balance {balance}");
      }
  }
  RS
  cargo run
```

## Words from this lesson

- **decision**: a place where a program looks at a value and chooses which code to run.
- **condition**: a question with a true or false answer, written as a `bool` value such as `temperature < 18`.
- **branch**: one of the paths a decision can send the program down.
- **`if`**: runs the block after its condition only when the condition is `true`.
- **`else`**: gives an `if` a second block, which runs when the condition is `false`.
- **block**: the lines between a pair of curly brackets, `{` and `}`, run together.
- **keyword**: a word Rust keeps for its own meaning, such as `if`, `else`, `let` and `fn`.
- **indentation**: the spaces that push the lines inside a block to the right, so people can see where it starts and ends.
