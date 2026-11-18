---
id: if-let-and-let-else
title: If let and let else
summary: "When only one case matters, a full match is more than you need. `if let` runs code when a value fits one pattern, `let else` takes a value out or leaves early, and `while let` repeats for as long as a pattern fits."
minutes: 30
objectives:
  - Run code for one pattern with `if let`, with or without an `else`
  - Take a value out of an `Option` with `let ... else`, leaving the function or loop when there is none
  - Repeat while a pattern fits with `while let`, such as popping a list until it is empty
sources:
  - title: The Rust Programming Language, Concise Control Flow with if let and let else
    url: https://doc.rust-lang.org/book/ch06-03-if-let.html
  - title: The Rust Reference, Let statements
    url: https://doc.rust-lang.org/reference/statements.html#let-statements
  - title: The Rust Reference, while let patterns
    url: https://doc.rust-lang.org/reference/expressions/loop-expr.html#while-let-patterns
resources:
  - title: The Rust Programming Language, Refutability
    url: https://doc.rust-lang.org/book/ch19-02-refutability.html
    kind: book
    note: "Why `let Some(x) = value;` is refused and `if let` is not: patterns that can fail and patterns that cannot."
---

## Only one case matters

A library prints a list of the books that are out on loan, with the name of each borrower. Books on the
shelf are not on that list at all. A `match` needs an arm for every case, so a `match` here would have an arm
for `None` that does nothing. A train company wants to add up the minutes lost to delays: only the delayed
trains count, and every other kind of departure would get an arm that does nothing.

Those empty arms are noise. Rust has shorter forms for "I only care about this one case".

## if let: one pattern, one block

`if let` is an `if` whose condition is a pattern: the block runs when the value fits the pattern, and the
pattern's bindings can be used inside it.

```text
  match borrower {                          if let Some(name) = borrower {
      Some(name) => println!(...),              println!(...);
      None => {}                            }
  }
```

Both do the same thing. Here is the match version in a program. Each loan is a tuple of a title and an
`Option<&str>`, the borrower's name if the book is out:

```rust
fn main() {
    let loans = [("Matilda", Some("Ana")), ("Dune", None), ("Emma", Some("Ben"))];
    for (title, borrower) in loans {
        match borrower {
            Some(name) => println!("{} is with {}", title, name),
            None => {}
        }
    }
}
```

```console
$ cargo run
   Compiling loans v0.1.0 (/home/learner/lab/enums-and-options/loans)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/loans`
Matilda is with Ana
Emma is with Ben
```

`None => {}` is an arm whose block is empty: for a book on the shelf, do nothing. With `if let`:

```rust
fn main() {
    let loans = [("Matilda", Some("Ana")), ("Dune", None), ("Emma", Some("Ben"))];
    for (title, borrower) in loans {
        if let Some(name) = borrower {
            println!("{} is with {}", title, name);
        }
    }
}
```

```console
$ cargo run
   Compiling loans v0.1.0 (/home/learner/lab/enums-and-options/loans)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/loans`
Matilda is with Ana
Emma is with Ben
```

Read `if let Some(name) = borrower` as "if `borrower` fits the pattern `Some(name)`". The pattern goes on the
left of a single `=`, and the value on the right, the same order as `let`. When it fits, `name` is the
borrower's name inside the block. When `borrower` is `None`, the block is skipped.

### if let with else

An `else` block runs when the pattern does not fit:

```rust
for (title, borrower) in loans {
    if let Some(name) = borrower {
        println!("{} is with {}", title, name);
    } else {
        println!("{} is on the shelf", title);
    }
}
```

```console
$ cargo run
   Compiling loans v0.1.0 (/home/learner/lab/enums-and-options/loans)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/loans`
Matilda is with Ana
Dune is on the shelf
Emma is with Ben
```

`name` exists only in the first block. In the `else` block there is no name to use, since the book has no
borrower.

### if let on your own enums

`if let` works with any pattern, not only `Some`. Here only delayed trains count:

```rust
enum Departure {
    OnTime,
    Delayed(u32),
    Cancelled,
}

