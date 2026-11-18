---
id: associated-functions
title: Associated functions and constructors
summary: "An associated function belongs to a type but works on no value, so it has no `self` and is called with the type's name, as in `Book::new(...)`. The most common one is a constructor, `new`, which builds a value with every field right, so the rules a value must keep hold from the start."
minutes: 35
objectives:
  - Write an associated function in an `impl` block and call it as `Type::name(...)`
  - Write a constructor `new` that builds a value, using `Self` and the field init shorthand
  - Make a constructor and the methods after it keep a rule about the fields true for every value
  - Tell an associated function from a method, and read the errors for calling one like the other
sources:
  - title: The Rust Programming Language, Method Syntax, Associated Functions
    url: https://doc.rust-lang.org/book/ch05-03-method-syntax.html#associated-functions
  - title: The Rust Programming Language, Using the Field Init Shorthand
    url: https://doc.rust-lang.org/book/ch05-01-defining-structs.html#using-the-field-init-shorthand
  - title: Rust API Guidelines, Constructors are static, inherent methods
    url: https://rust-lang.github.io/api-guidelines/predictability.html#constructors-are-static-inherent-methods-c-ctor
resources:
  - title: Rust by Example, Associated functions and Methods
    url: https://doc.rust-lang.org/rust-by-example/fn/methods.html
    kind: guide
    note: "A `Point` with the constructors `origin` and `new`, next to methods, in one runnable program."
  - title: The Rust standard library, String::new
    url: https://doc.rust-lang.org/std/string/struct.String.html#method.new
    kind: reference
    note: "The constructor you have been calling since the text module, documented the same way yours would be."
---

## Making values the right way, every time

Every book in the library program starts with one copy, and every time you made one you wrote
`String::from` twice and `copies: 1` by hand. Forget the `copies` line once, and the program does not build;
type `copies: 0` by mistake, and it builds and is wrong. A thermostat has a worse problem: nothing stops a
program from making one set to 90 degrees.

What you want is one place that knows how to make a book, or a thermostat, correctly, and that every part of
the program uses. That place is a function that belongs to the type: a constructor.

## The idea: functions of the type, not of one value

A method works on one value, the one before the dot. Some functions belong to a type but have no value to
work on yet, because their job is to make one. They are **associated functions**: written in the type's
`impl` block, with no `self`, and called with the type's name and two colons. You have used them since
[[text]] and [[lists]]: `String::new()`, `String::from("milk")` and `Vec::new()` are associated functions
of `String` and `Vec`. Rust's own documents and error messages use the word for every function in an `impl`
block, methods too; in this course, as in most talk about Rust, an associated function is one without `self`.

An associated function that makes a new value of its type is a **constructor**. Rust has no special keyword
for it; by habit, the main one is called `new`.

```text
   Book::new("Dune", "Frank Herbert", 1965)          dune.available()
   ----  ---                                        ----  ---------
    |     an associated function: no self,           |     a method: works on
    |     it makes a new Book and returns it         |     this one value
    the type it belongs to                           the value before the dot
```

## A constructor in Rust

Make a project for this lesson's examples:

```console runnable
$ mkdir -p ~/lab/structs
$ cd ~/lab/structs
$ cargo new constructors
    Creating binary (application) `constructors` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd constructors
```

Put this program in `src/main.rs` and run it:

```rust
struct Book {
    title: String,
    author: String,
    year: u32,
    copies: u32,
}

impl Book {
    fn new(title: &str, author: &str, year: u32) -> Book {
        Book {
            title: String::from(title),
            author: String::from(author),
            year: year,
            copies: 1,
        }
    }
}

fn main() {
    let hobbit = Book::new("The Hobbit", "J. R. R. Tolkien", 1937);
    let dune = Book::new("Dune", "Frank Herbert", 1965);

    println!("{} by {}, {}: {} copy", hobbit.title, hobbit.author, hobbit.year, hobbit.copies);
    println!("{} by {}, {}: {} copy", dune.title, dune.author, dune.year, dune.copies);
}
```

```console runnable
$ cargo run
   Compiling constructors v0.1.0 (/home/learner/lab/structs/constructors)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/constructors`
