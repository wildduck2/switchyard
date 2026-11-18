---
id: binary-and-hexadecimal
title: Binary and hexadecimal
summary: "Binary writes numbers with only the digits 0 and 1, the way the machine stores them, and hexadecimal writes the same bits four at a time, so a byte is always two digits. You convert between them and decimal by hand, then let Rust print and read all three."
minutes: 30
objectives:
  - Read a binary number by adding up its place values, and write a decimal number in binary by dividing by 2
  - Convert between binary and hexadecimal four bits at a time
  - Print a number in binary and hexadecimal with `{:b}`, `{:x}` and `{:X}`, and write it in code with `0b` and `0x`
sources:
  - title: Module std::fmt, Formatting traits
    url: https://doc.rust-lang.org/std/fmt/index.html#formatting-traits
  - title: The Rust Reference, Integer literals
    url: https://doc.rust-lang.org/reference/tokens.html#integer-literals
  - title: Rust by Example, Literals and operators
    url: https://doc.rust-lang.org/rust-by-example/primitives/literals.html
resources:
  - title: Hexadecimal (Wikipedia)
    url: https://en.wikipedia.org/wiki/Hexadecimal
    kind: article
    note: Where base 16 is used, with a conversion table and the other ways people have written it.
  - title: MDN, the hex-color type
    url: https://developer.mozilla.org/en-US/docs/Web/CSS/hex-color
    kind: reference
    note: "How web pages write a colour as `#RRGGBB`, the format this lesson's colour program takes apart."
---

## Numbers you have already seen in hexadecimal

If you have ever picked a colour for a web page or a slide, you have seen something like `#FF8800`. That is
orange, written as a number. Error messages on some computers say `0x80070005`, and a debugger shows memory
as rows like `e8 03 00 00`. All of these are numbers written in **hexadecimal**: with sixteen digits, 0 to 9
and then the letters A to F. It is the way programmers write the bits from the last lesson when there are too
many to read one by one. This lesson teaches you to read them, starting with how the bits themselves spell a
number.

## Place value

The way you already write numbers is called **decimal**, or **base 10**: ten digits, 0 to 9, where each place
is worth ten times the place to its right. The **base** is that number: how many digits there are, and so how
much more each place is worth than the one to its right. 472 means 4 hundreds, 7 tens and 2 ones:

```text
place value:  100   10    1
digit:          4    7    2     4×100 + 7×10 + 2×1 = 472
```

**Binary**, or **base 2**, works the same way with only two digits, 0 and 1, so each place is worth *two*
times the place to its right. The places are the powers of two:

```text
place value:  128   64   32   16    8    4    2    1
digit:          0    0    0    0    1    1    0    1     8 + 4 + 1 = 13
digit:          1    1    0    0    1    0    0    0     128 + 64 + 8 = 200
```

To read a binary number, add up the place values that have a 1 under them. `1101` is 8 + 4 + 1, which is 13.
`11001000` is 128 + 64 + 8, which is 200. These eight places are exactly one byte, which is why a byte stops
at 128 + 64 + 32 + 16 + 8 + 4 + 2 + 1 = 255.

### From decimal to binary

Going the other way, divide by 2 again and again and keep the **remainders** (what is left over, `%` from
[[expressions-and-operators]]). Each remainder is one binary digit, starting from the ones place. Make a
project for this lesson's examples:

```console runnable
$ cd ~/lab/how-computers-store-data
$ cargo new bases
    Creating binary (application) `bases` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd bases
```

Put this in `src/main.rs`. It does the dividing for 13 and shows each step:

```rust
fn main() {
    let mut number = 13;
    while number > 0 {
        println!("{number} / 2 = {} remainder {}", number / 2, number % 2);
        number = number / 2;
    }
}
```

```console runnable
$ cargo run
   Compiling bases v0.1.0 (/home/learner/lab/how-computers-store-data/bases)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/bases`
