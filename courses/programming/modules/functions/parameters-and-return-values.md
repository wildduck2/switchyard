---
id: parameters-and-return-values
title: Parameters and return values
summary: Hand values to a function through its parameters and get a value back as its return value, so one function can work on any input. Learn what a call copies, how a function returns early, and the one semicolon that turns a result into nothing.
minutes: 40
objectives:
  - Define a function with typed parameters and call it with matching arguments
  - Give a function a return type and return a value from its last expression or with `return`
  - Explain why changing a parameter does not change the caller's variable
  - Read the errors for a missing return value, a wrong number of arguments and an argument of the wrong type
sources:
  - title: The Rust Programming Language, Functions
    url: https://doc.rust-lang.org/book/ch03-03-how-functions-work.html
  - title: Rust by Example, Functions
    url: https://doc.rust-lang.org/rust-by-example/fn.html
  - title: The Rust Reference, Return expressions
    url: https://doc.rust-lang.org/reference/expressions/return-expr.html
  - title: The standard library, the unit type
    url: https://doc.rust-lang.org/std/primitive.unit.html
  - title: The rustc error index, E0308
    url: https://doc.rust-lang.org/error_codes/E0308.html
  - title: The rustc error index, E0061
    url: https://doc.rust-lang.org/error_codes/E0061.html
resources:
  - title: The Rust Reference, Functions
    url: https://doc.rust-lang.org/reference/items/functions.html
    kind: reference
    note: The exact rules for parameters, return types and function bodies, for when you want the whole picture.
  - title: Exercism, Lucian's Luscious Lasagna
    url: https://exercism.org/tracks/rust/exercises/lucians-luscious-lasagna
    kind: lab
    note: A first exercise made of small functions that take numbers and return numbers, with free feedback.
---

## One function, many inputs

The function `print_rule` from the last lesson does the same thing every time. Most useful jobs depend on something:
a thermometer app converts whatever the temperature is, and a flooring shop works out the area of whatever room you
measured. A function that converts only 21 degrees, or measures only a 3 by 4 metre room, is not much use. This lesson
lets a function take values in and hand a result back, so one definition works for every input.

## The idea: inputs in, one result out

Think of a function as a small machine. You put values in at the top, it works on them, and one value comes out at the
bottom:

```text
          3        4                 the values the call hands in: arguments
          |        |
          v        v
   +---------------------------+
   | floor_area(width, length) |    width is 3 and length is 4 inside, for this call
   |    width * length         |
   +---------------------------+
                |
                v
               12                    the value the call hands back: the return value
```

- A **parameter** is a named input in the definition, such as `width`. Inside the body it works like a variable.
- An **argument** is the value a call hands in for a parameter, such as `3`, the way `println!` takes arguments to
  fill its `{}`. Each call can hand in different ones.
- The **return value** is the value the function hands back to the call. The call is replaced by it, so you can put
  it in a variable, print it or do arithmetic with it.

## Parameters

Make this lesson's project:

```console runnable
$ cd /home/learner/lab/functions
$ cargo new floors
    Creating binary (application) `floors` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd floors
```

Put this in `src/main.rs`. `print_reading` has one parameter, a temperature in degrees Celsius:

```rust
fn main() {
    print_reading(18.5);
    print_reading(21.0);
}

fn print_reading(celsius: f64) {
    println!("The room is at {:.1} degrees", celsius);
}
```

```console runnable
$ cargo run
   Compiling floors v0.1.0 (/home/learner/lab/functions/floors)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/floors`
