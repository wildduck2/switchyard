---
id: one-of-several-kinds
title: One of several kinds
summary: "Some values can only be one of a short, fixed list: a cup is small, medium or large, a day is Monday to Sunday. An enum is a type you make by writing that list down, so the compiler refuses anything that is not on it."
minutes: 30
objectives:
  - Define an enum whose variants list every value a type can have
  - Make a value of an enum with `Enum::Variant` and print it with `{:?}`
  - Choose by variant with `match`, and compare two values with `==` after deriving `PartialEq`
sources:
  - title: The Rust Programming Language, Defining an Enum
    url: https://doc.rust-lang.org/book/ch06-01-defining-an-enum.html
  - title: Rust by Example, Enums
    url: https://doc.rust-lang.org/rust-by-example/custom_types/enum.html
  - title: The Rust Reference, Enumerations
    url: https://doc.rust-lang.org/reference/items/enumerations.html
resources:
  - title: Rustlings, enums exercises
    url: https://github.com/rust-lang/rustlings/tree/main/exercises/08_enums
    kind: lab
    note: Three small programs to fix, the same kind of practice as this module's tasks.
---

## A cup is small, medium or large

A coffee shop sells its drinks in three sizes. Every order has a size, and the size is always exactly one of
the three. How should a program hold it?

You could keep it as text, `"large"`. Then nothing stops a typo: `"lrage"` is text too, and the program
carries it along until the till cannot find a price for it. You could keep it as a number, 0, 1 or 2. Then
nobody reading the code remembers whether 2 means large or small, and nothing stops a 7. Both choices let in
values that make no sense, and the program only finds out when it is already running.

This lesson gives you a better tool: a type that lists its values.

## The idea: a type that lists its values

An **enum** (short for *enumeration*, a list of things counted out one by one) is a type you make by listing
every value it can have. Each item in the list is a **variant**. A value of the enum is always exactly one of
its variants, never two at once and never something else.

```text
  the type          the only values it has
  +--------+        +---------+  +----------+  +---------+
  |  Size  |  --->  |  Small  |  |  Medium  |  |  Large  |
  +--------+        +---------+  +----------+  +---------+

  a Size is always exactly one of these three boxes
```

In [[structs]] you made types that hold several values at once: a book has a title **and** an author **and**
a year. An enum is the other way of making a type: a size is small **or** medium **or** large. Programmers
use both all the time, and most real data mixes them.

## An enum in Rust

```rust
#[derive(Debug)]
enum Size {
    Small,
    Medium,
    Large,
}

fn main() {
    let first = Size::Medium;
    let second = Size::Large;
    let third = Size::Small;
    println!("first cup: {:?}", first);
    println!("second cup: {:?}", second);
    println!("third cup: {:?}", third);
}
```

```console
$ cargo run
   Compiling coffee v0.1.0 (/home/learner/lab/enums-and-options/coffee)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/coffee`
first cup: Medium
second cup: Large
third cup: Small
```

Line by line:

- `enum Size { ... }` defines a new type named `Size`. Inside the curly brackets are its variants, separated
  by commas. Rust names types and variants in **CamelCase**: each word starts with a capital letter and there
  are no underscores, so `Size`, `Small`, and for a longer name `ExtraLarge`.
- `#[derive(Debug)]` asks Rust to write the code that prints a `Size` with `{:?}`, as it did for structs in
  [[structs]]. It prints the variant's name.
- `Size::Medium` is how you write the value. The two colons, `::`, mean "the one inside": `Medium` from inside
  `Size`. That full name, the enum and the variant together, is called a **path**. You always write the enum's
  name in front, because two enums may both have a variant called `Medium`.
- `let first = Size::Medium;` gives that value a name, exactly as with a number or a string. The type of
  `first` is `Size`.

### The compiler knows the list

Because the list is part of the type, a misspelled size is caught before the program ever runs. Change
`Size::Large` to `Size::Lrage` and build:

```console
$ cargo build
   Compiling coffee v0.1.0 (/home/learner/lab/enums-and-options/coffee)
error[E0599]: no variant, associated function, or constant named `Lrage` found for enum `Size` in the current scope
  --> src/main.rs:10:24
   |
 2 | enum Size {
   | --------- variant, associated function, or constant `Lrage` not found for this enum
...
10 |     let second = Size::Lrage;
   |                        ^^^^^ variant, associated function, or constant not found in `Size`
   |
help: there is a variant with a similar name
   |
10 -     let second = Size::Lrage;
10 +     let second = Size::Large;
   |

For more information about this error, try `rustc --explain E0599`.
error: could not compile `coffee` (bin "coffee") due to 1 previous error
```

