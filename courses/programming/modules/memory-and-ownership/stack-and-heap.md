---
id: stack-and-heap
title: The stack and the heap
summary: "A running program keeps its values in two places. The stack holds each function call's variables, whose sizes are known before the program runs; the heap holds data that can grow, such as the text of a `String` and the items of a `Vec`."
minutes: 30
objectives:
  - Say what a stack frame holds and when it goes away
  - "Explain why a `String` or a `Vec` keeps its contents on the heap, with only a pointer, a length and a capacity on the stack"
  - "Predict when a `Vec` has to move its items to a bigger block, and reserve room up front with `Vec::with_capacity`"
sources:
  - title: The Rust Programming Language, What Is Ownership? (The Stack and the Heap)
    url: https://doc.rust-lang.org/book/ch04-01-what-is-ownership.html
  - title: std::vec::Vec, Capacity and reallocation
    url: https://doc.rust-lang.org/std/vec/struct.Vec.html
  - title: std::mem::size_of_val
    url: https://doc.rust-lang.org/std/mem/fn.size_of_val.html
resources:
  - title: Rust by Example, Box, stack and heap
    url: https://doc.rust-lang.org/rust-by-example/std/box.html
    kind: guide
    note: "The same two places with their sizes printed, using `Box`, which you will meet with linked lists."
  - title: E0599 in the rustc error index
    url: https://doc.rust-lang.org/error_codes/E0599.html
    kind: reference
    note: "The error for calling a method a type does not have, such as `push` on an array."
---

## Two kinds of data

A thermometer program knows exactly how much room one reading needs: an `f64` is 8 bytes, today and every day. A shopping list is different. It may hold two items when the program starts and twenty by the end, and each item's text can be short or long. A running program keeps these two kinds of data in two different places of memory, the **stack** and the **heap**, and knowing which is which explains everything else in this module.

In [[how-computers-store-data]] you pictured memory as a long row of numbered boxes, one byte each, and a variable as a place in that row. In [[functions]] you drew the call stack, one block per function call. Both pictures are right. This lesson puts them together.

````tip Try the programs yourself
Every program in this module was run in the sandbox. To run one yourself, make a project for it, open its `src/main.rs` in the editor, paste the program in, save, and type `cargo run` in the terminal:

```sh runnable
mkdir -p ~/lab/memory-and-ownership
cd ~/lab/memory-and-ownership
cargo new sizes
cd sizes
```
````

## The stack

When a function is called, the program sets aside a block of memory for that call, called a **stack frame**. The frame holds the call's parameters and variables. Frames pile up like plates: calling a function puts a new frame on top, and when the function returns, its frame is taken off and that memory is free for the next call. The pile is the **stack**.

```text
main has called average, and average is running:

          +--------------------------------+
  top --> | average                        |
          |   total    63.5    (8 bytes)   |
          |   count    3       (8 bytes)   |
          +--------------------------------+
          | main                           |
          |   week     [21.5, 20.0, 22.0]  |
          |   result   not set yet         |
          +--------------------------------+

average returns: its frame is taken off, and main's frame is on top again.
```

Putting a frame on and taking it off is very fast, because the program only moves a marker that says where the top is. The price is that every value in a frame must have a size the compiler knows before the program runs, since the frame is laid out in advance.

You can ask Rust how many bytes a value takes. `std::mem::size_of_val` is a function in the `mem` (memory) part of the standard library. You lend it a value with `&`, the way you lent text to functions in [[text]], and it gives back the value's size in bytes:

```rust
fn main() {
    let day: u8 = 14;
    let celsius: f64 = 21.5;
    let raining = false;
    let grade = 'B';
    let week = [18, 19, 21, 20, 17, 16, 18];

    println!("bytes each value takes:");
    println!("day      {}", std::mem::size_of_val(&day));
    println!("celsius  {}", std::mem::size_of_val(&celsius));
    println!("raining  {}", std::mem::size_of_val(&raining));
    println!("grade    {}", std::mem::size_of_val(&grade));
    println!("week     {}", std::mem::size_of_val(&week));
}
```

```console
$ cargo run
   Compiling sizes v0.1.0 (/home/learner/lab/memory-and-ownership/sizes)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/sizes`
