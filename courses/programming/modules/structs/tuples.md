---
id: tuples
title: Tuples
summary: "Some values only make sense together: a name with a count and a price, an hour with its minute, the coldest and warmest reading of a week. A tuple keeps a few values of any types together as one value, in a fixed order, without naming them."
minutes: 35
objectives:
  - Make a tuple, write its type, and read its elements with `.0`, `.1` and `.2`
  - Take a tuple apart into named variables by destructuring it
  - Return two or three values from a function as one tuple
  - Say when a tuple is clear enough and when its values need names
sources:
  - title: The Rust Programming Language, The Tuple Type
    url: https://doc.rust-lang.org/book/ch03-02-data-types.html#the-tuple-type
  - title: The Rust standard library, Primitive Type tuple
    url: https://doc.rust-lang.org/std/primitive.tuple.html
  - title: The Rust standard library, Primitive Type unit
    url: https://doc.rust-lang.org/std/primitive.unit.html
resources:
  - title: Rust by Example, Tuples
    url: https://doc.rust-lang.org/rust-by-example/primitives/tuples.html
    kind: guide
    note: Short runnable examples of tuples, including tuples inside tuples, that you can edit in the browser.
  - title: Error code E0609
    url: https://doc.rust-lang.org/error_codes/E0609.html
    kind: reference
    note: "The long explanation of \"no field on type\", the error for asking a tuple for an element it does not have."
---

## Values that belong together

A shop's till scans a bag of apples. To print the line on your receipt it needs three things at once: the
name, `apples`, how many there are, `6`, and the price of one, `45` cents. Three separate variables would
work, but nothing would say that they belong together, and a function could not hand all three back,
because a function returns one value, as you saw in [[functions]].

You have already kept many values of the same type together, in an array or a vector, in [[lists]]. This
module is about the other way of grouping: a few values, often of different types, that together describe
one thing. This lesson starts with the simplest kind, the tuple.

## The idea: a few values in one package

A **tuple** is a fixed number of values, written between round brackets and separated by commas, that
together make one value. Each value in it is an **element**, and each element has its own type, so one
tuple can hold a piece of text and two whole numbers. The elements are numbered from 0, as the items of a
list are:

```text
   item  =  ( "apples" ,  6 ,  45 )
               .0         .1   .2

   type:    (  &str    , i32, i32 )
```

Two things never change about a tuple once it is made: how many elements it has, and the type of each.
That is the difference from a vector, which can grow, but whose items all have one type.

## Tuples in Rust

Make a project for this lesson's examples. `mkdir -p` makes the folder, and says nothing if it is already
there:

```console runnable
$ mkdir -p ~/lab/structs
$ cd ~/lab/structs
$ cargo new tuples
    Creating binary (application) `tuples` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd tuples
```

Open `src/main.rs` in the editor, replace what is in it with this program, and save:

```rust
fn main() {
    let item = ("apples", 6, 45);

    println!("{:?}", item);
    println!("name: {}", item.0);
    println!("count: {}", item.1);
    println!("price in cents: {}", item.2);
    println!("cost in cents: {}", item.1 * item.2);
}
```

```console runnable
$ cargo run
   Compiling tuples v0.1.0 (/home/learner/lab/structs/tuples)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/tuples`
("apples", 6, 45)
name: apples
count: 6
price in cents: 45
cost in cents: 270
```

- `("apples", 6, 45)` makes a tuple of three elements, and `let item =` gives the whole tuple one name.
- `{:?}` prints the tuple the way Rust writes it, brackets, quotes and all. It is the debugging format from
  [[values-and-types]]; a plain `{}` does not work for a tuple, as the end of this lesson shows.
- `item.0` is the first element, `"apples"`. The dot and a number after a tuple's name reach one element.
- `item.1 * item.2` multiplies the count by the price. Each element is an ordinary value of its type, and
  you use it like any other number or text.

The price is in cents, a whole number, rather than `0.45` euros. Money is usually counted that way in
programs, because decimals are not exact, as you saw in [[how-computers-store-data]].

### Writing the type, and taking a tuple apart

A tuple's type is the types of its elements, in the same round brackets: `(&str, u32, u32)` is "a piece of
text, then two whole numbers". Rust works it out by itself, and picks `i32` for whole numbers unless told
otherwise, as in [[values-and-types]]. You can also write the type after the name, as with any variable.
Replace the program with this one and run it:

```rust
fn main() {
    let item: (&str, u32, u32) = ("bread", 2, 220);

    let (name, count, price) = item;
    println!("{count} x {name} at {price} cents = {} cents", count * price);

    let (_, _, price_only) = item;
    println!("one costs {price_only} cents");
}
```

```console runnable
$ cargo run
   Compiling tuples v0.1.0 (/home/learner/lab/structs/tuples)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/tuples`
2 x bread at 220 cents = 440 cents
one costs 220 cents
```

