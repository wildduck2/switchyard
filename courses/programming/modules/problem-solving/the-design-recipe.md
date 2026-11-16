---
id: the-design-recipe
title: The design recipe
summary: "The design recipe puts this module's steps in a fixed order for every function: the data, then the signature with a purpose statement and a stub, then examples, then a template from the shape of the input, then the body, and last, running the examples as checks. Each step is small, and each catches a different kind of mistake before it becomes a bug."
minutes: 45
objectives:
  - Name the six steps of the design recipe and what each one produces
  - Write a purpose statement that says in plain words what a function computes, without saying how
  - Build a template from the shape of the input data, a struct, an enum or a list, before writing the body
  - Design a function from a problem statement by following the steps in order, and check it against its examples
sources:
  - title: How to Design Programs, Preface, Figure 1, The basic steps of a function design recipe
    url: https://htdp.org/2026-5-28/Book/part_preface.html
  - title: How to Design Programs, Part I, 3.1 Designing Functions
    url: https://htdp.org/2026-5-28/Book/part_one.html
  - title: The Rust Programming Language, The match Control Flow Construct
    url: https://doc.rust-lang.org/book/ch06-02-match.html
resources:
  - title: Rust by Example, Enums
    url: https://doc.rust-lang.org/rust-by-example/custom_types/enum.html
    kind: guide
    note: "Enums with and without data, matched arm by arm: the template for an enum input, with runnable examples."
  - title: The Rust Programming Language, Writing Automated Tests
    url: https://doc.rust-lang.org/book/ch11-00-testing.html
    kind: guide
    note: "Where step 6 goes next: the examples written as tests that `cargo test` runs, the subject of the next module."
---

## A recipe for every function

The last four lessons each added one habit: understand the problem, work examples, plan the steps, break big problems into pieces. Done in a different order each time, or only when you remember, they help a little. Done in the same order every time, for every function, they turn into a method you can trust when the problem is new and you do not know where to start.

The book *How to Design Programs* calls this method the **design recipe**. Like a cooking recipe, it is a list of steps in order, and each step produces something you can see: a type, a comment, a table, an outline. Here are its six steps, as the book names them, with what each one means in Rust:

| Step | What you write | The mistake it catches |
| --- | --- | --- |
| 1. From problem analysis to data definitions | the types the problem talks about: a number type, a struct, an enum | values that should not be possible |
| 2. Signature, purpose statement, header | the function's first line, a comment saying what it computes, and a stub body, `todo!()` | not knowing what the function is for |
| 3. Functional examples | inputs and their expected outputs, worked by hand | misreading the problem |
| 4. Function template | an outline of the body that follows the shape of the input | forgetting a case or a field |
| 5. Function definition | the body, filling in the template | little is left to catch: the steps before did the thinking |
| 6. Testing | the examples run as checks, every one `ok` | mistakes in the body |

The steps are not new. What is new is doing all of them, in this order, so that by the time you write the body, step 5, most of the thinking is done.

## The café's prices, step by step

A café wants its till to price drinks. The price list says: "Small £2.50, medium £3.00, large £3.50. An extra shot of coffee is 60p more, and oat milk 40p more." The project for this lesson is `~/lab/problem-solving/coffee`:

```sh runnable
mkdir -p ~/lab/problem-solving && cd ~/lab/problem-solving && cargo new coffee && cd coffee
```

### Step 1: the data

Ask what kinds of values the problem talks about, and write each as a type. A size is exactly one of three, so it is an enum, as in [[enums-and-options]]. A drink has a size and two yes-or-no choices, so it is a struct, as in [[structs]]:

```rust
// Step 1, the data: the sizes the café sells, and one drink on an order.
enum Size {
    Small,
    Medium,
    Large,
}

struct Drink {
    size: Size,
    extra_shot: bool,
    oat_milk: bool,
}
```

A **data definition** is a type that says what the information looks like, plus a comment for anything the type cannot say. Already it rules things out: a drink cannot be "extra large" or have no size, because `Size` has no such value.

