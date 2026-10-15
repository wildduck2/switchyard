---
id: numbers-in-memory
title: "Numbers in memory"
summary: "Every number is a pattern of bits, and this lesson prints them. Signed integers are two's complement, so `-1` is all ones, and negating is inverting and adding one, which is why `i8::MIN` has no positive. Integers are stored a byte at a time in the machine's order, and `to_le_bytes`, `to_be_bytes` and `from_be_bytes` convert to and from a fixed one, as a file format or a network protocol needs. Floats are IEEE 754: a sign, an exponent and a fraction, read with `to_bits`, with two zeros, many NaNs, gaps that grow with the number, and a total order, `total_cmp`, that follows the bits."
minutes: 45
objectives:
  - "Read a signed integer's two's complement bits, and say why `i8::MIN` has no positive"
  - "Convert integers to and from bytes in a fixed order with `to_be_bytes` and `from_le_bytes`"
  - "Split a float into its sign, exponent and fraction with `to_bits`, and recognize zeros, infinities, NaNs and subnormals"
  - "Explain why `0.1 + 0.2 != 0.3`, and measure the gap between floats with `next_up`"
  - "Explain what order `total_cmp` puts floats in, and why it follows their bits"
sources:
  - title: "The Rust Reference, Numeric types"
    url: https://doc.rust-lang.org/reference/types/numeric.html
  - title: "std, Primitive Type i32"
    url: https://doc.rust-lang.org/std/primitive.i32.html
  - title: "std, Primitive Type u32"
    url: https://doc.rust-lang.org/std/primitive.u32.html
  - title: "std, Primitive Type f64"
    url: https://doc.rust-lang.org/std/primitive.f64.html
resources:
  - title: "float.exposed"
    url: https://float.exposed/
    kind: tool
    note: "Type a float and see its sign, exponent and fraction bits, and step to its neighbours, for half, single and double precision."
---

## Integers are bits

Lesson 1 measured numbers: an `i8` is 1 byte, a `u32` 4, an `f64` 8. This lesson reads the bits inside them. `~/lab/numbers` is a binary for it, and `{:08b}` prints a number in binary, padded to 8 digits:

```console runnable
$ cargo new numbers
    Creating binary (application) `numbers` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn main() {
    for n in [0i8, 1, 5, 127, -1, -5, -127, -128] {
        println!("{n:>4}  {n:08b}  {:>3}", n as u8);
    }
}
$ cargo run -q
   0  00000000    0
   1  00000001    1
   5  00000101    5
 127  01111111  127
  -1  11111111  255
  -5  11111011  251
-127  10000001  129
-128  10000000  128
```

- The positive `i8`s are plain binary: 5 is `00000101`, and 127, the largest, is `01111111`.
- The negative ones are **two's complement**, which the Reference names for every signed type: "The signed two's complement integer types consist of" `i8` to `i128`. A negative `n` is stored as `2⁸ + n`: -1 is `11111111`, which as a `u8` is 255, and -128 is `10000000`, 128.
- The top bit is set for every negative number, and only for them, so it works as a sign. But it isn't only a sign: -1 isn't `10000001`, which is -127.
- `n as u8` keeps the bits and reads them as unsigned, the "no-op" cast of lesson 5. That's how the third column shows the bits as a number.

Two's complement is what the processor's adder needs: adding 1 to `11111111` gives `00000000` with a carry out of the top, which is -1 + 1 = 0. The same circuit adds signed and unsigned numbers.

## Negating

To negate a two's complement number, invert its bits and add 1:

```console runnable
$ cat src/main.rs
fn main() {
    let n = 5i8;
    println!("{:08b}  n", n);
    println!("{:08b}  !n", !n);
    println!("{:08b}  !n + 1 = {}", !n + 1, !n + 1);

    let min = i8::MIN;
    let wrapped = (!min).wrapping_add(1);
    println!("{:08b}  !min wrapping_add 1 = {}", wrapped, wrapped);
    println!("checked_neg: {:?}", min.checked_neg());
    println!("checked_abs: {:?}", min.checked_abs());
    println!("unsigned_abs: {}", min.unsigned_abs());
    println!("wrapping_abs: {}", min.wrapping_abs());
}
$ cargo run -q
00000101  n
11111010  !n
11111011  !n + 1 = -5
10000000  !min wrapping_add 1 = -128
checked_neg: None
checked_abs: None
unsigned_abs: 128
wrapping_abs: -128
```

- `!n` inverts every bit. `00000101` becomes `11111010`, which is -6, one less than -5: `!n` is always `-n - 1`. Adding 1 gives `11111011`, -5.
- `i8::MIN`, -128, is `10000000`. Inverted it's `01111111`, 127, and adding 1 would be 128, which an `i8` can't hold: it wraps to `10000000`, -128 again. The `i8`s run from -128 to 127, and -128 is the one with no positive.
- `checked_neg` "Computes -self, returning None if self == MIN", and `checked_abs` is the same for the absolute value.
- `unsigned_abs` "Computes the absolute value of self without any wrapping or panicking": it returns a `u8`, which has room for 128.
- `wrapping_abs` wraps: for `MIN`, "this function returns MIN itself", still -128.