Error E0599 says there is no `Lrage` in `Size`, points at line 2 where `Size` is defined, and the `help`
suggests the variant with the closest spelling. The text version of this mistake would have built and run.
(The message also mentions "associated function", such as the `new` functions from [[structs]], and
"constant": those are other things that can live inside a type, written with the same `::`, and here none of
them is named `Lrage` either.)

## Using an enum: match on the variant

The most common thing to do with an enum is to choose by variant. You met `match` in [[decisions]], where it
chose by number; it chooses by variant the same way. Here the price of a cup is a method on `Size`, written
in an `impl` block as you did for structs:

```rust
#[derive(Debug)]
enum Size {
    Small,
    Medium,
    Large,
}

impl Size {
    fn price_in_cents(&self) -> u32 {
        match self {
            Size::Small => 250,
            Size::Medium => 300,
            Size::Large => 350,
        }
    }
}

fn main() {
    let order = [Size::Large, Size::Small, Size::Medium, Size::Large];
    let mut total = 0;
    for cup in order {
        let price = cup.price_in_cents();
        println!("{:?} costs {} cents", cup, price);
        total += price;
    }
    println!("total: {} cents", total);
}
```

```console
$ cargo run
   Compiling coffee v0.1.0 (/home/learner/lab/enums-and-options/coffee)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/coffee`
Large costs 350 cents
Small costs 250 cents
Medium costs 300 cents
Large costs 350 cents
total: 1250 cents
```

- `impl Size` holds the methods of `Size`, the same way `impl` held a struct's methods.
- `match self` looks at which variant this cup is. Each **arm** is a pattern, `=>`, and the value to give:
  `Size::Small => 250` means "if it is `Small`, the answer is 250". The `match` is the last expression of the
  method, so its value is what the method returns.
- `let order = [...]` is an array of four sizes, and `for cup in order` visits them in order, as in [[lists]].
  `cup.price_in_cents()` calls the method on each one.
- The total, 350 + 250 + 300 + 350, is 1250.

Notice that the shop's prices live in one place, the `match`. When a price changes, there is one line to edit.

## Comparing two values with ==

Sometimes you only want to know whether a value is one particular variant: is this cup large? `==` compares
two values, but Rust only allows it on types that say how to compare themselves. Adding `PartialEq` to the
`derive` line, as you did for structs, writes that code: two `Size` values are equal when they are the same
variant.

This program also shows a function that **returns** an enum, picking the cup for a number of millilitres:

```rust
#[derive(Debug, PartialEq)]
enum Size {
    Small,
    Medium,
    Large,
}

fn size_for(millilitres: u32) -> Size {
    if millilitres <= 250 {
        Size::Small
    } else if millilitres <= 350 {
        Size::Medium
    } else {
        Size::Large
    }
}

fn main() {
    let wanted = [200, 400, 330, 500];
    let mut large_cups = 0;
    for millilitres in wanted {
        let cup = size_for(millilitres);
        if cup == Size::Large {
            large_cups += 1;
        }
        println!("{} ml needs a {:?} cup", millilitres, cup);
    }
    println!("large cups to fetch: {}", large_cups);
}
```

```console
$ cargo run
   Compiling coffee v0.1.0 (/home/learner/lab/enums-and-options/coffee)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/coffee`
200 ml needs a Small cup
400 ml needs a Large cup
330 ml needs a Medium cup
500 ml needs a Large cup
large cups to fetch: 2
```

`size_for` has the return type `Size`, and each branch of the `if` gives one variant. `cup == Size::Large` is
`true` for the 400 and the 500, so `large_cups` ends at 2.

```note Rust's enums are their own type
In some languages, such as C, an enum is a set of names for whole numbers, and a `Size` can be mixed up with
any other number. In Rust an enum is a type of its own: a `Size` is never a number, and a number is never a
`Size`. That is what lets the compiler refuse `Lrage` and 7.
```

## Check yourself

````quiz
id: predict-light
question: |
  What does this program print?

  ```rust
  #[derive(Debug)]
  enum Light {
      Red,
      Yellow,
      Green,
  }

  fn main() {
      let now = Light::Yellow;
      match now {
          Light::Red => println!("stop"),
          Light::Yellow => println!("get ready to stop"),
          Light::Green => println!("go"),
      }
      println!("{:?}", now);
  }
  ```
options:
  - text: "`get ready to stop`, then `Yellow`"
    correct: true
  - text: "`get ready to stop`, then `Light::Yellow`"
    why: "`{:?}` from `derive(Debug)` prints the variant's name alone, without the enum's name."
  - text: "`stop`, `get ready to stop` and `go`, then `Yellow`"
    why: "A `match` runs one arm: the first whose pattern fits the value."
  - text: "`get ready to stop`, then `1`"
    why: "A Rust enum is not a number; `{:?}` prints the variant's name."