bytes each value takes:
day      1
celsius  8
raining  1
grade    4
week     28
```

- `day` is a `u8`: one byte, the eight bits you counted in [[how-computers-store-data]].
- `celsius` is an `f64`: 8 bytes.
- `raining` is a `bool`. It needs only one bit, but a byte is the smallest box with its own number, so it takes one byte.
- `grade` is a `char`: 4 bytes, enough to hold the number of any Unicode character.
- `week` is an array of seven `i32` values (the type Rust picks for whole numbers when you do not name one): 7 times 4 is 28 bytes. An array's length is part of its type, so its size is fixed too.

Every one of these sizes is known when the program is compiled, and each of these values lives entirely in `main`'s stack frame.

## The heap

Some data's size is only known while the program runs: a list that grows, or text built up from pieces. That data goes on the **heap**, a large area of memory for blocks of any size. When the program needs room, it asks the **allocator**, the part of the program that manages the heap, for a block of so many bytes. The allocator finds a free block and hands back its **address**, the number of its first box. When the program has finished with the block, it gives it back, or **frees** it, so the room can be used again.

An address is a number of a fixed size, 8 bytes on this machine, so it fits in a stack frame. A value that holds an address is called a **pointer**: it points at the place in memory where the real data is.

That is how a `String` is built:

```rust
fn main() {
    let short = String::from("tea");
    let long = String::from("a large loaf of sourdough bread");

    println!("short: {} bytes of text", short.len());
    println!("long:  {} bytes of text", long.len());
    println!("short on the stack: {} bytes", std::mem::size_of_val(&short));
    println!("long on the stack:  {} bytes", std::mem::size_of_val(&long));
}
```

```console
$ cargo run
   Compiling sizes v0.1.0 (/home/learner/lab/memory-and-ownership/sizes)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/sizes`
short: 3 bytes of text
long:  31 bytes of text
short on the stack: 24 bytes
long on the stack:  24 bytes
```

The text is 3 bytes in one and 31 in the other, but the `String` itself is 24 bytes both times. Those 24 bytes in the stack frame are three numbers of 8 bytes each:

- a pointer, the address of the text on the heap;
- the **length**, how many bytes of text there are now, which `len()` gives you;
- the **capacity**, how many bytes the heap block has room for, which `capacity()` gives you.

```text
          stack (main's frame)                     heap
         +--------------------------+
  short  | pointer  ----------------+------->  +---+---+---+
         | length   3               |          | t | e | a |
         | capacity 3               |          +---+---+---+
         +--------------------------+
```

A `Vec` is built the same way: a pointer, a length and a capacity on the stack, and the items themselves in a block on the heap.

### Seeing the addresses

`{:p}` in `println!` prints an address instead of a value. `&price` is the address of the variable `price`, and `item.as_ptr()` is the address stored in `item`'s pointer, where its text is:

```rust
fn main() {
    let price = 250;
    let item = String::from("bread");

    println!("price is at       {:p}", &price);
    println!("item is at        {:p}", &item);
    println!("item's text is at {:p}", item.as_ptr());
}
```

```console
$ cargo run
   Compiling sizes v0.1.0 (/home/learner/lab/memory-and-ownership/sizes)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/sizes`
price is at       0x7ffec6d8bcfc
item is at        0x7ffec6d8bd00
item's text is at 0x564186a6cd50
$ cargo run
   Compiling sizes v0.1.0 (/home/learner/lab/memory-and-ownership/sizes)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/sizes`
price is at       0x7fff2504c7dc
item is at        0x7fff2504c7e0
item's text is at 0x5638b90a5d50
```

The addresses are in hexadecimal, as in [[how-computers-store-data]]. They change on every run, and yours will be different again: the system puts the stack and the heap in a new random spot each time a program starts, which makes some attacks harder. What stays the same is the shape. `price` and `item` sit next to each other in `main`'s frame (`...cfc` and `...d00` are 4 apart, the 4 bytes of an `i32`), and the text is far away, in the heap.

## A Vec that grows

A `Vec` that runs out of room has to find more:

```rust
fn main() {
    let mut list = Vec::new();
    println!("empty: length {}, capacity {}", list.len(), list.capacity());

    for item in ["milk", "eggs", "bread", "apples", "rice"] {
        list.push(String::from(item));
        println!("added {item}: length {}, capacity {}", list.len(), list.capacity());
    }
}
```

