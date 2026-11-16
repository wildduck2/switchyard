---
id: enums-that-carry-data
title: Enums that carry data
summary: "A variant can hold data of its own: a delayed train holds how many minutes late it is, a cancelled one holds the reason. Each variant carries exactly the data that makes sense for it, and a match takes the data back out."
minutes: 30
objectives:
  - Give each variant of an enum the data that belongs to it, as a tuple variant or a struct variant
  - Take a variant's data out in a `match` arm by naming it in the pattern
  - Explain why an enum with data beats a struct whose fields only make sense some of the time
sources:
  - title: The Rust Programming Language, Defining an Enum
    url: https://doc.rust-lang.org/book/ch06-01-defining-an-enum.html
  - title: The Rust Programming Language, The match Control Flow Construct
    url: https://doc.rust-lang.org/book/ch06-02-match.html
  - title: Rust by Example, Destructuring enums
    url: https://doc.rust-lang.org/rust-by-example/flow_control/match/destructuring/destructure_enum.html
resources:
  - title: Rust by Example, Enums
    url: https://doc.rust-lang.org/rust-by-example/custom_types/enum.html
    kind: guide
    note: A short program whose enum mixes variants with no data, a tuple variant and a struct variant.
---

## A departure board

A station's departure board shows each train as on time, delayed, moved to another platform, or cancelled.
"Delayed" is not enough on its own: passengers need to know by how many minutes. A platform change needs the
old platform and the new one. A cancellation should say why. An on-time train needs nothing more.

In the last lesson, every variant was a plain name. Here each kind of departure needs its own, different, extra
information. Rust lets a variant carry it.

## The idea: each variant carries its own data

A variant can hold values inside it, like a small struct that only exists for that variant. Think of each
value of the enum as a box with a label on the front, the **tag**, which says which variant it is, and room
behind it for exactly the data that variant carries:

```text
  Departure::OnTime                          [ OnTime ]
  Departure::Delayed(25)                     [ Delayed        | 25 ]
  Departure::PlatformChange { from: 2,       [ PlatformChange | from: 2 | to: 5 ]
                              to: 5 }
  Departure::Cancelled(String::from(...))    [ Cancelled      | "no driver" ]
```

A delayed train always has a number of minutes, and an on-time train never has one. There is no way to write
an on-time train that is 40 minutes late.

## Variants with data in Rust

```rust
#[derive(Debug)]
enum Departure {
    OnTime,
    Delayed(u32),
    PlatformChange { from: u32, to: u32 },
    Cancelled(String),
}
```

There are three shapes of variant here:

- `OnTime` carries nothing, as in the last lesson. A variant with no data is a **unit variant**.
- `Delayed(u32)` carries one `u32`, the minutes, in parentheses. A variant whose data is a list of types in
  parentheses is a **tuple variant**, because its data looks like a tuple from [[structs]], and like a tuple's
  values they have no names, only positions. `Cancelled(String)` is one too, carrying a `String` with the
  reason.
- `PlatformChange { from: u32, to: u32 }` carries two named fields in curly brackets, written like a struct's.
  This is a **struct variant**. Use it when the values need names to be clear: two bare numbers, `(2, 5)`,
  would not say which platform is the old one.

Making a value works the way you would guess from the definition: `Departure::Delayed(25)` puts 25 in the
box, and `Departure::PlatformChange { from: 2, to: 5 }` fills in both fields by name.

## Taking the data back out

Data inside a variant is read with `match`. A **pattern**, as in [[decisions]], is the shape written on the left
of an arm's `=>`, and a pattern can name the data it finds: `Departure::Delayed(minutes)` matches any delayed
train, and gives the number inside it the name `minutes` for the rest of that arm. A name made this way is called a
**binding**. Here is the whole board:

