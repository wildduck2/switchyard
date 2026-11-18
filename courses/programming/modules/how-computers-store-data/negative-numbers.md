---
id: negative-numbers
title: Integer sizes and negative numbers
summary: "Bits have no minus sign, so a computer stores negative whole numbers with a trick called two's complement: the top bit counts as a large negative amount. That one rule explains why an i8 stops at 127, why -1 is all ones, and why a number that overflows comes back at the other end."
minutes: 30
objectives:
  - Name Rust's integer types by size and sign, and give each one's range
  - Read and write 8-bit two's complement by hand, and explain why an i8 stops at 127
  - Negate a number by flipping its bits and adding one
  - Predict what `as` and `wrapping_add` do to a number's bits
sources:
  - title: The Rust Reference, Numeric types
    url: https://doc.rust-lang.org/reference/types/numeric.html
  - title: The Rust Reference, Type cast expressions
    url: https://doc.rust-lang.org/reference/expressions/operator-expr.html#type-cast-expressions
  - title: Primitive type i8
    url: https://doc.rust-lang.org/std/primitive.i8.html
resources:
  - title: Two's complement (Wikipedia)
    url: https://en.wikipedia.org/wiki/Two%27s_complement
    kind: article
    note: The same rule for any number of bits, with the history of the other ways computers once stored a sign.
  - title: Rust by Example, Casting
    url: https://doc.rust-lang.org/rust-by-example/types/cast.html
    kind: guide
    note: "More `as` conversions between integer types, with what each one does to the value."
  - title: Error code E0600
    url: https://doc.rust-lang.org/error_codes/E0600.html
    kind: reference
    note: "The error for putting a minus sign on an unsigned number such as a `u8`."
---

## Where does the minus sign go?

A freezer holds food at -18 °C. A bank account that is overdrawn by 45 has a balance of -45. You have been
writing negative numbers since [[values-and-types]], and Rust stored them without a word. But the first lesson of this module
said that memory holds only 0s and 1s, and a minus sign is neither. This lesson shows the trick every modern
computer uses, and what it explains about the integer types you already know.

## Signed and unsigned

Rust's whole-number types come in two families. The `u` types (`u8`, `u16`, `u32`, `u64`, `u128`) are
**unsigned**: they have no sign, so they never go below 0, and all their patterns are spent on 0 and up. The
`i` types (`i8`, `i16`, `i32`, `i64`, `i128`) are **signed**: they hold negative numbers too. The number in
the name is always the number of bits. Make a project for this lesson and print the signed ranges:

```console runnable
$ cd ~/lab/how-computers-store-data
$ cargo new signed
    Creating binary (application) `signed` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd signed
```

```rust
fn main() {
    println!("i8   {} to {}", i8::MIN, i8::MAX);
    println!("i16  {} to {}", i16::MIN, i16::MAX);
    println!("i32  {} to {}", i32::MIN, i32::MAX);
    println!("i64  {} to {}", i64::MIN, i64::MAX);
    println!("i128 {} to {}", i128::MIN, i128::MAX);
}
```

```console runnable
$ cargo run
   Compiling signed v0.1.0 (/home/learner/lab/how-computers-store-data/signed)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/signed`
