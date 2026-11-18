---
id: bits-and-bytes
title: Bits and bytes
summary: "Everything a computer keeps, from a price to a photo, is stored as a long row of tiny switches that are either off or on. One switch is a bit, eight of them make a byte, and every bit you add doubles the number of different values the row can hold."
minutes: 25
objectives:
  - Say what a bit and a byte are, and why a computer uses only two states
  - Work out how many patterns n bits make, and the largest whole number they can hold
  - Work out how many bits it takes to give every item in a group its own pattern
sources:
  - title: The Rust Programming Language, Data Types
    url: https://doc.rust-lang.org/book/ch03-02-data-types.html
  - title: Primitive type u8
    url: https://doc.rust-lang.org/std/primitive.u8.html
  - title: CS50x 2026, Lecture 0 notes
    url: https://cs50.harvard.edu/x/notes/0/
resources:
  - title: Byte (Wikipedia)
    url: https://en.wikipedia.org/wiki/Byte
    kind: article
    note: How the byte came to be eight bits, and the names for large amounts of them.
  - title: Error code E0689
    url: https://doc.rust-lang.org/error_codes/E0689.html
    kind: reference
    note: "The long explanation of \"ambiguous numeric type\", the error `2.pow(8)` gives in this lesson."
---

## A row of light switches

Picture a hallway with one light switch. It can be off or on: two possibilities, nothing in between. Now
picture a panel of eight switches, and a friend in another room who can see the panel. You agree on a code
beforehand: off, off, off, off, off, off, on, on means "dinner is ready". With eight switches you could
agree on a lot of different messages.

That panel is how a computer stores everything. Your programs from the earlier modules kept whole numbers,
negative numbers, decimals, letters and true or false. Inside the machine, every one of them is a row of
switches. This module shows how each kind of value becomes switches, starting here with the switches
themselves.

## Bits

A **bit** is one switch: the smallest piece of information there is. It has exactly two states, which we
write as **0** (off) and **1** (on). The name is short for "binary digit": a digit that can only be 0 or 1.

Why only two states? A computer's memory is billions of tiny electronic parts, each holding an electric
charge or not. "Charged or not" is easy to build and very hard to get wrong, even when the parts are packed
close together and switch billions of times a second. Ten levels of charge, one per decimal digit, would be
much easier to misread. So computers count in twos, and everything else is built on top.

One bit on its own can only answer a yes-or-no question. The trick is to use several in a row, where each
**pattern** (one particular setting of all the switches) means a different value:

```text
1 bit        2 bits       3 bits
                           000   100
  0           00  10       001   101
  1           01  11       010   110
                           011   111
2 patterns   4 patterns   8 patterns
```

Every time you add a bit, you can put a 0 or a 1 in front of each pattern you already had, so the number
of patterns **doubles**. 1 bit makes 2, 2 bits make 4, 3 bits make 8, and **n bits make 2 multiplied by
itself n times**. Mathematicians write that as 2ⁿ, "2 to the power n", and the numbers it gives (2, 4, 8,
16, 32, ...) are called the **powers of two**.

## Counting patterns in Rust

Make a project for this lesson's examples. `mkdir -p` makes the folder, and says nothing if it is already
there:

```console runnable
$ mkdir -p ~/lab/how-computers-store-data
$ cd ~/lab/how-computers-store-data
$ cargo new bits
    Creating binary (application) `bits` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd bits
```

Open `src/main.rs` in the editor, replace what is in it with this program, and save. It doubles a number
once for every bit, the way the picture above does:

```rust
fn main() {
    let mut patterns: u64 = 1;
    println!("bits  patterns");
    for bits in 1..=8 {
        patterns = patterns * 2;
        println!("{bits:>4}  {patterns:>8}");
    }
}
```

```console runnable
$ cargo run
   Compiling bits v0.1.0 (/home/learner/lab/how-computers-store-data/bits)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/bits`
bits  patterns
   1         2
   2         4
   3         8
   4        16
   5        32
   6        64
   7       128
   8       256
