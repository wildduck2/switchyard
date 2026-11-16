---
id: decimal-numbers
title: Decimal numbers
summary: "Measurements need fractions, and Rust stores them as floating-point numbers, `f64` unless you ask for `f32`. This lesson writes them, prints them, and shows the thing every programmer has to know about them: most decimals are stored a tiny bit off."
minutes: 25
objectives:
  - Write decimal numbers, including very large and very small ones, as f64 literals
  - Say why 0.1 + 0.2 does not print 0.3, and what that means for money
  - Choose f64 over f32, and say what f32 loses
  - Read the compiler's errors for a decimal written the wrong way, or mixed with a whole number
sources:
  - title: The Rust Programming Language, Data Types, Floating-Point Types
    url: https://doc.rust-lang.org/book/ch03-02-data-types.html
  - title: Primitive type f64
    url: https://doc.rust-lang.org/std/primitive.f64.html
  - title: The Floating-Point Guide
    url: https://floating-point-gui.de/
resources:
  - title: 0.30000000000000004.com
    url: https://0.30000000000000004.com/
    kind: article
    note: What 0.1 + 0.2 gives in dozens of languages, with a short explanation of why they all agree.
  - title: Primitive type f32
    url: https://doc.rust-lang.org/std/primitive.f32.html
    kind: reference
    note: "The smaller decimal type, and its limits such as `f32::EPSILON` and `f32::MAX`."
---

## Measuring things

A thermometer reads 36.6. A recipe wants 0.75 kg of flour. A rain gauge shows 2.5 mm. None of these are whole
numbers, and rounding them would lose what they measure. Programs need a type for numbers with a fractional part,
and this lesson is about that type and its one surprise.

## Floating-point numbers

A number with a decimal point is called a **floating-point number**, or a **float** for short. The name comes from
how it is stored: the computer keeps the digits and, separately, where the decimal point goes, so the point can
"float" to wherever it is needed. That lets one type hold both the distance to the Sun and the width of a hair.

Rust has two float types:

- **`f64`**, 64 bits. This is the one Rust picks when you write a decimal, and the one to use.
- **`f32`**, 32 bits. Half the memory, and far fewer correct digits, as you will see below.

## Writing and printing decimals

Make the project for this lesson:

```console runnable
$ mkdir -p ~/lab/values-and-types
$ cd ~/lab/values-and-types
$ cargo new decimals
    Creating binary (application) `decimals` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd decimals
```

Put this in `src/main.rs`:

```rust
fn main() {
    println!("Body temperature: {}", 36.6);
    println!("Flour for the bread: {} kg", 0.75);
    println!("A full jug: {} litres", 2.0);
    println!("The jug again: {:?} litres", 2.0);
    println!("Distance to the Sun: {} km", 1.496e8);
    println!("Width of a hair: {} m", 7.5e-5);
}
```

```console runnable
$ cargo run
   Compiling decimals v0.1.0 (/home/learner/lab/values-and-types/decimals)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/decimals`
Body temperature: 36.6
Flour for the bread: 0.75 kg
A full jug: 2 litres
The jug again: 2.0 litres
Distance to the Sun: 149600000 km
Width of a hair: 0.000075 m
```

Line by line:

- `36.6` and `0.75` print as written. A float always has digits before the point, so a value under one starts with
  `0.`.
- `2.0` is a float because of its point, but `{}` prints it as `2`: the people reading your output do not need the
  `.0`. The debug view `{:?}` keeps it, `2.0`, so you can still see it is a float.
- `1.496e8` is **scientific notation**: the `e8` means "times 10 to the power 8", which moves the point 8 places to
  the right, giving 149600000.
- `7.5e-5` moves the point 5 places to the left: 0.000075.

You can write the type as a suffix, as with integers: `2.5_f64` or `2.5_f32`. Without one, Rust picks `f64`.

Every program after this one in the lesson goes into `src/main.rs` in place of the one before: replace everything in
the file, save, and run `cargo run`.

## Most decimals are a tiny bit off

Add a tenth and two tenths:

```rust
fn main() {
    println!("{}", 0.1 + 0.2);
    println!("{}", 0.3);
    println!("{:.20}", 0.1);
    println!("{:.20}", 0.5);
}
```

```console runnable
$ cargo run
   Compiling decimals v0.1.0 (/home/learner/lab/values-and-types/decimals)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/decimals`
0.30000000000000004
0.3
0.10000000000000000555
0.50000000000000000000
```

