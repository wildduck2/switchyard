---
id: arithmetic
title: Arithmetic and the order of operations
summary: Add, subtract, multiply and divide in Rust, learn the names for the parts of a calculation, predict which operator runs first when a line has several, and turn one kind of number into another with `as`.
minutes: 30
objectives:
  - Name the expression, the operators and the operands in a line of arithmetic
  - Write arithmetic with whole numbers and with decimals, and keep the two apart
  - Predict the order a calculation runs in, and change it with parentheses
  - Change a variable with `+=`, `-=` and `*=`
  - Convert a whole number to a decimal and back with `as`, and say what it does to a fraction and to a number too big for its new type
sources:
  - title: The Rust Programming Language, Numeric Operations
    url: https://doc.rust-lang.org/book/ch03-02-data-types.html#numeric-operations
  - title: The Rust Reference, Expression precedence
    url: https://doc.rust-lang.org/reference/expressions.html#expression-precedence
  - title: The Rust Reference, Arithmetic and logical binary operators
    url: https://doc.rust-lang.org/reference/expressions/operator-expr.html#arithmetic-and-logical-binary-operators
  - title: The Rust Reference, Type cast expressions
    url: https://doc.rust-lang.org/reference/expressions/operator-expr.html#type-cast-expressions
resources:
  - title: The Rust Programming Language, Appendix B, Operators and Symbols
    url: https://doc.rust-lang.org/book/appendix-02-operators.html
    kind: reference
    note: Every operator Rust has in one table, for when you meet one you do not know.
  - title: Rust by Example, Literals and operators
    url: https://doc.rust-lang.org/rust-by-example/primitives/literals.html
    kind: guide
    note: A short runnable program with the operators from this lesson and a few more.
---

You are at a shop till: three notebooks at 4 euros each and two pens at 1 euro each. You work it out in your head, 3 times 4 is 12, 2 times 1 is 2, so 14 euros. A program does the same sums, every time, without getting tired, as long as you write them so that it does them in the order you meant.

## Expressions, operators and operands

A piece of code that the computer works out to a value is an **expression**. `3 * 4` is an expression: its value is 12. Working an expression out is called **evaluating** it.

An expression is built from two kinds of parts:

- An **operator** is a symbol for an operation, such as `+` for adding.
- An **operand** is a value an operator works on. In `3 * 4`, the operator is `*` and its two operands are `3` and `4`.

An operand can be a number written in the code, the name of a variable, or a whole smaller expression. That is how one line holds a long calculation: each operator's result becomes an operand of the next.

Rust has five **arithmetic** operators, the ones for calculating with numbers:

| Operator | Means | Example | Value |
| --- | --- | --- | --- |
| `+` | add | `7 + 5` | 12 |
| `-` | subtract | `7 - 5` | 2 |
| `*` | multiply | `7 * 5` | 35 |
| `/` | divide | `7.0 / 2.0` | 3.5 |
| `%` | remainder | `7 % 5` | 2 |

Multiplying is `*`, not `×`, and dividing is `/`, not `÷`, because those are the keys on every keyboard. `%` and the surprises of dividing whole numbers have the next lesson to themselves.

## Your first sums in Rust

Make a project for this lesson's examples. Run these one at a time in the terminal:

```console runnable
$ mkdir -p ~/lab/expressions-and-operators
$ cd ~/lab/expressions-and-operators
$ cargo new arithmetic
    Creating binary (application) `arithmetic` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd arithmetic
```

Open `~/lab/expressions-and-operators/arithmetic/src/main.rs` in the editor, replace everything in it with this program, and save:

```rust
fn main() {
    println!("{}", 7 + 5);
    println!("{}", 7 - 5);
    println!("{}", 7 * 5);
    println!("{}", 7.0 / 2.0);
    println!("{}", 2.5 * 4.0);
}
```

Then run it:

```console runnable
$ cargo run
   Compiling arithmetic v0.1.0 (/home/learner/lab/expressions-and-operators/arithmetic)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/arithmetic`
12
2
35
3.5
10
```

Each `println!` has an expression after the comma. Rust evaluates it, then puts the value where the `{}` is. The first three lines use whole numbers. The last two use decimals, written with a decimal point, as in `7.0` and `2.5`, so that Rust treats them as `f64`. `2.5 * 4.0` is the decimal 10.0, and `{}` prints a decimal with nothing after the point as `10`.

Expressions work the same with variables as operands. Here is the shop till, with names for every number:

```rust
fn main() {
    let notebooks = 3;
    let notebook_price = 4;
    let pens = 2;
    let pen_price = 1;
    let total = notebooks * notebook_price + pens * pen_price;
    println!("total: {total} euros");
}
```

```console runnable
$ cargo run
   Compiling arithmetic v0.1.0 (/home/learner/lab/expressions-and-operators/arithmetic)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/arithmetic`
total: 14 euros
```

