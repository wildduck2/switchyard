---
id: methods
title: Methods
summary: "A method is a function that belongs to a type, written in an `impl` block and called with a dot after a value, as in `savings.deposit(15)`. Its first parameter, `&self` or `&mut self`, is the value before the dot, lent to read or to change."
minutes: 35
objectives:
  - Write methods for a struct in an `impl` block and call them with a dot
  - Choose `&self` for a method that only reads and `&mut self` for one that changes the value
  - Give a method more parameters, including another value of the same struct
  - Read the errors for a missing `self.`, a missing `mut` and missing parentheses
sources:
  - title: The Rust Programming Language, Method Syntax
    url: https://doc.rust-lang.org/book/ch05-03-method-syntax.html
  - title: The Rust Reference, Implementations
    url: https://doc.rust-lang.org/reference/items/implementations.html
resources:
  - title: Rust by Example, Associated functions and Methods
    url: https://doc.rust-lang.org/rust-by-example/fn/methods.html
    kind: guide
    note: A runnable program with methods that read, change and use up a value.
  - title: The Rust standard library, Struct Vec
    url: https://doc.rust-lang.org/std/vec/struct.Vec.html
    kind: reference
    note: "Every method a vector has, each with its `&self` or `&mut self`, so you can see which ones change it."
---

## Behaviour that belongs to a thing

The last lesson gave the bank account two functions, `describe(&savings)` and `deposit(&mut savings, 15)`.
They work, but nothing ties them to accounts except their parameters. Add books and rooms to the same
program, and you get `describe_account`, `describe_book` and `describe_room`, all side by side, and a reader
has to search the whole file to find what an account can do.

You have already used a better way. `name.len()`, `shopping.push("milk")` and `line.trim()` are functions
written after a value and a dot. They are **methods**: functions that belong to a type, `String` or `Vec`,
and that work on the value before the dot. This lesson shows how to give your own structs methods, so that
an account can do `savings.deposit(15)`.

## The idea: the value before the dot

A method is defined once, for a type, and called on one value of that type at a time. The value before the
dot is handed to the method as its first parameter, which is always called **`self`**:

```text
   savings.deposit(15)
   -------  -------  --
      |        |      the other arguments, here amount = 15
      |        the method: looked up among Account's methods
      the value it works on, handed to the method as self
```

Inside the method, `self` is that one value: `self.balance` is the balance of `savings` during this call,
and of some other account in another call.

## Methods in Rust

Make a project for this lesson's examples:

```console runnable
$ mkdir -p ~/lab/structs
$ cd ~/lab/structs
$ cargo new methods
    Creating binary (application) `methods` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd methods
```

Here is the account again, with its functions turned into methods. Put it in `src/main.rs` and run it:

```rust
struct Account {
    owner: String,
    balance: i64,
}

impl Account {
    fn describe(&self) -> String {
        format!("{} has {}", self.owner, self.balance)
    }

    fn deposit(&mut self, amount: i64) {
        self.balance += amount;
    }

    fn can_afford(&self, price: i64) -> bool {
        self.balance >= price
    }

    fn pay(&mut self, price: i64) -> bool {
        if self.can_afford(price) {
            self.balance -= price;
            true
        } else {
            false
        }
    }
}

fn main() {
    let mut savings = Account {
        owner: String::from("Bo"),
        balance: 20,
    };
    println!("{}", savings.describe());

    savings.deposit(15);
    savings.deposit(40);
    println!("{}", savings.describe());

    println!("paid 50 for a bike lock: {}", savings.pay(50));
    println!("paid 90 for a helmet: {}", savings.pay(90));
    println!("{}", savings.describe());
}
```

```console runnable
$ cargo run
   Compiling methods v0.1.0 (/home/learner/lab/structs/methods)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/methods`