`let (name, count, price) = item;` makes three new variables at once: the first element goes into `name`,
the second into `count` and the third into `price`. Taking a value apart into named pieces like this is
called **destructuring**, and the left side, `(name, count, price)`, is a **pattern**: a shape that says how
the value is taken apart. The names are matched by position, not by meaning: Rust would just as happily put
the name into a variable called `price`, so the order on the left must be the order of the elements.

An underscore, `_`, in a pattern means "there is an element here, and I do not need it". The second `let`
keeps only the price. You must still write one place for every element, so `(_, _, price_only)` has three.

### Changing an element

A tuple made with `let mut` can have its elements changed one at a time, like any variable from
[[variables-and-state]]. Here a robot on a grid starts at `(0, 0)`, moves 3 squares right and 2 down:

```rust
fn main() {
    let mut position = (0, 0);
    println!("start: {:?}", position);

    position.0 += 3;
    position.1 -= 2;
    println!("after moving: {:?}", position);
}
```

```console runnable
$ cargo run
   Compiling tuples v0.1.0 (/home/learner/lab/structs/tuples)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/tuples`
start: (0, 0)
after moving: (3, -2)
```

`mut` goes on the whole tuple, not on one element. What you cannot change is the shape: an element keeps
its type, and you cannot add a third element to a tuple of two.

## Two answers from one function

A function returns one value, but that value can be a tuple. This function looks through a week of noon
temperatures and gives back both the coldest and the warmest:

```rust
fn coldest_and_warmest(week: [i32; 7]) -> (i32, i32) {
    let mut coldest = week[0];
    let mut warmest = week[0];
    for reading in week {
        if reading < coldest {
            coldest = reading;
        }
        if reading > warmest {
            warmest = reading;
        }
    }
    (coldest, warmest)
}

fn main() {
    let noon = [4, 7, -2, 5, 11, 9, 3];
    let (low, high) = coldest_and_warmest(noon);
    println!("coldest: {low}, warmest: {high}");
}
```

```console runnable
$ cargo run
   Compiling tuples v0.1.0 (/home/learner/lab/structs/tuples)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/tuples`
coldest: -2, warmest: 11
```

- `-> (i32, i32)` says the function returns a tuple of two whole numbers.
- Both `coldest` and `warmest` start at the first reading, `week[0]`, not at 0. If they started at 0, a
  week that never went below freezing would still report 0 as its coldest day.
- The loop is the "keep the best so far" loop from [[lists]], twice in one pass.
- `(coldest, warmest)`, the last line with no semicolon, is the value the function returns: one tuple
  made from the two results.
- In `main`, `let (low, high) = ...` takes the answer apart straight away. The caller chooses its own names.

## A list of tuples

Tuples fit in arrays and vectors like any other value, and a `for` loop can destructure each one as it
takes it. Here is the whole receipt:

```rust
fn main() {
    let basket = [("apples", 6, 45), ("bread", 1, 220), ("milk", 2, 95)];
    let mut total = 0;

    for (name, count, price) in basket {
        let cost = count * price;
        println!("{name:<7} {count} x {price:>3} = {cost:>3}");
        total += cost;
    }
    println!("total: {total} cents");
}
```

```console runnable
$ cargo run
   Compiling tuples v0.1.0 (/home/learner/lab/structs/tuples)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/tuples`
apples  6 x  45 = 270
bread   1 x 220 = 220
milk    2 x  95 = 190
total: 680 cents
```

`for (name, count, price) in basket` takes one tuple per turn and splits it into three names. Every tuple
in the array must have the same type, `(&str, i32, i32)` here, because an array's items all share one type.
`{name:<7}` and `{price:>3}` are the widths and alignment from [[values-and-types]], which line up the
columns.

## Comparing tuples

Two tuples of the same type can be compared with `==`, `<` and the other comparisons from
[[expressions-and-operators]]. Rust compares them element by element, from the left, and the first pair that
differs decides, the way a dictionary puts "cat" before "cot" by their first different letter. That makes a
tuple a good fit for a time of day as `(hour, minute)`:

```rust
fn main() {
    let bus = (9, 45);
    let train = (10, 5);

    println!("{}", bus < train);
    println!("{}", bus == (9, 45));
    println!("{}", (10, 5) < (9, 59));
}
```

```console runnable
$ cargo run
   Compiling tuples v0.1.0 (/home/learner/lab/structs/tuples)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/tuples`
true
true
false
```

