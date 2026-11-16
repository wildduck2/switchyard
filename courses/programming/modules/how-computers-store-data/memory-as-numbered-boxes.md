---
id: memory-as-numbered-boxes
title: Memory as numbered boxes
summary: "A computer's memory is one very long row of numbered bytes, and a variable is a name for as many of them in a row as its type needs. You measure types with size_of, see the order a number's bytes are stored in, and look at real memory in the debugger."
minutes: 30
objectives:
  - Describe memory as a row of bytes, each with an address, and a variable as a place in it
  - Say how many bytes each basic type takes, with `size_of`
  - Split a number into the bytes memory holds, lowest byte first
  - Read a variable's address and bytes in the debugger
sources:
  - title: Function std::mem::size_of
    url: https://doc.rust-lang.org/std/mem/fn.size_of.html
  - title: The Rust Reference, Type layout
    url: https://doc.rust-lang.org/reference/type-layout.html
  - title: Debugging with GDB, Examining Memory
    url: https://sourceware.org/gdb/current/onlinedocs/gdb.html/Memory.html
resources:
  - title: Endianness (Wikipedia)
    url: https://en.wikipedia.org/wiki/Endianness
    kind: article
    note: Why some machines store the lowest byte first and others the highest, and where the name comes from.
  - title: The Rust Reference, Memory model
    url: https://doc.rust-lang.org/reference/memory-model.html
    kind: reference
    note: The short, exact version of "memory is a row of bytes with addresses", for later.
---

## A corridor of numbered rooms

A hotel has a long corridor of rooms, each with a number on the door. The receptionist does not need to know who
is in a room or what is inside it: to deliver a parcel, the room number is enough. A post office's wall of
lockers works the same way, and so does a computer's memory. This last lesson of the module puts together
everything before it: the bytes from the first lesson, the hex from the second, and the types whose bits you have
taken apart since.

## Memory is a row of bytes

A computer's **memory** (also called **RAM**) is where a running program keeps its values. It is one very long
row of bytes, and every byte has a number, its **address**, which says where in the row it is. A machine with 16
GB of memory has about 16 thousand million bytes, so its addresses go up to about 16 thousand million. Addresses are
written in hex, because they are long and because two hex digits are one byte.

A **variable** is a name for a place in that row: the address where its bytes start, and as many bytes after it as
its type needs. The compiler chooses the places when it builds your program; you only ever use the names. Here are
three variables, a `u16`, a `u32` and a `u8`, in a piece of memory. Each address is shortened to its last three
hex digits:

```text
address:   ...96e ...96f ...970 ...971 ...972 ...973 ...974 ...975 ...976 ...977
byte:         ea     07     e8     03     00     00     fc     7f     00     07
              └─year──┘     └────────total────────┘                         grade
```

`year` takes two boxes, `total` four and `grade` one. The three bytes between `total` and `grade` belong to no
variable. These are real bytes, from a run in the debugger later in this lesson.

### How many boxes a type takes

`size_of::<T>()` gives the number of bytes one value of the type `T` takes. The type goes between `::<` and `>`,
and the brackets at the end call it like any function. Make a project for this lesson:

```console runnable
$ cd ~/lab/how-computers-store-data
$ cargo new memory
    Creating binary (application) `memory` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd memory
```

```rust
fn main() {
    println!("u8   {} byte", size_of::<u8>());
    println!("i16  {} bytes", size_of::<i16>());
    println!("u32  {} bytes", size_of::<u32>());
    println!("i64  {} bytes", size_of::<i64>());
    println!("u128 {} bytes", size_of::<u128>());
    println!("f32  {} bytes", size_of::<f32>());
    println!("f64  {} bytes", size_of::<f64>());
    println!("char {} bytes", size_of::<char>());
    println!("bool {} byte", size_of::<bool>());
}
```

```console runnable
$ cargo run
   Compiling memory v0.1.0 (/home/learner/lab/how-computers-store-data/memory)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/memory`