```console
$ cargo run
   Compiling sizes v0.1.0 (/home/learner/lab/memory-and-ownership/sizes)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/sizes`
empty: length 0, capacity 0
added milk: length 1, capacity 4
added eggs: length 2, capacity 4
added bread: length 3, capacity 4
added apples: length 4, capacity 4
added rice: length 5, capacity 8
```

- `Vec::new()` makes an empty list with no heap block yet: capacity 0.
- The first `push` asks the allocator for a block with room for 4 items.
- The next three pushes fill that block. Nothing new is asked for.
- The fifth item does not fit. The `Vec` asks for a new block twice as big, copies the four items across, puts `"rice"` after them, and frees the old block.

```text
after four pushes:  pointer --> [ milk | eggs | bread | apples ]              capacity 4

push "rice":        1. ask the allocator for a block with room for 8
                    2. copy the 4 items into it
                    3. free the old block
                    pointer --> [ milk | eggs | bread | apples | rice | | | ]  capacity 8
```

Doubling keeps the copying rare: a list of whole numbers that grows to 1,000 items asks for a new block only nine times, with room for 4, 8, 16 and so on up to 1,024. Notice one more thing: when the list grows, its items can end up at a new address. The lesson on borrowing to change shows why that matters.

When you know how many items there will be, ask for the room once. `Vec::with_capacity(5)` makes an empty list whose block already has room for 5 items:

```rust
fn main() {
    let mut list = Vec::with_capacity(5);
    println!("length {}, capacity {}", list.len(), list.capacity());
    for item in ["milk", "eggs", "bread", "apples", "rice"] {
        list.push(item);
    }
    println!("length {}, capacity {}", list.len(), list.capacity());
}
```

```console
$ cargo run
   Compiling sizes v0.1.0 (/home/learner/lab/memory-and-ownership/sizes)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/sizes`
length 0, capacity 5
length 5, capacity 5
```

The length starts at 0: capacity is room, not items. The five pushes fill the room, and the list never has to move.

## What lives where

| The variable | In the stack frame | On the heap |
| --- | --- | --- |
| `let n: i32 = 5;` | the 4 bytes of `n` | nothing |
| `let a = [1, 2, 3];` | all 12 bytes of the array | nothing |
| `let s = String::from("tea");` | a pointer, a length and a capacity: 24 bytes | the 3 bytes of text |
| `let v = vec![1, 2, 3];` | a pointer, a length and a capacity: 24 bytes | the items, 12 bytes |

## Who gives the heap memory back?

A stack frame goes away by itself when its function returns. A heap block does not: something has to free it, at the right moment, exactly once. Languages answer this in three ways.

- In C, the programmer frees each block by hand. Forget, and the program keeps memory it no longer uses, a **memory leak**; free a block twice, or use it after freeing it, and the program can crash or quietly read the wrong data.
- In Python, Java and JavaScript, a **garbage collector**, a part of the language that runs alongside your program, looks from time to time for blocks nothing uses any more and frees them. It is safe, but it costs time while the program runs, and you cannot say when it will happen.
- Rust does neither. Every value has exactly one variable responsible for it, its **owner**, and when the owner goes away, Rust frees the value's heap memory at that exact point in the code. The compiler checks the rules that make this safe before the program ever runs. The next lesson is about those rules.

## Check yourself

What does this program print?

```rust
fn main() {
    let short = String::from("hi");
    let long = String::from("hello, world");
    println!("{} {}", short.len(), long.len());
    println!("{} {}", std::mem::size_of_val(&short), std::mem::size_of_val(&long));
}
```

```quiz
id: predict-string-sizes
question: What does the program above print?
options:
  - text: "`2 12`, then `24 24`"
    correct: true
  - text: "`2 12`, then `2 12`"
    why: "`size_of_val` measures the `String` in the stack frame, not its text on the heap."
  - text: "`2 12`, then `26 36`"
    why: "The text is not inside the `String` value at all; only its address is."
  - text: "`24 24`, then `24 24`"
    why: "`len()` is the number of bytes of text: 2 for `hi`, 12 for `hello, world`."
explain: "Every `String` is the same 24 bytes on the stack, a pointer, a length and a capacity, however long its text is."
```