explain: "`now` is `Light::Yellow`, so only the `Yellow` arm runs, and then `{:?}` prints `Yellow`."
````

````quiz
id: predict-order-total
question: |
  The prices are those of the lesson: `Small` 250, `Medium` 300, `Large` 350, and `Size` derives `PartialEq`.
  What does this print?

  ```rust
  fn main() {
      let order = [Size::Medium, Size::Small, Size::Medium, Size::Large];
      let mut total = 0;
      for cup in order {
          if cup != Size::Large {
              total += cup.price_in_cents();
          }
      }
      println!("{}", total);
  }
  ```
options:
  - text: "850"
    correct: true
  - text: "1200"
    why: "`!=` means \"is not equal to\", so the `Large` cup is skipped."
  - text: "350"
    why: "That is the one cup the `if` skips. The other three are added: 300 + 250 + 300."
  - text: "It does not build, because `!=` does not work on enums"
    why: "`derive(PartialEq)` gives both `==` and `!=`."
explain: "Every cup except the large one is added: 300 + 250 + 300 = 850."
````

```quiz
id: when-caught
question: "A program has `enum Size { Small, Medium, Large }` and somewhere writes `Size::Lrage`. When is the mistake found?"
options:
  - text: When the program is compiled, with error E0599
    correct: true
  - text: When that line runs, as a panic
    why: "The variants are part of the type, so the compiler checks every name before the program can run."
  - text: Never; `Lrage` becomes a fourth size
    why: "Only the variants written in the `enum` exist. Nothing adds new ones."
explain: "Catching it at compile time is the point of an enum: a value that is not on the list cannot be written."
```

```quiz
id: write-a-value
question: "Which line makes a value of `enum Size { Small, Medium, Large }`?"
options:
  - text: "`let cup = Size::Small;`"
    correct: true
  - text: "`let cup = Small;`"
    why: "Without `Size::` in front, Rust looks for a variable named `Small` and fails with E0425."
  - text: "`let cup = \"Small\";`"
    why: "That is a piece of text, a `&str`, not a `Size`."
  - text: "`let cup = Size;`"
    why: "`Size` is the type. A value is one of its variants."
explain: "A variant is written with its path, the enum's name, `::`, then the variant's name."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their packages in `~/lab/enums-and-options`,
if they are not there: `cup_menu` and `timetable`.

````task
id: add-large-cups
title: Large cups on the menu
goal: |
  The shop started selling large cups, but `~/lab/enums-and-options/cup_menu` does not build: `main` orders a
  `Size::Large`, and `Size` has no such variant. Add a `Large` variant that costs 350 cents, so that the program
  prints:

  ```text
  Small: 250 cents
  Large: 350 cents
  Medium: 300 cents
  total: 900 cents
  ```

  with no warnings. Run `cargo run` in the folder to see the error first.
hints:
  - "The variants are listed inside `enum Size { ... }`, one per line, each followed by a comma."
  - "After you add the variant, the compiler points at the `match` in `price_in_cents`: it needs an arm for the new size too, `Size::Large => 350,`."
folder: /home/learner/lab/enums-and-options/cup_menu
setup: |
  @include shared/kinds.sh
checks:
  - name: The program prints each cup's price and the total
    run: sy-run /home/learner/lab/enums-and-options/cup_menu
    expect: |-
      Small: 250 cents
      Large: 350 cents
      Medium: 300 cents
      total: 900 cents
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/enums-and-options/cup_menu
    expect: no warnings
solution: |
  cd /home/learner/lab/enums-and-options/cup_menu
  cat > src/main.rs <<'RS'
  #[derive(Debug)]
  enum Size {
      Small,
      Medium,
      Large,
  }

  impl Size {
      fn price_in_cents(&self) -> u32 {
          match self {
              Size::Small => 250,
              Size::Medium => 300,
              Size::Large => 350,
          }
      }
  }

  fn main() {
      let order = [Size::Small, Size::Large, Size::Medium];
      let mut total = 0;
      for cup in order {
          let price = cup.price_in_cents();
          println!("{:?}: {} cents", cup, price);
          total += price;
      }
      println!("total: {} cents", total);
  }
  RS
  cargo run
````