u8   1 byte
i16  2 bytes
u32  4 bytes
i64  8 bytes
u128 16 bytes
f32  4 bytes
f64  8 bytes
char 4 bytes
bool 1 byte
```

- The integer and decimal types take their number of bits divided by 8: an `i64` is 64 bits, 8 bytes.
- A `char` takes 4 bytes. The highest code point from the last lesson, 1,114,111, needs 21 bits, more than two
  bytes hold, and the processor works with values of 1, 2, 4 or 8 bytes, so a `char` gets the next size up.
- A `bool` needs only one bit, but takes a whole byte. A byte is the smallest box that has its own address, so
  nothing smaller can be given a place of its own.

`size_of` gives its answer as a `usize`, the type from the lesson on negative numbers that is as big as an address.

## A number bigger than a byte

A `u32` takes four boxes in a row. Which byte of the number goes in which box? Write 1000 in hex with all eight
digits, `000003E8`, and you can see its four bytes: `00`, `00`, `03` and `E8`. Most computers today, including your
sandbox, put the **lowest byte first**, at the lowest address. That order is called **little-endian**; the opposite,
highest byte first, is **big-endian**, and it is the order networks send numbers in.

You can pull the bytes out with the same `/` and `%` as the colours in the lesson on hex. Dividing by 256 moves the
number one byte to the right, and `% 256` keeps the lowest byte:

```rust
fn main() {
    let total: u32 = 1000;
    println!("{total} in hexadecimal is {total:08X}");
    println!("byte 0: {:02X}", total % 256);
    println!("byte 1: {:02X}", total / 256 % 256);
    println!("byte 2: {:02X}", total / 65536 % 256);
    println!("byte 3: {:02X}", total / 16777216 % 256);
}
```

```console runnable
$ cargo run
   Compiling memory v0.1.0 (/home/learner/lab/how-computers-store-data/memory)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/memory`
1000 in hexadecimal is 000003E8
byte 0: E8
byte 1: 03
byte 2: 00
byte 3: 00
```

65,536 is 256², and 16,777,216 is 256³: each byte's place is worth 256 times the one before, the way each hex
digit's is worth 16 times. In memory, byte 0 sits at the variable's address, byte 1 at the next address, and so on,
so the boxes read `E8 03 00 00`.

## Looking at real memory

The debugger from [[errors-and-debugging]] can show you the boxes themselves. Put this program in `src/main.rs`:

```rust
fn main() {
    let year: u16 = 2026;
    let mut total: u32 = 1000;
    let grade: u8 = 7;
    println!("{year} {total} {grade}");
    total = total + 1;
    println!("{total}");
}
```

Build it, then run it under `rust-gdb`. `-batch` runs the commands given with `-ex` one after another and quits:
stop before line 5 and before line 7, print the address of each variable, show the bytes from `year`'s address on,
then go on to the second stop and show `total`'s bytes again.

```console runnable
$ cargo build
   Compiling memory v0.1.0 (/home/learner/lab/how-computers-store-data/memory)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
$ rust-gdb -q -batch -ex 'break main.rs:5' -ex 'break main.rs:7' -ex run -ex 'print &year' -ex 'print &total' -ex 'print &grade' -ex 'x/10xb &year' -ex continue -ex 'x/4xb &total' target/debug/memory
Breakpoint 1 at 0x14c1b: file src/main.rs, line 5.
Breakpoint 2 at 0x14ce1: file src/main.rs, line 7.
[Thread debugging using libthread_db enabled]
Using host libthread_db library "/usr/lib/x86_64-linux-gnu/libthread_db.so.1".

Breakpoint 1, memory::main () at src/main.rs:5
5	    println!("{year} {total} {grade}");
$1 = (*mut u16) 0x7ffc1707196e
$2 = (*mut u32) 0x7ffc17071970
$3 = (*mut u8) 0x7ffc17071977
0x7ffc1707196e:	0xea	0x07	0xe8	0x03	0x00	0x00	0xfc	0x7f
0x7ffc17071976:	0x00	0x07
2026 1000 7

Breakpoint 2, memory::main () at src/main.rs:7
7	    println!("{total}");
0x7ffc17071970:	0xe9	0x03	0x00	0x00
```