i8   -128 to 127
i16  -32768 to 32767
i32  -2147483648 to 2147483647
i64  -9223372036854775808 to 9223372036854775807
i128 -170141183460469231731687303715884105728 to 170141183460469231731687303715884105727
```

An `i8` has the same 256 patterns as a `u8`, but it spends half of them on negative numbers: -128 to 127
instead of 0 to 255. Two things stand out. There is one more negative number than positive (-128, but only up
to 127), and the limits are powers of two again: 128 is 2⁷. The rest of the lesson shows where both come from.

There are also `isize` and `usize`, whose size is the size of a memory address on the machine running the
program: 64 bits here. An address is the number the machine uses to find a place in its memory, which the last
lesson of this module shows. You will use `usize` for counting and positions in [[lists]].

## Two's complement

The obvious idea is to give up one bit for the sign: 0 for plus, 1 for minus, and the other seven bits for the
size. Early computers tried it, and it has two problems: there are two zeros (`00000000` and `10000000`, plus
zero and minus zero), and adding a negative number to a positive one needs its own extra circuit.

Every computer today uses **two's complement** instead. The rule is one sentence: **the top bit's place value is
negative.** For eight bits, the top place is worth -128 instead of +128, and the other places are as before:

```text
place value:  -128   64   32   16    8    4    2    1
                 0    0    0    0    0    1    0    1     4 + 1                    =    5
                 1    0    0    0    0    0    0    0     -128                     = -128
                 1    1    1    1    1    0    1    1     -128 + 64+32+16+8+2+1    =   -5
                 1    1    1    1    1    1    1    1     -128 + 127               =   -1
                 0    1    1    1    1    1    1    1     64+32+16+8+4+2+1         =  127
```

Now you can see the range. With the top bit 0, the other seven bits make 0 to 127. With the top bit 1, you start
at -128 and the other seven add 0 to 127 back, giving -128 to -1. That is 128 negative numbers and 128 others,
one of which is 0, so the positive side stops at 127. The same rule, for n bits, gives -2ⁿ⁻¹ to 2ⁿ⁻¹ - 1.

Think of a car's mileage counter running backwards: from `000000` one more step back shows `999999`. In two's
complement, one step back from `00000000` is `11111111`, and that pattern means -1. Rust's `{:08b}` prints the
bits of a signed number exactly as they are stored, so you can watch it:

```rust
fn main() {
    for number in -4_i8..=4 {
        println!("{number:>4}  {number:08b}");
    }
    println!("{:>4}  {:08b}", i8::MIN, i8::MIN);
    println!("{:>4}  {:08b}", i8::MAX, i8::MAX);
}
```

```console runnable
$ cargo run
   Compiling signed v0.1.0 (/home/learner/lab/how-computers-store-data/signed)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/signed`
  -4  11111100
  -3  11111101
  -2  11111110
  -1  11111111
   0  00000000
   1  00000001
   2  00000010
   3  00000011
   4  00000100
-128  10000000
 127  01111111
```

`-4_i8..=4` is a range of `i8` values, since the first number has the type on it. Counting up from -4 to -1,
the bits count up from `11111100` to `11111111`, and one more step rolls over to `00000000`, exactly like the
mileage counter.

```figure how-computers-store-data-number-wheel
Adding one steps clockwise: from -1, all ones, it rolls over to 0 at the top, and from 127 at the bottom it wraps round to -128.
```

### Negating: flip every bit and add one

To find the bits of -5 from the bits of 5, **flip every bit (0 becomes 1, 1 becomes 0), then add one**:

```text
 5            00000101
flip          11111010
add one       11111011    = -5
```

Why it works: a number plus its flipped self is always `11111111`, which is -1. So the flipped number is -1 - x,
and adding one gives -x. And here is the reason computers use this scheme at all: ordinary adding just works.
Add 5 and -5 the way you add in school, carrying ones, and the carry runs off the left end of the byte, leaving
`00000000`:

```rust
fn main() {
    let five: i8 = 5;
    let minus_five: i8 = -5;
    println!(" 5 is {five:08b}");
    println!("-5 is {minus_five:08b}");
    println!("{}", minus_five + five);
}
```

```console runnable
$ cargo run
   Compiling signed v0.1.0 (/home/learner/lab/how-computers-store-data/signed)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/signed`
 5 is 00000101
-5 is 11111011
0
```

Rust can do the flip for you. `!`, the "not" from [[expressions-and-operators]], flips a `bool`, and in front of
a whole number it flips every bit:

```rust
fn main() {
    let five: i8 = 5;
    println!("{five:08b} is {five}");
    println!("{:08b} is {}", !five, !five);
    println!("{}", !five + 1);
    let temperature = 25;
    println!("{}", !temperature);
}
```

```console runnable
$ cargo run
   Compiling signed v0.1.0 (/home/learner/lab/how-computers-store-data/signed)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/signed`
00000101 is 5
11111010 is -6
-5
-26
```