```

- `patterns` starts at 1: with no bits at all there is exactly one pattern, the empty one.
- Each turn of the `for` loop adds one bit, so `patterns = patterns * 2` doubles the count.
- `{bits:>4}` and `{patterns:>8}` print each number right-aligned in 4 and 8 places, the widths from
  [[values-and-types]], so the columns line up.

Eight bits make 256 patterns. Remember that number: it comes back again and again in this module.

## Bytes

A **byte** is eight bits in a row. It is the unit computers count memory in, the way a shop counts eggs in
boxes rather than one at a time. A byte has 256 patterns, so it can hold any whole number from 0 to 255:
the pattern with every switch off is 0, and the pattern with every switch on is 255. Why 255 and not 256?
Because one of the 256 patterns is used for 0, so counting starts at 0 and stops one short.

That gives the rule for the largest number: **n bits hold the whole numbers from 0 to 2ⁿ - 1**.

You met Rust's type `u8` in [[values-and-types]]: a whole number from 0 to 255. Now you can see why. A
`u8` is exactly one byte, and the 8 in its name is its number of bits. `u16` is 16 bits (two bytes), `u32`
is 32 bits (four bytes) and `u64` is 64 bits (eight bytes). Every integer type carries its own smallest and
largest value, written with the type's name, two colons and `MIN` or `MAX`:

```rust
fn main() {
    println!("u8  holds {} to {}", u8::MIN, u8::MAX);
    println!("u16 holds {} to {}", u16::MIN, u16::MAX);
    println!("u32 holds {} to {}", u32::MIN, u32::MAX);
    println!("u64 holds {} to {}", u64::MIN, u64::MAX);
}
```

```console runnable
$ cargo run
   Compiling bits v0.1.0 (/home/learner/lab/how-computers-store-data/bits)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/bits`
u8  holds 0 to 255
u16 holds 0 to 65535
u32 holds 0 to 4294967295
u64 holds 0 to 18446744073709551615
```

Each largest value is one less than a power of two: 255 is 2⁸ - 1, and 65535 is 2¹⁶ - 1.

### Powers of two without a loop

Doubling in a loop works, but Rust can compute a power directly, with the **method** `pow` from
[[expressions-and-operators]]. A method is a function that belongs to a type, called by writing a dot and
the method's name after a value, and `pow` raises a number to a power:

```rust
fn main() {
    println!("one byte:    {}", 2_u64.pow(8));
    println!("two bytes:   {}", 2_u64.pow(16));
    println!("four bytes:  {}", 2_u64.pow(32));
    println!("eight bytes: {}", 2_u128.pow(64));
}
```

```console runnable
$ cargo run
   Compiling bits v0.1.0 (/home/learner/lab/how-computers-store-data/bits)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/bits`
one byte:    256
two bytes:   65536
four bytes:  4294967296
eight bytes: 18446744073709551616
```

- `2_u64` is the number 2 with its type written on the end, as in [[values-and-types]]: a `u64`. The type
  matters, because `pow` has to know how many bits it may use for the answer.
- `.pow(8)` is "to the power 8": 2 × 2 × 2 × 2 × 2 × 2 × 2 × 2, which is 256.
- The last line uses `u128`, a 128-bit whole number. The 64-bit answer is one more than the largest `u64`
  (compare it with the table above), so it would not fit in a `u64`.

### Kilobytes, megabytes, gigabytes

Files and memory are measured in bytes, and there are a lot of them, so they come in bigger units. A
**kilobyte** (kB) is 1,000 bytes, a **megabyte** (MB) a million and a **gigabyte** (GB) a thousand million.
A photo of 3 MB is 3,000,000 bytes, which is 24,000,000 bits, since every byte is 8 of them. You may also see
the units counted in 1,024s instead of 1,000s, written KiB, MiB and GiB, because 1,024 is the power of two
2¹⁰. The difference is small at first and grows with each step up.

## Check yourself

````quiz
id: four-switches
question: |
  What does this program print?

  ```rust
  fn main() {
      let mut patterns = 1;
      for switches in 1..=4 {
          patterns = patterns * 2;
          if switches == 4 {
              println!("{switches} switches: {patterns} patterns");
          }
      }
  }
  ```
options:
  - text: "`4 switches: 16 patterns`"
    correct: true
  - text: "`4 switches: 8 patterns`"
    why: "8 is the count after three turns. The loop doubles four times: 2, 4, 8, 16."
  - text: "`4 switches: 4 patterns`"
    why: Adding a switch doubles the patterns, it does not add one.
  - text: "Four lines, one per turn"
    why: "The `if` lets only the turn where `switches` is 4 print."
explain: "Four doublings of 1 give 2⁴ = 16. Run it in your `bits` project to see the same line."
````

````quiz
id: pow-ten
question: |
  What does this line print?

  ```rust
  println!("{} {}", 2_u32.pow(10), 2_u32.pow(10) - 1);
  ```
options:
  - text: "`1024 1023`"
    correct: true
  - text: "`20 19`"
    why: "`pow(10)` multiplies 2 by itself ten times. 2 × 10 is a different question."
  - text: "`1000 999`"
    why: "1,000 is ten to the power 3. Ten doublings give 1,024, which is why some units count in 1,024s."
explain: "2¹⁰ is 1,024 patterns, and the largest whole number 10 bits hold is one less, 1,023."
````

```quiz
id: largest-in-a-u16
question: "`u16` is 16 bits. Which program line prints `65535`?"
options:
  - text: "`println!(\"{}\", u16::MAX);`"
    correct: true
  - text: "`println!(\"{}\", u16::MIN);`"
    why: "`MIN` is the smallest value, which for a `u16` is 0."
  - text: "`println!(\"{}\", 2_u32.pow(16));`"
    why: "That prints 65536, the number of patterns. The largest value is one less."