Your addresses will be different, and different on every run: the system puts each program at a new, random place
in memory, so that an attacker cannot guess where things are. They are also far bigger than the machine's memory,
because the system gives every program its own numbering of the boxes and quietly maps it onto the real ones. The
pattern stays the same. Line by line:

- `print &year`: in gdb, `&` in front of a variable's name asks for its **address** instead of its value. (Rust
  uses `&` too, for something closely related, from [[text]] on.) `(*mut u16) 0x7ffc1707196e` is gdb's way of
  writing "the address of a `u16`", and then the address itself, in hex.
- `total` starts at `...970`, two bytes after `year`, because `year` is a `u16` and fills `...96e` and `...96f`.
  `grade` is at `...977`.
- `x/10xb &year`: **x** for examine, then **/10xb**: 10 units, printed in he**x**, each one **b**yte. gdb prints
  eight to a line, so the row continues on a second line that starts at the address eight further on, `...976`.
- `ea 07` is `year`: lowest byte first, so the number is `0x07EA`, which is 2026. `e8 03 00 00` is `total`,
  1000. `07` at the end is `grade`. The `fc 7f 00` between them belong to no variable; they hold whatever an earlier
  part of the program left there.
- After `continue`, the program ran `total = total + 1` and stopped before line 7. `total` is in the **same boxes**,
  at `...970`, which now hold `e9 03 00 00`: 1001.

That last point is what a variable is. `let mut total` gave the name `total` to four boxes, and changing it wrote new
bytes into those same boxes. Each function call gets its own boxes for its variables, in the call stack from
[[functions]], and they are reused when the call returns. [[memory-and-ownership]] goes further, into the two
regions of memory called the stack and the heap.

## How much memory data takes

Since every value of a type takes the same number of bytes, you can work out how much memory a lot of them need
before you write the program:

```rust
const READINGS: usize = 1_000_000;

fn main() {
    println!("as i64: {} bytes", READINGS * size_of::<i64>());
    println!("as i32: {} bytes", READINGS * size_of::<i32>());
    println!("as i8:  {} bytes", READINGS * size_of::<i8>());
}
```

```console runnable
$ cargo run
   Compiling memory v0.1.0 (/home/learner/lab/how-computers-store-data/memory)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/memory`
as i64: 8000000 bytes
as i32: 4000000 bytes
as i8:  1000000 bytes
```

A million temperatures take 8 MB as `i64` and 1 MB as `i8`. On a laptop, both are nothing. On a small sensor with
2 MB of memory, only one of them fits, and that is when the type you choose matters. `READINGS` is a `usize`, since
`size_of` gives a `usize` and Rust multiplies only numbers of the same type.

## Check yourself

````quiz
id: two-sizes
question: |
  What does this line print?

  ```rust
  println!("{}", size_of::<u16>() + size_of::<char>());
  ```
options:
  - text: "`6`"
    correct: true
  - text: "`3`"
    why: "A `char` holds any Unicode code point, so it takes 4 bytes, not 1."
  - text: "`20`"
    why: "`size_of` counts bytes, not bits: 2 + 4."
explain: "A `u16` is 2 bytes and a `char` 4."
````

````quiz
id: bytes-of-258
question: |
  What does this program print?

  ```rust
  fn main() {
      let number: u32 = 258;
      println!("{} {}", number % 256, number / 256 % 256);
  }
  ```
options:
  - text: "`2 1`"
    correct: true
  - text: "`1 2`"
    why: "`% 256` is the lowest byte, and it is printed first."
  - text: "`258 0`"
    why: "A byte holds at most 255, so 258 needs two of them: 1 × 256 + 2."
explain: "258 is `0x0102`: the lowest byte is 2 and the next is 1, which is also the order memory holds them in."
````

````quiz
id: read-little-endian
question: |
  `x/4xb` in the debugger shows the four bytes of a `u32` called `distance`:

  ```text
  0x7ffd9ed8249c:	0x2c	0x01	0x00	0x00
  ```

  What number is it?
options:
  - text: "300"
    correct: true
  - text: "11265"
    why: "That is `0x2C01`, reading the bytes left to right. The first byte is the lowest."
  - text: "45"
    why: "45 is `0x2C`, the lowest byte alone. The `0x01` above it is worth 256."
explain: "Lowest byte first, so the number is `0x0000012C`: 1 × 256 + 44 = 300."
````

````quiz
id: bytes-of-a-u16
question: |
  What does this program print?

  ```rust
  fn main() {
      let score: u16 = 0x2010;
      println!("{:02X} {:02X}", score % 256, score / 256);
  }
  ```
options:
  - text: "`10 20`"
    correct: true
  - text: "`20 10`"
    why: "`score % 256` keeps the lowest byte, `10`, and it is printed first."
  - text: "`16 32`"
    why: "`{:02X}` prints hex, so 16 shows as `10` and 32 as `20`."
explain: "Each hex pair is one byte. `0x2010` is the bytes `20` and `10`, and memory holds them as `10 20`."
````

```quiz
id: next-free-box
question: "A `u32` starts at address `0x1000`. Which addresses does it take?"
options:
  - text: "`0x1000` to `0x1003`"
    correct: true
  - text: "`0x1000` only"
    why: "Every address names one byte, and a `u32` is four bytes."
  - text: "`0x1000` to `0x1020`"
    why: "That would be 33 bytes. A `u32` takes four consecutive addresses."
  - text: "`0x1000` to `0x1004`"
    why: "That is five addresses. Counting from `0x1000`, four bytes end at `0x1003`."
