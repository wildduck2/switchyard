---
id: stack-and-heap
title: Stack and heap
summary: "Ownership exists to manage memory, so this lesson looks at memory first. Measure values with `size_of`, print the addresses of variables in two stack frames, put a value on the heap with `Box`, take a `String` apart into its pointer, length and capacity, watch it grow, and crash a program by putting 16 MiB on an 8 MiB stack."
minutes: 35
objectives:
  - Tell the stack from the heap, and say which values live where
  - Measure types with `size_of`, and explain the sizes of `Box`, `String`, `Vec` and `&str`
  - Read a `String`'s pointer, length and capacity, and predict when it reallocates
  - Recognise a stack overflow, and move a large value to the heap
sources:
  - title: The Rust Programming Language, What Is Ownership?
    url: https://doc.rust-lang.org/book/ch04-01-what-is-ownership.html
  - title: std::string::String, Representation
    url: https://doc.rust-lang.org/std/string/struct.String.html#representation
  - title: std::vec::Vec, Capacity and reallocation
    url: https://doc.rust-lang.org/std/vec/struct.Vec.html#capacity-and-reallocation
  - title: std::mem::size_of
    url: https://doc.rust-lang.org/std/mem/fn.size_of.html
  - title: std::boxed
    url: https://doc.rust-lang.org/std/boxed/index.html
resources:
  - title: The Rust Reference, Type layout
    url: https://doc.rust-lang.org/reference/type-layout.html
    kind: reference
    note: The sizes and alignments of Rust's types, and what the compiler is free to change.
  - title: Vec's guarantees
    url: https://doc.rust-lang.org/std/vec/struct.Vec.html#guarantees
    kind: reference
    note: What `Vec` promises about its pointer, capacity and length, and when it allocates.
  - title: std::thread, Stack size
    url: https://doc.rust-lang.org/std/thread/index.html#stack-size
    kind: reference
    note: How big a spawned thread's stack is, and how to change it.
---

## Two places for values

A running program keeps its values in two parts of memory, and the Book is blunt about why a Rust programmer has to know which: "whether a value is on the stack or the heap affects how the language behaves and why you have to make certain decisions."

- The **stack** holds values "in the order it gets them and removes the values in the opposite order", last in, first out. Each function call pushes a **frame** with its arguments and local variables, and the frame is popped when the function returns. Everything on the stack has a size known when the program is compiled.
- The **heap** is for everything else: data whose size is unknown at compile time, or "a size that might change". The program asks the **allocator** for a number of bytes; the allocator "finds an empty spot in the heap that is big enough, marks it as being in use, and returns a pointer, which is the address of that location". The pointer has a fixed size, so it can live on the stack.

Pushing onto the stack is cheap, since the place is always the top. Allocating costs more, since the allocator must search and keep its books, and reading heap data means following a pointer first. And a heap block stays in use until someone gives it back. The Book names the problems this leaves: "Keeping track of what parts of code are using what data on the heap, minimizing the amount of duplicate data on the heap, and cleaning up unused data on the heap so that you don’t run out of space are all problems that ownership addresses."

This lesson looks at both, with numbers from the sandbox. Make a package for this module's experiments:

```console runnable
$ cd /home/learner/lab
$ cargo new ownership
    Creating binary (application) `ownership` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd ownership
```

## How big a value is

`size_of::<T>()` gives the size of a type `T` in bytes. It is in `std::mem`, and in the prelude, so it needs no `use`:

```console runnable
$ cat src/main.rs
fn main() {
    println!("i32        {:>2} bytes", size_of::<i32>());
    println!("u8         {:>2} bytes", size_of::<u8>());
    println!("f64        {:>2} bytes", size_of::<f64>());
    println!("bool       {:>2} bytes", size_of::<bool>());
    println!("char       {:>2} bytes", size_of::<char>());
    println!("(i32, u8)  {:>2} bytes", size_of::<(i32, u8)>());
    println!("[i32; 4]   {:>2} bytes", size_of::<[i32; 4]>());
    println!("&i32       {:>2} bytes", size_of::<&i32>());
    println!("Box<i32>   {:>2} bytes", size_of::<Box<i32>>());
    println!("String     {:>2} bytes", size_of::<String>());
    println!("Vec<i32>   {:>2} bytes", size_of::<Vec<i32>>());
    println!("&str       {:>2} bytes", size_of::<&str>());
}
$ cargo run -q
i32         4 bytes
u8          1 bytes
f64         8 bytes
bool        1 bytes
char        4 bytes
(i32, u8)   8 bytes
[i32; 4]   16 bytes
&i32        8 bytes
Box<i32>    8 bytes
String     24 bytes
Vec<i32>   24 bytes
&str       16 bytes
```

`{:>2}` right-aligns each number in two columns, and `-q` hides Cargo's own lines so only the program's output shows. Row by row:

- The scalars are what [[common-concepts]] said: 4 bytes for an `i32` and a `char`, 8 for an `f64`, 1 for a `u8` and a `bool`.
- `(i32, u8)` holds 5 bytes of data in 8. The std docs define a size as "the offset in bytes between successive elements in an array with that item type including alignment padding": an `i32` must start at an address divisible by 4, so the tuple is padded to a multiple of 4.
- `[i32; 4]` is 4 × 4 bytes. An array's elements are part of the array, all 16 bytes of them, wherever the array lives.
- `&i32` and `Box<i32>` are each one address: 8 bytes on a 64-bit machine. A reference points at a value someone else owns; a box points at a value on the heap that the box owns.
- `String` and `Vec<i32>` are 24 bytes, whatever they hold: three 8-byte fields, a pointer, a length and a capacity. The text or the elements are on the heap, not in those 24 bytes.
- `&str` is 16 bytes: an address and a length. A reference to a value whose size is not part of its type carries the size with it. The slices lesson comes back to it.

Every size here is known at compile time, which is what lets these values live on the stack. A `String` whose text grows from 5 bytes to 5 megabytes is 24 bytes on the stack the whole time.

## Stack frames

`{:p}` prints a reference's address. Print the addresses of locals in `main`, in a function `main` calls, and of a value on the heap:

```console runnable
$ cat src/main.rs
fn main() {
    let a = 1;
    let b = 2;
    println!("main:  a = {a} at {:p}", &a);
    println!("main:  b = {b} at {:p}", &b);
    inner();
    let h = Box::new(3);
    println!("main:  h at {:p} points to {h} at {:p}", &h, h);
}

fn inner() {
    let c = 3;
    println!("inner: c = {c} at {:p}", &c);
}
$ cargo run -q
main:  a = 1 at 0xffffc1e0dc00
main:  b = 2 at 0xffffc1e0dc04
inner: c = 3 at 0xffffc1e0db54
main:  h at 0xffffc1e0dca8 points to 3 at 0xaaaae0362d50
```

Your addresses will differ, and so will every run's, but the pattern stays:

- `a` and `b` are 4 bytes apart: two `i32`s side by side in `main`'s frame.
- `c` is in `inner`'s frame, pushed on top of `main`'s while `inner` runs, and its address is *lower*: on this machine the stack grows down, toward smaller addresses. When `inner` returns, its frame is popped and `c` is gone.
- `h`, a `Box`, is in `main`'s frame too (`0xffff…`), but the `3` it points to is far away (`0xaaaa…`), on the heap.

`{:p}` with `&h` prints where the box itself is; with `h` it prints the address the box holds.

## A box

`Box::new(value)` moves `value` to the heap and gives back a box that points to it. "Boxes provide ownership for this allocation, and drop their contents when they go out of scope," say the std docs: when the box's variable ends, the heap memory is given back. `*` follows the pointer:

```console runnable
$ cat src/main.rs
fn main() {
    let b = Box::new(5);
    let n = *b + 1;
    println!("b = {b}, n = {n}");
}
$ cargo run -q
b = 5, n = 6
```

