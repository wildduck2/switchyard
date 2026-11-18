---
id: decimals-in-binary
title: Decimals in binary
summary: "A tenth never ends in binary, the way a third never ends in decimal, so a computer rounds it, and 0.1 + 0.2 comes out as 0.30000000000000004. This lesson shows why, how to compare decimals safely, and why money is kept in whole cents."
minutes: 30
objectives:
  - Write simple fractions in binary, and explain why 0.1 cannot be stored exactly
  - Explain why 0.1 + 0.2 is not 0.3 in a program, and predict when decimal arithmetic is exact
  - Compare two decimals with a tolerance instead of `==`
  - Keep money in whole cents, and turn a decimal price into cents with `round`
sources:
  - title: Primitive type f64
    url: https://doc.rust-lang.org/std/primitive.f64.html
  - title: The Rust Reference, Numeric types
    url: https://doc.rust-lang.org/reference/types/numeric.html#floating-point-types
  - title: The Floating-Point Guide
    url: https://floating-point-gui.de/
resources:
  - title: Floating Point Math
    url: https://0.30000000000000004.com/
    kind: article
    note: What 0.1 + 0.2 gives in dozens of programming languages, and the same reason behind every one.
  - title: Double-precision floating-point format (Wikipedia)
    url: https://en.wikipedia.org/wiki/Double-precision_floating-point_format
    kind: article
    note: "The exact layout of an `f64`'s 64 bits, with worked examples of the exponent and the fraction."
---

## A sum that looks wrong

A shopping app adds a 0.10 bag to a 0.20 bag and shows a total of 0.30000000000000004. A spreadsheet says two
numbers that both display as 0.3 are not equal. Neither is a bug in the app or the spreadsheet: it happens in
nearly every programming language, Rust included, and [[values-and-types]] warned that `f64` is not exact. This
lesson shows where the extra 0.00000000000000004 comes from, using what you know about binary from
the lesson on binary and hexadecimal.

## Fractions in binary

In decimal, the places after the point are worth tenths, hundredths and thousandths: 0.375 is 3 tenths,
7 hundredths and 5 thousandths. Binary works the same way, with halves, quarters and eighths, each place worth
half the one to its left:

```text
place value:   1/2   1/4   1/8   1/16
binary 0.1      1                         = 1/2        = 0.5
binary 0.01     0     1                   = 1/4        = 0.25
binary 0.11     1     1                   = 1/2 + 1/4  = 0.75
binary 0.011    0     1     1             = 1/4 + 1/8  = 0.375
```

Some fractions never end. You know one in decimal: 1/3 is 0.3333..., with threes forever, because no number of
tenths, hundredths and thousandths adds up to exactly a third. In binary, the fraction that never ends is one you
use all the time: **1/10**. To write a decimal fraction in binary, double it again and again; each time, the
whole-number part is the next binary digit, and you carry on with what is after the point:

```text
0.1 × 2 = 0.2    digit 0
0.2 × 2 = 0.4    digit 0
0.4 × 2 = 0.8    digit 0
0.8 × 2 = 1.6    digit 1   carry on with 0.6
0.6 × 2 = 1.2    digit 1   carry on with 0.2
0.2 × 2 = 0.4    digit 0   ... this is the second line again
```

The 0.2 came back, so the digits repeat forever: 0.1 in binary is 0.000110011001100110011... A computer has only
so many bits for a number, so it keeps as many digits as fit and **rounds** the rest away, the way you would
write 1/3 as 0.333333 and accept a tiny error.

## Floating point

Rust's `f64` keeps a decimal number in 64 bits, as **floating point**: a sign, a set of digits, and a separate
number, the **exponent**, that says where the point goes. It is the binary version of writing 6.02 × 10²³ instead
of 602 followed by 21 zeros: the point "floats" to wherever the digits need it. An `f64` keeps 53 binary digits,
which is about 15 to 17 decimal digits. That is its **precision**: how many digits it keeps, wherever the point is.

Make a project for this lesson and look at what is really stored. `{:.20}` prints twenty decimal places, the
decimal places from [[values-and-types]]:

```console runnable
$ cd ~/lab/how-computers-store-data
$ cargo new floats
    Creating binary (application) `floats` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd floats
```

