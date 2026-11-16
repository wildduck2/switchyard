---
id: modelling-state
title: Modelling state with enums
summary: "Many things move between a few states: a book is on the shelf, on loan or lost; a door is open, closed or locked. An enum with one variant per state, each carrying only its own data, makes the impossible combinations impossible to write, and a match on the state and an event gives the next state."
minutes: 35
objectives:
  - Model something that is in one of several states as an enum, with each state's data inside its variant
  - Explain why a struct of true-or-false flags allows states that cannot happen, and an enum does not
  - Write a transition function that takes a state and an event and returns the next state
sources:
  - title: The Rust Programming Language, Defining an Enum
    url: https://doc.rust-lang.org/book/ch06-01-defining-an-enum.html
  - title: The Rust Programming Language, Pattern Syntax
    url: https://doc.rust-lang.org/book/ch19-03-pattern-syntax.html
resources:
  - title: The Rust Reference, Enumerations
    url: https://doc.rust-lang.org/reference/items/enumerations.html
    kind: reference
    note: The exact rules for defining enums and their variants, for when you need the details.
---

## A book's life

A library book spends its life moving between a few situations. It sits on the shelf. Someone borrows it,
and now it has a borrower and a day it is due back. It comes back to the shelf. One day a reader reports it
lost; months later it turns up again.

What a thing is like right now, the facts a program has to remember about it, is its **state**. A book's
state decides what can happen next: a book on the shelf can be lent, but it cannot be given back; a lost book
cannot be lent. Getting this wrong is a classic source of bugs, and the way you store the state decides how
easy it is to get wrong.

## The trouble with flags

The first idea most people have is a struct with a field for every fact, including a few `true` or `false`
**flags**:

```rust
struct Book {
    title: String,
    on_loan: bool,
    borrower: String,
    due_day: u32,
    lost: bool,
}

fn main() {
    let book = Book {
        title: String::from("Dune"),
        on_loan: false,
        borrower: String::from("Ana"),
        due_day: 14,
        lost: true,
    };
    println!(
        "{}: on loan {}, borrower {}, due on day {}, lost {}",
        book.title, book.on_loan, book.borrower, book.due_day, book.lost
    );
}
```

```console
$ cargo run
   Compiling flags v0.1.0 (/home/learner/lab/enums-and-options/flags)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/flags`
Dune: on loan false, borrower Ana, due on day 14, lost true
```

This book is not on loan, yet it has a borrower and a due day, and it is lost. The program built and ran
without a complaint. Two flags make four combinations, and only three of them mean anything:

| `on_loan` | `lost` | Meaning |
| --- | --- | --- |
| `false` | `false` | on the shelf |
| `true` | `false` | on loan |
| `false` | `true` | lost |
| `true` | `true` | nonsense: on loan and lost at once |

And `borrower` and `due_day` have to hold *something* even when the book is on the shelf. Every function
that touches a `Book` must remember which combinations are allowed and which fields to ignore, and one
function that forgets is a bug.

## The idea: one variant per state

Put the states in an enum, one variant for each, and give each variant only the data that exists in that
state:

```rust
enum BookState {
    OnShelf,
    OnLoan { borrower: String, due_day: u32 },
    Lost,
}
```

A borrower and a due day now exist only inside `OnLoan`. There is no way to write a book that is both lost
and on loan, since a value is exactly one variant, and no way to give a book on the shelf a borrower:

```console
$ cargo build
   Compiling library_book v0.1.0 (/home/learner/lab/enums-and-options/library_book)
error[E0559]: variant `BookState::OnShelf` has no field named `borrower`
  --> src/main.rs:48:42
   |
48 |     let mut state = BookState::OnShelf { borrower: String::from("Ana") };
   |                                          ^^^^^^^^ `BookState::OnShelf` does not have this field
   |
   = note: all struct fields are already assigned