fn main() {
    let board = [
        Departure::Delayed(5),
        Departure::OnTime,
        Departure::Cancelled,
        Departure::Delayed(20),
    ];
    let mut minutes_lost = 0;
    for departure in board {
        if let Departure::Delayed(minutes) = departure {
            minutes_lost += minutes;
        }
    }
    println!("minutes lost to delays: {}", minutes_lost);
}
```

```console
$ cargo run
   Compiling delays v0.1.0 (/home/learner/lab/enums-and-options/delays)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/delays`
minutes lost to delays: 25
```

```warning if let does not check every case
`if let` skips every value that does not fit, silently. That is what you want when the other cases truly do
not matter. When each case needs its own handling, use `match`, so the compiler checks that none is
forgotten, as in the last lesson.
```

## let else: get the value or leave

Often a function needs a value from an `Option` before it can do anything else, and when there is none, the
only sensible thing is to stop early. `let ... else` says that in one statement:

```rust
fn find_book(shelf: &[&str], wanted: &str) -> Option<usize> {
    for position in 0..shelf.len() {
        if shelf[position] == wanted {
            return Some(position);
        }
    }
    None
}

fn shelf_label(shelf: &[&str], wanted: &str) -> String {
    let Some(position) = find_book(shelf, wanted) else {
        return format!("{}: not in the library", wanted);
    };
    let row = position / 2 + 1;
    let slot = position % 2 + 1;
    format!("{}: row {}, slot {}", wanted, row, slot)
}

fn main() {
    let shelf = ["Matilda", "Dune", "Emma", "Ulysses"];
    println!("{}", shelf_label(&shelf, "Emma"));
    println!("{}", shelf_label(&shelf, "Ulysses"));
    println!("{}", shelf_label(&shelf, "Beloved"));
}
```

```console
$ cargo run
   Compiling labels v0.1.0 (/home/learner/lab/enums-and-options/labels)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/labels`
Emma: row 2, slot 1
Ulysses: row 2, slot 2
Beloved: not in the library
```

- `let Some(position) = find_book(shelf, wanted) else { ... };` tries the pattern `Some(position)` on the
  answer. If it fits, `position` is a plain `usize` for **the rest of the function**, not only inside a block.
- If it does not fit, the `else` block runs, and it must not carry on to the next line: here it returns a
  message from the function.
- The shelf has two books to a row, so position 2, `"Emma"`, is row 2 (2 / 2 + 1), slot 1 (2 % 2 + 1), using
  division and remainder from [[expressions-and-operators]].

The rest of the function reads as if the book were always found, because by then it has been. Checks like this
at the top of a function, each one leaving early when something is missing, are called **guard clauses**, and
they keep the main work from sinking into nested blocks.

### The else block must leave

After a `let ... else`, the code below uses `position`. If the `else` block could finish and fall through to
that code, `position` would not exist. So the block has to **diverge**: end in a way that never reaches the
next line, such as `return` from the function, `break` or `continue` in a loop, or a panic. A block that only
prints is refused:

```console
$ cargo build
   Compiling labels v0.1.0 (/home/learner/lab/enums-and-options/labels)
error[E0308]: `else` clause of `let...else` does not diverge
  --> src/main.rs:11:56
   |
11 |       let Some(position) = find_book(shelf, wanted) else {
   |  ________________________________________________________^
12 | |         println!("{}: not in the library", wanted);
13 | |     };
   | |_____^ expected `!`, found `()`
   |
   = note:   expected type `!`
           found unit type `()`
   = help: try adding a diverging expression, such as `return` or `panic!(..)`
   = help: ...or use `match` instead of `let...else`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `labels` (bin "labels") due to 1 previous error
```

`!` is Rust's name for "this never finishes normally", and `()` is the empty value a block of statements
gives. The help lists the ways out: add a `return`, or use a `match`.

A plain `let` with a pattern that might not fit, and no `else` at all, is refused too:

```console
$ cargo build
   Compiling labels v0.1.0 (/home/learner/lab/enums-and-options/labels)