Bo has 20
Bo has 75
paid 50 for a bike lock: true
paid 90 for a helmet: false
Bo has 25
```

- `impl Account { ... }` is an **implementation block**, or `impl` block: the place where `Account`'s
  methods live. `impl` is short for implementation, the code that makes a type do things. The struct says
  what an account is; its `impl` block says what an account can do.
- `fn describe(&self) -> String` is a method because its first parameter is `self`. `&self` means "the value
  before the dot, lent to look at": the same lending as `&Account` in the last lesson, with a shorter name.
- `fn deposit(&mut self, amount: i64)` takes `&mut self`: the value lent so that the method may change it.
  `self.balance += amount;` changes the balance of whichever account `deposit` was called on.
- `savings.deposit(15)` calls it. You do not write `&mut` in the call: Rust sees that `deposit` wants
  `&mut self` and lends `savings` that way by itself. `savings` must still be `let mut`.
- `pay` calls another method on the same value, `self.can_afford(price)`, and returns a `bool` that says
  whether the payment went through. The helmet costs 90 and the balance is 25, so `pay(90)` changes
  nothing and returns `false`.

Compare the two ways of writing the same deposit:

| | A function, from the last lesson | A method |
| --- | --- | --- |
| Definition | `fn deposit(account: &mut Account, amount: i64)` | `fn deposit(&mut self, amount: i64)`, inside `impl Account` |
| Inside it | `account.balance += amount;` | `self.balance += amount;` |
| The call | `deposit(&mut savings, 15);` | `savings.deposit(15);` |

They do the same work. The method is easier to find, because everything an account can do is in one
`impl` block, and easier to call, because the value comes first and the lending is automatic.

## Which `self`?

The first parameter says what the method may do to its value, and the compiler holds it to that:

| First parameter | The method may | It can be called on |
| --- | --- | --- |
| `&self` | read the fields | any value of the type |
| `&mut self` | read and change the fields | a value in a `let mut` variable |

Choose `&self` unless the method has to change something. A reader who sees `fn describe(&self)` knows,
without reading its body, that describing an account never changes it. There is a third kind, plain `self`
with no `&`, which takes the value away for good; [[memory-and-ownership]] covers it.

The standard library's methods follow the same rule. In its documentation, `Vec`'s `len` takes `&self`
and its `push` takes `&mut self`: asking a vector its length only looks at it, and pushing an item changes
it.

## Methods with more parameters

A method can take any parameters after `self`, including another value of its own type. A room's floor
area is its width times its length, and one room is bigger than another when its area is:

```rust
struct Room {
    name: String,
    width: f64,
    length: f64,
}

impl Room {
    fn area(&self) -> f64 {
        self.width * self.length
    }

    fn is_bigger_than(&self, other: &Room) -> bool {
        self.area() > other.area()
    }
}

fn main() {
    let kitchen = Room {
        name: String::from("kitchen"),
        width: 3.0,
        length: 4.5,
    };
    let bedroom = Room {
        name: String::from("bedroom"),
        width: 3.5,
        length: 3.5,
    };

    println!("{}: {} square metres", kitchen.name, kitchen.area());
    println!("{}: {} square metres", bedroom.name, bedroom.area());
    println!("kitchen bigger than bedroom: {}", kitchen.is_bigger_than(&bedroom));
}
```

```console runnable
$ cargo run
   Compiling methods v0.1.0 (/home/learner/lab/structs/methods)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/methods`
kitchen: 13.5 square metres
bedroom: 12.25 square metres
kitchen bigger than bedroom: true
```

In `kitchen.is_bigger_than(&bedroom)`, `self` is the kitchen and `other` is the bedroom. The automatic
lending only applies to the value before the dot; `other` is an ordinary parameter, so the call writes
`&bedroom` itself, as the function calls of the last lesson did. Inside, `self.area()` and `other.area()`
call the same method on the two rooms, 13.5 and 12.25 square metres.

## When it goes wrong

Inside a method, a field is always reached through `self`. Leave the `self.` off, and Rust looks for a
variable with that name:

```rust
struct Account {
    owner: String,
    balance: i64,
}

impl Account {
    fn deposit(&mut self, amount: i64) {
        balance += amount;
    }
}

fn main() {
    let mut savings = Account { owner: String::from("Bo"), balance: 20 };
    savings.deposit(15);
    println!("{} has {}", savings.owner, savings.balance);
}
```

```console runnable
$ cargo run
   Compiling methods v0.1.0 (/home/learner/lab/structs/methods)
error[E0425]: cannot find value `balance` in this scope
 --> src/main.rs:8:9
  |
8 |         balance += amount;
  |         ^^^^^^^
  |
help: you might have meant to use the available field
  |
8 |         self.balance += amount;
  |         +++++

For more information about this error, try `rustc --explain E0425`.
error: could not compile `methods` (bin "methods") due to 1 previous error
```