The room is at 18.5 degrees
The room is at 21.0 degrees
```

- `celsius: f64` between the parentheses declares the parameter: its name, a colon, and its type. The type is not
  optional. Rust needs to know what kind of value every parameter holds, so that it can check every call.
- `print_reading(18.5)` is a call with the argument `18.5`. While that call runs, `celsius` is `18.5`. The second call
  hands in `21.0`, and during it `celsius` is `21.0`. `{:.1}` prints one decimal place, as in [[values-and-types]].

## Two parameters, and a value back

A function can take several parameters, separated by commas. To hand a value back, the definition says what type it
returns, after an arrow `->`. Replace `src/main.rs`:

```rust
fn main() {
    let kitchen = floor_area(3, 4);
    let hall = floor_area(1, 6);
    println!("Kitchen: {} square metres", kitchen);
    println!("Hall: {} square metres", hall);
    println!("Both: {} square metres", kitchen + hall);
}

fn floor_area(width: u32, length: u32) -> u32 {
    width * length
}
```

```console runnable
$ cargo run
   Compiling floors v0.1.0 (/home/learner/lab/functions/floors)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/floors`
Kitchen: 12 square metres
Hall: 6 square metres
Both: 18 square metres
```

- `fn floor_area(width: u32, length: u32) -> u32` is the function's **signature**: its name, its parameters with their
  types, and `-> u32`, the **return type**, the type of the value it hands back. The signature is everything a caller
  needs to know to use the function.
- The body is one line, `width * length`, with no semicolon. It is the last expression in the body, so its value is
  the function's return value. This is the rule from [[expressions-and-operators]] that a block's value is its final
  expression, and a function's body is a block.
- `floor_area(3, 4)` is replaced by the value it returns, 12, so `let kitchen = floor_area(3, 4);` puts 12 in
  `kitchen`.
- Arguments go to parameters by position: the first argument to the first parameter, the second to the second. In
  `floor_area(1, 6)`, `width` is 1 and `length` is 6. The names of any variables you pass do not matter, only their
  order.

A call can go anywhere a value can: `floor_area(3, 4) + floor_area(1, 6)` is 18, and so is
`println!("{}", floor_area(3, 4) + floor_area(1, 6));`. Here is a converter whose return value is a decimal:

```rust
fn main() {
    println!("{}", to_fahrenheit(100.0));
    println!("{}", to_fahrenheit(-40.0));
}

fn to_fahrenheit(celsius: f64) -> f64 {
    celsius * 9.0 / 5.0 + 32.0
}
```

```console runnable
$ cargo run
   Compiling floors v0.1.0 (/home/learner/lab/functions/floors)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/floors`
212
-40
```

Water boils at 100 degrees Celsius, which is 212 Fahrenheit, and -40 is the same on both scales. `{}` prints a decimal
that has nothing after the point without the `.0`.

## The semicolon that loses the result

Put a semicolon after the last line of `floor_area` and see what happens:

```rust
fn main() {
    let kitchen = floor_area(3, 4);
    println!("Kitchen: {} square metres", kitchen);
}

fn floor_area(width: u32, length: u32) -> u32 {
    width * length;
}
```

```console runnable
$ cargo build
   Compiling floors v0.1.0 (/home/learner/lab/functions/floors)
error[E0308]: mismatched types
 --> src/main.rs:6:43
  |