`*b` is the `5` on the heap, so `n` is 6. `println!` prints the value a box points to, so `{b}` shows `5`, not an address. A box of one `i32` is a waste, 8 bytes of pointer and an allocation for 4 bytes of data; [[smart-pointers]] covers what boxes are for. Here it shows the smallest case of a value on the stack owning memory on the heap, and `String` and `Vec` are built the same way.

## A `String`'s three parts

The std docs: "A String is made up of three components: a pointer to some bytes, a length, and a capacity. The pointer points to the internal buffer which String uses to store its data. The length is the number of bytes currently stored in the buffer, and the capacity is the size of the buffer in bytes." And: "This buffer is always stored on the heap." Three methods read the three parts, `as_ptr`, `len` and `capacity`:

```console runnable
$ cat src/main.rs
fn main() {
    let mut s = String::from("hello");
    println!("{s:?}: ptr {:p}, len {}, capacity {}", s.as_ptr(), s.len(), s.capacity());
    s.push_str(", world");
    println!("{s:?}: ptr {:p}, len {}, capacity {}", s.as_ptr(), s.len(), s.capacity());
}
$ cargo run -q
"hello": ptr 0xaaaaf946ad50, len 5, capacity 5
"hello, world": ptr 0xaaaaf946ad50, len 12, capacity 12
```

`String::from("hello")` asked for exactly 5 bytes and copied `hello` into them. `push_str` needed room for 12, so the `String` grew its buffer to 12. The 24 bytes on the stack changed (the length and the capacity), and the heap buffer changed with them.

```diagram string-layout
`s` on the stack: a pointer, a length and a capacity, 8 bytes each. The pointer leads to the five bytes of `hello` on the heap.
```

A string literal is different. Its text is part of the program file, and the variable holds an address into it:

```console runnable
$ cat src/main.rs
fn main() {
    let literal = "hello";
    let owned = String::from("hello");
    println!("literal at {:p}, {} bytes", literal.as_ptr(), literal.len());
    println!("owned   at {:p}, {} bytes", owned.as_ptr(), owned.len());
}
$ cargo run -q
literal at 0xaaaabc20d78e, 5 bytes
owned   at 0xaaaadf95fd50, 5 bytes
```

The literal's bytes sit at an odd address among the program's own data, put there when the program was compiled; the `String`'s bytes were copied to the heap when it ran. The Book: "In the case of a string literal, we know the contents at compile time, so the text is hardcoded directly into the final executable." That is why a literal cannot grow, and why `String` exists.

## Growing

Push one character at a time into an empty `String` and print a line each time its capacity changes:

```console runnable
$ cat src/main.rs
fn main() {
    let mut s = String::new();
    let mut last = s.capacity();
    println!("len {:>3}  capacity {:>3}  ptr {:p}", s.len(), last, s.as_ptr());
    for _ in 0..100 {
        s.push('x');
        if s.capacity() != last {
            last = s.capacity();
            println!("len {:>3}  capacity {:>3}  ptr {:p}", s.len(), last, s.as_ptr());
        }
    }
}
$ cargo run -q
len   0  capacity   0  ptr 0x1
len   1  capacity   8  ptr 0xaaaaf88fbd50
len   9  capacity  16  ptr 0xaaaaf88fbd50
len  17  capacity  32  ptr 0xaaaaf88fbd50
len  33  capacity  64  ptr 0xaaaaf88fbd50
len  65  capacity 128  ptr 0xaaaaf88fbd50
```

- `String::new()` allocates nothing: capacity 0, and a pointer of `0x1`, a placeholder that is never followed. Empty strings cost no allocation.
- The first push allocates 8 bytes, the smallest buffer a `String` makes.
- From there, each time the length would pass the capacity, the capacity **doubles**: 16, 32, 64, 128. A hundred pushes cost five allocations, not a hundred.
- The pointer stayed the same here because the allocator could extend the block where it was: nothing else had been allocated after it.

