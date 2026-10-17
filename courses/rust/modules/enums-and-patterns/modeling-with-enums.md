---
id: modeling-with-enums
title: Modeling with enums
summary: "A struct of flags can hold states that make no sense, and every function that reads it has to check. An enum with one variant per state, each carrying only its own data, makes those states impossible to write: the compiler rejects them. Build a connection state machine whose transitions are one `match` on the state and the event, let the compiler find every `match` a new state touches, and turn text into an enum once, at the edge, with a parser."
minutes: 35
objectives:
  - Replace a struct of flags with an enum whose variants carry only the data each state needs
  - Read E0063 and E0609 as the compiler refusing a state or a field that the enum does not allow
  - Write a state machine as a method that takes the state by value and matches on the state and the event
  - Parse text into an enum once, with slice patterns, so that the rest of the program matches on variants
sources:
  - title: The Rust Programming Language, 6.1 Defining an Enum
    url: https://doc.rust-lang.org/book/ch06-01-defining-an-enum.html
  - title: The Rust Programming Language, 18.3 Implementing an Object-Oriented Design Pattern
    url: https://doc.rust-lang.org/book/ch18-03-oo-design-patterns.html
  - title: The Rust Reference, Enumerations
    url: https://doc.rust-lang.org/reference/items/enumerations.html
resources:
  - title: Rust by Example, Enums
    url: https://doc.rust-lang.org/rust-by-example/custom_types/enum.html
    kind: reference
    note: "A `WebEvent` enum with unit, tuple and struct variants, matched in one function."
  - title: The Rust Standard Library, str::split_whitespace
    url: https://doc.rust-lang.org/std/primitive.str.html#method.split_whitespace
    kind: reference
    note: "The method the parser uses to cut a line into words, with what counts as whitespace."
---

## A struct of flags allows nonsense

A network connection is disconnected, connecting or connected. A first model often uses a struct with a flag per question. The examples run in `~/lab/enums`.

```console runnable
$ cat src/main.rs
struct Connection {
    connected: bool,
    connecting: bool,
    attempt: u32,
    session: Option<String>,
}

fn main() {
    let odd = Connection {
        connected: true,
        connecting: true,
        attempt: 0,
        session: None,
    };
    if odd.connected && odd.connecting {
        println!(
            "connected and still connecting, attempt {}, session {:?}",
            odd.attempt, odd.session
        );
    }
}
$ cargo run -q
connected and still connecting, attempt 0, session None
```

- The struct compiles, and so does a value that is connected and still connecting at once, with no session.
- Nothing in the type ties the fields together: `attempt` means something only while connecting and `session` only while connected, but both exist in every value.
- So every function that takes a `Connection` has to check the combination it gets, or trust that nobody built a bad one.

## One variant per state

The Book's chapter on enums gives the reason to prefer one: "Each variant can have different types and amounts of associated data". The same connection as an enum:

```console runnable
$ cat src/main.rs
enum Connection {
    Disconnected,
    Connecting { attempt: u32 },
    Connected { session: String },
}

fn main() {
    let states = [
        Connection::Disconnected,
        Connection::Connecting { attempt: 2 },
        Connection::Connected {
            session: String::from("s-81"),
        },
    ];
    for state in &states {
        match state {
            Connection::Disconnected => println!("disconnected"),
            Connection::Connecting { attempt } => println!("connecting, attempt {attempt}"),
            Connection::Connected { session } => println!("connected, session {session}"),
        }
    }
}
$ cargo run -q
disconnected
connecting, attempt 2
connected, session s-81
```

- A `Connection` is exactly one of the three. There is no value that is connected and connecting.
- `attempt` exists only in `Connecting`, `session` only in `Connected`; `Disconnected` carries nothing.
- The `match` reads each state's data where it exists: `attempt` in one arm, `session` in another.

## Invalid states do not compile

Building a state without its data is a compile error:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
enum Connection {
    Disconnected,
    Connecting { attempt: u32 },
    Connected { session: String },
}

fn main() {
    let conn = Connection::Connected {};
    println!("{conn:?}");
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0063]: missing field `session` in initializer of `Connection`
 --> src/main.rs:9:16
  |