error[E0005]: refutable pattern in local binding
  --> src/main.rs:11:9
   |
11 |     let Some(position) = find_book(shelf, wanted);
   |         ^^^^^^^^^^^^^^ pattern `None` not covered
   |
   = note: `let` bindings require an "irrefutable pattern", like a `struct` or an `enum` with only one variant
   = note: for more information, visit https://doc.rust-lang.org/book/ch19-02-refutability.html
   = note: the matched value is of type `Option<usize>`
help: you might want to use `let...else` to handle the variant that isn't matched
   |
11 |     let Some(position) = find_book(shelf, wanted) else { todo!() };
   |                                                   ++++++++++++++++

For more information about this error, try `rustc --explain E0005`.
error: could not compile `labels` (bin "labels") due to 1 previous error
```

A **refutable** pattern is one that can fail to fit: `Some(position)` does not fit `None`. A plain `let` needs
an **irrefutable** pattern, one that always fits, such as a single name or a tuple `(title, borrower)`. The
help adds the `else` that `let ... else` needs.

## while let: repeat while it fits

`while let` is a loop that runs as long as a value fits a pattern. It pairs well with `pop`, which gives
`Some(item)` until the vector is empty and then `None`:

```rust
fn main() {
    let mut returned = vec!["Matilda", "Dune", "Emma"];
    while let Some(title) = returned.pop() {
        println!("putting {} back on the shelf", title);
    }
    println!("books left on the cart: {}", returned.len());
}
```

```console
$ cargo run
   Compiling cart v0.1.0 (/home/learner/lab/enums-and-options/cart)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/cart`
putting Emma back on the shelf
putting Dune back on the shelf
putting Matilda back on the shelf
books left on the cart: 0
```

Each turn calls `returned.pop()`. While it gives `Some(title)`, the body runs with that title. The fourth call
gives `None`, the pattern does not fit, and the loop ends. `pop` takes from the end, so the last book put on
the cart comes off first.

```text
  returned          pop() gives       the loop
  [M, D, E]   -->   Some("Emma")      runs with "Emma"
  [M, D]      -->   Some("Dune")      runs with "Dune"
  [M]         -->   Some("Matilda")   runs with "Matilda"
  []          -->   None              stops
```

## Which one to use

| You want | Use |
| --- | --- |
| Different code for each case, all of them checked | `match` |
| Code for one case, nothing for the others | `if let` |
| Code for one case, and other code for all the rest | `if let ... else` |
| The value for the rest of the function, or leave | `let ... else` |
| To repeat while a value fits, such as popping until empty | `while let` |

## Check yourself

````quiz
id: predict-plates
question: |
  What does this program print?

  ```rust
  fn main() {
      let mut pile = vec!["blue", "red", "green"];
      pile.push("white");
      while let Some(plate) = pile.pop() {
          if plate == "red" {
              break;
          }
          println!("washing the {} plate", plate);
      }
      println!("plates left: {}", pile.len());
  }
  ```
options:
  - text: "`washing the white plate`, `washing the green plate`, `plates left: 1`"
    correct: true
  - text: "`washing the blue plate`, then `plates left: 2`"
    why: "`pop` takes from the end, and `push` put `white` at the end, so `white` comes off first."
  - text: "`washing the white plate`, `washing the green plate`, `plates left: 2`"
    why: "The red plate was popped before the `break`, so only blue is left."
  - text: "All four plates are washed, then `plates left: 0`"
    why: "The `break` leaves the loop as soon as the red plate comes off."
explain: "White and green are washed; red is taken off and the loop ends; blue stays on the pile."
````

````quiz
id: predict-deliveries
question: |
  What does this program print?

  ```rust
  fn main() {
      let deliveries = [Some(3), None, Some(5), None];
      let mut boxes = 0;
      let mut missed = 0;
      for delivery in deliveries {
          if let Some(count) = delivery {
              boxes += count;
          } else {
              missed += 1;
          }
      }
      println!("{} boxes, {} missed", boxes, missed);
  }
  ```