explain: "n bits hold 0 to 2ⁿ - 1, so 16 bits hold 0 to 65,535."
```

```quiz
id: bits-for-a-class
question: A teacher wants to give each of 30 students their own pattern of bits. What is the fewest bits that does it?
options:
  - text: "5"
    correct: true
  - text: "4"
    why: 4 bits make only 16 patterns, too few for 30 students.
  - text: "30"
    why: That is one bit per student. Patterns of bits go much further than that.
  - text: "6"
    why: 6 bits work, with 64 patterns, but 5 already give 32, which is enough.
explain: "Double until you reach 30: 2, 4, 8, 16, 32. Five doublings, so 5 bits."
```

```command
id: patterns-in-three-bytes
question: "Three bytes are 24 bits. How many patterns can they make? Type the number, with no commas or spaces."
accept: ["16777216"]
pattern: '^16777216$'
placeholder: a number
explain: "2²⁴ is 16,777,216. In Rust, `2_u64.pow(24)`."
```

````mistakes Mistakes beginners make here
- **Calling `pow` on a number with no type.** `2.pow(8)` stops the build, because Rust cannot tell how many
  bits the 2 should have:
  ```text
  error[E0689]: can't call method `pow` on ambiguous numeric type `{integer}`
  2 |     let x = 2.pow(8);
    |               ^^^
  help: you must specify a concrete type for this numeric value, like `i32`
  ```
  Put the type on the number, `2_u32.pow(8)`, or on the variable it goes into.
- **Mixing up "how many patterns" and "the largest number".** 8 bits make 256 patterns, but the largest
  number they hold is 255, because 0 takes one of the patterns. A `u8` given 256 does not build:
  ```text
  error: literal out of range for `u8`
  2 |     let level: u8 = 256;
    |                     ^^^
    = note: the literal `256` does not fit into the type `u8` whose range is `0..=255`
  ```
- **A power too big for its type.** `2_u32.pow(32)` is 4,294,967,296, one more than a `u32` holds. It
  builds, then stops when it runs:
  ```text
  attempt to exponentiate with overflow
  ```
  Use a type with more bits, such as `2_u64.pow(32)`.
- **Thinking a bit is a byte.** Network speeds are usually given in bits per second (Mbit/s) and file sizes
  in bytes (MB). A 100 Mbit/s line moves about 12.5 MB a second, eight times fewer, since a byte is 8 bits.
````

## Practice

The **Prepare the sandbox for this task** button makes each task's project in
`~/lab/how-computers-store-data`, if it is not there already, so pressing it again never throws away your
work. **Open in the editor** opens the project in VS Code.

```task
id: fix-largest-number
title: The largest number in n bits
goal: |
  `~/lab/how-computers-store-data/largest_number` should print the largest whole number that 1 to 8 bits can hold, but it prints the number of patterns instead, one too many. Fix it so that it prints `bits: 1, largest: 1`, `bits: 2, largest: 3` and so on, up to `bits: 8, largest: 255`, one per line, with no warnings.
hints:
  - "n bits make 2ⁿ patterns, and one of them stands for 0."
  - "The largest number is one less than the number of patterns: `patterns - 1`."
folder: /home/learner/lab/how-computers-store-data/largest_number
setup: |
  @include shared/bits-and-bytes.sh