13 / 2 = 6 remainder 1
6 / 2 = 3 remainder 0
3 / 2 = 1 remainder 1
1 / 2 = 0 remainder 1
```

The remainders came out 1, 0, 1, 1, ones place first. Read them from the bottom up and you get `1101`, the
same 13 as in the table. Integer division throws away the remainder, so `13 / 2` is 6 and the loop stops
when the number reaches 0.

## Rust prints binary for you

You will rarely do that by hand in a program, because `println!` can print a number in another base. After
the colon in `{}`, where [[values-and-types]] put widths and decimal places, a letter picks the base:

```rust
fn main() {
    let number = 13;
    println!("decimal:     {number}");
    println!("binary:      {number:b}");
    println!("hexadecimal: {number:x}");
}
```

```console runnable
$ cargo run
   Compiling bases v0.1.0 (/home/learner/lab/how-computers-store-data/bases)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/bases`
decimal:     13
binary:      1101
hexadecimal: d
```

`b` is for binary and `x` for hexadecimal, which the next section explains. They mix with what you know
about widths: a `0` before the width pads with zeros instead of spaces, and `#` adds the base's **prefix**,
the two characters that say which base a number is in:

```rust
fn main() {
    let number = 200;
    println!("{number:b}");
    println!("{number:08b}");
    println!("{number:#b}");
    println!("{number:x}");
    println!("{number:X}");
    println!("{number:#X}");
    println!("{:b}", 5);
    println!("{:08b}", 5);
}
```

```console runnable
$ cargo run
   Compiling bases v0.1.0 (/home/learner/lab/how-computers-store-data/bases)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/bases`