Plain `-min` is checked in a debug build. `black_box` hides the value from the compiler: without it, the compiler sees the overflow coming and refuses to build, with the `arithmetic_overflow` lint that lesson 8 shows:

```console runnable
$ cat src/main.rs
use std::hint::black_box;

fn main() {
    let min = black_box(i8::MIN);
    println!("{}", -min);
}
$ cargo run -q

thread 'main' (14885) panicked at src/main.rs:5:20:
attempt to negate with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- "attempt to negate with overflow", at the `-min` in line 5. A release build doesn't check, and gives -128.

## Widening

Lesson 5 said a signed number sign-extends when it's cast to a wider type. Here are the bits:

```console runnable
$ cat src/main.rs
fn main() {
    let n = -5i8;
    println!("{:08b}           as i8", n);
    println!("{:016b}   as i16", n as i16);
    println!("{:016b}   as u8 as u16", n as u8 as u16);
    println!("{:016b}   as i16 as u16", n as i16 as u16);
}
$ cargo run -q
11111011           as i8
1111111111111011   as i16
0000000011111011   as u8 as u16
1111111111111011   as i16 as u16
```

- `-5i8 as i16` copies the sign bit into the new high byte: `11111111 11111011` is -5 as an `i16`.
- `-5i8 as u8 as u16` first makes it 251, an unsigned number, which zero-extends: `00000000 11111011` is 251.
- `as i16 as u16` sign-extends, then reads the 16 bits as unsigned: 65531. The order of the casts decides which bits appear.

## Byte order

An integer wider than a byte is stored in several bytes, and which one comes first is the machine's choice: **little-endian** puts the least significant byte first, and **big-endian** the most significant. Rust can give a number's bytes in either order:

```console runnable
$ cat src/main.rs
fn main() {
    let n = 0x1234_5678u32;
    println!("le: {:02x?}", n.to_le_bytes());
    println!("be: {:02x?}", n.to_be_bytes());
    println!("ne: {:02x?}", n.to_ne_bytes());
    println!("little-endian target: {}", cfg!(target_endian = "little"));

    let bytes = [0x12, 0x34, 0x56, 0x78];
    println!("from_be_bytes: {:#x}", u32::from_be_bytes(bytes));
    println!("from_le_bytes: {:#x}", u32::from_le_bytes(bytes));
    println!("swap_bytes:    {:#x}", n.swap_bytes());

    println!("-2i16 be: {:?}", (-2i16).to_be_bytes());
    println!("1.0f32 be: {:02x?}", 1.0f32.to_be_bytes());
}
$ cargo run -q
le: [78, 56, 34, 12]
be: [12, 34, 56, 78]
ne: [78, 56, 34, 12]
little-endian target: true
from_be_bytes: 0x12345678
from_le_bytes: 0x78563412
swap_bytes:    0x78563412
-2i16 be: [255, 254]
1.0f32 be: [3f, 80, 00, 00]
```

- `0x1234_5678u32.to_le_bytes()` is `[78, 56, 34, 12]`, low byte first, and `to_be_bytes()` is `[12, 34, 56, 78]`, "in big-endian (network) byte order". `{:02x?}` prints each byte in hex.
- `to_ne_bytes` uses the machine's own order, "native byte order", which is little-endian on this machine: `cfg!(target_endian = "little")` is true. The documentation's advice: "portable code should use to_be_bytes or to_le_bytes, as appropriate, instead."
- `from_be_bytes([0x12, 0x34, 0x56, 0x78])` reads the bytes as big-endian and gets `0x12345678` back. The same bytes read as little-endian are `0x78563412`, which is what `swap_bytes` makes of the number too.
- `-2i16` is `0xfffe` in two's complement, so its big-endian bytes are 255 and 254.
- Floats have bytes too: `1.0f32` is `3f 80 00 00`, which the second half of this lesson takes apart.

These numbers are in memory in the native order, which a pointer to them can show:

```console runnable
$ cat src/main.rs
fn main() {
    let numbers: [u16; 2] = [0x0102, 0x0304];
    let address = numbers.as_ptr() as usize;
    println!("{:#x} is aligned to 2: {}", address, address % 2 == 0);
    let bytes: Vec<u8> = numbers.iter().flat_map(|n| n.to_ne_bytes()).collect();
    println!("{bytes:02x?}");
}
$ cargo run -q
0xfffff04d12ac is aligned to 2: true
[02, 01, 04, 03]
```

- The array's address is even, as a `[u16]` must be: lesson 1's alignment.
- Its 4 bytes, read in memory order, are `02 01 04 03`: each `u16`'s low byte first. Memory is little-endian here, and that's the order `to_ne_bytes` gives.

File formats and network protocols fix one order, whatever machine reads them. A reader for a big-endian header, which would give the same answer on any machine:

```console runnable
$ cat src/main.rs
fn read_u16(buf: &[u8], at: usize) -> Option<u16> {
    let bytes = buf.get(at..at + 2)?;
    Some(u16::from_be_bytes(bytes.try_into().unwrap()))
}