```rust
fn main() {
    println!("{:.20}", 0.1);
    println!("{:.20}", 0.2);
    println!("{:.20}", 0.3);
    println!("{:.20}", 0.1 + 0.2);
}
```

```console runnable
$ cargo run
   Compiling floats v0.1.0 (/home/learner/lab/how-computers-store-data/floats)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/floats`
0.10000000000000000555
0.20000000000000001110
0.29999999999999998890
0.30000000000000004441
```

None of the three numbers you typed is stored exactly. 0.1 and 0.2 were rounded up a tiny bit, and 0.3 was rounded
down a tiny bit. Add the first two and their errors add up too, landing on a different `f64` from the one 0.3
became. Here is the same sum printed the normal way, and compared with `==`:

```rust
fn main() {
    let total = 0.1 + 0.2;
    println!("{total}");
    println!("{}", total == 0.3);
}
```

```console runnable
$ cargo run
   Compiling floats v0.1.0 (/home/learner/lab/how-computers-store-data/floats)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/floats`
0.30000000000000004
false
```

`{}` prints the fewest digits that still tell this `f64` apart from every other one. Since the total is not the
`f64` closest to 0.3, it needs all those digits, and `==`, which asks "exactly the same bits?", says `false`.

### What the 64 bits hold

The method `to_bits` gives an `f64`'s 64 bits as a whole number, so `{:064b}` can print them:

```rust
fn main() {
    let tenth: f64 = 0.1;
    println!("{:064b}", tenth.to_bits());
    let three_quarters: f64 = 0.75;
    println!("{:064b}", three_quarters.to_bits());
}
```

```console runnable
$ cargo run
   Compiling floats v0.1.0 (/home/learner/lab/how-computers-store-data/floats)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/floats`
0011111110111001100110011001100110011001100110011001100110011010
0011111111101000000000000000000000000000000000000000000000000000
```

Split into its three parts, the first line is:

```text
sign  exponent      fraction (52 bits)
0     01111111011   1001100110011001100110011001100110011001100110011010
```

- The **sign** bit is 0, for plus.
- The **exponent**, 11 bits, says where the point goes: here, four places to the left, because 0.1 is
  1.6 × 2⁻⁴, which is 1.6 halved four times (1.6 ÷ 16). It is stored with 1023 added, so it is never
  negative: `01111111011` is 1019, and 1019 - 1023 is -4.
- The **fraction** is the binary digits of 1.6 after its leading 1: `1001` repeated, until the bits run out. The
  last digits read `1010` instead of `1001` because the repeating tail was rounded up.

The second line is 0.75, which is 1.5 × 2⁻¹. Its fraction is a single 1 and then zeros: 0.75 is 1/2 + 1/4, it
ends, and nothing had to be rounded.

### Sometimes it is exact

So decimals are not always wrong. A number that is a sum of halves, quarters, eighths and so on, with not too many
digits, is stored exactly, and sums of such numbers are exact too:

```rust
fn main() {
    println!("{}", 0.5 + 0.25);
    println!("{}", 0.5 + 0.25 == 0.75);
    println!("{:.20}", 0.75);
}
```

```console runnable
$ cargo run
   Compiling floats v0.1.0 (/home/learner/lab/how-computers-store-data/floats)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/floats`
0.75
true
0.75000000000000000000
```

You cannot tell by looking at the decimal whether a number ends in binary, though, so treat every `f64` as
approximate.

## Small errors add up

One rounding error is tiny. A loop repeats it. This program pours 0.1 litres at a time into a jug until it holds
1 litre:

```rust
fn main() {
    let mut total = 0.0;
    let mut pours = 0;
    while total < 1.0 {
        total = total + 0.1;
        pours = pours + 1;
        println!("after pour {pours}: {total}");
    }
}
```

```console runnable
$ cargo run
   Compiling floats v0.1.0 (/home/learner/lab/how-computers-store-data/floats)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/floats`