The Hobbit by J. R. R. Tolkien, 1937: 1 copy
Dune by Frank Herbert, 1965: 1 copy
```

- `fn new(title: &str, author: &str, year: u32) -> Book` is in `impl Book`, but its parameters have no
  `self`, so it is an associated function, not a method. It returns a `Book`.
- Its body is one struct value, the last expression with no semicolon, so that is what it returns. It turns
  each `&str` into a `String` and sets `copies` to 1, so no caller has to remember either.
- `Book::new(...)` calls it. `::` is the **path separator**: `Book::new` reads "the `new` that belongs to
  `Book`". A method call uses a dot after a value; an associated function uses `::` after a type.
- The parameters are `&str`, so a caller can pass text in quotes, `"Dune"`, and the constructor does the
  `String::from` once, inside.

## `Self` and the field init shorthand

Two small things make constructors shorter. Inside an `impl` block, **`Self`**, with a capital S, is another
name for the type the block is for, here `Book`. And when a variable has the same name as a field,
`year: year` can be written `year` alone; that is the **field init shorthand**, init being short for
initialize, to give a first value:

```rust
struct Book {
    title: String,
    author: String,
    year: u32,
    copies: u32,
}

impl Book {
    fn new(title: &str, author: &str, year: u32) -> Self {
        Self {
            title: String::from(title),
            author: String::from(author),
            year,
            copies: 1,
        }
    }
}

fn main() {
    let dune = Book::new("Dune", "Frank Herbert", 1965);
    println!("{} by {}, {}: {} copy", dune.title, dune.author, dune.year, dune.copies);
}
```

```console runnable
$ cargo run
   Compiling constructors v0.1.0 (/home/learner/lab/structs/constructors)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/constructors`
Dune by Frank Herbert, 1965: 1 copy
```

`-> Self` and `Self { ... }` mean exactly `-> Book` and `Book { ... }`. If the struct is renamed one day,
the `impl` block does not need to change. Keep the two spellings apart: `Self` is the type, and `self`, the
lowercase one, is the value a method works on.

## A constructor that keeps the rules

A room thermostat should only ever be set between 5 and 30 degrees: below 5, the pipes can freeze; above 30,
something has gone wrong. A rule like that, about a value's fields, which must be true for every value at
every moment, is called an **invariant**: it does not vary. A constructor is where an invariant starts to
hold, and every method that changes the value must keep it holding:

```rust
const LOWEST: i32 = 5;
const HIGHEST: i32 = 30;

struct Thermostat {
    target: i32,
}

impl Thermostat {
    fn new(target: i32) -> Self {
        let mut safe = target;
        if safe < LOWEST {
            safe = LOWEST;
        }
        if safe > HIGHEST {
            safe = HIGHEST;
        }
        Self { target: safe }
    }

    fn frost_guard() -> Self {
        Self::new(LOWEST)
    }

    fn warmer(&mut self) {
        if self.target < HIGHEST {
            self.target += 1;
        }
    }
}

fn main() {
    let living_room = Thermostat::new(21);
    let sauna = Thermostat::new(90);
    let mut garage = Thermostat::frost_guard();
    garage.warmer();

    println!("living room: {}", living_room.target);
    println!("sauna: {}", sauna.target);
    println!("garage: {}", garage.target);
}
```

```console runnable
$ cargo run
   Compiling constructors v0.1.0 (/home/learner/lab/structs/constructors)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/constructors`