A **scope** is the part of a program where a name can be used, as in [[functions]]. The method has
variables called `self` and `amount`, and no variable called `balance`; the field belongs to `self`. Some
languages let a method name its fields without anything in front; Rust always wants `self.`, so a field and
a variable can never be confused.

```mistakes Common mistakes
- **Forgetting `self.`** ``error[E0425]: cannot find value `balance` in this scope ``, with the help "you might have meant to use the available field": write `self.balance`.
- **Changing a field in a `&self` method.** ``error[E0594]: cannot assign to `self.balance`, which is behind a `&` reference ``: a method that changes its value needs `&mut self`.
- **Calling a `&mut self` method on a value that is not `mut`.** ``error[E0596]: cannot borrow `savings` as mutable, as it is not declared as mutable ``: write `let mut savings`.
- **Leaving off the parentheses.** `savings.describe` gives ``error[E0615]: attempted to take value of method `describe` on type `Account` ``, "method, not a field": a call always has `()`, even with no arguments.
- **A misspelled method.** ``error[E0599]: no method named `deposite` found for struct `Account` in the current scope ``. The help names the closest method it has, `deposit`.
- **A method outside the `impl` block.** A `fn describe(&self)` written after the `impl` block's closing bracket gives ``error: `self` parameter is only allowed in associated functions``, with the note that those are the functions in `impl` blocks, and a call to it is E0599, no method named `describe`. Keep every method between the `impl` block's curly brackets.
```

## Check yourself

````quiz
id: counter-ticks
question: |
  What does this program print?

  ```rust
  struct Counter {
      count: u32,
  }

  impl Counter {
      fn tick(&mut self) {
          self.count += 1;
      }

      fn twice(&mut self) {
          self.tick();
          self.tick();
      }
  }

  fn main() {
      let mut clicks = Counter { count: 0 };
      clicks.tick();
      clicks.twice();
      clicks.tick();
      println!("{}", clicks.count);
  }
  ```
options:
  - text: "`4`"
    correct: true
  - text: "`3`"
    why: "`twice` calls `tick` two times, so the three calls in `main` add 1, then 2, then 1."
  - text: "`0`"
    why: "`&mut self` lends `clicks` itself, so every change to `self.count` is a change to `clicks.count`."
explain: "`clicks.count` goes 0, 1, 3, 4. A method can call other methods on the same value through `self`."
````

````quiz
id: rooms-compare
question: |
  What does this program print?

  ```rust
  struct Room {
      width: u32,
      length: u32,
  }

  impl Room {
      fn area(&self) -> u32 {
          self.width * self.length
      }

      fn is_bigger_than(&self, other: &Room) -> bool {
          self.area() > other.area()
      }
  }

  fn main() {
      let hall = Room { width: 2, length: 6 };
      let study = Room { width: 3, length: 4 };
      println!("{} {}", hall.is_bigger_than(&study), study.is_bigger_than(&hall));
  }
  ```
options:
  - text: "`false false`"
    correct: true
  - text: "`true false`"
    why: "The hall is longer, but both areas are 12: 2 x 6 and 3 x 4."
  - text: "`false true`"
    why: "Work out both areas before comparing: 2 x 6 is 12 and 3 x 4 is 12."
explain: "Both rooms are 12 square metres, and 12 > 12 is `false`, whichever room is `self`."
````

````quiz
id: purse-spend
question: |
  What does this program print?

  ```rust
  struct Purse {
      money: u32,
  }

  impl Purse {
      fn spend(&mut self, price: u32) -> bool {
          if price <= self.money {
              self.money -= price;
              true
          } else {
              false
          }
      }
  }

  fn main() {
      let mut purse = Purse { money: 10 };
      let a = purse.spend(4);
      let b = purse.spend(7);
      let c = purse.spend(6);
      println!("{a} {b} {c} {}", purse.money);
  }
  ```
options:
  - text: "`true false true 0`"
    correct: true
  - text: "`true true false 0`"
    why: "After the first call, 6 is left, and 7 is more than 6, so the second call changes nothing and returns `false`."
  - text: "`true false false 6`"
    why: "The third price, 6, is not more than the 6 that is left, and `<=` allows equal, so it is paid."
explain: "The money goes 10, 6, 6 (7 is refused), 0. A method that may not do its job can say so with a `bool`."
````