`{total}` inside the text prints the variable `total`, the same as writing `{}` and putting `total` after the comma. The line `let total = ...` holds one expression with three operators. Rust worked out both multiplications before the addition, as you did at the till. That is not luck: it is a rule.

## Which operator goes first

When an expression has several operators, **precedence** decides which one runs first. It is the order of operations you may know from school maths:

1. Parentheses `( )` first: whatever is inside them is worked out before anything else.
2. Then `*`, `/` and `%`.
3. Then `+` and `-`.
4. Operators on the same level run from left to right.

A minus sign in front of a single value, as in `-2`, makes it negative, and it goes before every operator in the list except the parentheses.

Replace the program with this one and run it. From here on the examples use `cargo run -q`: the `-q`, short for quiet, leaves out Cargo's own lines, so you see only what the program prints.

```rust
fn main() {
    println!("{}", 2 + 3 * 4);
    println!("{}", (2 + 3) * 4);
    println!("{}", 10 - 4 - 3);
    println!("{}", 10 - (4 - 3));
    println!("{}", 100 / 10 / 2);
    println!("{}", -2 * 3 + 10);
}
```

```console runnable
$ cargo run -q
14
20
3
9
5
4
```

Here is the first and the third worked out step by step, the way Rust does it. Each step replaces one operator and its operands with their value:

```text
2 + 3 * 4          10 - 4 - 3
2 + 12             6 - 3          same level: the left one first
14                 3
```

- `2 + 3 * 4` is 14, because `*` goes before `+`. With parentheses, `(2 + 3) * 4`, the addition goes first, and the answer is 20.
- `10 - 4 - 3` is 3: both are `-`, so the left one runs first, 10 - 4 is 6, then 6 - 3 is 3. Parentheses around `4 - 3` make that go first, and 10 - 1 is 9.
- `100 / 10 / 2` is 5 for the same reason: 100 / 10 is 10, then 10 / 2 is 5.
- `-2 * 3 + 10` is 4: the minus belongs to the 2, then -2 * 3 is -6, then -6 + 10 is 4.

Parentheses never hurt. When you are not sure which operator goes first, or think a reader may not be, add them.

## A real formula: Celsius to Fahrenheit

To turn a temperature in degrees Celsius into degrees Fahrenheit, multiply by 9, divide by 5 and add 32:

```rust
fn main() {
    let celsius = 21.5;
    let fahrenheit = celsius * 9.0 / 5.0 + 32.0;
    println!("{celsius} degrees Celsius is {fahrenheit} degrees Fahrenheit");
}
```

```console runnable
$ cargo run -q
21.5 degrees Celsius is 70.7 degrees Fahrenheit
```

The order is right with no parentheses at all. `*` and `/` are on the same level, so they run left to right: 21.5 * 9.0 is 193.5, and 193.5 / 5.0 is 38.7. Then `+` runs last: 38.7 + 32.0 is 70.7. Every number in the formula is written with a `.0`, and the next section shows why.

## Whole numbers and decimals do not mix

In Rust, both operands of an arithmetic operator must have the same type. A whole number and a decimal are different types, so this does not build:

```rust
fn main() {
    let price = 4;
    let total = price * 1.5;
    println!("{total}");
}
```

```console runnable
$ cargo run
   Compiling arithmetic v0.1.0 (/home/learner/lab/expressions-and-operators/arithmetic)
error[E0277]: cannot multiply `{integer}` by `{float}`
 --> src/main.rs:3:23
  |
3 |     let total = price * 1.5;
  |                       ^ no implementation for `{integer} * {float}`
  |
  = help: the trait `Mul<{float}>` is not implemented for `{integer}`
  = help: the following other types implement trait `Mul<Rhs>`:
            `&f128` implements `Mul<f128>`
            `&f128` implements `Mul`
            `&f16` implements `Mul<f16>`
            `&f16` implements `Mul`
            `&f32` implements `Mul<f32>`
            `&f32` implements `Mul`
            `&f64` implements `Mul<f64>`
            `&f64` implements `Mul`
          and 57 others

For more information about this error, try `rustc --explain E0277`.
error: could not compile `arithmetic` (bin "arithmetic") due to 1 previous error
```