11001000
11001000
0b11001000
c8
C8
0xC8
101
00000101
```

- `{number:b}` prints 200 in binary. It already has eight digits, so `{number:08b}` changes nothing.
- `{:08b}` matters for small numbers: 5 is `101`, and `00000101` shows it as the whole byte it sits in.
- `{number:#b}` puts `0b` in front, the prefix for binary.
- `x` prints hexadecimal in small letters, `X` in capitals, and `#X` adds the prefix `0x`.

### Writing binary and hexadecimal in code

The same prefixes work in your programs. A number that starts with `0b` is binary, and one that starts with
`0x` is hexadecimal. Underscores between digits are ignored, so you can group bits the way you would group
thousands:

```rust
fn main() {
    let thirteen = 0b1101;
    let byte = 0b1111_0000;
    let full = 0xFF;
    let thousand = 0x3E8;
    println!("{thirteen} {byte} {full} {thousand}");
}
```

```console runnable
$ cargo run
   Compiling bases v0.1.0 (/home/learner/lab/how-computers-store-data/bases)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/bases`
13 240 255 1000
```

The prefix changes only how you write the number. `0b1101`, `0xD` and `13` are the same value, stored as the
same bits; `{}` prints it in decimal whichever way you wrote it.

### `^` works on the bits

[[expressions-and-operators]] showed that `2 ^ 3` is 1, not 8, and promised to say why. `^` is **exclusive
or**, **XOR** for short: it lines up the two numbers in binary and, place by place, writes a 1 where exactly one
of them has a 1, and a 0 where they agree:

```rust
fn main() {
    let a = 0b0010;
    let b = 0b0011;
    println!("{a:04b} ^ {b:04b} = {:04b}", a ^ b);
    println!("{}", 2 ^ 3);
    println!("{:04b}", 0b1100 ^ 0b1010);
    println!("{}", 12 ^ 10);
}
```

```console runnable
$ cargo run
   Compiling bases v0.1.0 (/home/learner/lab/how-computers-store-data/bases)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/bases`
0010 ^ 0011 = 0001
1
0110
6
```

- 2 is `0010` and 3 is `0011`. They differ only in the ones place, so the answer is `0001`, which is 1.
- 12 is `1100` and 10 is `1010`. They differ in the 4s place and the 2s place, so the answer is `0110`, 6.

You will rarely need `^` in this course. Its job here is to show that an operator can work on the bits of a
number rather than on its value, and to explain the surprise from [[expressions-and-operators]].

## Hexadecimal

Hexadecimal, or **hex** for short, is **base 16**. It needs sixteen digits, so after 0 to 9 it borrows the letters
a to f (or A to F; case does not matter) for ten to fifteen. Each place is worth sixteen times the place to
its right: ones, sixteens, two hundred fifty-sixes.

The reason programmers love it is that 16 is 2⁴: **one hex digit is exactly four bits**. This program prints
every four-bit pattern next to its hex digit:

```rust
fn main() {
    println!("dec  binary  hex");
    for n in 0..=15 {
        println!("{n:>3}    {n:04b}    {n:X}");
    }
}
```

```console runnable
$ cargo run
   Compiling bases v0.1.0 (/home/learner/lab/how-computers-store-data/bases)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/bases`
dec  binary  hex
  0    0000    0
  1    0001    1
  2    0010    2
  3    0011    3
  4    0100    4
  5    0101    5
  6    0110    6
  7    0111    7
  8    1000    8
  9    1001    9
 10    1010    A
 11    1011    B
 12    1100    C
 13    1101    D
 14    1110    E
 15    1111    F
```

So to turn binary into hex, cut it into groups of four from the right and look each group up. A byte is two
groups, so **a byte is always two hex digits**, from `00` to `FF`:

```text
binary:   1100 1000       0011 1110 1000
hex:         C    8          3    E    8
decimal:       200                1000
```

To turn hex into decimal, use the place values: `0x3E8` is 3 × 256 + 14 × 16 + 8 × 1, which is
768 + 224 + 8 = 1000. `0xFF` is 15 × 16 + 15 = 255, the largest byte.

```note Octal
There is also **octal**, base 8, where one digit is three bits. Rust prints it with `{:o}` and reads it with
the prefix `0o`. You will meet it in Linux file permissions such as `755`, and rarely anywhere else.
```

### Colours as hex

A web colour such as `#FF8800` is three bytes, written as six hex digits: two for red, two for green and two
for blue, each from `00` (none) to `FF` (full). To get one byte out with arithmetic, divide by the place it
starts at, and take the remainder by `0x100` (256) to drop the bytes above it:

```rust
fn main() {
    let orange = 0xFF8800;
    let red = orange / 0x10000;
    let green = orange / 0x100 % 0x100;
    let blue = orange % 0x100;
    println!("#{orange:06X} is red {red}, green {green}, blue {blue}");
}
```

```console runnable
$ cargo run
   Compiling bases v0.1.0 (/home/learner/lab/how-computers-store-data/bases)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/bases`
#FF8800 is red 255, green 136, blue 0
```

Dividing by `0x10000` moves the number four hex places to the right, leaving `FF`. Dividing by `0x100` moves it
two places, leaving `FF88`, and `% 0x100` keeps the last two digits, `88`, which is 8 × 16 + 8 = 136. In
decimal you would do the same with 10, 100 and 1000; in hex the places are 0x10, 0x100 and 0x1000.

## Check yourself

````quiz
id: ten-in-binary
question: |
  What does this line print?

  ```rust
  println!("{:b}", 10);
  ```
options:
  - text: "`1010`"
    correct: true
  - text: "`10`"
    why: "That is 10 in decimal. `:b` asks for binary."
  - text: "`0b1010`"
    why: "The `0b` prefix needs `#`: `{:#b}`."
  - text: "`1100`"
    why: "`1100` is 8 + 4 = 12. 10 is 8 + 2."
explain: "10 is 8 + 2, so the 8s place and the 2s place have a 1: `1010`."
````

````quiz
id: hex-plus-one
question: |
  What does this program print?

  ```rust
  fn main() {
      let x = 0x1F;
      println!("{}", x + 1);
  }
  ```
options:
  - text: "`32`"
    correct: true
  - text: "`0x20`"
    why: "`{}` always prints decimal. The prefix is only how the number was written."
  - text: "`20`"
    why: "`0x20` is how 32 looks in hex, but `{}` prints decimal."
  - text: "`1G`"
    why: "There is no digit G. After F, hex carries over to the next place, like 9 + 1 in decimal."
explain: "`0x1F` is 1 × 16 + 15 = 31, and 31 + 1 is 32, printed in decimal."
````

````quiz
id: format-letters
question: |
  What does this line print?

  ```rust
  println!("{:x} {:X} {:#x}", 255, 171, 16);
  ```
options:
  - text: "`ff AB 0x10`"
    correct: true
  - text: "`FF AB 0x10`"
    why: "Small `x` prints small letters."
  - text: "`ff ab 10`"
    why: "Capital `X` prints capitals, and `#` adds the `0x` prefix."
  - text: "`ff AB 0x16`"
    why: "16 is one sixteen and no ones: `10` in hex."
explain: "255 is `ff`, 171 is 10 × 16 + 11 = `AB`, and 16 is `10`, with the prefix `0x10`."
````

````quiz
id: remainders-of-six
question: |
  What does this program print?

  ```rust
  fn main() {
      let mut n = 6;
      while n > 0 {
          println!("{}", n % 2);
          n = n / 2;
      }
  }
  ```
options:
  - text: "`0`, `1` and `1`, one per line"
    correct: true
  - text: "`1`, `1` and `0`, one per line"
    why: "Those are the digits of 6 in binary, `110`, but the remainders come out ones place first."
  - text: "`110` on one line"
    why: "Each remainder gets its own `println!`, so its own line."
  - text: "`0`, `1`, `1` and `0`, one per line"
    why: "The loop stops once `n` is 0: 6, 3, 1, then 0 ends it after three turns."
explain: "6 % 2 is 0, then 3 % 2 is 1, then 1 % 2 is 1. Read from the bottom up: `110`, which is 4 + 2."
````

````quiz
id: green-of-a-colour
question: |
  What does this program print?

  ```rust
  fn main() {
      let colour = 0x336699;
      println!("{}", colour / 0x100 % 0x100);
  }
  ```
options:
  - text: "`102`"
    correct: true
  - text: "`66`"
    why: "`66` is the green byte in hex, but `{}` prints decimal: 6 × 16 + 6."
  - text: "`51`"
    why: "51 is `0x33`, the red byte. Dividing by `0x100` drops only the last two digits."
  - text: "`153`"
    why: "153 is `0x99`, the blue byte, which `colour % 0x100` would give."
explain: "Dividing by `0x100` leaves `0x3366`, and `% 0x100` keeps `0x66`, which is 102."
````

```command
id: forty-five-in-binary
question: "Write 45 in binary, with no prefix."
accept: ["101101"]
pattern: '^101101$'
placeholder: 0s and 1s
explain: "45 is 32 + 8 + 4 + 1, so the places 32, 8, 4 and 1 have a 1: `101101`."
```

```command
id: hex-to-decimal
question: "What is `0x2A` in decimal?"
accept: ["42"]
pattern: '^42$'
placeholder: a number
explain: "2 sixteens and A (ten) ones: 32 + 10 = 42."
```

````mistakes Mistakes beginners make here
- **A digit the base does not have.** Binary has only 0 and 1, so `0b102` stops the build:
  ```text
  error: invalid digit for a base 2 literal
  2 |     let flags = 0b102;
    |                     ^
  ```
- **Hex digits without the `0x`.** `FF8800` on its own looks like a name to Rust, not a number:
  ```text
  error[E0425]: cannot find value `FF8800` in this scope
  2 |     let colour = FF8800;
    |                  ^^^^^^ not found in this scope
  ```
  Write `0xFF8800`. The `#` in `#FF8800` is the web's way of marking hex; in Rust it is `0x`.
- **A made-up format letter.** There is no `h` for hex:
  ```text
  error: unknown format trait `h`
  3 |     println!("{number:h}");
    |                       ^
  ```
  rustc lists the letters there are; `x` and `X` are hex, `b` binary and `o` octal.
- **Binary for a decimal number.** `{:b}` works only on whole numbers. On `2.5` it says
  ``error[E0277]: the trait bound `{float}: Binary` is not satisfied``. A **trait** is a promise a type
  keeps, here "can be printed in binary", which you meet properly in [[functions-as-values]]. How decimals
  are stored is the lesson after next.
- **Dividing by 100 instead of 0x100.** Both build, and only one is right. In hex, the places are 0x10,
  0x100, 0x10000, not 10, 100, 10000.
````

## Practice

The **Prepare the sandbox for this task** button makes each task's project in
`~/lab/how-computers-store-data`, if it is not there already. **Open in the editor** opens it in VS Code.

```task
id: fix-palette
title: Take a colour apart
goal: |
  `~/lab/how-computers-store-data/palette` prints the red, green and blue parts of three web colours, but every green is wrong: `describe` divides by decimal 100 where it should use hex places. Fix it so that it prints `#FF8800 is red 255, green 136, blue 0`, `#336699 is red 51, green 102, blue 153` and `#00CC44 is red 0, green 204, blue 68`, one per line, with no warnings.
hints:
  - "Green is the middle two hex digits. Which hex place do they start at?"
  - "Drop the last two hex digits with `/ 0x100`, then keep the last two that are left with `% 0x100`."
folder: /home/learner/lab/how-computers-store-data/palette
setup: |
  @include shared/binary-and-hexadecimal.sh
checks:
  - name: The program prints the right parts of each colour
    run: sy-run /home/learner/lab/how-computers-store-data/palette
    expect: |-
      #FF8800 is red 255, green 136, blue 0
      #336699 is red 51, green 102, blue 153
      #00CC44 is red 0, green 204, blue 68
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/how-computers-store-data/palette
    expect: no warnings
solution: |
  cd /home/learner/lab/how-computers-store-data/palette
  cat > src/main.rs <<'RS'
  fn main() {
      // web colours: two hexadecimal digits for red, two for green, two for blue
      describe(0xFF8800);
      describe(0x336699);
      describe(0x00CC44);
  }

  fn describe(colour: u32) {
      let red = colour / 0x10000;
      let green = colour / 0x100 % 0x100;
      let blue = colour % 0x100;
      println!("#{colour:06X} is red {red}, green {green}, blue {blue}");
  }
  RS
  cargo run
```

```task
id: powers-in-three-bases
title: Powers of two in three bases
goal: |
  `~/lab/how-computers-store-data/powers_table` prints the powers of two from 1 to 1024, in decimal only. Change its `println!` so that each line shows the number in decimal, then in binary, then in hexadecimal with small letters, separated by single spaces and with no prefixes: the lines run from `1 1 1`, `2 10 2` and `4 100 4` to `1024 10000000000 400`. Leave no warnings.
hints:
  - "One `println!` can show the same variable three times, with a different letter after the colon each time."
  - "`{number} {number:b} {number:x}`"
folder: /home/learner/lab/how-computers-store-data/powers_table
setup: |
  @include shared/binary-and-hexadecimal.sh
checks:
  - name: Each power of two is printed in decimal, binary and hex
    run: sy-run /home/learner/lab/how-computers-store-data/powers_table
    expect: |-
      1 1 1
      2 10 2
      4 100 4
      8 1000 8
      16 10000 10
      32 100000 20
      64 1000000 40
      128 10000000 80
      256 100000000 100
      512 1000000000 200
      1024 10000000000 400
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/how-computers-store-data/powers_table
    expect: no warnings
solution: |
  cd /home/learner/lab/how-computers-store-data/powers_table
  cat > src/main.rs <<'RS'
  fn main() {
      // the powers of two from 1 to 1024
      let mut number: u32 = 1;
      while number <= 1024 {
          println!("{number} {number:b} {number:x}");
          number = number * 2;
      }
  }
  RS
  cargo run
```

Look at the output once it is right: every power of two is a 1 followed by zeros in binary, the way every
power of ten is in decimal. In hex the pattern repeats every four bits: 1, 2, 4, 8, then 10, 20, 40, 80.

## Words from this lesson

- **base**: how many digits a way of writing numbers uses, and so how much each place is worth.
- **decimal (base 10)**: writing numbers with ten digits, each place worth ten times the one to its right.
- **binary (base 2)**: writing numbers with the digits 0 and 1, each place worth twice the one to its right.
- **place value**: what a digit is worth because of where it stands, such as the 8s place in binary.
- **remainder**: what is left over after a whole-number division; `13 % 2` is 1.
- **hexadecimal (hex, base 16)**: writing numbers with 0 to 9 and a to f; one hex digit is four bits.
- **prefix**: the characters in front of a number that say its base: `0b` for binary, `0x` for hex.
- **`{:b}`, `{:x}`, `{:X}`**: print a whole number in binary, in hex with small letters, in hex with capitals.
- **`{:08b}`**: print in binary, padded with zeros to eight digits; `#` adds the prefix.
- **octal (base 8)**: writing numbers with 0 to 7, one digit per three bits; `{:o}` and `0o`.
- **exclusive or (XOR), `^`**: compares two numbers bit by bit, giving 1 where exactly one of them has a 1.
- **trait**: a promise a type keeps, such as "can be printed in binary".