after pour 1: 0.1
after pour 2: 0.2
after pour 3: 0.30000000000000004
after pour 4: 0.4
after pour 5: 0.5
after pour 6: 0.6
after pour 7: 0.7
after pour 8: 0.7999999999999999
after pour 9: 0.8999999999999999
after pour 10: 0.9999999999999999
after pour 11: 1.0999999999999999
```

After ten pours the total is just under 1, so `total < 1.0` is still `true` and the loop pours an eleventh time:
an off-by-one error, as in [[repetition]], caused by rounding. Had the condition been `total != 1.0`, the total
would have stepped over 1 and the loop would never have stopped.

## Comparing decimals safely

Since two calculations that should agree can differ in the last digits, compare decimals by asking whether they
are **close enough**: whether the difference between them is smaller than a **tolerance** you choose.

```rust
fn main() {
    let total: f64 = 0.1 + 0.2;
    let difference = 0.3 - total;
    println!("difference: {difference}");
    println!("size of the difference: {}", difference.abs());
    println!("close enough: {}", difference.abs() < 1e-9);
}
```

```console runnable
$ cargo run
   Compiling floats v0.1.0 (/home/learner/lab/how-computers-store-data/floats)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/floats`
difference: -0.00000000000000005551115123125783
size of the difference: 0.00000000000000005551115123125783
close enough: true
```

- The difference is negative here, since `total` is a little more than 0.3. The method `abs` gives the
  **absolute value**: the size of a number without its sign, so it does not matter which one you subtract from.
- `1e-9` is **scientific notation**: 1 × 10⁻⁹, which is 0.000000001. You can write `2.5e3` for 2500 too.
- A tolerance of `1e-9` suits numbers around 1. Pick one that fits your numbers: for temperatures, a
  hundredth of a degree might be close enough.
- `total` has its type written, `f64`. Without it, Rust has not yet decided between `f32` and `f64` when it
  meets `abs`, and stops with error E0689, as the mistakes below show.

### A value that equals nothing: NaN

[[expressions-and-operators]] showed that 0.0 divided by 0.0 gives `NaN`, "not a number". It has its own pattern
of bits in an `f64`, and it follows one rule no number does: **NaN is not equal to anything, not even itself, and
it is neither bigger nor smaller than anything**. The average of a thermometer log with no readings shows it:

```rust
fn main() {
    let total: f64 = 0.0;
    let count: f64 = 0.0;
    let average = total / count;
    println!("average: {average}");
    println!("{}", average == average);
    println!("{}", average < 1.0);
    println!("{}", average >= 1.0);
    println!("{}", average.is_nan());
}
```

```console runnable
$ cargo run
   Compiling floats v0.1.0 (/home/learner/lab/how-computers-store-data/floats)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/floats`
average: NaN
false
false
false
true
```

`average == average` is `false`, and NaN is neither less than 1 nor at least 1. So `==` cannot find a NaN; the
method `is_nan` asks the question directly. Because of NaN, decimals cannot always be put in order, which you will
run into again in [[functions-as-values]].

## Money is counted in cents

For money, "close enough" is not good enough: a bank's books must add up to the cent. So programs that handle
money keep it as a whole number of the smallest unit, cents, in an integer type, where every value is exact:

```rust
fn main() {
    let price_cents = 10 + 20;
    println!("{price_cents} cents");
    println!("{}", price_cents == 30);
    println!("{}.{:02} euros", price_cents / 100, price_cents % 100);
}
```

```console runnable
$ cargo run
   Compiling floats v0.1.0 (/home/learner/lab/how-computers-store-data/floats)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/floats`
30 cents
true
0.30 euros
```

To print it for people, divide by 100 for the euros and take the remainder for the cents, padded to two digits
with `{:02}`. When a price arrives as a decimal, turn it into cents once, carefully:

```rust
fn main() {
    let price: f64 = 1.15;
    let cents = price * 100.0;
    println!("{cents}");
    println!("{}", cents as i64);
    println!("{}", cents.round() as i64);
}
```

```console runnable
$ cargo run
   Compiling floats v0.1.0 (/home/learner/lab/how-computers-store-data/floats)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/floats`
