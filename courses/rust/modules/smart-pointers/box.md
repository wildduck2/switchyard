---
id: box
title: "Box<T>"
summary: "A `Box<T>` owns one value on the heap and is a single pointer on the stack. This lesson measures boxes, moves a megabyte by moving 8 bytes, and finds the one case where `Box::new` still puts its value on the stack first. It moves values out of a box, which no other pointer allows, then builds the Book's cons list, reads E0072, \"recursive type has infinite size\", and fixes it with a box. It ends with a stack made of boxes, the `take` that makes its `pop` compile, and the three boxes Clippy says you don't need."
minutes: 40
objectives:
  - "Predict the size of a `Box<T>` for a sized `T` and for a slice, a `str` or a trait object"
  - "Explain why moving a box is cheap whatever it holds, and build a large value on the heap without first building it on the stack"
  - "Move a value out of a box with `*`, and explain why the same `*` on a reference is E0507"
  - "Read E0072 and fix a recursive enum or struct with `Box`, and explain how the compiler sizes the result"
  - "Walk and change a boxed list with a `match`, a loop and `Option::take`"
  - "Recognize the boxes Clippy calls unnecessary: `Vec<Box<T>>`, `Box<Vec<T>>` and a boxed parameter"
sources:
  - title: The Rust Programming Language, Smart Pointers
    url: https://doc.rust-lang.org/book/ch15-00-smart-pointers.html
  - title: The Rust Programming Language, Using Box<T> to Point to Data on the Heap
    url: https://doc.rust-lang.org/book/ch15-01-box.html
  - title: The standard library, module std::boxed
    url: https://doc.rust-lang.org/std/boxed/index.html
  - title: The Rust Reference, Dynamically sized types
    url: https://doc.rust-lang.org/reference/dynamically-sized-types.html
  - title: The Rust Reference, Special types and traits
    url: https://doc.rust-lang.org/reference/special-types-and-traits.html
  - title: Rust error codes, E0072
    url: https://doc.rust-lang.org/error_codes/E0072.html
  - title: The standard library, Vec::into_boxed_slice
    url: https://doc.rust-lang.org/std/vec/struct.Vec.html#method.into_boxed_slice
  - title: Clippy lints
    url: https://rust-lang.github.io/rust-clippy/stable/index.html
resources:
  - title: The standard library, Box
    url: https://doc.rust-lang.org/std/boxed/struct.Box.html
    kind: reference
    note: "Every method on `Box`, including `Box::leak`, which gives up the allocation for a `&'static mut` that lives as long as the program."
  - title: Rust by Example, Box, stack and heap
    url: https://doc.rust-lang.org/rust-by-example/std/box.html
    kind: guide
    note: "Points and rectangles on the stack and in boxes, with `size_of_val` printing each, a box in a box included."
  - title: Learning Rust With Entirely Too Many Linked Lists
    url: https://rust-unofficial.github.io/too-many-lists/
    kind: guide
    note: "A book of linked lists. Its first list is the boxed stack in this lesson, built up one method at a time; later lists need `Rc`, `RefCell` and `unsafe`."
---

## What a box is for

[[ownership]] put a value on the heap with `Box::new` and followed the pointer back with `*`. This module is about types like `Box`, which the Book calls **smart pointers**: "data structures that act like a pointer but also have additional metadata and capabilities". A reference only borrows; "in many cases smart pointers own the data they point to." `String` and `Vec` are smart pointers too. The next two lessons take apart the two traits that make one: `Deref`, which lets it be used like a reference, and `Drop`, which cleans up when it goes away.

A box is the plainest of them. It owns one value on the heap and does nothing else, and the Book lists the three times you reach for one:

- "When you have a type whose size can't be known at compile time, and you want to use a value of that type in a context that requires an exact size"
- "When you have a large amount of data, and you want to transfer ownership but ensure that the data won't be copied when you do so"
- "When you want to own a value, and you care only that it's a type that implements a particular trait rather than being of a specific type"

The third is a trait object, `Box<dyn Error>` from [[error-handling]], which [[trait-objects-and-advanced-traits]] covers. This lesson works through the first two, starting with what a box costs.

## The size of a box

`size_of::<T>()` gives the bytes a value of type `T` takes, as in [[ownership]]:

```console runnable
$ cargo new boxes
    Creating binary (application) `boxes` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::fmt::Debug;
use std::mem::size_of;

fn main() {
    println!("{:<16}{:>5}", "i32", size_of::<i32>());
    println!("{:<16}{:>5}", "Box<i32>", size_of::<Box<i32>>());
    println!("{:<16}{:>5}", "[u8; 4096]", size_of::<[u8; 4096]>());
    println!(
        "{:<16}{:>5}",
        "Box<[u8; 4096]>",
        size_of::<Box<[u8; 4096]>>()
    );
    println!("{:<16}{:>5}", "String", size_of::<String>());
    println!("{:<16}{:>5}", "Box<String>", size_of::<Box<String>>());
    println!("{:<16}{:>5}", "Box<[u8]>", size_of::<Box<[u8]>>());
    println!("{:<16}{:>5}", "Box<str>", size_of::<Box<str>>());
    println!("{:<16}{:>5}", "Box<dyn Debug>", size_of::<Box<dyn Debug>>());
}
$ cargo run -q
i32                 4
Box<i32>            8
[u8; 4096]       4096
Box<[u8; 4096]>     8
String             24
Box<String>         8
Box<[u8]>          16
Box<str>           16
Box<dyn Debug>     16
```

- `Box<i32>`, `Box<[u8; 4096]>` and `Box<String>` are each 8 bytes: one address on this 64-bit machine, whatever it points to. A 4096-byte array in a box costs the stack 8 bytes.
- `Box<[u8]>`, `Box<str>` and `Box<dyn Debug>` are 16. `[u8]`, `str` and `dyn Debug` are **dynamically sized types**, whose size is only known when the program runs. The Reference: "Pointer types to DSTs are sized but have twice the size of pointers to sized types, since they also store metadata". For a slice, "Pointers to slices store the number of elements; pointers to str store the length in bytes", and "Pointers to trait objects store a pointer to a vtable", a table of the value's own versions of the trait's methods, which [[trait-objects-and-advanced-traits]] looks into.
- `&str` and `&[i32]` are 16 bytes for the same reason, as [[ownership]] measured. A box is laid out like a reference; the difference is that it owns what it points to.
- `use std::fmt::Debug` is only there for the `dyn Debug` line, and rustfmt split the longest `println!` over four lines.

A boxed slice is what a `Vec` turns into when it's done growing:

```console runnable
$ cat src/main.rs
use std::mem::size_of_val;

fn main() {
    let mut v = Vec::with_capacity(10);
    v.extend([1, 2, 3]);
    println!("vec: len {}, capacity {}", v.len(), v.capacity());

    let numbers: Box<[i32]> = v.into_boxed_slice();
    println!("boxed slice: {numbers:?}, len {}", numbers.len());
    println!(
        "the box: {} bytes, the slice: {} bytes",
        size_of_val(&numbers),
        size_of_val(&*numbers)
    );

    let name: Box<str> = Box::from("ferris");
    println!("boxed str: {name}, the box: {} bytes", size_of_val(&name));

    let back: Vec<i32> = numbers.into_vec();
    println!(
        "back to a vec: len {}, capacity {}",
        back.len(),
        back.capacity()
    );
}
$ cargo run -q
vec: len 3, capacity 10
boxed slice: [1, 2, 3], len 3
the box: 16 bytes, the slice: 12 bytes
boxed str: ferris, the box: 16 bytes
back to a vec: len 3, capacity 3
```

- `Vec::with_capacity(10)` then `extend` gives 3 elements with room for 10.
- `into_boxed_slice` consumes the vector and returns a `Box<[i32]>`. The std docs: "Before doing the conversion, this method discards excess capacity like shrink_to_fit." The box holds exactly 3.
- `size_of_val(&numbers)` measures the box: 16 bytes, the address and the length. `size_of_val(&*numbers)` measures what it points to: three `i32`s, 12 bytes.
- `Box::from("ferris")` copies the text into a new heap allocation and gives a `Box<str>`, 16 bytes, which prints like the text.
- `into_vec` turns the box back into a `Vec` without copying the elements. Its capacity is 3, the excess dropped on the way in.

A `Box<[T]>` is a list that can't grow: 16 bytes instead of a `Vec`'s 24, and no spare capacity. A `Box<str>` is the same for text; [[ownership]] met `String::into_boxed_str`. You'll see them in types that build a list once and keep it.

## Moving a box

The Book's second case: "transferring ownership of a large amount of data can take a long time because the data is copied around on the stack. To improve performance in this situation, we can store the large amount of data on the heap in a box. Then, only the small amount of pointer data is copied around on the stack, while the data it references stays in one place on the heap." A megabyte in a box, moved into a function and back:

```console runnable
$ cat src/main.rs
use std::mem::size_of_val;

fn inspect(data: Box<[u8; 1_000_000]>) -> Box<[u8; 1_000_000]> {
    println!("inspect: box at {:p}, data at {:p}", &data, data);
    data
}

fn main() {
    let data = Box::new([0u8; 1_000_000]);
    println!(
        "the box: {} bytes, the data: {} bytes",
        size_of_val(&data),
        size_of_val(&*data)
    );
    println!("main:    box at {:p}, data at {:p}", &data, data);
    let data = inspect(data);
    println!("main:    box at {:p}, data at {:p}", &data, data);
}
$ cargo run -q
the box: 8 bytes, the data: 1000000 bytes
main:    box at 0xffffebac5688, data at 0xaaaaee708d50
inspect: box at 0xffffebac5590, data at 0xaaaaee708d50
main:    box at 0xffffebbb9970, data at 0xaaaaee708d50
```

- The box is 8 bytes and the data 1 000 000.
- `{:p}` with `&data` prints where the box is, and with `data` the address it holds, as in [[ownership]]. Your addresses will differ.
- Moving `data` into `inspect` copied the 8-byte box into `inspect`'s frame: the box's address changed. The data's didn't. The megabyte never moved.
- Returning it moved the box once more, to a new `data` in `main`, and the data stayed where it was.

### When `Box::new` copies anyway

`Box::new(x)` is a function, and its argument is a value: `x` exists before the box does. For 16 MiB, that matters:

```console runnable
$ cat src/main.rs
fn main() {
    let data = Box::new([0u8; 16 << 20]);
    println!("{} bytes on the heap", data.len());
}
$ cargo run -q

thread 'main' (141093) has overflowed its stack
fatal runtime error: stack overflow, aborting
Aborted
```

- `16 << 20` is 16 × 2²⁰, 16 MiB, twice the 8 MiB stack `main` gets.
- It compiles, then overflows the stack and aborts, as the 16 MiB array did in [[ownership]], and the shell reports the abort: `Aborted`. In this unoptimised build, the array is made on the stack first and copied into the heap after.

The same program, optimised:

```console runnable
$ cargo run -q --release
16777216 bytes on the heap
```

The optimiser wrote the zeros straight into the heap. Nothing in the language promises it will, and your debug builds won't. To build a large value on the heap in place, start with a `Vec`, which allocates first and fills after:

```console runnable
$ cat src/main.rs
fn main() {
    let data: Box<[u8]> = vec![0u8; 16 << 20].into_boxed_slice();
    println!("{} bytes on the heap", data.len());
}
$ cargo run -q
16777216 bytes on the heap
```

`vec![0u8; 16 << 20]` asks the heap for 16 MiB and zeroes it there, and `into_boxed_slice` hands the same allocation over: length and capacity are equal, so there is nothing to discard. The type is `Box<[u8]>` rather than `Box<[u8; 16 << 20]>`, and `len` says the size.

## Moving out of a box

`*` on a box gives the value it holds, and for a box, you can move that value out:

```console runnable
$ cat src/main.rs
fn main() {
    let b = Box::new(String::from("hello"));
    let s = *b;
    println!("{s}");
}
$ cargo run -q
hello
```

`let s = *b;` moves the `String` out of the box into `s`. The heap allocation the box had is still freed, when `b` goes out of scope at the end of `main`; the `String` inside it now belongs to `s`. After the move, the box holds nothing:

```console runnable
$ cat src/main.rs
fn main() {
    let b = Box::new(String::from("hello"));
    let s = *b;
    println!("{s}");
    println!("{b}");
}
$ cargo build
   Compiling boxes v0.1.0 (/home/learner/lab/boxes)
error[E0382]: borrow of moved value: `b`
 --> src/main.rs:5:16
  |
3 |     let s = *b;
  |             -- value moved here
4 |     println!("{s}");
5 |     println!("{b}");
  |                ^ value borrowed here after move
  |
  = note: move occurs because `*b` has type `String`, which does not implement the `Copy` trait

For more information about this error, try `rustc --explain E0382`.
error: could not compile `boxes` (bin "boxes") due to 1 previous error
```