What does this program print?

```rust
fn main() {
    let mut scores = Vec::new();
    for score in [7, 9, 4, 10, 8, 6] {
        scores.push(score);
    }
    println!("{} {}", scores.len(), scores.capacity());
}
```

```quiz
id: predict-vec-capacity
question: What does the program above print?
options:
  - text: "`6 8`"
    correct: true
  - text: "`6 6`"
    why: "A `Vec` grows by doubling: room for 4, then for 8. It does not shrink its block to fit."
  - text: "`6 4`"
    why: "Six items cannot fit in room for four; the fifth push made the block bigger."
  - text: "`8 8`"
    why: "The length counts the items pushed, which is 6."
explain: "The first push makes room for 4. The fifth does not fit, so the list moves to a block with room for 8, and the sixth fits in it."
```

What does this program print?

```rust
fn main() {
    let fixed = [7, 9, 4];
    let growing = vec![7, 9, 4];
    println!("{} {}", std::mem::size_of_val(&fixed), std::mem::size_of_val(&growing));
}
```

```quiz
id: predict-array-or-vec
question: What does the program above print?
options:
  - text: "`12 24`"
    correct: true
  - text: "`12 12`"
    why: "The `Vec`'s three numbers are on the heap. In the stack frame it is a pointer, a length and a capacity."
  - text: "`3 3`"
    why: "`size_of_val` counts bytes, not items, and each `i32` is 4 bytes."
  - text: "`24 24`"
    why: "An array keeps its items in the frame itself: 3 times 4 bytes."
explain: "An array is all on the stack, so its size is its items: 12 bytes. A `Vec` on the stack is always 24 bytes, whatever it holds."
```