- `(9, 45) < (10, 5)`: the hours differ, 9 is less than 10, and the minutes are never looked at.
- `(9, 45) == (9, 45)`: equal only when every element is equal.
- `(10, 5) < (9, 59)` is `false`, although 5 is less than 59: the hours decide first.

## The empty tuple

A tuple can have no elements at all: `()`. It is called the **unit** value, and it means "nothing to give
back". A function with no `->` in its first line returns it:

```rust
fn greet() {
    println!("hello");
}

fn main() {
    let nothing = greet();
    println!("{:?}", nothing);
}
```

```console runnable
$ cargo run
   Compiling tuples v0.1.0 (/home/learner/lab/structs/tuples)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/tuples`
hello
()
```

You will rarely store `()` in a variable. You meet it in error messages instead, as "expected `()`", when a
block that should give a value gives nothing, often because of a semicolon after its last line.

## When a tuple is the wrong choice

A tuple's elements have numbers, not names, so the reader has to remember what each number means. With two
or three elements used right away, as in `let (low, high) = ...`, that is easy. With more, or kept for long,
it goes wrong quietly. This program means to print a book's year, but the year is element 2, not 3:

```rust
fn main() {
    let book = ("The Hobbit", "J. R. R. Tolkien", 1937, 3);
    println!("{} was written in {}", book.0, book.3);
}
```

```console runnable
$ cargo run
   Compiling tuples v0.1.0 (/home/learner/lab/structs/tuples)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/tuples`
The Hobbit was written in 3
```

It builds and runs, and prints nonsense: element 3 is how many copies the library has. Nothing in
`book.3` says "copies". When values need names, give them names: that is a struct, and the next lesson
is about it.

## When it goes wrong

Asking a tuple for an element with square brackets, as you would a list, is a common slip:

```rust
fn main() {
    let item = ("apples", 6, 45);
    println!("{}", item[0]);
}
```

```console runnable
$ cargo run
   Compiling tuples v0.1.0 (/home/learner/lab/structs/tuples)
error[E0608]: cannot index into a value of type `(&str, {integer}, {integer})`
 --> src/main.rs:3:24
  |
3 |     println!("{}", item[0]);
  |                        ^^^ help: to access tuple element `0`, use: `.0`
  |
  = help: tuples are indexed with a dot and a literal index: `tuple.0`, `tuple.1`, etc.

For more information about this error, try `rustc --explain E0608`.
error: could not compile `tuples` (bin "tuples") due to 1 previous error
```

Read it from the top. **Indexing** is reaching an item by its number in square brackets, and Rust says a
tuple cannot be indexed. The type it shows, `(&str, {integer}, {integer})`, is the tuple's: rustc writes
`{integer}` for a whole number whose exact type it has not settled on yet. The `help:` lines give the fix:
a dot and the number, `item.0`. The number must be written in the program, `item.0`, not worked out while it
runs, which is why a tuple cannot be walked through with a loop the way a list can.

```mistakes Common mistakes
- **Square brackets instead of a dot.** ``error[E0608]: cannot index into a value of type `(&str, {integer}, {integer})` ``: write `item.0`, not `item[0]`.
- **Counting from 1.** The third element is `.2`. Asking for one past the end, `item.3` on a tuple of three, gives ``error[E0609]: no field `3` on type `(&str, {integer}, {integer})` ``, with the note ``available fields are: `0`, `1`, `2` ``.
- **Printing a tuple with `{}`.** ``error[E0277]: `(&str, {integer}, {integer})` doesn't implement `std::fmt::Display` ``: `{}` is for values with one obvious way to show them to people. Use `{:?}`, as the error's note says, or print the elements one by one.
- **A pattern with the wrong number of names.** `let (name, count) = item;` on a tuple of three gives ``error[E0308]: mismatched types``, "expected a tuple with 3 elements, found one with 2 elements". Write one name, or `_`, for every element.
- **Names in the wrong order.** `let (count, name, price) = item;` builds whenever the types allow it, and puts each value in the wrong variable. Rust matches by position, so check the order against where the tuple was made.
```

## Check yourself

Trace each program by hand before you pick an answer: write down every variable and its value, line by line.

````quiz
id: tuple-destructure
question: |
  What does this program print?

  ```rust
  fn main() {
      let reading = ("Tuesday", 14, 3);
      let (day, high, low) = reading;
      println!("{day}: {}", high - low);
  }
  ```