### Step 2: signature, purpose statement and stub

Write the function's first line, the signature, and above it a **purpose statement**: one or two sentences, in plain words, that say what the function computes. It names the inputs and says what the result means. It does not say how. Saying what a function does in plain human language, rather than in code, is called specifying it in **natural language**, and a good purpose statement is enough for someone to use the function without reading its body. Then give it a stub body so the program builds. The book calls the signature with its stub the **header**:

```rust
// The price of one drink, in pence: 250 small, 300 medium, 350 large, plus 60
// for an extra shot and 40 for oat milk.
fn price(drink: &Drink) -> u32 {
    todo!()
}
```

The signature says a lent drink goes in and a whole number of pence comes out. The purpose statement says which number. Compare it with a comment that says how: "matches on the size, then adds 60 if...". That one goes out of date the moment the code changes, and tells a caller nothing they need.

### Step 3: examples

Work examples by hand, as two lessons ago, with the working:

| Drink | Working | Expected |
| --- | --- | --- |
| small, nothing extra | the small price | 250 |
| large, extra shot | 350 + 60 | 410 |
| medium, oat milk | 300 + 40 | 340 |
| large, shot and oat milk | 350 + 60 + 40 | 450 |

The last one is the awkward one: both extras at once. Write them in `main` straight away, with the `check` function from the last lesson, so they are ready for step 6:

```rust
fn check(example: &str, ok: bool) {
    if ok {
        println!("ok     {example}");
    } else {
        println!("WRONG  {example}");
    }
}

fn main() {
    // Step 3, the examples, worked by hand
    let small = Drink { size: Size::Small, extra_shot: false, oat_milk: false };
    let large_shot = Drink { size: Size::Large, extra_shot: true, oat_milk: false };
    let medium_oat = Drink { size: Size::Medium, extra_shot: false, oat_milk: true };
    let large_both = Drink { size: Size::Large, extra_shot: true, oat_milk: true };
    check("small, nothing extra: 250", price(&small) == 250);
    check("large, extra shot: 350 + 60 = 410", price(&large_shot) == 410);
    check("medium, oat milk: 300 + 40 = 340", price(&medium_oat) == 340);
    check("large, shot and oat milk: 350 + 60 + 40 = 450", price(&large_both) == 450);
}
```

The program builds now, with two warnings, that `drink` and the fields of `Drink` are never used, and running it stops at the `todo!` with `not yet implemented`. That is the right state for the end of step 3: everything is in place except the body, and the warnings go away when the body uses them.

### Step 4: the template

Before thinking about prices at all, write down what the input gives you to work with. The input is a `Drink`, a struct, so the template lists its fields. One field is a `Size`, an enum, so it gets a `match` with an arm for each variant. The template is not real Rust yet; the `...` are the gaps step 5 fills:

```text
fn price(drink: &Drink) -> u32 {
    ... match drink.size {
        Size::Small => ...,
        Size::Medium => ...,
        Size::Large => ...,
    } ...
    ... drink.extra_shot ...
    ... drink.oat_milk ...
}
```

A **template** is the outline of a function's body that comes from the shape of its input, not from the problem. The same shapes always give the same outlines:

| The input is | The template starts with |
| --- | --- |
| a struct | each of its fields: `drink.size`, `drink.extra_shot`, `drink.oat_milk` |
| an enum | a `match` with one arm for each variant |
| an `Option` | a `match` with an arm for `Some(value)` and one for `None` |
| a list or slice | a `for` loop over it, usually with a running value before it |
| a number, with ranges in the problem | an `if` and `else if` chain, one branch for each range |

The template's job is to make sure nothing is forgotten. Every field is in it, and every variant has an arm, so a case cannot be left out by accident.

### Step 5: the body

Now fill in the gaps, using the purpose statement and the examples. Each size's arm gives its price, and each `bool` field decides whether its extra is added:

```rust
// The price of one drink, in pence: 250 small, 300 medium, 350 large, plus 60
// for an extra shot and 40 for oat milk.
fn price(drink: &Drink) -> u32 {
    let mut pence = match drink.size {
        Size::Small => 250,
        Size::Medium => 300,
        Size::Large => 350,
    };
    if drink.extra_shot {
        pence += 60;
    }
    if drink.oat_milk {
        pence += 40;
    }
    pence
}
```

### Step 6: testing

Run the examples:

```console
$ cargo run
   Compiling coffee v0.1.0 (/home/learner/lab/problem-solving/coffee)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/coffee`
ok     small, nothing extra: 250
ok     large, extra shot: 350 + 60 = 410
ok     medium, oat milk: 300 + 40 = 340
ok     large, shot and oat milk: 350 + 60 + 40 = 450
```

Every example agrees with the body. Here is what step 6 catches. A common way to write the two extras is with `else if`, because they look like two choices:

```rust
    if drink.extra_shot {
        pence += 60;
    } else if drink.oat_milk {
        pence += 40;
    }
```

```console
$ cargo run
   Compiling coffee v0.1.0 (/home/learner/lab/problem-solving/coffee)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/coffee`
ok     small, nothing extra: 250
ok     large, extra shot: 350 + 60 = 410
ok     medium, oat milk: 300 + 40 = 340
WRONG  large, shot and oat milk: 350 + 60 + 40 = 450
```

The two extras are not a choice between them; a drink can have both. Only the awkward example, from step 3, tries both at once, and only step 6 runs it. In [[testing]], these checks become real tests that `cargo test` runs for you, and step 6 becomes one command.

## The recipe again, for a list

The recipe is for every function, so the till's next function goes through it too: the total of a whole order.

1. **Data**: an order is a list of drinks, a slice `&[Drink]`. The types exist already.
2. **Signature, purpose, stub**: `fn order_total(order: &[Drink]) -> u32`, with "The total of an order, in pence: the prices of its drinks added up. An empty order is 0."
3. **Examples**: an empty order is 0, the awkward one; the small drink alone is 250; small, large with a shot and medium with oat milk is 250 + 410 + 340 = 1000.
4. **Template**: the input is a list, so a `for` loop with a running total. Each item is a `Drink`, and there is already a function that does the work for one drink: `price`. A template that reaches a type with its own function calls that function.
5. **Body**: fill in the template.
6. **Testing**: run the examples.

```rust
// The total of an order, in pence: the prices of its drinks added up. An empty
// order is 0.
fn order_total(order: &[Drink]) -> u32 {
    let mut total = 0;
    for drink in order {
        total += price(drink);
    }
    total
}
```

The examples go at the end of `main`, after the ones for `price`. The three drinks move into an array, and `&order[..1]`, a slice of the first drink only, as in [[lists]], is the one-drink order:

```rust
    let order = [small, large_shot, medium_oat];
    check("an empty order: 0", order_total(&[]) == 0);
    check("just the small drink: 250", order_total(&order[..1]) == 250);
    check("all three: 250 + 410 + 340 = 1000", order_total(&order) == 1000);
```

```console
$ cargo run
   Compiling coffee v0.1.0 (/home/learner/lab/problem-solving/coffee)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/coffee`