`!five` is the flipped bits, `11111010`, which is -1 - 5 = -6, and adding one gives -5. The last line is the
surprise from [[expressions-and-operators]], where `!temperature > 30` was `false` for a temperature of 25: `!25`
is -1 - 25 = -26, and -26 is not greater than 30.

## Same bits, another type: `as`

Since a `u8` and an `i8` are both one byte, the same eight bits can be read either way. `as`, the cast from
[[expressions-and-operators]], converts a value to another number type: write the value, `as`, and the type.
Between two types of the same size, it keeps the bits exactly as they are and reads them with the other type's
rule:

```rust
fn main() {
    let byte: u8 = 200;
    let same_bits = byte as i8;
    println!("{byte} as an i8 is {same_bits}");
    println!("{byte:08b}");
    println!("{same_bits:08b}");
    let minus_one: i8 = -1;
    println!("{minus_one} as a u8 is {}", minus_one as u8);
}
```

```console runnable
$ cargo run
   Compiling signed v0.1.0 (/home/learner/lab/how-computers-store-data/signed)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/signed`
200 as an i8 is -56
11001000
11001000
-1 as a u8 is 255
```

`11001000` is 128 + 64 + 8 = 200 as unsigned, and -128 + 64 + 8 = -56 as signed. Nothing changed in memory; only
the rule for reading it did. To a bigger type, `as` keeps the value: `byte as i16` is 200. To a smaller type it
keeps only the lowest bits, which the mistakes below show can surprise you.

## Overflow, and why it wraps

[[expressions-and-operators]] showed that a debug build stops with a panic when a result does not fit its type.
Two's complement explains what the machine itself would have done. `127` is `01111111`, and adding 1 carries all
the way into the top bit, giving `10000000`, which is -128. The number **wraps around** from the top of the range
to the bottom. The method `wrapping_add`, which you met there too, adds and wraps on purpose, without a panic:

```rust
fn main() {
    let top: i8 = 127;
    println!("{top:08b} is {top}");
    let wrapped = top.wrapping_add(1);
    println!("{wrapped:08b} is {wrapped}");
}
```

```console runnable
$ cargo run
   Compiling signed v0.1.0 (/home/learner/lab/how-computers-store-data/signed)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/signed`
01111111 is 127
10000000 is -128
```

A score that jumps from 127 to -128 is a bug that is hard to find, which is why Rust stops the program instead,
when you have not asked for wrapping:

```rust
fn main() {
    let mut score: i8 = 0;
    for round in 1..=5 {
        score = score + 30;
        println!("after round {round}: {score}");
    }
}
```

```console runnable
$ cargo run
   Compiling signed v0.1.0 (/home/learner/lab/how-computers-store-data/signed)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/signed`
after round 1: 30
after round 2: 60
after round 3: 90
after round 4: 120

thread 'main' (35745) panicked at src/main.rs:4:17:
attempt to add with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

120 + 30 is 150, past 127. The fix is not to wrap but to pick a type with room.

### Picking a type

| What it holds | A good type | Why |
| --- | --- | --- |
| a count that is never negative and small: seats on a bus, a percentage | `u8` | 0 to 255, one byte |
| a temperature in whole degrees | `i8` or `i16` | it can go below zero |
| a score or a balance that can go negative | `i32` or `i64` | room both ways |
| money in cents for a business | `i64` | ±9 quintillion cents is enough for anyone |
| a whole number when you have no reason to choose | `i32` | Rust's default for a plain number |

Choose by the range the value can really take, then add room. Memory is cheap; a wrong total is not.

## Check yourself