114.99999999999999
114
115
```

`1.15 * 100.0` lands just below 115. `as i64` turns a decimal into a whole number by cutting off everything after
the point, so it gives 114, a cent short. The method `round` first goes to the nearest whole number, 115.0, and then
`as i64` has nothing to cut.

## `f32` and `f64`

Rust has a smaller floating-point type, `f32`, with 32 bits and 24 binary digits of precision, about 7 decimal
digits. Both run out of digits eventually:

```rust
fn main() {
    let small: f32 = 0.1;
    let big: f64 = 0.1;
    println!("{:.20}", small);
    println!("{:.20}", big);
    let count: f32 = 16_777_217.0;
    println!("{count}");
    let huge: f64 = 9_007_199_254_740_993.0;
    println!("{huge}");
}
```

```console runnable
$ cargo run
   Compiling floats v0.1.0 (/home/learner/lab/how-computers-store-data/floats)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/floats`
0.10000000149011611938
0.10000000000000000555
16777216
9007199254740992
```

An `f32` gets 0.1 wrong from the ninth decimal place, an `f64` from the eighteenth. 16,777,217 is 2²⁴ + 1, one binary
digit too many for an `f32`, so it is stored as the nearest number it can hold, 16,777,216. An `f64` has the same problem
past 2⁵³. Use `f64` unless you have millions of numbers and need to save memory, and never use either for money or
for counting.

## Check yourself

````quiz
id: exact-quarters
question: |
  What does this line print?

  ```rust
  println!("{}", 0.5 + 0.25 == 0.75);
  ```
options:
  - text: "`true`"
    correct: true
  - text: "`false`"
    why: "0.5, 0.25 and 0.75 are a half, a quarter and three quarters: binary fractions that end, so nothing is rounded."
  - text: "`0.75`"
    why: "`==` asks a question, so the line prints `true` or `false`."
explain: "Only fractions that never end in binary, like 0.1, are rounded. Halves and quarters are stored exactly."
````

````quiz
id: three-tenths
question: |
  What does this program print?

  ```rust
  fn main() {
      let x: f64 = 0.1 * 3.0;
      println!("{x}");
  }
  ```
options:
  - text: "`0.30000000000000004`"
    correct: true
  - text: "`0.3`"
    why: "0.1 is stored a little too big, and multiplying by 3 makes the error three times as big."
  - text: "`0.29999999999999998890`"
    why: "That is how 0.3 itself is stored, printed with `{:.20}`. The product is a different `f64`."
explain: "The product lands on the same `f64` as 0.1 + 0.2, which is not the one closest to 0.3."
````

````quiz
id: pour-to-eight-tenths
question: |
  What does this program print?

  ```rust
  fn main() {
      let mut total = 0.0;
      let mut pours = 0;
      while total < 0.8 {
          total = total + 0.1;
          pours = pours + 1;
      }
      println!("{pours} pours, total {total}");
  }
  ```
options:
  - text: "`9 pours, total 0.8999999999999999`"
    correct: true
  - text: "`8 pours, total 0.8`"
    why: "After eight pours the total is 0.7999999999999999, just under 0.8, so the loop goes round once more."
  - text: "`8 pours, total 0.7999999999999999`"
    why: "0.7999999999999999 is still less than 0.8, so the loop does not stop there."
explain: "The lesson's run shows the totals: pour 8 gives 0.7999999999999999, and pour 9 gives 0.8999999999999999."
````

````quiz
id: truncated-cents
question: |
  What does this program print?

  ```rust
  fn main() {
      let a: f64 = 0.1 + 0.7;
      println!("{a}");
      println!("{}", (a * 10.0) as i64);
  }
  ```
options:
  - text: "`0.7999999999999999`, then `7`"
    correct: true
  - text: "`0.8`, then `8`"
    why: "The two rounding errors leave the sum just below 0.8, and `as i64` cuts off the decimals instead of rounding."
  - text: "`0.7999999999999999`, then `8`"
    why: "`as i64` cuts toward zero: 7.999999999999999 becomes 7. `.round()` would give 8."
explain: "Round first, `(a * 10.0).round() as i64`, whenever a decimal becomes a whole number."
````

````quiz
id: third-times-three
question: |
  What does this program print?

  ```rust
  fn main() {
      let third: f64 = 1.0 / 3.0;
      println!("{third}");
      println!("{}", third * 3.0 == 1.0);
  }
  ```
options:
  - text: "`0.3333333333333333`, then `true`"
    correct: true
  - text: "`0.3333333333333333`, then `false`"
    why: "A good guess, but here the rounding of the multiplication happens to undo the rounding of the division."
  - text: "`0.333...` forever"
    why: "An `f64` keeps only about 16 decimal digits, so the printing stops there."