fn main() {
    let packet = [0x00, 0x2a, 0x01, 0x00, b'h', b'i'];
    println!("{:?}", read_u16(&packet, 0));
    println!("{:?}", read_u16(&packet, 2));
    println!("{:?}", read_u16(&packet, 5));

    let two: &[u8] = &packet[0..2];
    let array: Result<[u8; 4], _> = two.try_into();
    println!("{array:?}");
}
$ cargo run -q
Some(42)
Some(256)
None
Err(TryFromSliceError(()))
```

- `read_u16` takes the two bytes at `at` with `buf.get(at..at + 2)`, which is `None` when they aren't all there, and `?` returns that `None`.
- `bytes.try_into()` turns a `&[u8]` of length 2 into a `[u8; 2]`, which is what `from_be_bytes` takes. `TryFrom` again, as in lesson 5.
- `00 2a` is 42, and `01 00` is 256. At 5 there's only 1 byte, so `None`.
- A slice of the wrong length doesn't convert: 2 bytes into a `[u8; 4]` is `Err(TryFromSliceError(()))`.

This lesson's first task writes a header like this one, both ways.

## Floats: sign, exponent, fraction

An `f32` is IEEE 754's "binary32", and an `f64` "binary64", as the Reference says. Both are three fields:

- a **sign**, 1 bit, set for negative numbers;
- an **exponent**, 8 bits in an `f32` and 11 in an `f64`, stored with a **bias** added, 127 for an `f32`, so that it's never negative;
- a **fraction**, 23 bits in an `f32` and 52 in an `f64`: the bits after the binary point of a number between 1 and 2.

The value is `1.fraction × 2^(exponent − 127)`, made negative when the sign is set. `to_bits` gives a float's bits as an integer, "Raw transmutation to u64" for an `f64` and to `u32` for an `f32`, and shifts and masks split it:

```console runnable
$ cat src/main.rs
fn fields(x: f32) {
    let bits = x.to_bits();
    let sign = bits >> 31;
    let exponent = (bits >> 23) & 0xff;
    let fraction = bits & 0x7f_ffff;
    println!(
        "{:>14e}  {:032b}  sign {} exponent {:>3} fraction {:#08x}",
        x, bits, sign, exponent, fraction
    );
}

fn main() {
    for x in [1.0f32, 2.0, 3.0, 0.5, -1.0, 0.1, 1e30] {
        fields(x);
    }
}
$ cargo run -q
           1e0  00111111100000000000000000000000  sign 0 exponent 127 fraction 0x000000
           2e0  01000000000000000000000000000000  sign 0 exponent 128 fraction 0x000000
           3e0  01000000010000000000000000000000  sign 0 exponent 128 fraction 0x400000
          5e-1  00111111000000000000000000000000  sign 0 exponent 126 fraction 0x000000
          -1e0  10111111100000000000000000000000  sign 1 exponent 127 fraction 0x000000
          1e-1  00111101110011001100110011001101  sign 0 exponent 123 fraction 0x4ccccd
          1e30  01110001010010011111001011001010  sign 0 exponent 226 fraction 0x49f2ca
```

- 1.0 is `1.0 × 2⁰`: the exponent field is 0 + 127, and the fraction is 0.
- 2.0 is `1.0 × 2¹`, exponent 128. 3.0 is `1.5 × 2¹`: the fraction's first bit, worth ½, is set, `0x400000`.
- 0.5 is `1.0 × 2⁻¹`, exponent 126. -1.0 is 1.0 with the sign bit set: the other bits are the same.
- 0.1 is `1.6 × 2⁻⁴`, and 0.6 in binary is `0.1001 1001 1001…`, repeating forever. 23 bits cut it off, and the last one rounds up: the fraction is `0x4ccccd`. An `f32` can't hold 0.1, only the float nearest to it.
- 1e30 is about `1.58 × 2⁹⁹`, exponent 226. The exponent covers a huge range; the fraction is how precisely.

`to_bits` isn't `as`: `1.0f32 as u32` is 1, a conversion of the value, and `1.0f32.to_bits()` is `0x3f800000`, the bits. The documentation: "to_bits() is not casting!"

## Zeros, infinities, NaNs, subnormals

The smallest and largest exponents are kept for special values. `classify` says which kind a float is:

```console runnable
$ cat src/main.rs
fn main() {
    let values = [
        ("0.0", 0.0f32),
        ("-0.0", -0.0),
        ("INFINITY", f32::INFINITY),
        ("NEG_INFINITY", f32::NEG_INFINITY),
        ("NAN", f32::NAN),
        ("MAX", f32::MAX),
        ("MIN_POSITIVE", f32::MIN_POSITIVE),
        ("from_bits(1)", f32::from_bits(1)),
    ];
    for (name, x) in values {
        println!("{:>13} {:032b} {:?}", name, x.to_bits(), x.classify());
    }
}
$ cargo run -q
          0.0 00000000000000000000000000000000 Zero
         -0.0 10000000000000000000000000000000 Zero
     INFINITY 01111111100000000000000000000000 Infinite
 NEG_INFINITY 11111111100000000000000000000000 Infinite
          NAN 01111111110000000000000000000000 Nan
          MAX 01111111011111111111111111111111 Normal
 MIN_POSITIVE 00000000100000000000000000000000 Normal
 from_bits(1) 00000000000000000000000000000001 Subnormal