When the allocator cannot extend a block in place, growing means a new, larger block, a copy of the bytes, and the old block given back. Put another `String` right after the first one and grow the first past the room it has:

```console runnable
$ cat src/main.rs
fn main() {
    let mut s = String::from("hello");
    println!("ptr {:p}, len {:>2}, capacity {:>2}", s.as_ptr(), s.len(), s.capacity());
    let other = String::from("in the way");
    s.push_str(", world, and everyone in it");
    println!("ptr {:p}, len {:>2}, capacity {:>2}", s.as_ptr(), s.len(), s.capacity());
    println!("other at {:p}", other.as_ptr());
}
$ cargo run -q
ptr 0xaaaaec7d1d50, len  5, capacity  5
ptr 0xaaaaec7d1d90, len 32, capacity 32
other at 0xaaaaec7d1d70
```

`other`'s bytes were at `…d70`, in the way, so the 32-byte buffer went to `…d90` and the old one at `…d50` was freed. Anything that still pointed at `…d50` would now point at freed memory. Keep that picture: it is exactly what the borrowing rules later in this module prevent.

When you know how much a `String` will hold, ask for it once with `String::with_capacity`:

```console runnable
$ cat src/main.rs
fn main() {
    let mut s = String::with_capacity(100);
    let mut last = s.capacity();
    println!("len {:>3}  capacity {:>3}", s.len(), last);
    for _ in 0..100 {
        s.push('x');
        if s.capacity() != last {
            last = s.capacity();
            println!("len {:>3}  capacity {:>3}", s.len(), last);
        }
    }
    println!("len {:>3}  capacity {:>3}", s.len(), s.capacity());
}
$ cargo run -q
len   0  capacity 100
len 100  capacity 100
```

One allocation at the start, none in the loop. A `Vec` grows the same way, counting elements instead of bytes:

```console runnable
$ cat src/main.rs
fn main() {
    let mut v: Vec<i32> = Vec::new();
    let mut last = v.capacity();
    println!("len {:>2}  capacity {:>2}", v.len(), last);
    for n in 0..20 {
        v.push(n);
        if v.capacity() != last {
            last = v.capacity();
            println!("len {:>2}  capacity {:>2}  heap bytes {:>2}", v.len(), last, last * size_of::<i32>());
        }
    }
}
$ cargo run -q
len  0  capacity  0
len  1  capacity  4  heap bytes 16
len  5  capacity  8  heap bytes 32
len  9  capacity 16  heap bytes 64
len 17  capacity 32  heap bytes 128
```

The first allocation is 4 elements, 16 bytes, and it doubles from there. The std docs give the same advice as for `String`: when the vector's length passes its capacity "it will have to reallocate, which can be slow. For this reason, it is recommended to use `Vec::with_capacity` whenever possible to specify how big the vector is expected to get." Doubling is how the standard library behaves today, not a promise; the docs promise only that the capacity is enough. [[collections]] goes further into both types.

## Length counts bytes

A `String`'s length is in bytes, not characters:

```console runnable
$ cat src/main.rs
fn main() {
    let s = String::from("héllo");
    println!("{} chars, len {}, capacity {}", s.chars().count(), s.len(), s.capacity());
    println!("{:?}", s.as_bytes());
}
$ cargo run -q
5 chars, len 6, capacity 6
[104, 195, 169, 108, 108, 111]
```

`as_bytes` shows the buffer: `h` is the byte 104, and `é` is two bytes, 195 and 169, in UTF-8. Five characters, six bytes. The slices lesson shows what happens when code forgets this.

## When the stack is too small

The stack has a fixed size, set when the program starts. `ulimit -s` shows the limit, in KiB, for programs started from the shell:

```console runnable
$ ulimit -s
8192
```

8 MiB for the main thread. A local array is on the stack with all its elements, so a 16 MiB array cannot fit:

```console runnable
$ cat src/main.rs
fn main() {
    let grid = [1u8; 16 * 1024 * 1024];
    let mut total: u64 = 0;
    for cell in grid {
        total += cell as u64;
    }
    println!("{total}");
}
$ cargo run
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.64s
     Running `target/debug/ownership`

thread 'main' (8649) has overflowed its stack
fatal runtime error: stack overflow, aborting
[1]    8649 abort      cargo run
```

It compiles, so the size is not a compile-time error. When `main`'s frame grows past the 8 MiB, the program touches memory that is not stack, and Rust's runtime catches the fault: "has overflowed its stack", with the thread's name and ID. It cannot recover, so it **aborts**, and the shell reports the process killed by the abort signal. Nothing after the overflow ran.

`vec![1u8; 16 * 1024 * 1024]` makes the same 16 MiB of ones, on the heap. Only the `Vec`'s 24 bytes stay on the stack:

```console runnable
$ cat src/main.rs
fn main() {
    let grid = vec![1u8; 16 * 1024 * 1024];
    let mut total: u64 = 0;
    for cell in grid {
        total += cell as u64;
    }
    println!("{total}");
}
$ cargo run
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.34s
     Running `target/debug/ownership`
16777216
```

16 777 216 ones, added up. An optimised build does not rescue the array version: `cargo run --release` overflows the same way, because the array is still a local of 16 MiB. Threads you start yourself get a smaller stack, 2 MiB by default, which [[concurrency]] covers. The rule of thumb: large or growing data goes on the heap, in a `Vec`, a `String` or a `Box`, and the stack keeps the small fixed-size handles to it.

## Check yourself

```quiz
id: string-size
question: "A `String` holds the full text of a 3 MB book. What does `size_of::<String>()` print on the sandbox?"
options:
  - text: "24: a pointer, a length and a capacity, 8 bytes each"
    correct: true
  - text: About 3 000 000, the size of the text
    why: The text is in a heap buffer. `size_of` measures the type, which is the same three fields for every `String`.
  - text: "8: a `String` is a pointer"
    why: A `Box<T>` is one pointer. A `String` also keeps its length and capacity beside the pointer.
explain: "Every `String` and every `Vec` is 24 bytes on a 64-bit machine. The data they hold is on the heap."
```

```quiz
id: where-it-lives
question: "`let v = vec![1, 2, 3];` inside `main`. Where are the three numbers?"
options:
  - text: On the heap, in the buffer `v`'s pointer leads to
    correct: true
  - text: On the stack, in `main`'s frame, with `v`
    why: "`v` itself, its pointer, length and capacity, is in `main`'s frame. The elements are in a heap allocation."
  - text: In the program file, like a string literal
    why: A literal's bytes are fixed when the program is compiled. A `Vec`'s elements are put on the heap when it runs, since it can grow.
explain: "An array, `[1, 2, 3]`, would hold its elements where the array is. A `Vec` holds a pointer to them."
```

```quiz
id: tuple-padding
question: "Why is `size_of::<(i32, u8)>()` 8 and not 5?"
options:
  - text: "The `i32` must start at an address divisible by 4, so the size is padded to a multiple of 4"
    correct: true
  - text: Tuples store a length beside their fields
    why: A tuple's number of fields is part of its type; nothing is stored for it.
  - text: "Every field takes 4 bytes"
    why: "A `u8` field takes 1 byte. The 3 bytes after it are padding, so the next tuple in an array starts at a multiple of 4."
explain: "A type's size is the distance between elements of an array of it, alignment padding included."
```

```quiz
id: capacity-growth
question: "A `String` made with `String::new()` has 100 characters pushed into it, one at a time. How many times does it allocate or reallocate, in the sandbox?"
options:
  - text: "Five: at capacities 8, 16, 32, 64 and 128"
    correct: true
  - text: A hundred, one for each push
    why: The capacity doubles each time it runs out, so most pushes fit in room already there.
  - text: None, since 100 characters fit on the stack
    why: "A `String`'s text is always on the heap. `String::new()` allocates nothing until the first push."
explain: "`String::with_capacity(100)` would allocate once, before the loop. Doubling is today's behaviour, not a documented promise."
```