living room: 21
sauna: 30
garage: 6
```

- `LOWEST` and `HIGHEST` are constants, from [[variables-and-state]], so the limits are written once.
- `new` takes whatever number it is given and keeps it between the limits: 21 stays 21, and 90 becomes 30.
  Every thermostat starts valid, whatever the caller asked for.
- `frost_guard` is a second constructor, named after what it makes: a thermostat that only keeps the frost
  away. It calls `Self::new`, so the rule lives in one place.
- `warmer` is a method that changes the value, and it keeps the invariant too: it never goes past 30.

A type may have as many constructors as it needs, each with a name that says which value it makes.

Here the constructor quietly fixes a bad number. Some input cannot be fixed, such as a book with no title;
then the right answer is to refuse it, and [[errors-as-values]] shows how a constructor says "no" with a
value the caller must look at.

### Keeping the rules inside the type

Putting a value's rules inside its type, so that the code that uses a thermostat never has to check its
target, is called **encapsulation**: the details are kept in a capsule, the type, with a few ways in. It is
the abstraction from [[functions]], for a whole type: the rest of the program uses a thermostat by what its
functions do, not by how they keep the rule. Here the capsule still has a hole, because any code can write
`Thermostat { target: 90 }` and skip `new`. [[organizing-code]] shows how to put a type in a part of the
program of its own and make its fields **private**, hidden from the code outside that part, so that the
constructor is the only way to make a value. Until then, make values with the constructor, out of habit.

## When it goes wrong

The most common slip is calling an associated function with a dot, like a method:

```rust
struct Thermostat {
    target: i32,
}

impl Thermostat {
    fn new(target: i32) -> Self {
        Self { target }
    }
}

fn main() {
    let hall = Thermostat.new(19);
    println!("{}", hall.target);
}
```

```console runnable
$ cargo run
   Compiling constructors v0.1.0 (/home/learner/lab/structs/constructors)
error[E0423]: cannot find value `Thermostat` in this scope
  --> src/main.rs:12:16
   |
12 |     let hall = Thermostat.new(19);
   |                ^^^^^^^^^^
   |
   = note: a struct named `Thermostat` exists in another namespace
help: use the path separator to refer to an item
   |
12 -     let hall = Thermostat.new(19);
12 +     let hall = Thermostat::new(19);
   |

