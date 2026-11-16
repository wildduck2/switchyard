---
id: reading-and-changing-fields
title: Reading and changing fields
summary: "A struct's fields are read with a dot and changed with an assignment, once the whole value is `mut`. To let a function read or change a struct, you lend it with `&` or `&mut`, and to make a new value that is mostly like an old one, you copy the rest of its fields with `..`."
minutes: 35
objectives:
  - Read a field in any expression and change it with `=`, `+=` and `-=` on a `mut` value
  - Lend a struct to a function with `&` to read it and with `&mut` to change it
  - Build one struct from another with the struct update syntax, `..other`
  - Read the errors for a value that is not `mut` and for text that moved into another value
sources:
  - title: The Rust Programming Language, Defining and Instantiating Structs
    url: https://doc.rust-lang.org/book/ch05-01-defining-structs.html
  - title: The Rust Programming Language, References and Borrowing
    url: https://doc.rust-lang.org/book/ch04-02-references-and-borrowing.html
  - title: The Rust Reference, Struct expressions
    url: https://doc.rust-lang.org/reference/expressions/struct-expr.html
resources:
  - title: Error code E0594
    url: https://doc.rust-lang.org/error_codes/E0594.html
    kind: reference
    note: "The long explanation of \"cannot assign\", the error for changing a field of a value that is not `mut`."
  - title: Error code E0382
    url: https://doc.rust-lang.org/error_codes/E0382.html
    kind: reference
    note: "The long explanation of \"use of moved value\", for text that moved into another struct."
---

## Values that change

A bank account is more than a name and a number written down once. Money comes in on pay day and goes out
when you buy shoes, and after each of those the balance is different. A library book's number of copies on
the shelf goes down each time someone borrows one. A program that models these things has to change a
struct's fields as it runs, and let its functions do the same.

## The idea: one value, fields that change

A struct value is one box with labelled compartments, and changing a field puts a new value in one
compartment while the others keep theirs. You can follow it with a state table, as in [[variables-and-state]],
with one column per field:

```text
  after the line                         account.owner     account.balance
  -------------------------------------  ----------------  ---------------
  let mut account = Account { ... };     "Ana"             100
  account.balance += 50;                 "Ana"             150
  account.balance -= 30;                 "Ana"             120
  account.owner.push_str(" Silva");      "Ana Silva"       120
```

It is still one account the whole time; only what is inside it changes.

## Reading and changing fields in Rust

Make a project for this lesson's examples:

```console runnable
$ mkdir -p ~/lab/structs
$ cd ~/lab/structs
$ cargo new fields
    Creating binary (application) `fields` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd fields
```

Put this program in `src/main.rs` and run it. It is the state table above, in Rust:

```rust
#[derive(Debug)]
struct Account {
    owner: String,
    balance: i64,
}

fn main() {
    let mut account = Account {
        owner: String::from("Ana"),
        balance: 100,
    };
    println!("{} has {}", account.owner, account.balance);

    account.balance += 50;
    println!("after pay day: {}", account.balance);

    account.balance -= 30;
    println!("after new shoes: {}", account.balance);

    account.owner.push_str(" Silva");
    println!("{:?}", account);
}
```

```console runnable
$ cargo run
   Compiling fields v0.1.0 (/home/learner/lab/structs/fields)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/fields`
Ana has 100
after pay day: 150
after new shoes: 120
Account { owner: "Ana Silva", balance: 120 }
```

- `balance` is an `i64`, a whole number that can go below zero, for an account that is overdrawn.
- `let mut account` makes the whole value changeable. In Rust, `mut` goes on the variable, never on one
  field: either every field of `account` can change, or none can.
- `account.balance += 50;` adds 50 to one field, exactly as `+=` does to a plain variable. `=`, `-=` and the
  rest work on fields too.
- `account.owner` is a `String`, so it has the `String` methods from [[text]]: `push_str` adds text to the end
  of it, inside the struct.
- A field reads like any value of its type: `account.balance` can go in a comparison, a sum or a
  `println!`.

Rust makes you choose `mut` because values that never change are easier to trust: when you read a program
and see `let account` without `mut`, you know its balance is the same on every line. Many languages let you
change any field of any value; Rust asks you to say so first. Take the `mut` away and add 50 again:

```rust
struct Account {
    owner: String,
    balance: i64,
}