ok     small, nothing extra: 250
ok     large, extra shot: 350 + 60 = 410
ok     medium, oat milk: 300 + 40 = 340
ok     large, shot and oat milk: 350 + 60 + 40 = 450
ok     an empty order: 0
ok     just the small drink: 250
ok     all three: 250 + 410 + 340 = 1000
```

The second function was easy because of the first: the template for a list said "do something for each item", and the something already existed and was already checked. That is the last lesson's tree, grown one function at a time.

````quiz
id: predict-price
question: |
  With the finished `price`, what does this print?

  ```rust
  fn main() {
      let medium_shot = Drink { size: Size::Medium, extra_shot: true, oat_milk: false };
      let small_oat = Drink { size: Size::Small, extra_shot: false, oat_milk: true };
      println!("{} {}", price(&medium_shot), price(&small_oat));
  }
  ```
options:
  - text: "`360 290`"
    correct: true
  - text: "`300 250`"
    why: "The extras are added after the size's price: 300 + 60 and 250 + 40."
  - text: "`400 290`"
    why: "An extra shot is 60, not 100: 300 + 60 is 360."
explain: "Medium is 300 and the shot adds 60; small is 250 and oat milk adds 40."
````

````quiz
id: predict-else-if
question: |
  With the `else if` version of `price`, what does this print?

  ```rust
  fn main() {
      let small_both = Drink { size: Size::Small, extra_shot: true, oat_milk: true };
      println!("{}", price(&small_both));
  }
  ```
options:
  - text: "`310`"
    correct: true
  - text: "`350`"
    why: "With `else if`, the oat milk is only looked at when there is no extra shot. This drink has a shot, so the oat milk is never added."
  - text: "`290`"
    why: "The first condition, `extra_shot`, is true, so its 60 is added; it is the second one that is skipped."
explain: "250 + 60, and the `else if` arm never runs. Only an example with both extras shows it."
````

````quiz
id: predict-order-slice
question: |
  What does this print?

  ```rust
  fn main() {
      let order = [
          Drink { size: Size::Small, extra_shot: false, oat_milk: false },
          Drink { size: Size::Large, extra_shot: true, oat_milk: false },
          Drink { size: Size::Medium, extra_shot: false, oat_milk: true },
      ];
      println!("{}", order_total(&order[1..]));
  }
  ```
options:
  - text: "`750`"
    correct: true
  - text: "`1000`"
    why: "`&order[1..]` starts at index 1, so it leaves out the first drink, the small one."
  - text: "`410`"
    why: "`1..` runs to the end of the array, so it has two drinks, not one."
explain: "The slice is the large with a shot, 410, and the medium with oat milk, 340: 750."
````

```quiz
id: template-for-enum
question: "A function's input is an enum, `enum Ticket { Adult, Child, Senior, Student }`. What does the template for its body start with?"
options:
  - text: "A `match` on the ticket, with one arm for each of the four variants"
    correct: true
  - text: "A `for` loop over the variants"
    why: "A `for` loop is the template for a list. The input here is one ticket, which is exactly one of four kinds."
  - text: "An `if` for the most common ticket, with `else` for the rest"
    why: "That hides three kinds behind one `else`, and a fifth kind added later would quietly fall into it. One arm per variant, and the compiler checks none is missing."
explain: "The shape of the input gives the template: an enum is one of several kinds, so the body has one arm for each."
```

```quiz
id: purpose-statement
question: "Which of these is a purpose statement for `fn late_fee(days_out: u32) -> u32`?"
options:
  - text: "The fine in pence for a book that was out for `days_out` days: 25 for each day over 21, and never more than 500."
    correct: true
  - text: "Subtracts 21 from days_out, multiplies by 25 and caps it with an if."
    why: "That says how, step by step. A purpose statement says what the function computes, so that a caller can use it without reading the body."
  - text: "Late fee function."
    why: "It repeats the name and says nothing about the input or what the number means."
explain: "Name the inputs, and say what the result means, in plain words."
```

```quiz
id: recipe-order
question: "In the design recipe, what comes straight before writing the body?"
options:
  - text: "The template: an outline of the body from the shape of the input"
    correct: true
  - text: "The tests"
    why: "Testing is the last step, after the body. The examples it runs are written in step 3."
  - text: "The examples"
    why: "Examples are step 3. Step 4, the template, comes between them and the body."
explain: "Data, signature and purpose, examples, template, body, testing."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their library packages in `~/lab/problem-solving`, if they are not there: `fitness` and `traffic_light`.