````quiz
id: minus-two-bits
question: |
  What does this program print?

  ```rust
  fn main() {
      let n: i8 = -2;
      println!("{n:08b}");
  }
  ```
options:
  - text: "`11111110`"
    correct: true
  - text: "`10000010`"
    why: "That is a sign bit and the size 2, the idea computers gave up. In two's complement `10000010` is -128 + 2 = -126."
  - text: "`-0000010`"
    why: "`{:b}` prints the stored bits, and bits have no minus sign."
  - text: "`00000010`"
    why: "That is +2. The minus has to show up in the bits somewhere."
explain: "Flip 2, `00000010`, to `11111101`, and add one: `11111110`. Check: -128 + 126 = -2."
````

````quiz
id: two-fifty-as-i8
question: |
  What does this line print?

  ```rust
  println!("{}", 250_u8 as i8);
  ```
options:
  - text: "`-6`"
    correct: true
  - text: "`250`"
    why: "An `i8` cannot hold 250. `as` keeps the bits and reads them with the top bit worth -128."
  - text: "`127`"
    why: "`as` between integers never stops at the limit. It keeps the bits."
  - text: "It does not build"
    why: "`as` between integer types always builds, even when the value changes."
explain: "250 is 256 - 6, so its eight bits read as signed are -6: `11111010` is -128 + 122."
````

````quiz
id: wrap-by-two
question: |
  What does this program print?

  ```rust
  fn main() {
      let top: i8 = 127;
      println!("{}", top.wrapping_add(2));
  }
  ```
options:
  - text: "`-127`"
    correct: true
  - text: "`-128`"
    why: "That is one step past 127. Two steps go one further, to -127."
  - text: "`129`"
    why: "129 does not fit in an `i8`, so `wrapping_add` comes back round from the bottom."
  - text: "A panic, attempt to add with overflow"
    why: "Plain `+` would panic in a debug build. `wrapping_add` wraps on purpose."
explain: "127 + 1 wraps to -128, and one more is -127."
````

````quiz
id: widen-then-add
question: |
  What does this program print?

  ```rust
  fn main() {
      let t: i16 = i16::MAX;
      println!("{}", t as i32 + 1);
  }
  ```
options:
  - text: "`32768`"
    correct: true
  - text: "`-32768`"
    why: "That would be adding in 16 bits. `as i32` makes a 32-bit number first, which has room."
  - text: "A panic, attempt to add with overflow"
    why: "The addition happens in `i32`, whose largest value is over two thousand million."
explain: "`as` to a bigger type keeps the value, 32767, and the `+ 1` then happens in 32 bits."
````

```quiz
id: freezer-type
question: "A freezer log stores temperatures in whole degrees, from -40 to 50. Which is the smallest type that holds every one?"
options:
  - text: "`i8`"
    correct: true
  - text: "`u8`"
    why: "A `u8` cannot be negative, and -40 is."
  - text: "`i16`"
    why: "It works, but `i8` already covers -128 to 127 in half the memory."
  - text: "`u16`"
    why: "Unsigned again: no negative numbers at all."
explain: "-40 to 50 needs a sign and fits inside -128 to 127."
```

````mistakes Mistakes beginners make here
- **A negative number in an unsigned type.**
  ```text
  error[E0600]: cannot apply unary operator `-` to type `u8`
  2 |     let freezer: u8 = -18;
    |                       ^^^ cannot apply unary operator `-`
    = note: unsigned values cannot be negated
  ```
  Use a signed type: `let freezer: i8 = -18;`.
- **Forgetting the top of a signed range is one lower.** An `i8` stops at 127, not 128:
  ```text
  error: literal out of range for `i8`
  2 |     let level: i8 = 128;
    |                     ^^^
    = note: the literal `128` does not fit into the type `i8` whose range is `-128..=127`
    = help: consider using the type `u8` instead
  ```
