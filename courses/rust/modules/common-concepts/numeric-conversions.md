---
id: numeric-conversions
title: Numeric conversions
summary: "Rust never turns a number of one type into another by itself. Convert with `as`, which always succeeds and may change the value; with `From` and `Into`, which exist only where nothing can be lost; with `TryFrom` and `TryInto`, which tell you when a value does not fit; and turn text into numbers with `parse`. Every rule here is shown on real output, including the ones that surprise."
minutes: 40
objectives:
  - Read the errors rustc gives for mixed number types, and fix them with a conversion
  - Predict what `as` does to integers (truncation, sign changes), to floats (rounding toward zero, saturation, NaN) and to `char` and `bool`
  - Convert without loss with `From` and `Into`, and with a check with `TryFrom` and `TryInto`
  - Parse numbers from text with `parse` and `from_str_radix`, read their errors, and format numbers back in other bases
sources:
  - title: The Rust Reference, Type cast expressions
    url: https://doc.rust-lang.org/reference/expressions/operator-expr.html#type-cast-expressions
  - title: The Rust Standard Library, trait From
    url: https://doc.rust-lang.org/std/convert/trait.From.html
  - title: The Rust Standard Library, trait TryFrom
    url: https://doc.rust-lang.org/std/convert/trait.TryFrom.html
  - title: The Rust Standard Library, str::parse
    url: https://doc.rust-lang.org/std/primitive.str.html#method.parse
resources:
  - title: IntErrorKind
    url: https://doc.rust-lang.org/std/num/enum.IntErrorKind.html
    kind: reference
    note: Every reason `parse` can give for refusing a string as an integer, `Empty`, `InvalidDigit`, `PosOverflow` and `NegOverflow` among them.
  - title: Module std::fmt
    url: https://doc.rust-lang.org/std/fmt/index.html
    kind: reference
    note: The full format-spec language behind `{:x}`, `{:#b}`, `{:>6}` and `{:06}`.
  - title: Primitive type u8, from_str_radix
    url: https://doc.rust-lang.org/std/primitive.u8.html#method.from_str_radix
    kind: reference
    note: Parsing in bases 2 to 36; every integer type has the same method.
---

## No conversion unless you ask

Every `u8` fits in a `u32`, and still Rust will not add the two:

```console runnable
$ cd /home/learner/lab/conversions
$ cargo new casts
    Creating binary (application) `casts` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd casts
$ cat src/main.rs
fn main() {
    let small: u8 = 200;
    let big: u32 = 1_000;
    let total = big + small;
    println!("{total}");
}
$ cargo build
   Compiling casts v0.1.0 (/home/learner/lab/conversions/casts)
error[E0308]: mismatched types
 --> src/main.rs:4:23
  |
4 |     let total = big + small;
  |                       ^^^^^ expected `u32`, found `u8`

error[E0277]: cannot add `u8` to `u32`
   --> src/main.rs:4:21
    |
  4 |     let total = big + small;
    |                     ^ no implementation for `u32 + u8`
    |
    = help: the trait `Add<u8>` is not implemented for `u32`
help: the following other types implement trait `Add<Rhs>`
…
Some errors have detailed explanations: E0277, E0308.
For more information about an error, try `rustc --explain E0277`.
error: could not compile `casts` (bin "casts") due to 2 previous errors
```

Two errors for one `+`:

- [E0308](https://doc.rust-lang.org/error_codes/E0308.html), mismatched types: `big` is a `u32`, so `+` wants a `u32` on its right, and `small` is a `u8`.
- [E0277](https://doc.rust-lang.org/error_codes/E0277.html), cannot add `u8` to `u32`: the label says there is "no implementation for `u32 + u8`". `+` on a `u32` is defined for a `u32` and a `&u32`, and the help, cut short here, lists those in the standard library's source; [[generics-and-traits]] covers how a trait such as `Add` is implemented.

Rust never widens or narrows a number by itself, not even when nothing could be lost. You convert it, and there are three ways to write that:

```console runnable
$ cat src/main.rs
fn main() {
    let small: u8 = 200;
    let big: u32 = 1_000;
    let total = big + small as u32;
    let also = big + u32::from(small);
    let into: u32 = small.into();
    println!("{total} {also} {into}");
}
$ cargo run -q
1200 1200 200
```

- `small as u32` is a **cast**, with the keyword `as`.
- `u32::from(small)` calls the `From` conversion from `u8` to `u32`.
- `small.into()` is the same conversion written from the other side; the type it converts to comes from the annotation, `let into: u32`.

They agree here. They differ when a value does not fit in the new type, and that is the rest of this lesson.

## `as`: a cast always succeeds

"Executing an `as` expression casts the value on the left-hand side to the type on the right-hand side." The Reference lists which casts exist: between any two number types, from `bool` and `char` to integers, from `u8` to `char`, and a few for pointers. "Any cast that does not fit either a coercion rule or an entry in the table is a compiler error." A cast that is in the table never fails and never panics, whatever the value, so when the value does not fit in the new type, the value changes.

### Between integers

```console runnable
$ cat src/main.rs
fn main() {
    let n: i32 = 300;
    println!("{} as u8 = {}", n, n as u8);
    println!("{:032b}", n);
    println!("{:>32}", format!("{:08b}", n as u8));
    println!("{}", -1i32 as u8);
    println!("{}", 255u8 as i8);
    println!("{}", -1i8 as u32);
    println!("{}", 3_000_000_000u32 as i32);
    println!("{}", -42i8 as i64);
}
$ cargo run -q
300 as u8 = 44
00000000000000000000000100101100
                        00101100
255
-1
4294967295
-1294967296
-42
```

- `300 as u8` is 44. "Casting from a larger integer to a smaller integer (e.g. u32 -> u8) will truncate": it keeps the lowest 8 bits and drops the rest. The second and third lines print the bits, lined up: 300 is `1 0010 1100` in binary, and its lowest 8 bits, `0010 1100`, are 44.
- `-1i32 as u8` is 255. A negative integer is stored in **two's complement**, where -1 is every bit set; the lowest 8 of them read as a `u8` are 255.
- `255u8 as i8` is -1. "Casting between two integers of the same size (e.g. i32 -> u32) is a no-op (Rust uses 2's complement for negative values of fixed integers)": the bits stay as they are and are read as the new type.
- `-1i8 as u32` is 4294967295. Casting to a wider type "will sign-extend if the source is signed": the new top bits copy the sign bit, so the `i8`'s eight 1s become 32, and as a `u32` that is the largest value.
- `3_000_000_000u32 as i32` is -1294967296: the same 32 bits, read as signed. 3,000,000,000 is more than `i32::MAX`, and the value comes out 2³² lower.
- `-42i8 as i64` is -42: widening a signed integer keeps the value.

So a cast to a wider type of the same signedness keeps the value, and every other integer cast keeps bits, not values, without a panic or a warning, in debug and release builds alike. That is the difference from arithmetic overflow in this module's Scalar types lesson, which panics in a debug build: a cast is assumed to mean what it says.

### A literal takes the cast's type

Casting a literal is different, because rustc gives an unsuffixed literal the type it is cast to:

```console runnable
$ cat src/main.rs
fn main() {
    let a = 300 as u8;
    println!("{a}");
}
$ cargo build
   Compiling casts v0.1.0 (/home/learner/lab/conversions/casts)
error: literal out of range for `u8`
 --> src/main.rs:2:13
  |
2 |     let a = 300 as u8;
  |             ^^^
  |
  = note: the literal `300` does not fit into the type `u8` whose range is `0..=255`
  = note: `#[deny(overflowing_literals)]` on by default

error: could not compile `casts` (bin "casts") due to 1 previous error
```

`300` is read as a `u8` and is out of range, the `overflowing_literals` lint from the Scalar types lesson. A negative literal fails earlier:

```console runnable
$ cat src/main.rs
fn main() {
    let b = -1 as u8;
    println!("{b}");
}
$ cargo build
   Compiling casts v0.1.0 (/home/learner/lab/conversions/casts)
error[E0600]: cannot apply unary operator `-` to type `u8`
 --> src/main.rs:2:13
  |
2 |     let b = -1 as u8;
  |             ^^ cannot apply unary operator `-`
  |
  = note: unsigned values cannot be negated
help: you may have meant the maximum value of `u8`
  |
2 -     let b = -1 as u8;
2 +     let b = u8::MAX;
  |

For more information about this error, try `rustc --explain E0600`.
error: could not compile `casts` (bin "casts") due to 1 previous error
```

[E0600](https://doc.rust-lang.org/error_codes/E0600.html): `1` is a `u8` here, and `-` cannot apply to an unsigned value. To cast a value, give the literal its own type with a suffix, `300i32 as u8` or `-1i32 as u8`, or cast a variable, as the program above does.

### Floats

```console runnable
$ cat src/main.rs
fn main() {
    println!("{}", 42.9_f64 as i32);
    println!("{}", -42.9_f64 as i32);
    println!("{}", 2.5_f64.round() as i32);
    println!("{}", 300.0_f64 as u8);
    println!("{}", -5.0_f64 as u8);
    println!("{}", f64::NAN as i32);
    println!("{}", f64::INFINITY as i64);
    println!("{}", 123_456_789_i32 as f32);
    println!("{}", 16_777_217_i32 as f32);
    println!("{}", 0.1_f32 as f64);
}
$ cargo run -q
42
-42
3
255
0
0
9223372036854775807
123456790
16777216
0.10000000149011612
```

- "Casting from a float to an integer will round the float towards zero": 42.9 becomes 42, and -42.9 becomes -42. To round to the nearest whole number, call `round` first: `2.5_f64.round()` is 3.0, because `round` rounds halves away from zero.
- "Values larger than the maximum integer value, including `INFINITY`, will saturate to the maximum value of the integer type", so `300.0 as u8` is 255, and values below the minimum saturate to the minimum: `-5.0 as u8` is 0. "`NaN` will return `0`". A float-to-integer cast never wraps, unlike an integer one.
- "Casting from an integer to float will produce the closest possible float": an `f32` has 24 bits of precision, so it cannot hold every integer above 2²⁴, 16,777,216. 123,456,789 becomes 123,456,790 and 16,777,217 becomes 16,777,216.
- "Casting from an f32 to an f64 is perfect and lossless", and that shows what an `f32` holds: `0.1_f32` is not exactly 0.1, and as an `f64` it prints as 0.10000000149011612. Printed as an `f32` it shows as `0.1`, the shortest text that reads back as the same `f32`.

### `char` and `bool`

```console runnable
$ cat src/main.rs
fn main() {
    println!("{}", 'A' as u32);
    println!("{}", 'Ö' as u8);
    println!("{}", '€' as u32);
    println!("{}", '€' as u8);
    println!("{}", 65u8 as char);
    println!("{}", true as i32);
    println!("{:?}", char::from_u32(0x1F980));
    println!("{:?}", char::from_u32(0xD800));
    println!("{:?} {:?}", char::from_digit(7, 10), '7'.to_digit(10));
}
$ cargo run -q
65
214
8364
172
A
1
Some('🦀')
None
Some('7') Some(7)
```

- "`char` casts to the value of the code point, then uses a numeric cast if needed": `'A'` is 65 and `'Ö'` is 214. `'€'` is code point 8364, `0x20AC`, and as a `u8` it truncates to its low byte, `0xAC`, 172.
- `u8` is the one integer that casts to `char`, because every value from 0 to 255 is a character: `65u8 as char` is `'A'`.
- `false` casts to 0 and `true` to 1.
- `char::from_u32` takes any `u32` and returns `Some(char)` or `None`. `0x1F980` is a crab, and `0xD800` is a surrogate, a code point that no `char` may hold, so it is `None`.
- `char::from_digit(7, 10)` is the digit `'7'` in base 10, and `'7'.to_digit(10)` is the number 7: digits, not code points, since `'7' as u32` is 55.

Casts that are not in the table are errors, each with a help line for the right tool:

```console runnable
$ cat src/main.rs
fn main() {
    let code: u32 = 65;
    let letter = code as char;
    let flag = 1 as bool;
    println!("{letter} {flag}");
}
$ cargo build
   Compiling casts v0.1.0 (/home/learner/lab/conversions/casts)
error[E0604]: only `u8` can be cast as `char`, not `u32`
 --> src/main.rs:3:18
  |
3 |     let letter = code as char;
  |                  ^^^^^^^^^^^^ invalid cast
  |
help: consider using `char::from_u32` instead
  |
3 -     let letter = code as char;
3 +     let letter = char::from_u32(code);
  |

error[E0054]: cannot cast `i32` as `bool`
 --> src/main.rs:4:16
  |
4 |     let flag = 1 as bool;
  |                ^^^^^^^^^
  |
help: compare with zero instead
  |
4 -     let flag = 1 as bool;
4 +     let flag = 1 != 0;
  |

Some errors have detailed explanations: E0054, E0604.
For more information about an error, try `rustc --explain E0054`.
error: could not compile `casts` (bin "casts") due to 2 previous errors
```

- [E0604](https://doc.rust-lang.org/error_codes/E0604.html): only `u8` can be cast as `char`, since most `u32` values are not characters. The help suggests `char::from_u32`, which returns an `Option`.
- [E0054](https://doc.rust-lang.org/error_codes/E0054.html): an integer cannot be cast as `bool`. A comparison says which values count as `true`: `n != 0`.

## `From` and `Into`: conversions that lose nothing

`From` is a trait in the standard library, and `u32::from(small)` calls its conversion. Its documentation sets the rule: "**Note: This trait must not fail**. The `From` trait is intended for perfect conversions. If the conversion can fail or is not perfect, use [`TryFrom`]." So the standard library implements `From` between numbers only where every value of the old type fits in the new one:

```console runnable
$ cat src/main.rs
fn main() {
    let small: u8 = 200;
    let a = u32::from(small);
    let b: u64 = small.into();
    let c = f64::from(small);
    let d = i16::from(small);
    let e = u32::from('A');
    let f = char::from(65u8);
    let g = i32::from(true);
    println!("{a} {b} {c} {d} {e} {f} {g}");
}
$ cargo run -q
200 200 200 200 65 A 1
```

A `u8` converts to any wider integer, to `i16`, which holds 0 to 255 too, and to `f64`; a `char` converts to `u32`, a `u8` to `char`, and a `bool` to any integer. `small.into()` is the same conversion: implementing `From` for a pair of types gives `Into` for free, "`From<T> for U` implies `Into<U> for T`". `into` needs to know the type it converts to, from an annotation or a function's parameter type.

Where a value might not fit, there is no `From`:

```console runnable
$ cat src/main.rs
fn main() {
    let big: i32 = 300;
    let small = u8::from(big);
    println!("{small}");
}
$ cargo build
   Compiling casts v0.1.0 (/home/learner/lab/conversions/casts)
error[E0277]: the trait bound `u8: From<i32>` is not satisfied
    --> src/main.rs:3:17
     |
   3 |     let small = u8::from(big);
     |                 ^^ the trait `From<i32>` is not implemented for `u8`
     |
help: `u8` implements trait `From<T>`
…
1168 |             const impl From<AsciiChar> for $ty {
     |             ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `From<std::ascii::Char>`
…
  37 |         const impl From<bool> for $int {
     |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `From<bool>`
…
For more information about this error, try `rustc --explain E0277`.
error: could not compile `casts` (bin "casts") due to 1 previous error
```

The help lists what a `u8` can be made from: an ASCII character and a `bool`, and nothing wider. One case surprises:

```console runnable
$ cat src/main.rs
fn main() {
    let n: u32 = 5;
    let i = usize::from(n);
    println!("{i}");
}
$ cargo build
   Compiling casts v0.1.0 (/home/learner/lab/conversions/casts)
error[E0277]: the trait bound `usize: From<u32>` is not satisfied
   --> src/main.rs:3:13
    |
  3 |     let i = usize::from(n);
    |             ^^^^^ the trait `From<u32>` is not implemented for `usize`
    |
help: `usize` implements trait `From<T>`
…
 37 |         const impl From<bool> for $int {
    |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `From<bool>`
…
 66 |         const impl From<$small> for $large {
    |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
    |         |
    |         `From<u16>`
    |         `From<u8>`
…
For more information about this error, try `rustc --explain E0277`.
error: could not compile `casts` (bin "casts") due to 1 previous error
```

Every `u32` fits in the sandbox's 64-bit `usize`, but `From` must hold on every target Rust builds for, and `usize` is as wide as a memory address there: 64 bits on the sandbox, 32 bits on many small chips, and 16 on some. The standard library's source gives the floor it relies on, C's rule that "pointer-sized integers must be at least 16 bits", so `usize` has `From<u8>` and `From<u16>` and no more.

## `TryFrom` and `TryInto`: conversions that check

"Simple and safe type conversions that may fail in a controlled way under some circumstances": `TryFrom` returns a `Result`, `Ok` with the value when it fits and `Err` when it does not.

```console runnable
$ cat src/main.rs
fn main() {
    let big: i32 = 300;
    let fits: i32 = 200;
    let negative: i32 = -1;
    println!("{:?}", u8::try_from(big));
    println!("{:?}", u8::try_from(fits));
    println!("{:?}", u8::try_from(negative));

    let n: u32 = 5;
    let i = usize::try_from(n).unwrap();
    let t: Result<u8, _> = 1_000_u16.try_into();
    println!("{i} {t:?}");

    match u8::try_from(big) {
        Ok(value) => println!("fits: {value}"),
        Err(e) => println!("error: {e}"),
    }
}
$ cargo run -q
Err(TryFromIntError(PosOverflow))
Ok(200)
Err(TryFromIntError(NegOverflow))
5 Err(TryFromIntError(PosOverflow))
error: number too large to fit in target type
```

- `u8::try_from(300)` is `Err`, with a `TryFromIntError` that says which way the value missed: `PosOverflow`, too large, or `NegOverflow`, too small, as for -1.
- `usize::try_from(n)` fills the gap `From` left. On the sandbox it always succeeds, so `unwrap`, which takes the value out of an `Ok` and panics on an `Err`, is safe here; on a 16-bit target the same code would report the values that do not fit.
- `try_into` is the same conversion from the other side, like `into`: the annotation `Result<u8, _>` gives the type, and `_` asks rustc to fill in the error type.
- Printed with `{}`, the error explains itself: "number too large to fit in target type".

The Compound types lesson ended with an index of the wrong type. Here are both ways to convert one:

```console runnable
$ cat src/main.rs
fn main() {
    let a = [1, 2, 3, 4, 5];
    let i: i32 = 2;
    println!("{}", a[i as usize]);

    let j: i32 = -1;
    println!("{}", j as usize);
    match usize::try_from(j) {
        Ok(k) => println!("{:?}", a.get(k)),
        Err(e) => println!("{j} is not an index: {e}"),
    }
}
$ cargo run -q
3
18446744073709551615
-1 is not an index: number too small to fit in target type
```

`i as usize` works for 2, but `-1 as usize` is 18446744073709551615, `usize::MAX`, an index far past the end of any array. `usize::try_from` refuses it instead: "number too small to fit in target type".

Which one to use:

| You want | Use | If the value does not fit |
| --- | --- | --- |
| a conversion that can never lose anything | `T::from(x)` or `x.into()` | it does not compile |
| a conversion that may not fit, checked | `T::try_from(x)` or `x.try_into()` | `Err(TryFromIntError)` |
| the bits, or a float rounded toward zero and saturated | `x as T` | the value changes, silently |

Prefer `from` and `try_from`. Reach for `as` when its rule is what you want, such as the low byte of a number, or a float rounded and clamped into an integer type.

## Text to numbers: `parse`

The guessing game turned a line of input into a number with `guess.trim().parse()`. `parse` reads a string as any type that implements the standard library's `FromStr` trait, and returns a `Result`, so it needs to know the type: from an annotation, or from the **turbofish**, `::<T>` after the method's name, which std's documentation calls "the syntax affectionately known as the 'turbofish'".

```console runnable
$ cd /home/learner/lab/conversions
$ cargo new parsing
    Creating binary (application) `parsing` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd parsing
$ cat src/main.rs
fn main() {
    let a: u8 = "42".parse().unwrap();
    let b = "42".parse::<i64>().unwrap();
    let c: f64 = "2.5".parse().unwrap();
    let d: bool = "true".parse().unwrap();
    let e: char = "x".parse().unwrap();
    println!("{a} {b} {c} {d} {e}");

    for text in ["255", "256", "-1", "12a", "", " 7", "+7"] {
        println!("{text:?} -> {:?}", text.parse::<u8>());
    }
}
$ cargo run -q
42 42 2.5 true x
"255" -> Ok(255)
"256" -> Err(ParseIntError { kind: PosOverflow })
"-1" -> Err(ParseIntError { kind: InvalidDigit })
"12a" -> Err(ParseIntError { kind: InvalidDigit })
"" -> Err(ParseIntError { kind: Empty })
" 7" -> Err(ParseIntError { kind: InvalidDigit })
"+7" -> Ok(7)
```

- Numbers, `bool` and `char` all parse, each from its own text.
- `"256"` does not fit in a `u8`: `PosOverflow`.
- `"-1"` is `InvalidDigit` for a `u8`, which has no sign to parse; a leading `+` is accepted.
- `""` is `Empty`.
- `" 7"` is `InvalidDigit`: `parse` does not skip spaces, and a line read from the keyboard ends in a newline. Call `trim` first, as the guessing game did.

Printed with `{}`, each error says what went wrong:

```console runnable
$ cat src/main.rs
fn main() {
    for text in ["256", "-1", "", "4.5"] {
        match text.parse::<u8>() {
            Ok(n) => println!("{text:?}: {n}"),
            Err(e) => println!("{text:?}: {e}"),
        }
    }
    match "4,5".parse::<f64>() {
        Ok(x) => println!("{x}"),
        Err(e) => println!("\"4,5\": {e}"),
    }
    println!("{:?} {:?}", "1e3".parse::<f64>(), "-inf".parse::<f64>());
}
$ cargo run -q
"256": number too large to fit in target type
"-1": invalid digit found in string
"": cannot parse integer from empty string
"4.5": invalid digit found in string
"4,5": invalid float literal
Ok(1000.0) Ok(-inf)
```

A `u8` takes whole numbers only, so `"4.5"` is an invalid digit too. Floats have their own error, `invalid float literal`, for `"4,5"`: a comma is not a decimal point to `parse`, whatever the language of the person typing. Float text may use an exponent, `"1e3"`, and the words `inf` and `NaN`.

`unwrap` on an `Err` panics with the error's `Debug` form:

```console runnable
$ cat src/main.rs
fn main() {
    let n: u32 = "abc".parse().unwrap();
    println!("{n}");
}
$ cargo run -q

thread 'main' (13266) panicked at src/main.rs:2:32:
called `Result::unwrap()` on an `Err` value: ParseIntError { kind: InvalidDigit }
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

## Other bases

`parse` reads base 10. `from_str_radix` takes the base as its second argument, from 2 to 36, and the formatting specs print a number in base 16, 8 or 2:

```console runnable
$ cat src/main.rs
fn main() {
    println!("{:?}", u8::from_str_radix("ff", 16));
    println!("{:?}", u32::from_str_radix("1010", 2));
    println!("{:?}", i32::from_str_radix("-7f", 16));
    println!("{:?}", u8::from_str_radix("0xff", 16));

    let n = 255;
    println!("{n:x} {n:X} {n:#x} {n:o} {n:b} {n:#b}");
    let text = n.to_string();
    let padded = format!("[{n:>6}] [{n:<6}] [{n:06}]");
    println!("{text} {padded}");
}
$ cargo run -q
Ok(255)
Ok(10)
Ok(-127)
Err(ParseIntError { kind: InvalidDigit })
ff FF 0xff 377 11111111 0b11111111
255 [   255] [255   ] [000255]
```

- `"ff"` in base 16 is 255, `"1010"` in base 2 is 10, and a sign is allowed for signed types.
- A prefix such as `0x` is not: `from_str_radix` reads digits only.
- `{:x}` and `{:X}` print lowercase and uppercase hex, `{:o}` octal and `{:b}` binary. `#` adds the prefix: `{:#x}` is `0xff` and `{:#b}` is `0b11111111`.
- `to_string` turns any number into a `String`, and `format!` builds one with format specs: `{:>6}` pads to 6 columns on the left, `{:<6}` on the right, and `{:06}` with zeros.

## Check yourself

```quiz
id: truncate
question: "`let n: i32 = 300;` What is `n as u8`?"
options:
  - text: "44"
    correct: true
  - text: "255"
    why: Integer casts do not saturate; float-to-integer casts do.
  - text: A panic in a debug build
    why: Casts never panic. Overflow in arithmetic does, in a debug build.
explain: "The cast keeps the lowest 8 bits. 300 is `1 0010 1100`, and `0010 1100` is 44."
```

```quiz
id: same-size
question: "What is `-1i32 as u32`?"
options:
  - text: "4294967295"
    correct: true
  - text: "1"
    why: A cast does not take the absolute value.
  - text: "0"
    why: Integer casts do not clamp to the new type's range.
explain: "A cast between integers of the same size keeps the bits. -1 is every bit set, and 32 set bits as a `u32` are `u32::MAX`."
```

```quiz
id: float-cast
question: "What are `300.0_f64 as u8` and `f64::NAN as u8`?"
options:
  - text: "255 and 0"
    correct: true
  - text: "44 and 0"
    why: A float that is too large saturates to the type's maximum; it does not keep low bits.
  - text: A panic for each
    why: "`as` never panics."
explain: "A float-to-integer cast rounds toward zero, saturates at the type's minimum and maximum, and turns NaN into 0."
```

```quiz
id: literal-cast
question: "`let a = 300 as u8;` What happens?"
options:
  - text: It does not build, because the literal `300` is read as a `u8` and is out of range
    correct: true
  - text: "`a` is 44"
    why: "That is `300i32 as u8`. Without a suffix, the literal takes the cast's type."
  - text: "`a` is 255"
    why: Integer casts never saturate, and this one is not even a cast of a value in range.
explain: "\"literal out of range for `u8`\", the deny-by-default `overflowing_literals` lint. Write `300i32 as u8` for 44."
```

```quiz
id: no-from
question: "Why is there no `u8::from` for an `i32`?"
options:
  - text: "`From` is only for conversions that cannot fail or lose anything, and most `i32` values do not fit in a `u8`"
    correct: true
  - text: Conversions between signed and unsigned types are not allowed
    why: "`i16::from(200u8)` works: every `u8` fits in an `i16`."
  - text: It exists, but must be imported
    why: "The error is \"the trait bound `u8: From<i32>` is not satisfied\": the implementation does not exist."
explain: "Use `u8::try_from(n)`, which returns `Err` for the values that do not fit."
```

```quiz
id: usize-from
question: "`usize::from(5u32)` does not build, even on a 64-bit machine. Why?"
options:
  - text: "`usize` can be as narrow as 16 bits on some targets, and `From` must never lose data on any of them"
    correct: true
  - text: "`usize` is unsigned and `u32` is signed"
    why: Both are unsigned.
  - text: "`usize` has no `From` implementations at all"
    why: "It has `From<u8>`, `From<u16>` and `From<bool>`."
explain: "`usize::try_from(n)` works for any integer `n`, and so does `n as usize`, which may change the value."
```

```quiz
id: parse-space
question: "What is `\" 42\".parse::<u32>()`?"
options:
  - text: "`Err`, an invalid digit, because `parse` does not skip the space"
    correct: true
  - text: "`Ok(42)`"
    why: "`parse` reads the whole string, the space included. `\" 42\".trim().parse::<u32>()` is `Ok(42)`."
  - text: A panic
    why: "`parse` returns a `Result`; only `unwrap` or `expect` on the `Err` would panic."
explain: "Text read from input usually needs `trim` first, as the guessing game did."
```

```quiz
id: char-from-u32
question: "`let code: u32 = 65;` How do you get the `char` for `code`?"
options:
  - text: "`char::from_u32(code)`, which gives `Some('A')`"
    correct: true
  - text: "`code as char`"
    why: "E0604: only `u8` can be cast as `char`, not `u32`."
  - text: "`char::from(code)`"
    why: "There is no `From<u32>` for `char`: most `u32` values are not characters."
explain: "`char::from_u32` returns `None` for the values that are not characters, such as surrogates and anything above `0x10FFFF`."
```

```command
id: explain-e0604
question: "Ask rustc for the long explanation of error E0604, the cast to `char`."
accept: [rustc --explain E0604]
pattern: '^rustc --explain E0604$'
placeholder: rustc …
```

## Practice

Two exercises. Write the functions in the editor below each one and press **Check**: the checker builds your file as a library and runs tests against it.

```exercise
id: fit-in-a-byte
title: Numbers that fit in a byte
prompt: |
  Write the three functions so that each converts to a `u8` correctly and none of them panics:

  - `to_u8` returns `Some` with `value` as a `u8` when it is 0 to 255, and `None` otherwise.
  - `clamp_u8` returns `value` as a `u8`, with anything below 0 as 0 and anything above 255 as 255.
  - `parse_u8` returns the whole number in `text` as a `u8`, with any spaces and newlines around it ignored, and `None` when there is no such number or it does not fit.

  The starter compiles, but casts with `as`, so 256 becomes 0 and 300 becomes 44, and `parse_u8` panics on text it cannot parse.

  Useful here: `u8::try_from` with a `match` on its `Result`; the integer method `clamp(min, max)`, after which a cast to `u8` cannot change the value; and `trim`. `Result` also has a method, `ok()`, that turns `Ok(v)` into `Some(v)` and an `Err` into `None`.
file: /home/learner/lab/conversions/bytes/src/lib.rs
lang: rust
starter: |
  /// `value` as a `u8`, or `None` when it is below 0 or above 255.
  pub fn to_u8(value: i32) -> Option<u8> {
      Some(value as u8)
  }

  /// `value` as a `u8`, with anything below 0 as 0 and anything above 255 as 255.
  pub fn clamp_u8(value: i32) -> u8 {
      value as u8
  }

  /// The whole number in `text` as a `u8`, ignoring spaces and newlines around it, or `None`.
  pub fn parse_u8(text: &str) -> Option<u8> {
      Some(text.parse().unwrap())
  }
before: |
  @include shared/lib.sh
  lib /home/learner/lab/conversions/bytes
checks:
  - name: to_u8 converts 0 to 255, and is None outside that range
    run: |
      sy-test /home/learner/lab/conversions/bytes <<'RS'
      use bytes::to_u8;
      #[test]
      fn in_range() { assert_eq!(to_u8(0), Some(0)); assert_eq!(to_u8(200), Some(200)); assert_eq!(to_u8(255), Some(255)); }
      #[test]
      fn out_of_range() { assert_eq!(to_u8(256), None); assert_eq!(to_u8(-1), None); assert_eq!(to_u8(i32::MAX), None); assert_eq!(to_u8(i32::MIN), None); }
      RS
    expect: ok
  - name: clamp_u8 keeps 0 to 255, and clamps the rest to 0 or 255
    run: |
      sy-test /home/learner/lab/conversions/bytes <<'RS'
      use bytes::clamp_u8;
      #[test]
      fn in_range() { assert_eq!(clamp_u8(0), 0); assert_eq!(clamp_u8(77), 77); assert_eq!(clamp_u8(255), 255); }
      #[test]
      fn clamps() { assert_eq!(clamp_u8(300), 255); assert_eq!(clamp_u8(-5), 0); assert_eq!(clamp_u8(i32::MAX), 255); assert_eq!(clamp_u8(i32::MIN), 0); }
      RS
    expect: ok
  - name: parse_u8 reads a number with spaces around it, and is None for anything else
    run: |
      sy-test /home/learner/lab/conversions/bytes <<'RS'
      use bytes::parse_u8;
      #[test]
      fn parses() { assert_eq!(parse_u8("42"), Some(42)); assert_eq!(parse_u8(" 7\n"), Some(7)); assert_eq!(parse_u8("255"), Some(255)); }
      #[test]
      fn refuses() { assert_eq!(parse_u8("256"), None); assert_eq!(parse_u8("-1"), None); assert_eq!(parse_u8(""), None); assert_eq!(parse_u8("x"), None); }
      RS
    expect: ok
solution: |
  /// `value` as a `u8`, or `None` when it is below 0 or above 255.
  pub fn to_u8(value: i32) -> Option<u8> {
      match u8::try_from(value) {
          Ok(byte) => Some(byte),
          Err(_) => None,
      }
  }

  /// `value` as a `u8`, with anything below 0 as 0 and anything above 255 as 255.
  pub fn clamp_u8(value: i32) -> u8 {
      value.clamp(0, 255) as u8
  }

  /// The whole number in `text` as a `u8`, ignoring spaces and newlines around it, or `None`.
  pub fn parse_u8(text: &str) -> Option<u8> {
      match text.trim().parse() {
          Ok(byte) => Some(byte),
          Err(_) => None,
      }
  }
```

```exercise
id: widen-then-narrow
title: Widen to compute, then narrow
prompt: |
  Both functions overflow or lose precision on some inputs. Make them right for every input, by doing the arithmetic in a wider type and converting the result back:

  - `average` returns the average of `a` and `b`, rounded down. `average(u32::MAX, u32::MAX)` is `u32::MAX`.
  - `to_celsius` converts `fahrenheit` to degrees Celsius, (F − 32) × 5 ÷ 9, rounded to the nearest whole degree, so 100 °F is 38 °C (37.78 rounded). It must work for every `i32`, the largest and the smallest included.

  The starter panics with "attempt to add with overflow" in `average`, and its integer division in `to_celsius` rounds toward zero.
file: /home/learner/lab/conversions/widen/src/lib.rs
lang: rust
starter: |
  /// The average of `a` and `b`, rounded down.
  pub fn average(a: u32, b: u32) -> u32 {
      (a + b) / 2
  }

  /// `fahrenheit` in degrees Celsius, rounded to the nearest whole degree.
  pub fn to_celsius(fahrenheit: i32) -> i32 {
      (fahrenheit - 32) * 5 / 9
  }
before: |
  @include shared/lib.sh
  lib /home/learner/lab/conversions/widen
checks:
  - name: average rounds down, and works for the largest u32 values
    run: |
      sy-test /home/learner/lab/conversions/widen <<'RS'
      use widen::average;
      #[test]
      fn small() { assert_eq!(average(10, 20), 15); assert_eq!(average(1, 2), 1); assert_eq!(average(0, 0), 0); }
      #[test]
      fn large() { assert_eq!(average(u32::MAX, u32::MAX), u32::MAX); assert_eq!(average(4_000_000_000, 2_000_000_000), 3_000_000_000); assert_eq!(average(0, u32::MAX), 2_147_483_647); }
      RS
    expect: ok
  - name: to_celsius converts and rounds to the nearest degree
    run: |
      sy-test /home/learner/lab/conversions/widen <<'RS'
      use widen::to_celsius;
      #[test]
      fn exact() { assert_eq!(to_celsius(212), 100); assert_eq!(to_celsius(32), 0); assert_eq!(to_celsius(-40), -40); assert_eq!(to_celsius(50), 10); }
      #[test]
      fn rounded() { assert_eq!(to_celsius(100), 38); assert_eq!(to_celsius(0), -18); assert_eq!(to_celsius(33), 1); }
      RS
    expect: ok
  - name: to_celsius works for the largest and smallest i32
    run: |
      sy-test /home/learner/lab/conversions/widen <<'RS'
      use widen::to_celsius;
      #[test]
      fn extremes() { assert_eq!(to_celsius(i32::MAX), 1_193_046_453); assert_eq!(to_celsius(i32::MIN), -1_193_046_489); }
      RS
    expect: ok
solution: |
  /// The average of `a` and `b`, rounded down.
  pub fn average(a: u32, b: u32) -> u32 {
      // Two u32s always add up to a value a u64 can hold, and half of it always fits back in a
      // u32, so the cast never changes the value.
      ((u64::from(a) + u64::from(b)) / 2) as u32
  }

  /// `fahrenheit` in degrees Celsius, rounded to the nearest whole degree.
  pub fn to_celsius(fahrenheit: i32) -> i32 {
      // Every i32 converts to an f64 exactly, and the rounded result is always in i32's range.
      ((f64::from(fahrenheit) - 32.0) * 5.0 / 9.0).round() as i32
  }
```
