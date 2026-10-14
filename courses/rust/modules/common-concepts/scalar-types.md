---
id: scalar-types
title: Scalar types
summary: "A scalar type holds one value: an integer, a floating-point number, a Boolean or a character. Print every integer type's range, write literals in every base, see which type a number gets when nothing says, and do arithmetic the way rustc allows it. Then overflow an integer on purpose, in a debug build and a release build, and handle it with the standard library's four families of methods."
minutes: 40
objectives:
  - Name Rust's twelve integer types with their sizes and ranges, and the types a whole number and a decimal number get by default
  - Write integer literals in decimal, hex, octal, binary and as bytes, with separators and type suffixes
  - Do arithmetic with integers and floats, and read rustc's errors for mixed types, a literal out of range, division by zero and constant overflow
  - Predict integer overflow in debug and release builds, and handle it with the `wrapping_`, `checked_`, `saturating_` and `overflowing_` methods
  - Use `bool` and `char`, and say what a `char` holds and how big it is
sources:
  - title: The Rust Programming Language, Data Types
    url: https://doc.rust-lang.org/book/ch03-02-data-types.html
  - title: The Rust Reference, Numeric types
    url: https://doc.rust-lang.org/reference/types/numeric.html
  - title: The Rust Reference, Integer literals
    url: https://doc.rust-lang.org/reference/tokens.html#integer-literals
  - title: The Rust Reference, Overflow
    url: https://doc.rust-lang.org/reference/expressions/operator-expr.html#overflow
  - title: The Rust Reference, Textual types
    url: https://doc.rust-lang.org/reference/types/textual.html
resources:
  - title: Primitive type u8
    url: https://doc.rust-lang.org/std/primitive.u8.html
    kind: reference
    note: Every method of an integer type, the `checked_`, `wrapping_`, `saturating_` and `overflowing_` families among them; each integer type has a page like it.
  - title: Primitive type char
    url: https://doc.rust-lang.org/std/primitive.char.html
    kind: reference
    note: What a `char` is and every method on one.
  - title: Cargo profiles, overflow-checks
    url: https://doc.rust-lang.org/cargo/reference/profiles.html#overflow-checks
    kind: reference
    note: The setting that turns overflow checks on or off for a profile, and its defaults.
---

## Every value has a type

"Keep in mind that Rust is a _statically typed_ language, which means that it must know the types of all variables at compile time. The compiler can usually infer what type we want to use based on the value and how we use it." When it cannot, it asks. The programs in this lesson are in packages under `~/lab/scalars`; make one, `types`, with `cargo new types` there, and try the line from the guessing game without its type:

```console runnable
$ cat src/main.rs
fn main() {
    let guess = "42".parse().expect("Not a number!");
    println!("{guess}");
}
$ cargo build
   Compiling types v0.1.0 (/home/learner/lab/scalars/types)
error[E0284]: type annotations needed
    --> src/main.rs:2:9
     |
   2 |     let guess = "42".parse().expect("Not a number!");
     |         ^^^^^        ----- type must be known at this point
     |
     = note: cannot satisfy `<_ as FromStr>::Err == _`
     = note: the type must also implement `FromStr`
note: required by a bound in `core::str::<impl str>::parse`
    --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/str/mod.rs:2782:21
     |
2782 |     pub fn parse<F: FromStr>(&self) -> Result<F, F::Err> {
     |                     ^^^^^^^ required by this bound in `core::str::<impl str>::parse`
help: consider giving `guess` an explicit type
     |
   2 |     let guess: /* Type */ = "42".parse().expect("Not a number!");
     |              ++++++++++++

For more information about this error, try `rustc --explain E0284`.
error: could not compile `types` (bin "types") due to 1 previous error
```