```

- **Zero** is all zero bits, and there's a second zero, with the sign bit set: `-0.0`.
- **Infinite**: the exponent all ones, 255, and the fraction 0. `NEG_INFINITY` has the sign bit set.
- **Nan**, "not a number": the exponent all ones and the fraction anything but 0. `f32::NAN` here has the fraction's top bit set, which makes it a "quiet" NaN. Any other non-zero fraction is a NaN too: "a plethora of bit patterns are considered to be NaN".
- **Normal**: every float with an exponent from 1 to 254. `MAX` has the largest exponent and an all-ones fraction, about 3.4e38. `MIN_POSITIVE` is the smallest normal one, `1.0 × 2⁻¹²⁶`.
- **Subnormal**: an exponent of 0 and a fraction that isn't. These go below `MIN_POSITIVE` with less precision: they're `0.fraction × 2⁻¹²⁶`, with no leading 1. `from_bits(1)` is the smallest positive `f32`, `2⁻¹⁴⁹`.

## Why 0.1 + 0.2 isn't 0.3

`f64` works the same, with more bits. 0.1, 0.2 and 0.3 are each rounded to the nearest `f64`, and so is their sum:

```console runnable
$ cat src/main.rs
fn main() {
    let sum: f64 = 0.1 + 0.2;
    println!("{sum}");
    println!("{:.20}", 0.1);
    println!("{:.20}", sum);
    println!("{:.20}", 0.3);
    println!("{:#x}", sum.to_bits());
    println!("{:#x}", 0.3f64.to_bits());
    println!("{}", sum.to_bits() - 0.3f64.to_bits());
    println!("{}", sum - 0.3);
    println!("{}", f64::EPSILON);
}
$ cargo run -q
0.30000000000000004
0.10000000000000000555
0.30000000000000004441
0.29999999999999998890
0x3fd3333333333334
0x3fd3333333333333
1
0.00000000000000005551115123125783
0.0000000000000002220446049250313
```

- `0.1 + 0.2` prints as `0.30000000000000004`. Rust prints the shortest decimal that reads back as the same float, and `0.3` would read back as a different one.
- `{:.20}` prints 20 digits after the point, and shows what's stored: 0.1 is a little more than 0.1, and so is the sum, while `0.3` is a little less than 0.3.
- The two `to_bits` differ in the last bit: `0x3fd3333333333334` and `…33`. The sum is the float right after `0.3`'s.
- The difference is about 5.55e-17, which is `2⁻⁵⁴`: the gap between two floats near 0.3.
- `f64::EPSILON` is 2.22e-16, the "Machine epsilon value for f64", "the difference between 1.0 and the next larger representable number". Near 0.3 the gap is a quarter of that, since 0.3 is between ¼ and ½.

So `0.1 + 0.2 == 0.3` is false, and comparing floats with `==` after arithmetic is a bug. A comparison within a tolerance, `(a - b).abs() < 1e-9`, is the usual fix, and the tolerance depends on the size of the numbers, since the gaps do.

## The gaps between floats

`next_up` "Returns the least number greater than self", the next float:

```console runnable
$ cat src/main.rs
fn main() {
    for x in [1.0f64, 1000.0, 1e15, 1e16, 1e300] {
        let next = x.next_up();
        println!("{:e} -> {:e}, a gap of {:e}", x, next, next - x);
    }
    println!("{}", 1.0f64.next_up() - 1.0 == f64::EPSILON);
    println!("{}", 1e16 + 1.0 == 1e16);
    println!("{:?}", 0.0f64.next_up());
    println!("{:?}", 0.0f64.next_down());
}
$ cargo run -q
1e0 -> 1.0000000000000002e0, a gap of 2.220446049250313e-16
1e3 -> 1.0000000000000001e3, a gap of 1.1368683772161603e-13
1e15 -> 1.0000000000000001e15, a gap of 1.25e-1
1e16 -> 1.0000000000000002e16, a gap of 2e0
1e300 -> 1.0000000000000002e300, a gap of 1.487016908477783e284
true
true
5e-324
-5e-324
```

- At 1.0 the gap is `2⁻⁵²`, `f64::EPSILON`: `1.0f64.next_up() - 1.0 == f64::EPSILON` is true.
- At 1000 it's `2⁻⁴³`, about 1.1e-13. Each power of 2 doubles the gap, since the fraction always has 52 bits.
- At 1e15 the gap is 0.125, and at 1e16 it's 2. Above `2⁵³`, 9,007,199,254,740,992, not every integer is an `f64`: `1e16 + 1.0` rounds back to `1e16`.
- At 1e300 the gap is about 1.5e284.
- `0.0f64.next_up()` is `5e-324`, the smallest subnormal `f64`, and `next_down` gives the same with a minus sign.

The second task of this lesson counts the floats between two numbers, `next_up` steps, from their bits.

## Two zeros and many NaNs

```console runnable
$ cat src/main.rs
fn main() {
    let zero = 0.0f64;
    let negative = -0.0f64;
    println!("{}", zero == negative);
    println!("{:#x} {:#x}", zero.to_bits(), negative.to_bits());
    println!("{} {}", 1.0 / zero, 1.0 / negative);
    println!("{}", negative.is_sign_negative());

    let nan = f64::NAN;
    let other = 0.0f64 / zero;
    println!("{:#x} {:#x}", nan.to_bits(), other.to_bits());
    println!("{} {}", nan.is_nan(), other.is_nan());
    println!("{:?}", nan.partial_cmp(&1.0));
    println!("{} {}", nan.max(1.0), nan.min(1.0));
    println!("{:?}", f64::from_bits(0x7ff8_0000_0000_0001));
}
$ cargo run -q
true
0x0 0x8000000000000000
inf -inf
true
0x7ff8000000000000 0x7ff8000000000000
true true
None
1 1
NaN
```

- `0.0 == -0.0` is true, though their bits differ in the sign: `0x0` and `0x8000000000000000`.
- They aren't interchangeable: `1.0 / 0.0` is `inf`, and `1.0 / -0.0` is `-inf`. `is_sign_negative` tells them apart.
- `f64::NAN` and `0.0 / 0.0` are both NaN, with the same bits here, `0x7ff8000000000000`. That's this processor's choice, not a promise: "nothing is guaranteed about the specific bit pattern chosen here: both payload and sign are arbitrary."
- `nan.partial_cmp(&1.0)` is `None`: a NaN is neither less, nor equal, nor greater than anything, itself included. That's why `f64` is `PartialOrd` and not `Ord`.
- `nan.max(1.0)` and `nan.min(1.0)` are both 1. `max` "Returns the maximum of the two numbers, ignoring NaN": when one is NaN, the other is returned.
- `from_bits(0x7ff8_0000_0000_0001)` is a NaN with a 1 in its fraction, its **payload**, and prints as plain `NaN`.

## A total order

Sorting floats needs every pair to compare, and NaN doesn't. `total_cmp` puts every float in one order, the IEEE 754 "totalOrder predicate":

```console runnable
$ cat src/main.rs
fn main() {
    let mut v = [3.0, -0.0, f64::NAN, 0.0, -1.0, -f64::NAN, f64::INFINITY];
    v.sort_by(|a, b| a.total_cmp(b));
    println!("{v:?}");
    println!("{:?}", (-0.0f64).total_cmp(&0.0));
    println!("{:?}", (-0.0f64).partial_cmp(&0.0));
    println!("{:?}", f64::NAN.total_cmp(&f64::NAN));

    for x in [-f64::NAN, -1.0, -0.0, 0.0, 1.0, f64::NAN] {
        let bits = x.to_bits() as i64;
        let key = bits ^ (((bits >> 63) as u64) >> 1) as i64;
        println!("{:>5} {:>20} {:>20}", format!("{x:?}"), bits, key);
    }
}
$ cargo run -q
[NaN, -1.0, -0.0, 0.0, 3.0, inf, NaN]
Less
Some(Equal)
Equal
  NaN    -2251799813685248 -9221120237041090561
 -1.0 -4616189618054758400 -4607182418800017409
 -0.0 -9223372036854775808                   -1
  0.0                    0                    0
  1.0  4607182418800017408  4607182418800017408
  NaN  9221120237041090560  9221120237041090560