- **Negating the lowest value.** -128 has no positive partner in an `i8`, so `-lowest` with
  `lowest` set to `i8::MIN` stops the build with `error: this arithmetic operation will overflow` and
  ``attempt to negate `i8::MIN`, which would overflow``.
- **Expecting `as` to a smaller type to keep the value.** It keeps the lowest bits and drops the rest,
  with no error and no warning. With `let visitors: i32 = 300;`, the 300 is `100101100` in binary, and
  `visitors as u8` keeps the last eight bits, `00101100`, which is 44. Only a number written straight into
  the cast, `300 as u8`, is caught, with ``error: literal out of range for `u8` ``.
- **Letting a running total outgrow its type.** It builds, and then stops when it runs with
  `attempt to add with overflow`, as the score above did. Pick the type by the largest total, not by
  the size of each step.
````

## Practice

The **Prepare the sandbox for this task** button makes each task's project in
`~/lab/how-computers-store-data`, if it is not there already. **Open in the editor** opens it in VS Code.

```task
id: scoreboard-type
title: A score with room to grow
goal: |
  `~/lab/how-computers-store-data/scoreboard` adds 30 points a round for five rounds, and stops with `attempt to add with overflow` after round 4. A score in this game can reach 1,000 and can drop below zero after a penalty. Change the type of `score` to the smallest signed type that holds -1,000 to 1,000, so that the program prints `after round 1: 30` up to `after round 5: 150`, one per line, with no warnings.
hints:
  - "An `i8` holds -128 to 127. Which signed type is next in size, and what is its range?"
  - "The type is in the line `let mut score: i8 = 0;`."
folder: /home/learner/lab/how-computers-store-data/scoreboard
setup: |
  @include shared/negative-numbers.sh
checks:
  - name: The program prints all five rounds
    run: sy-run /home/learner/lab/how-computers-store-data/scoreboard
    expect: |-
      after round 1: 30
      after round 2: 60
      after round 3: 90
      after round 4: 120
      after round 5: 150
  - name: score is an i16, the smallest signed type that holds -1000 to 1000
    run: |
      grep -c 'let mut score: i16' /home/learner/lab/how-computers-store-data/scoreboard/src/main.rs
    expect: "1"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/how-computers-store-data/scoreboard
    expect: no warnings
solution: |
  cd /home/learner/lab/how-computers-store-data/scoreboard
  cat > src/main.rs <<'RS'
  fn main() {
      // a game score: 30 points a round, and penalties can take it below zero
      let mut score: i16 = 0;
      for round in 1..=5 {
          score = score + 30;
          println!("after round {round}: {score}");
      }
  }
  RS
  cargo run
```

```task
id: read-signed-bits
title: Read two's complement by hand
goal: |
  In `~/lab/how-computers-store-data/signed_bits`, finish `signed_value`: it gets eight bits as a `u8` and returns what they mean in two's complement, as an `i16`. Work it out with arithmetic, without `as i8`, which would do it for you: the bits as a `u8` count the top bit as +128, and two's complement counts it as -128. When it is right, the program prints `00000101 means 5`, `01111111 means 127`, `10000000 means -128`, `11111011 means -5` and `11111111 means -1`, one per line, with no warnings.
hints:
  - "First turn the `u8` into an `i16` with `as i16`, so that subtracting cannot go below the `u8` range."
  - "If the value is 128 or more, its top bit is 1. Counting that bit as -128 instead of +128 takes 256 away."
  - "`if value >= 128 { value - 256 } else { value }` as the function's last expression."
folder: /home/learner/lab/how-computers-store-data/signed_bits
setup: |
  @include shared/negative-numbers.sh
checks:
  - name: The program prints the signed value of each pattern
    run: sy-run /home/learner/lab/how-computers-store-data/signed_bits
    expect: |-
      00000101 means 5
      01111111 means 127
      10000000 means -128
      11111011 means -5
      11111111 means -1
  - name: The placeholder is gone, and the bits are read without as i8
    run: |
      grep -c 'todo!' /home/learner/lab/how-computers-store-data/signed_bits/src/main.rs
      grep -c 'as i8' /home/learner/lab/how-computers-store-data/signed_bits/src/main.rs
    expect: |-
      0
      0
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/how-computers-store-data/signed_bits
    expect: no warnings
solution: |
  cd /home/learner/lab/how-computers-store-data/signed_bits
  cat > src/main.rs <<'RS'
  fn main() {
      show(0b0000_0101);
      show(0b0111_1111);
      show(0b1000_0000);
      show(0b1111_1011);
      show(0b1111_1111);
  }

  fn show(bits: u8) {
      println!("{bits:08b} means {}", signed_value(bits));
  }

  // what these 8 bits mean in two's complement, where the top bit is worth -128 instead of 128
  fn signed_value(bits: u8) -> i16 {
      let value = bits as i16;
      if value >= 128 { value - 256 } else { value }
  }
  RS
  cargo run
```