```task
id: fitness-points
title: Steps 3 to 6
goal: |
  `~/lab/problem-solving/fitness` is a fitness tracker. Steps 1 and 2 are done: the rule is in a comment, the data is the `Activity` enum, and the three functions have their signatures, purpose statements and stubs. Do steps 3 to 6 for each: work examples by hand (a 35-minute walk earns 3 points; what does a 25-minute run of 5 km earn?), write the template from the input's shape, fill it in, and check it. The checks call `points`, `week_points` and `active_days` with examples of their own.
hints:
  - "`points` takes one `Activity`, an enum, so its template is a `match` with four arms. `Activity::Run { minutes, km } => ...` names both numbers inside a run."
  - "In the arms, `minutes` is a reference to the number, and `minutes / 10` works on it directly."
  - "`week_points` and `active_days` take a list: a `for` loop with a running value. `active_days` can `match` each activity with an arm for `Activity::Rest => {}` and `_ => days += 1`."
folder: /home/learner/lab/problem-solving/fitness
setup: |
  @include shared/recipe.sh
checks:
  - name: points follows the tracker's rule for each kind of activity
    run: |
      sy-test /home/learner/lab/problem-solving/fitness <<'RS'
      use fitness::{points, Activity};
      #[test]
      fn walk() { assert_eq!(points(&Activity::Walk { minutes: 35 }), 3); assert_eq!(points(&Activity::Walk { minutes: 9 }), 0); }
      #[test]
      fn run() { assert_eq!(points(&Activity::Run { minutes: 25, km: 5 }), 12); assert_eq!(points(&Activity::Run { minutes: 5, km: 1 }), 2); }
      #[test]
      fn swim_and_rest() { assert_eq!(points(&Activity::Swim { lengths: 10 }), 2); assert_eq!(points(&Activity::Swim { lengths: 3 }), 0); assert_eq!(points(&Activity::Rest), 0); }
      RS
    expect: ok
  - name: week_points adds up a week, and an empty week is 0
    run: |
      sy-test /home/learner/lab/problem-solving/fitness <<'RS'
      use fitness::{week_points, Activity};
      #[test]
      fn week() { let week = [Activity::Walk { minutes: 30 }, Activity::Rest, Activity::Run { minutes: 20, km: 4 }, Activity::Swim { lengths: 8 }]; assert_eq!(week_points(&week), 15); assert_eq!(week_points(&[]), 0); }
      RS
    expect: ok
  - name: active_days counts the days that were not rest days
    run: |
      sy-test /home/learner/lab/problem-solving/fitness <<'RS'
      use fitness::{active_days, Activity};
      #[test]
      fn active() { let week = [Activity::Walk { minutes: 30 }, Activity::Rest, Activity::Run { minutes: 20, km: 4 }, Activity::Rest, Activity::Swim { lengths: 8 }]; assert_eq!(active_days(&week), 3); assert_eq!(active_days(&[Activity::Rest, Activity::Rest]), 0); assert_eq!(active_days(&[]), 0); }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/problem-solving/fitness
  cat > src/lib.rs <<'RS'
  // A fitness tracker gives points for each day's activity:
  //   a walk: 1 point for every 10 whole minutes;
  //   a run: 1 point for every 10 whole minutes, and 2 more for each kilometre;
  //   a swim: 1 point for every 4 whole lengths of the pool;
  //   a rest day: no points.

  // Step 1, the data: one day's activity.
  #[derive(Debug)]
  pub enum Activity {
      Walk { minutes: u32 },
      Run { minutes: u32, km: u32 },
      Swim { lengths: u32 },
      Rest,
  }

  // The points one day's activity earns, by the tracker's rule above.
  pub fn points(activity: &Activity) -> u32 {
      match activity {
          Activity::Walk { minutes } => minutes / 10,
          Activity::Run { minutes, km } => minutes / 10 + 2 * km,
          Activity::Swim { lengths } => lengths / 4,
          Activity::Rest => 0,
      }
  }

  // The points a week of activities earns: each day's points added up. An empty
  // week earns 0.
  pub fn week_points(week: &[Activity]) -> u32 {
      let mut total = 0;
      for activity in week {
          total += points(activity);
      }
      total
  }

  // How many days of `week` were active: every day that was not a rest day.
  pub fn active_days(week: &[Activity]) -> u32 {
      let mut days = 0;
      for activity in week {
          match activity {
              Activity::Rest => {}
              _ => days += 1,
          }
      }
      days
  }
  RS
  cargo build
```