explain: "The next value can start at `0x1004`."
```

```command
id: examine-total
question: "You are stopped in `rust-gdb` at a breakpoint. Type the gdb command that shows the 4 bytes at the address of the variable `total`, in hex."
accept: ["x/4xb &total"]
pattern: '^x/4xb +&total$'
placeholder: "x/..."
explain: "`x` examines memory: 4 units, in hex (`x`), of one byte each (`b`), starting at `&total`, the address of `total`."
```

````mistakes Mistakes beginners make here
- **`size_of<i32>()` without the `::`.** Rust reads the `<` and `>` as "less than" and "greater than":
  ```text
  error: comparison operators cannot be chained
  2 |     println!("{}", size_of<i32>());
    |                           ^   ^
  help: use `::<...>` instead of `<...>` to specify lifetime, type, or const arguments
  ```
- **Multiplying a `u32` by a size.** With `const READINGS: u32`, `READINGS * size_of::<i32>()` gives
  ``error[E0308]: mismatched types`` with ``expected `u32`, found `usize` ``, and then
  ``error[E0277]: cannot multiply `u32` by `usize` ``. The first error is the one to read. Make the count a
  `usize`.
- **Reading a little-endian row left to right.** `e8 03 00 00` is not `0xE8030000`. The first byte is the lowest:
  `0x000003E8`, 1000.
- **Expecting a `bool` to take one bit.** It takes a byte, because a byte is the smallest thing with an address.
- **Expecting an address to stay the same.** It changes from run to run. Addresses are for looking at a running
  program, never for writing into your code.
````

## Practice

The **Prepare the sandbox for this task** button makes each task's project in
`~/lab/how-computers-store-data`, if it is not there already. **Open in the editor** opens it in VS Code.

```task
id: fit-the-sensor
title: Fit two years of readings in a sensor
goal: |
  `~/lab/how-computers-store-data/sensor_log` works out how much memory a weather sensor needs for one reading a minute for two years, 1,051,200 readings. Each reading is a whole number of degrees from -40 to 50, and the sensor has only 2,000,000 bytes, but the program stores them as `i64` and needs 8,409,600. Change the type in `size_of` to the smallest one that holds every reading, so that it prints `1051200 readings take 1051200 bytes`, with no warnings.
hints:
  - "The readings can be negative, so the type must be signed."
  - "-40 to 50 fits in one byte, in the type from the lesson on negative numbers that holds -128 to 127."
folder: /home/learner/lab/how-computers-store-data/sensor_log
setup: |
  @include shared/memory-as-numbered-boxes.sh
