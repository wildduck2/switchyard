---
id: matching-every-case
title: Matching every case
summary: "A match on an enum must handle every variant, and the compiler checks that it does. When a new variant is added, the build lists every match that has to learn about it, unless a catch-all arm hides it."
minutes: 35
objectives:
  - Read error E0004 and add the arm it asks for
  - Share an arm between variants with `|`, and add a condition to an arm with a match guard
  - Say what a `_` arm costs when a new variant is added, and when it is still the right choice
sources:
  - title: The Rust Programming Language, The match Control Flow Construct
    url: https://doc.rust-lang.org/book/ch06-02-match.html
  - title: The Rust Reference, Match expressions
    url: https://doc.rust-lang.org/reference/expressions/match-expr.html
  - title: Rust error codes, E0004
    url: https://doc.rust-lang.org/error_codes/E0004.html
resources:
  - title: Rust by Example, Guards
    url: https://doc.rust-lang.org/rust-by-example/flow_control/match/guard.html
    kind: guide
    note: Short examples of match guards, and why the compiler still asks for an arm without one.
  - title: The Rust Programming Language, Pattern Syntax
    url: https://doc.rust-lang.org/book/ch19-03-pattern-syntax.html
    kind: book
    note: "Every kind of pattern in one chapter, including `|`, `..` and guards; read it after this module."
---

## A new way to pay

A shop's till program accepts cash, cards and vouchers. Its code works out a fee for each payment, prints a
receipt line for each, and maybe adds up the day's takings, each in a different function. Then the shop starts
accepting payments by phone. Every one of those functions now has to handle the new kind of payment, and a
function that is forgotten will quietly do the wrong thing.

In many languages, finding those places means searching the code and hoping you found them all. In Rust the
compiler finds them for you, because of one rule.

## The rule: every case, or it does not build

A `match` is **exhaustive**: its arms must cover every value the matched value could have. You met this rule
in [[decisions]], where a `match` on a number needed a `_` arm for the numbers no other arm named. For an
enum, the possible values are its variants, and the compiler knows the full list, so it can check that every
variant has an arm.

```text
  enum Light { Red, Yellow, Green }

  match light {                        Red     -> covered
      Light::Red => ...,               Yellow  -> NOT covered   =>  error E0004
      Light::Green => ...,             Green   -> covered
  }
```

Here is that `match` in a program:

```rust
enum Light {
    Red,
    Yellow,
    Green,
}

fn main() {
    let lights = [Light::Green, Light::Yellow, Light::Red];
    for light in lights {
        match light {
            Light::Red => println!("stop"),
            Light::Green => println!("go"),
        }
    }
}
```

```console
$ cargo build
   Compiling lights v0.1.0 (/home/learner/lab/enums-and-options/lights)
error[E0004]: non-exhaustive patterns: `Light::Yellow` not covered
  --> src/main.rs:10:15
   |
10 |         match light {
   |               ^^^^^ pattern `Light::Yellow` not covered
   |
note: `Light` defined here
  --> src/main.rs:1:6
   |
 1 | enum Light {
   |      ^^^^^
 2 |     Red,
 3 |     Yellow,
   |     ------ not covered
   = note: the matched value is of type `Light`
help: ensure that all possible cases are being handled by adding a match arm with a wildcard pattern or an explicit pattern as shown
   |
12 ~             Light::Green => println!("go"),
13 ~             Light::Yellow => todo!(),
   |

For more information about this error, try `rustc --explain E0004`.
error: could not compile `lights` (bin "lights") due to 1 previous error
```

Read it from the top:

- `non-exhaustive patterns: `Light::Yellow` not covered` is the whole problem in one line: no arm handles a
  yellow light.
- `--> src/main.rs:10:15` and the arrows under `match light` show which `match`.
- The `note` points at the enum's definition and marks `Yellow` as the variant that is not covered.
- The `help` shows the fix: an arm for `Light::Yellow`. Its `todo!()` is a placeholder that builds and
  stops the program if it ever runs; replace it with what the arm should really do.

Add the arm, and the program builds:

```rust
match light {
    Light::Red => println!("stop"),
    Light::Yellow => println!("stop if you safely can"),
    Light::Green => println!("go"),
}
```

```console
$ cargo run
   Compiling lights v0.1.0 (/home/learner/lab/enums-and-options/lights)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/lights`
go
stop if you safely can
stop
```

## The compiler finds every place

Here is the till, with two methods that each match on a `Payment`. A voucher carries its value in cents:

```rust
enum Payment {
    Cash,
    Card,
    Voucher(u32),
}

impl Payment {
    fn fee_in_cents(&self) -> u32 {
        match self {
            Payment::Cash => 0,
            Payment::Card => 30,
            Payment::Voucher(_) => 0,
        }
    }

    fn receipt_line(&self) -> String {
        match self {
            Payment::Cash => String::from("paid in cash"),
            Payment::Card => String::from("paid by card"),
            Payment::Voucher(cents) => format!("paid with a voucher for {} cents", cents),
        }
    }
}

fn main() {
    let payments = [Payment::Card, Payment::Voucher(1500), Payment::Cash];
    for payment in payments {
        println!("{}, fee {} cents", payment.receipt_line(), payment.fee_in_cents());
    }
}
```

```console
$ cargo run
   Compiling till v0.1.0 (/home/learner/lab/enums-and-options/till)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/till`
paid by card, fee 30 cents
paid with a voucher for 1500 cents, fee 0 cents
paid in cash, fee 0 cents
```

Now add a `Mobile` variant to the enum, and a `Payment::Mobile` to the list in `main`, and build again:

```console
$ cargo build
   Compiling till v0.1.0 (/home/learner/lab/enums-and-options/till)
error[E0004]: non-exhaustive patterns: `&Payment::Mobile` not covered
  --> src/main.rs:10:15
   |
10 |         match self {
   |               ^^^^ pattern `&Payment::Mobile` not covered
   |
note: `Payment` defined here
  --> src/main.rs:1:6
   |
 1 | enum Payment {
   |      ^^^^^^^
...
 5 |     Mobile,
   |     ------ not covered
   = note: the matched value is of type `&Payment`
help: ensure that all possible cases are being handled by adding a match arm with a wildcard pattern or an explicit pattern as shown
   |
13 ~             Payment::Voucher(_) => 0,
14 ~             &Payment::Mobile => todo!(),
   |

error[E0004]: non-exhaustive patterns: `&Payment::Mobile` not covered
  --> src/main.rs:18:15
   |
18 |         match self {
   |               ^^^^ pattern `&Payment::Mobile` not covered
   |
note: `Payment` defined here
  --> src/main.rs:1:6
   |
 1 | enum Payment {
   |      ^^^^^^^
...
 5 |     Mobile,
   |     ------ not covered
   = note: the matched value is of type `&Payment`
help: ensure that all possible cases are being handled by adding a match arm with a wildcard pattern or an explicit pattern as shown
   |
21 ~             Payment::Voucher(cents) => format!("paid with a voucher for {} cents", cents),
22 ~             &Payment::Mobile => todo!(),
   |

For more information about this error, try `rustc --explain E0004`.
error: could not compile `till` (bin "till") due to 2 previous errors
```

Two errors, one for each `match` that does not know about phones yet: line 10, in `fee_in_cents`, and line
18, in `receipt_line`. In a program with fifty matches on `Payment`, you would get a list of exactly the
fifty places to update. Nothing can be forgotten.

The `&` in `&Payment::Mobile` is there because the methods take `&self`: `self` is a payment the method has
been lent, not one it owns, and `match self` matches that lent value. You do not need the `&` in your own
arms; `Payment::Mobile =>` works, like the other arms. [[memory-and-ownership]] explains lending in full.

## The catch-all arm, and what it hides

The `_` pattern matches anything, so a `match` with a `_` arm at the end always covers every case. It is
tempting to write the fee like this, since only cards cost anything:

```rust
fn fee_in_cents(&self) -> u32 {
    match self {
        Payment::Card => 30,
        _ => 0,
    }
}
```

Now add `Mobile`, which the payment company charges 20 cents for, and give it a receipt line. The program
builds without a word, because `_` covers `Mobile` too:

```console
$ cargo run
   Compiling till v0.1.0 (/home/learner/lab/enums-and-options/till)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/till`
paid by card, fee 30 cents
paid with a voucher for 1500 cents, fee 0 cents
paid in cash, fee 0 cents
paid by phone, fee 0 cents
```

The last line is wrong: phone payments cost the shop 20 cents each, and the program says nothing. The `_` arm
answered for a variant that did not exist when it was written. When you match on your own enum, list the
variants by name, and the compiler will stop you when a new one appears.

### Sharing an arm with |

Listing every variant does not mean repeating yourself. `|`, read "or", lets several patterns share one arm,
as it joined numbers in [[decisions]]:

```rust
fn fee_in_cents(&self) -> u32 {
    match self {
        Payment::Card => 30,
        Payment::Mobile => 20,
        Payment::Cash | Payment::Voucher(_) => 0,
    }
}
```

```console
$ cargo run
   Compiling till v0.1.0 (/home/learner/lab/enums-and-options/till)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/till`
paid by card, fee 30 cents
paid with a voucher for 1500 cents, fee 0 cents
paid in cash, fee 0 cents
paid by phone, fee 20 cents
```

`Payment::Cash | Payment::Voucher(_) => 0` reads "cash or any voucher: no fee". It names both variants, so a
new variant is still caught.

```tip When _ is still right
Use `_` when the cases cannot all be listed: a `match` on a number has billions of values, and a `match` on
text has endless ones. For an enum, `_` is fine when "everything else" truly means everything, including
variants nobody has thought of yet. If you are not sure, list them.
```

### Arms are tried from the top

Rust tries the arms in order and runs the first that fits. A `_` arm placed first catches everything, and the
arms after it can never run. The compiler warns, and builds anyway:

```rust
match self {
    _ => 0,
    Payment::Card => 30,
    Payment::Mobile => 20,
}
```

```console
$ cargo run
   Compiling till v0.1.0 (/home/learner/lab/enums-and-options/till)
warning: unreachable pattern
  --> src/main.rs:12:13
   |
11 |             _ => 0,
   |             - matches any value
12 |             Payment::Card => 30,
   |             ^^^^^^^^^^^^^ no value can reach this
   |
   = note: `#[warn(unreachable_patterns)]` (part of `#[warn(unused)]`) on by default

warning: unreachable pattern
  --> src/main.rs:13:13
   |
11 |             _ => 0,
   |             - matches any value
12 |             Payment::Card => 30,
13 |             Payment::Mobile => 20,
   |             ^^^^^^^^^^^^^^^ no value can reach this

warning: `till` (bin "till") generated 2 warnings
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/till`
paid by card, fee 0 cents
paid with a voucher for 1500 cents, fee 0 cents
paid in cash, fee 0 cents
paid by phone, fee 0 cents
```

An **unreachable pattern** is an arm no value can ever get to. Put the specific arms first and the general
ones last.

## A condition on an arm: match guards

Sometimes the variant alone does not decide. Say a voucher worth more than 50.00 needs a manager's signature.
A **match guard** is `if` and a condition written after a pattern: the arm runs only when the pattern fits
**and** the condition is `true`.

```rust
enum Payment {
    Cash,
    Card,
    Voucher(u32),
}

fn main() {
    let payments = [Payment::Voucher(1500), Payment::Card, Payment::Voucher(8000), Payment::Cash];
    for payment in payments {
        let check = match payment {
            Payment::Voucher(cents) if cents > 5000 => "ask a manager to sign the voucher",
            Payment::Voucher(_) => "check the date on the voucher",
            Payment::Cash | Payment::Card => "nothing to check",
        };
        println!("{}", check);
    }
}
```

```console
$ cargo run
   Compiling guard v0.1.0 (/home/learner/lab/enums-and-options/guard)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/guard`