```rust
#[derive(Debug)]
enum Departure {
    OnTime,
    Delayed(u32),
    PlatformChange { from: u32, to: u32 },
    Cancelled(String),
}

impl Departure {
    fn describe(&self) -> String {
        match self {
            Departure::OnTime => String::from("on time"),
            Departure::Delayed(minutes) => format!("{} minutes late", minutes),
            Departure::PlatformChange { from, to } => {
                format!("moved from platform {} to {}", from, to)
            }
            Departure::Cancelled(reason) => format!("cancelled: {}", reason),
        }
    }
}

fn main() {
    let board = [
        ("08:15", Departure::OnTime),
        ("08:40", Departure::Delayed(25)),
        ("09:05", Departure::PlatformChange { from: 2, to: 5 }),
        ("09:30", Departure::Cancelled(String::from("no driver"))),
    ];
    for (time, departure) in board {
        println!("{:?}", departure);
        println!("  the {} train is {}", time, departure.describe());
    }
}
```

```console
$ cargo run
   Compiling trains v0.1.0 (/home/learner/lab/enums-and-options/trains)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/trains`
OnTime
  the 08:15 train is on time
Delayed(25)
  the 08:40 train is 25 minutes late
PlatformChange { from: 2, to: 5 }
  the 09:05 train is moved from platform 2 to 5
Cancelled("no driver")
  the 09:30 train is cancelled: no driver
```

What each part does:

- `board` is an array of tuples, each a time and a `Departure`. The four departures are four different
  variants, yet they fit in one array, because they all have the same type, `Departure`.
- `for (time, departure) in board` takes each tuple apart into its two values, as in [[structs]].
- `{:?}` prints a variant with its data: `Delayed(25)`, and for a struct variant the field names too,
  `PlatformChange { from: 2, to: 5 }`. The `String` inside `Cancelled` prints in quotes, as `{:?}` always shows
  text.
- In `describe`, the arm `Departure::Delayed(minutes)` runs only for a delayed train, and `minutes` is its 25.
  `format!`, from [[text]], builds the `String` the method returns.
- `Departure::PlatformChange { from, to }` names both fields. Writing a field's name alone, `from`, is short
  for `from: from`: take the field `from` and call it `from` here. This arm's code is long, so it sits in its
  own `{ }` block; a block's last expression is its value.
- `Departure::Cancelled(reason)` names the `String`, and the arm puts it in the message.

Each binding exists only in its own arm. `minutes` means nothing in the `Cancelled` arm, which is right:
a cancelled train has no minutes.

### Ignoring data you do not need

Sometimes an arm needs the variant but not its data. `_`, the "anything" pattern from [[decisions]], works
inside a variant too: `Departure::Delayed(_)` matches every delayed train and names nothing. For a struct
variant, `..` means "and the other fields, which I do not need": `Departure::PlatformChange { to, .. }` names
only `to`.

## Why not a struct?

You could try to hold a departure in a struct, with a field for every piece of information any departure
might have:

```rust
struct DepartureRecord {
    status: String,
    minutes_late: u32,
    reason: String,
}

fn main() {
    let record = DepartureRecord {
        status: String::from("on time"),
        minutes_late: 40,
        reason: String::from("no driver"),
    };
    println!(
        "{}, {} minutes late, cancelled because: {}",
        record.status, record.minutes_late, record.reason
    );
}
```

```console
$ cargo run
   Compiling records v0.1.0 (/home/learner/lab/enums-and-options/records)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/records`
on time, 40 minutes late, cancelled because: no driver
```

It builds, and it describes a train that is on time, 40 minutes late and cancelled, all at once. Every
`DepartureRecord` has every field, so each one also has to fill in fields that mean nothing for it, and
nothing stops them from saying nonsense. Every piece of code that reads one has to remember which fields to
trust. The enum has none of these problems: each variant holds exactly its own data.

```tip When to choose which
A struct is for things that have **all** of their fields: every book has a title and an author. An enum is
for things that are **one of** several kinds, each with its own details. Real programs combine them: a struct
can have a field whose type is an enum, and a variant can carry a struct.
```

## Check yourself