````task
id: weekend-timetable
title: Weekend trains
goal: |
  A railway runs a train every 15 minutes on weekdays and every 30 minutes at the weekend.
  `~/lab/enums-and-options/timetable` has a `Day` enum with the seven days, and a method `is_weekend` that is
  not written yet: its body is `todo!()`, a placeholder that builds but stops the program with the message
  `not yet implemented` when it runs. Write `is_weekend` so that it gives `true` for Saturday and Sunday and
  `false` for the other days, and the program prints:

  ```text
  Monday: a train every 15 minutes
  Tuesday: a train every 15 minutes
  Wednesday: a train every 15 minutes
  Thursday: a train every 15 minutes
  Friday: a train every 15 minutes
  Saturday: a train every 30 minutes
  Sunday: a train every 30 minutes
  ```

  with no warnings.
hints:
  - "Replace `todo!()` with `match self { ... }` and one arm per day, each giving `true` or `false`."
  - "An arm looks like `Day::Saturday => true,`. Every day needs one, or the program does not build."
folder: /home/learner/lab/enums-and-options/timetable
setup: |
  @include shared/kinds.sh
checks:
  - name: Weekdays get a train every 15 minutes and the weekend every 30
    run: sy-run /home/learner/lab/enums-and-options/timetable
    expect: |-
      Monday: a train every 15 minutes
      Tuesday: a train every 15 minutes
      Wednesday: a train every 15 minutes
      Thursday: a train every 15 minutes
      Friday: a train every 15 minutes
      Saturday: a train every 30 minutes
      Sunday: a train every 30 minutes
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/enums-and-options/timetable
    expect: no warnings
solution: |
  cd /home/learner/lab/enums-and-options/timetable
  cat > src/main.rs <<'RS'
  #[derive(Debug)]
  enum Day {
      Monday,
      Tuesday,
      Wednesday,
      Thursday,
      Friday,
      Saturday,
      Sunday,
  }

  impl Day {
      // true on Saturday and Sunday, false on the other five days
      fn is_weekend(&self) -> bool {
          match self {
              Day::Monday => false,
              Day::Tuesday => false,
              Day::Wednesday => false,
              Day::Thursday => false,
              Day::Friday => false,
              Day::Saturday => true,
              Day::Sunday => true,
          }
      }
  }

  fn main() {
      let week = [
          Day::Monday,
          Day::Tuesday,
          Day::Wednesday,
          Day::Thursday,
          Day::Friday,
          Day::Saturday,
          Day::Sunday,
      ];
      for day in week {
          if day.is_weekend() {
              println!("{:?}: a train every 30 minutes", day);
          } else {
              println!("{:?}: a train every 15 minutes", day);
          }
      }
  }
  RS
  cargo run
````

````mistakes
- **Printing an enum with `{}`.** `println!("first cup: {}", first);` fails:

  ```text
  error[E0277]: `Size` doesn't implement `std::fmt::Display`
    --> src/main.rs:12:31
     |
  12 |     println!("first cup: {}", first);
     |                          --   ^^^^^ `Size` cannot be formatted with the default formatter
     |                          |
     |                          required by this formatting parameter
  ```

  `{}` is for text meant for people, and Rust does not guess how a `Size` should read. Use `{:?}` with
  `#[derive(Debug)]`, or write a method that returns the words you want, as `price_in_cents` returns a number.
- **Leaving out the enum's name.** `let third = Small;` fails:

  ```text
  error[E0425]: cannot find value `Small` in this scope
    --> src/main.rs:11:17
     |
  11 |     let third = Small;
     |                 ^^^^^ not found in this scope
  ```

  Write the path, `Size::Small`. (The compiler's help offers a `use` line instead, a way to bring a name in
  that [[organizing-code]] covers; the path is simpler.)
- **Comparing without `PartialEq`.** With only `#[derive(Debug)]`, `cup == Size::Large` fails:

  ```text
  error[E0369]: binary operation `==` cannot be applied to type `Size`
  help: consider annotating `Size` with `#[derive(PartialEq)]`
  ```

  Add `PartialEq` to the `derive` line: `#[derive(Debug, PartialEq)]`.
- **Misspelling a variant.** `Size::Lrage` fails with E0599, and the `help` line names the variant you meant.
- **A variant nobody uses.** If no line of the program ever makes a `Size::Small`, the build warns:

  ```text
  warning: variant `Small` is never constructed
  ```

  Either the program is missing something, or the variant is not needed.
````

## Words from this lesson

- **enum**: a type made by listing every value it can have; a value of it is exactly one of them.
- **variant**: one of the values listed in an enum, such as `Small` in `Size`.
- **path**: a name with the place it lives in front, joined by `::`, such as `Size::Small`.
- **CamelCase**: the naming style for types and variants, each word starting with a capital: `ExtraLarge`.
- **`#[derive(Debug, PartialEq)]`**: asks Rust to write the code that prints a value with `{:?}` and compares two
  values with `==` and `!=`.