check the date on the voucher
nothing to check
ask a manager to sign the voucher
nothing to check
```

- `Payment::Voucher(cents) if cents > 5000` fits a voucher, names its value `cents`, then checks the guard.
  The 8000 voucher passes it. The 1500 voucher fits the pattern but fails the guard, so Rust moves on to the
  next arm.
- `Payment::Voucher(_)` catches every voucher the first arm let through.
- The `match` gives a value, as in [[decisions]], and `let check =` keeps it. Every arm gives the same type,
  a piece of text.

The compiler cannot work out what a guard's condition will be when the program runs, so it never counts a
guarded arm as covering anything. Take out the `Payment::Voucher(_)` arm and the build fails:

```text
error[E0004]: non-exhaustive patterns: `Payment::Voucher(_)` not covered
   = note: match arms with guards don't count towards exhaustivity
```

A guarded arm always needs a plain arm for the same variant somewhere after it.

## Check yourself

````quiz
id: predict-postage
question: |
  What does this program print?

  ```rust
  enum Parcel {
      Letter,
      Packet(u32),
  }

  fn postage(parcel: Parcel) -> u32 {
      match parcel {
          Parcel::Letter => 1,
          Parcel::Packet(grams) if grams > 1000 => 9,
          Parcel::Packet(grams) if grams > 500 => 5,
          Parcel::Packet(_) => 3,
      }
  }

  fn main() {
      let mut total = 0;
      for parcel in [Parcel::Packet(1200), Parcel::Letter, Parcel::Packet(700), Parcel::Packet(500)] {
          total += postage(parcel);
      }
      println!("{}", total);
  }
  ```
options:
  - text: "18"
    correct: true
  - text: "20"
    why: "500 is not greater than 500, so the 500-gram packet fails the second guard and costs 3, not 5."
  - text: "27"
    why: "Only the first arm that fits runs. The 1200-gram packet costs 9 and stops there."
  - text: "It does not build, because guarded arms do not count"
    why: "The plain `Parcel::Packet(_)` arm at the end covers every packet, so the match is exhaustive."
explain: "9 for 1200 grams, 1 for the letter, 5 for 700 grams and 3 for 500 grams: 18."
````

````quiz
id: predict-wildcard-first
question: |
  The till's fee method is written with `_` first. What does the program print for the card payment?

  ```rust
  fn fee_in_cents(&self) -> u32 {
      match self {
          _ => 0,
          Payment::Card => 30,
          Payment::Mobile => 20,
      }
  }
  ```
options:
  - text: "`paid by card, fee 0 cents`, with two warnings when it builds"
    correct: true
  - text: "`paid by card, fee 30 cents`"
    why: "Arms are tried from the top, and `_` fits every payment, so the `Card` arm is never reached."
  - text: "Nothing: the build fails with E0004"
    why: "`_` covers every case, so the match is exhaustive. The two arms after it are only warned about, as unreachable patterns."
explain: "The first arm that fits wins. Put specific arms before general ones."
````

```quiz
id: new-variant-three-matches
question: "An enum is matched in three places, each listing every variant by name with no `_` arm. You add a variant. What happens when you build?"
options:
  - text: "Three E0004 errors, one at each match"
    correct: true
  - text: It builds, and the new variant goes to whichever arm is last
    why: "Without `_`, no arm fits the new variant, and a match must cover every case."
  - text: "One error, at the enum's definition"
    why: "The enum is fine. Each match that does not handle the new variant is reported on its own."
explain: "This is the point of listing the variants: the build is a to-do list of every place that needs the new case."
```

```quiz
id: or-pattern
question: "Which arm means \"a cash payment or a card payment\"?"
options:
  - text: "`Payment::Cash | Payment::Card => ...`"
    correct: true
  - text: "`Payment::Cash || Payment::Card => ...`"
    why: "`||` combines two `bool` values. In a pattern, \"or\" is a single `|`."
  - text: "`Payment::Cash, Payment::Card => ...`"
    why: "A comma ends an arm. Two patterns in one arm are joined with `|`."
explain: "`|` lets several patterns share one arm, and each is still named, so the compiler still checks every variant."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their packages in `~/lab/enums-and-options`,
if they are not there: `shipping` and `ticket_prices`.