```

- The sorted array begins with a NaN and ends with one. The first is `-f64::NAN`, a NaN with the sign bit set, though `{:?}` prints both as `NaN`. The documented order runs from "negative quiet NaN", through "negative infinity", the negative numbers, "negative zero" and "positive zero", to "positive quiet NaN".
- `(-0.0).total_cmp(&0.0)` is `Less`, while `partial_cmp` says `Equal`. The documentation: "they consider negative and positive zero equal, while total_cmp doesn't."
- `NAN.total_cmp(&NAN)` is `Equal`: the same bits.

The order follows the bits. For floats with the sign bit clear, the bits read as an `i64` are already in order: a larger exponent is a larger number, and with the same exponent, a larger fraction is. For negative floats, the sign bit makes the `i64` negative, but the order is backwards: a larger magnitude is a smaller float, and a larger `i64`. Flipping every bit except the sign fixes that:

- `bits >> 63` is all ones for a negative float, since `>>` on an `i64` copies the sign bit, and all zeros for a positive one.
- `as u64 >> 1` clears the top bit of that mask, leaving every bit but the sign.
- `bits ^ mask` flips those bits for negative floats, and leaves positive ones alone.

The keys in the table rise from the negative NaN to the positive one, with -0.0 at -1, just below 0.0's 0. That XOR is the line `total_cmp` runs in the standard library's source, followed by an integer comparison.

With `partial_cmp` and an `unwrap`, the sort meets a NaN and panics:

```console runnable
$ cat src/main.rs
fn main() {
    let mut v = vec![2.5, f64::NAN, 1.0];
    v.sort_by(|a, b| a.partial_cmp(b).unwrap());
    println!("{v:?}");
}
$ cargo run -q

