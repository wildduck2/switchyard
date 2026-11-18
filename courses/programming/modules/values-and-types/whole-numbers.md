---
id: whole-numbers
title: Whole numbers
summary: "Rust has twelve types for whole numbers, and they differ in two ways: whether they can be negative, and how big a number they can hold. This lesson shows each type's range, how to choose one by the numbers it must hold, and what the compiler says when a number does not fit."
minutes: 25
objectives:
  - Tell a signed integer type from an unsigned one, and say which to use for a value that can be negative
  - Look up the smallest and largest value of an integer type with MIN and MAX
  - Pick an integer type by the range of numbers it has to hold, and write it on a literal with a suffix
  - Read the compiler's error for a literal that does not fit its type
sources:
  - title: The Rust Programming Language, Data Types, Integer Types
    url: https://doc.rust-lang.org/book/ch03-02-data-types.html
  - title: The Rust Reference, Numeric types
    url: https://doc.rust-lang.org/reference/types/numeric.html
  - title: Error code E0600
    url: https://doc.rust-lang.org/error_codes/E0600.html
resources:
  - title: Primitive type i32
    url: https://doc.rust-lang.org/std/primitive.i32.html
    kind: reference
    note: "Rust's own page for `i32`: its MIN and MAX, and every question you can ask a whole number."
  - title: Rust by Example, Literals and operators
    url: https://doc.rust-lang.org/rust-by-example/primitives/literals.html
    kind: guide
    note: Suffixes, underscores and the other ways to write a number, with a program to run.
---

## Counting things

A bus has 52 seats. The coldest night of the year was 21 degrees below zero. A city has three and a half million
people, and the Earth has about eight billion. All four are whole numbers, but they are not the same kind of whole
number: one can be negative, and they are wildly different sizes. A program that stores them has to make room for
each, and making room for eight billion for every bus seat would be a waste. Rust lets you choose.

## Integers and their sizes

A whole number, with no fraction, is called an **integer**. Rust has several integer types. Each one is stored in a
fixed amount of memory, measured in **bits**. A bit is a single 0 or 1, the smallest thing a computer stores
([[how-computers-store-data]] shows how numbers are made of them). More bits make room for more different numbers:

- 8 bits can hold 256 different numbers.
- 16 bits can hold 65,536.
- 32 bits can hold about 4.3 billion.
- 64 bits can hold about 18 billion billion.

Each size comes in two kinds:

- A **signed** type can hold negative numbers. Its name starts with `i`, for integer: `i8`, `i16`, `i32`, `i64`.
  Half its numbers are below zero, so `i8` holds -128 to 127.
- An **unsigned** type holds only zero and up. Its name starts with `u`: `u8`, `u16`, `u32`, `u64`. All its numbers
  are zero or more, so `u8` holds 0 to 255.

The number in the name is the number of bits. So `u8` is "an unsigned integer of 8 bits", and `i64` is "a signed
integer of 64 bits".

```figure values-and-types-integer-ranges
Doubling the bits makes room for far more numbers, and a signed type spends half of its numbers below zero, so i8 stops at 127 where u8 reaches 255.
```

## Every type's range, printed

The smallest and largest number a type can hold make up its **range**. Rust knows every range, and you can ask for
the ends with `MIN` and `MAX`: `u8::MAX`, which you can read as "u8's MAX", is the largest `u8`. The two colons,
`::`, reach inside a type for something that belongs to it. Make a project for this lesson's examples:

```console runnable
$ mkdir -p ~/lab/values-and-types
$ cd ~/lab/values-and-types
$ cargo new integers
    Creating binary (application) `integers` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd integers
```

Put this in `src/main.rs`:

```rust
fn main() {
    println!("u8:   {} to {}", u8::MIN, u8::MAX);
    println!("i8:   {} to {}", i8::MIN, i8::MAX);
    println!("u16:  {} to {}", u16::MIN, u16::MAX);
    println!("i16:  {} to {}", i16::MIN, i16::MAX);
    println!("u32:  {} to {}", u32::MIN, u32::MAX);
    println!("i32:  {} to {}", i32::MIN, i32::MAX);
    println!("u64:  {} to {}", u64::MIN, u64::MAX);
    println!("i64:  {} to {}", i64::MIN, i64::MAX);
    println!("u128: {} to {}", u128::MIN, u128::MAX);
    println!("i128: {} to {}", i128::MIN, i128::MAX);
}
```

```console runnable
$ cargo run
   Compiling integers v0.1.0 (/home/learner/lab/values-and-types/integers)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/integers`
u8:   0 to 255
i8:   -128 to 127
u16:  0 to 65535
i16:  -32768 to 32767
u32:  0 to 4294967295
i32:  -2147483648 to 2147483647
u64:  0 to 18446744073709551615
i64:  -9223372036854775808 to 9223372036854775807
u128: 0 to 340282366920938463463374607431768211455
i128: -170141183460469231731687303715884105728 to 170141183460469231731687303715884105727
```

Each line has two placeholders, filled in order by the two values after the text. The spaces after `u8:` are typed
into the text, to line the numbers up.

Read it as a table:

- Every unsigned type starts at 0. Every signed type goes about as far below zero as above it, with one more number
  on the negative side, since zero takes one of the places on the other.
- `i32`, Rust's usual choice, goes to a bit over 2 billion either way.
- `u128` and `i128` are for very large numbers, such as the IDs some systems use. You will rarely need them.

Two more types, `usize` and `isize`, take whatever size the machine uses to number the places in its memory: 64 bits
in your sandbox. Rust uses `usize` for positions in a list and for counting a list's items, and you will meet it in
[[lists]].

Every program after this one in the lesson goes into `src/main.rs` in place of the one before: replace everything in
the file, save, and run `cargo run`.

## Choosing a type with a suffix

When you write `310`, Rust picks `i32` unless something says otherwise. You can say otherwise by writing the type
straight after the digits, as a **suffix**: `52_u8` is 52 as a `u8`. The underscore is optional (`52u8` works too)
but makes it easier to read. Underscores can also go between digits, where you would write a comma on paper:
`8_100_000_000` is eight billion one hundred million, and the underscores do not change the value.

```rust
fn main() {
    println!("Seats on the bus: {}", 52_u8);
    println!("Coldest night this year: {}", -18_i8);
    println!("Books in the library: {}", 48_250_u32);
    println!("People on Earth: {}", 8_100_000_000_u64);
}
```

```console runnable
$ cargo run
   Compiling integers v0.1.0 (/home/learner/lab/values-and-types/integers)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/integers`
Seats on the bus: 52
Coldest night this year: -18
Books in the library: 48250
People on Earth: 8100000000
```

The suffix and the underscores are only in the code. The program prints the number, nothing else.

## When a number does not fit

The compiler checks every literal against its type's range. A bus with 300 seats is too many for a `u8`, which stops
at 255:

```rust
fn main() {
    println!("Seats on the bus: {}", 300_u8);
}
```

```console runnable
$ cargo run
   Compiling integers v0.1.0 (/home/learner/lab/values-and-types/integers)
error: literal out of range for `u8`
 --> src/main.rs:2:38
  |
2 |     println!("Seats on the bus: {}", 300_u8);
  |                                      ^^^^^^
  |
  = note: the literal `300_u8` does not fit into the type `u8` whose range is `0..=255`
  = note: `#[deny(overflowing_literals)]` on by default