For more information about this error, try `rustc --explain E0559`.
error: could not compile `library_book` (bin "library_book") due to 1 previous error
```

A loan without a due day is refused too, with
``error[E0063]: missing field `due_day` in initializer of `BookState` ``. The states that cannot happen in the
library cannot be written in the program. Programmers put this as "make impossible states
impossible": choose types so that every value you can write is one that makes sense.

## Moving between states

Something that is always in exactly one of a few states, and moves from one to another when something
happens, is called a **state machine**. Each move is a **transition**, and the thing that causes it is an
**event**. A drawing of a state machine shows the states as boxes and the transitions as arrows:

```text
                 lend (borrower, due day)
   +-----------+ ------------------------> +-----------+
   |  OnShelf  |                           |  OnLoan   |
   +-----------+ <------------------------ +-----------+
         ^                give back              |
         |                                       | report lost
         |                                       v
         |                found            +-----------+
         +-------------------------------- |   Lost    |
                                           +-----------+
```

Any event with no arrow out of the current state, such as "give back" for a book on the shelf, changes
nothing.

### The simplest machine: a traffic light

In a program, the arrows go in a **transition function**: a function that takes the current state, and the
event when there is more than one, and returns the next state. A traffic light goes round three states, with
one event, "time is up", so its transition function needs only the state:

```rust
#[derive(Debug)]
enum Light {
    Red,
    Green,
    Yellow,
}

fn next(light: Light) -> Light {
    match light {
        Light::Red => Light::Green,
        Light::Green => Light::Yellow,
        Light::Yellow => Light::Red,
    }
}

fn main() {
    let mut light = Light::Red;
    for _ in 0..4 {
        println!("{:?}", light);
        light = next(light);
    }
    println!("{:?}", light);
}
```

```console
$ cargo run
   Compiling signal v0.1.0 (/home/learner/lab/enums-and-options/signal)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/signal`
Red
Green
Yellow
Red
Green
```

- `next` is the whole state machine: one arm per state, each giving the state that follows. It is a pure
  function, as in [[functions]]: it only computes the new state from the old one.
- `light = next(light);` hands the old state to `next` and keeps what comes back in the same variable. The
  old state is used up; the new one takes its place.
- `for _ in 0..4` repeats four times; `_` stands where a name would go, because the loop does not need the
  count.

### The library book: a state and an event

The book's transitions depend on what happened, so the events become an enum too, and an event carries the
data it brings with it:

```rust
#[derive(Debug)]
enum Event {
    Lend { borrower: String, due_day: u32 },
    GiveBack,
    ReportLost,
    Found,
}
```

The transition function needs both the state and the event. Put them in a tuple, `(state, event)`, and match
on both at once: each arm's pattern is a tuple of two patterns, and it fits when both parts fit.

```rust
fn next(state: BookState, event: Event) -> BookState {
    match (state, event) {
        (BookState::OnShelf, Event::Lend { borrower, due_day }) => {
            BookState::OnLoan { borrower, due_day }
        }
        (BookState::OnLoan { .. }, Event::GiveBack) => BookState::OnShelf,
        (BookState::OnLoan { .. }, Event::ReportLost) => BookState::Lost,
        (BookState::Lost, Event::Found) => BookState::OnShelf,
        (state, _) => state,
    }
}
```

Read each arm as one arrow of the drawing:

- A book on the shelf that is lent goes on loan. The pattern names the event's `borrower` and `due_day`, and
  `BookState::OnLoan { borrower, due_day }` puts them into the new state, the same field shorthand as in
  patterns.
- A book on loan, whoever has it, `{ .. }`, goes back on the shelf when given back, or becomes lost.
- A lost book that is found goes back on the shelf.
- `(state, _) => state` is every other pair: the event cannot happen in this state, so the state stays as it
  was. `state` here is a binding, a name for whatever the first half is, and the arm gives it back.

Three states and four events make 12 pairs. Four of them are arrows; the other eight all mean "nothing
happens", which is why one arm with `_` is the right choice here. Take that arm out, and the compiler lists
what is missing:

```console
$ cargo build
   Compiling library_book v0.1.0 (/home/learner/lab/enums-and-options/library_book)
error[E0004]: non-exhaustive patterns: `(BookState::OnShelf, Event::GiveBack)`, `(BookState::OnShelf, Event::ReportLost)`, `(BookState::OnShelf, Event::Found)` and 5 more not covered
  --> src/main.rs:28:11
   |
28 |     match (state, event) {
   |           ^^^^^^^^^^^^^^ patterns `(BookState::OnShelf, Event::GiveBack)`, `(BookState::OnShelf, Event::ReportLost)`, `(BookState::OnShelf, Event::Found)` and 5 more not covered
   |
   = note: the matched value is of type `(BookState, Event)`
help: ensure that all possible cases are being handled by adding a match arm with a wildcard pattern as shown, or multiple match arms
   |
34 ~         (BookState::Lost, Event::Found) => BookState::OnShelf,
35 ~         _ => todo!(),
   |

For more information about this error, try `rustc --explain E0004`.
error: could not compile `library_book` (bin "library_book") due to 1 previous error
```

Here is the whole program, with a method that describes each state in words, run through six events:

```rust
enum BookState {
    OnShelf,
    OnLoan { borrower: String, due_day: u32 },
    Lost,
}

#[derive(Debug)]
enum Event {
    Lend { borrower: String, due_day: u32 },
    GiveBack,
    ReportLost,
    Found,
}

impl BookState {
    fn describe(&self) -> String {
        match self {
            BookState::OnShelf => String::from("on the shelf"),
            BookState::OnLoan { borrower, due_day } => {
                format!("on loan to {} until day {}", borrower, due_day)
            }
            BookState::Lost => String::from("lost"),
        }
    }
}

fn next(state: BookState, event: Event) -> BookState {
    match (state, event) {
        (BookState::OnShelf, Event::Lend { borrower, due_day }) => {
            BookState::OnLoan { borrower, due_day }
        }
        (BookState::OnLoan { .. }, Event::GiveBack) => BookState::OnShelf,
        (BookState::OnLoan { .. }, Event::ReportLost) => BookState::Lost,
        (BookState::Lost, Event::Found) => BookState::OnShelf,
        (state, _) => state,
    }
}

fn main() {
    let events = vec![
        Event::Lend { borrower: String::from("Ana"), due_day: 14 },
        Event::Lend { borrower: String::from("Ben"), due_day: 20 },
        Event::GiveBack,
        Event::Lend { borrower: String::from("Ben"), due_day: 21 },
        Event::ReportLost,
        Event::Found,
    ];
    let mut state = BookState::OnShelf;
    println!("Dune is {}", state.describe());
    for event in events {
        println!("{:?}", event);
        state = next(state, event);
        println!("  Dune is {}", state.describe());
    }
}
```

```console
$ cargo run
   Compiling library_book v0.1.0 (/home/learner/lab/enums-and-options/library_book)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/library_book`
Dune is on the shelf
Lend { borrower: "Ana", due_day: 14 }
  Dune is on loan to Ana until day 14
Lend { borrower: "Ben", due_day: 20 }
  Dune is on loan to Ana until day 14
GiveBack
  Dune is on the shelf
Lend { borrower: "Ben", due_day: 21 }
  Dune is on loan to Ben until day 21
ReportLost
  Dune is lost
Found
  Dune is on the shelf