The first line is not a bug in Rust. Nearly every language stores floats the same way and gets the same answer.
Here is why.

You know that a third cannot be written exactly in decimal: 0.3333... goes on forever, and any number of 3s you stop
at is a tiny bit off. A computer stores floats in **binary**, with only the digits 0 and 1, and in binary it is a
tenth that goes on forever. So `0.1` is stored as the closest number that fits in 64 bits, which is a very little
more than a tenth. `{:.20}` asks for 20 digits after the point (the last lesson of this module, *Printing values*,
covers it), and shows the stored value: 0.10000000000000000555. A half is exact in binary, so `0.5` has nothing but
zeros.

Normally `{}` hides the difference: it prints the shortest number that would be stored the same way, and for the
stored tenth that is `0.1`. But when you add two values that are both a little off, the errors add up, and the sum
lands on a different stored number from the one for `0.3`. That number's shortest form is 0.30000000000000004.

```figure values-and-types-float-near-0-3
The stored 0.1 and 0.2 are each a tiny bit too big, so their sum lands on the stored number just above 0.3, not on the one that prints as 0.3.
```

What this means for your programs:

- **Floats are for measurements.** A temperature or a distance was never exact to begin with, and an error in the
  17th digit does not matter.
- **Floats are not for money.** A bank that loses a fraction of a cent on every sum is wrong. Count money in whole
  cents with an integer type, such as `i64`, and put the point in only when you print it.
- **Two floats that should be equal may not be.** [[how-computers-store-data]] shows how a float is laid out in
  memory and how to compare two of them safely.

## f64 and f32

`f64` keeps about 15 to 17 correct digits; `f32` keeps only about 7. Compare them on the same numbers:

```rust
fn main() {
    println!("f32: {}", 299792.458_f32);
    println!("f64: {}", 299792.458_f64);
    println!("f32: {}", 3.14159265358979_f32);
    println!("f64: {}", 3.14159265358979_f64);
}
```

```console runnable
$ cargo run
   Compiling decimals v0.1.0 (/home/learner/lab/values-and-types/decimals)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/decimals`
f32: 299792.47
f64: 299792.458
f32: 3.1415927
f64: 3.14159265358979
```

The speed of light, in kilometres per second, comes back as 299792.47 from an `f32`: its eighth digit is already
wrong. The `f64` prints both numbers exactly as they were written. Use `f64` unless you have millions of values
and know that 7 digits are enough, as in graphics, where a small error is invisible.

## Floats and integers do not mix

A float and an integer are different types, and Rust does not turn one into the other by itself. Adding 2 mm of
rain to 0.5 mm:

```rust
fn main() {
    println!("Rain this week: {} mm", 2 + 0.5);
}
```

```console runnable
$ cargo run
   Compiling decimals v0.1.0 (/home/learner/lab/values-and-types/decimals)
error[E0277]: cannot add a float to an integer
 --> src/main.rs:2:41
  |
2 |     println!("Rain this week: {} mm", 2 + 0.5);
  |                                         ^ no implementation for `{integer} + {float}`
  |
  = help: the trait `Add<{float}>` is not implemented for `{integer}`
  = help: the following other types implement trait `Add<Rhs>`:
            `&f128` implements `Add<f128>`
            `&f128` implements `Add`
            `&f16` implements `Add<f16>`
            `&f16` implements `Add`
            `&f32` implements `Add<f32>`
            `&f32` implements `Add`
            `&f64` implements `Add<f64>`
            `&f64` implements `Add`
          and 56 others