```task
id: traffic-light
title: The whole recipe
goal: |
  `~/lab/problem-solving/traffic_light` has only the problem, in a comment. Follow all six steps. Step 1: a `pub enum Light` with the variants `Red`, `RedAmber`, `Green` and `Amber`, with `#[derive(Debug, PartialEq)]` above it so that the checks can compare two lights and print them. Then, each with a purpose statement and examples:

  - `pub fn next(light: Light) -> Light`, the light that comes after `light`;
  - `pub fn can_go(light: Light) -> bool`, `true` only on green;
  - `pub fn after(light: Light, changes: u32) -> Light`, the light after that many changes, starting from `light`.

  Work an example of `after` by hand first: from amber, 5 changes later, which light is showing?
hints:
  - "`next` and `can_go` take one `Light`, an enum: their template is a `match` with one arm per variant (`_ =>` is fine for the three that cannot go)."
  - "`after` repeats `next` a number of times: `let mut light = light;`, then `for _ in 0..changes { light = next(light); }`, then `light`."
  - "Amber, then red, red and amber, green, amber, red: 5 changes from amber is red."
folder: /home/learner/lab/problem-solving/traffic_light
setup: |
  @include shared/recipe.sh
checks:
  - name: next goes red, red and amber, green, amber, red
    run: |
      sy-test /home/learner/lab/problem-solving/traffic_light <<'RS'
      use traffic_light::{next, Light};
      #[test]
      fn order() { assert_eq!(next(Light::Red), Light::RedAmber); assert_eq!(next(Light::RedAmber), Light::Green); assert_eq!(next(Light::Green), Light::Amber); assert_eq!(next(Light::Amber), Light::Red); }
      RS
    expect: ok
  - name: can_go is true only on green
    run: |
      sy-test /home/learner/lab/problem-solving/traffic_light <<'RS'
      use traffic_light::{can_go, Light};
      #[test]
      fn go() { assert!(can_go(Light::Green)); assert!(!can_go(Light::Red)); assert!(!can_go(Light::RedAmber)); assert!(!can_go(Light::Amber)); }
      RS
    expect: ok
  - name: after counts changes round the cycle, including none at all
    run: |
      sy-test /home/learner/lab/problem-solving/traffic_light <<'RS'
      use traffic_light::{after, Light};
      #[test]
      fn changes() { assert_eq!(after(Light::Red, 0), Light::Red); assert_eq!(after(Light::Red, 2), Light::Green); assert_eq!(after(Light::Green, 4), Light::Green); assert_eq!(after(Light::Amber, 5), Light::Red); assert_eq!(after(Light::Red, 1_000_001), Light::RedAmber); }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/problem-solving/traffic_light
  cat > src/lib.rs <<'RS'
  // A traffic light in the UK shows red, then red and amber together, then
  // green, then amber, and then red again, round and round.

  // Step 1, the data: the four things a light can show.
  #[derive(Debug, PartialEq)]
  pub enum Light {
      Red,
      RedAmber,
      Green,
      Amber,
  }

  // The light that comes after `light`.
  pub fn next(light: Light) -> Light {
      match light {
          Light::Red => Light::RedAmber,
          Light::RedAmber => Light::Green,
          Light::Green => Light::Amber,
          Light::Amber => Light::Red,
      }
  }

  // Whether traffic may go when the light shows `light`: only on green.
  pub fn can_go(light: Light) -> bool {
      match light {
          Light::Green => true,
          _ => false,
      }
  }

  // The light showing `changes` changes after `light`.
  pub fn after(light: Light, changes: u32) -> Light {
      let mut light = light;
      for _ in 0..changes {
          light = next(light);
      }
      light
  }
  RS
  cargo build