error: could not compile `integers` (bin "integers") due to 1 previous error
```

- The first line says it: the literal is out of range for `u8`.
- The first note gives the range. `0..=255` is Rust's way to write "from 0 up to and including 255".
- The second note says which check caught it. A **lint** is an extra check the compiler runs for likely mistakes, and
  each lint has a name, here `overflowing_literals`. Most lints only warn, but this one is set to `deny`: it is an
  error, and the program is not made.

This error has no code in brackets, and that is normal: lint errors are named by their lint instead.

A negative number in an unsigned type is a different error:

```rust
fn main() {
    println!("Coldest night this year: {}", -18_u8);
}
```

```console runnable
$ cargo run
   Compiling integers v0.1.0 (/home/learner/lab/values-and-types/integers)
error[E0600]: cannot apply unary operator `-` to type `u8`
 --> src/main.rs:2:45
  |
2 |     println!("Coldest night this year: {}", -18_u8);
  |                                             ^^^^^^ cannot apply unary operator `-`
  |
  = note: unsigned values cannot be negated

For more information about this error, try `rustc --explain E0600`.
error: could not compile `integers` (bin "integers") due to 1 previous error
```

To Rust, `-18_u8` is the number `18_u8` with a minus sign in front of it. A **unary operator** is a symbol that works
on one value, and the minus sign in front of a number is one. Making a number negative is called **negating** it,
and the note says the problem: "unsigned values cannot be negated". Use a signed type, such as `i8`.

The last case is a number with no suffix that is too big for the default:

```rust
fn main() {
    println!("People on Earth: {}", 8_100_000_000);
}
```

```console runnable
$ cargo run
   Compiling integers v0.1.0 (/home/learner/lab/values-and-types/integers)
error: literal out of range for `i32`
 --> src/main.rs:2:37
  |
2 |     println!("People on Earth: {}", 8_100_000_000);
  |                                     ^^^^^^^^^^^^^
  |
  = note: the literal `8_100_000_000` does not fit into the type `i32` whose range is `-2147483648..=2147483647`
  = help: consider using the type `i64` instead
  = note: `#[deny(overflowing_literals)]` on by default

error: could not compile `integers` (bin "integers") due to 1 previous error
```

You did not write `i32`, but Rust picked it, and eight billion is past its top. The **help** line is the compiler's
suggestion: a type that would fit. `8_100_000_000_i64` builds, and so does `_u64`.

These errors happen while compiling, about numbers written in the code. A number can also grow too big while the
program runs, which is called **overflow**; [[expressions-and-operators]] shows what Rust does then.

## How to choose

Ask two questions about the numbers a value could ever be:

1. **Can it be negative?** If never, an unsigned type (`u`) says so and gives you twice the room above zero. If it
   can, use a signed type (`i`).
2. **How big can it get?** Pick a type whose range holds the largest value it could ever reach, with room to spare.

| The value | Biggest it gets | Negative? | A good type |
| --- | --- | --- | --- |
| A person's age in years | about 120 | no | `u8` |
| Pages in a book | a few thousand | no | `u16` |
| A temperature in °C, in a city | about 60 | yes | `i8` or `i16` |
| People in a country | about 1.5 billion | no | `u32` |
| People on Earth | about 8 billion | no | `u64` |
| A bank balance in cents | billions, either way | yes | `i64` |

When nothing pushes you either way, `i32` is a fine choice: it is Rust's default and fast on every machine. Picking
the smallest possible type matters when a program stores millions of values, so each takes less memory.

## Check yourself

```quiz
id: type-for-pages
question: "A book can have up to a few thousand pages. Which type fits the number of pages best?"
options:
  - text: "`u16`, which holds 0 to 65535"
    correct: true
  - text: "`u8`, which holds 0 to 255"
    why: "Plenty of books have more than 255 pages."
  - text: "`i8`, which holds -128 to 127"
    why: "Too small, and a page count is never negative, so the negative half is wasted."
explain: "The count is never negative and stays well under 65535, so `u16` holds every possible page count."
```

```quiz
id: print-underscores
question: "What does `println!(\"{}\", 1_000_000);` print?"
options:
  - text: "`1000000`"
    correct: true
  - text: "`1_000_000`"
    why: "The underscores are only for reading the code; they are not part of the value."
  - text: "`1,000,000`"
    why: "`{}` prints the digits with no separators."