options:
  - text: "`Tuesday: 11`"
    correct: true
  - text: "`Tuesday: -11`"
    why: "`high` gets the second element, 14, and `low` the third, 3, so `high - low` is 14 - 3."
  - text: "`(\"Tuesday\", 14, 3): 11`"
    why: "`{day}` prints only the variable `day`, which holds the first element."
explain: "The pattern `(day, high, low)` takes the elements in order: `day` is `\"Tuesday\"`, `high` is 14 and `low` is 3."
````

````quiz
id: tuple-change
question: |
  What does this program print?

  ```rust
  fn main() {
      let mut score = (0, 0);
      score.0 += 2;
      score.1 += 1;
      score.0 += 1;
      println!("{:?}", score);
  }
  ```
options:
  - text: "`(3, 1)`"
    correct: true
  - text: "`(2, 1)`"
    why: "The last change adds 1 more to element 0, after the 2."
  - text: "`(1, 3)`"
    why: "`.0` is the first element and `.1` the second. Both changes of `.0` go to the left number."
  - text: It does not build, because a tuple cannot be changed
    why: "A tuple made with `let mut` can have its elements changed, as long as each keeps its type."
explain: "Element 0 goes 0, 2, 3 and element 1 goes 0, 1, and `{:?}` prints the tuple with its brackets."
````

````quiz
id: tuple-return
question: |
  What does this program print?

  ```rust
  fn split_bill(total: u32, people: u32) -> (u32, u32) {
      (total / people, total % people)
  }

  fn main() {
      let (each, left_over) = split_bill(50, 3);
      println!("{each} each, {left_over} left over");
  }
  ```
options:
  - text: "`16 each, 2 left over`"
    correct: true
  - text: "`16.666666666666668 each, 0 left over`"
    why: "Both numbers are `u32`, whole numbers, so `/` is whole-number division and drops what is left."
  - text: "`2 each, 16 left over`"
    why: "The function puts `total / people` first, and the first element goes into `each`."
explain: "50 / 3 is 16 in whole numbers, and 50 % 3, the remainder, is 2: three people pay 16 each and 2 is left."
````

````quiz
id: tuple-compare
question: |
  What does this program print?

  ```rust
  fn main() {
      let lunch = (12, 0);
      let meeting = (11, 59);
      println!("{}", lunch > meeting);
  }
  ```
options:
  - text: "`true`"
    correct: true
  - text: "`false`"
    why: "0 is less than 59, but the minutes are only compared when the hours are equal. 12 is more than 11."
  - text: It does not build, because tuples cannot be compared
    why: "Two tuples of the same type compare element by element with `<`, `>`, `==` and the rest."
explain: "The first elements differ, 12 and 11, so they decide: 12:00 is later than 11:59."
````

```quiz
id: tuple-or-vector
question: You want to keep a shopping list that grows as you think of things to buy. Which fits it better?
options:
  - text: A vector of items, because a vector can grow and a tuple cannot
    correct: true
  - text: A tuple, because a tuple can hold values of different types
    why: "A tuple's length is fixed when it is made. Each item could be a tuple, but the list itself should be a vector."
  - text: Either; they are the same thing
    why: "A vector holds any number of values of one type; a tuple holds a fixed number of values, each of its own type."
explain: "A tuple is a fixed group of a few values, like one line of the list. Many lines that come and go belong in a vector, from [[lists]]."
```