```

The second event tries to lend the book to Ben while Ana has it. There is no arrow for that, so the last arm
keeps Ana's loan, and the output shows it. Each event is printed before `next` is called, because `next`
uses the event up.

## A recipe for modelling state

1. List the states something can be in, in plain words. Each becomes a variant.
2. For each state, write down the data that exists only in that state. It goes inside that variant.
3. List the events that can happen. If they carry data, make them an enum too.
4. Draw the arrows, or write them as a table of state, event and new state. Each arrow becomes an arm of
   `next`, and the arm for "anything else" says what happens to events with no arrow.

## Check yourself

````quiz
id: predict-light-cycle
question: |
  `Light` and `next` are the lesson's traffic light. What does this print?

  ```rust
  fn main() {
      let mut light = Light::Green;
      for _ in 0..5 {
          light = next(light);
      }
      println!("{:?}", light);
  }
  ```
options:
  - text: "`Red`"
    correct: true
  - text: "`Yellow`"
    why: "Count five steps from Green: Yellow, Red, Green, Yellow, Red."
  - text: "`Green`"
    why: "Three steps would bring it back to Green; five go two further."
explain: "The light goes round Green, Yellow, Red. Five steps from Green land on Red."
````

````quiz
id: predict-book-events
question: |
  `BookState`, `Event` and `next` are the lesson's. What does this print?

  ```rust
  fn main() {
      let events = vec![
          Event::ReportLost,
          Event::Lend { borrower: String::from("Ana"), due_day: 3 },
          Event::Found,
          Event::Lend { borrower: String::from("Ben"), due_day: 9 },
      ];
      let mut state = BookState::OnShelf;
      for event in events {
          state = next(state, event);
      }
      println!("{}", state.describe());
  }
  ```
options:
  - text: "`on loan to Ana until day 3`"
    correct: true
  - text: "`on loan to Ben until day 9`"
    why: "Ben's loan comes while Ana still has the book. There is no arrow for lending a book on loan, so nothing changes."
  - text: "`lost`"
    why: "A book on the shelf cannot be reported lost in this machine: the first event changes nothing."
  - text: "`on the shelf`"
    why: "Ana's loan happens, and the two events after it have no arrow from `OnLoan`."
explain: "ReportLost on the shelf: nothing. Lend to Ana: on loan. Found while on loan: nothing. Lend to Ben while on loan: nothing."
````

```quiz
id: count-flag-states
question: "A struct for an order has two flags, `paid: bool` and `shipped: bool`, and an order cannot be shipped before it is paid. How many of the flags' combinations make sense?"
options:
  - text: "3 of the 4"
    correct: true
  - text: "All 4"
    why: "`paid: false, shipped: true` is a parcel sent before it was paid for, which cannot happen."
  - text: "2 of the 4"
    why: "Not paid, paid and not shipped, and paid and shipped all make sense."
explain: "An enum with three variants, such as `Unpaid`, `Paid` and `Shipped`, has exactly the three that make sense, and the fourth cannot be written."
```

```quiz
id: why-assign-state
question: "Why does the loop write `state = next(state, event);` and not just `next(state, event);`?"
options:
  - text: "`next` uses up the old state and returns the new one, which has to be kept"
    correct: true
  - text: "`next` changes `state` by itself, and the assignment is only for clarity"
    why: "`next` cannot change the caller's variable. It gives back a new value; without the assignment, that value is thrown away."
  - text: "Without it the program prints the old state"
    why: "Worse: without it the program does not build, because the old state was used up by the first call. That is error E0382."