For more information about this error, try `rustc --explain E0423`.
error: could not compile `constructors` (bin "constructors") due to 1 previous error
```

A dot comes after a value, so Rust looks for a value, a variable, called `Thermostat`, and finds none. The
note says why the name still looks familiar: Rust keeps the names of types and the names of values in
separate lists, called **namespaces**, and `Thermostat` is in the list of types. The help shows the fix,
with `-` for the line to remove and `+` for the line to put in its place: `Thermostat::new(19)`.

```mistakes Common mistakes
- **A dot after the type.** ``error[E0423]: cannot find value `Thermostat` in this scope ``: an associated function is called with `::`, as in `Thermostat::new(19)`.
- **An associated function called on a value.** `hall.new(21)` gives ``error[E0599]: no method named `new` found for struct `Thermostat` in the current scope ``, with "this is an associated function, not a method" under it. Call it on the type: `Thermostat::new(21)`.
- **Leaving out an argument.** `Thermostat::new()` gives ``error[E0061]: this function takes 1 argument but 0 arguments were supplied``, and names the type of the missing one, `i32`.
- **A lowercase `self` as the return type.** `fn new(target: i32) -> self` gives ``error[E0573]: expected type, found module `self` ``, and the help says to mind the capital letter: `Self` is the type.
- **Calling `new` with no type in front.** `let hall = new(19);` gives ``error[E0425]: cannot find function `new` in this scope ``: `new` belongs to a type, so write the type's name before it.
```

## Check yourself

````quiz
id: thermostat-limits
question: |
  What does this program print?

  ```rust
  const LOWEST: i32 = 5;
  const HIGHEST: i32 = 30;

  struct Thermostat {
      target: i32,
  }

  impl Thermostat {
      fn new(target: i32) -> Self {
          let mut safe = target;
          if safe < LOWEST {
              safe = LOWEST;
          }
          if safe > HIGHEST {
              safe = HIGHEST;
          }
          Self { target: safe }
      }

      fn warmer(&mut self) {
          if self.target < HIGHEST {
              self.target += 1;
          }
      }
  }

  fn main() {
      let mut office = Thermostat::new(29);
      office.warmer();
      office.warmer();
      office.warmer();
      let cellar = Thermostat::new(-4);
      println!("{} {}", office.target, cellar.target);
  }
  ```
options:
  - text: "`30 5`"
    correct: true
  - text: "`32 -4`"
    why: "`warmer` stops at `HIGHEST`, and `new` raises anything below `LOWEST` to 5."
  - text: "`30 -4`"
    why: "-4 goes through `new` too, and -4 < 5, so `safe` becomes 5."
explain: "The office goes 29, 30, 30, 30: once at 30, `warmer` changes nothing. The cellar's -4 becomes 5 in `new`."
````

````quiz
id: money-carry
question: |
  What does this program print?

  ```rust
  struct Money {
      euros: u32,
      cents: u32,
  }

  impl Money {
      fn new(euros: u32, cents: u32) -> Self {
          Self {
              euros: euros + cents / 100,
              cents: cents % 100,
          }
      }

      fn to_text(&self) -> String {
          format!("{}.{:02}", self.euros, self.cents)
      }
  }

  fn main() {
      let price = Money::new(3, 250);
      let tip = Money::new(0, 5);
      println!("{} {}", price.to_text(), tip.to_text());
  }
  ```
options:
  - text: "`5.50 0.05`"
    correct: true
  - text: "`3.250 0.5`"
    why: "`new` moves every whole 100 cents into the euros: 250 cents is 2 euros and 50 cents."
  - text: "`5.50 0.5`"
    why: "`{:02}` prints the 5 cents at least two digits wide, filled with a zero: `05`."
explain: "250 / 100 is 2, so 3 + 2 = 5 euros, and 250 % 100 is 50 cents. The rule \"cents is below 100\" holds for every `Money` that `new` makes."
````

````quiz
id: score-constructors
question: |
  What does this program print?

  ```rust
  struct Score {
      points: u32,
  }

  impl Score {
      fn new(points: u32) -> Self {
          if points > 100 {
              Self { points: 100 }
          } else {
              Self { points }
          }
      }

      fn zero() -> Self {
          Self::new(0)
      }
  }

  fn main() {
      let a = Score::new(104);
      let b = Score::zero();
      let c = Score::new(57);
      println!("{} {} {}", a.points, b.points, c.points);
  }
  ```
options:
  - text: "`100 0 57`"
    correct: true
  - text: "`104 0 57`"
    why: "104 > 100, so `new` takes the first branch and makes a score of 100."
  - text: "`100 100 57`"
    why: "`zero` calls `new(0)`, and 0 is not above 100, so the second branch keeps it: `Self { points }` is `Self { points: 0 }`."
explain: "`Self { points }` is the field init shorthand for `Self { points: points }`."
````

```quiz
id: call-associated
question: "`Thermostat` has `fn new(target: i32) -> Self` in its `impl` block. Which line makes a thermostat set to 19?"
options:
  - text: "`let hall = Thermostat::new(19);`"
    correct: true
  - text: "`let hall = Thermostat.new(19);`"
    why: "A dot comes after a value. After a type, write `::`. This is E0423."
  - text: "`let hall = new(19);`"
    why: "`new` belongs to `Thermostat`, so its name must come first: E0425, cannot find function `new`."
explain: "An associated function has no `self`, so it is called on the type, with the path separator `::`."
```

```quiz
id: self-and-self
question: "Inside `impl Book { ... }`, what is the difference between `Self` and `self`?"
options:
  - text: "`Self` is the type, `Book`; `self` is the value a method was called on"
    correct: true
  - text: There is none; Rust does not mind the capital letter
    why: "Rust minds capitals everywhere. `-> self` is E0573, expected type, found module `self`."
  - text: "`self` is the type and `Self` is the value"
    why: "It is the other way round: types start with a capital letter in Rust."
explain: "`fn new() -> Self` returns a `Book`; `fn describe(&self)` works on one book."
```

```quiz
id: why-constructor
question: "Why give `Thermostat` a constructor `new` that keeps the target between 5 and 30?"
options:
  - text: So every thermostat starts valid, and the code that uses one never has to check its target
    correct: true
  - text: Because Rust does not allow struct values to be made without a function
    why: "`Thermostat { target: 21 }` works. The constructor is there to make every value obey the rule."
  - text: Because `new` is a keyword that Rust calls by itself
    why: "`new` is an ordinary name, used by habit. Nothing calls it unless the program does."