```quiz
id: tuple-pattern-count
question: "`let (name, count) = (\"apples\", 6, 45);` What happens?"
options:
  - text: It does not build, because the pattern has 2 names and the tuple has 3 elements
    correct: true
  - text: "`name` is `\"apples\"`, `count` is 6, and 45 is left out"
    why: "Rust does not drop elements silently. To skip one, write `_` in its place: `let (name, count, _) = ...`."
  - text: "`count` gets both 6 and 45"
    why: "One name holds one element."
explain: "rustc says E0308, mismatched types: \"expected a tuple with 3 elements, found one with 2 elements\"."
```

## Practice

The **Prepare the sandbox for this task** button makes each task's project in `~/lab/structs`, if it is
not there already, so pressing it again never throws away your work. **Open in the editor** opens the
project in VS Code. Run your program with `cargo run` in the project's folder as often as you like before
you check it.

```task
id: fix-departures
title: Fix the departure board
goal: |
  `~/lab/structs/departures` prints a station's departure board from a list of `(destination, hour, minute)` tuples, but its lines come out scrambled, starting with `Leeds:09 5`. Fix the program so that it prints these three lines, with no warnings:

  ```text
  9:05 Leeds
  9:40 York
  10:15 Hull
  ```

  `{minute:02}` prints a number at least two characters wide and fills the gap with zeros, so 5 prints as `05`.
hints:
  - "Look at the comment in the program: which element comes first in each tuple?"
  - "A pattern takes elements by position. The first name in `for (hour, minute, destination)` gets the destination."
  - "Make the pattern's order match the tuples: `for (destination, hour, minute) in departures`."
folder: /home/learner/lab/structs/departures
setup: |
  @include shared/tuples.sh
checks:
  - name: The board prints the three departures in order
    run: sy-run /home/learner/lab/structs/departures
    expect: |-
      9:05 Leeds
      9:40 York
      10:15 Hull
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/structs/departures
    expect: no warnings
solution: |
  cd /home/learner/lab/structs/departures
  cat > src/main.rs <<'RS'
  fn main() {
      // each departure is (destination, hour, minute)
      let departures = [("Leeds", 9, 5), ("York", 9, 40), ("Hull", 10, 15)];

      for (destination, hour, minute) in departures {
          println!("{hour}:{minute:02} {destination}");
      }
  }
  RS
  cargo run
```

```task
id: week-of-steps
title: A week of steps in one tuple
goal: |
  `~/lab/structs/steps` has a function `week_summary` that should take a week of daily step counts and return three numbers in one tuple: the fewest steps on any day, the most steps on any day, and the total for the week. Its body is `todo!()`, a placeholder: the program builds, and if that line runs, it stops with the message `not yet implemented`.

  Write the body, so that the program prints `fewest: 3100`, `most: 12000` and `total: 49950` on three lines, with no warnings. The checks also call `week_summary` with other weeks, such as one where every day is the same, or one with a day of 0 steps.
hints:
  - "Start `fewest` and `most` at the first day, `week[0]`, and `total` at 0, each with `let mut`."
  - "Loop with `for day in week`, and in each turn update all three: a smaller day is the new `fewest`, a bigger one the new `most`, and every day is added to `total`."
  - "The last line of the function, with no semicolon, is the tuple: `(fewest, most, total)`."
folder: /home/learner/lab/structs/steps
setup: |
  @include shared/tuples.sh
checks:
  - name: The program prints the fewest, the most and the total
    run: sy-run /home/learner/lab/structs/steps
    expect: |-
      fewest: 3100
      most: 12000
      total: 49950
  - name: week_summary is right for other weeks
    run: |
      sy-test /home/learner/lab/structs/steps <<'RS'
      include!("../src/main.rs");
      #[test]
      fn growing_week() { assert_eq!(week_summary([1, 2, 3, 4, 5, 6, 7]), (1, 7, 28)); }
      #[test]
      fn shrinking_week() { assert_eq!(week_summary([70, 60, 50, 40, 30, 20, 10]), (10, 70, 280)); }
      #[test]
      fn every_day_the_same() { assert_eq!(week_summary([500, 500, 500, 500, 500, 500, 500]), (500, 500, 3500)); }
      #[test]
      fn a_day_in_bed() { assert_eq!(week_summary([9000, 0, 8000, 0, 7000, 6000, 5000]), (0, 9000, 35000)); }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/structs/steps
    expect: no warnings
solution: |
  cd /home/learner/lab/structs/steps
  cat > src/main.rs <<'RS'
  // the fewest steps, the most steps and the total steps of one week
  fn week_summary(week: [u32; 7]) -> (u32, u32, u32) {
      let mut fewest = week[0];
      let mut most = week[0];
      let mut total = 0;
      for day in week {
          if day < fewest {
              fewest = day;
          }
          if day > most {
              most = day;
          }
          total += day;
      }
      (fewest, most, total)
  }

  fn main() {
      let week = [4200, 8100, 6500, 12000, 3100, 9050, 7000];
      let (fewest, most, total) = week_summary(week);

      println!("fewest: {fewest}");
      println!("most: {most}");
      println!("total: {total}");
  }
  RS
  cargo run
```

## Words from this lesson

- **tuple**: a fixed number of values, each of its own type, grouped in round brackets into one value.
- **element**: one of the values inside a tuple, reached by its position with `.0`, `.1`, `.2`.
- **destructuring**: taking a value apart into named variables, as in `let (name, count, price) = item;`.
- **pattern**: the shape on the left of such a `let`, such as `(name, count, price)`, that says how to take the value apart.
- **`_` in a pattern**: a place for an element you do not need.
- **unit**: the empty tuple, `()`, the value a function gives back when it has nothing to return.
- **indexing**: reaching an item by its number in square brackets, as in `list[0]`; tuples use a dot instead.
- **`todo!()`**: a placeholder for code not written yet; the program builds, and stops with `not yet implemented` if it runs.