options:
  - text: "`8 boxes, 2 missed`"
    correct: true
  - text: "`2 boxes, 2 missed`"
    why: "`boxes += count` adds the number inside each `Some`, 3 and 5, not 1 for each delivery."
  - text: "`8 boxes, 0 missed`"
    why: "The `else` block runs for each `None`, and there are two."
explain: "The `Some` deliveries add 3 + 5 to `boxes`, and the two `None` ones each add 1 to `missed`."
````

```quiz
id: let-without-else
question: "`let Some(position) = find_book(&shelf, \"Emma\");` What does the compiler say?"
options:
  - text: "E0005, refutable pattern in local binding: `None` is not covered"
    correct: true
  - text: Nothing; `position` is the position, or the program panics if there is none
    why: "Rust never guesses what to do with `None`. A plain `let` needs a pattern that always fits."
  - text: Nothing; `position` is 0 when the book is missing
    why: "There is no made-up default. Add an `else` that leaves, or use `match`."
explain: "Write `let Some(position) = find_book(&shelf, \"Emma\") else { return ...; };`, as the compiler's help suggests."
```

```quiz
id: diverging-else
question: "Which `else` block is allowed after `let Some(price) = price_of(item)` inside a `for` loop?"
options:
  - text: "`else { println!(\"no price for {}\", item); continue; }`"
    correct: true
  - text: "`else { println!(\"no price for {}\", item); }`"
    why: "It would finish and carry on to the code that needs `price`. That is E0308, does not diverge."
  - text: "`else { 0 }`"
    why: "A `let ... else` has no default value; its `else` must leave. For a default, use `unwrap_or(0)`."
explain: "The `else` block must diverge: `continue`, `break`, `return` or a panic."
```

```quiz
id: if-let-or-match
question: "A function handles the four variants of `Payment` differently. Should it use `if let` or `match`?"
options:
  - text: "`match`, so the compiler checks that every variant is handled"
    correct: true
  - text: "Four `if let`s, one per variant"
    why: "It would work today, but a fifth variant added later would be skipped silently."
  - text: "`while let`"
    why: "`while let` repeats while a pattern fits. It is a loop, not a choice between cases."
explain: "`if let` is for one case that matters. When every case matters, `match` and its exhaustive check are the safer tool."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their packages in `~/lab/enums-and-options`,
if they are not there: `guest_list` and `print_queue`.

````task
id: guest-list
title: Not on the guest list
goal: |
  `~/lab/enums-and-options/guest_list` prints a seat for each guest at a dinner, but it does not build:
  `ticket_line` takes the seat out of an `Option` with a plain `let`, and Omar is not on the list. Keep the
  `let`, and give it an `else` that returns the text `NAME: not on the guest list`, so that the program prints:

  ```text
  Ana: seat 2
  Omar: not on the guest list
  Ben: seat 1
  ```

  with no warnings.
hints:
  - "Build first: E0005 and its help show where the `else` goes."
  - "`let Some(seat) = seat_of(guests, name) else { return format!(\"{}: not on the guest list\", name); };`"
folder: /home/learner/lab/enums-and-options/guest_list
setup: |
  @include shared/iflet.sh
checks:
  - name: Each guest gets a seat, and Omar a refusal
    run: sy-run /home/learner/lab/enums-and-options/guest_list
    expect: |-
      Ana: seat 2
      Omar: not on the guest list
      Ben: seat 1
  - name: ticket_line keeps the let, with an else
    run: grep -c -E 'let Some\(.*\) = .* else' /home/learner/lab/enums-and-options/guest_list/src/main.rs
    expect: "1"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/enums-and-options/guest_list
    expect: no warnings
solution: |
  cd /home/learner/lab/enums-and-options/guest_list
  cat > src/main.rs <<'RS'
  fn seat_of(guests: &[&str], name: &str) -> Option<usize> {
      for position in 0..guests.len() {
          if guests[position] == name {
              return Some(position);
          }
      }
      None
  }

  fn ticket_line(guests: &[&str], name: &str) -> String {
      let Some(seat) = seat_of(guests, name) else {
          return format!("{}: not on the guest list", name);
      };
      format!("{}: seat {}", name, seat + 1)
  }

  fn main() {
      let guests = ["Ben", "Ana", "Chen"];
      println!("{}", ticket_line(&guests, "Ana"));
      println!("{}", ticket_line(&guests, "Omar"));
      println!("{}", ticket_line(&guests, "Ben"));
  }
  RS
  cargo run
````

````task
id: print-queue
title: Empty the print queue
goal: |
  `~/lab/enums-and-options/print_queue` should print every job in a printer's queue, newest first, but it does
  not build: `jobs.pop()` gives an `Option`, and the program prints it as if it were the job's name. Rewrite
  the loop as a `while let`, so that the program prints:

  ```text
  printing ticket.pdf
  printing report.pdf
  printing photo.png
  printing letter.txt
  jobs left: 0
  ```

  with no warnings.
hints:
  - "`while let Some(job) = jobs.pop() { ... }` replaces both the `while` line and the `let job = jobs.pop();` line."
  - "Inside the loop, `job` is the name itself, a `&str`, which prints with `{}`."
folder: /home/learner/lab/enums-and-options/print_queue
setup: |
  @include shared/iflet.sh
checks:
  - name: Every job prints, newest first
    run: sy-run /home/learner/lab/enums-and-options/print_queue
    expect: |-
      printing ticket.pdf
      printing report.pdf
      printing photo.png
      printing letter.txt
      jobs left: 0
  - name: src/main.rs uses while let
    run: grep -c 'while let' /home/learner/lab/enums-and-options/print_queue/src/main.rs
    expect: "1"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/enums-and-options/print_queue
    expect: no warnings
solution: |
  cd /home/learner/lab/enums-and-options/print_queue
  cat > src/main.rs <<'RS'
  fn main() {
      let mut jobs = vec!["letter.txt", "photo.png", "report.pdf"];
      jobs.push("ticket.pdf");
      while let Some(job) = jobs.pop() {
          println!("printing {}", job);
      }
      println!("jobs left: {}", jobs.len());
  }
  RS
  cargo run
````

````mistakes
- **`==` instead of `=`.** `if let` takes a pattern and a single `=`, like `let`:

  ```text
  error: expected `=`, found `==`
   --> src/main.rs:4:27
    |
  4 |         if let Some(name) == borrower {
    |                           ^^
    |
  help: consider using `=` here
  ```

  `==` compares two values; `if let` is not a comparison, it fits a pattern onto a value.
- **An `else` block that does not leave.** ``error[E0308]: `else` clause of `let...else` does not diverge``.
  End the block with `return`, `break`, `continue` or a panic.
- **A plain `let` with `Some(...)`.** `error[E0005]: refutable pattern in local binding`. Add an `else` that
  leaves, or use `if let` or `match`.
- **Printing what `pop` gives.** `let job = jobs.pop();` and then `println!("printing {}", job);` fails with
  ``error[E0277]: `Option<&str>` doesn't implement `std::fmt::Display` ``, because an `Option` cannot be
  printed with `{}`. Take the name out with `while let Some(job) = jobs.pop()`.
- **Using `if let` where every case matters.** It builds, and a case nobody wrote code for is skipped without a
  word. Use `match` when each variant needs handling.
````

## Words from this lesson

- **`if let`**: runs a block when a value fits one pattern, with the pattern's bindings usable inside it.
- **`let ... else`**: takes a value apart with a pattern for the rest of the code, or runs an `else` block that must leave.
- **`while let`**: a loop that repeats for as long as a value fits a pattern.
- **diverge**: to end without reaching the next line, with `return`, `break`, `continue` or a panic.
- **guard clause**: a check at the top of a function that leaves early when something is missing.
- **refutable pattern**: a pattern that can fail to fit a value, such as `Some(x)`.
- **irrefutable pattern**: a pattern that always fits, such as a single name.