````task
id: parcel-lockers
title: Parcel lockers
goal: |
  An online shop has started delivering to parcel lockers, and `~/lab/enums-and-options/shipping` has a new
  variant, `Locker(u32)`, which carries the locker's number. The program does not build, because neither
  `match` handles it. Add the arms: delivery to a locker costs 199 cents, and its label says
  `deliver to locker` and the number. List every variant by name, with no `_ =>` arm. The program should print:

  ```text
  send by post: 495 cents
  deliver to locker 17: 199 cents
  collect from the shop: 0 cents
  send by courier: 1250 cents
  shipping total: 1944 cents
  ```

  with no warnings.
hints:
  - "Build first and read the two E0004 errors: each names a line with a `match` that needs a `Shipping::Locker` arm."
  - "In `label`, name the number in the pattern: `Shipping::Locker(number) => format!(\"deliver to locker {}\", number),`."
  - "In `cost_in_cents`, the cost does not depend on the number, so `Shipping::Locker(_) => 199,` is enough."
folder: /home/learner/lab/enums-and-options/shipping
setup: |
  @include shared/matching.sh
checks:
  - name: The program prints each order's shipping and the total
    run: sy-run /home/learner/lab/enums-and-options/shipping
    expect: |-
      send by post: 495 cents
      deliver to locker 17: 199 cents
      collect from the shop: 0 cents
      send by courier: 1250 cents
      shipping total: 1944 cents
  - name: src/main.rs has no _ => arm
    run: grep -c -E '(^|[^[:alnum:]_])_[[:space:]]*=>' /home/learner/lab/enums-and-options/shipping/src/main.rs
    expect: "0"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/enums-and-options/shipping
    expect: no warnings
solution: |
  cd /home/learner/lab/enums-and-options/shipping
  cat > src/main.rs <<'RS'
  enum Shipping {
      Pickup,
      Post,
      Courier,
      Locker(u32),
  }

  impl Shipping {
      fn cost_in_cents(&self) -> u32 {
          match self {
              Shipping::Pickup => 0,
              Shipping::Post => 495,
              Shipping::Courier => 1250,
              Shipping::Locker(_) => 199,
          }
      }

      fn label(&self) -> String {
          match self {
              Shipping::Pickup => String::from("collect from the shop"),
              Shipping::Post => String::from("send by post"),
              Shipping::Courier => String::from("send by courier"),
              Shipping::Locker(number) => format!("deliver to locker {}", number),
          }
      }
  }

  fn main() {
      let orders = [Shipping::Post, Shipping::Locker(17), Shipping::Pickup, Shipping::Courier];
      let mut total = 0;
      for shipping in orders {
          println!("{}: {} cents", shipping.label(), shipping.cost_in_cents());
          total += shipping.cost_in_cents();
      }
      println!("shipping total: {} cents", total);
  }
  RS
  cargo run
````

````task
id: cinema-tickets
title: Cinema tickets
goal: |
  A cinema's program in `~/lab/enums-and-options/ticket_prices` charges the wrong prices: its `match` has a
  `_ => 900` arm that charges seniors and groups like adults. Replace it with arms that name every variant:

  - an adult pays 900 cents;
  - a child or a senior pays 450, in one arm that uses `|`;
  - a group, `Group(people)`, pays 700 per person, but a group of 10 or more pays 600 per person, with a match
    guard.

  The program should print:

  ```text
  adult: 900 cents
  senior: 450 cents
  child: 450 cents
  group of 4: 2800 cents
  group of 12: 7200 cents
  ```

  with no `_ =>` arm and no warnings.
hints:
  - "Two arms for groups, the guarded one first: `Ticket::Group(people) if people >= 10 => people * 600,` and then `Ticket::Group(people) => people * 700,`."
  - "`Ticket::Child | Ticket::Senior => 450,` covers both half-price tickets in one arm."
folder: /home/learner/lab/enums-and-options/ticket_prices
setup: |
  @include shared/matching.sh
