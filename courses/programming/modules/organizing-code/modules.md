---
id: modules
title: Modules
summary: "A module is a named group of related code inside a crate, made with `mod`. Everything in it is private unless it is marked `pub`, so a module shows a small, safe interface and hides how it works."
minutes: 35
objectives:
  - "Group related functions, structs and constants in a module with `mod`, and reach them with a path such as `grades::average`"
  - "Choose what a module shows outside with `pub`, and read E0603, E0616 and E0451 when something is private"
  - "Bring a name into scope with `use`, and read the paths `crate::`, `super::` and the test module most Rust code has"
  - "Keep a struct's fields private so that only its methods can change them"
sources:
  - title: The Rust Programming Language, Defining Modules to Control Scope and Privacy
    url: https://doc.rust-lang.org/book/ch07-02-defining-modules-to-control-scope-and-privacy.html
  - title: The Rust Programming Language, Paths for Referring to an Item in the Module Tree
    url: https://doc.rust-lang.org/book/ch07-03-paths-for-referring-to-an-item-in-the-module-tree.html
  - title: Rust by Example, Visibility
    url: https://doc.rust-lang.org/rust-by-example/mod/visibility.html
  - title: E0603 in the rustc error index
    url: https://doc.rust-lang.org/error_codes/E0603.html
resources:
  - title: The Rust Programming Language, Bringing Paths into Scope with the use Keyword
    url: https://doc.rust-lang.org/book/ch07-04-bringing-paths-into-scope-with-the-use-keyword.html
    kind: book
    note: "More on `use`: renaming with `as`, bringing in several names at once, and the style most Rust code follows."
  - title: Rust by Example, Struct visibility
    url: https://doc.rust-lang.org/rust-by-example/mod/struct_visibility.html
    kind: guide
    note: "A short runnable example of public and private fields, the idea behind the bank account in this lesson."
  - title: The Rust Reference, Visibility and privacy
    url: https://doc.rust-lang.org/reference/visibility-and-privacy.html
    kind: reference
    note: "The exact rules for who can see what, for when you want the whole story."
---

## When one file holds everything

A program for a town library starts small: a function to add a book, one to count the loans. A year later it has
sixty functions in one file, about books, members, loans and fees. Two of them are both called `add`, one for books
and one for members, and a new helper you write to tidy up a fee can be called by any code anywhere, even code that
should never touch fees. You need a way to put related code together under one name, and to say which parts the
rest of the program may use.

## The idea: a named box with a front and a back

A **module** is a named group of related code inside a crate: functions, structs, enums and constants that belong
together. Think of the sections of a library, "fiction" and "history": each book has a place, and a book's full
name includes its section.

Every module has a front and a back. The front is what code outside the module may use. The back is everything
else, the helpers and details only the module itself needs. In Rust, everything in a module starts at the back:
it is **private**, which means only code inside the same module can use it. The word `pub`, short for
**public**, moves an item to the front.

```text
crate (src/main.rs)
├── fn main
└── mod thermometer
    ├── pub fn average     front: main may call thermometer::average
    └── fn total           back: only code inside thermometer may call it
```

The front of a module is called its **interface**: the names other code may use, and what each one promises to
do. The back is its **implementation**: how it keeps those promises. Keeping them apart is how big programs stay
manageable. As long as `average` keeps working, you may rewrite `total`, rename it or delete it, and no code
outside the module can break, because none of it was allowed to call `total` in the first place.

## A first module

Here is a small program that averages a week of thermometer readings, with its two functions in a module named
`thermometer`, in a package `~/lab/organizing-code/thermometer`:

```rust
mod thermometer {
    pub fn average(readings: &[f64]) -> f64 {
        total(readings) / readings.len() as f64
    }

    fn total(readings: &[f64]) -> f64 {
        let mut sum = 0.0;
        for reading in readings {
            sum += reading;
        }
        sum
    }
}

fn main() {
    let week = [12.5, 14.0, 9.5, 11.0];
    println!("average: {}", thermometer::average(&week));
}
```

```console
$ cargo run
   Compiling thermometer v0.1.0 (/home/learner/lab/organizing-code/thermometer)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/thermometer`