explain: "The rule, an invariant, is kept in one place: the constructor makes it true, and the methods keep it true."
```

## Practice

The **Prepare the sandbox for this task** button makes each task's project in `~/lab/structs`, if it is
not there already, so pressing it again never throws away your work.

```task
id: clock-constructor
title: A clock that is always right
goal: |
  `~/lab/structs/clock` has a `Time` struct with an hour and a minute. Its invariant is that `hour` is 0 to 23 and `minute` is 0 to 59. The method `later` adds minutes and leaves the rest to the constructor, but the two associated functions are `todo!()`. Write them:

  - `Time::new(hour, minute)` makes a valid time from any numbers: minutes past 59 carry into the hour, and hours past 23 start again from 0. So `Time::new(9, 75)` is 10:15, `Time::new(25, 0)` is 01:00, and `Time::new(23, 61)` is 00:01.
  - `Time::midnight()` makes 00:00.

  The program should then print these four lines, with no warnings:

  ```text
  the film starts at 10:15
  the film ends at 11:05
  the night bus leaves at 00:15
  midnight is 00:00
  ```
hints:
  - "Work in minutes: `let total = hour * 60 + minute;` is the time in minutes since midnight."
  - "From the total, the hour is `total / 60 % 24`, which wraps past 23, and the minute is `total % 60`."
  - "`midnight` can call the constructor you just wrote: `Self::new(0, 0)`."
folder: /home/learner/lab/structs/clock
setup: |
  @include shared/associated-functions.sh
checks:
  - name: The program prints the four times
    run: sy-run /home/learner/lab/structs/clock
    expect: |-
      the film starts at 10:15
      the film ends at 11:05
      the night bus leaves at 00:15
      midnight is 00:00
  - name: Time::new and Time::midnight always make a valid time
    run: |
      sy-test /home/learner/lab/structs/clock <<'RS'
      include!("../src/main.rs");
      fn parts(t: Time) -> (u32, u32) { (t.hour, t.minute) }
      #[test]
      fn a_valid_time_stays() { assert_eq!(parts(Time::new(14, 30)), (14, 30)); assert_eq!(parts(Time::new(23, 59)), (23, 59)); }
      #[test]
      fn minutes_carry_into_hours() { assert_eq!(parts(Time::new(9, 75)), (10, 15)); assert_eq!(parts(Time::new(8, 180)), (11, 0)); }
      #[test]
      fn hours_wrap_past_midnight() {
          assert_eq!(parts(Time::new(25, 0)), (1, 0));
          assert_eq!(parts(Time::new(23, 61)), (0, 1));
          assert_eq!(parts(Time::new(48, 0)), (0, 0));
          assert_eq!(parts(Time::new(0, 1500)), (1, 0));
      }
      #[test]
      fn midnight_is_zero() { assert_eq!(parts(Time::midnight()), (0, 0)); }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/structs/clock
    expect: no warnings
solution: |
  cd /home/learner/lab/structs/clock
  cat > src/main.rs <<'RS'
  struct Time {
      hour: u32,
      minute: u32,
  }

  impl Time {
      // a valid time: minutes past 59 carry into the hour, and hours past 23 start
      // again from 0, so Time::new(9, 75) is 10:15 and Time::new(25, 0) is 01:00
      fn new(hour: u32, minute: u32) -> Self {
          let total = hour * 60 + minute;
          Self {
              hour: total / 60 % 24,
              minute: total % 60,
          }
      }

      // 00:00
      fn midnight() -> Self {
          Self::new(0, 0)
      }

      // the time it will be after waiting some minutes
      fn later(&self, minutes: u32) -> Self {
          Time::new(self.hour, self.minute + minutes)
      }

      fn to_text(&self) -> String {
          format!("{:02}:{:02}", self.hour, self.minute)
      }
  }

  fn main() {
      let start = Time::new(9, 75);
      let end = start.later(50);
      let night_bus = Time::new(23, 50).later(25);

      println!("the film starts at {}", start.to_text());
      println!("the film ends at {}", end.to_text());
      println!("the night bus leaves at {}", night_bus.to_text());
      println!("midnight is {}", Time::midnight().to_text());
  }
  RS
  cargo run