Read the first line: "cannot multiply `{integer}` by `{float}`". `{integer}` is how rustc writes "some whole number type", and `{float}` means "some decimal type" (decimals are also called **floating-point** numbers, which is where the name `f64` comes from). The line with the arrow, `-->`, says where: line 3, column 23, which the `^` under the code marks, the `*`. The two `help` lines list the pairs of types that can be multiplied; you can skip them for now.

The fix is to make both operands decimals: `let price = 4.0;`. Many languages quietly turn the whole number into a decimal for you. Rust does not, so that you always know which kind of number you have.

## Turning one kind of number into another with `as`

Sometimes a value has to stay a whole number, and you still need a decimal answer. Rain is measured in whole millimetres, 17 mm over 4 days, and the average is 4.25 mm. Dividing the whole numbers gives 4, because the fraction is dropped (the next lesson is all about that). To get 4.25, turn both numbers into decimals first.

The `as` operator does it. `count as f64` is the value of `count`, turned into an `f64`. Turning a value of one type into another type is called **converting** it, and a conversion written with `as` is called a **cast**.

```rust
fn main() {
    let total = 17;
    let count = 4;
    println!("{}", total / count);
    println!("{}", total as f64 / count as f64);
}
```

```console runnable
$ cargo run -q
4
4.25
```

`as` goes before `*` and `/`, so `total as f64 / count as f64` turns each number into an `f64` and then divides two decimals. Both sides need their own `as`: `total as f64 / count` divides a decimal by a whole number, the mistake from the last section.

`as` works the other way too, from a decimal to a whole number, and between whole number types of different sizes. Each way has a rule you need to know:

```rust
fn main() {
    let price = 4.99;
    println!("{}", price as i32);
    let debt = -4.99;
    println!("{}", debt as i32);

    let visitors: i32 = 300;
    println!("{}", visitors as u8);
    let small: u8 = 200;
    println!("{}", small as i64);
}
```

```console runnable
$ cargo run -q
4
-4
44
200
```

- `price as i32` is 4, not 5. Turning a decimal into a whole number drops the fraction, toward zero: it does not round. That is why `-4.99 as i32` is -4, not -5.
- `visitors as u8` is 44, not 300. A `u8` holds only the numbers from 0 to 255, and `as` does not complain when a number does not fit: it keeps the part of the number that fits in the smaller type and throws the rest away. For 300 that leaves 300 - 256, which is 44. [[how-computers-store-data]] shows the binary digits behind this, and the lesson When a number does not fit in this module shows what else can happen when a number runs out of room.
- `small as i64` is 200: going to a bigger type of whole number always keeps the value.

A cast never panics, and it never warns you that a value changed on the way, so use it where you know the value fits, such as a whole number into an `f64`.

## Changing a variable with arithmetic

A variable made with `let mut` can be changed, and in [[variables-and-state]] you changed one by an amount with `+=`. `balance += 25` means `balance = balance + 25`: work out the right side with the old value, then store the result. This short form is called a **compound assignment**, and there is one for each arithmetic operator: `+=`, `-=`, `*=`, `/=` and `%=`.

```rust
fn main() {
    let mut balance = 100;
    balance += 25;
    println!("after the deposit: {balance}");
    balance -= 40;
    println!("after the purchase: {balance}");
    balance *= 2;
    println!("after doubling: {balance}");
}
```

```console runnable
$ cargo run -q
after the deposit: 125
after the purchase: 85
after doubling: 170
```

100 + 25 is 125, 125 - 40 is 85, and 85 * 2 is 170. Each line starts from the value the line before left behind.

## Rust has no power operator

On a calculator, `^` often means "to the power of". In Rust it means something else, an operation on the binary digits of a number that [[how-computers-store-data]] explains, and the program still builds:

```rust
fn main() {
    println!("{}", 2 ^ 3);
    let side: i32 = 5;
    println!("{}", side.pow(2));
}
```

```console runnable
$ cargo run -q
1
25
```

`2 ^ 3` is 1, not 8. For a power, numbers have a **method**, an operation you call by writing a dot and its name after a value, as you did with `'Q'.is_uppercase()` in [[values-and-types]]: `side.pow(2)` is `side` to the power 2, 5 times 5. The `: i32` on `side` is there because a method needs to know the exact type of its number, and the type is how it knows.

## Predict the output

Work each program out by hand, step by step, before you look at the options. Then type it into your project and run it to check.

```rust
fn main() {
    println!("{}", 1 + 2 * 3 - 4);
}
```