average: 11.75
```

- `mod thermometer { ... }` makes a module named `thermometer`. Everything between its curly brackets is inside it.
  Module names are snake case, like function names.
- `pub fn average` is public, so code outside the module may call it.
- `fn total` has no `pub`, so it is private. `average` may call it, because both are inside `thermometer`.
- `thermometer::average(&week)` is a **path**: the module's name, then `::`, then the item's name, the way a
  folder and a file make up a path on a disk. `main` is outside the module, so it has to say which module the
  function is in.

Now `main` tries to use the back of the module too:

```rust
fn main() {
    let week = [12.5, 14.0, 9.5, 11.0];
    println!("average: {}", thermometer::average(&week));
    println!("total: {}", thermometer::total(&week));
}
```

```console
$ cargo run
   Compiling thermometer v0.1.0 (/home/learner/lab/organizing-code/thermometer)
error[E0603]: function `total` is private
  --> src/main.rs:18:40
   |
18 |     println!("total: {}", thermometer::total(&week));
   |                                        ^^^^^ private function
   |
note: the function `total` is defined here
  --> src/main.rs:6:5
   |
 6 |     fn total(readings: &[f64]) -> f64 {
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0603`.
error: could not compile `thermometer` (bin "thermometer") due to 1 previous error
```

E0603 says the function exists but is private, and the `note` shows where it is defined, without a `pub`. The fix
depends on what you meant. If `main` really needs the total, add `pub` and make it part of the interface. If it
was a helper, leave it private and do not call it from outside.

## Bringing a name in with `use`

Writing `thermometer::average` every time gets long. Leave out the path, and the compiler cannot find the name:

```console
$ cargo run
   Compiling thermometer v0.1.0 (/home/learner/lab/organizing-code/thermometer)
error[E0425]: cannot find function `average` in this scope
  --> src/main.rs:17:29
   |
17 |     println!("average: {}", average(&week));
   |                             ^^^^^^^ not found in this scope
   |
help: consider importing this function
   |
 1 + use crate::thermometer::average;
   |

For more information about this error, try `rustc --explain E0425`.
error: could not compile `thermometer` (bin "thermometer") due to 1 previous error
```

The help suggests a `use` line. You have written `use std::collections::HashMap;` since [[maps-and-sets]], and now
you can read the whole of it: `std` is a crate, the standard library; `collections` is a module inside it; and
`HashMap` is a type inside that module. `use` makes a short name stand for the whole path, in the module where the
`use` is written. Keep the module as it was, and add a `use` line between it and `main`:

```rust
use thermometer::average;

fn main() {
    let week = [12.5, 14.0, 9.5, 11.0];
    let weekend = [8.0, 10.0];
    println!("week: {}", average(&week));
    println!("weekend: {}", average(&weekend));
}
```

```console
$ cargo run
   Compiling thermometer v0.1.0 (/home/learner/lab/organizing-code/thermometer)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/thermometer`
week: 11.75
weekend: 9
```

(`{}` prints the decimal 9.0 as `9`.) The help wrote the path as `crate::thermometer::average`. `crate::` means "start at the top of this crate", the
way `/` starts a path at the top of a disk. It works from anywhere in the crate. From `main`, which is already at
the top, `thermometer::average` reaches the same function.

Modules also stop names from clashing. Two modules may each have a function called `count`, and
`books::count()` and `members::count()` are different functions. Bring both in with `use`, in a package
`~/lab/organizing-code/catalog`, and the short name is taken twice:

```rust
mod books {
    pub fn count() -> u32 {
        3
    }
}

mod members {
    pub fn count() -> u32 {
        40
    }
}

use books::count;
use members::count;

fn main() {
    println!("{} books, {} members", count(), count());
}
```

```console
$ cargo run
   Compiling catalog v0.1.0 (/home/learner/lab/organizing-code/catalog)
error[E0252]: the name `count` is defined multiple times
  --> src/main.rs:14:5
   |
13 | use books::count;
   |     ------------ previous import of the value `count` here
14 | use members::count;
   |     ^^^^^^^^^^^^^^ `count` reimported here
   |
   = note: `count` must be defined only once in the value namespace of this module
help: you can use `as` to change the binding name of the import
   |
14 | use members::count as other_count;
   |                    ++++++++++++++

warning: unused import: `members::count`
  --> src/main.rs:14:5
   |
14 | use members::count;
   |     ^^^^^^^^^^^^^^
   |
   = note: `#[warn(unused_imports)]` (part of `#[warn(unused)]`) on by default

For more information about this error, try `rustc --explain E0252`.
warning: `catalog` (bin "catalog") generated 1 warning
error: could not compile `catalog` (bin "catalog") due to 1 previous error; 1 warning emitted
```

Keep one of them with its path, as `members::count()`, or rename one with `as`, as the help shows.

## Private fields keep a promise

`pub` works on a struct's fields one by one. This matters more than it looks. Here is a bank account in a module
`bank`. Its `owner` is public, but its `balance` is not:

```rust
mod bank {
    pub struct Account {
        pub owner: String,
        balance: u32,
    }

    impl Account {
        pub fn open(owner: &str) -> Account {
            Account { owner: String::from(owner), balance: 0 }
        }

        pub fn balance(&self) -> u32 {
            self.balance
        }

        pub fn deposit(&mut self, amount: u32) {
            self.balance += amount;
        }

        pub fn withdraw(&mut self, amount: u32) -> Result<(), String> {
            if amount > self.balance {
                return Err(format!("only {} in the account", self.balance));
            }
            self.balance -= amount;
            Ok(())
        }
    }
}

use bank::Account;

fn main() {
    let mut savings = Account::open("Ada");
    savings.deposit(120);
    match savings.withdraw(200) {
        Ok(()) => println!("paid out 200"),
        Err(message) => println!("refused: {message}"),
    }
    savings.withdraw(50).unwrap();
    println!("{} has {}", savings.owner, savings.balance());
}
```

```console
$ cargo run
   Compiling bank v0.1.0 (/home/learner/lab/organizing-code/bank)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/bank`
refused: only 120 in the account
Ada has 70
```

- `pub struct Account` makes the type public, but each field decides for itself: `pub owner` is public, and
  `balance` is private.
- The methods are public, each with its own `pub`. They are inside `bank`, so they may read and change `balance`.
- `balance()` is a method with the same name as the field. Code outside can call it to read the balance, but
  cannot change the balance through it.

The account promises that its balance never goes below zero: `withdraw` refuses to pay out more than is there.
Because `balance` is private, nothing outside the module can break that promise. Try to set it from `main`, with
`savings.balance = 1_000_000;` in place of the line `savings.withdraw(50).unwrap();`:

```console
$ cargo run
   Compiling bank v0.1.0 (/home/learner/lab/organizing-code/bank)
error[E0616]: field `balance` of struct `Account` is private
  --> src/main.rs:39:13
   |
39 |     savings.balance = 1_000_000;
   |             ^^^^^^^ private field

For more information about this error, try `rustc --explain E0616`.
error: could not compile `bank` (bin "bank") due to 1 previous error
```

Or to build an account with money already in it, skipping `open`, with
`let mut savings = Account { owner: String::from("Ada"), balance: 500 };` in place of the first line of `main`:

```console
$ cargo run
   Compiling bank v0.1.0 (/home/learner/lab/organizing-code/bank)
warning: associated function `open` is never used
 --> src/main.rs:8:16
  |
7 |     impl Account {
  |     ------------ associated function in this implementation
8 |         pub fn open(owner: &str) -> Account {
  |                ^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

error[E0451]: field `balance` of struct `Account` is private
  --> src/main.rs:33:61
   |
33 |     let mut savings = Account { owner: String::from("Ada"), balance: 500 };
   |                                                             ^^^^^^^ private field

For more information about this error, try `rustc --explain E0451`.
warning: `bank` (bin "bank") generated 1 warning
error: could not compile `bank` (bin "bank") due to 1 previous error; 1 warning emitted
```

The warning comes first: nothing calls `open` any more, because the line that did is gone. E0616 is about reading
or changing a private field, and E0451 about filling one in when a struct is built. Both say the same thing: only
the module that owns the field may touch it.

Hiding data behind methods like this is called **encapsulation**: the data and the only code allowed to change it
live together, and everyone else goes through the methods. It is one of the most useful ideas in programming, in
every language. An enum is simpler: when an enum is `pub`, all of its variants are public too.

## Modules inside modules

A module may hold other modules. An item in an inner module can use everything in the modules around it, even
their private items, because it is inside them. `super::` in a path means "the module around this one", the way
`..` means the folder above on a disk. This is `~/lab/organizing-code/town_library`:

```rust
mod library {
    pub mod loans {
        pub fn days_allowed() -> u32 {
            super::WEEKS * 7
        }
    }

    const WEEKS: u32 = 3;
}

fn main() {
    println!("{}", library::loans::days_allowed());
}
```

```console
$ cargo run
   Compiling town_library v0.1.0 (/home/learner/lab/organizing-code/town_library)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/town_library`
21
```

`WEEKS` is private to `library`, and `loans` is inside `library`, so `loans` may use it. The other way round does
not work: a private item inside `loans` is hidden from `library`. And a module itself is private unless it says
`pub mod`. Take the `pub` off `mod loans`, and `main` cannot reach anything inside it, even its public function:

```console
$ cargo run
   Compiling town_library v0.1.0 (/home/learner/lab/organizing-code/town_library)
error[E0603]: module `loans` is private
  --> src/main.rs:12:29
   |
12 |     println!("{}", library::loans::days_allowed());
   |                             ^^^^^  ------------ function `days_allowed` is not publicly re-exported
   |                             |
   |                             private module
   |
note: the module `loans` is defined here
  --> src/main.rs:2:5
   |
 2 |     mod loans {
   |     ^^^^^^^^^

For more information about this error, try `rustc --explain E0603`.
error: could not compile `town_library` (bin "town_library") due to 1 previous error
```

To reach an item, every module on the path to it must be visible to you, and the item too.

### The test module you will see everywhere

Now you can read the way most Rust code keeps its tests. In [[testing]] you wrote `#[test]` functions next to the
code they test. Rust programmers usually put them in a module of their own, inside the module they test:

```rust
mod thermometer {
    pub fn average(readings: &[f64]) -> f64 {
        total(readings) / readings.len() as f64
    }

    fn total(readings: &[f64]) -> f64 {
        let mut sum = 0.0;
        for reading in readings {
            sum += reading;
        }
        sum
    }

    #[cfg(test)]
    mod tests {
        use super::*;

        #[test]
        fn total_adds_every_reading() {
            assert_eq!(total(&[1.5, 2.0, 3.5]), 7.0);
        }

        #[test]
        fn average_of_two() {
            assert_eq!(average(&[8.0, 10.0]), 9.0);
        }
    }
}

use thermometer::average;

fn main() {
    let week = [12.5, 14.0, 9.5, 11.0];
    println!("week: {}", average(&week));
}
```

```console
$ cargo test
   Compiling thermometer v0.1.0 (/home/learner/lab/organizing-code/thermometer)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running unittests src/main.rs (target/debug/deps/thermometer-5b181a15be755437)

running 2 tests
test thermometer::tests::average_of_two ... ok
test thermometer::tests::total_adds_every_reading ... ok

test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

```

- `#[cfg(test)]` tells the compiler to build the module only for `cargo test`, so the tests are left out of the
  real program.
- `use super::*;` brings in every name from the module around it. The `*` means "all of them".
- The test of `total` works although `total` is private, because `tests` is inside `thermometer`.
- Each test's name is its full path, `thermometer::tests::average_of_two`.

## Check yourself

What does this program print?

```rust
mod shop {
    pub fn price_with_tax(price: u32) -> u32 {
        price + tax(price)
    }

    fn tax(price: u32) -> u32 {
        price / 10
    }
}

fn main() {
    println!("{}", shop::price_with_tax(250));
}
```

```quiz
id: predict-private-helper
question: What happens when the program above is built and run?
options:
  - text: "It prints `275`"
    correct: true
  - text: "E0603: function `tax` is private"
    why: "`tax` is private, but the only code that calls it is `price_with_tax`, inside the same module. That is allowed."
  - text: "It prints `250`"
    why: "`price_with_tax` adds `tax(250)`, which is 25."
explain: "A private function may be used by anything in its own module. Only `main`, outside `shop`, could not call `tax`."
```

What does this program print?

```rust
mod library {
    const FINE_PER_DAY: u32 = 20;

    pub mod fines {
        pub fn fine(days_late: u32) -> u32 {
            days_late * super::FINE_PER_DAY
        }
    }
}

fn main() {
    println!("{}", library::fines::fine(4));
}
```

```quiz
id: predict-super
question: What happens when the program above is built and run?
options:
  - text: "It prints `80`"
    correct: true
  - text: "E0603: constant `FINE_PER_DAY` is private"
    why: "`fines` is inside `library`, so it may use what `library` keeps private."
  - text: "E0425: cannot find value `FINE_PER_DAY`"
    why: "`super::FINE_PER_DAY` names it by its path: `super` is the module around `fines`, which is `library`."
explain: "`super::` goes up one module, and an inner module can see the private items of the modules around it: 4 days at 20 cents is 80."
```

What does this program print?

```rust
mod library {
    pub struct Book {
        pub title: String,
        on_loan: bool,
    }

    impl Book {
        pub fn new(title: &str) -> Book {
            Book { title: String::from(title), on_loan: false }
        }

        pub fn lend(&mut self) -> bool {
            if self.on_loan {
                return false;
            }
            self.on_loan = true;
            true
        }
    }
}

fn main() {
    let mut book = library::Book::new("Emma");
    let first = book.lend();
    let second = book.lend();
    println!("{} {first} {second}", book.title);
}
```

```quiz
id: predict-private-field
question: What happens when the program above is built and run?
options:
  - text: "It prints `Emma true false`"
    correct: true
  - text: "E0616: field `on_loan` of struct `Book` is private"
    why: "Only `lend`, inside the module, touches `on_loan`. `main` reads `title`, which is public."
  - text: "It prints `Emma true true`"
    why: "The first `lend` sets `on_loan` to true, so the second returns false."
explain: "A book can be lent once until it comes back. Because `on_loan` is private, `lend` is the only way to change it, and it cannot be lent twice."
```

```quiz
id: private-module
question: "`library` holds `mod loans { pub fn days_allowed() -> u32 { 21 } }`, with no `pub` on `mod loans`. `main` calls `library::loans::days_allowed()`. What does rustc say?"
options:
  - text: "E0603: module `loans` is private"
    correct: true
  - text: Nothing; `days_allowed` is `pub`, so `main` may call it
    why: "Every module on the path must be visible too. `loans` is not."
  - text: "E0425: cannot find function `days_allowed` in this scope"
    why: "The compiler finds the function. It refuses because the module on the way to it is private."
explain: "To make it reachable, write `pub mod loans`."
```

```quiz
id: why-private
question: "The bank account's `balance` field is private and only `deposit` and `withdraw` change it. Why is that better than making it `pub`?"
options:
  - text: The methods check the rules, such as never paying out more than is there, and no code outside can skip them
    correct: true
  - text: A private field uses less memory
    why: "Privacy is checked by the compiler only. The account is the same size either way."
  - text: A private field cannot be read at all, even by the methods
    why: "The methods are inside the module, so they read and change it freely."
explain: "This is encapsulation: the data and the only code allowed to change it live together."
```

## Practice

**Prepare the sandbox for this task** makes `report_card` and `bus_pass` in `~/lab/organizing-code`, if they are not
there yet.

```task
id: open-the-grades-module
title: Open up just enough of the grades module
goal: |
  `~/lab/organizing-code/report_card` keeps its grade rules in a module `grades`, but nothing in it is public, so the program does not build. Make `average` and `letter` public, and keep `total`, a helper only `average` needs, private. The program should print:

      average 84, grade B

  with no warnings.
hints:
  - "rustc says which functions `main` cannot reach: E0603, function `average` is private."
  - "`pub` goes in front of `fn`: `pub fn average(...)`."
folder: /home/learner/lab/organizing-code/report_card
setup: |
  @include shared/modules.sh
checks:
  - name: The program prints the average and the grade
    run: sy-run /home/learner/lab/organizing-code/report_card
    expect: average 84, grade B
  - name: average and letter are public, and total stays private
    run: |
      grep -c -E 'pub fn (average|letter)\(' /home/learner/lab/organizing-code/report_card/src/main.rs
      grep -c -E 'pub fn total\(' /home/learner/lab/organizing-code/report_card/src/main.rs
    expect: |-
      2
      0
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/organizing-code/report_card
    expect: no warnings
solution: |
  cd /home/learner/lab/organizing-code/report_card
  sed -i 's/    fn average(/    pub fn average(/; s/    fn letter(/    pub fn letter(/' src/main.rs
  cargo run
```

```task
id: finish-the-bus-pass
title: A bus pass whose rides only its methods can change
goal: |
  `~/lab/organizing-code/bus_pass` is a library with a module `transit` and a struct `BusPass` in it. A pass holds a number of rides in a private field, `rides`. Do two things:

  1. Make the module public, so code outside the library can reach it as `bus_pass::transit::BusPass`.
  2. Replace each `todo!()` with the method's body. `new(rides)` makes a pass with that many rides; `rides_left()` returns how many are left; `ride()` uses one ride and returns `true`, or returns `false` and changes nothing when there are none left; `top_up(rides)` adds rides.

  Keep the `rides` field private: the methods are the only way to change it. The checks call the methods from outside the library, as a program would: a pass made with `new(2)` gives `true`, `true`, then `false` for three rides, and has 0 left. The build must have no warnings.
hints:
  - "`pub mod transit` makes the module visible outside the library."
  - "`ride` can check `if self.rides == 0` first and return `false`, then take one off and return `true`."
  - "`new` builds the struct: `BusPass { rides }` is short for `BusPass { rides: rides }`."
folder: /home/learner/lab/organizing-code/bus_pass
setup: |
  @include shared/modules.sh
checks:
  - name: A new pass has the rides it was made with
    run: |
      sy-test /home/learner/lab/organizing-code/bus_pass <<'RS'
      use bus_pass::transit::BusPass;
      #[test]
      fn new_pass() {
          assert_eq!(BusPass::new(10).rides_left(), 10);
          assert_eq!(BusPass::new(0).rides_left(), 0);
      }
      RS
    expect: ok
  - name: Riding uses one ride, and an empty pass refuses
    run: |
      sy-test /home/learner/lab/organizing-code/bus_pass <<'RS'
      use bus_pass::transit::BusPass;
      #[test]
      fn riding() {
          let mut pass = BusPass::new(2);
          assert!(pass.ride());
          assert!(pass.ride());
          assert!(!pass.ride());
          assert_eq!(pass.rides_left(), 0);
      }
      #[test]
      fn topping_up() {
          let mut pass = BusPass::new(0);
          assert!(!pass.ride());
          pass.top_up(5);
          assert!(pass.ride());
          assert_eq!(pass.rides_left(), 4);
      }
      RS
    expect: ok
  - name: The rides field stays private
    run: grep -c -E 'pub +rides' /home/learner/lab/organizing-code/bus_pass/src/lib.rs
    expect: "0"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/organizing-code/bus_pass
    expect: no warnings
solution: |
  cd /home/learner/lab/organizing-code/bus_pass
  cat > src/lib.rs <<'RS'
  pub mod transit {
      /// A bus pass with a number of rides left on it.
      pub struct BusPass {
          rides: u32,
      }

      impl BusPass {
          /// A new pass with `rides` rides on it.
          pub fn new(rides: u32) -> BusPass {
              BusPass { rides }
          }

          /// How many rides are left.
          pub fn rides_left(&self) -> u32 {
              self.rides
          }

          /// Uses one ride and returns true, or returns false when none are left.
          pub fn ride(&mut self) -> bool {
              if self.rides == 0 {
                  return false;
              }
              self.rides -= 1;
              true
          }

          /// Adds `rides` more rides to the pass.
          pub fn top_up(&mut self, rides: u32) {
              self.rides += rides;
          }
      }
  }
  RS
  cargo build
```

```mistakes Common mistakes
- **Calling a private function from outside its module.** ``error[E0603]: function `total` is private``. Add `pub` if it belongs in the interface; otherwise leave it private and call the public function that uses it.
- **Forgetting the path.** ``error[E0425]: cannot find function `average` in this scope``, with the help `consider importing this function`. Write `thermometer::average`, or add `use thermometer::average;`.
- **A public item in a private module.** ``error[E0603]: module `loans` is private``. Every module on the path needs `pub` too.
- **Changing or building a private field from outside.** ``error[E0616]: field `balance` of struct `Account` is private`` when you set it, and ``error[E0451]`` when you fill it in with `Account { ... }`. Go through the methods, or a function like `open` that builds the struct.
- **Using the same short name twice.** ``error[E0252]: the name `count` is defined multiple times``. Keep the path on one of them, or rename it with `as`.
- **Making everything `pub` to stop the errors.** It builds, but the module no longer protects anything. Make public only what other code needs.
```

## Words from this lesson

- **module**: a named group of related code inside a crate, made with `mod name { ... }`.
- **private**: usable only by code inside the same module (and the modules inside it); the default for everything.
- **public**: usable from outside the module; written `pub`.
- **path**: the way to name an item through its modules, such as `thermometer::average` or `std::collections::HashMap`.
- **`use`**: a line that makes a short name stand for a whole path.
- **`crate::`**: the start of a path at the top of the crate.
- **`super::`**: the start of a path at the module around this one.
- **interface**: the public part of a module, and what each of its items promises to do.
- **implementation**: the private part of a module, how it keeps those promises.
- **encapsulation**: keeping data private and letting only the module's own methods change it.
- **`#[cfg(test)]`**: builds the item after it only for `cargo test`; it goes on the `tests` module.