6 | fn floor_area(width: u32, length: u32) -> u32 {
  |    ----------                             ^^^ expected `u32`, found `()`
  |    |
  |    implicitly returns `()` as its body has no tail or `return` expression
7 |     width * length;
  |                   - help: remove this semicolon to return this value

For more information about this error, try `rustc --explain E0308`.
error: could not compile `floors` (bin "floors") due to 1 previous error
```

Read it from the top:

- `error[E0308]: mismatched types`: a value has a different type from the one the code says it must have.
- The arrow points at `u32` in the signature: the function promised a `u32`, and rustc "found `()`".
- `()` is unit, from [[expressions-and-operators]]: the value that means "nothing", and its type, also written
  `()`. With the semicolon, `width * length;` is a statement: it works out the area and throws it away. The body then
  has no final expression, so its value is `()`, and that is what the function would hand back. "Tail" is rustc's
  word for the final expression.
- The help line gives the fix: remove the semicolon.

A function with no `->` in its signature, such as `print_reading`, returns `()`. It is not an error there, because
`()` is what its signature says it returns.

## Returning early with `return`

The keyword `return` hands a value back straight away, from anywhere in the body, and skips the rest. A shop delivers
orders of 50 or more for free and charges 5 for anything smaller:

```rust
fn main() {
    println!("An order of 30 costs {} to deliver", delivery_cost(30));
    println!("An order of 75 costs {} to deliver", delivery_cost(75));
}

fn delivery_cost(order_total: u32) -> u32 {
    if order_total >= 50 {
        return 0;
    }
    5
}
```

```console runnable
$ cargo run
   Compiling floors v0.1.0 (/home/learner/lab/functions/floors)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/floors`
An order of 30 costs 5 to deliver
An order of 75 costs 0 to deliver
```

For an order of 75, the condition is true, `return 0;` hands back 0, and the line `5` never runs. For 30, the `if` is
skipped and the body reaches its final expression, `5`. Because `if` is itself an expression, as in [[decisions]],
the same function can be one expression with no `return` at all:

```rust
fn delivery_cost(order_total: u32) -> u32 {
    if order_total >= 50 { 0 } else { 5 }
}
```

Both are correct. Rust programmers keep `return` for leaving early, when a check at the top settles the answer, and
let the last expression give the answer otherwise.

## What a call hands over: a copy

When you call a function with a number, the parameter gets its own copy of the value. Changing the parameter changes
the copy, never the caller's variable. A parameter can be made changeable with `mut`, as a variable can:

```rust
fn main() {
    let savings = 100;
    add_interest(savings);
    println!("In main: {}", savings);
}

fn add_interest(mut balance: u32) {
    balance = balance + 5;
    println!("Inside add_interest: {}", balance);
}
```

```console runnable
$ cargo run
   Compiling floors v0.1.0 (/home/learner/lab/functions/floors)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/floors`
Inside add_interest: 105
In main: 100
```

```text
  main                          add_interest
  +----------------+            +----------------+
  | savings  100   | -- copy -> | balance  100   |  at the call
  +----------------+            | balance  105   |  after balance = balance + 5
                                +----------------+
  savings is still 100          the copy is gone when the function ends
```

Handing a value to a function by copying it is called **passing by value**. To get the new balance into `main`, the
function returns it, and `main` decides what to do with it:

```rust
fn main() {
    let mut savings = 100;
    savings = add_interest(savings);
    println!("In main: {}", savings);
}

fn add_interest(balance: u32) -> u32 {
    balance + 5
}
```

```console runnable
$ cargo run
   Compiling floors v0.1.0 (/home/learner/lab/functions/floors)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/floors`
In main: 105
```

In many languages a function can reach out and change the caller's variables. Rust only lets it when the caller hands
the variable over on purpose, which [[memory-and-ownership]] shows. Until then, a function's only way to change
anything in `main` is to return a value that `main` stores.

## The wrong number of arguments

A call must hand in exactly one argument for each parameter, in order, each of the right type. Rust has no default
values for a parameter you leave out:

```rust
fn main() {
    let kitchen = floor_area(3);
    println!("Kitchen: {} square metres", kitchen);
}

fn floor_area(width: u32, length: u32) -> u32 {
    width * length
}
```

```console runnable
$ cargo build
   Compiling floors v0.1.0 (/home/learner/lab/functions/floors)
error[E0061]: this function takes 2 arguments but 1 argument was supplied
 --> src/main.rs:2:19
  |
2 |     let kitchen = floor_area(3);
  |                   ^^^^^^^^^^--- argument #2 of type `u32` is missing
  |
note: function defined here
 --> src/main.rs:6:4
  |
6 | fn floor_area(width: u32, length: u32) -> u32 {
  |    ^^^^^^^^^^             -----------
help: provide the argument
  |
2 |     let kitchen = floor_area(3, /* u32 */);
  |                               +++++++++++

For more information about this error, try `rustc --explain E0061`.
error: could not compile `floors` (bin "floors") due to 1 previous error
```

`E0061` counts the arguments. The note shows the signature with the missing parameter, `length: u32`, underlined, and
the help writes the call with `/* u32 */` where the missing value goes.

## Check yourself

```rust
fn main() {
    println!("{}", double(double(3)) + 1);
}

fn double(n: u32) -> u32 {
    n * 2
}
```

```quiz
id: predict-nested-calls
question: What does the program above print?
options:
  - text: "13"
    correct: true
  - text: "7"
    why: "The inner call runs first: `double(3)` is 6. Then `double(6)` is 12, and 12 + 1 is 13."
  - text: "8"
    why: "`double(double(3))` doubles twice, to 12, before the `+ 1`."
explain: A call is replaced by its return value, so the inner call gives the outer one its argument.
```

```rust
fn main() {
    let steps = 10;
    let more = walk(steps);
    println!("{} {}", steps, more);
}

fn walk(mut steps: u32) -> u32 {
    steps = steps + 5;
    steps
}
```

```quiz
id: predict-copied-argument
question: What does the program above print?
options:
  - text: "`10 15`"
    correct: true
  - text: "`15 15`"
    why: "The parameter `steps` is a copy that belongs to `walk`. Changing it leaves `main`'s `steps` at 10."
  - text: "`10 10`"
    why: "`walk` adds 5 to its copy and returns it, so `more` is 15."
explain: The two variables named `steps` are different variables. A call copies the number into the parameter.
```

```rust
fn main() {
    let total = ticket_price(4) + ticket_price(15) + ticket_price(40);
    println!("{}", total);
}

fn ticket_price(age: u32) -> u32 {
    if age < 5 {
        return 0;
    }
    if age < 16 {
        return 6;
    }
    12
}
```

```quiz
id: predict-early-return
question: What does the program above print?
options:
  - text: "18"
    correct: true
  - text: "30"
    why: "For age 4, the first `return` hands back 0 straight away and the rest of the body is skipped."
  - text: "12"
    why: "Each of the three calls returns its own price: 0, 6 and 12."
explain: "`return` leaves the function at once. Age 4 gives 0, age 15 gives 6, and age 40 reaches the final 12."
```

```rust
fn main() {
    let a = 3;
    let b = 10;
    println!("{}", difference(b, a));
}

fn difference(a: i32, b: i32) -> i32 {
    a - b
}
```

```quiz
id: predict-argument-order
question: What does the program above print?
options:
  - text: "7"
    correct: true
  - text: "-7"
    why: "Arguments go to parameters by position. The first argument, `main`'s `b`, which is 10, goes to the parameter `a`."
  - text: It does not build, because the names are swapped
    why: The names of the variables in the call do not have to match the parameters. Only the order counts.
explain: "In the call `difference(b, a)`, the parameter `a` gets 10 and the parameter `b` gets 3, so `a - b` is 7."
```

```mistakes
- **A semicolon after the last expression.** `width * length;` throws the value away, and the function returns `()`.
  rustc says `E0308`, "expected `u32`, found `()`", and "help: remove this semicolon to return this value".
- **A forgotten return type.** `fn floor_area(width: u32, length: u32) { width * length }` says it returns nothing, so
  rustc reports `E0308`, "expected `()`, found `u32`", with "help: try adding a return type: `-> u32`". If the caller
  prints the result, a second error, `E0277`, "`()` doesn't implement `std::fmt::Display`", comes with it, because
  `()` cannot be printed with `{}`. Fix the signature and both go away.
- **A parameter without a type.** `fn floor_area(width, length)` stops the compiler at the comma, "expected one of
  `:`, `@`, or `|`, found `,`", with "help: if this is a parameter name, give it a type".
- **The wrong number of arguments.** `floor_area(3)` is `E0061`, "this function takes 2 arguments but 1 argument was
  supplied".
- **An argument of the wrong type.** `floor_area(3.5, 4)` is `E0308`, "expected `u32`, found floating-point number",
  with the note "arguments to this function are incorrect".
- **Whole numbers in a decimal calculation.** In a function on `f64`, `celsius * 9 / 5 + 32` is `E0277`, "cannot
  multiply `f64` by `{integer}`", and the help says "consider using a floating-point literal by writing it with
  `.0`": write `9.0`, `5.0` and `32.0`.
```

## Practice

**Prepare the sandbox for this task** makes this lesson's projects in `~/lab/functions`, if they are not there yet:
`tiles`, `thermometer` and `delivery`.

```task
id: fix-tiles-needed
title: Count the tiles
goal: |
  `~/lab/functions/tiles` works out how many floor tiles to order: each square metre takes 4 tiles. It does not build. Fix `tiles_needed` so the program prints `Kitchen: 48 tiles`, `Hall: 24 tiles` and `Order 72 tiles`, each on its own line, with no warnings.
hints:
  - "Run `cargo build` and read the help line under the error."
  - "The last line of a function's body is its return value only when it has no semicolon."
folder: /home/learner/lab/functions/tiles
setup: |
  @include shared/parameters.sh
checks:
  - name: The program prints the tiles for each room and the total
    run: sy-run /home/learner/lab/functions/tiles
    expect: |-
      Kitchen: 48 tiles
      Hall: 24 tiles
      Order 72 tiles
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/functions/tiles
    expect: no warnings
solution: |
  cd /home/learner/lab/functions/tiles
  cat > src/main.rs <<'RS'
  fn main() {
      let kitchen = tiles_needed(3, 4);
      let hall = tiles_needed(1, 6);
      println!("Kitchen: {} tiles", kitchen);
      println!("Hall: {} tiles", hall);
      println!("Order {} tiles", kitchen + hall);
  }

  /// Each square metre of floor takes 4 tiles.
  fn tiles_needed(width: u32, length: u32) -> u32 {
      let area = width * length;
      area * 4
  }
  RS
  cargo run
```

```task
id: finish-to-fahrenheit
title: Finish the temperature converter
goal: |
  `~/lab/functions/thermometer` prints a table of temperatures in Celsius and Fahrenheit, but `to_fahrenheit` always returns `0.0`. Make it return the right temperature: multiply the Celsius temperature by 9, divide by 5, then add 32. The program must then print this, with no warnings:

  ```text
  -40.0 C is -40.0 F
  0.0 C is 32.0 F
  21.5 C is 70.7 F
  100.0 C is 212.0 F
  ```

  The checks also call `to_fahrenheit` with temperatures of their own.
hints:
  - "Replace `0.0` with an expression that uses the parameter `celsius`."
  - "`celsius` is an `f64`, so the other numbers must be written as decimals too: `9.0`, `5.0`, `32.0`."
folder: /home/learner/lab/functions/thermometer
setup: |
  @include shared/parameters.sh
checks:
  - name: The program prints the table
    run: sy-run /home/learner/lab/functions/thermometer
    expect: |-
      -40.0 C is -40.0 F
      0.0 C is 32.0 F
      21.5 C is 70.7 F
      100.0 C is 212.0 F
  - name: to_fahrenheit converts 25, -10 and 37.5 degrees
    run: |
      @include shared/probe.sh
      probe /home/learner/lab/functions/thermometer <<'RS'
      #[test]
      fn warm_day() { assert!((to_fahrenheit(25.0) - 77.0).abs() < 0.001); }
      #[test]
      fn freezing_day() { assert!((to_fahrenheit(-10.0) - 14.0).abs() < 0.001); }
      #[test]
      fn body_temperature() { assert!((to_fahrenheit(37.5) - 99.5).abs() < 0.001); }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/functions/thermometer
    expect: no warnings
solution: |
  cd /home/learner/lab/functions/thermometer
  cat > src/main.rs <<'RS'
  fn main() {
      print_conversion(-40.0);
      print_conversion(0.0);
      print_conversion(21.5);
      print_conversion(100.0);
  }

  /// Prints one line of the table: a temperature in Celsius and the same one in Fahrenheit.
  fn print_conversion(celsius: f64) {
      println!("{:.1} C is {:.1} F", celsius, to_fahrenheit(celsius));
  }

  /// Turns a temperature in degrees Celsius into degrees Fahrenheit.
  fn to_fahrenheit(celsius: f64) -> f64 {
      celsius * 9.0 / 5.0 + 32.0
  }
  RS
  cargo run
```

```task
id: write-delivery-cost
title: Write the delivery cost
goal: |
  `~/lab/functions/delivery` calls a function `delivery_cost` that does not exist yet. Write it below `main`. It takes an order total, a `u32`, and returns what delivery costs, also a `u32`:

  - an order under 20 costs 7 to deliver,
  - an order from 20 to 49 costs 4,
  - an order of 50 or more is delivered free, for 0.

  The program must then print `Order 12: delivery 7`, `Order 20: delivery 4`, `Order 49: delivery 4` and `Order 50: delivery 0`, each on its own line, with no warnings. The checks also call `delivery_cost` with totals of their own.
hints:
  - "Start with the signature: `fn delivery_cost(order_total: u32) -> u32 {`."
  - "An `if`, `else if`, `else` chain with one number in each branch is the whole body. Check the largest orders first, or use `match` with ranges."
folder: /home/learner/lab/functions/delivery
setup: |
  @include shared/parameters.sh
checks:
  - name: The program prints the delivery cost of four orders
    run: sy-run /home/learner/lab/functions/delivery
    expect: |-
      Order 12: delivery 7
      Order 20: delivery 4
      Order 49: delivery 4
      Order 50: delivery 0
  - name: delivery_cost is right on both sides of 20 and 50
    run: |
      @include shared/probe.sh
      probe /home/learner/lab/functions/delivery <<'RS'
      #[test]
      fn small_orders() { assert_eq!(delivery_cost(0), 7); assert_eq!(delivery_cost(19), 7); }
      #[test]
      fn middle_orders() { assert_eq!(delivery_cost(20), 4); assert_eq!(delivery_cost(35), 4); assert_eq!(delivery_cost(49), 4); }
      #[test]
      fn large_orders() { assert_eq!(delivery_cost(50), 0); assert_eq!(delivery_cost(1000), 0); }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/functions/delivery
    expect: no warnings
solution: |
  cd /home/learner/lab/functions/delivery
  cat > src/main.rs <<'RS'
  fn main() {
      println!("Order 12: delivery {}", delivery_cost(12));
      println!("Order 20: delivery {}", delivery_cost(20));
      println!("Order 49: delivery {}", delivery_cost(49));
      println!("Order 50: delivery {}", delivery_cost(50));
  }

  /// What delivering an order costs: 7 under 20, 4 from 20 to 49, and free from 50.
  fn delivery_cost(order_total: u32) -> u32 {
      if order_total >= 50 {
          0
      } else if order_total >= 20 {
          4
      } else {
          7
      }
  }
  RS
  cargo run
```

## Words from this lesson

- **parameter**: a named input in a function's definition, with its type, such as `width: u32`.
- **argument**: the value a call hands in for a parameter, such as the `3` in `floor_area(3, 4)`.
- **return value**: the value a function hands back; the call is replaced by it.
- **return type**: the type after `->` in the signature, the type of the return value.
- **signature**: a function's first line: its name, its parameters and their types, and its return type.
- **`return`**: the keyword that hands a value back at once and skips the rest of the body.
- **passing by value**: handing a function a copy of a value, so changing the parameter never changes the caller's
  variable.