```quiz
id: what-is-on-the-heap
question: Which of these values keep data on the heap? Pick every one.
options:
  - text: "`String::from(\"oat milk\")`"
    correct: true
    why: The text goes on the heap, and the `String` keeps its address.
  - text: "`vec![1.5, 2.0]`"
    correct: true
    why: A `Vec` keeps its items in a heap block, so it can grow.
  - text: "`[1.5, 2.0]`"
    why: An array's size is fixed when the program is compiled, so it lives in the stack frame.
  - text: "`42_u32`"
    why: A number has a fixed size, 4 bytes for a `u32`, and lives on the stack.
explain: "Data that can grow, or whose size is only known while the program runs, goes on the heap."
```

```quiz
id: frame-goes-away
question: "`main` calls `average`, and `average` returns. What happens to `average`'s variables?"
options:
  - text: "Its stack frame is taken off the stack, and the memory is free for the next call"
    correct: true
  - text: "They stay on the stack until `main` returns"
    why: "Each call's frame goes away as soon as that call returns."
  - text: "A garbage collector frees them some time later"
    why: "Rust has no garbage collector, and the stack never needs one: a frame goes when its call ends."
explain: "The stack only ever grows and shrinks at the top, one frame per call."
```

## Practice

The **Prepare the sandbox for this task** button makes this lesson's packages in `~/lab/memory-and-ownership`, if they are not there yet: `shopping_list` and `hourly_readings`. Each task's **Open in the editor** opens its folder.

```task
id: array-to-vec
title: A list that can grow
goal: |
  `~/lab/memory-and-ownership/shopping_list` starts a shopping list with two items and then adds `bread` and `apples` with `push`, but it does not build: the list is an array, and an array's size is fixed. Make the list a `Vec` so that it can grow, keep the two `push` lines, and make it print:

      4 items:
      - milk
      - eggs
      - bread
      - apples
hints:
  - "Read the error: E0599 says an array `[&str; 2]` has no method named `push`."
  - "`vec![\"milk\", \"eggs\"]` makes a `Vec` with the same two items, with its items on the heap where there is room to grow."
folder: /home/learner/lab/memory-and-ownership/shopping_list
setup: |
  @include shared/heap.sh
checks:
  - name: The program prints the four items
    run: sy-run /home/learner/lab/memory-and-ownership/shopping_list
    expect: |-
      4 items:
      - milk
      - eggs
      - bread
      - apples
  - name: It builds, and still adds two items with push
    run: |
      sy-build /home/learner/lab/memory-and-ownership/shopping_list
      grep -c 'push(' /home/learner/lab/memory-and-ownership/shopping_list/src/main.rs
    expect: |-
      ok
      2
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/memory-and-ownership/shopping_list
    expect: no warnings
solution: |
  cd /home/learner/lab/memory-and-ownership/shopping_list
  cat > src/main.rs <<'RS'
  fn main() {
      // the list starts with two items and has to grow
      let mut list = vec!["milk", "eggs"];
      list.push("bread");
      list.push("apples");
      println!("{} items:", list.len());
      for item in list {
          println!("- {item}");
      }
  }
  RS
  cargo run
```

```task
id: reserve-room
title: Ask for the room once
goal: |
  `~/lab/memory-and-ownership/hourly_readings` stores one temperature reading for each of the 24 hours of a day. It counts how often the list had to grow while the readings went in, and prints `24 readings, capacity 32` and `the list grew 4 times`. The program always stores exactly 24 readings, so it can ask for all the room before the first one. Change how `readings` is made so that it prints:

      24 readings, capacity 24
      the list grew 0 times
hints:
  - "`Vec::new()` starts with no room at all, so the first push, the fifth, the ninth and the seventeenth each had to find a bigger block."
  - "`Vec::with_capacity(24)` makes an empty list with room for 24 items already."
folder: /home/learner/lab/memory-and-ownership/hourly_readings
setup: |
  @include shared/heap.sh
checks:
  - name: The program prints capacity 24 and 0 times
    run: sy-run /home/learner/lab/memory-and-ownership/hourly_readings
    expect: |-
      24 readings, capacity 24
      the list grew 0 times
  - name: The list is made with Vec::with_capacity
    run: grep -c 'Vec::with_capacity(' /home/learner/lab/memory-and-ownership/hourly_readings/src/main.rs
    expect: "1"
solution: |
  cd /home/learner/lab/memory-and-ownership/hourly_readings
  cat > src/main.rs <<'RS'
  fn main() {
      // one temperature reading for every hour of a day: always 24 of them
      let mut readings = Vec::with_capacity(24);
      let mut capacity = readings.capacity();
      let mut grew = 0;
      for hour in 0..24 {
          readings.push(12 + hour / 2);
          if readings.capacity() != capacity {
              grew += 1;
              capacity = readings.capacity();
          }
      }
      println!("{} readings, capacity {}", readings.len(), readings.capacity());
      println!("the list grew {grew} times");
  }
  RS
  cargo run
```

````mistakes Common mistakes
- **Calling `push` on an array.** An array's length is part of its type, so it can never grow, and rustc says ``error[E0599]: no method named `push` found for array `[&str; 2]` in the current scope``. Make it a `Vec` with `vec![...]`.
- **Reading capacity as the number of items.** A list with length 5 and capacity 8 has five items, and `list[5]` panics:

  ```text
  thread 'main' (34001) panicked at src/main.rs:7:24:
  index out of bounds: the len is 5 but the index is 5
  ```
- **Expecting `with_capacity` to make items.** `Vec::with_capacity(24)` gives room for 24 items and holds none, so `readings[0] = 12` panics with `index out of bounds: the len is 0 but the index is 0`. Add items with `push`.
- **Measuring text with `size_of_val`.** It measures the `String` in the stack frame, always 24 bytes. The text's size is `len()`.
````

## Words from this lesson

- **stack**: the memory where each function call keeps its variables, in frames piled one on top of another.
- **stack frame**: the block of stack memory one function call uses; it goes away when the call returns.
- **heap**: memory for data whose size is only known while the program runs, handed out in blocks.
- **allocator**: the part of a program that hands out heap blocks and takes them back.
- **address**: the number of a place in memory.
- **free**: to give a heap block back so its room can be used again.
- **pointer**: a value that holds an address, pointing at data stored somewhere else.
- **length**: how many items, or bytes of text, a `Vec` or `String` holds now.
- **capacity**: how many items its heap block has room for before it has to grow.
- **memory leak**: heap memory a program no longer uses but never gives back.
- **garbage collector**: a part of some languages that finds unused heap memory and frees it while the program runs.
- **owner**: the one variable responsible for a value, and for freeing its heap memory.