explain: "Underscores between digits are ignored, so `1_000_000` and `1000000` are the same value."
```

```quiz
id: negative-unsigned
question: "What happens with `println!(\"{}\", -5_u32);`?"
options:
  - text: "It does not build: E0600, cannot apply unary operator `-` to type `u32`"
    correct: true
  - text: "It prints `-5`"
    why: "A `u32` cannot be negative, and the compiler refuses before the program runs."
  - text: "It prints `5`"
    why: "Rust never drops a minus sign for you. It stops with an error."
explain: "Unsigned types hold only zero and up. A negative number needs a signed type, such as `i32`."
```

```quiz
id: default-too-big
question: "`println!(\"{}\", 3_000_000_000);` has no suffix. What does the compiler say?"
options:
  - text: "literal out of range for `i32`, with a help that suggests `u32`"
    correct: true
  - text: "Nothing; it picks a type big enough and prints 3000000000"
    why: "With nothing to decide otherwise, a whole number is an `i32`, and 3 billion is past its top, 2147483647."
  - text: "E0600"
    why: "E0600 is for a minus sign on an unsigned number. This is the `overflowing_literals` lint."
explain: "Add a suffix that fits, such as `3_000_000_000_u32` or `_i64`."
```

```quiz
id: max-values
question: "What does `println!(\"{} {}\", i8::MAX, u8::MAX);` print?"
options:
  - text: "`127 255`"
    correct: true
  - text: "`255 255`"
    why: "`i8` gives half its 256 numbers to negatives, so it stops at 127."
  - text: "`128 256`"
    why: "Counting starts at 0 (or at -128), so the tops are one less: 127 and 255."
explain: "Both have 8 bits and 256 numbers: `i8` from -128 to 127, `u8` from 0 to 255."
```

```command
id: largest-u32
question: "Write the value that is the largest number a `u32` can hold, using the type's name rather than its digits."
accept: [u32::MAX]
pattern: '^u32::MAX$'
placeholder: u32::…
explain: "`u32::MAX` is 4294967295. `MIN` and `MAX` are there for every integer type."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their projects in `~/lab/values-and-types`, if they
are not there: `city_facts` and `limits`.

```task
id: pick-integer-types
title: Pick types that fit
goal: |
  `~/lab/values-and-types/city_facts` prints five facts about a city, and each number has a type suffix. Four of the types are wrong: the number does not fit, or it is negative in an unsigned type. Change the suffixes so that every number fits its type, keeping a suffix on each of the five numbers. The program must print `Seats on a bus: 52`, `Coldest night: -21`, `Trains a day: 310`, `People in the city: 3500000` and `People on Earth: 8100000000`, with no warnings.
hints:
  - "The compiler shows one kind of error first. Fix it, run `cargo run` again, and read the next."
  - "A negative number needs a type whose name starts with `i`."
  - "Check each number against the ranges in this lesson: `u8` stops at 255, `u16` at 65535, `i32` at about 2.1 billion."
folder: /home/learner/lab/values-and-types/city_facts
setup: |
  @include shared/integers.sh
checks:
  - name: The program prints the five facts
    run: sy-run /home/learner/lab/values-and-types/city_facts
    expect: |-
      Seats on a bus: 52
      Coldest night: -21
      Trains a day: 310
      People in the city: 3500000
      People on Earth: 8100000000
  - name: The program builds, and each of the five numbers has a type suffix
    run: |
      sy-build /home/learner/lab/values-and-types/city_facts
      grep -c -E '[0-9]_?[iu](8|16|32|64|128|size)\)' /home/learner/lab/values-and-types/city_facts/src/main.rs
    expect: |-
      ok
      5
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/values-and-types/city_facts
    expect: no warnings
solution: |
  cd /home/learner/lab/values-and-types/city_facts
  cat > src/main.rs <<'RS'
  fn main() {
      println!("Seats on a bus: {}", 52_u8);
      println!("Coldest night: {}", -21_i8);
      println!("Trains a day: {}", 310_u16);
      println!("People in the city: {}", 3_500_000_u32);
      println!("People on Earth: {}", 8_100_000_000_u64);
  }
  RS
  cargo run
```