```

```task
id: fix-tickets
title: Fix the ticket office
goal: |
  `~/lab/structs/tickets` sells train tickets. A ticket costs 30, and children under 16 pay half, 15. The constructor `Ticket::new` works out the price from the passenger's age. The program does not build, because of the way `main` calls it, and the price rule has a bug too.

  Fix both, so that Ana (34), Bo (9), Cy (70) and Dee (16) get their tickets and the program prints this, with no warnings. The checks also call `Ticket::new` with other ages, such as 0 and 15.

  ```text
  Ana (34): 30
  Bo (9): 15
  Cy (70): 30
  Dee (16): 30
  ```
hints:
  - "Every ticket is made by calling the associated function on the type: `Ticket::new(\"Ana\", 34)`, never on a value and never with a dot after `Ticket`."
  - "E0061 says how many arguments `new` takes: a name and an age. Cy is 70."
  - "\"Under 16\" does not include 16 itself. Which comparison is true for 15 and false for 16?"
folder: /home/learner/lab/structs/tickets
setup: |
  @include shared/associated-functions.sh
checks:
  - name: The program prints the four tickets with the right prices
    run: sy-run /home/learner/lab/structs/tickets
    expect: |-
      Ana (34): 30
      Bo (9): 15
      Cy (70): 30
      Dee (16): 30
  - name: Ticket::new charges half under 16 and the full price from 16 on
    run: |
      sy-test /home/learner/lab/structs/tickets <<'RS'
      include!("../src/main.rs");
      #[test]
      fn children_pay_half() {
          assert_eq!(Ticket::new("a", 0).price, 15);
          assert_eq!(Ticket::new("a", 15).price, 15);
      }
      #[test]
      fn from_16_on_the_full_price() {
          assert_eq!(Ticket::new("a", 16).price, 30);
          assert_eq!(Ticket::new("a", 17).price, 30);
          assert_eq!(Ticket::new("a", 99).price, 30);
      }
      #[test]
      fn new_keeps_the_passenger() {
          let t = Ticket::new("Kim", 40);
          assert_eq!((t.passenger.as_str(), t.age), ("Kim", 40));
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/structs/tickets
    expect: no warnings
solution: |
  cd /home/learner/lab/structs/tickets
  cat > src/main.rs <<'RS'
  struct Ticket {
      passenger: String,
      age: u32,
      price: u32,
  }

  impl Ticket {
      // a ticket costs 30, and children under 16 pay half
      fn new(passenger: &str, age: u32) -> Self {
          let mut price = 30;
          if age < 16 {
              price = 15;
          }
          Self {
              passenger: String::from(passenger),
              age,
              price,
          }
      }

      fn describe(&self) -> String {
          format!("{} ({}): {}", self.passenger, self.age, self.price)
      }
  }

  fn main() {
      let ana = Ticket::new("Ana", 34);
      let bo = Ticket::new("Bo", 9);
      let cy = Ticket::new("Cy", 70);
      let dee = Ticket::new("Dee", 16);

      println!("{}", ana.describe());
      println!("{}", bo.describe());
      println!("{}", cy.describe());
      println!("{}", dee.describe());
  }
  RS
  cargo run
```

## Words from this lesson

- **associated function**: a function in a type's `impl` block with no `self`, called as `Type::name(...)`.
- **constructor**: an associated function that makes a new value of its type, by habit called `new`.
- **path separator**: `::`, as in `Book::new`, which reads "the `new` that belongs to `Book`".
- **`Self`**: inside an `impl` block, another name for the type the block is for.
- **field init shorthand**: writing `year` instead of `year: year` when a variable has the field's name.
- **invariant**: a rule about a value's fields that is true for every value at every moment, such as "the target is between 5 and 30".
- **encapsulation**: keeping a type's rules inside the type, so that the code using it never has to check them.
- **private**: a field hidden from the code outside the part of the program that defines its type, which [[organizing-code]] shows how to make.
- **namespace**: one of the separate lists of names Rust keeps, one for types and one for values.