```quiz
id: predict-precedence
question: What does this program print?
options:
  - text: "3"
    correct: true
  - text: "5"
    why: That is the answer working strictly left to right, 1 + 2 is 3, times 3 is 9, minus 4 is 5. But `*` goes before `+` and `-`.
  - text: "-1"
    why: That would need `3 - 4` to go first. `-` and `+` are on the same level, so they run left to right after the `*`.
explain: "`2 * 3` goes first and is 6. Then left to right: 1 + 6 is 7, and 7 - 4 is 3."
```

```rust
fn main() {
    let price = 8;
    let discount = 2;
    let items = 3;
    println!("{}", (price - discount) * items + 1);
}
```

```quiz
id: predict-parentheses
question: What does this program print?
options:
  - text: "19"
    correct: true
  - text: "3"
    why: That is 8 - 2 * 3 + 1, without the parentheses. The parentheses make the subtraction go first.
  - text: "24"
    why: That forgets the `+ 1` at the end.
explain: "The parentheses first: 8 - 2 is 6. Then 6 * 3 is 18, and 18 + 1 is 19."
```

```rust
fn main() {
    println!("{}", 60 / 6 / 2);
}
```

```quiz
id: predict-left-to-right
question: What does this program print?
options:
  - text: "5"
    correct: true
  - text: "20"
    why: That is `60 / (6 / 2)`, the right division first. Two operators on the same level run from left to right.
  - text: "10"
    why: That stops after the first division.
explain: "60 / 6 is 10, then 10 / 2 is 5."
```

```rust
fn main() {
    let mut score = 10;
    score += 5;
    score *= 2;
    score -= 3;
    println!("{score}");
}
```

```quiz
id: predict-compound
question: What does this program print?
options:
  - text: "27"
    correct: true
  - text: "10"
    why: "`+=`, `*=` and `-=` each change `score`, since it is `mut`."
  - text: "17"
    why: "That is 10 + 5 * 2 - 3 worked out as one expression. Each line runs on its own, in order, on the value the line before left."
explain: "10 + 5 is 15, 15 * 2 is 30, 30 - 3 is 27."
```

```rust
fn main() {
    let reading = 7.9;
    println!("{}", reading as i32 + 1);
}
```

```quiz
id: predict-cast-truncates
question: What does this program print?
options:
  - text: "8"
    correct: true
  - text: "9"
    why: "That rounds 7.9 up to 8 first. `as i32` drops the fraction instead: 7.9 becomes 7."
  - text: "8.9"
    why: "`as` goes before `+`, so the 7.9 is a whole number, 7, before the 1 is added."
explain: "`reading as i32` is 7, with the .9 dropped, and 7 + 1 is 8."
```

```rust
fn main() {
    let total = 10;
    let count = 4;
    println!("{}", (total / count) as f64);
}
```

```quiz
id: predict-cast-too-late
question: What does this program print?
options:
  - text: "2"
    correct: true
  - text: "2.5"
    why: "The parentheses go first, and `10 / 4` divides two whole numbers, which gives 2. Turning 2 into an `f64` cannot bring the half back."
explain: "`total / count` is 2, and `2 as f64` is the decimal 2.0, which `{}` prints as `2`. Cast before you divide: `total as f64 / count as f64` is 2.5."
```

```rust
fn main() {
    let steps: i32 = 1000;
    println!("{}", steps as u8);
}
```

```quiz
id: predict-cast-too-big
question: What does this program print?
options:
  - text: "232"
    correct: true
  - text: "1000"
    why: "A `u8` cannot hold 1000; its largest value is 255."
  - text: "255"
    why: "`as` between whole number types does not stop at the top. It keeps only the part that fits."
  - text: It panics
    why: "`as` never panics. It gives an answer, even a wrong one."
explain: "1000 is three times 256 and 232 more, and `as u8` keeps only the 232."
```