```task
id: ask-for-the-limits
title: Ask the types for their limits
goal: |
  `~/lab/values-and-types/limits` should print the largest `u16`, the smallest `i8` and the largest `u32`, but whoever wrote it typed the numbers from memory: two are wrong, and the third does not build. Replace each typed number with the value the type itself gives, `MIN` or `MAX`, so that it prints `A u16 holds up to 65535`, `An i8 holds down to -128` and `A u32 holds up to 4294967295`, with no warnings.
hints:
  - "The largest `u16` is written `u16::MAX`."
  - "\"Down to\" asks for the smallest: `i8::MIN`."
folder: /home/learner/lab/values-and-types/limits
setup: |
  @include shared/integers.sh
checks:
  - name: The program prints the three limits
    run: sy-run /home/learner/lab/values-and-types/limits
    expect: |-
      A u16 holds up to 65535
      An i8 holds down to -128
      A u32 holds up to 4294967295
  - name: All three come from MIN or MAX
    run: grep -c -E '::(MIN|MAX)' /home/learner/lab/values-and-types/limits/src/main.rs
    expect: "3"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/values-and-types/limits
    expect: no warnings
solution: |
  cd /home/learner/lab/values-and-types/limits
  cat > src/main.rs <<'RS'
  fn main() {
      println!("A u16 holds up to {}", u16::MAX);
      println!("An i8 holds down to {}", i8::MIN);
      println!("A u32 holds up to {}", u32::MAX);
  }
  RS
  cargo run
```

```mistakes Common mistakes
- **A number past the type's top.** `300_u8` gives error: literal out of range for `u8`, with a note that the range is `0..=255`. Pick a bigger type.
- **A big number with no suffix.** Rust picks `i32`, so `8_100_000_000` gives error: literal out of range for `i32`, and a help that suggests `i64`. Add the suffix it suggests, or another that fits.
- **A negative number in an unsigned type.** `-18_u8` gives error[E0600]: cannot apply unary operator `-` to type `u8`, with the note "unsigned values cannot be negated". Use `i8`, `i16` or another signed type.
- **A comma between thousands.** `println!("Books: {}", 48,250);` gives error: argument never used, pointing at `250`. To Rust, the comma separates two values, and the text has only one placeholder. Write `48_250` or `48250`.
- **A space or a capital in the suffix.** `52 u8` gives error: expected one of `,`, `.`, `?`, or an operator, found `u8`, and `52_U8` gives error: invalid suffix `U8` for number literal. The suffix touches the digits, or follows an underscore, and is written in lower case.
```

## Words from this lesson

- **integer**: a whole number, with no fraction.
- **bit**: a single 0 or 1, the smallest thing a computer stores; a type's size is counted in bits.
- **signed**: an integer type that can hold negative numbers, named with `i`: `i8`, `i16`, `i32`, `i64`, `i128`.
- **unsigned**: an integer type that holds only zero and up, named with `u`: `u8`, `u16`, `u32`, `u64`, `u128`.
- **range**: every value a type can hold, from its `MIN` to its `MAX`.
- **suffix**: a type written straight after a number, as in `52_u8`.
- **lint**: an extra check the compiler runs for likely mistakes; a few, like `overflowing_literals`, are errors.
- **unary operator**: a symbol that works on one value, like the minus sign in `-18`.
- **negate**: make a number negative, or positive again, with a minus sign.
- **overflow**: a number growing too big for its type while the program runs, covered in [[expressions-and-operators]].