explain: "The old state goes in, the new state comes out, and the variable holds whichever is current."
```

## Practice

The task's **Prepare the sandbox for this task** button makes its package in `~/lab/enums-and-options`, if it
is not there: `door`.

````task
id: door-lock
title: Open, closed, locked
goal: |
  `~/lab/enums-and-options/door` models a door, which is `Open`, `Closed` or `Locked`, and the actions
  someone can try on it. Its transition function `next` is not written yet: its body is `todo!()`. Write it:

  - an open door can be closed;
  - a closed door can be opened, or locked;
  - a locked door can be unlocked, which leaves it closed;
  - any other action leaves the door as it was.

  Both enums have a variant called `Open`: `Door::Open` is a state, `Action::Open` is an action, and the
  enum's name in front tells them apart. The program should print:

  ```text
  the door is Open
  Lock
    the door is Open
  Close
    the door is Closed
  Lock
    the door is Locked
  Open
    the door is Locked
  Unlock
    the door is Closed
  Open
    the door is Open
  ```

  with no warnings.
hints:
  - "Match on both at once: `match (door, action) { ... }`, with one arm for each of the four arrows."
  - "An arrow looks like `(Door::Closed, Action::Lock) => Door::Locked,`."
  - "The last arm keeps the door as it was: `(door, _) => door,`."
folder: /home/learner/lab/enums-and-options/door
setup: |
  @include shared/state.sh
checks:
  - name: The door follows the rules for each action
    run: sy-run /home/learner/lab/enums-and-options/door
    expect: |-
      the door is Open
      Lock
        the door is Open
      Close
        the door is Closed
      Lock
        the door is Locked
      Open
        the door is Locked
      Unlock
        the door is Closed
      Open
        the door is Open
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/enums-and-options/door
    expect: no warnings
solution: |
  cd /home/learner/lab/enums-and-options/door
  cat > src/main.rs <<'RS'
  #[derive(Debug)]
  enum Door {
      Open,
      Closed,
      Locked,
  }

  #[derive(Debug)]
  enum Action {
      Open,
      Close,
      Lock,
      Unlock,
  }

  // the door after someone tries an action; an action that cannot happen leaves the door as it was
  fn next(door: Door, action: Action) -> Door {
      match (door, action) {
          (Door::Open, Action::Close) => Door::Closed,
          (Door::Closed, Action::Open) => Door::Open,
          (Door::Closed, Action::Lock) => Door::Locked,
          (Door::Locked, Action::Unlock) => Door::Closed,
          (door, _) => door,
      }
  }

  fn main() {
      let actions = [
          Action::Lock,
          Action::Close,
          Action::Lock,
          Action::Open,
          Action::Unlock,
          Action::Open,
      ];
      let mut door = Door::Open;
      println!("the door is {:?}", door);
      for action in actions {
          println!("{:?}", action);
          door = next(door, action);
          println!("  the door is {:?}", door);
      }
  }
  RS
  cargo run
````

````mistakes
- **Calling the transition function without keeping its answer.** `next(state, event);` on its own throws the
  new state away, and the old one is gone too:

  ```text
  error[E0382]: use of moved value: `state`
    --> src/main.rs:52:14
     |
  48 |     let mut state = BookState::OnShelf;
     |         --------- move occurs because `state` has type `BookState`, which does not implement the `Copy` trait
  49 |     println!("Dune is {}", state.describe());
  50 |     for event in events {
     |     ------------------- inside of this loop
  51 |         println!("{:?}", event);
  52 |         next(state, event);
     |              ^^^^^ value moved here, in previous iteration of loop
  ```

  **Moved** means the value was handed over to `next`, so the name `state` no longer holds it. (A trait, as in
  [[structs]], is an ability a type can have. **`Copy`** is the ability to be copied instead of handed over:
  numbers have it, and `BookState` does not.) Keep what comes back: `state = next(state, event);`.
  [[memory-and-ownership]] explains moves and `Copy` in full.
- **Using an event after `next`.** `next` uses the event up as well, so print it before the call, as the
  lesson's program does, not after.
- **Data in the wrong place.** A field such as `borrower` in a struct next to the enum, instead of inside the
  `OnLoan` variant, brings the flag problem back: a book on the shelf with a borrower. Put each state's data
  inside its variant.
- **Forgetting the "anything else" arm.** E0004 lists the pairs of state and event no arm covers, such as
  `(BookState::OnShelf, Event::GiveBack)`. Decide what each should do; usually the state stays as it was.
````

## Words from this lesson

- **state**: what something is like right now, the facts a program remembers about it.
- **flag**: a `bool` field that records whether something is true, such as `lost: bool`.
- **state machine**: something that is always in exactly one of a few states and moves between them when events happen.
- **transition**: one move from a state to the next.
- **event**: something that happens and may cause a transition, such as lending a book.
- **transition function**: a function that takes a state and an event and returns the next state.
- **moved**: handed over to a function, so the old name no longer holds the value.
- **`Copy`**: the trait of types, such as numbers, whose values are copied instead of handed over.