9 |     let conn = Connection::Connected {};
  |                ^^^^^^^^^^^^^^^^^^^^^ missing `session`

For more information about this error, try `rustc --explain E0063`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

[E0063](https://doc.rust-lang.org/error_codes/E0063.html), "missing field `session` in initializer of `Connection`": a `Connected` value must have a session.

Reading data from a state that might not have it is an error too:

```console runnable
$ cat src/main.rs
enum Connection {
    Disconnected,
    Connecting { attempt: u32 },
    Connected { session: String },
}

fn session_of(conn: &Connection) -> &str {
    &conn.session
}

fn main() {
    let conn = Connection::Connected {
        session: String::from("s-81"),
    };
    println!("{}", session_of(&conn));
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0609]: no field `session` on type `&Connection`
 --> src/main.rs:8:11
  |
8 |     &conn.session
  |           ^^^^^^^ unknown field

For more information about this error, try `rustc --explain E0609`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

[E0609](https://doc.rust-lang.org/error_codes/E0609.html), "no field `session` on type `&Connection`". The enum itself has no fields; only its variants do. The way to reach `session` is a pattern that names `Connected`, and that pattern forces the code to say what happens in the other states. The next program's `session_of` does that.

## Transitions: match on the state and the event

A state machine moves from state to state as events arrive. With an enum for the states and one for the events, every transition is one arm of a single `match`:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
enum Connection {
    Disconnected,
    Connecting { attempt: u32 },
    Connected { session: String },
}

enum Event {
    Dial,
    Answer(String),
    Fail,
    Hangup,
}

impl Connection {
    fn on(self, event: Event) -> Connection {
        match (self, event) {
            (Self::Disconnected, Event::Dial) => Self::Connecting { attempt: 1 },
            (Self::Connecting { attempt }, Event::Fail) if attempt < 3 => Self::Connecting {
                attempt: attempt + 1,
            },
            (Self::Connecting { .. }, Event::Fail) => Self::Disconnected,
            (Self::Connecting { .. }, Event::Answer(session)) => Self::Connected { session },
            (Self::Connected { .. }, Event::Hangup) => Self::Disconnected,
            (state, _) => state,
        }
    }
}

fn session_of(conn: &Connection) -> Option<&str> {
    match conn {
        Connection::Connected { session } => Some(session.as_str()),
        Connection::Disconnected | Connection::Connecting { .. } => None,
    }
}

fn main() {
    let events = [
        Event::Dial,
        Event::Fail,
        Event::Hangup,
        Event::Answer(String::from("s-81")),
        Event::Dial,
        Event::Hangup,
    ];
    let mut conn = Connection::Disconnected;
    for event in events {
        conn = conn.on(event);
        println!("{conn:?}, session {:?}", session_of(&conn));
    }
}
$ cargo run -q
Connecting { attempt: 1 }, session None
Connecting { attempt: 2 }, session None
Connecting { attempt: 2 }, session None
Connected { session: "s-81" }, session Some("s-81")
Connected { session: "s-81" }, session Some("s-81")
Disconnected, session None
```

- `fn on(self, event: Event) -> Connection` takes the current state by value and returns the next one. The old state is consumed, so no code can keep using it.
- `match (self, event)` builds a tuple of both and matches the pair. Each arm is a transition: `(Self::Disconnected, Event::Dial)` reads "disconnected, and a dial arrives".
- `if attempt < 3` is a guard: the first two failures retry with `attempt + 1`, the third falls to the next arm and gives up.
- `(Self::Connecting { .. }, Event::Answer(session)) => Self::Connected { session }` moves the `String` out of the event into the new state. Nothing is copied.
- `(state, _) => state` is every other pair: the event does not apply, and the state stays as it was.
- `conn = conn.on(event);` moves `conn` into `on` and stores the result back in `conn`.
- `session_of` names every variant, with `|` joining the two without a session.

The trace: the dial starts attempt 1, a failure makes it attempt 2, a hang-up while connecting does nothing, the answer connects with session `s-81`, a dial while connected does nothing, and the hang-up disconnects.

Because a transition takes `self` by value, ownership also stops code from reading a state after it has been replaced:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
enum Light {
    Off,
    On,
}

impl Light {
    fn toggle(self) -> Light {
        match self {
            Light::Off => Light::On,
            Light::On => Light::Off,
        }
    }
}

fn main() {
    let light = Light::Off;
    let next = light.toggle();
    println!("{light:?} -> {next:?}");
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0382]: borrow of moved value: `light`
  --> src/main.rs:19:16
   |
17 |     let light = Light::Off;
   |         ----- move occurs because `light` has type `Light`, which does not implement the `Copy` trait
18 |     let next = light.toggle();
   |                      -------- `light` moved due to this method call
19 |     println!("{light:?} -> {next:?}");
   |                ^^^^^ value borrowed here after move
   |
note: `Light::toggle` takes ownership of the receiver `self`, which moves `light`
  --> src/main.rs:8:15
   |
 8 |     fn toggle(self) -> Light {
   |               ^^^^

For more information about this error, try `rustc --explain E0382`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

[E0382](https://doc.rust-lang.org/error_codes/E0382.html), "borrow of moved value: `light`", and the note says why: "`Light::toggle` takes ownership of the receiver `self`, which moves `light`". Only `next` is left.

## A new state: the compiler finds the code

Models grow. Add a `Reconnecting` state to the machine above and build it again:

```console runnable
$ sed -i 's/^    Connected { session: String },/&\n    Reconnecting { session: String },/' src/main.rs
$ head -6 src/main.rs
#[derive(Debug)]
enum Connection {
    Disconnected,
    Connecting { attempt: u32 },
    Connected { session: String },
    Reconnecting { session: String },
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0004]: non-exhaustive patterns: `&Connection::Reconnecting { .. }` not covered
  --> src/main.rs:32:11
   |
32 |     match conn {
   |           ^^^^ pattern `&Connection::Reconnecting { .. }` not covered
   |
note: `Connection` defined here
  --> src/main.rs:2:6
   |
 2 | enum Connection {
   |      ^^^^^^^^^^
...
 6 |     Reconnecting { session: String },
   |     ------------ not covered
   = note: the matched value is of type `&Connection`
help: ensure that all possible cases are being handled by adding a match arm with a wildcard pattern or an explicit pattern as shown
   |
34 ~         Connection::Disconnected | Connection::Connecting { .. } => None,
35 ~         &Connection::Reconnecting { .. } => todo!(),
   |

For more information about this error, try `rustc --explain E0004`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

- [E0004](https://doc.rust-lang.org/error_codes/E0004.html) points at `session_of`, line 32: its `match` names every variant, and now one is missing. The help even shows the arm to add.
- `on` compiled without a word. Its `(state, _) => state` arm fits `Reconnecting` too, so the compiler had nothing to report, whether or not `Reconnecting` should really ignore every event.
- That is the trade-off of a catch-all arm. `_` and plain names are short, but they opt out of the help: a `match` that names every variant is one the compiler will bring back to you when the enum changes.

The Book names the cost of enums for state: "every place that checks the value of the enum will need a match expression or similar to handle every possible variant." That cost is also the safety net. The same chapter ends with another design that can, in its words, "make invalid states and transitions into compile-time errors": a separate struct per state, where each transition is a method that consumes one struct and returns the next, so a method that does not apply to a state does not exist on its type.

## Parse at the edge

Programs read text: commands, files, network messages. Text can say anything, so the place to check it is where it enters: turn each line into an enum value once, and let the rest of the program work with variants:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
enum Side {
    Left,
    Right,
}

enum Move {
    Forward(u32),
    Turn(Side),
    Stop,
}

fn parse(line: &str) -> Result<Move, String> {
    let words: Vec<&str> = line.split_whitespace().collect();
    match words.as_slice() {
        ["forward", n] => match n.parse() {
            Ok(steps) => Ok(Move::Forward(steps)),
            Err(_) => Err(format!("{n:?} is not a number of steps")),
        },
        ["turn", "left"] => Ok(Move::Turn(Side::Left)),
        ["turn", "right"] => Ok(Move::Turn(Side::Right)),
        ["stop"] => Ok(Move::Stop),
        _ => Err(format!("unknown command {line:?}")),
    }
}

fn main() {
    let mut walked = 0;
    let lines = [
        "forward 3",
        "turn left",
        "forward ten",
        "turn around",
        "forward 4",
        "stop",
    ];
    for line in lines {
        match parse(line) {
            Ok(Move::Forward(steps)) => {
                walked += steps;
                println!("forward {steps}, {walked} in all");
            }
            Ok(Move::Turn(side)) => println!("turn {side:?}"),
            Ok(Move::Stop) => println!("stop after {walked} steps"),
            Err(message) => println!("error: {message}"),
        }
    }
}
$ cargo run -q
forward 3, 3 in all
turn Left
error: "ten" is not a number of steps
error: unknown command "turn around"
forward 4, 7 in all
stop after 7 steps
```

- `parse` returns `Result<Move, String>`: `Ok` with a `Move` or `Err` with a message. [[error-handling]] covers `Result` in depth.
- `line.split_whitespace().collect()` cuts the line into words, and `words.as_slice()` lets slice patterns from the last lesson match them: `["turn", "left"]` fits exactly two words, these two.
- `["forward", n]` binds the second word, and the inner `match n.parse()` turns it into a `u32`, or an error that names the bad word.
- `_` takes every other line, such as `turn around`, which has the right length but the wrong words.
- `main` never compares a string. It matches `Ok(Move::Forward(steps))`, a variant inside a `Result`, and the compiler checks that every `Move` and the `Err` are handled.

## Check yourself

```quiz
id: why-enum
question: "A `Job` is queued, running with a progress percentage, or failed with an error message. Which model makes \"running with an error message\" impossible to write?"
options:
  - text: "`enum Job { Queued, Running { percent: u8 }, Failed { error: String } }`"
    correct: true
  - text: "`struct Job { running: bool, percent: u8, error: Option<String> }`"
    why: "`Job { running: true, percent: 40, error: Some(…) }` compiles. Nothing ties the fields together."
  - text: "`struct Job { state: u8, percent: u8, error: String }`"
    why: "Every field exists in every state, and `state` can hold any number."
explain: "Each variant carries only the data its state has, so the bad combinations have no way to be written."
```

```quiz
id: e0609-read
question: "`conn.session` on a `Connection` enum fails with E0609, \"no field `session`\". How does code read the session?"
options:
  - text: "With a pattern that names the variant, such as `if let Connection::Connected { session } = &conn`"
    correct: true
  - text: "Make the field `pub`"
    why: "Visibility is not the problem; the enum has no fields, only its variants do."
  - text: "`conn.Connected.session`"
    why: "Variants are not fields; a value is one variant or another, and only a pattern can tell which."
explain: "A pattern on the variant is the only way in, and it makes the code handle the states without a session."
```

```quiz
id: transition-self
question: "Why does the transition method take `self` by value, `fn on(self, event: Event) -> Connection`?"
options:
  - text: "The old state is consumed, so it can't be used after the transition, and its data can move into the new state"
    correct: true
  - text: "Methods on enums must take `self` by value"
    why: "Enum methods take `&self`, `&mut self` or `self` like any other; `session_of` takes a reference."
  - text: "So that the state is copied"
    why: "`Connection` is not `Copy`; `self` by value moves it."
explain: "With `self` by value, `Answer(session)` can move its `String` into `Connected { session }` with no clone, and E0382 stops any use of the replaced state."
```

```quiz
id: catch-all-cost
question: "You add a variant to an enum. Which `match` will the compiler report?"
options:
  - text: "A `match` that names every variant and has no `_` or catch-all name"
    correct: true
  - text: "Every `match` on the enum"
    why: "A `match` with `_ =>` or `other =>` already covers the new variant, so it compiles."
  - text: "None: adding a variant never breaks code"
    why: "Every `match` that named each variant is now non-exhaustive, E0004."
explain: "A catch-all is short but silent; naming every variant lets E0004 lead you to each place the new state must be handled."
```

```quiz
id: parse-edge
question: "In the parser, why does `main` match `Ok(Move::Forward(steps))` and not compare strings?"
options:
  - text: "`parse` already turned every line into a `Move` or an error, so the rest of the program only sees variants the compiler can check"
    correct: true
  - text: "`match` cannot compare strings"
    why: "It can: `parse` itself matches `\"forward\"` and `\"stop\"` inside slice patterns."
  - text: "Strings are slower to compare"
    why: "Maybe, but the point is that a misspelled command can't reach `main` at all."
explain: "Text is checked once, where it enters; after that, a typo in a variant name is a compile error, not a silent mismatch."
```

```quiz
id: a-guard-chooses-between-two-arms
question: "Two arms have the same pattern for a failure while connecting, and the first carries `if attempt < 3`. What does that give the machine?"
options:
  - text: "Retry twice and then give up: the guard fails on the third attempt, so the value falls through to the next arm, which has no guard"
    correct: true
  - text: "A compile error, because two arms with the same pattern overlap"
    correct: false
  - text: "A retry every time, since a guard that fails ends the match"
    correct: false
  - text: "An unreachable-pattern warning on the second arm"
    correct: false
explain: "A guard is not part of the pattern, so the compiler does not count it towards exhaustiveness — which is why an arm with a guard needs a companion arm for the case it refuses."
```

```command
id: explain-e0063
question: Ask the compiler to explain E0063, the error for a struct or struct variant built without one of its fields.
accept: [rustc --explain E0063]
pattern: '^rustc --explain E0063$'
placeholder: rustc …
```

## Practice

```task
id: replace-the-flags
title: Replace the flags
goal: |
  `~/lab/variants/door` models a door with two `bool` fields, so a door can be open and locked at once, and `describe` has to check for it. Replace the struct with an enum `Door` with three variants, `Open`, `Closed` and `Locked`, so that the impossible door can't be written, rewrite `describe` as a `match`, and build the three doors from the variants. The program must still print `open`, `closed` and `locked`, and no `bool` may be left.
hints:
  - "`enum Door { Open, Closed, Locked }` replaces the struct and both fields."
  - "`describe` becomes `match self { Door::Open => \"open\", … }`; the open-and-locked case has nothing left to check."
  - "The array becomes `[Door::Open, Door::Closed, Door::Locked]`."
folder: /home/learner/lab/variants/door
setup: |
  @include shared/modeling.sh
checks:
  - name: cargo run describes the three doors
    run: sy-run /home/learner/lab/variants/door
    expect: |
      open
      closed
      locked
  - name: no bool is left
    run: grep -c bool /home/learner/lab/variants/door/src/main.rs
    expect: "0"
  - name: Door is an enum
    run: grep -c -E '^enum Door' /home/learner/lab/variants/door/src/main.rs
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/variants/door
    expect: ok
solution: |
  cd /home/learner/lab/variants/door
  cat > src/main.rs <<'RS'
  enum Door {
      Open,
      Closed,
      Locked,
  }

  impl Door {
      fn describe(&self) -> &'static str {
          match self {
              Door::Open => "open",
              Door::Closed => "closed",
              Door::Locked => "locked",
          }
      }
  }

  fn main() {
      let doors = [Door::Open, Door::Closed, Door::Locked];
      for door in &doors {
          println!("{}", door.describe());
      }
  }
  RS
  cargo build
```

```task
id: finish-the-vending-machine
title: Finish the vending machine
goal: |
  `~/lab/variants/vending` is a state machine with two transitions so far, and fails with E0004 because `on` does not cover every pair of state and input. Add the rest: choosing an item while at least 100 cents are paid starts vending that item; taking the item while vending goes back to idle; every other input leaves the machine as it is. The program must print the six states of the trace.
hints:
  - "A guard tests the money: `(Machine::Paid { cents }, Input::Choose(item)) if cents >= 100 => Machine::Vending { item },`."
  - "`(Machine::Vending { .. }, Input::Take) => Machine::Idle,` ends a sale."
  - "Last, `(machine, _) => machine,` keeps the state for every input that does not apply, including a choice with too little money."
folder: /home/learner/lab/variants/vending
setup: |
  @include shared/modeling.sh
checks:
  - name: cargo run prints the trace
    run: sy-run /home/learner/lab/variants/vending
    expect: |
      paid 50
      paid 50
      paid 100
      vending tea
      vending tea
      idle
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/variants/vending
    expect: ok
solution: |
  cd /home/learner/lab/variants/vending
  cat > src/main.rs <<'RS'
  enum Machine {
      Idle,
      Paid { cents: u32 },
      Vending { item: String },
  }

  enum Input {
      Coin(u32),
      Choose(String),
      Take,
  }

  impl Machine {
      fn on(self, input: Input) -> Machine {
          match (self, input) {
              (Machine::Idle, Input::Coin(cents)) => Machine::Paid { cents },
              (Machine::Paid { cents }, Input::Coin(more)) => Machine::Paid {
                  cents: cents + more,
              },
              (Machine::Paid { cents }, Input::Choose(item)) if cents >= 100 => {
                  Machine::Vending { item }
              }
              (Machine::Vending { .. }, Input::Take) => Machine::Idle,
              (machine, _) => machine,
          }
      }

      fn show(&self) -> String {
          match self {
              Machine::Idle => String::from("idle"),
              Machine::Paid { cents } => format!("paid {cents}"),
              Machine::Vending { item } => format!("vending {item}"),
          }
      }
  }

  fn main() {
      let inputs = [
          Input::Coin(50),
          Input::Choose(String::from("tea")),
          Input::Coin(50),
          Input::Choose(String::from("tea")),
          Input::Coin(20),
          Input::Take,
      ];
      let mut machine = Machine::Idle;
      for input in inputs {
          machine = machine.on(input);
          println!("{}", machine.show());
      }
  }
  RS
  cargo build
```

```task
id: parse-the-stack-commands
title: Parse the stack commands
goal: |
  `~/lab/variants/stack` is a small stack machine. `apply` already runs a `Command`, but `parse` is a `todo!()`, so the program panics on the first line. Write `parse` so that `push N`, `pop`, `add` and `print` become their `Command`, a `push` whose number does not parse gives the error `not a number: x`, and any other line gives `unknown command: ` followed by the line. The program must print the four lines below.
hints:
  - "Cut the line into words as the lesson's parser does: `let words: Vec<&str> = line.split_whitespace().collect();`, then `match words.as_slice()`."
  - "`[\"push\", n] => match n.parse() { Ok(n) => Ok(Command::Push(n)), Err(_) => Err(format!(\"not a number: {n}\")) },`"
  - "`[\"pop\"]`, `[\"add\"]` and `[\"print\"]` each give their variant, and `_ => Err(format!(\"unknown command: {line}\"))` comes last."
folder: /home/learner/lab/variants/stack
setup: |
  @include shared/modeling.sh
checks:
  - name: cargo run runs the commands
    run: sy-run /home/learner/lab/variants/stack
    expect: |
      [42]
      error: not a number: x
      error: unknown command: jump 3
      []
  - name: no todo!() is left
    run: grep -c todo /home/learner/lab/variants/stack/src/main.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/variants/stack
    expect: ok
solution: |
  cd /home/learner/lab/variants/stack
  cat > src/main.rs <<'RS'
  enum Command {
      Push(i64),
      Pop,
      Add,
      Print,
  }

  fn parse(line: &str) -> Result<Command, String> {
      let words: Vec<&str> = line.split_whitespace().collect();
      match words.as_slice() {
          ["push", n] => match n.parse() {
              Ok(n) => Ok(Command::Push(n)),
              Err(_) => Err(format!("not a number: {n}")),
          },
          ["pop"] => Ok(Command::Pop),
          ["add"] => Ok(Command::Add),
          ["print"] => Ok(Command::Print),
          _ => Err(format!("unknown command: {line}")),
      }
  }

  fn apply(stack: &mut Vec<i64>, command: Command) {
      match command {
          Command::Push(n) => stack.push(n),
          Command::Pop => {
              stack.pop();
          }
          Command::Add => {
              if let (Some(a), Some(b)) = (stack.pop(), stack.pop()) {
                  stack.push(a + b);
              }
          }
          Command::Print => println!("{stack:?}"),
      }
  }

  fn main() {
      let mut stack = Vec::new();
      let lines = [
          "push 2", "push 40", "add", "print", "push x", "jump 3", "pop", "print",
      ];
      for line in lines {
          match parse(line) {
              Ok(command) => apply(&mut stack, command),
              Err(message) => println!("error: {message}"),
          }
      }
  }
  RS
  cargo build
```