```

````mistakes
- **Starting at step 5.** Writing the body first, then examples that fit whatever it does, skips every check the recipe has. When you are unsure what to write, go back a step.
- **A purpose statement that says how.** "Adds 60 if there is a shot" repeats the code and goes stale when it changes. Say what the result means, for whom.
- **A template with a variant left out.** The compiler refuses a `match` that misses one, and its help writes the missing arm for you, with a `todo!()` in it:

  ```console
  $ cargo run
     Compiling coffee v0.1.0 (/home/learner/lab/problem-solving/coffee)
  error[E0004]: non-exhaustive patterns: `Size::Large` not covered
    --> src/main.rs:17:27
     |
  17 |     let mut pence = match drink.size {
     |                           ^^^^^^^^^^ pattern `Size::Large` not covered
     |
  note: `Size` defined here
    --> src/main.rs:2:6
     |
   2 | enum Size {
     |      ^^^^
  ...
   5 |     Large,
     |     ----- not covered
     = note: the matched value is of type `Size`
  help: ensure that all possible cases are being handled by adding a match arm with a wildcard pattern or an explicit pattern as shown
     |
  19 ~         Size::Medium => 300,
  20 ~         Size::Large => todo!(),
     |

  For more information about this error, try `rustc --explain E0004`.
  error: could not compile `coffee` (bin "coffee") due to 1 previous error
  ```

  This is the template's job done by the compiler. With an `if` and `else` instead of a `match`, nobody would have noticed.
- **Using an example's value after it moved into a list.** The drinks moved into `order`, so `small` cannot be lent to `price` afterwards:

  ```console
  $ cargo run
     Compiling coffee v0.1.0 (/home/learner/lab/problem-solving/coffee)
  error[E0382]: borrow of moved value: `small`
    --> src/main.rs:63:37
     |
  51 |     let small = Drink { size: Size::Small, extra_shot: false, oat_milk: false };
     |         ----- move occurs because `small` has type `Drink`, which does not implement the `Copy` trait
  ...
  59 |     let order = [small, large_shot, medium_oat];
     |                  ----- value moved here
  ...
  63 |     check("small again: 250", price(&small) == 250);
     |                                     ^^^^^^ value borrowed here after move
     |
  note: if `Drink` implemented `Clone`, you could clone the value
    --> src/main.rs:8:1
     |
   8 | struct Drink {
     | ^^^^^^^^^^^^ consider implementing `Clone` for this type
  ...
  59 |     let order = [small, large_shot, medium_oat];
     |                  ----- you could clone this value

  For more information about this error, try `rustc --explain E0382`.
  error: could not compile `coffee` (bin "coffee") due to 1 previous error
  ```

  Put the checks that lend a value before the line that moves it, as [[memory-and-ownership]] showed, or check `order[0]` instead.
- **Two extras written as a choice.** `if ... else if ...` runs at most one arm. Two things that can both be true are two separate `if`s.
- **Forgetting the derive the checks need.** Comparing two lights with `==`, or printing one with `{:?}`, needs `#[derive(Debug, PartialEq)]` above the enum, as in [[structs]].
````

## Words from this lesson

- **design recipe**: six steps in order for designing every function: data, signature and purpose, examples, template, body, testing.
- **data definition**: a type that says what a problem's information looks like, with a comment for what the type cannot say.
- **purpose statement**: a comment of one or two sentences saying what a function computes, naming its inputs, without saying how.
- **natural language**: plain human language, such as English, as opposed to a programming language.
- **template**: the outline of a function's body that comes from the shape of its input: fields for a struct, arms for an enum, a loop for a list.
- **header**: another name for a function's signature with a stub body, the result of step 2.