````quiz
id: predict-balance
question: |
  What does this program print?

  ```rust
  enum Transaction {
      Deposit(u32),
      Withdrawal(u32),
  }

  fn main() {
      let mut balance = 100;
      let log = [Transaction::Deposit(50), Transaction::Withdrawal(30), Transaction::Deposit(5)];
      for transaction in log {
          match transaction {
              Transaction::Deposit(amount) => balance += amount,
              Transaction::Withdrawal(amount) => balance -= amount,
          }
      }
      println!("{}", balance);
  }
  ```
options:
  - text: "125"
    correct: true
  - text: "185"
    why: "The 30 is inside `Withdrawal`, so its arm subtracts it: 100 + 50 - 30 + 5."
  - text: "100"
    why: "Each arm changes `balance` by the amount its binding names."
  - text: "It does not build, because both arms name their data `amount`"
    why: "A binding lives only in its own arm, so two arms can use the same name."
explain: "100 + 50 = 150, then 150 - 30 = 120, then 120 + 5 = 125."
````

````quiz
id: predict-debug-struct-variant
question: |
  `Departure` derives `Debug`, as in the lesson. What does this line print?

  ```rust
  println!("{:?}", Departure::PlatformChange { from: 2, to: 5 });
  ```
options:
  - text: "`PlatformChange { from: 2, to: 5 }`"
    correct: true
  - text: "`Departure::PlatformChange { from: 2, to: 5 }`"
    why: "`{:?}` prints the variant's name without the enum's name in front."
  - text: "`PlatformChange(2, 5)`"
    why: "A struct variant prints its fields with their names, the way they were written."
  - text: "`{ from: 2, to: 5 }`"
    why: "The variant's name, the tag, is printed first."
explain: "The board in the lesson printed exactly this line."
````

````quiz
id: predict-readings
question: |
  What does this program print?

  ```rust
  enum Reading {
      Celsius(f64),
      Missing,
  }

  fn main() {
      let log = [Reading::Celsius(18.5), Reading::Missing, Reading::Celsius(21.0)];
      let mut count = 0;
      let mut total = 0.0;
      for reading in log {
          match reading {
              Reading::Celsius(degrees) => {
                  count += 1;
                  total += degrees;
              }
              Reading::Missing => println!("a reading is missing"),
          }
      }
      println!("{} readings, total {}", count, total);
  }
  ```
options:
  - text: "`a reading is missing`, then `2 readings, total 39.5`"
    correct: true
  - text: "`3 readings, total 39.5`"
    why: "`count` only grows in the `Celsius` arm, and the `Missing` arm prints its line."
  - text: "`a reading is missing`, then `2 readings, total 39.5.0`"
    why: "`{}` prints the `f64` 39.5 as `39.5`."
explain: "The two `Celsius` readings add up to 18.5 + 21.0 = 39.5, and the `Missing` one prints its line when the loop reaches it, before the last line."
````