- [E0382](https://doc.rust-lang.org/error_codes/E0382.html), "borrow of moved value: `b`", the error from [[ownership]]. The note says what moved: "`*b` has type `String`", the value in the box, not the box.
- `println!("{b}")` would read the `String`, which is gone.

The compiler tracks the box as empty, not as gone. Put a value back with `*b = …` and it's usable again:

```console runnable
$ cat src/main.rs
fn main() {
    let mut b = Box::new(String::from("hello"));
    let s = *b;
    *b = String::from("again");
    println!("{s} {b}");
}
$ cargo run -q
hello again
```

`let mut b` makes the assignment possible, and the new `String` goes into the same allocation. A reference can't do any of this:

```console runnable
$ cat src/main.rs
fn main() {
    let owner = String::from("hello");
    let r = &owner;
    let s = *r;
    println!("{s}");
}
$ cargo build
   Compiling boxes v0.1.0 (/home/learner/lab/boxes)
error[E0507]: cannot move out of `*r` which is behind a shared reference
 --> src/main.rs:4:13
  |
4 |     let s = *r;
  |             ^^ move occurs because `*r` has type `String`, which does not implement the `Copy` trait
  |
help: consider removing the dereference here
  |
4 -     let s = *r;
4 +     let s = r;
  |
help: consider cloning the value if the performance cost is acceptable
  |
4 -     let s = *r;
4 +     let s = r.clone();
  |

For more information about this error, try `rustc --explain E0507`.
error: could not compile `boxes` (bin "boxes") due to 1 previous error
```

- [E0507](https://doc.rust-lang.org/error_codes/E0507.html), "cannot move out of `*r` which is behind a shared reference". `r` borrows `owner`'s `String`, and `owner` still needs it. Moving it out would leave `owner` holding nothing.
- The help offers the two ways out: use `r` itself, a `&String`, or `r.clone()` for a `String` of your own.

Only `Box` allows it. The Reference lists it among "a few special features that Rust doesn't currently allow for user defined types": "The dereference operator for Box<T> produces a place which can be moved from. This means that the * operator and the destructor of Box<T> are built-in to the language." The smart pointers in the rest of this module, and the ones you write in the next lesson, give `*` a reference to their value and nothing more.

## A recursive type

A **recursive type** has a value of the same type as part of itself. The Book's example is the **cons list**, from Lisp: a pair of a value and the rest of the list, ending in `Nil`. The list 1, 2, 3 is `(1, (2, (3, Nil)))`. The Book adds that "most of the time when you have a list of items in Rust, `Vec<T>` is a better choice"; the cons list is here because it is the smallest recursive type. Listing 15-3, in a package named `cons-list` as in the Book:

```console runnable
$ cargo new cons-list
    Creating binary (application) `cons-list` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
enum List {
    Cons(i32, List),
    Nil,
}

use crate::List::{Cons, Nil};

fn main() {
    let list = Cons(1, Cons(2, Cons(3, Nil)));
}
$ cargo run
   Compiling cons-list v0.1.0 (/home/learner/lab/cons-list)
error[E0072]: recursive type `List` has infinite size
 --> src/main.rs:1:1
  |
1 | enum List {
  | ^^^^^^^^^
2 |     Cons(i32, List),
  |               ---- recursive without indirection
  |
help: insert some indirection (e.g., a `Box`, `Rc`, or `&`) to break the cycle
  |
2 |     Cons(i32, Box<List>),
  |               ++++    +

For more information about this error, try `rustc --explain E0072`.
error: could not compile `cons-list` (bin "cons-list") due to 1 previous error
```

- [E0072](https://doc.rust-lang.org/error_codes/E0072.html), "recursive type `List` has infinite size", underlines the `enum`, and the label points at the cause: the `List` inside `Cons` is "recursive without indirection".
- The help, "insert some indirection (e.g., a `Box`, `Rc`, or `&`) to break the cycle", shows the change: `Box<List>` for `List`, with `+` under the four characters it adds and the one it closes.
- Only E0072 is reported. The unused `list` would be a warning, and compilation stopped before rustc got to it.

To see why "infinite", look at how the compiler sizes an enum. The Book uses `Message`, from [[enums-and-patterns]]:

```console runnable
$ cat src/main.rs
use std::mem::size_of;

#[allow(dead_code)]
enum Message {
    Quit,
    Move { x: i32, y: i32 },
    Write(String),
    ChangeColor(i32, i32, i32),
}

fn main() {
    println!("Move:        {:>2} bytes", size_of::<(i32, i32)>());
    println!("Write:       {:>2} bytes", size_of::<String>());
    println!("ChangeColor: {:>2} bytes", size_of::<(i32, i32, i32)>());
    println!("Message:     {:>2} bytes", size_of::<Message>());
}
$ cargo run -q
Move:         8 bytes
Write:       24 bytes
ChangeColor: 12 bytes
Message:     24 bytes
```

- Each variant's data is measured: `Quit` has none, `Move` two `i32`s, 8 bytes, `Write` a `String`, 24, and `ChangeColor` three `i32`s, 12. The Book: "Because only one variant will be used, the most space a `Message` value will need is the space it would take to store the largest of its variants."
- `Message` is 24 bytes, its largest variant. The tag that says which variant it is costs nothing extra here: it is kept in a value a `String` can never hold, as [[enums-and-patterns]] showed `None` kept as a null `Box`.
- `#[allow(dead_code)]` silences the warning that no variant is ever made; this program only measures.

For `List`, the compiler starts with `Cons`: an `i32` plus a `List`. To size that `List` it looks at `Cons` again, an `i32` plus a `List`, and so on. In the Book's words, "this process continues infinitely".

## Breaking the cycle with a box

The help's fix, Listing 15-5, with `Debug` derived so the list can be printed:

```console runnable
$ cat src/main.rs
use std::mem::size_of;

#[derive(Debug)]
enum List {
    Cons(i32, Box<List>),
    Nil,
}

use crate::List::{Cons, Nil};

fn main() {
    let list = Cons(1, Box::new(Cons(2, Box::new(Cons(3, Box::new(Nil))))));
    println!("{list:?}");
    println!("a List: {} bytes", size_of::<List>());
}
$ cargo run -q
warning: fields `0` and `1` are never read
 --> src/main.rs:5:10
  |
5 |     Cons(i32, Box<List>),
  |     ---- ^^^  ^^^^^^^^^
  |     |
  |     fields in this variant
  |
  = note: `List` has a derived impl for the trait `Debug`, but this is intentionally ignored during dead code analysis
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default
help: consider changing the fields to be of unit type to suppress this warning while preserving the field numbering, or remove the fields
  |
5 -     Cons(i32, Box<List>),
5 +     Cons((), ()),
  |

Cons(1, Cons(2, Cons(3, Nil)))
a List: 16 bytes
```

- `Cons(i32, Box<List>)` holds the rest of the list behind a pointer. A box is 8 bytes whatever it points to, so the size question has an answer: an `i32`, 4 bytes of padding to line the pointer up, and the pointer, 16 bytes.
- `Nil` adds nothing: a `Nil` is stored with a null pointer in the box's place, a value a real box never has.
- `Box::new(Nil)`, `Box::new(Cons(3, …))` and `Box::new(Cons(2, …))` are three heap allocations; the first `Cons` is `list`, on the stack.
- `{list:?}` prints `Cons(1, Cons(2, Cons(3, Nil)))`. A box's `Debug` prints what it points to, so no `Box` shows.
- The warning is the one from [[structs-and-methods]]: a derived `Debug` doesn't count as reading the fields. The next program reads them.

The Book: "Conceptually, we still have a list, created with lists holding other lists, but this implementation is now more like placing the items next to one another rather than inside one another."

```diagram box-list
`list` on the stack, and the three Lists its boxes lead to on the heap.
```

## Walking a list

A list is built and read with the same recursion the type has:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
enum List {
    Cons(i32, Box<List>),
    Nil,
}

use crate::List::{Cons, Nil};

fn from_slice(items: &[i32]) -> List {
    match items {
        [first, rest @ ..] => Cons(*first, Box::new(from_slice(rest))),
        [] => Nil,
    }
}

fn sum(list: &List) -> i32 {
    match list {
        Cons(value, rest) => value + sum(rest),
        Nil => 0,
    }
}

fn len(mut list: &List) -> usize {
    let mut n = 0;
    while let Cons(_, rest) = list {
        n += 1;
        list = rest;
    }
    n
}

fn main() {
    let list = from_slice(&[1, 2, 3, 4]);
    println!("{list:?}");
    println!("sum {}, len {}", sum(&list), len(&list));
}
$ cargo run -q
Cons(1, Cons(2, Cons(3, Cons(4, Nil))))
sum 10, len 4
```

- `from_slice` matches the slice with `[first, rest @ ..]`, from [[enums-and-patterns]]: the first element, and the rest as a slice. It builds the rest of the list first, boxes it, and puts `first` in front. `[]` is the end: `Nil`. `*first` copies the `i32` out of the `&i32` the pattern binds.
- `sum` matches on `&List`, so `value` is a `&i32` and `rest` a `&Box<List>`. `value + sum(rest)` works because `&i32 + i32` is implemented, and `sum(rest)` passes a `&Box<List>` where `&List` is wanted. That is **deref coercion**, the next lesson's topic: the compiler follows the box for you.
- `len` walks with a loop instead. `list` is a `&List` that moves down the list one node at a time, `list = rest` coercing the same way. The loop runs in one stack frame however long the list is; the recursive `sum` adds a frame per node, and a long enough list overflows the stack.

## A struct that contains itself

A struct can be recursive too, and an `Option` doesn't help. E0072's own example:

```console runnable
$ cat src/main.rs
struct ListNode {
    head: u8,
    tail: Option<ListNode>,
}

fn main() {}
$ cargo build
   Compiling cons-list v0.1.0 (/home/learner/lab/cons-list)
error[E0072]: recursive type `ListNode` has infinite size
 --> src/main.rs:1:1
  |
1 | struct ListNode {
  | ^^^^^^^^^^^^^^^
2 |     head: u8,
3 |     tail: Option<ListNode>,
  |                  -------- recursive without indirection
  |
help: insert some indirection (e.g., a `Box`, `Rc`, or `&`) to break the cycle
  |
3 |     tail: Option<Box<ListNode>>,
  |                  ++++        +

For more information about this error, try `rustc --explain E0072`.
error: could not compile `cons-list` (bin "cons-list") due to 1 previous error
```

The error page spells out the size the compiler would need:

```text
size of `ListNode` = 1 byte for `head`
                   + 1 byte for the discriminant of the `Option`
                   + size of `ListNode`
```

The help boxes the inner `ListNode`: `Option<Box<ListNode>>`, 8 bytes, with `None` as the null pointer.

A box isn't the only indirection. A `Vec` keeps its elements on the heap, so a tree whose node has a list of children needs no box:

```console runnable
$ cat src/main.rs
use std::mem::size_of;

#[derive(Debug)]
struct Tree {
    value: i32,
    children: Vec<Tree>,
}

fn total(tree: &Tree) -> i32 {
    tree.value + tree.children.iter().map(total).sum::<i32>()
}

fn main() {
    let leaf = |value| Tree {
        value,
        children: Vec::new(),
    };
    let tree = Tree {
        value: 1,
        children: vec![
            leaf(2),
            Tree {
                value: 3,
                children: vec![leaf(4)],
            },
        ],
    };
    println!(
        "total {}, a Tree: {} bytes",
        total(&tree),
        size_of::<Tree>()
    );
}
$ cargo run -q
total 10, a Tree: 32 bytes
```

- `children: Vec<Tree>` compiles as it is. A `Tree` is an `i32`, padding, and a `Vec`'s pointer, length and capacity: 32 bytes, however many children it has.
- `total` adds a node's value to its children's totals. `map(total)` passes the function itself where a closure could go, as [[closures-and-iterators]] passed `add_one` to `apply`.
- `leaf` is a closure that builds a node with no children.

## A stack of boxes

The cons list is the Book's example; the boxed list you'll meet in practice is a **stack**: each node owns the node below it, and the stack owns the top one. Taking the top node off is where boxes and ownership meet. A first `pop`:

```console runnable
$ cargo new box-stack
    Creating binary (application) `box-stack` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
struct Node {
    value: i32,
    next: Option<Box<Node>>,
}

struct Stack {
    head: Option<Box<Node>>,
}

impl Stack {
    fn pop(&mut self) -> Option<i32> {
        match self.head {
            Some(node) => {
                self.head = node.next;
                Some(node.value)
            }
            None => None,
        }
    }
}

fn main() {
    let mut stack = Stack { head: None };
    println!("{:?}", stack.pop());
}
$ cargo build
   Compiling box-stack v0.1.0 (/home/learner/lab/box-stack)
error[E0507]: cannot move out of `self.head` as enum variant `Some` which is behind a mutable reference
  --> src/main.rs:12:15
   |
12 |         match self.head {
   |               ^^^^^^^^^
13 |             Some(node) => {
   |                  ---- data moved here because `node` has type `Box<Node>`, which does not implement the `Copy` trait
   |
help: consider borrowing the pattern binding
   |
13 |             Some(ref node) => {
   |                  +++

For more information about this error, try `rustc --explain E0507`.
error: could not compile `box-stack` (bin "box-stack") due to 1 previous error
```

- E0507 again: "cannot move out of `self.head` as enum variant `Some` which is behind a mutable reference". `match self.head` with `Some(node)` would move the `Box<Node>` out of the field. `pop` has `&mut self`, a borrow, and the stack would be left with no `head` at all.
- The help suggests `Some(ref node)`, which borrows the box instead. Following it trades one error for two: E0506, for assigning to `self.head` while `node` borrows it, and E0507 again, now for moving `node.next` out of that borrow.

What `pop` needs is to take the head out and leave something valid behind. `Option::take`, from [[enums-and-patterns]], does exactly that: it returns the `Option` and leaves `None` in its place:

```console runnable
$ cat src/main.rs
struct Node {
    value: i32,
    next: Option<Box<Node>>,
}

struct Stack {
    head: Option<Box<Node>>,
}

impl Stack {
    fn new() -> Self {
        Stack { head: None }
    }

    fn push(&mut self, value: i32) {
        let next = self.head.take();
        self.head = Some(Box::new(Node { value, next }));
    }

    fn pop(&mut self) -> Option<i32> {
        let node = self.head.take()?;
        self.head = node.next;
        Some(node.value)
    }

    fn peek(&self) -> Option<&i32> {
        self.head.as_ref().map(|node| &node.value)
    }
}

fn main() {
    let mut stack = Stack::new();
    for value in [1, 2, 3] {
        stack.push(value);
    }
    println!("peek: {:?}", stack.peek());
    while let Some(value) = stack.pop() {
        println!("pop: {value}");
    }
    println!("pop: {:?}", stack.pop());
}
$ cargo run -q
peek: Some(3)
pop: 3
pop: 2
pop: 1
pop: None
```

- `push` takes the old head out of the stack, gives it to the new node as `next`, and makes the boxed new node the head. The old head moves from the field to the node with no copying of the list.
- `pop` takes the head; `?` returns `None` when it's empty, as `?` on an `Option` did in [[error-handling]]. `node` is now a `Box<Node>` that `pop` owns, so `self.head = node.next` moves the field out of the box: a box can be moved out of field by field, like a struct variable. `Some(node.value)` then copies the `i32`, and the box's allocation is freed when `pop` returns.
- `peek` borrows: `as_ref()` turns the `&Option<Box<Node>>` into an `Option<&Box<Node>>`, and `map` reaches the value through the box.
- The stack gives back 3, 2, 1, last in first out, and `None` once empty.

## Boxes you don't need

A box costs an allocation and a jump. Clippy has three lints for boxes that buy nothing:

```console runnable
$ cat src/main.rs
fn total(values: Vec<Box<i32>>) -> i32 {
    values.iter().map(|v| **v).sum()
}

fn names() -> Box<Vec<String>> {
    Box::new(vec![String::from("ada"), String::from("grace")])
}

fn double(n: Box<i32>) -> i32 {
    *n * 2
}

fn main() {
    println!(
        "{} {} {}",
        total(vec![Box::new(1), Box::new(2)]),
        names().len(),
        double(Box::new(4))
    );
}
$ cargo clippy -q
warning: `Vec<T>` is already on the heap, the boxing is unnecessary
 --> src/main.rs:1:18
  |
1 | fn total(values: Vec<Box<i32>>) -> i32 {
  |                  ^^^^^^^^^^^^^ help: try: `Vec<i32>`
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#vec_box
  = note: `#[warn(clippy::vec_box)]` on by default

warning: you seem to be trying to use `Box<Vec<..>>`. Consider using just `Vec<..>`
 --> src/main.rs:5:15
  |
5 | fn names() -> Box<Vec<String>> {
  |               ^^^^^^^^^^^^^^^^
  |
  = help: `Vec<..>` is already on the heap, `Box<Vec<..>>` makes an extra allocation
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#box_collection
  = note: `#[warn(clippy::box_collection)]` on by default

warning: local variable doesn't need to be boxed here
 --> src/main.rs:9:11
  |
9 | fn double(n: Box<i32>) -> i32 {
  |           ^
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#boxed_local
  = note: `#[warn(clippy::boxed_local)]` on by default
```

- `vec_box`: "`Vec<T>` is already on the heap, the boxing is unnecessary." A `Vec<Box<i32>>` makes one allocation per element on top of the vector's. Clippy's docs: "Vec already keeps its contents in a separate area on the heap. So if you Box its contents, you just add another level of indirection."
- `box_collection`: a `Box<Vec<String>>` boxes a 24-byte `Vec` that points to its elements: "`Box<Vec<..>>` makes an extra allocation".
- `boxed_local`: "local variable doesn't need to be boxed here". `double` reads the number and drops the box, so it can take an `i32`. The docs: "It is only necessary to allocate if you wish to move the box into something."
- By default the first two leave `pub` functions alone, since changing a public signature breaks the crates that call it. `vec_box` also allows boxes of large types, 4096 bytes by default.

## Check yourself

```quiz
id: box-sizes
question: "On a 64-bit machine, what does `size_of::<Box<[u8; 4096]>>()` return, and what does `size_of::<Box<[u8]>>()`?"
options:
  - text: "8 and 16"
    correct: true
  - text: "4096 and 16"
    why: "The array is on the heap. The box on the stack is one address."
  - text: "8 and 8"
    why: "`[u8]` is dynamically sized, so a pointer to it also stores the length."
  - text: "4104 and 24"
    why: "Neither counts what's on the heap: `size_of` measures the box."
explain: "A box of a sized type is one address. A box of a slice, a `str` or a trait object adds the length or the vtable pointer."
```

```quiz
id: why-box-moves-cheap
question: "A function takes `Box<[u8; 1_000_000]>` by value. What is copied when you call it?"
options:
  - text: "The 8-byte box; the megabyte stays where it is on the heap"
    correct: true
  - text: "The megabyte, into the function's stack frame"
    why: "That's what passing a `[u8; 1_000_000]` would do. The box keeps the data on the heap and moves only its address."
  - text: "Nothing: a box is passed by reference"
    why: "It's moved like any other value, which copies the box itself, 8 bytes. The caller can't use it afterwards."
explain: "The program printed the box at a new address in each frame and the data at the same address throughout."
```

```quiz
id: box-new-on-the-stack
question: "`let data = Box::new([0u8; 16 << 20]);` overflows the stack in a debug build. Why?"
options:
  - text: "The 16 MiB array is made first, as `Box::new`'s argument, on the stack"
    correct: true
  - text: "A box can't hold more than the stack's 8 MiB"
    why: "`vec![0u8; 16 << 20].into_boxed_slice()` puts the same 16 MiB in a box with no trouble."
  - text: "`16 << 20` overflows"
    why: "It's 16 777 216, which fits in a `usize` easily."
explain: "The release build happened to write the zeros straight into the heap; nothing promises that. A `Vec` allocates first and fills after."
```

```quiz
id: move-out-of-what
question: "Which of these moves the `String` out with `*`, and compiles?"
options:
  - text: "`let b = Box::new(String::from(\"hi\")); let s = *b;`"
    correct: true
  - text: "`let o = String::from(\"hi\"); let r = &o; let s = *r;`"
    why: "E0507: \"cannot move out of `*r` which is behind a shared reference\". `o` still owns the `String`."
  - text: "`let mut o = String::from(\"hi\"); let r = &mut o; let s = *r;`"
    why: "Still E0507: a `&mut` borrows too, and `o` must have a value when the borrow ends."
explain: "\"The dereference operator for Box<T> produces a place which can be moved from.\" Only a box owns what `*` reaches."
```

```quiz
id: e0072-fix
question: "`enum Tree { Leaf(i32), Node(Tree, Tree) }` fails with E0072. Which change compiles?"
options:
  - text: "`Node(Box<Tree>, Box<Tree>)`"
    correct: true
  - text: "`Node(Option<Tree>, Option<Tree>)`"
    why: "An `Option<Tree>` holds the `Tree` inline, so the size is still infinite. E0072's own example is a struct with an `Option`."
  - text: "`#[derive(Clone)]` on `Tree`"
    why: "Deriving a trait doesn't change how a `Tree` is laid out."
explain: "Each recursive use needs an indirection: a `Box`, an `Rc`, a reference, or a collection such as a `Vec<Tree>`."
```

```quiz
id: why-take
question: "In `fn pop(&mut self) -> Option<i32>`, why write `self.head.take()` and not `match self.head { Some(node) => … }`?"
options:
  - text: "`take` moves the box out and leaves `None`, so the stack is never left without a head; the `match` would move out of a borrow, E0507"
    correct: true
  - text: "`take` is faster"
    why: "Both move the same 8-byte `Option<Box<Node>>`. One compiles and one doesn't."
  - text: "`match` can't match an `Option<Box<T>>`"
    why: "It can. The trouble is binding `node` by value out of `&mut self`."
explain: "`take` returns what was in the field and leaves `None` there, so the field always holds a valid value."
```

```command
id: explain-e0072
question: "Print rustc's explanation of E0072, the error for a recursive type with no indirection."
accept: [rustc --explain E0072]
pattern: '^rustc --explain E0072$'
placeholder: rustc …
```
## Practice

```task
id: boxed-expressions
title: Boxed expressions
goal: |
  `~/lab/crates/expr` holds arithmetic as a tree: an `Expr` is a number, the sum or product of two expressions, or an expression negated. It doesn't compile: E0072, "recursive type `Expr` has infinite size". Give it a size, then fill in the rest, so:

  - `num(n)`, `add(a, b)`, `mul(a, b)` and `neg(a)` build expressions, each operation holding its operands in boxes: `add(num(1), num(2))` is `Expr::Add(Box::new(Expr::Num(1)), Box::new(Expr::Num(2)))`
  - `eval` returns the expression's value: `add(num(1), mul(num(2), neg(num(3))))` is -5
  - `numbers` returns how many numbers the expression holds: 3 for that one
  - `Display` writes every operation in brackets, `(1 + (2 * -3))` for that one, and a number as it is, so `num(-3)` shows as `-3`
hints:
  - "E0072's help shows the change for each recursive use: `Add(Box<Expr>, Box<Expr>)`, and the same for `Mul` and `Neg`."
  - "The constructors then fail with E0308, \"expected `Box<Expr>`, found `Expr`\": wrap each operand in `Box::new`."
  - "In `eval`, `match self` gives `&Box<Expr>` operands, and a method call goes through the box: `Expr::Add(a, b) => a.eval() + b.eval()`."
  - "One arm can cover two variants with the same fields: `Expr::Add(a, b) | Expr::Mul(a, b) => a.numbers() + b.numbers()`. In `Display`, `write!(f, \"({a} + {b})\")` prints each operand with its own `Display`."
folder: /home/learner/lab/crates/expr
setup: |
  @include shared/box.sh
checks:
  - name: expr passes the tests
    run: |
      sy-test /home/learner/lab/crates/expr <<'RS'
      use expr::{Expr, add, mul, neg, num};

      #[test]
      fn numbers_are_their_own_value() {
          assert_eq!(num(7).eval(), 7);
          assert_eq!(num(-2).eval(), -2);
      }

      #[test]
      fn operations_apply_to_their_operands() {
          assert_eq!(add(num(2), num(3)).eval(), 5);
          assert_eq!(mul(num(2), num(3)).eval(), 6);
          assert_eq!(neg(num(4)).eval(), -4);
          assert_eq!(neg(neg(num(9))).eval(), 9);
          assert_eq!(add(num(1), mul(num(2), neg(num(3)))).eval(), -5);
      }

      #[test]
      fn the_operands_are_boxed() {
          assert_eq!(add(num(1), num(2)), Expr::Add(Box::new(Expr::Num(1)), Box::new(Expr::Num(2))));
          assert_eq!(mul(num(1), num(2)), Expr::Mul(Box::new(Expr::Num(1)), Box::new(Expr::Num(2))));
          assert_eq!(neg(num(1)), Expr::Neg(Box::new(Expr::Num(1))));
      }

      #[test]
      fn counts_the_numbers() {
          assert_eq!(num(5).numbers(), 1);
          assert_eq!(neg(num(5)).numbers(), 1);
          assert_eq!(add(num(1), mul(num(2), neg(num(3)))).numbers(), 3);
      }

      #[test]
      fn brackets_every_operation() {
          assert_eq!(num(-3).to_string(), "-3");
          assert_eq!(neg(num(3)).to_string(), "-3");
          assert_eq!(add(num(1), mul(num(2), neg(num(3)))).to_string(), "(1 + (2 * -3))");
          assert_eq!(mul(add(num(1), num(2)), num(3)).to_string(), "((1 + 2) * 3)");
      }

      #[test]
      fn a_long_sum() {
          let mut e = num(0);
          for i in 1..=1000 {
              e = add(e, num(i));
          }
          assert_eq!(e.eval(), 500500);
          assert_eq!(e.numbers(), 1001);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/expr
    expect: ok
solution: |
  cd /home/learner/lab/crates/expr
  cat > src/lib.rs <<'RS'
  //! Arithmetic on whole numbers as a tree: numbers at the leaves, operations above them.

  use std::fmt;

  /// An expression: a number, the sum or product of two expressions, or an expression negated.
  #[derive(Debug, Clone, PartialEq)]
  pub enum Expr {
      Num(i64),
      Add(Box<Expr>, Box<Expr>),
      Mul(Box<Expr>, Box<Expr>),
      Neg(Box<Expr>),
  }

  /// The number `n`.
  pub fn num(n: i64) -> Expr {
      Expr::Num(n)
  }

  /// `a + b`.
  pub fn add(a: Expr, b: Expr) -> Expr {
      Expr::Add(Box::new(a), Box::new(b))
  }

  /// `a * b`.
  pub fn mul(a: Expr, b: Expr) -> Expr {
      Expr::Mul(Box::new(a), Box::new(b))
  }

  /// `-a`.
  pub fn neg(a: Expr) -> Expr {
      Expr::Neg(Box::new(a))
  }

  impl Expr {
      /// The expression's value.
      pub fn eval(&self) -> i64 {
          match self {
              Expr::Num(n) => *n,
              Expr::Add(a, b) => a.eval() + b.eval(),
              Expr::Mul(a, b) => a.eval() * b.eval(),
              Expr::Neg(a) => -a.eval(),
          }
      }

      /// How many numbers the expression holds.
      pub fn numbers(&self) -> usize {
          match self {
              Expr::Num(_) => 1,
              Expr::Add(a, b) | Expr::Mul(a, b) => a.numbers() + b.numbers(),
              Expr::Neg(a) => a.numbers(),
          }
      }
  }

  /// Every operation in brackets: `add(num(1), mul(num(2), neg(num(3))))` is `(1 + (2 * -3))`.
  impl fmt::Display for Expr {
      fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
          match self {
              Expr::Num(n) => write!(f, "{n}"),
              Expr::Add(a, b) => write!(f, "({a} + {b})"),
              Expr::Mul(a, b) => write!(f, "({a} * {b})"),
              Expr::Neg(a) => write!(f, "-{a}"),
          }
      }
  }
  RS
  cargo build
```

```task
id: boxed-stack
title: A stack of boxes
goal: |
  `~/lab/crates/stack` has a generic `Stack<T>` built like the lesson's: each `Node<T>` owns the node below it in an `Option<Box<Node<T>>>`, and the stack owns the top one and counts its values. `new`, `len` and `is_empty` are written. Write the rest, so:

  - `push(value)` puts `value` on top, and `pop()` takes the top value off and returns it, or `None` when the stack is empty; `len` stays right through both
  - `peek()` returns a reference to the top value and `peek_mut()` a mutable one, both leaving it on the stack, or `None` when it's empty
  - `reverse()` turns the stack upside down by relinking its nodes, so the value at the bottom comes off first. It makes no new nodes, and `T` doesn't have to be `Clone`
hints:
  - "`push` and `pop` are the lesson's, with `T` for `i32`, plus a line each for `len`. `node.value` moves out of the box in `pop`, which works for any `T`."
  - "`peek_mut` is `peek` with `as_mut()` and `&mut node.value`."
  - "For `reverse`, take the whole list out with `self.top.take()` and move its nodes back onto `self.top` one at a time: `while let Some(mut node) = rest { rest = node.below.take(); node.below = self.top.take(); self.top = Some(node); }`."
folder: /home/learner/lab/crates/stack
setup: |
  @include shared/box.sh
checks:
  - name: stack passes the tests
    run: |
      sy-test /home/learner/lab/crates/stack <<'RS'
      use stack::Stack;

      #[test]
      fn last_in_first_out() {
          let mut s = Stack::new();
          assert!(s.is_empty());
          s.push(1);
          s.push(2);
          s.push(3);
          assert_eq!(s.len(), 3);
          assert_eq!(s.pop(), Some(3));
          assert_eq!(s.pop(), Some(2));
          s.push(4);
          assert_eq!(s.len(), 2);
          assert_eq!(s.pop(), Some(4));
          assert_eq!(s.pop(), Some(1));
          assert_eq!(s.pop(), None);
          assert_eq!(s.len(), 0);
          assert!(s.is_empty());
      }

      #[test]
      fn peek_leaves_the_value() {
          let mut s = Stack::new();
          assert_eq!(s.peek(), None);
          s.push(String::from("ada"));
          s.push(String::from("grace"));
          assert_eq!(s.peek().map(String::as_str), Some("grace"));
          assert_eq!(s.len(), 2);
          assert_eq!(s.pop().as_deref(), Some("grace"));
          assert_eq!(s.peek().map(String::as_str), Some("ada"));
      }

      #[test]
      fn peek_mut_changes_the_top() {
          let mut s = Stack::new();
          assert_eq!(s.peek_mut(), None);
          s.push(1);
          s.push(2);
          if let Some(top) = s.peek_mut() {
              *top *= 10;
          }
          assert_eq!(s.pop(), Some(20));
          assert_eq!(s.pop(), Some(1));
      }

      #[test]
      fn reverse_turns_it_over() {
          let mut s = Stack::new();
          for v in 1..=4 {
              s.push(v);
          }
          s.reverse();
          assert_eq!(s.len(), 4);
          let mut out = Vec::new();
          while let Some(v) = s.pop() {
              out.push(v);
          }
          assert_eq!(out, [1, 2, 3, 4]);

          let mut empty: Stack<i32> = Stack::new();
          empty.reverse();
          assert_eq!(empty.pop(), None);
      }

      #[test]
      fn values_need_not_be_clone() {
          struct Ticket(u32);
          let mut s = Stack::new();
          s.push(Ticket(1));
          s.push(Ticket(2));
          s.reverse();
          assert_eq!(s.pop().map(|t| t.0), Some(1));
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/stack
    expect: ok
solution: |
  cd /home/learner/lab/crates/stack
  cat > src/lib.rs <<'RS'
  //! A stack as a linked list: each node owns the one below it.

  /// One value on the stack, and the rest of the stack below it.
  struct Node<T> {
      value: T,
      below: Option<Box<Node<T>>>,
  }

  /// A last-in, first-out stack.
  pub struct Stack<T> {
      top: Option<Box<Node<T>>>,
      len: usize,
  }

  impl<T> Default for Stack<T> {
      fn default() -> Self {
          Self::new()
      }
  }

  impl<T> Stack<T> {
      /// An empty stack.
      pub fn new() -> Self {
          Stack { top: None, len: 0 }
      }

      /// How many values the stack holds.
      pub fn len(&self) -> usize {
          self.len
      }

      /// Whether the stack is empty.
      pub fn is_empty(&self) -> bool {
          self.len == 0
      }

      /// Puts `value` on top.
      pub fn push(&mut self, value: T) {
          let below = self.top.take();
          self.top = Some(Box::new(Node { value, below }));
          self.len += 1;
      }

      /// Takes the top value off, or returns `None` if the stack is empty.
      pub fn pop(&mut self) -> Option<T> {
          let node = self.top.take()?;
          self.top = node.below;
          self.len -= 1;
          Some(node.value)
      }

      /// The top value, left where it is.
      pub fn peek(&self) -> Option<&T> {
          self.top.as_ref().map(|node| &node.value)
      }

      /// The top value, to change in place.
      pub fn peek_mut(&mut self) -> Option<&mut T> {
          self.top.as_mut().map(|node| &mut node.value)
      }

      /// Turns the stack upside down, moving its nodes rather than making new ones.
      pub fn reverse(&mut self) {
          let mut rest = self.top.take();
          while let Some(mut node) = rest {
              rest = node.below.take();
              node.below = self.top.take();
              self.top = Some(node);
          }
      }
  }
  RS
  cargo build
```

```task
id: search-tree
title: A search tree
goal: |
  `~/lab/crates/tree` keeps a set of `i32`s as a **binary search tree**: each `Node` has a value, a `left` subtree of smaller values and a `right` subtree of larger ones, each an `Option<Box<Node>>`. The types and `new` are written. Write the methods, so:

  - `insert(value)` adds `value` where it belongs and returns `true`, or returns `false` and changes nothing if it's in the tree already
  - `contains(value)` returns whether `value` is in the tree, following one path down from the root
  - `values()` returns every value, smallest first
  - `height()` returns the number of nodes on the longest path down from the root: 0 for an empty tree, 1 for one value, and 4 after inserting 1, 2, 3 and 4 in that order, each to the right of the last
hints:
  - "`contains` can walk with a loop, as the lesson's `len` did: `let mut next = &self.root; while let Some(node) = next { … next = &node.left; … }`."
  - "`insert` walks the same way with a `&mut Option<Box<Node>>`, then fills the `None` it stopped at: `*slot = Some(Box::new(Node { value, left: None, right: None }))`. Starting from `let mut slot = &mut self.root;`, `while let Some(node) = slot` borrows the node, and `slot = &mut node.left;` moves on."
  - "`values` and `height` are easiest recursive, with a function inside the method that takes a `&Option<Box<Node>>`: for `values`, the left subtree, then the node, then the right."
folder: /home/learner/lab/crates/tree
setup: |
  @include shared/box.sh
checks:
  - name: tree passes the tests
    run: |
      sy-test /home/learner/lab/crates/tree <<'RS'
      use tree::Tree;

      fn tree_of(values: &[i32]) -> Tree {
          let mut t = Tree::new();
          for &v in values {
              t.insert(v);
          }
          t
      }

      #[test]
      fn insert_reports_new_values() {
          let mut t = Tree::new();
          assert!(t.insert(5));
          assert!(t.insert(3));
          assert!(t.insert(8));
          assert!(!t.insert(3));
          assert!(!t.insert(5));
          assert!(t.insert(4));
          assert_eq!(t.values(), [3, 4, 5, 8]);
      }

      #[test]
      fn contains_finds_what_was_inserted() {
          let t = tree_of(&[5, 3, 8, 1, 4, 9]);
          for v in [5, 3, 8, 1, 4, 9] {
              assert!(t.contains(v), "{v} is in the tree");
          }
          for v in [0, 2, 6, 7, 10, -5] {
              assert!(!t.contains(v), "{v} is not in the tree");
          }
          assert!(!Tree::new().contains(0));
      }

      #[test]
      fn values_come_out_sorted() {
          assert_eq!(tree_of(&[5, 3, 8, 1, 4, 9, 3]).values(), [1, 3, 4, 5, 8, 9]);
          assert_eq!(tree_of(&[-2, 7, -9]).values(), [-9, -2, 7]);
          assert!(Tree::new().values().is_empty());
      }

      #[test]
      fn height_counts_the_longest_path() {
          assert_eq!(Tree::new().height(), 0);
          assert_eq!(tree_of(&[5]).height(), 1);
          assert_eq!(tree_of(&[5, 3, 8]).height(), 2);
          assert_eq!(tree_of(&[5, 3, 8, 1, 4, 9]).height(), 3);
          assert_eq!(tree_of(&[5, 3, 1]).height(), 3);
          assert_eq!(tree_of(&[1, 2, 3, 4]).height(), 4);
          assert_eq!(tree_of(&[2, 1, 3, 2, 1]).height(), 2);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/tree
    expect: ok
solution: |
  cd /home/learner/lab/crates/tree
  cat > src/lib.rs <<'RS'
  //! A set of numbers kept as a binary search tree.

  /// A number, with the smaller numbers below it on the left and the larger ones on the right.
  #[derive(Debug)]
  struct Node {
      value: i32,
      left: Option<Box<Node>>,
      right: Option<Box<Node>>,
  }

  /// A set of `i32`s, kept as a binary search tree.
  #[derive(Debug, Default)]
  pub struct Tree {
      root: Option<Box<Node>>,
  }

  impl Tree {
      /// An empty tree.
      pub fn new() -> Self {
          Self::default()
      }

      /// Adds `value`, or returns `false` if it is there already.
      pub fn insert(&mut self, value: i32) -> bool {
          let mut slot = &mut self.root;
          while let Some(node) = slot {
              if value == node.value {
                  return false;
              }
              slot = if value < node.value {
                  &mut node.left
              } else {
                  &mut node.right
              };
          }
          *slot = Some(Box::new(Node {
              value,
              left: None,
              right: None,
          }));
          true
      }

      /// Whether `value` is in the tree.
      pub fn contains(&self, value: i32) -> bool {
          let mut next = &self.root;
          while let Some(node) = next {
              if value == node.value {
                  return true;
              }
              next = if value < node.value {
                  &node.left
              } else {
                  &node.right
              };
          }
          false
      }

      /// The values, smallest first.
      pub fn values(&self) -> Vec<i32> {
          fn walk(node: &Option<Box<Node>>, out: &mut Vec<i32>) {
              if let Some(node) = node {
                  walk(&node.left, out);
                  out.push(node.value);
                  walk(&node.right, out);
              }
          }
          let mut out = Vec::new();
          walk(&self.root, &mut out);
          out
      }

      /// The number of nodes on the longest path down from the root: 0 for an empty tree.
      pub fn height(&self) -> usize {
          fn height(node: &Option<Box<Node>>) -> usize {
              match node {
                  Some(node) => 1 + height(&node.left).max(height(&node.right)),
                  None => 0,
              }
          }
          height(&self.root)
      }
  }
  RS
  cargo build
```