```task
id: negate-by-hand
title: Flip and add one
goal: |
  In `~/lab/how-computers-store-data/negate`, finish `negate`: it gets eight bits and returns the bits of minus that number, by the rule from this lesson, flip every bit and add one. `255 - bits` flips every bit, since 255 is `11111111`. Watch out for `00000000`: flipped it is `11111111`, and adding one does not fit in a `u8`, so use `wrapping_add(1)`, which wraps round to `00000000` the way the carry falls off the end. When it is right, the program prints `00000101 negated is 11111011`, `00000001 negated is 11111111`, `01100100 negated is 10011100`, `00000000 negated is 00000000` and `10000000 negated is 10000000`, with no warnings.
hints:
  - "`let flipped = 255 - bits;`"
  - "`flipped.wrapping_add(1)` as the last expression. A plain `flipped + 1` panics on `00000000`."
  - "The last line is -128: it has no positive partner in eight bits, so negating it gives -128 again."
folder: /home/learner/lab/how-computers-store-data/negate
setup: |
  @include shared/negative-numbers.sh
checks:
  - name: The program prints the negation of each pattern
    run: sy-run /home/learner/lab/how-computers-store-data/negate
    expect: |-
      00000101 negated is 11111011
      00000001 negated is 11111111
      01100100 negated is 10011100
      00000000 negated is 00000000
      10000000 negated is 10000000
  - name: The placeholder todo!() is gone
    run: grep -c 'todo!' /home/learner/lab/how-computers-store-data/negate/src/main.rs
    expect: "0"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/how-computers-store-data/negate
    expect: no warnings
solution: |
  cd /home/learner/lab/how-computers-store-data/negate
  cat > src/main.rs <<'RS'
  fn main() {
      show(0b0000_0101);
      show(0b0000_0001);
      show(0b0110_0100);
      show(0b0000_0000);
      show(0b1000_0000);
  }

  fn show(bits: u8) {
      println!("{bits:08b} negated is {:08b}", negate(bits));
  }

  // the bits of minus this number in two's complement: flip every bit, then add one
  fn negate(bits: u8) -> u8 {
      let flipped = 255 - bits;
      flipped.wrapping_add(1)
  }
  RS
  cargo run
```

## Words from this lesson

- **unsigned**: a type with no sign, holding only 0 and up, such as `u8` (0 to 255).
- **signed**: a type that holds negative numbers too, such as `i8` (-128 to 127).
- **two's complement**: storing signed numbers by making the top bit's place value negative, -128 in 8 bits.
- **negate**: turn a number into minus itself; in two's complement, flip every bit and add one.
- **`!` on a whole number**: flips every bit, so `!x` is -1 - x for a signed number.
- **`as`**: converts a value to another number type; between types of one size it keeps the bits.
- **wrap around**: go past one end of a type's range and come back at the other, like a mileage counter.
- **`wrapping_add`**: the method that adds and wraps around on purpose instead of panicking.
- **`isize` and `usize`**: integers as big as a memory address, 64 bits on this machine.