thread 'main' (15275) panicked at src/main.rs:3:39:
called `Option::unwrap()` on a `None` value
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- The first comparison with the NaN gives `None`, and `unwrap` panics. `sort_by(|a, b| a.total_cmp(b))` sorts the same `Vec` without a panic.

## Check yourself

```quiz
id: minus-one
question: "What are the bits of `-1i8`?"
options:
  - text: "`11111111`"
    correct: true
  - text: "`10000001`"
    why: "That's -127. The top bit isn't only a sign: a negative `n` is stored as `2⁸ + n`, and 256 - 1 is 255."
  - text: "`00000001` with a separate sign flag"
    why: "There's no flag: an `i8` is 8 bits, and `-1i8 as u8` is 255."
explain: "Two's complement. Adding 1 to `11111111` carries out of the top and leaves 0."
```

```quiz
id: min-neg
question: "Why is `i8::MIN.checked_neg()` `None`?"
options:
  - text: "Its negation, 128, is more than 127, the largest `i8`"
    correct: true
  - text: "`checked_neg` is `None` for every negative number"
    why: "`(-5i8).checked_neg()` is `Some(5)`. Only `MIN` has no positive."
  - text: "Negating a signed number always needs a wider type"
    why: "Only for `MIN`. Inverting `10000000` and adding 1 gives `10000000` back."
explain: "`unsigned_abs` returns 128 as a `u8`, which has room for it."
```

```quiz
id: sign-extend
question: "What's `-5i8 as u8 as u16`?"
options:
  - text: "251: `as u8` makes it unsigned, and an unsigned number zero-extends"
    correct: true
  - text: "65531"
    why: "That's `as i16 as u16`, which sign-extends first."
  - text: "-5"
    why: "A `u16` can't be negative. The order of the casts decides the bits."
explain: "`as i16` copies the sign bit into the high byte; `as u16` from a `u8` fills it with zeros."
```

```quiz
id: be-bytes
question: "What's `0x0102u16.to_be_bytes()`, on a little-endian machine?"
options:
  - text: "`[0x01, 0x02]`"
    correct: true
  - text: "`[0x02, 0x01]`"
    why: "That's `to_le_bytes`, or `to_ne_bytes` here. `to_be_bytes` is big-endian on every machine."
  - text: "It depends on the machine"
    why: "Only `to_ne_bytes` does. The fixed orders are why file formats use them."
explain: "Big-endian is the most significant byte first, the \"network\" byte order."
```

```quiz
id: float-fields
question: "An `f32`'s exponent field is 128 and its fraction is `0x400000`, the first fraction bit. What number is it?"
options:
  - text: "3.0, which is `1.5 × 2¹`"
    correct: true
  - text: "2.0"
    why: "2.0 has a fraction of 0. The first fraction bit adds ½ to the 1."
  - text: "128.5"
    why: "The exponent is stored with 127 added: 128 means `2¹`."
explain: "The value is `1.fraction × 2^(exponent − 127)`."
```

```quiz
id: point-three
question: "Why does `0.1 + 0.2 == 0.3` give false?"
options:
  - text: "None of the three is exact in binary, and the rounded sum lands on the float after `0.3`'s"
    correct: true
  - text: "Float addition is random in the last bit"
    why: "It's exact and repeatable: the true sum, rounded to the nearest float, every time."
  - text: "`==` compares floats by their bits"
    why: "It compares values: `0.0 == -0.0` is true with different bits. The two values here differ."
explain: "Their bits were `…34` and `…33`, one float apart."
```

```quiz
id: gap
question: "Is `1e16 + 1.0 == 1e16` true for an `f64`?"
options:
  - text: "Yes: near 1e16 the floats are 2 apart, and the sum rounds back to 1e16"
    correct: true
  - text: "No: adding 1 always changes a number"
    why: "Only when there's a float between. `next_up` from 1e16 was a gap of 2."
  - text: "It's a compile error to add a small float to a large one"
    why: "It compiles, and printed true."
explain: "Above `2⁵³`, not every integer is an `f64`."
```