explain: "Rounding errors can cancel as well as add up. Since you cannot tell which ahead of time, never use `==` on decimals either way."
````

```quiz
id: money-type
question: An online shop stores prices and adds them up. What should it store a price of 4.35 as?
options:
  - text: "The whole number `435`, in cents, in an integer type"
    correct: true
  - text: "`4.35` in an `f64`"
    why: "4.35 is rounded when it is stored, and the errors add up across a basket of items."
  - text: "`4.35` in an `f32`"
    why: "An `f32` keeps even fewer digits than an `f64`."
explain: "Integers are exact. Print `435` as `4.35` with `/ 100` and `% 100` only when people read it."
```

````mistakes Mistakes beginners make here
- **`==` between decimals.** It builds and runs, and gives `false` for numbers that print the same to a few
  places. Compare with a tolerance: `(a - b).abs() < 1e-9`.
- **A whole number where a decimal is expected.**
  ```text
  error[E0308]: mismatched types
  2 |     let price: f64 = 3;
    |                ---   ^ expected `f64`, found integer
  help: use a float literal
  2 |     let price: f64 = 3.0;
  ```
  Multiplying an `f64` by `2` is the same mistake, ``error[E0277]: cannot multiply `f64` by `{integer}` ``,
  and rustc ends its long message with ``help: consider using a floating-point literal by writing it with `.0` ``.
- **Calling a method on a decimal with no type yet.** `let total = 0.1 + 0.2;` and then `total.abs()` gives
  ```text
  error[E0689]: can't call method `abs` on ambiguous numeric type `{float}`
  help: you must specify a type for this binding, like `f32`
  ```
  Write `let total: f64 = 0.1 + 0.2;`.
- **`as i64` to turn a decimal into a whole number.** It cuts off the decimals, so 114.99999999999999 becomes
  114. Use `.round()` first.
- **A loop that waits for a decimal to equal a value exactly.** `while total != 1.0` steps over 1 and never
  stops. Count in whole numbers, or compare with `<`, and expect the last step to be a little off.
````

## Practice

The **Prepare the sandbox for this task** button makes each task's project in
`~/lab/how-computers-store-data`, if it is not there already. **Open in the editor** opens it in VS Code.

```task
id: fix-jug
title: Count the cups
goal: |
  `~/lab/how-computers-store-data/jug` fills a 2 litre jug with a 0.2 litre cup and counts the cups, but it says `11 cups fill the jug`, because the decimal total after ten cups is 1.9999999999999998. Fix it so that it prints `10 cups fill the jug`, with no warnings. The safest fix counts in whole units instead of decimals: keep the amount in decilitres (tenths of a litre), so the jug is 20 and each cup is 2.
hints:
  - "`let mut decilitres = 0;`, `while decilitres < 20`, and `decilitres = decilitres + 2;`. Whole numbers are exact."
  - "Remove the `litres` variable once nothing uses it, or rustc warns about it."
folder: /home/learner/lab/how-computers-store-data/jug
setup: |
  @include shared/decimals-in-binary.sh
checks:
  - name: The program counts 10 cups
    run: sy-run /home/learner/lab/how-computers-store-data/jug
    expect: 10 cups fill the jug
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/how-computers-store-data/jug
    expect: no warnings
solution: |
  cd /home/learner/lab/how-computers-store-data/jug
  cat > src/main.rs <<'RS'
  fn main() {
      // fill a 2 litre jug with a 0.2 litre cup, and count the cups, in decilitres so the sums are exact
      let mut decilitres = 0;
      let mut cups = 0;
      while decilitres < 20 {
          decilitres = decilitres + 2;
          cups = cups + 1;
      }
      println!("{cups} cups fill the jug");
  }
  RS
  cargo run
```