```quiz
id: pointer-moves
question: "A `String`'s buffer is full, and something else was allocated right after it. What does pushing one more character do?"
options:
  - text: It allocates a bigger buffer somewhere else, copies the bytes, frees the old one, and the pointer changes
    correct: true
  - text: It writes the character after the buffer, over the other allocation
    why: "A `String` never writes past its capacity. It grows first."
  - text: It panics, since the buffer cannot grow
    why: Running out of capacity is normal; the `String` reallocates. Only running out of memory altogether stops the program.
explain: "That is why something still pointing into the old buffer would be pointing at freed memory: the borrowing lessons show how Rust refuses to compile that."
```

```quiz
id: overflow-fix
question: "`let grid = [0u8; 16 * 1024 * 1024];` in `main` aborts with \"has overflowed its stack\". Which change fixes it?"
options:
  - text: "`let grid = vec![0u8; 16 * 1024 * 1024];`, so the 16 MiB are on the heap"
    correct: true
  - text: "Building with `cargo run --release`"
    why: The array is still a 16 MiB local in an optimised build, and the main thread's stack is still 8 MiB.
  - text: "Declaring it `let mut grid`"
    why: "`mut` changes whether the variable can change, not where it lives."
explain: "Only the `Vec`'s pointer, length and capacity stay on the stack."
```

```command
id: stack-limit
question: Show the stack size limit, in KiB, for programs started from this shell.
accept: [ulimit -s]
pattern: '^ulimit -s$'
placeholder: ulimit …
```

## Practice

Each task's **Prepare the sandbox for this task** button makes two packages in `~/lab/own`, if they are not there: `grid` and `banner`.

```task
id: grid-on-the-heap
title: A grid too big for the stack
goal: |
  `~/lab/own/grid` adds up a grid of 16 MiB cells, and aborts with a stack overflow before it prints anything. Keep the grid's size, `16 * 1024 * 1024` cells, and make the program print `16777216`.
hints:
  - "The array is a local variable, so all 16 MiB of it are in `main`'s stack frame."
  - "`vec![value; count]` makes the same cells on the heap, and a `for` loop goes through a `Vec` the way it goes through an array."
folder: /home/learner/lab/own/grid
setup: |
  @include shared/heap.sh
checks:
  - name: cargo run prints 16777216
    run: sy-run /home/learner/lab/own/grid
    expect: "16777216"
    timeout: 60
  - name: The grid is still 16 * 1024 * 1024 cells
    run: grep -c -F '16 * 1024 * 1024' /home/learner/lab/own/grid/src/main.rs
    match: '^[1-9]'
solution: |
  cd /home/learner/lab/own/grid
  sed -i 's/let grid = \[1u8; 16 \* 1024 \* 1024\];/let grid = vec![1u8; 16 * 1024 * 1024];/' src/main.rs
  cargo run
```

```task
id: one-allocation
title: One allocation
goal: |
  `~/lab/own/banner` builds a line of 1000 `#` characters one at a time and reports how often the `String` grew. Make it allocate its buffer once, at the start, so that it prints `len 1000, capacity 1000, grew 0 times`.
hints:
  - "Run it first: the capacity doubles from 8 to 1024, and each doubling is a new allocation."
  - "`String::with_capacity(n)` makes an empty `String` with room for `n` bytes."
folder: /home/learner/lab/own/banner
setup: |
  @include shared/heap.sh
checks:
  - name: cargo run prints len 1000, capacity 1000, grew 0 times
    run: sy-run /home/learner/lab/own/banner
    expect: len 1000, capacity 1000, grew 0 times
solution: |
  cd /home/learner/lab/own/banner
  sed -i 's/String::new()/String::with_capacity(1000)/' src/main.rs
  cargo run
```