```quiz
id: nan-cmp
question: "What's `f64::NAN.partial_cmp(&1.0)`?"
options:
  - text: "`None`"
    correct: true
  - text: "`Some(Less)`"
    why: "NaN isn't less than anything, or greater, or equal, itself included."
  - text: "A panic"
    why: "`partial_cmp` returns `None` for that. The `unwrap` after it panicked in the sort."
explain: "That's why `f64` is `PartialOrd` and not `Ord`."
```

```quiz
id: total-cmp
question: "Where does `total_cmp` put `-0.0`?"
options:
  - text: "Just before `0.0`"
    correct: true
  - text: "Equal to `0.0`"
    why: "That's `partial_cmp`. \"they consider negative and positive zero equal, while total_cmp doesn't.\""
  - text: "Last, with the NaNs"
    why: "The NaNs are at both ends, by their sign. `-0.0` is between the negative numbers and `0.0`."
explain: "Its key was -1, and `0.0`'s was 0."
```

```command
id: endian
question: "`cfg!(target_endian = \"little\")` reads one of the compiler's configuration values. Print them all, for the machine the compiler builds for."
accept: [rustc --print cfg]
pattern: '^rustc --print[ =]cfg$'
placeholder: rustc …
```

## Practice

```task
id: wire-header
title: A big-endian header
goal: |
  `~/lab/wire-header` is a library with `Header`, a message's header. On the wire it's 7 bytes, every number big-endian: the kind, 1 byte, then the length, 2 bytes, then the sequence number, 4 bytes. `encode` is to give a header's 7 bytes, and `decode` to read the header at the start of a buffer, which may hold more after it, or give `None` when it holds fewer than 7 bytes. Both are `todo!()`s.

  `Header { kind: 1, len: 0x0102, seq: 0x0a0b_0c0d }` is `[0x01, 0x01, 0x02, 0x0a, 0x0b, 0x0c, 0x0d]`, on any machine.
hints:
  - "`to_be_bytes` gives a number's bytes most significant first, whatever the machine's own order. `copy_from_slice` copies them into part of an array: `out[1..3].copy_from_slice(&self.len.to_be_bytes())`."
  - "`bytes.get(..7)?` gives the first 7 bytes, or returns `None` from `decode` when there are fewer."
  - "`u32::from_be_bytes` takes a `[u8; 4]`. `bytes[3..7].try_into().unwrap()` turns a slice of 4 into one."
folder: /home/learner/lab/wire-header
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/wire-header/Cargo.toml ]; then
    pkg /home/learner/lab/wire-header
    cat > /home/learner/lab/wire-header/src/lib.rs <<'RS'
  /// A message's header. On the wire it's 7 bytes, every number big-endian: the kind (1 byte), the
  /// length (2 bytes) and the sequence number (4 bytes).
  #[derive(Debug, Clone, Copy, PartialEq, Eq)]
  pub struct Header {
      pub kind: u8,
      pub len: u16,
      pub seq: u32,
  }

  impl Header {
      /// The header's 7 bytes.
      pub fn encode(&self) -> [u8; 7] {
          todo!("encode {self:?}")
      }

      /// The header at the start of `bytes`, or `None` when it holds fewer than 7 bytes.
      pub fn decode(bytes: &[u8]) -> Option<Header> {
          todo!("decode {bytes:?}")
      }
  }
  RS
  fi