```quiz
id: which-shape
question: "A shop's discount is either nothing, a percentage, or a fixed amount off with a minimum spend. Which enum fits best?"
options:
  - text: "`enum Discount { NoDiscount, Percent(u32), AmountOff { cents: u32, minimum_spend: u32 } }`"
    correct: true
  - text: "`enum Discount { NoDiscount, Percent, AmountOff }`"
    why: "Then a discount cannot say how many percent or how much off; the numbers have nowhere to go."
  - text: "`struct Discount { percent: u32, cents: u32, minimum_spend: u32 }`"
    why: "Every discount would have all three numbers, even a percentage discount that has no minimum spend."
explain: "Each variant carries exactly what that kind of discount needs. The two numbers of the third get names, so nobody mixes them up."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their packages in `~/lab/enums-and-options`,
if they are not there: `departure_board` and `bank_statement`.

````task
id: delays-with-minutes
title: How late is the train?
goal: |
  `~/lab/enums-and-options/departure_board` shows the morning trains, but a delayed train only says
  `delayed`. Change the `Delayed` variant so that it carries the minutes as a `u32`, make the 08:10 train 5
  minutes late and the 08:45 train 20, and change the `describe` arm so that the program prints:

  ```text
  07:50 on time
  08:10 delayed by 5 minutes
  08:25 cancelled
  08:45 delayed by 20 minutes
  ```

  with no warnings.
hints:
  - "The variant becomes `Delayed(u32),` in the `enum`, and each value on the board then needs its number: `Departure::Delayed(5)`."
  - "In `describe`, name the number in the pattern and use it: `Departure::Delayed(minutes) => format!(\"delayed by {} minutes\", minutes),`."
  - "Build after each change: the compiler lists every place that still uses `Delayed` without its minutes."
folder: /home/learner/lab/enums-and-options/departure_board
setup: |
  @include shared/data.sh
checks:
  - name: The board shows how late each delayed train is
    run: sy-run /home/learner/lab/enums-and-options/departure_board
    expect: |-
      07:50 on time
      08:10 delayed by 5 minutes
      08:25 cancelled
      08:45 delayed by 20 minutes
  - name: The Delayed variant carries a u32
    run: grep -c -E 'Delayed\([[:space:]]*u32[[:space:]]*\)' /home/learner/lab/enums-and-options/departure_board/src/main.rs
    expect: "1"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/enums-and-options/departure_board
    expect: no warnings
solution: |
  cd /home/learner/lab/enums-and-options/departure_board
  cat > src/main.rs <<'RS'
  enum Departure {
      OnTime,
      Delayed(u32),
      Cancelled,
  }

  impl Departure {
      fn describe(&self) -> String {
          match self {
              Departure::OnTime => String::from("on time"),
              Departure::Delayed(minutes) => format!("delayed by {} minutes", minutes),
              Departure::Cancelled => String::from("cancelled"),
          }
      }
  }

  fn main() {
      let board = [
          ("07:50", Departure::OnTime),
          ("08:10", Departure::Delayed(5)),
          ("08:25", Departure::Cancelled),
          ("08:45", Departure::Delayed(20)),
      ];
      for (time, departure) in board {
          println!("{} {}", time, departure.describe());
      }
  }
  RS
  cargo run
````

````task
id: bank-statement
title: A bank statement
goal: |
  `~/lab/enums-and-options/bank_statement` lists an account's transactions, in cents: deposits, withdrawals
  and fees, where a fee also carries the reason for it. The function `apply` is not written yet: its body is
  `todo!()`, a placeholder that stops the program when it runs. Write `apply` so that it returns the balance
  after one transaction: a deposit adds its amount, a withdrawal and a fee subtract theirs, and a fee also
  prints a line saying what it was for. The program should print:

  ```text
  balance: 5000 cents
  balance: 3800 cents
  fee: 150 cents for card replacement
  balance: 3650 cents
  balance: 4450 cents
  ```

  with no warnings.
hints:
  - "Replace `todo!()` with `match transaction { ... }` and an arm for each of the three variants. Each arm's value is the new balance, such as `balance + amount`."
  - "The fee arm needs two things, so give it a block: `Transaction::Fee { amount, reason } => { println!(...); balance - amount }`."
  - "The last expression in the block, with no semicolon, is the arm's value."
folder: /home/learner/lab/enums-and-options/bank_statement
setup: |
  @include shared/data.sh
checks:
  - name: The statement shows each balance and the fee's reason
    run: sy-run /home/learner/lab/enums-and-options/bank_statement
    expect: |-
      balance: 5000 cents
      balance: 3800 cents
      fee: 150 cents for card replacement
      balance: 3650 cents
      balance: 4450 cents
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/enums-and-options/bank_statement
    expect: no warnings
solution: |
  cd /home/learner/lab/enums-and-options/bank_statement
  cat > src/main.rs <<'RS'
  enum Transaction {
      Deposit(i64),
      Withdrawal(i64),
      Fee { amount: i64, reason: String },
  }

  // the balance after one transaction; a fee also prints a line that says what it was for
  fn apply(balance: i64, transaction: Transaction) -> i64 {
      match transaction {
          Transaction::Deposit(amount) => balance + amount,
          Transaction::Withdrawal(amount) => balance - amount,
          Transaction::Fee { amount, reason } => {
              println!("fee: {} cents for {}", amount, reason);
              balance - amount
          }
      }
  }

  fn main() {
      let transactions = [
          Transaction::Deposit(5000),
          Transaction::Withdrawal(1200),
          Transaction::Fee { amount: 150, reason: String::from("card replacement") },
          Transaction::Deposit(800),
      ];
      let mut balance = 0;
      for transaction in transactions {
          balance = apply(balance, transaction);
          println!("balance: {} cents", balance);
      }
  }
  RS
  cargo run
````

````mistakes
- **Leaving the data out when you make a value.** `("08:40", Departure::Delayed),` fails, because a delayed
  train needs its minutes:

  ```text
  error[E0308]: mismatched types
    --> src/main.rs:25:19
     |
   4 |     Delayed(u32),
     |     ------- `Delayed` defines an enum variant constructor here, which should be called
  ...
  25 |         ("08:40", Departure::Delayed),
     |                   ^^^^^^^^^^^^^^^^^^ expected `Departure`, found enum constructor
  ```

  An **enum constructor** is the variant's name used as a little function that builds the value: it still
  needs its data. Write `Departure::Delayed(25)`.
- **Leaving the data out of a pattern.** An arm `Departure::Delayed => ...` fails too:

  ```text
  error[E0532]: expected unit struct, unit variant or constant, found tuple variant `Departure::Delayed`
    --> src/main.rs:13:13
     |
   4 |     Delayed(u32),
     |     ------------ `Departure::Delayed` defined here
  ...
  13 |             Departure::Delayed => String::from("late"),
     |             ^^^^^^^^^^^^^^^^^^ help: use the tuple variant pattern syntax instead: `Departure::Delayed(_)`
  ```

  The pattern must have the variant's shape. Name the data, `Departure::Delayed(minutes)`, or ignore it with
  `Departure::Delayed(_)`.
- **Building a struct variant with parentheses.** `Departure::PlatformChange(2, 5)` fails with
  `error[E0533]: expected value, found struct variant`. A struct variant's fields are given by name:
  `Departure::PlatformChange { from: 2, to: 5 }`.
- **Naming only some fields of a struct variant.** The pattern `Departure::PlatformChange { to }` fails:

  ```text
  error[E0027]: pattern does not mention field `from`
    --> src/main.rs:14:13
     |
  14 |             Departure::PlatformChange { to } => format!("moved to platform {}", to),
     |             ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ missing field `from`
     |
  help: include the missing field in the pattern
     |
  14 |             Departure::PlatformChange { to, from } => format!("moved to platform {}", to),
     |                                           ++++++
  help: if you don't care about this missing field, you can explicitly ignore it
     |
  14 |             Departure::PlatformChange { to, from: _ } => format!("moved to platform {}", to),
     |                                           +++++++++
  help: or always ignore missing fields here
     |
  14 |             Departure::PlatformChange { to, .. } => format!("moved to platform {}", to),
     |                                           ++++
  ```

  The three helps are three fixes: name `from` too, ignore it with `from: _`, or add `..` to say you do not
  need the other fields. When you only need `to`, `..` is the shortest.
- **Data that nothing reads.** If no `match` ever takes the minutes out of `Delayed`, the build warns:

  ```text
  warning: field `0` is never read
  ```

  The program stores data it never uses. `0` is the position of the value inside the parentheses, since a
  tuple variant's values have no names.
````

## Words from this lesson

- **unit variant**: a variant that carries no data, such as `OnTime`.
- **tuple variant**: a variant that carries values by position in parentheses, such as `Delayed(u32)`.
- **struct variant**: a variant that carries named fields in curly brackets, such as `PlatformChange { from: u32, to: u32 }`.
- **tag**: the part of an enum value that says which variant it is.
- **pattern**: the shape on the left of a `match` arm that a value is checked against, such as `Departure::Delayed(minutes)`.
- **binding**: a name a pattern gives to a piece of the value it matched, usable inside that arm.
- **`..`**: in a struct variant's pattern, "the other fields, which I do not need".
- **enum constructor**: a tuple variant's name used on its own, a function that still needs the variant's data.