```quiz
id: which-self
question: "An `Account` method `withdraw` takes money out of the balance. What should its first parameter be?"
options:
  - text: "`&mut self`"
    correct: true
  - text: "`&self`"
    why: "A `&self` method may only read. Changing `self.balance` in one is E0594."
  - text: "`account: &mut Account`"
    why: "That makes a function that takes an account, not a method. A method's first parameter is always `self`."
explain: "A method that changes its value takes `&mut self`, and can only be called on a `let mut` variable."
```

```quiz
id: what-is-self
question: "In `kitchen.area()`, what is `self` inside `fn area(&self)`?"
options:
  - text: "`kitchen`, lent to the method to look at"
    correct: true
  - text: A copy of every room in the program
    why: "A method works on one value at a time: the one before the dot."
  - text: "The `Room` type itself"
    why: "`self` is a value of the type, here one room, not the type."
explain: "The value before the dot becomes `self`. `self.width` is then `kitchen.width` for this call."
```

```quiz
id: method-no-parens
question: "`println!(\"{}\", savings.describe);`, where `describe` is a method. What happens?"
options:
  - text: It does not build, with E0615, attempted to take value of method
    correct: true
  - text: It prints what `describe` returns
    why: "Without `()` the method is not called. Rust looks for a field called `describe` and finds a method."
  - text: It prints the method's name
    why: "There is nothing to print until the method is called with `savings.describe()`."
explain: "The help says it: \"use parentheses to call the method\"."
```

## Practice

The **Prepare the sandbox for this task** button makes each task's project in `~/lab/structs`, if it is
not there already, so pressing it again never throws away your work.

```task
id: fix-wallet
title: Fix the wallet's methods
goal: |
  `~/lab/structs/wallet` keeps a wallet of coins, worth 1 each, and notes, worth 5 each, with three methods, but it does not build. Fix the methods and `main` so that the program prints this, with no warnings:

  ```text
  coins: 4, notes: 3
  total: 19
  ```

  `cargo run` lists four errors. Fix them one at a time, starting with the first; once they are gone, a fifth comes into view. Keep the three methods: the checks call them on other wallets.
hints:
  - "Inside a method, every field is reached through `self`: `self.coins`, `self.notes`."
  - "A method that changes the wallet needs `&mut self`, and the wallet in `main` must then be `let mut`."
  - "A method is called with parentheses, even when it takes nothing: `wallet.total()`."
folder: /home/learner/lab/structs/wallet
setup: |
  @include shared/methods.sh
checks:
  - name: The program prints the coins, the notes and the total
    run: sy-run /home/learner/lab/structs/wallet
    expect: |-
      coins: 4, notes: 3
      total: 19
  - name: total, add_coin and add_note are right for other wallets
    run: |
      sy-test /home/learner/lab/structs/wallet <<'RS'
      include!("../src/main.rs");
      #[test]
      fn total_counts_notes_as_five() {
          assert_eq!(Wallet { coins: 0, notes: 0 }.total(), 0);
          assert_eq!(Wallet { coins: 2, notes: 3 }.total(), 17);
      }
      #[test]
      fn add_coin_and_add_note_add_one_each() {
          let mut w = Wallet { coins: 5, notes: 0 };
          w.add_coin();
          assert_eq!((w.coins, w.notes), (6, 0));
          w.add_note();
          assert_eq!((w.coins, w.notes), (6, 1));
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/structs/wallet
    expect: no warnings
solution: |
  cd /home/learner/lab/structs/wallet
  cat > src/main.rs <<'RS'
  // a coin is worth 1 and a note is worth 5
  struct Wallet {
      coins: u32,
      notes: u32,
  }

  impl Wallet {
      fn total(&self) -> u32 {
          self.coins + self.notes * 5
      }

      fn add_coin(&mut self) {
          self.coins += 1;
      }

      fn add_note(&mut self) {
          self.notes += 1;
      }
  }

  fn main() {
      let mut wallet = Wallet { coins: 3, notes: 1 };
      wallet.add_coin();
      wallet.add_note();
      wallet.add_note();

      println!("coins: {}, notes: {}", wallet.coins, wallet.notes);
      println!("total: {}", wallet.total());
  }
  RS
  cargo run
```

```task
id: garden-thermometer
title: A thermometer that remembers
goal: |
  `~/lab/structs/thermometer` has a `Thermometer` struct that keeps its readings in a vector, with four methods. `count` is written; the other three are `todo!()`. Write them:

  - `record(&mut self, celsius: f64)` adds one reading to the end of `self.readings`.
  - `highest(&self) -> f64` returns the highest reading. There is always at least one.
  - `below_freezing(&self) -> u32` returns how many readings are below `0.0`. A reading of exactly `0.0` is not below freezing.

  The program should then print `readings: 4`, `highest: 4` and `below freezing: 2` on three lines, with no warnings. The checks also call the methods on thermometers with other readings, such as a winter's day when every reading is below zero.
hints:
  - "`record` is one line: a vector grows with `push`, and the vector is `self.readings`."
  - "For `highest`, start with the first reading, `self.readings[0]`, not with 0.0, then loop over the indexes with `for i in 0..self.readings.len()` and keep the biggest."
  - "For `below_freezing`, count with a `let mut count = 0;` that grows by 1 for each `self.readings[i] < 0.0`."
folder: /home/learner/lab/structs/thermometer
setup: |
  @include shared/methods.sh
checks:
  - name: The program prints the count, the highest and the readings below freezing
    run: sy-run /home/learner/lab/structs/thermometer
    expect: |-
      readings: 4
      highest: 4
      below freezing: 2
  - name: The methods are right for other readings
    run: |
      sy-test /home/learner/lab/structs/thermometer <<'RS'
      include!("../src/main.rs");
      fn with(readings: &[f64]) -> Thermometer {
          let mut t = Thermometer { readings: Vec::new() };
          for r in readings {
              t.record(*r);
          }
          t
      }
      #[test]
      fn record_keeps_every_reading_in_order() { assert_eq!(with(&[1.5, -2.0, 3.0]).readings, vec![1.5, -2.0, 3.0]); }
      #[test]
      fn highest_anywhere() {
          assert_eq!(with(&[9.0, 1.0, 2.0]).highest(), 9.0);
          assert_eq!(with(&[1.0, 9.0, 2.0]).highest(), 9.0);
          assert_eq!(with(&[1.0, 2.0, 9.0]).highest(), 9.0);
          assert_eq!(with(&[6.5]).highest(), 6.5);
      }
      #[test]
      fn highest_on_a_winter_day() { assert_eq!(with(&[-4.0, -1.5, -7.0]).highest(), -1.5); }
      #[test]
      fn below_freezing_counts() {
          assert_eq!(with(&[2.5, -1.0, 4.0, -3.5]).below_freezing(), 2);
          assert_eq!(with(&[0.0, 1.0]).below_freezing(), 0);
          assert_eq!(with(&[-0.5, -2.0, -9.0]).below_freezing(), 3);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/structs/thermometer
    expect: no warnings
solution: |
  cd /home/learner/lab/structs/thermometer
  cat > src/main.rs <<'RS'
  struct Thermometer {
      readings: Vec<f64>,
  }

  impl Thermometer {
      // adds one reading, in degrees Celsius, to the end of the list
      fn record(&mut self, celsius: f64) {
          self.readings.push(celsius);
      }

      // how many readings there are
      fn count(&self) -> usize {
          self.readings.len()
      }

      // the highest reading; there is always at least one
      fn highest(&self) -> f64 {
          let mut highest = self.readings[0];
          for i in 0..self.readings.len() {
              if self.readings[i] > highest {
                  highest = self.readings[i];
              }
          }
          highest
      }

      // how many readings are below 0.0
      fn below_freezing(&self) -> u32 {
          let mut count = 0;
          for i in 0..self.readings.len() {
              if self.readings[i] < 0.0 {
                  count += 1;
              }
          }
          count
      }
  }

  fn main() {
      let mut garden = Thermometer { readings: Vec::new() };
      garden.record(2.5);
      garden.record(-1.0);
      garden.record(4.0);
      garden.record(-3.5);

      println!("readings: {}", garden.count());
      println!("highest: {}", garden.highest());
      println!("below freezing: {}", garden.below_freezing());
  }
  RS
  cargo run
```

## Words from this lesson

- **method**: a function that belongs to a type and is called with a dot after a value, as in `savings.deposit(15)`.
- **implementation block** (`impl` block): `impl Account { ... }`, the place where a type's methods are written.
- **`self`**: a method's first parameter, the value before the dot.
- **`&self`**: the value lent to the method to read only.
- **`&mut self`**: the value lent to the method so that it may change it; the variable must be `let mut`.
- **scope**: the part of a program where a name can be used; a method's fields are not in it except through `self`.