```task
id: till-in-cents
title: A till that counts cents
goal: |
  `~/lab/how-computers-store-data/till` checks whether a customer paid for a 2.30 coffee with coins of 2.00, 0.20 and 0.10. They did, but it prints `change due: 0.0000000000000004440892098500626`. Change it to keep every amount in whole cents, as integers, so that it prints `paid in full`, with no warnings. Keep the three branches, so that it would still say `change due:` or `still owed:` with a number of cents for other amounts. The checks look for decimal numbers such as `2.3` in the code of `src/main.rs`, leaving out comments, and expect none.
hints:
  - "2.30 is 230 cents, and the coins are 200, 20 and 10."
  - "`let price = 230;` and `let paid = 200 + 20 + 10;`. With integers, `==` is exact."
folder: /home/learner/lab/how-computers-store-data/till
setup: |
  @include shared/decimals-in-binary.sh
checks:
  - name: The program says the coffee is paid in full
    run: sy-run /home/learner/lab/how-computers-store-data/till
    expect: paid in full
  - name: The code in src/main.rs has no decimal numbers
    run: sed 's|//.*||' /home/learner/lab/how-computers-store-data/till/src/main.rs | grep -c -E '[0-9]\.[0-9]'
    expect: "0"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/how-computers-store-data/till
    expect: no warnings
solution: |
  cd /home/learner/lab/how-computers-store-data/till
  cat > src/main.rs <<'RS'
  fn main() {
      // a coffee costs 230 cents, and the customer pays with coins of 200, 20 and 10 cents
      let price = 230;
      let paid = 200 + 20 + 10;
      if paid == price {
          println!("paid in full");
      } else if paid > price {
          println!("change due: {} cents", paid - price);
      } else {
          println!("still owed: {} cents", price - paid);
      }
  }
  RS
  cargo run
```

```task
id: finish-to-cents
title: From euros to cents
goal: |
  In `~/lab/how-computers-store-data/cents`, finish `to_cents`: it gets a price in euros as an `f64` and returns the whole number of cents nearest to it, as an `i64`. Multiplying by 100 is not enough, because the result can land just below the whole number, and `as i64` cuts the rest off. When it is right, the program prints `1.15 euros is 115 cents`, `0.29 euros is 29 cents`, `19.99 euros is 1999 cents`, `4.35 euros is 435 cents` and `0.07 euros is 7 cents`, one per line, with no warnings.
hints:
  - "`euros * 100.0` is the number of cents, give or take a rounding error."
  - "`(euros * 100.0).round() as i64` goes to the nearest whole number first, then converts it."
folder: /home/learner/lab/how-computers-store-data/cents
setup: |
  @include shared/decimals-in-binary.sh
checks:
  - name: The program prints the right number of cents for each price
    run: sy-run /home/learner/lab/how-computers-store-data/cents
    expect: |-
      1.15 euros is 115 cents
      0.29 euros is 29 cents
      19.99 euros is 1999 cents
      4.35 euros is 435 cents
      0.07 euros is 7 cents
  - name: The placeholder todo!() is gone
    run: grep -c 'todo!' /home/learner/lab/how-computers-store-data/cents/src/main.rs
    expect: "0"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/how-computers-store-data/cents
    expect: no warnings
solution: |
  cd /home/learner/lab/how-computers-store-data/cents
  cat > src/main.rs <<'RS'
  fn main() {
      show(1.15);
      show(0.29);
      show(19.99);
      show(4.35);
      show(0.07);
  }

  fn show(euros: f64) {
      println!("{euros} euros is {} cents", to_cents(euros));
  }

  // the whole number of cents nearest to this price
  fn to_cents(euros: f64) -> i64 {
      (euros * 100.0).round() as i64
  }
  RS
  cargo run
```

## Words from this lesson

- **binary fraction**: a fraction written with halves, quarters, eighths and so on, such as 0.11 for 3/4.
- **round**: replace a number by the nearest one that fits, dropping the digits there is no room for.
- **floating point**: storing a decimal as a sign, a set of binary digits and an exponent that places the point.
- **exponent**: the part of a floating-point number that says where the point goes.
- **precision**: how many digits a type keeps: about 16 decimal digits for `f64`, about 7 for `f32`.
- **`f32`**: the 32-bit floating-point type, smaller and less precise than `f64`.
- **tolerance**: how far apart two decimals may be and still count as equal.
- **absolute value**: a number's size without its sign; the method `abs`.
- **NaN**: "not a number", the `f64` value of 0.0 / 0.0, equal to nothing, itself included; test it with `is_nan`.
- **scientific notation**: writing a number as digits times a power of ten, as in `1e-9` for 0.000000001.
- **`round`**: the method that goes to the nearest whole number, as in `(1.15 * 100.0).round()`.