For more information about this error, try `rustc --explain E0277`.
error: could not compile `decimals` (bin "decimals") due to 1 previous error
```

The headline says everything you need: error[E0277], cannot add a float to an integer. `{integer}` and `{float}`
are the compiler's way of writing "some whole number" and "some decimal". The two `help` lines underneath use words this
course has not met yet, and list the pairs of types Rust does know how to add; you can skip them for now.

The fix is to write both as floats. `2.0` is a float, and so is `2.` with nothing after the point, though `2.0` is
easier to read:

```rust
fn main() {
    println!("Rain this week: {} mm", 2.0 + 0.5);
}
```

```console runnable
$ cargo run
   Compiling decimals v0.1.0 (/home/learner/lab/values-and-types/decimals)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/decimals`
Rain this week: 2.5 mm
```

Many languages quietly turn the 2 into 2.0 here. Rust makes you write it, so that a whole number never turns into an
inexact one without you seeing it. [[expressions-and-operators]] shows how to turn a value of one number type into
another when you need to.

## Check yourself

```quiz
id: print-two-point-oh
question: "What does `println!(\"{}\", 2.0);` print?"
options:
  - text: "`2`"
    correct: true
  - text: "`2.0`"
    why: "That is what the debug view `{:?}` prints. `{}` leaves off a `.0`."
  - text: "`2.00`"
    why: "`{}` prints the shortest form of the number."
explain: "`2.0` is still an `f64`; `{}` just prints it the way a person would write it."
```

```quiz
id: tenth-plus-two-tenths
question: "What does `println!(\"{}\", 0.1 + 0.2);` print?"
options:
  - text: "`0.30000000000000004`"
    correct: true
  - text: "`0.3`"
    why: "0.1 and 0.2 are both stored a tiny bit off, and their errors add up to a different stored number from 0.3's."
  - text: "It does not build"
    why: "Two floats can be added. The surprise is in the answer."
explain: "A tenth goes on forever in binary, like a third in decimal, so it is stored as the nearest number that fits."
```

```quiz
id: scientific
question: "What does `println!(\"{}\", 2.5e3);` print?"
options:
  - text: "`2500`"
    correct: true
  - text: "`2.5e3`"
    why: "Scientific notation is only a way to write the literal; `{}` prints the plain number."
  - text: "`0.0025`"
    why: "`e3` moves the point 3 places to the right. `e-3` would move it to the left."
explain: "`2.5e3` is 2.5 times 10 to the power 3, which is 2500."
```

```quiz
id: money-type
question: "A program keeps a bank balance, such as 1250.75 dollars. Which is the safe way to store it?"
options:
  - text: "As a whole number of cents, 125075, in an integer type like `i64`"
    correct: true
  - text: "As the `f64` 1250.75"
    why: "Floats are a tiny bit off, and over many sums the errors turn into missing or extra cents."
  - text: "As the `f32` 1250.75"
    why: "`f32` keeps even fewer correct digits than `f64`."
explain: "Integers are exact. Count in cents, and put the decimal point in only when you print the balance."
```

```quiz
id: no-integer-part
question: "What does the compiler say about `println!(\"{}\", .5);`?"
options:
  - text: "error: float literals must have an integer part, with a help that adds the `0`"
    correct: true
  - text: Nothing; it prints 0.5
    why: "Rust insists on a digit before the point. Write `0.5`."
  - text: "error[E0277]: cannot add a float to an integer"
    why: "Nothing is being added here. The problem is how the literal is written."
explain: "A float literal always starts with a digit: `0.5`, not `.5`."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their projects in `~/lab/values-and-types`, if they
are not there: `thermometer` and `earth_facts`.

```task
id: fix-thermometer-log
title: Fix the thermometer log
goal: |
  `~/lab/values-and-types/thermometer` prints a day's temperatures, but three of its decimals are written in ways Rust does not accept. Fix them, so that the program prints `Thermometer log`, then `06:00 -2.5 C`, `12:00 0.5 C`, `18:00 11.25 C` and `Hottest ever: 56.7 C`, with no warnings.
hints:
  - "Run `cargo run` and read the three errors from the top; each points at the value to fix."
  - "Rust writes the decimal point as a dot, never a comma. A comma separates two values."
  - "A float literal needs a digit before the point, and its suffix, if it has one, is `f32` or `f64`."
folder: /home/learner/lab/values-and-types/thermometer
setup: |
  @include shared/decimals.sh
checks:
  - name: The program prints the log
    run: sy-run /home/learner/lab/values-and-types/thermometer
    expect: |-
      Thermometer log
      06:00 -2.5 C
      12:00 0.5 C
      18:00 11.25 C
      Hottest ever: 56.7 C
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/values-and-types/thermometer
    expect: no warnings
solution: |
  cd /home/learner/lab/values-and-types/thermometer
  cat > src/main.rs <<'RS'
  fn main() {
      println!("Thermometer log");
      println!("06:00 {} C", -2.5);
      println!("12:00 {} C", 0.5);
      println!("18:00 {} C", 11.25);
      println!("Hottest ever: {} C", 56.7);
  }
  RS
  cargo run
```

```task
id: keep-the-digits
title: Keep every digit
goal: |
  `~/lab/values-and-types/earth_facts` prints three distances about the Earth, but it stores them as `f32`, and it prints `40075.016`, `6371.009` and `149597870` instead of the numbers in the code. Change it so that no `f32` is left, and it prints `Around the Equator: 40075.017 km`, `From the centre to the surface: 6371.0088 km` and `From the Sun: 149597870.7 km`.
hints:
  - "`f32` keeps only about 7 correct digits. Which type keeps more?"
  - "You can change each `_f32` to `_f64`, or remove the suffix: a decimal with no suffix is an `f64`."
folder: /home/learner/lab/values-and-types/earth_facts
setup: |
  @include shared/decimals.sh
checks:
  - name: The program prints the three distances as written
    run: sy-run /home/learner/lab/values-and-types/earth_facts
    expect: |-
      Around the Equator: 40075.017 km
      From the centre to the surface: 6371.0088 km
      From the Sun: 149597870.7 km
  - name: No f32 is left in src/main.rs
    run: grep -c f32 /home/learner/lab/values-and-types/earth_facts/src/main.rs
    expect: "0"
solution: |
  cd /home/learner/lab/values-and-types/earth_facts
  cat > src/main.rs <<'RS'
  fn main() {
      println!("Around the Equator: {} km", 40075.017_f64);
      println!("From the centre to the surface: {} km", 6371.0088_f64);
      println!("From the Sun: {} km", 149597870.7_f64);
  }
  RS
  cargo run
```

```mistakes Common mistakes
- **A comma for the decimal point.** In many countries 2,5 is two and a half, but in Rust the comma separates values: `println!("Rain today: {} mm", 2,5);` gives error: argument never used, pointing at the `5`. Write `2.5`.
- **No digit before the point.** `.5` gives error: float literals must have an integer part, and the help adds the `0`: `0.5`.
- **An integer suffix on a decimal.** `2.5_i32` gives error: invalid suffix `i32` for float literal, with the help "valid suffixes are `f32` and `f64`". A whole number type cannot hold the `.5`.
- **Mixing a whole number and a decimal.** `2 + 0.5` gives error[E0277]: cannot add a float to an integer. Write `2.0 + 0.5`.
- **Expecting floats to be exact.** `0.1 + 0.2` prints `0.30000000000000004`, without any error or warning. Use floats for measurements and integers for anything you count, money included.
```

## Words from this lesson

- **floating-point number (float)**: a number with a fractional part, stored as its digits plus where the point goes.
- **`f64`**: Rust's usual float, 64 bits, with about 15 to 17 correct digits.
- **`f32`**: a smaller float, 32 bits, with only about 7 correct digits.
- **scientific notation**: writing a number as digits times a power of 10, as in `1.496e8` or `7.5e-5`.
- **binary**: writing numbers with only the digits 0 and 1, which is how a computer stores them.
- **`{integer}` and `{float}`**: how the compiler writes "some whole number" and "some decimal" in its messages.