checks:
  - name: The program says the readings take 1051200 bytes
    run: sy-run /home/learner/lab/how-computers-store-data/sensor_log
    expect: 1051200 readings take 1051200 bytes
  - name: The size is measured with size_of for an i8
    run: grep -c 'size_of::<i8>()' /home/learner/lab/how-computers-store-data/sensor_log/src/main.rs
    expect: "1"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/how-computers-store-data/sensor_log
    expect: no warnings
solution: |
  cd /home/learner/lab/how-computers-store-data/sensor_log
  cat > src/main.rs <<'RS'
  // a weather sensor keeps one reading a minute for two years
  const READINGS: usize = 1_051_200;

  fn main() {
      // each reading is a whole number of degrees, from -40 to 50
      let bytes = READINGS * size_of::<i8>();
      println!("{READINGS} readings take {bytes} bytes");
  }
  RS
  cargo run
```

```task
id: finish-byte-at
title: The bytes of a number, in memory order
goal: |
  In `~/lab/how-computers-store-data/byte_order`, finish `byte_at`: it gets a `u32` and an `index` from 0 to 3, and returns the byte at that position as memory holds it, lowest first, so `index` 0 is the lowest byte. When it is right, the program prints each number and its four bytes in hex, the order the debugger would show them in: `1000 is stored as E8 03 00 00`, `2026 is stored as EA 07 00 00`, `305419896 is stored as 78 56 34 12` and `4000000000 is stored as 00 28 6B EE`, one per line, with no warnings.
hints:
  - "Byte 0 is `number % 256`. Byte 1 is `number / 256 % 256`."
  - "Byte `index` is `number` divided by 256 to the power `index`, then `% 256`: `number / 256_u32.pow(index) % 256`."
folder: /home/learner/lab/how-computers-store-data/byte_order
setup: |
  @include shared/memory-as-numbered-boxes.sh
checks:
  - name: The program prints the bytes of each number, lowest first
    run: sy-run /home/learner/lab/how-computers-store-data/byte_order
    expect: |-
      1000 is stored as E8 03 00 00
      2026 is stored as EA 07 00 00
      305419896 is stored as 78 56 34 12
      4000000000 is stored as 00 28 6B EE
  - name: The placeholder todo!() is gone
    run: grep -c 'todo!' /home/learner/lab/how-computers-store-data/byte_order/src/main.rs
    expect: "0"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/how-computers-store-data/byte_order
    expect: no warnings
solution: |
  cd /home/learner/lab/how-computers-store-data/byte_order
  cat > src/main.rs <<'RS'
  fn main() {
      show(1000);
      show(2026);
      show(0x12345678);
      show(4_000_000_000);
  }

  fn show(number: u32) {
      println!(
          "{number} is stored as {:02X} {:02X} {:02X} {:02X}",
          byte_at(number, 0),
          byte_at(number, 1),
          byte_at(number, 2),
          byte_at(number, 3)
      );
  }

  // the byte at `index` of a u32 as memory holds it, lowest first: 0 is the lowest byte, 3 the highest
  fn byte_at(number: u32, index: u32) -> u32 {
      number / 256_u32.pow(index) % 256
  }
  RS
  cargo run
```

`0x12345678` makes the order easy to see: the bytes `12 34 56 78` come out as `78 56 34 12`.

## Words from this lesson

- **memory (RAM)**: where a running program keeps its values: one long row of bytes.
- **address**: the number of a byte in memory, its position in the row, usually written in hex.
- **variable**: a name for a place in memory: a starting address and as many bytes as its type takes.
- **`size_of::<T>()`**: the number of bytes one value of the type `T` takes.
- **`usize`**: the unsigned type as big as an address, 8 bytes here, which sizes and counts use.
- **little-endian**: storing a number's lowest byte at the lowest address; your sandbox does this.
- **big-endian**: storing the highest byte first; the order networks send numbers in.
- **`x` in gdb**: examine memory, as in `x/4xb &total`: 4 bytes in hex from the address of `total`.