checks:
  - name: The program prints the largest number for 1 to 8 bits
    run: sy-run /home/learner/lab/how-computers-store-data/largest_number
    expect: |-
      bits: 1, largest: 1
      bits: 2, largest: 3
      bits: 3, largest: 7
      bits: 4, largest: 15
      bits: 5, largest: 31
      bits: 6, largest: 63
      bits: 7, largest: 127
      bits: 8, largest: 255
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/how-computers-store-data/largest_number
    expect: no warnings
solution: |
  cd /home/learner/lab/how-computers-store-data/largest_number
  cat > src/main.rs <<'RS'
  fn main() {
      // the largest whole number that each number of bits can hold
      let mut patterns: u32 = 1;
      for bits in 1..=8 {
          patterns = patterns * 2;
          let largest = patterns - 1;
          println!("bits: {bits}, largest: {largest}");
      }
  }
  RS
  cargo run
```

```task
id: finish-bits-needed
title: How many bits does it take?
goal: |
  In `~/lab/how-computers-store-data/bits_needed`, finish the function `bits_needed`. It gets a number of things, `count`, and returns the fewest bits whose patterns are enough to give each of them its own. Right now its body is `todo!()`, a placeholder that lets the program build but stops it with a panic when it gets there. Replace it with a loop that doubles a number of patterns until there are at least `count`, counting the doublings. `main` is already written: when your function is right, the program prints `bits for 2 things: 1`, `bits for 26 things: 5`, `bits for 256 things: 8`, `bits for 257 things: 9`, `bits for 1000 things: 10` and `bits for 8000000000 things: 33`, with no warnings.
hints:
  - "Start with `let mut bits = 0;` and `let mut patterns: u64 = 1;`, the empty pattern."
  - "`while patterns < count`, double `patterns` and add 1 to `bits`. When the loop ends, `bits` is the answer: write it on the last line of the function, with no semicolon."
  - "Check 257 by hand: 8 bits make 256 patterns, one short, so it needs 9."
folder: /home/learner/lab/how-computers-store-data/bits_needed
setup: |
  @include shared/bits-and-bytes.sh
checks:
  - name: The program prints the bits needed for each count
    run: sy-run /home/learner/lab/how-computers-store-data/bits_needed
    expect: |-
      bits for 2 things: 1
      bits for 26 things: 5
      bits for 256 things: 8
      bits for 257 things: 9
      bits for 1000 things: 10
      bits for 8000000000 things: 33
  - name: The placeholder todo!() is gone
    run: grep -c 'todo!' /home/learner/lab/how-computers-store-data/bits_needed/src/main.rs
    expect: "0"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/how-computers-store-data/bits_needed
    expect: no warnings
solution: |
  cd /home/learner/lab/how-computers-store-data/bits_needed
  cat > src/main.rs <<'RS'
  fn main() {
      report(2);
      report(26);
      report(256);
      report(257);
      report(1000);
      report(8_000_000_000);
  }

  fn report(count: u64) {
      println!("bits for {count} things: {}", bits_needed(count));
  }

  // the fewest bits that make enough patterns to give each of `count` things its own
  fn bits_needed(count: u64) -> u32 {
      let mut bits = 0;
      let mut patterns: u64 = 1;
      while patterns < count {
          patterns = patterns * 2;
          bits = bits + 1;
      }
      bits
  }
  RS
  cargo run
```

The last line the program prints says why every person on Earth, about eight billion of them, could get
their own number in 33 bits: 2³² is only about 4.3 billion, and 2³³ is about 8.6 billion.

## Words from this lesson

- **bit**: one switch that is either 0 (off) or 1 (on); short for "binary digit".
- **pattern**: one particular setting of a row of bits, such as `011`.
- **byte**: eight bits in a row, with 256 patterns; memory and files are counted in bytes.
- **power of two**: 2 multiplied by itself some number of times, such as 2⁸ = 256.
- **2ⁿ**: the number of patterns n bits make; the largest whole number they hold is 2ⁿ - 1.
- **`MIN` and `MAX`**: the smallest and largest value of an integer type, as in `u8::MAX`, 255.
- **method**: a function that belongs to a type, called with a dot after a value, as in `2_u64.pow(8)`.
- **`pow`**: the method that raises a number to a power.
- **kilobyte, megabyte, gigabyte**: a thousand, a million and a thousand million bytes.
- **`todo!()`**: a placeholder for code not yet written; the program builds, and panics if it reaches it.