[E0284](https://doc.rust-lang.org/error_codes/E0284.html), type annotations needed. `parse` can turn text into many types, and nothing here says which one. The `note:` under the error points into the standard library's own source, which the sandbox has: `parse<F: FromStr>` returns an `F`, a type the caller chooses, and the help shows where to choose it, after the variable's name. `let guess: u32 = …` builds.

**Scalar** types hold a single value: integers, floating-point numbers, Booleans and characters. The next lesson covers the compound ones.

## Integer types

An **integer** is a number without a fractional part. Rust has twelve integer types, named by sign and size: `i` for **signed**, which can be negative, `u` for **unsigned**, which cannot, and the number of bits. Each type has its smallest and largest values as constants, `MIN` and `MAX`, and its size in bits as `BITS`:

```console runnable
$ cd /home/learner/lab/scalars/types
$ cat src/main.rs
fn main() {
    println!("type  bits {:>40} {:>39}", "MIN", "MAX");
    println!("i8    {:>4} {:>40} {:>39}", i8::BITS, i8::MIN, i8::MAX);
    println!("i16   {:>4} {:>40} {:>39}", i16::BITS, i16::MIN, i16::MAX);
    println!("i32   {:>4} {:>40} {:>39}", i32::BITS, i32::MIN, i32::MAX);
    println!("i64   {:>4} {:>40} {:>39}", i64::BITS, i64::MIN, i64::MAX);
    println!("i128  {:>4} {:>40} {:>39}", i128::BITS, i128::MIN, i128::MAX);
    println!("isize {:>4} {:>40} {:>39}", isize::BITS, isize::MIN, isize::MAX);
    println!("u8    {:>4} {:>40} {:>39}", u8::BITS, u8::MIN, u8::MAX);
    println!("u16   {:>4} {:>40} {:>39}", u16::BITS, u16::MIN, u16::MAX);
    println!("u32   {:>4} {:>40} {:>39}", u32::BITS, u32::MIN, u32::MAX);
    println!("u64   {:>4} {:>40} {:>39}", u64::BITS, u64::MIN, u64::MAX);
    println!("u128  {:>4} {:>40} {:>39}", u128::BITS, u128::MIN, u128::MAX);
    println!("usize {:>4} {:>40} {:>39}", usize::BITS, usize::MIN, usize::MAX);
}
$ cargo run -q
type  bits                                      MIN                                     MAX
i8       8                                     -128                                     127
i16     16                                   -32768                                   32767
i32     32                              -2147483648                              2147483647
i64     64                     -9223372036854775808                     9223372036854775807
i128   128 -170141183460469231731687303715884105728 170141183460469231731687303715884105727
isize   64                     -9223372036854775808                     9223372036854775807
u8       8                                        0                                     255
u16     16                                        0                                   65535
u32     32                                        0                              4294967295
u64     64                                        0                    18446744073709551615
u128   128                                        0 340282366920938463463374607431768211455
usize   64                                        0                    18446744073709551615
```

`{:>40}` in a format string right-aligns the value in 40 columns, so the table lines up. Read the rows in pairs:

- An unsigned type of _n_ bits holds 0 to 2<sup>n</sup> − 1: `u8` holds 0 to 255.
- A signed type holds as many values, half of them negative. "Each signed variant can store numbers from −(2<sup>n − 1</sup>) to 2<sup>n − 1</sup> − 1 inclusive, where _n_ is the number of bits that variant uses": `i8` holds −128 to 127. There is one more negative number than positive, because 0 takes one of the non-negative places. Signed integers are stored as **two's complement**, the encoding nearly every processor uses.
- `isize` and `usize` have the size of a memory address on the machine the program is built for. "64 bits if you’re on a 64-bit architecture and 32 bits if you’re on a 32-bit architecture." The sandbox is a 64-bit ARM machine:

```console runnable
$ uname -m
aarch64
```

```diagram integer-ranges
Each width holds 2ⁿ values. A signed type puts half of them below zero; an unsigned type starts at zero.
```

"So how do you know which type of integer to use? If you’re unsure, Rust’s defaults are generally good places to start: Integer types default to `i32`. The primary situation in which you’d use `isize` or `usize` is when indexing some sort of collection." A count that cannot be negative is unsigned; a value that can be is signed; a size or an index is `usize`.

## Literals

A **literal** is a value written in the code. Integer literals come in four bases, and `_` may separate digits anywhere, for reading. Every line below prints a literal in decimal:

```console runnable
$ cat src/main.rs
fn main() {
    println!("{}", 98_222);
    println!("{}", 0xff);
    println!("{}", 0o77);
    println!("{}", 0b1111_0000);
    println!("{}", b'A');
    println!("{}", 1_000_000u64);
    println!("{}", 2.5e3);
    println!("{}", 5f32);
    println!("{}", 0x01_f32);
}
$ cargo run -q
98222
255
63
240
65
1000000
2500
5
7986
```

| Literal | Form | Value |
| --- | --- | --- |
| `98_222` | decimal, `_` as a separator | 98222 |
| `0xff` | hexadecimal, `0x` | 255 |
| `0o77` | octal, `0o` | 63 |
| `0b1111_0000` | binary, `0b` | 240 |
| `b'A'` | byte: the ASCII code of one character, a `u8` | 65 |
| `1_000_000u64` | a type **suffix** gives the literal its type | 1000000 |
| `2.5e3` | a floating-point literal with an exponent: 2.5 × 10³ | 2500 |
| `5f32` | an integer literal with a float suffix is a float | 5 |
| `0x01_f32` | hexadecimal, and `f` is a hex digit: no suffix here | 7986 |

The last line is the Reference's own warning: `0x01_f32` is "integer 7986, not floating-point 1.0". In hexadecimal, `f`, `3` and `2` are digits, so `0x01f32` is one number.

Without a suffix, a literal's type is inferred, and when nothing decides it, an integer gets `i32` and a decimal number `f64`. `std::any::type_name_of_val` prints the type a value has:

```console runnable
$ cat src/main.rs
use std::any::type_name_of_val;

fn main() {
    let a = 42;
    let b = 2.5;
    let c = 42u8;
    let d = b'A';
    let e: i64 = 42;
    let f = 0x01_f32;
    println!("a: {}", type_name_of_val(&a));
    println!("b: {}", type_name_of_val(&b));
    println!("c: {}", type_name_of_val(&c));
    println!("d: {}", type_name_of_val(&d));
    println!("e: {}", type_name_of_val(&e));
    println!("f: {}", type_name_of_val(&f));
}
$ cargo run -q
a: i32
b: f64
c: u8
d: u8
e: i64
f: i32
```

`a` and `b` got the defaults. `c` has a suffix, `e` a type annotation, and a byte literal, `d`, is always a `u8`. And `f`, the hex literal, is an `i32` like `a`.

A literal must fit its type. Unlike the arithmetic further down, this is checked even before the build makes a program:

```console runnable
$ cat src/main.rs
fn main() {
    let level: u8 = 256;
    println!("{level}");
}
$ cargo build
   Compiling types v0.1.0 (/home/learner/lab/scalars/types)
error: literal out of range for `u8`
 --> src/main.rs:2:21
  |
2 |     let level: u8 = 256;
  |                     ^^^
  |
  = note: the literal `256` does not fit into the type `u8` whose range is `0..=255`
  = note: `#[deny(overflowing_literals)]` on by default

error: could not compile `types` (bin "types") due to 1 previous error
```

An error without a code: it comes from a **lint**, `overflowing_literals`, whose level is `deny`, so it stops the build. The note gives `u8`'s range, `0..=255`, in Rust's own notation for a range that includes both ends.

## Floating-point types

Rust has two **floating-point** types, for numbers with a fractional part: `f32` and `f64`, 32 and 64 bits. "Floating-point numbers are represented according to the IEEE-754 standard", the format nearly every language and processor uses, and "The default type is `f64` because on modern CPUs, it’s roughly the same speed as `f32` but is capable of more precision."

A floating-point number is a binary fraction, so most decimal fractions can only be approximated:

```console runnable
$ cat src/main.rs
fn main() {
    println!("{}", 0.1 + 0.2);
    println!("{}", 0.1_f32 + 0.2_f32);
    println!("{:.20}", 0.1);
    println!("{}", 16_777_217.0_f32);
    println!("{}", 1.0 / 0.0);
    println!("{}", -1.0 / 0.0);
    println!("{}", 0.0 / 0.0);
    println!("{}", f64::NAN == f64::NAN);
    println!("{}", (0.0_f64 / 0.0).is_nan());
    println!("{}", 2.0_f64.sqrt());
    println!("{:e}", f64::MAX);
    println!("{} {}", f32::DIGITS, f64::DIGITS);
}
$ cargo run -q
warning: incorrect NaN comparison, NaN cannot be directly compared to itself
 --> src/main.rs:9:20
  |
9 |     println!("{}", f64::NAN == f64::NAN);
  |                    ^^^^^^^^^^^^^^^^^^^^
  |
  = note: `#[warn(invalid_nan_comparisons)]` on by default
help: use `f32::is_nan()` or `f64::is_nan()` instead
  |
9 -     println!("{}", f64::NAN == f64::NAN);
9 +     println!("{}", f64::NAN.is_nan());
  |

0.30000000000000004
0.3
0.10000000000000000555
16777216
inf
-inf
NaN
false
true
1.4142135623730951
1.7976931348623157e308
6 15
```

The build printed a warning first, and then the program ran. Line by line:

- `0.1 + 0.2` is `0.30000000000000004` in `f64`: neither 0.1 nor 0.2 has an exact binary form, and the sum shows the error. In `f32`, `0.3`: the result rounds to the `f32` nearest 0.3, which prints as `0.3`.
- `{:.20}` prints 20 decimal places, and shows what `0.1` really holds.
- `16_777_217.0_f32` prints `16777216`. An `f32` has 24 bits of precision, and 16 777 217 is 2<sup>24</sup> + 1, the first whole number it cannot hold. `f32::DIGITS` and `f64::DIGITS`, on the last line, are the decimal digits each type always keeps: 6 and 15.
- Dividing by zero is not an error for floats: it gives `inf`, `-inf`, or `NaN`, "not a number", for `0.0 / 0.0`.
- `NaN` is not equal to anything, itself included, so `f64::NAN == f64::NAN` is `false`. That comparison is always false, so rustc warns about it, from the `invalid_nan_comparisons` lint, and its help shows the method to use instead: `is_nan()`.
- `sqrt` is a method on `f64`, like most of the math: `powi`, `sin`, `ln`, `round` and the rest. `{:e}` prints in scientific notation: `f64::MAX` is about 1.8 × 10<sup>308</sup>.

## Arithmetic

The Book's example of each operator, with a line that prints the results:

```console runnable
$ cat src/main.rs
fn main() {
    // addition
    let sum = 5 + 10;

    // subtraction
    let difference = 95.5 - 4.3;

    // multiplication
    let product = 4 * 30;

    // division
    let quotient = 56.7 / 32.2;
    let truncated = -5 / 3; // Results in -1

    // remainder
    let remainder = 43 % 5;

    println!("{sum} {difference} {product} {quotient} {truncated} {remainder}");
}
$ cargo run -q
15 91.2 120 1.7608695652173911 -1 3
```

`95.5 - 4.3` is `91.2` and `56.7 / 32.2` is `1.7608695652173911`: those are `f64`s. The integer division `-5 / 3` gives `-1`: it "truncates toward zero to the nearest integer". The remainder `%` follows from it. In full:

```console runnable
$ cat src/main.rs
fn main() {
    println!("{} {}", 7 / 2, 7 % 2);
    println!("{} {}", -7 / 2, -7 % 2);
    println!("{} {}", 7 / -2, 7 % -2);
    println!("{} {}", (-7_i32).div_euclid(2), (-7_i32).rem_euclid(2));
    println!("{}", 7.0 / 2.0);
}
$ cargo run -q
3 1
-3 -1
-3 1
-4 1
3.5
```

- `7 / 2` is 3, remainder 1. `-7 / 2` is −3 (−3.5 toward zero), so the remainder is −1: `%`'s result has the sign of the left operand.
- `div_euclid` and `rem_euclid` divide the way mathematics does, so the remainder is never negative: −7 = 2 × (−4) + 1. `rem_euclid` is the one to use for "which day of the week" and other wrapping counts. `(-7_i32)` needs its type: a method call on a literal must know which type's method it is.
- `7.0 / 2.0` is a float division: `3.5`.

Both operands of an arithmetic operator must have the same type. Rust does not convert one for you:

```console runnable
$ cat src/main.rs
fn main() {
    let total = 5 + 2.5;
    println!("{total}");
}
$ cargo build
   Compiling types v0.1.0 (/home/learner/lab/scalars/types)
error[E0277]: cannot add a float to an integer
 --> src/main.rs:2:19
  |
2 |     let total = 5 + 2.5;
  |                   ^ no implementation for `{integer} + {float}`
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
error: could not compile `types` (bin "types") due to 1 previous error
```

[E0277](https://doc.rust-lang.org/error_codes/E0277.html): `cannot add a float to an integer`. An operator is a **trait**, here `Add`, implemented for pairs of types, and `{integer} + {float}` is not one of them: the help lists some that are, and 56 others. `{integer}` and `{float}` are how rustc writes a literal whose exact type is not settled yet. Write `5.0 + 2.5`, or convert, as this module's Numeric conversions lesson shows. [[generics-and-traits]] covers traits.

Integer division by zero is a panic, not `inf`:

```console runnable
$ cat src/main.rs
use std::env;

fn main() {
    let divisor: i32 = env::args().nth(1).expect("give a number").parse().expect("not a number");
    println!("{}", 100 / divisor);
}
$ cargo run -q -- 7
14
$ cargo run -q -- 0

thread 'main' (10520) panicked at src/main.rs:5:20:
attempt to divide by zero
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

`cargo run -q -- 0` builds quietly and passes `0` to the program: the arguments after `--` are the program's, not Cargo's. The program stopped at line 5 with `attempt to divide by zero`; [[error-handling]] covers panics. When the divisor is a constant the compiler can see, it does not wait for the program to run:

```console runnable
$ cat src/main.rs
fn main() {
    println!("{}", 100 / 0);
}
$ cargo build
   Compiling types v0.1.0 (/home/learner/lab/scalars/types)
error: this operation will panic at runtime
 --> src/main.rs:2:20
  |
2 |     println!("{}", 100 / 0);
  |                    ^^^^^^^ attempt to divide `100_i32` by zero
  |
  = note: `#[deny(unconditional_panic)]` on by default

error: could not compile `types` (bin "types") due to 1 previous error
```

Another `deny` lint, `unconditional_panic`: the program would panic every time it ran, so it is not built.

## Integer overflow

An integer **overflows** when a result does not fit its type. Write a program in a second package, `overflow`, that adds 10 to a `u8` from its first argument:

```console runnable
$ cd /home/learner/lab/scalars
$ cargo new -q overflow
$ cd overflow
$ cat src/main.rs
use std::env;

fn main() {
    let arg = env::args().nth(1).expect("give a number");
    let level: u8 = arg.parse().expect("a number from 0 to 255");
    let next = level + 10;
    println!("{level} + 10 = {next}");
}
$ cargo run -q -- 200
200 + 10 = 210
$ cargo run -q -- 250

thread 'main' (10593) panicked at src/main.rs:6:16:
attempt to add with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

260 does not fit in a `u8`. "When you’re compiling in debug mode, Rust includes checks for integer overflow that cause your program to _panic_ at runtime if this behavior occurs": `attempt to add with overflow`, at line 6, column 16, the `+`. Now the same in a release build:

```console runnable
$ cargo run -q --release -- 250
250 + 10 = 4
$ cargo run -q --release -- 255
255 + 10 = 9
```

No panic: "When you’re compiling in release mode with the `--release` flag, Rust does _not_ include checks for integer overflow that cause panics. Instead, if overflow occurs, Rust performs _two’s complement wrapping_." The count goes past 255 and starts again at 0, as a car's odometer does: 250 + 10 is 260 − 256 = 4, and 255 + 10 is 9. The program gives a wrong answer and carries on, which is why "Relying on integer overflow’s wrapping behavior is considered an error."

The checks are a setting of Cargo's profiles, `overflow-checks`, on in `dev` and off in `release` by default. Turn them on for release builds, for a program where a wrong number is worse than a stop:

```console runnable
$ printf '\n[profile.release]\noverflow-checks = true\n' >> Cargo.toml
$ cat Cargo.toml
[package]
name = "overflow"
version = "0.1.0"
edition = "2024"

[dependencies]

[profile.release]
overflow-checks = true
$ cargo run -q --release -- 250

thread 'main' (10621) panicked at src/main.rs:6:16:
attempt to add with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

Take the two lines out of `Cargo.toml` again. When the numbers are constants, the compiler does the sum itself, and an overflow is an error in any profile:

```console runnable
$ cat src/main.rs
fn main() {
    let level: u8 = 250 + 10;
    println!("{level}");
}
$ cargo build
   Compiling overflow v0.1.0 (/home/learner/lab/scalars/overflow)
error: this arithmetic operation will overflow
 --> src/main.rs:2:21
  |
2 |     let level: u8 = 250 + 10;
  |                     ^^^^^^^^ attempt to compute `250_u8 + 10_u8`, which would overflow
  |
  = note: `#[deny(arithmetic_overflow)]` on by default

error: could not compile `overflow` (bin "overflow") due to 1 previous error
```

The `deny` lint `arithmetic_overflow` names the sum that overflows: `250_u8 + 10_u8`.

### Four ways to overflow on purpose

When overflow is possible, say what should happen. "To explicitly handle the possibility of overflow, you can use these families of methods provided by the standard library for primitive numeric types":

```console runnable
$ cat src/main.rs
fn main() {
    let level: u8 = 250;
    println!("wrapping:    {}", level.wrapping_add(10));
    println!("checked:     {:?}", level.checked_add(10));
    println!("checked:     {:?}", level.checked_add(5));
    println!("saturating:  {}", level.saturating_add(10));
    println!("overflowing: {:?}", level.overflowing_add(10));
    println!("overflowing: {:?}", level.overflowing_add(5));
}
$ cargo run -q
wrapping:    4
checked:     None
checked:     Some(255)
saturating:  255
overflowing: (4, true)
overflowing: (255, false)
```

- `wrapping_add` wraps in every profile: 4. Use it when wrapping is what you want, such as a counter that goes around.
- `checked_add` returns an `Option`: `None` when the result would overflow, `Some(255)` when it fits. `{:?}` prints such values. [[enums-and-patterns]] covers `Option`; the guessing game's `match` on `Ok` and `Err` works on `Some` and `None` the same way.
- `saturating_add` stops at the type's limit: 255. Use it for a level that must stay in range, such as a volume.
- `overflowing_add` returns two values, the wrapped result and whether it wrapped: `(4, true)`, and `(255, false)` for 250 + 5. The pair is a tuple, the next lesson's subject.

The same families cover the other operations, with `_sub`, `_mul`, `_div`, `_pow`, `_neg` and more in their names:

```console runnable
$ cat src/main.rs
fn main() {
    println!("3 - 5 wrapping:       {}", 3_u8.wrapping_sub(5));
    println!("3 - 5 saturating:     {}", 3_u8.saturating_sub(5));
    println!("3 - 5 checked:        {:?}", 3_u8.checked_sub(5));
    println!("100 * 2 saturating:   {}", 100_i8.saturating_mul(2));
    println!("-100 * 2 saturating:  {}", (-100_i8).saturating_mul(2));
    println!("i32::MAX * 2 checked: {:?}", i32::MAX.checked_mul(2));
    println!("7 / 0 checked:        {:?}", 7_u32.checked_div(0));
    println!("2 to the 32 checked:  {:?}", 2_u32.checked_pow(32));
    println!("-(-128) wrapping:     {}", (-128_i8).wrapping_neg());
    println!("-(-128) checked:      {:?}", (-128_i8).checked_neg());
}
$ cargo run -q
3 - 5 wrapping:       254
3 - 5 saturating:     0
3 - 5 checked:        None
100 * 2 saturating:   127
-100 * 2 saturating:  -128
i32::MAX * 2 checked: None
7 / 0 checked:        None
2 to the 32 checked:  None
-(-128) wrapping:     -128
-(-128) checked:      None
```

- A `u8` cannot go below 0, so 3 − 5 wraps to 254, saturates at 0, or is `None`.
- A signed type saturates at both ends: `100 * 2` stops at `i8::MAX`, 127, and `-100 * 2` at `i8::MIN`, −128.
- `checked_div` returns `None` for a division by zero instead of panicking, and `checked_pow` `None` when 2<sup>32</sup> does not fit a `u32`.
- Negating `i8::MIN` overflows too: 128 does not fit an `i8`, so `wrapping_neg` gives −128 back. The Reference lists every operation that can overflow, this one among them.

## Booleans

A `bool` is `true` or `false`, one byte in size. Comparisons produce one, and `&&`, `||` and `!` combine them:

```console runnable
$ cat src/main.rs
fn main() {
    let t = true;
    let f: bool = false;
    println!("{} {} {}", t && f, t || f, !t);
    println!("{} {}", 3 > 2, 2.5 == 2.0);
    println!("{} {}", t as u8, f as i32);
    println!("{}", size_of::<bool>());
}
$ cargo run -q
false true false
true false
1 0
1
```

`as` turns a `bool` into an integer: `true` is 1 and `false` 0. `size_of`, from the prelude, gives a type's size in bytes. A `bool` is what `if` and `while` take, as this module's Control flow lesson shows.

## Characters

A `char` is one Unicode character, written in single quotes. The Book's examples, and what each holds:

```console runnable
$ cat src/main.rs
fn main() {
    let c = 'z';
    let z: char = 'ℤ'; // with explicit type annotation
    let heart_eyed_cat = '😻';
    println!("{c} {z} {heart_eyed_cat}");
    println!("{}", size_of::<char>());
    println!("{} {} {}", c as u32, z as u32, heart_eyed_cat as u32);
    println!("{} {} {}", c.len_utf8(), z.len_utf8(), heart_eyed_cat.len_utf8());
    println!("{:?} {:?}", char::from_u32(0x1F63B), char::from_u32(0xD800));
    println!("{} {}", '\u{1F980}', '\n'.is_whitespace());
    println!("{} {} {:?}", 'A'.is_alphabetic(), '7'.is_numeric(), '7'.to_digit(10));
    println!("{}", 'q'.to_ascii_uppercase());
}
$ cargo run -q
z ℤ 😻
4
122 8484 128571
1 3 4
Some('😻') None
🦀 true
true true Some(7)
Q
```

"Rust’s `char` type is 4 bytes in size and represents a Unicode scalar value, which means it can represent a lot more than just ASCII." Line by line:

- `size_of::<char>()` is 4 bytes, whatever the character.
- `as u32` gives the character's **code point**, its number in Unicode: `z` is 122, `ℤ` 8484 and `😻` 128 571.
- `len_utf8` is the bytes the character takes in UTF-8, the encoding Rust's strings use: 1, 3 and 4. A string stores characters in as few bytes as each needs; a `char` alone always takes 4. [[collections]] covers strings.
- `char::from_u32` turns a number into a `char`, if it is one: `None` for `0xD800`. "Unicode scalar values range from `U+0000` to `U+D7FF` and `U+E000` to `U+10FFFF` inclusive", and the numbers between are reserved for UTF-16's surrogates, which are not characters.
- `'\u{1F980}'` writes a character by its code point in hexadecimal, and `'\n'` is a newline. Methods answer questions about a character: `is_alphabetic`, `is_numeric`, `is_whitespace`, `to_digit(10)`, which returns an `Option`, and `to_ascii_uppercase`.

Single quotes hold exactly one character:

```console runnable
$ cat src/main.rs
fn main() {
    let letters = 'ab';
    println!("{letters}");
}
$ cargo build
   Compiling overflow v0.1.0 (/home/learner/lab/scalars/overflow)
error: character literal may only contain one codepoint
 --> src/main.rs:2:19
  |
2 |     let letters = 'ab';
  |                   ^^^^
  |
help: if you meant to write a string literal, use double quotes
  |
2 -     let letters = 'ab';
2 +     let letters = "ab";
  |

error: could not compile `overflow` (bin "overflow") due to 1 previous error
```

The parser stops, and the help suggests double quotes, which make a string.

## Check yourself

```quiz
id: range-u8
question: "Which numbers can a `u8` hold?"
options:
  - text: 0 to 255
    correct: true
  - text: −128 to 127
    why: That is `i8`, the signed type of the same size.
  - text: 0 to 256
    why: Eight bits hold 2⁸ = 256 values, and the first one is 0, so the last is 255.
explain: "An unsigned type of n bits holds 0 to 2ⁿ − 1. `u8::MAX` is 255."
```

```quiz
id: default-types
question: "`let a = 42;` and `let b = 2.5;`, with nothing else that decides their types. Which types do they get?"
options:
  - text: "`i32` and `f64`"
    correct: true
  - text: "`i64` and `f64`"
    why: An integer defaults to `i32` on every platform, 64-bit ones included.
  - text: "`u32` and `f32`"
    why: The defaults are signed for integers and 64-bit for floats.
explain: "`std::any::type_name_of_val` prints them: `i32` and `f64`."
```

```quiz
id: hex-suffix
question: "What does `println!(\"{}\", 0x01_f32);` print?"
options:
  - text: "`7986`, because `f`, `3` and `2` are hexadecimal digits"
    correct: true
  - text: "`1`, a float with the suffix `f32`"
    why: A hexadecimal literal cannot have a float suffix; the letters are read as digits.
  - text: Nothing; it is an error
    why: It is a valid `i32` literal, `0x01f32`.
explain: "The Reference gives this very example: \"integer 7986, not floating-point 1.0\"."
```

```quiz
id: release-overflow
question: "A `u8` holding 250 has 10 added to it with `+`. What happens in a debug build, and in a release build with Cargo's default settings?"
options:
  - text: The debug build panics with "attempt to add with overflow"; the release build gives 4
    correct: true
  - text: Both give 4
    why: Debug builds check for overflow and panic.
  - text: Both panic
    why: Release builds leave the check out unless the profile sets `overflow-checks = true`.
  - text: Both give 255
    why: That is `saturating_add`. Plain `+` panics or wraps.
explain: "Relying on the wrap is an error. Use `wrapping_add` to wrap on purpose, or `checked_add` or `saturating_add`."
```

```quiz
id: which-method
question: "A function adds a step to a volume level stored as a `u8`, and the level must never go past 255. Which method?"
options:
  - text: "`saturating_add`"
    correct: true
  - text: "`wrapping_add`"
    why: 250 + 10 would wrap to 4, a much quieter volume.
  - text: "`checked_add`"
    why: It would return `None`, and the caller would still have to decide what the level is.
explain: "`saturating_add` stops at the limit, `u8::MAX`."
```

```quiz
id: mixed-add
question: "Why does `let total = 5 + 2.5;` not build?"
options:
  - text: "Both operands of `+` must have the same type, and Rust does not convert an integer to a float by itself"
    correct: true
  - text: "`total` needs a type annotation"
    why: "The error is E0277, `cannot add a float to an integer`: no annotation makes `5` a float."
  - text: Floats cannot be added to anything
    why: "`5.0 + 2.5` is fine: both are `f64`."
explain: "Write `5.0 + 2.5`, or convert the integer with `as f64`."
```

```quiz
id: char-size
question: "How many bytes does `size_of::<char>()` give, and how many does `'😻'.len_utf8()`?"
options:
  - text: 4 and 4
    correct: true
  - text: 1 and 4
    why: A `char` is always 4 bytes, even for a letter like `z`.
  - text: 2 and 2
    why: Rust's `char` is a Unicode scalar value in 4 bytes, not a 16-bit unit.
explain: "A `char` always takes 4 bytes. In UTF-8 the same character takes 1 to 4 bytes: `z` 1, `ℤ` 3, `😻` 4."
```

```command
id: run-release-250
question: "In `~/lab/scalars/overflow`, run the program with an optimized build and the argument `250`."
accept: [cargo run --release -- 250]
pattern: '^cargo run (--release|-r)( -q| --quiet)? -- 250$'
placeholder: cargo run …
```

## Practice

Two exercises with overflow in them. Write the functions in the editor below each one and press **Check**: the checker builds your file as a library and runs tests against it, so a panic in one of your functions fails the test that called it, with the panic's message.

```exercise
id: volume-and-ids
title: A volume knob and an id counter
prompt: |
  Write the three functions so that none of them can overflow:

  - `louder` adds `step` to `volume`, but never goes above 255.
  - `quieter` takes `step` from `volume`, but never goes below 0.
  - `next_id` adds 1 to `id`, and after 65535, the largest `u16`, starts again at 0.

  The starter compiles, and panics with "attempt to add with overflow" or "attempt to subtract with overflow" on the values the tests try.
file: /home/learner/lab/scalars/volume/src/lib.rs
lang: rust
starter: |
  /// The volume after pressing "louder": `step` higher, but never above 255.
  pub fn louder(volume: u8, step: u8) -> u8 {
      volume + step
  }

  /// The volume after pressing "quieter": `step` lower, but never below 0.
  pub fn quieter(volume: u8, step: u8) -> u8 {
      volume - step
  }

  /// The id after `id`: one more, and 0 after 65535.
  pub fn next_id(id: u16) -> u16 {
      id + 1
  }
before: |
  @include shared/lib.sh
  lib /home/learner/lab/scalars/volume
checks:
  - name: louder adds the step, and stops at 255
    run: |
      sy-test /home/learner/lab/scalars/volume <<'RS'
      use volume::louder;
      #[test]
      fn adds_the_step() { assert_eq!(louder(100, 10), 110); }
      #[test]
      fn stops_at_255() { assert_eq!(louder(250, 10), 255); assert_eq!(louder(255, 255), 255); }
      RS
    expect: ok
  - name: quieter takes the step away, and stops at 0
    run: |
      sy-test /home/learner/lab/scalars/volume <<'RS'
      use volume::quieter;
      #[test]
      fn takes_the_step() { assert_eq!(quieter(100, 10), 90); }
      #[test]
      fn stops_at_0() { assert_eq!(quieter(3, 5), 0); assert_eq!(quieter(0, 255), 0); }
      RS
    expect: ok
  - name: next_id counts up, and wraps from 65535 to 0
    run: |
      sy-test /home/learner/lab/scalars/volume <<'RS'
      use volume::next_id;
      #[test]
      fn counts_up() { assert_eq!(next_id(41), 42); }
      #[test]
      fn wraps_to_0() { assert_eq!(next_id(65535), 0); }
      RS
    expect: ok
solution: |
  /// The volume after pressing "louder": `step` higher, but never above 255.
  pub fn louder(volume: u8, step: u8) -> u8 {
      volume.saturating_add(step)
  }

  /// The volume after pressing "quieter": `step` lower, but never below 0.
  pub fn quieter(volume: u8, step: u8) -> u8 {
      volume.saturating_sub(step)
  }

  /// The id after `id`: one more, and 0 after 65535.
  pub fn next_id(id: u16) -> u16 {
      id.wrapping_add(1)
  }
```

```exercise
id: order-total
title: An order total that cannot overflow
prompt: |
  `total` works out an order's total in cents: `price` times `quantity`, plus `shipping`. Make it return `None` when the total, or the product on the way to it, does not fit in a `u32`, and `Some(total)` when it does. It must never panic.
file: /home/learner/lab/scalars/order/src/lib.rs
lang: rust
starter: |
  /// The order's total in cents: `price` times `quantity`, plus `shipping`, or `None` if it
  /// does not fit in a `u32`.
  pub fn total(price: u32, quantity: u32, shipping: u32) -> Option<u32> {
      Some(price * quantity + shipping)
  }
before: |
  @include shared/lib.sh
  lib /home/learner/lab/scalars/order
checks:
  - name: total adds up an order that fits
    run: |
      sy-test /home/learner/lab/scalars/order <<'RS'
      use order::total;
      #[test]
      fn fits() { assert_eq!(total(250, 4, 500), Some(1500)); assert_eq!(total(0, 0, 0), Some(0)); }
      #[test]
      fn fits_near_the_top() { assert_eq!(total(1_000_000_000, 4, 294_967_295), Some(u32::MAX)); }
      RS
    expect: ok
  - name: total is None when the product does not fit
    run: |
      sy-test /home/learner/lab/scalars/order <<'RS'
      use order::total;
      #[test]
      fn product_overflows() { assert_eq!(total(2_000_000_000, 3, 0), None); assert_eq!(total(u32::MAX, 2, 0), None); }
      RS
    expect: ok
  - name: total is None when the shipping does not fit
    run: |
      sy-test /home/learner/lab/scalars/order <<'RS'
      use order::total;
      #[test]
      fn sum_overflows() { assert_eq!(total(u32::MAX, 1, 1), None); assert_eq!(total(1_000_000_000, 4, 294_967_296), None); }
      RS
    expect: ok
solution: |
  /// The order's total in cents: `price` times `quantity`, plus `shipping`, or `None` if it
  /// does not fit in a `u32`.
  pub fn total(price: u32, quantity: u32, shipping: u32) -> Option<u32> {
      match price.checked_mul(quantity) {
          Some(subtotal) => subtotal.checked_add(shipping),
          None => None,
      }
  }
```