fn main() {
    let account = Account {
        owner: String::from("Ana"),
        balance: 100,
    };
    account.balance += 50;
    println!("{} has {}", account.owner, account.balance);
}
```

```console runnable
$ cargo run
   Compiling fields v0.1.0 (/home/learner/lab/structs/fields)
error[E0594]: cannot assign to `account.balance`, as `account` is not declared as mutable
  --> src/main.rs:11:5
   |
11 |     account.balance += 50;
   |     ^^^^^^^^^^^^^^^^^^^^^ cannot assign
   |
help: consider changing this to be mutable
   |
 7 |     let mut account = Account {
   |         +++

For more information about this error, try `rustc --explain E0594`.
error: could not compile `fields` (bin "fields") due to 1 previous error
```

To **assign** is to put a new value in a place, which `+=` does. The error points at line 11, where the
change is, and the `help:` points back at line 7, where the variable was made, with `+++` under the word to
add: `mut`.

## Lending a struct to a function

Once a program does the same thing to an account in several places, that belongs in a function, as in
[[functions]]. A function that only reads the account should not get to change it, and one that deposits
money must. You say which by how you hand the account over:

```rust
struct Account {
    owner: String,
    balance: i64,
}

fn describe(account: &Account) -> String {
    format!("{} has {}", account.owner, account.balance)
}

fn deposit(account: &mut Account, amount: i64) {
    account.balance += amount;
}

fn main() {
    let mut savings = Account {
        owner: String::from("Bo"),
        balance: 20,
    };
    println!("{}", describe(&savings));

    deposit(&mut savings, 15);
    deposit(&mut savings, 40);
    println!("{}", describe(&savings));

    if savings.balance >= 50 {
        println!("{} can buy the 50 bike lock", savings.owner);
    }
}
```

```console runnable
$ cargo run
   Compiling fields v0.1.0 (/home/learner/lab/structs/fields)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/fields`
Bo has 20
Bo has 75
Bo can buy the 50 bike lock
```

- `account: &Account` means "a lent `Account`": the function can look at the caller's account, but not
  change it, and the caller still has it afterwards. It is the same `&` as the `&str` you met in [[text]],
  where a function looks at text it does not own.
- `account: &mut Account` means "an `Account` lent so that it may be changed". Inside, `account.balance +=
  amount` changes the caller's own account, not a copy.
- The caller writes the same mark: `describe(&savings)` lends it to look at, and `deposit(&mut savings, 15)`
  lends it to change. Lending to change only works when the variable itself is `let mut`.
- Inside the function, `account.balance` reads the field through the loan without any extra marks.

Rust's own word for lending is **borrowing**, and the lent value, `&savings` or `&mut savings`, is a
**reference**, because it refers back to a value that lives somewhere else:

```figure structs-lending-to-change
`account` refers back to `main`'s `savings`, so adding 15 through it changes the balance of `savings` itself, from 20 to 35.
```

`deposit` holds no account of its own, only a way to reach `savings`, so the change it makes is still there
when it returns. Handing over the struct itself, with no `&`, would give it away for good:
[[memory-and-ownership]] explains what that means, and why lending is the usual choice.

## Building one struct from another

An alarm clock has a weekday alarm, and the weekend alarm is the same except for the time. Writing every
field out again would repeat the ones that are the same, and if you later turn the volume down, you would
have to remember both. The **struct update syntax** says "and the rest of the fields from that value":

```rust
struct Alarm {
    hour: u32,
    minute: u32,
    every_day: bool,
    volume: u32,
}

fn main() {
    let weekday = Alarm {
        hour: 6,
        minute: 45,
        every_day: true,
        volume: 7,
    };
    let weekend = Alarm {
        hour: 9,
        minute: 30,
        ..weekday
    };

    println!(
        "{}:{} every day: {} volume: {}",
        weekday.hour, weekday.minute, weekday.every_day, weekday.volume
    );
    println!(
        "{}:{} every day: {} volume: {}",
        weekend.hour, weekend.minute, weekend.every_day, weekend.volume
    );
}
```

```console runnable
$ cargo run
   Compiling fields v0.1.0 (/home/learner/lab/structs/fields)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/fields`
6:45 every day: true volume: 7
9:30 every day: true volume: 7
```

- `..weekday`, two dots and a value of the same struct, comes last, after the fields you give yourself. It
  fills in every field you did not write, from `weekday`.
- The fields you wrote win: `weekend` has its own hour and minute, 9 and 30, and takes `every_day` and
  `volume` from `weekday`.
- `weekday` is unchanged, and still usable afterwards.

The two long `println!` lines are split over several lines to keep them readable; line breaks inside the
brackets change nothing.

### When the rest includes text

Numbers and `bool`s are copied by `..`. A `String` is not: there is one piece of text, and `..` moves it
into the new value. Here Bo's membership card is made from Ana's, with a new name:

```rust
struct Member {
    name: String,
    city: String,
    visits: u32,
}

fn main() {
    let ana = Member {
        name: String::from("Ana"),
        city: String::from("Lisbon"),
        visits: 3,
    };
    let bo = Member {
        name: String::from("Bo"),
        ..ana
    };

    println!("{} from {}", bo.name, bo.city);
    println!("{} from {}", ana.name, ana.city);
}
```

```console runnable
$ cargo run
   Compiling fields v0.1.0 (/home/learner/lab/structs/fields)
error[E0382]: borrow of moved value: `ana.city`
  --> src/main.rs:19:38
   |
13 |       let bo = Member {
   |  ______________-
14 | |         name: String::from("Bo"),
15 | |         ..ana
16 | |     };
   | |_____- value moved here
...
19 |       println!("{} from {}", ana.name, ana.city);
   |                                        ^^^^^^^^ value borrowed here after move
   |
   = note: move occurs because `ana.city` has type `String`, which does not implement the `Copy` trait

For more information about this error, try `rustc --explain E0382`.
error: could not compile `fields` (bin "fields") due to 1 previous error
```

The lines on the left draw a bracket around lines 13 to 16, the value that took `ana.city`: "value moved
here". To **move** a value is to hand it over so that the old place no longer has it, and `ana.city` was
moved into `bo`. Line 19 then asks for `ana.city` again: "value borrowed here after move", because printing
it would borrow, that is, lend out, text that `ana` no longer holds. The note names the reason: a `String`
is not copied when it is handed over, as numbers are. `ana.name` is fine, since `bo` got a new name of its
own; `ana.visits` is fine too, since a `u32` is copied.

```figure structs-update-moves-text
`..ana` copies `visits` but moves the `city` text into `bo`, so `ana`'s city box is left empty and reading it is E0382.
```

So give the new value its own text for every `String` field you still need in the old one, or stop using
the old one's moved fields. [[memory-and-ownership]] explains moves in full.

## Printing a field inside the braces

You can write a variable's name inside `{}` in `println!`, as in `"{total}"`. A field does not work there:

```rust
struct Account {
    owner: String,
    balance: i64,
}

fn main() {
    let account = Account {
        owner: String::from("Ana"),
        balance: 100,
    };
    println!("{account.owner} has {account.balance}");
}
```

```console runnable
$ cargo run
   Compiling fields v0.1.0 (/home/learner/lab/structs/fields)
error: invalid format string: field access isn't supported
  --> src/main.rs:11:16
   |
11 |     println!("{account.owner} has {account.balance}");
   |                ^^^^^^^^^^^^^ not supported in format string
   |
   = note: consider moving this expression to a local variable and then using the local here instead
help: consider using a positional formatting argument instead
   |
11 -     println!("{account.owner} has {account.balance}");
11 +     println!("{0} has {account.balance}", account.owner);
   |

error: could not compile `fields` (bin "fields") due to 1 previous error
```

Only a plain name goes inside the braces. Put empty braces in the text and the fields after it, in order:
`println!("{} has {}", account.owner, account.balance);`, as every program in this lesson does.

```mistakes Common mistakes
- **Changing a field of a value that is not `mut`.** ``error[E0594]: cannot assign to `account.balance`, as `account` is not declared as mutable ``: write `let mut account`.
- **Changing a struct lent with `&`.** A function with `account: &Account` that changes a field gives ``error[E0594]: cannot assign to `account.balance`, which is behind a `&` reference ``. Make the parameter `&mut Account`.
- **Lending with `&` to a function that wants `&mut`.** ``error[E0308]: mismatched types``, "types differ in mutability", with the note "expected mutable reference `&mut Account`, found reference `&Account`": call it with `deposit(&mut savings, 15)`.
- **Lending to change a value that is not `mut`.** ``error[E0596]: cannot borrow `savings` as mutable, as it is not declared as mutable ``: the variable needs `let mut` too.
- **Using text after `..` moved it.** ``error[E0382]: borrow of moved value: `ana.city` ``: give the new value its own `String` for that field, or stop using the old one's.
- **A field inside the braces of `println!`.** ``error: invalid format string: field access isn't supported``: write `{}` and put `account.balance` after the text.
```

## Check yourself

````quiz
id: door-counter
question: |
  What does this program print?

  ```rust
  struct Counter {
      people: u32,
      max: u32,
  }

  fn main() {
      let mut door = Counter { people: 0, max: 3 };
      door.people += 2;
      door.people -= 1;
      door.people += 3;
      if door.people > door.max {
          println!("too many: {}", door.people);
      } else {
          println!("fine: {}", door.people);
      }
  }
  ```
options:
  - text: "`too many: 4`"
    correct: true
  - text: "`fine: 3`"
    why: "Follow `door.people` line by line: 0, 2, 1, 4. Only `people` changes; `max` stays 3."
  - text: "`too many: 6`"
    why: "The second change takes 1 away: `-=` subtracts."
explain: "`door.people` ends at 4, and 4 > 3, so the first branch runs."
````

````quiz
id: alarm-update
question: |
  What does this program print?

  ```rust
  struct Alarm {
      hour: u32,
      minute: u32,
      volume: u32,
  }

  fn main() {
      let weekday = Alarm { hour: 7, minute: 0, volume: 5 };
      let sunday = Alarm { hour: 10, ..weekday };
      println!("{}:{} at volume {}", sunday.hour, sunday.minute, sunday.volume);
  }
  ```
options:
  - text: "`10:0 at volume 5`"
    correct: true
  - text: "`7:0 at volume 5`"
    why: "A field written before `..weekday` wins over the one from `weekday`, so `hour` is 10."
  - text: "`10:00 at volume 5`"
    why: "`{}` prints the number 0 as `0`. Only `{:02}` would pad it to two digits."
  - text: It does not build, because `minute` and `volume` are missing
    why: "`..weekday` fills in every field that is not written, so none is missing."
explain: "`sunday` gets `hour: 10` from its own line, and `minute` and `volume` from `weekday`."
````

````quiz
id: fill-the-tank
question: |
  What does this program print?

  ```rust
  struct Tank {
      litres: u32,
  }

  fn fill(tank: &mut Tank, litres: u32) {
      tank.litres += litres;
  }

  fn main() {
      let mut car = Tank { litres: 10 };
      fill(&mut car, 25);
      fill(&mut car, 5);
      println!("{}", car.litres);
  }
  ```
options:
  - text: "`40`"
    correct: true
  - text: "`10`"
    why: "`&mut car` lends `car` itself to `fill`, not a copy, so each change stays after the call returns."
  - text: "`15`"
    why: "Both calls change the same tank, so their amounts add up: 10, then 35, then 40."
explain: "`fill` gets a reference to `car` that it may change, and each call adds to the same field."
````

```quiz
id: lend-to-change
question: "A function must take money out of an `Account`. How should its parameter and the call look?"
options:
  - text: "`fn withdraw(account: &mut Account, amount: i64)`, called as `withdraw(&mut savings, 20)` on a `let mut savings`"
    correct: true
  - text: "`fn withdraw(account: &Account, amount: i64)`, called as `withdraw(&savings, 20)`"
    why: "A `&` loan is for looking only. Changing `account.balance` through it is E0594."
  - text: "`fn withdraw(account: &mut Account, amount: i64)`, called as `withdraw(&mut savings, 20)` on a `let savings`"
    why: "A value can be lent to change only when the variable is `mut`: E0596, cannot borrow as mutable."
explain: "Both ends say `&mut`, and the variable is `let mut`, so the change to the caller's account is allowed and stays."
```

```quiz
id: field-in-braces
question: "What happens with `println!(\"{account.balance}\");`?"
options:
  - text: "It does not build: \"invalid format string: field access isn't supported\""
    correct: true
  - text: It prints the balance
    why: "Only a plain variable name works inside the braces. A field needs `println!(\"{}\", account.balance);`."
  - text: "It prints `{account.balance}` as it is"
    why: "Braces in a `println!` text are always read as a place for a value; this one is refused when the program is built."
explain: "Put empty braces in the text and the field after it: `println!(\"{}\", account.balance);`."
```

```quiz
id: update-moves-text
question: "`let bo = Member { name: String::from(\"Bo\"), ..ana };`, where `Member` has a `name` and a `city`, both `String`. Which of `ana`'s fields can still be used afterwards?"
options:
  - text: "`ana.name` only, because `ana.city` moved into `bo`"
    correct: true
  - text: Both, because `..ana` copies the fields
    why: "Numbers and `bool`s are copied, but a `String` is moved: there is only one piece of text."
  - text: Neither, because `ana` is gone
    why: "Only the fields that `..ana` filled in, here `city`, moved. `bo` got a new name of its own, so `ana.name` stays."
explain: "Using `ana.city` afterwards is E0382, borrow of moved value."
```

## Practice

The **Prepare the sandbox for this task** button makes each task's project in `~/lab/structs`, if it is
not there already, so pressing it again never throws away your work.

```task
id: fix-savings
title: Let the functions change the account
goal: |
  `~/lab/structs/savings` puts money into Sam's account and takes some out with two functions, `deposit` and `withdraw`, but it does not build. Fix it so that it prints `Sam has 185`, with no warnings. Keep the two functions, with the account as their first parameter: the checks call them with other accounts.

  Fix one error at a time, and run `cargo run` after each: a fix can bring the next error into view.
hints:
  - "E0594 says the functions get the account lent with `&`, which is for looking only. Lending to change is `&mut`."
  - "Once the parameters are `&mut Account`, the calls must lend the same way: `deposit(&mut savings, 50)`."
  - "Lending to change needs a changeable variable: `let mut savings`."
folder: /home/learner/lab/structs/savings
setup: |
  @include shared/reading-and-changing-fields.sh
checks:
  - name: The program prints Sam has 185
    run: sy-run /home/learner/lab/structs/savings
    expect: Sam has 185
  - name: deposit and withdraw change the account they are lent
    run: |
      sy-test /home/learner/lab/structs/savings <<'RS'
      include!("../src/main.rs");
      #[test]
      fn deposit_adds() {
          let mut a = Account { owner: String::from("Kim"), balance: 10 };
          deposit(&mut a, 5);
          assert_eq!(a.balance, 15);
      }
      #[test]
      fn withdraw_takes_away() {
          let mut a = Account { owner: String::from("Kim"), balance: 10 };
          withdraw(&mut a, 25);
          assert_eq!(a.balance, -15);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/structs/savings
    expect: no warnings
solution: |
  cd /home/learner/lab/structs/savings
  cat > src/main.rs <<'RS'
  struct Account {
      owner: String,
      balance: i64,
  }

  fn deposit(account: &mut Account, amount: i64) {
      account.balance += amount;
  }

  fn withdraw(account: &mut Account, amount: i64) {
      account.balance -= amount;
  }

  fn main() {
      let mut savings = Account {
          owner: String::from("Sam"),
          balance: 200,
      };
      deposit(&mut savings, 50);
      withdraw(&mut savings, 80);
      deposit(&mut savings, 15);

      println!("{} has {}", savings.owner, savings.balance);
  }
  RS
  cargo run
```

```task
id: print-jobs
title: Print jobs from one report
goal: |
  `~/lab/structs/print_jobs` describes print jobs for an office printer. It has a `report` job and is meant to have two more made from it, which the comments in `main` describe, but they are missing, so it does not build. Make them with the struct update syntax, `..report`, writing only the fields that differ:

  - `draft`: the same as `report`, but only 1 copy
  - `handout`: the same as `report`, but 2 pages, in colour

  The program should then print these three lines, with no warnings:

  ```text
  pages: 12, copies: 3, colour: false, double-sided: true, sheets: 18
  pages: 12, copies: 1, colour: false, double-sided: true, sheets: 6
  pages: 2, copies: 3, colour: true, double-sided: true, sheets: 3
  ```
hints:
  - "Write each new value as `let draft = PrintJob { copies: 1, ..report };`, in place of its comment."
  - "`..report` goes last, after the fields you write yourself. Every field of `PrintJob` is a number or a `bool`, so `report` can still be used afterwards."
folder: /home/learner/lab/structs/print_jobs
setup: |
  @include shared/reading-and-changing-fields.sh
checks:
  - name: The program prints the three print jobs
    run: sy-run /home/learner/lab/structs/print_jobs
    expect: |-
      pages: 12, copies: 3, colour: false, double-sided: true, sheets: 18
      pages: 12, copies: 1, colour: false, double-sided: true, sheets: 6
      pages: 2, copies: 3, colour: true, double-sided: true, sheets: 3
  - name: src/main.rs builds two jobs with ..report
    run: grep -c -E '\.\.report' /home/learner/lab/structs/print_jobs/src/main.rs
    expect: "2"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/structs/print_jobs
    expect: no warnings
solution: |
  cd /home/learner/lab/structs/print_jobs
  cat > src/main.rs <<'RS'
  struct PrintJob {
      pages: u32,
      copies: u32,
      colour: bool,
      double_sided: bool,
  }

  fn sheets(job: &PrintJob) -> u32 {
      let mut per_copy = job.pages;
      if job.double_sided {
          // two pages fit on one sheet, and an odd last page still needs a sheet
          per_copy = (job.pages + 1) / 2;
      }
      per_copy * job.copies
  }

  fn describe(job: &PrintJob) -> String {
      format!(
          "pages: {}, copies: {}, colour: {}, double-sided: {}, sheets: {}",
          job.pages,
          job.copies,
          job.colour,
          job.double_sided,
          sheets(job)
      )
  }

  fn main() {
      let report = PrintJob {
          pages: 12,
          copies: 3,
          colour: false,
          double_sided: true,
      };
      let draft = PrintJob { copies: 1, ..report };
      let handout = PrintJob {
          pages: 2,
          colour: true,
          ..report
      };

      println!("{}", describe(&report));
      println!("{}", describe(&draft));
      println!("{}", describe(&handout));
  }
  RS
  cargo run
```

## Words from this lesson

- **assign**: put a new value in a place, such as a field, with `=`, `+=`, `-=` and the like.
- **`let mut` on a struct**: makes every field of that value changeable; Rust has no `mut` for one field.
- **borrowing**: Rust's word for lending a value to a function or a variable without handing it over.
- **reference**: a lent value, written `&savings` to look at it or `&mut savings` to change it.
- **`&Account`**: the type of an `Account` lent for looking only.
- **`&mut Account`**: the type of an `Account` lent so that it may be changed.
- **struct update syntax**: `..other` at the end of a struct value, which fills in every field not written from `other`.
- **move**: hand a value over so that the old place no longer has it, as `..` does with a `String` field.