```quiz
id: predict-caret
question: "What does `println!(\"{}\", 2 ^ 3);` print?"
options:
  - text: "1"
    correct: true
  - text: "8"
    why: "That is 2 to the power 3, but `^` is not a power in Rust. Use `pow`."
  - text: Nothing, it does not build
    why: "It builds: `^` is a real operator, just not the one you might expect."
explain: "`^` works on the binary digits of the numbers. For powers, write `base.pow(3)` with a `base` of a known type such as `i32`."
```

## Practice

Each task works on its own package in `~/lab/expressions-and-operators`. Press **Prepare the sandbox for this task** to make it, then **Open in the editor**. Preparing again never replaces a package that is already there, so your work is safe.

The programs in the tasks have lines that start with `//`. Those are **comments**: notes for the people who read the code. Rust ignores everything from `//` to the end of the line, so a comment never changes what a program does.

```task
id: fix-the-average
title: Fix the average
goal: |
  `~/lab/expressions-and-operators/average` should print the average of three grades, 78, 91 and 86, which is 85. It prints `average grade: 197.66666666666666`. Fix the line that works out `average` so that the program prints `average grade: 85`, with no warnings. Leave the three grade lines as they are.
hints:
  - "Division goes before addition, so only `history` is divided by 3."
  - "Parentheses go first: put them around the three grades that are added."
folder: /home/learner/lab/expressions-and-operators/average
setup: |
  @include shared/arithmetic.sh
checks:
  - name: The program prints average grade 85
    run: sy-run /home/learner/lab/expressions-and-operators/average
    expect: "average grade: 85"
  - name: With a maths grade of 60, it prints average grade 79
    run: |
      p=/home/learner/lab/expressions-and-operators/average
      [ -e $p/Cargo.toml ] || { echo "There is no Cargo.toml in $p"; exit 0; }
      d=/var/cache/sy-grade/eo-average
      mkdir -p $d && rm -rf $d/src && cp -r $p/Cargo.toml $p/src $d/
      sed -i 's/let maths = 78.0;/let maths = 60.0;/' $d/src/main.rs
      sy-run $d
    expect: "average grade: 79"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/expressions-and-operators/average
    expect: no warnings
solution: |
  cd /home/learner/lab/expressions-and-operators/average
  cat > src/main.rs <<'RS'
  fn main() {
      // three exam grades; the average is their sum divided by 3
      let maths = 78.0;
      let science = 91.0;
      let history = 86.0;

      let average = (maths + science + history) / 3.0;

      println!("average grade: {average}");
  }
  RS
  cargo run
```

```task
id: receipt-total
title: Add up a receipt
goal: |
  `~/lab/expressions-and-operators/receipt` has the prices of apples, bread and milk in cents, how many of each a customer buys, and what they pay. Replace the two `0`s with expressions that work out the total and the change from the variables, so that the program prints `total: 764 cents` and then `change: 236 cents`, with no warnings. Write expressions with the variables' names, not the numbers you worked out: the check changes the number of apples and runs it again.
hints:
  - "The amount for one kind of item is how many times its price, such as `apples * apple_price`."
  - "`*` goes before `+`, so three of those products added together need no parentheses."
  - "The change is what the customer paid minus the total."
folder: /home/learner/lab/expressions-and-operators/receipt
setup: |
  @include shared/arithmetic.sh
checks:
  - name: The program prints the total and the change
    run: sy-run /home/learner/lab/expressions-and-operators/receipt
    expect: |-
      total: 764 cents
      change: 236 cents
  - name: With 5 apples, it prints a total of 854 and change of 146
    run: |
      p=/home/learner/lab/expressions-and-operators/receipt
      [ -e $p/Cargo.toml ] || { echo "There is no Cargo.toml in $p"; exit 0; }
      d=/var/cache/sy-grade/eo-receipt
      mkdir -p $d && rm -rf $d/src && cp -r $p/Cargo.toml $p/src $d/
      sed -i 's/let apples = 3;/let apples = 5;/' $d/src/main.rs
      sy-run $d
    expect: |-
      total: 854 cents
      change: 146 cents
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/expressions-and-operators/receipt
    expect: no warnings
solution: |
  cd /home/learner/lab/expressions-and-operators/receipt
  cat > src/main.rs <<'RS'
  fn main() {
      // prices in cents, so that every amount is a whole number
      let apple_price = 45;
      let bread_price = 250;
      let milk_price = 129;

      // how many of each the customer buys
      let apples = 3;
      let loaves = 2;
      let cartons = 1;

      // the customer pays with a 10 euro note
      let paid = 1000;

      let total = apples * apple_price + loaves * bread_price + cartons * milk_price;
      let change = paid - total;

      println!("total: {total} cents");
      println!("change: {change} cents");
  }
  RS
  cargo run
```

```task
id: rainfall-average
title: An average of whole numbers
goal: |
  `~/lab/expressions-and-operators/rainfall` keeps four days of rain in whole millimetres. It prints `average rainfall: 4 mm`, but the average of 3, 0, 7 and 7 is 4.25. Fix the line that works out `average` so that the program prints `total rainfall: 17 mm` and then `average rainfall: 4.25 mm`, with no warnings. Keep the readings whole numbers: the check changes Monday's rain and runs it again.
hints:
  - "`total / days` divides two whole numbers, so the fraction is dropped."
  - "Turn both into decimals before dividing: `total as f64 / days as f64`."
folder: /home/learner/lab/expressions-and-operators/rainfall
setup: |
  @include shared/arithmetic.sh
checks:
  - name: The program prints a total of 17 mm and an average of 4.25 mm
    run: sy-run /home/learner/lab/expressions-and-operators/rainfall
    expect: |-
      total rainfall: 17 mm
      average rainfall: 4.25 mm
  - name: With 5 mm on Monday, it prints 19 mm and 4.75 mm
    run: |
      p=/home/learner/lab/expressions-and-operators/rainfall
      [ -e $p/Cargo.toml ] || { echo "There is no Cargo.toml in $p"; exit 0; }
      d=/var/cache/sy-grade/eo-rainfall
      mkdir -p $d && rm -rf $d/src && cp -r $p/Cargo.toml $p/src $d/
      sed -i 's/let monday = 3;/let monday = 5;/' $d/src/main.rs
      sy-run $d
    expect: |-
      total rainfall: 19 mm
      average rainfall: 4.75 mm
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/expressions-and-operators/rainfall
    expect: no warnings
solution: |
  cd /home/learner/lab/expressions-and-operators/rainfall
  cat > src/main.rs <<'RS'
  fn main() {
      // rain in whole millimetres on four days
      let monday = 3;
      let tuesday = 0;
      let wednesday = 7;
      let thursday = 7;

      let total = monday + tuesday + wednesday + thursday;
      let days = 4;

      let average = total as f64 / days as f64;
      println!("total rainfall: {total} mm");
      println!("average rainfall: {average} mm");
  }
  RS
  cargo run
```

```mistakes Common mistakes
- **Forgetting that `*` and `/` go first.** `maths + science + history / 3.0` divides only `history`, and the program happily prints `average grade: 197.66666666666666`. Nothing warns you: the compiler cannot know which order you meant. Put parentheses around what must happen first.
- **Mixing a whole number and a decimal.** `price * 1.5` with `let price = 4;` stops with ``error[E0277]: cannot multiply `{integer}` by `{float}` ``. Write the whole number as a decimal, `4.0`, so both sides are `f64`.
- **Casting only one side.** `total as f64 / count` stops with ``error[E0277]: cannot divide `f64` by `{integer}` ``. Give each whole number its own `as f64`.
- **Casting after the division.** `(total / count) as f64` is 2 for 10 and 4: the fraction was dropped before the `as`. Cast first, then divide.
- **Expecting `as` to round or to check.** `4.99 as i32` is 4, and `visitors as u8` is 44 when `visitors` is an `i32` holding 300, with no warning either way. A number written straight into the code is caught: `300 as u8` stops with ``error: literal out of range for `u8` ``.
- **Using `^` for a power.** `2 ^ 3` builds and prints `1`. Use `pow` on a number of a known type: `let side: i32 = 5;` then `side.pow(2)`.
- **Changing a variable that is not `mut`.** `balance += 25` on a `let balance = 100;` stops with ``error[E0384]: cannot assign twice to immutable variable `balance` ``, and the help shows the fix, `let mut balance = 100;`.
- **Writing `x` for multiply.** `let total = 3 x 4;` stops with ``error: expected one of `.`, `;`, `?`, `else`, or an operator, found `x` ``: to rustc, `x` is a name, not an operator. Multiply is `*` in Rust and in nearly every programming language.
```

## Words from this lesson

- **expression**: a piece of code that is worked out to a value, such as `3 * 4`.
- **evaluate**: to work an expression out to its value.
- **operator**: a symbol for an operation, such as `+` or `*`.
- **operand**: a value an operator works on; in `3 * 4`, the `3` and the `4`.
- **arithmetic**: calculating with numbers: adding, subtracting, multiplying, dividing.
- **precedence**: the rule for which operator runs first when an expression has several.
- **floating-point number**: a number with a decimal point, such as `f64`'s `21.5`.
- **compound assignment**: a short form like `+=` that changes a variable by an amount.
- **method**: an operation called with a dot after a value, such as `side.pow(2)`.
- **convert**: to turn a value of one type into a value of another type.
- **cast**: a conversion written with `as`, such as `count as f64`.
- **comment**: a note for people, from `//` to the end of the line, which Rust ignores.