checks:
  - name: Every ticket costs the right price
    run: sy-run /home/learner/lab/enums-and-options/ticket_prices
    expect: |-
      adult: 900 cents
      senior: 450 cents
      child: 450 cents
      group of 4: 2800 cents
      group of 12: 7200 cents
  - name: src/main.rs has no _ => arm
    run: grep -c -E '(^|[^[:alnum:]_])_[[:space:]]*=>' /home/learner/lab/enums-and-options/ticket_prices/src/main.rs
    expect: "0"
  - name: Child and Senior share an arm with |, and a Group arm has a guard
    run: |
      grep -c -E 'Ticket::(Child|Senior)[[:space:]]*\|[[:space:]]*Ticket::(Child|Senior)' /home/learner/lab/enums-and-options/ticket_prices/src/main.rs
      grep -c -E 'Ticket::Group\([[:alnum:]_]+\)[[:space:]]+if ' /home/learner/lab/enums-and-options/ticket_prices/src/main.rs
    expect: |-
      1
      1
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/enums-and-options/ticket_prices
    expect: no warnings
solution: |
  cd /home/learner/lab/enums-and-options/ticket_prices
  cat > src/main.rs <<'RS'
  enum Ticket {
      Adult,
      Child,
      Senior,
      Group(u32),
  }

  // the price in cents; children and seniors pay half, and a group pays per person
  fn price_in_cents(ticket: Ticket) -> u32 {
      match ticket {
          Ticket::Adult => 900,
          Ticket::Child | Ticket::Senior => 450,
          Ticket::Group(people) if people >= 10 => people * 600,
          Ticket::Group(people) => people * 700,
      }
  }

  fn main() {
      let sales = [
          ("adult", Ticket::Adult),
          ("senior", Ticket::Senior),
          ("child", Ticket::Child),
          ("group of 4", Ticket::Group(4)),
          ("group of 12", Ticket::Group(12)),
      ];
      for (label, ticket) in sales {
          println!("{}: {} cents", label, price_in_cents(ticket));
      }
  }
  RS
  cargo run
````

````mistakes
- **A missing arm.** `error[E0004]: non-exhaustive patterns` names the variant no arm covers. Add an arm for
  it, or, if it shares an answer with another variant, join the two with `|`.
- **Forgetting the enum's name in a pattern.** Writing `Red =>` instead of `Light::Red =>` does not match the
  variant: a bare name in a pattern makes a new variable that matches anything. Rust stops you:

  ```text
  error[E0170]: pattern binding `Red` is named the same as one of the variants of the type `Light`
    --> src/main.rs:11:13
     |
  11 |             Red => println!("stop"),
     |             ^^^ help: to match on the variant, qualify the path: `Light::Red`
  ```

  The same build also warns that the arms after it are unreachable, since the first one catches everything.
  Write the path, `Light::Red`.
- **Comparing a lent value in a guard.** In a method that takes `&self`, the names a pattern binds are lent
  too, so `Payment::Voucher(cents) if cents > 5000` fails:

  ```text
  error[E0308]: mismatched types
    --> src/main.rs:10:48
     |
  10 |             Payment::Voucher(cents) if cents > 5000 => true,
     |                                                ^^^^ expected `&u32`, found integer
     |
  help: consider dereferencing the borrow
     |
  10 |             Payment::Voucher(cents) if *cents > 5000 => true,
     |                                        +
  ```

  `&u32` is "a lent `u32`". Write `*cents`, as the help says: the `*` reads the number that `cents` was lent.
  [[memory-and-ownership]] explains `&` and `*`. Printing and arithmetic work on lent numbers without it.
- **A `_` arm first.** Every arm after it is an `unreachable pattern` warning, and only the `_` arm ever runs.
- **A `_` arm that hides a new variant.** No error and no warning: the program just gives the wrong answer for
  the new variant. List the variants of your own enums by name.
````

## Words from this lesson

- **exhaustive**: covering every possible value; a `match` must be, or the program does not build.
- **E0004**: the error for a `match` that is not exhaustive; it names the case no arm covers.
- **`_` (wildcard pattern)**: a pattern that matches any value; as a last arm it covers every case left, including variants added later.
- **`|` in a pattern**: "or", letting several patterns share one arm.
- **unreachable pattern**: an arm that no value can reach because an earlier arm catches everything it would.
- **match guard**: `if` and a condition after a pattern; the arm runs only when the pattern fits and the condition is `true`.