checks:
  - name: encode and decode are big-endian
    run: |
      sy-test /home/learner/lab/wire-header <<'RS'
      use wire_header::Header;

      const HEADER: Header = Header { kind: 1, len: 0x0102, seq: 0x0a0b_0c0d };
      const BYTES: [u8; 7] = [0x01, 0x01, 0x02, 0x0a, 0x0b, 0x0c, 0x0d];

      #[test]
      fn encode() {
          assert_eq!(HEADER.encode(), BYTES);
          let max = Header { kind: 255, len: u16::MAX, seq: u32::MAX };
          assert_eq!(max.encode(), [255; 7]);
      }

      #[test]
      fn decode() {
          assert_eq!(Header::decode(&BYTES), Some(HEADER));
          let mut longer = BYTES.to_vec();
          longer.extend_from_slice(b"payload");
          assert_eq!(Header::decode(&longer), Some(HEADER));
          assert_eq!(Header::decode(&BYTES[..6]), None);
          assert_eq!(Header::decode(&[]), None);
      }

      #[test]
      fn round_trips() {
          for i in 0..1000u32 {
              let header = Header {
                  kind: i.to_be_bytes()[3],
                  len: u16::try_from(i * 61 % 65_536).unwrap(),
                  seq: i.wrapping_mul(2_654_435_761),
              };
              assert_eq!(Header::decode(&header.encode()), Some(header));
          }
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/wire-header
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/wire-header
  cat > src/lib.rs <<'RS'
  /// A message's header. On the wire it's 7 bytes, every number big-endian: the kind (1 byte), the
  /// length (2 bytes) and the sequence number (4 bytes).
  #[derive(Debug, Clone, Copy, PartialEq, Eq)]
  pub struct Header {
      pub kind: u8,
      pub len: u16,
      pub seq: u32,
  }

  impl Header {
      /// The header's 7 bytes.
      pub fn encode(&self) -> [u8; 7] {
          let mut out = [0; 7];
          out[0] = self.kind;
          out[1..3].copy_from_slice(&self.len.to_be_bytes());
          out[3..7].copy_from_slice(&self.seq.to_be_bytes());
          out
      }

      /// The header at the start of `bytes`, or `None` when it holds fewer than 7 bytes.
      pub fn decode(bytes: &[u8]) -> Option<Header> {
          let bytes = bytes.get(..7)?;
          Some(Header {
              kind: bytes[0],
              len: u16::from_be_bytes([bytes[1], bytes[2]]),
              seq: u32::from_be_bytes(bytes[3..7].try_into().unwrap()),
          })
      }
  }
  RS
  cargo build
```

```task
id: ulps
title: How far apart two floats are
goal: |
  `~/lab/ulps` is a library with one function, `ulps_apart(a, b)`: how many floats apart `a` and `b` are, which is how many steps of `next_up` go from the smaller to the larger. It's 0 when they're equal, 0 for `0.0` and `-0.0`, which compare equal, and `None` when either is NaN. It's a `todo!()`.

  `ulps_apart(1.0, 1.0 + f64::EPSILON)` is `Some(1)`, and `ulps_apart(0.1 + 0.2, 0.3)` is `Some(1)` too: the sum is the next float after `0.3`. Write it from the floats' bits.
hints:
  - "For floats of the same sign, the bits as an integer are in the same order as the floats: the next float up from a positive `x` is `f64::from_bits(x.to_bits() + 1)`."
  - "Negative floats have the sign bit set, and a larger magnitude is a smaller float. Turn the bits into a key that's in the floats' order: the bits as they are for a positive float, and minus the magnitude, `-(bits & 0x7fff_ffff_ffff_ffff)`, for a negative one."
  - "`u64::cast_signed` reinterprets the bits as an `i64`, and `i64::abs_diff` gives the distance between two keys as a `u64`, which can't overflow."
folder: /home/learner/lab/ulps
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/ulps/Cargo.toml ]; then
    pkg /home/learner/lab/ulps
    cat > /home/learner/lab/ulps/src/lib.rs <<'RS'
  /// How many floats apart `a` and `b` are: the steps of `next_up` from the smaller to the larger.
  /// 0 when they're equal, 0.0 and -0.0 included, and `None` when either is NaN.
  pub fn ulps_apart(a: f64, b: f64) -> Option<u64> {
      todo!("how far apart {a} and {b} are")
  }
  RS
  fi
checks:
  - name: ulps_apart counts the steps of next_up
    run: |
      sy-test /home/learner/lab/ulps <<'RS'
      use ulps::ulps_apart;

      #[test]
      fn examples() {
          assert_eq!(ulps_apart(1.0, 1.0), Some(0));
          assert_eq!(ulps_apart(1.0, 1.0 + f64::EPSILON), Some(1));
          assert_eq!(ulps_apart(0.1 + 0.2, 0.3), Some(1));
          assert_eq!(ulps_apart(0.0, -0.0), Some(0));
          assert_eq!(ulps_apart(-0.0, f64::from_bits(1)), Some(1));
          assert_eq!(ulps_apart(f64::NEG_INFINITY, f64::INFINITY), Some(0xffe0_0000_0000_0000));
      }

      #[test]
      fn nan() {
          assert_eq!(ulps_apart(f64::NAN, 1.0), None);
          assert_eq!(ulps_apart(1.0, -f64::NAN), None);
          assert_eq!(ulps_apart(f64::NAN, f64::NAN), None);
      }

      #[test]
      fn steps_of_next_up() {
          let starts = [1.0, -1.0, 1e300, -1e-300, -f64::from_bits(3), -1000.5, f64::from_bits(f64::MAX.to_bits() - 3)];
          for start in starts {
              let mut x = start;
              for steps in 0..5u64 {
                  assert_eq!(ulps_apart(start, x), Some(steps), "{start:e} to {x:e}");
                  assert_eq!(ulps_apart(x, start), Some(steps), "{x:e} to {start:e}");
                  x = x.next_up();
              }
          }
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/ulps
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/ulps
  cat > src/lib.rs <<'RS'
  /// `x`'s place among all floats: larger for a larger float, and the same for 0.0 and -0.0.
  fn key(x: f64) -> i64 {
      let bits = x.to_bits().cast_signed();
      if bits < 0 { -(bits & i64::MAX) } else { bits }
  }

  /// How many floats apart `a` and `b` are: the steps of `next_up` from the smaller to the larger.
  /// 0 when they're equal, 0.0 and -0.0 included, and `None` when either is NaN.
  pub fn ulps_apart(a: f64, b: f64) -> Option<u64> {
      if a.is_nan() || b.is_nan() {
          return None;
      }
      Some(key(a).abs_diff(key(b)))
  }
  RS
  cargo build
```
