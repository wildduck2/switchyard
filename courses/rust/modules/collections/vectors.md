---
id: vectors
title: Vectors
summary: "A `Vec<T>` holds any number of values of one type, next to each other on the heap, and grows as you push. Make one with `Vec::new` or `vec!`, change it with `push`, `pop`, `insert` and `remove`, and read it with an index, which panics past the end, or with `get`, which returns an `Option`. Then the borrow error the Book singles out: a reference into a vector stops a push, because a push can move every element to new memory. Loop over a vector by reference, by mutable reference and by value, keep several types in one vector through an enum, and watch a vector drop its elements."
minutes: 35
objectives:
  - Create vectors with `Vec::new`, `vec![…]` and `vec![value; n]`, and give an empty one its element type
  - Grow and shrink a vector with `push`, `pop`, `insert` and `remove`, which need it to be `mut`
  - Read elements with `&v[i]`, which panics past the end, and with `get`, `first` and `last`, which return an `Option`
  - Explain E0502 for a push while a reference into the vector is alive, from the vector's capacity
  - Loop with `&v`, `&mut v` and `v`, and know which one moves the vector
  - Keep values of several types in one vector through an enum, and know that a vector drops its elements
sources:
  - title: The Rust Programming Language, 8.1 Storing Lists of Values with Vectors
    url: https://doc.rust-lang.org/book/ch08-01-vectors.html
  - title: The standard library, Vec
    url: https://doc.rust-lang.org/std/vec/struct.Vec.html
  - title: The standard library, std::mem::take
    url: https://doc.rust-lang.org/std/mem/fn.take.html
resources:
  - title: The standard library, std::collections
    url: https://doc.rust-lang.org/std/collections/index.html
    kind: reference
    note: "The overview of std's collections: when to use each one, and a table of what their operations cost. This module works through it."
  - title: Rust by Example, Vectors
    url: https://doc.rust-lang.org/rust-by-example/std/vec.html
    kind: guide
    note: "One short program that collects, pushes, indexes, pops and loops over a vector, with comments."
---

## A list of values of one type

The Book: "Vectors allow you to store more than one value in a single data structure that puts all the values next to each other in memory. Vectors can only store values of the same type." The type is `Vec<T>`, where `T` is the element type: a `Vec<i32>` holds `i32`s, a `Vec<String>` holds `String`s. In `~/lab/collections`, a new binary package:

```console runnable
$ cargo new collections
    Creating binary (application) `collections` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn main() {
    let empty: Vec<i32> = Vec::new();
    let primes = vec![2, 3, 5, 7];
    let zeros = vec![0; 4];
    println!("{empty:?} {primes:?} {zeros:?}");
    println!("{} {} {}", empty.len(), primes.len(), zeros.is_empty());
}
$ cargo run -q
[] [2, 3, 5, 7] [0, 0, 0, 0]
0 4 false
```

- `Vec::new()` makes an empty vector. Nothing on that line says what it will hold, so the annotation `Vec<i32>` says it. The std docs: "The vector will not allocate until elements are pushed onto it", so an empty vector uses no heap memory.
- `vec![2, 3, 5, 7]` is the `vec!` macro: a new vector holding those four values, in that order. They are integers with no suffix, so Rust infers `Vec<i32>`, `i32` being the default integer type.
- `vec![0; 4]` is the macro's other form, with a semicolon: four copies of `0`, written like the array `[3; 5]` from the compound types lesson.
- `{empty:?}` prints with `Debug`, in the same brackets as an array: `[]`, `[2, 3, 5, 7]` and `[0, 0, 0, 0]`.
- `len()` is the number of elements, 0 and 4. `is_empty()` is `true` when the length is 0, so `false` for `zeros`.

## Where the element type comes from

Leave out both the annotation and the values:

```console runnable
$ cat src/main.rs
fn main() {
    let v = Vec::new();
    println!("{}", v.len());
}
$ cargo build -q
error[E0282]: type annotations needed for `Vec<_>`
 --> src/main.rs:2:9
  |
2 |     let v = Vec::new();
  |         ^   ---------- type must be known at this point
  |
help: consider giving `v` an explicit type, where the type for type parameter `T` is specified
  |
2 |     let v: Vec<T> = Vec::new();
  |          ++++++++

For more information about this error, try `rustc --explain E0282`.
error: could not compile `collections` (bin "collections") due to 1 previous error
```

- [E0282](https://doc.rust-lang.org/error_codes/E0282.html): `type annotations needed for Vec<_>`. `Vec<_>` is a vector of something not yet known. `v.len()` works for any element type, so it tells the compiler nothing, and the label `type must be known at this point` points at `Vec::new()`.
- The help writes the annotation, with `T` standing for the type you mean: `let v: Vec<i32> = Vec::new();`.
- The Book: "Because we aren't inserting any values into this vector, Rust doesn't know what kind of elements we intend to store." An annotation is one way to say it. Pushing a value is another, as the next program shows.

## Growing and shrinking

```console runnable
$ cat src/main.rs
fn main() {
    let mut v = Vec::new();
    v.push(5);
    v.push(6);
    v.push(7);
    println!("{v:?}");
    let last = v.pop();
    println!("{last:?} {v:?}");
    v.insert(0, 4);
    let removed = v.remove(1);
    println!("{removed} {v:?}");
    let mut empty: Vec<i32> = Vec::new();
    println!("{:?}", empty.pop());
}
$ cargo run -q
[5, 6, 7]
Some(7) [5, 6]
5 [4, 6]
None
```

- `let mut v = Vec::new();` has no annotation and builds anyway: the first `v.push(5)` tells Rust the element type, `i32`. The compiler reads the whole function before it settles a type.
- `push` adds an element at the end. Three pushes make `[5, 6, 7]`.
- `pop` takes the last element off and returns it. The std docs: "Removes the last element from a vector and returns it, or None if it is empty." So `Some(7)`, and `v` is left with `[5, 6]`. On the empty vector at the end, `pop` returns `None` instead of failing.
- `insert(0, 4)` puts `4` at index 0 and shifts the rest right, making `[4, 5, 6]`. `remove(1)` takes out the element at index 1, the `5`, returns it, and shifts the rest left: `[4, 6]`. Unlike `pop`, both panic on a bad index: `insert` "if index > len", `remove` "if index is out of bounds".
- `insert` and `remove` move every element after the index, so they cost more the longer the vector is. `push` and `pop` work at the end and move nothing else.

Each of these changes the vector, so the variable must be `mut`:

```console runnable
$ cat src/main.rs
fn main() {
    let v = vec![1, 2];
    v.push(3);
    println!("{v:?}");
}
$ cargo build -q
error[E0596]: cannot borrow `v` as mutable, as it is not declared as mutable
 --> src/main.rs:3:5
  |
3 |     v.push(3);
  |     ^ cannot borrow as mutable
  |
help: consider changing this to be mutable
  |
2 |     let mut v = vec![1, 2];
  |         +++

For more information about this error, try `rustc --explain E0596`.
error: could not compile `collections` (bin "collections") due to 1 previous error
```

- [E0596](https://doc.rust-lang.org/error_codes/E0596.html): `cannot borrow v as mutable, as it is not declared as mutable`. `push` takes `&mut self`, a mutable borrow of the vector, the same as a `&mut self` method on a struct. The help adds the `mut`.

## Reading elements

There are two ways to read an element: index the vector, or call `get`.

```console runnable
$ cat src/main.rs
fn main() {
    let v = vec![10, 20, 30, 40, 50];
    let third: &i32 = &v[2];
    println!("the third is {third}");
    let third: Option<&i32> = v.get(2);
    match third {
        Some(third) => println!("the third is {third}"),
        None => println!("there is no third"),
    }
    println!("{:?} {:?} {:?}", v.get(100), v.first(), v.last());
}
$ cargo run -q
the third is 30
the third is 30
None Some(10) Some(50)
```

- `&v[2]` is a reference to the element at index 2. Indexes start at 0, so it is the third element, `30`. Without the `&`, `v[2]` would copy the value out, which works for an `i32` because it is `Copy`; the `&` borrows it instead.
- `v.get(2)` returns an `Option<&i32>`: `Some` with a reference to the element, or `None` when there is no index 2. The `match` handles both.
- `v.get(100)` is `None`. `first()` and `last()` are the first and last elements as `Option`s, `Some(10)` and `Some(50)`, and both are `None` for an empty vector.

The two differ past the end:

```console runnable
$ cat src/main.rs
fn main() {
    let v = vec![10, 20, 30, 40, 50];
    let index = v.len() * 20;
    println!("{:?}", v.get(index));
    let does_not_exist = &v[index];
    println!("{does_not_exist}");
}
$ cargo run -q
None

thread 'main' (6412) panicked at src/main.rs:5:28:
index out of bounds: the len is 5 but the index is 100
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `v.len() * 20` is 100, an index computed while the program runs, so the compiler can't check it.
- `v.get(index)` printed `None` and the program went on. `&v[index]` panicked with `index out of bounds: the len is 5 but the index is 100`, at `src/main.rs:5:28`, the line and column of `v[index]`. The `(6412)` after `'main'` is the thread's ID, and it changes from run to run. The last `println!` never ran.
- The Book on indexing: it "is best used when you want your program to crash if there's an attempt to access an element past the end of the vector". And on `get`: "You would use this method if accessing an element beyond the range of the vector may happen occasionally under normal circumstances." Its example is an index a person typed: with `None`, the program can say how many items there are and ask again, which "would be more user-friendly than crashing the program due to a typo!"

## Taking a value out

Index a vector of `String`s without the `&`:

```console runnable
$ cat src/main.rs
fn main() {
    let names = vec![String::from("ana"), String::from("bo")];
    let first = names[0];
    println!("{first} {names:?}");
}
$ cargo build -q
error[E0507]: cannot move out of index of `Vec<String>`
 --> src/main.rs:3:17
  |
3 |     let first = names[0];
  |                 ^^^^^^^^ move occurs because value has type `String`, which does not implement the `Copy` trait
  |
help: consider borrowing here
  |
3 |     let first = &names[0];
  |                 +
help: consider cloning the value if the performance cost is acceptable
  |
3 |     let first = names[0].clone();
  |                         ++++++++

For more information about this error, try `rustc --explain E0507`.
error: could not compile `collections` (bin "collections") due to 1 previous error
```

- [E0507](https://doc.rust-lang.org/error_codes/E0507.html): `cannot move out of index of Vec<String>`. `names[0]` is the `String` itself, and `let first =` would move it out, leaving a hole in the vector. `String` is not `Copy`, so Rust refuses: indexing can borrow an element, but not move it out.
- The two helps are the two usual fixes: borrow it with `&names[0]`, or make a second `String` with `names[0].clone()`, "if the performance cost is acceptable".

Both fixes, and a third that takes the value and leaves another in its place:

```console runnable
$ cat src/main.rs
fn main() {
    let mut names = vec![String::from("ana"), String::from("bo")];
    let first: &String = &names[0];
    let copied: String = names[1].clone();
    println!("{first} {copied}");
    let taken: String = std::mem::take(&mut names[0]);
    println!("{taken:?} {names:?}");
}
$ cargo run -q
ana bo
"ana" ["", "bo"]
```

- `first` is a `&String` pointing into the vector. `copied` is a clone of `bo`, a separate `String` that the vector knows nothing about.
- `std::mem::take(&mut names[0])` takes the `String` out of index 0 and puts the type's default value in its place. The std docs: "Replaces dest with the default value of T, returning the previous dest value." A `String`'s default is the empty string, so `taken` is `"ana"` and the vector is `["", "bo"]`, still two elements long. It needs `&mut names[0]`, so `names` is `mut`.
- `pop` and `remove`, from above, also hand you owned elements: they take them out of the vector.

## Pushing while you hold a reference

The error the Book singles out in this chapter:

```console runnable
$ cat src/main.rs
fn main() {
    let mut v = vec![1, 2, 3, 4, 5];
    let first = &v[0];
    v.push(6);
    println!("the first is {first}");
}
$ cargo build -q
error[E0502]: cannot borrow `v` as mutable because it is also borrowed as immutable
 --> src/main.rs:4:5
  |
3 |     let first = &v[0];
  |                  - immutable borrow occurs here
4 |     v.push(6);
  |     ^^^^^^^^^ mutable borrow occurs here
5 |     println!("the first is {first}");
  |                             ----- immutable borrow later used here

For more information about this error, try `rustc --explain E0502`.
error: could not compile `collections` (bin "collections") due to 1 previous error
```

- [E0502](https://doc.rust-lang.org/error_codes/E0502.html), from the borrowing lessons: `first` is a shared borrow of `v`, used until the `println!` on line 5, and `v.push(6)` needs a mutable borrow in between.
- It looks harmless: the push changes the end of the vector, and `first` points at the start. The vector's capacity explains it:

```console runnable
$ cat src/main.rs
fn main() {
    let mut v = vec![1, 2, 3, 4, 5];
    println!("len {} capacity {}", v.len(), v.capacity());
    v.push(6);
    println!("len {} capacity {}", v.len(), v.capacity());
}
$ cargo run -q
len 5 capacity 5
len 6 capacity 10
```

- `capacity()` is how many elements the vector has room for before it needs more memory. The std docs: "This is not to be confused with the length of a vector, which specifies the number of actual elements within the vector."
- `vec![1, 2, 3, 4, 5]` made room for exactly 5, so the sixth element didn't fit, and the push asked for a block with room for 10. Unless the memory right after the old block is free, the bigger block is somewhere else: the five elements are copied there and the old block is freed.
- The Book: "adding a new element onto the end of the vector might require allocating new memory and copying the old elements to the new space, if there isn't enough room to put all the elements next to each other where the vector is currently stored. In that case, the reference to the first element would be pointing to deallocated memory. The borrowing rules prevent programs from ending up in that situation."
- The compiler doesn't know which push will need more room, so it refuses any push while a reference into the vector is in use. The fixes are the usual ones for E0502: finish with the reference before the push, or clone the value out. The next lesson watches the capacity grow.

## Looping over a vector

```console runnable
$ cat src/main.rs
fn main() {
    let mut v = vec![100, 32, 57];
    for i in &v {
        println!("{i}");
    }
    for i in &mut v {
        *i += 50;
    }
    println!("{v:?}");
    for (index, value) in v.iter().enumerate() {
        println!("{index}: {value}");
    }
}
$ cargo run -q
100
32
57
[150, 82, 107]
0: 150
1: 82
2: 107
```

- `for i in &v` loops over shared references: `i` is a `&i32` to each element in turn, and `println!` prints the value it points at.
- `for i in &mut v` loops over mutable references, `&mut i32`. `*i += 50` follows the reference to the element and adds 50 to it; `i += 50` without the `*` would try to add to the reference itself, and fail to compile. The vector is now `[150, 82, 107]`.
- `v.iter()` is the `&v` loop written as a method, and `.enumerate()` pairs each element with its index, as in the slices lesson's `first_word`.

A `for` over the vector itself, with no `&`:

```console runnable
$ cat src/main.rs
fn main() {
    let words = vec![String::from("one"), String::from("two")];
    for word in words {
        println!("{word}");
    }
    println!("{}", words.len());
}
$ cargo build -q
error[E0382]: borrow of moved value: `words`
   --> src/main.rs:6:20
    |
  2 |     let words = vec![String::from("one"), String::from("two")];
    |         ----- move occurs because `words` has type `Vec<String>`, which does not implement the `Copy` trait
  3 |     for word in words {
    |                 ----- `words` moved due to this implicit call to `.into_iter()`
...
  6 |     println!("{}", words.len());
    |                    ^^^^^ value borrowed here after move
    |
note: the `for` loop is desugared into a call to `std::iter::IntoIterator::into_iter`, which takes ownership of the receiver `self`, which moves `words`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/iter/traits/collect.rs:312:18
    |
312 |     fn into_iter(self) -> Self::IntoIter;
    |                  ^^^^
help: consider iterating over a slice of the `Vec<String>`'s content to avoid moving into the `for` loop
    |
  3 |     for word in &words {
    |                 +

For more information about this error, try `rustc --explain E0382`.
error: could not compile `collections` (bin "collections") due to 1 previous error
```

- [E0382](https://doc.rust-lang.org/error_codes/E0382.html): `borrow of moved value: words`. The label says why: `words moved due to this implicit call to .into_iter()`.
- The note: a `for` loop calls `IntoIterator::into_iter` on whatever follows `in`, and for a `Vec` that takes `self`, the vector itself. The loop owns the vector, hands out each `String` by value, and drops the vector at the end, so `words` is gone after the loop. The note's path points into the standard library's source, the `core` folder from the preludes lesson.
- The help: loop over `&words` to borrow instead. Loop over `words` itself when you are done with the vector and want its elements, for instance to move them into another collection.

So `&v` gives `&T`, `&mut v` gives `&mut T`, and `v` gives `T` and uses the vector up.

A loop over `&v` borrows the vector for the whole loop, so the body can't change it:

```console runnable
$ cat src/main.rs
fn main() {
    let mut v = vec![1, 2, 3];
    for i in &v {
        if *i == 2 {
            v.push(4);
        }
    }
}
$ cargo build -q
error[E0502]: cannot borrow `v` as mutable because it is also borrowed as immutable
 --> src/main.rs:5:13
  |
3 |       for i in &v {
  |       -        --
  |       |        |
  |       |        immutable borrow occurs here
  |  _____|        immutable borrow later used here
  | |
4 | |         if *i == 2 {
5 | |             v.push(4);
  | |             ^^^^^^^^^ mutable borrow occurs here
6 | |         }
7 | |     }
  | |_____- this for loop borrows `v` immutably, preventing mutation within its body
  |
  = help: consider using an index-based loop instead, or collecting modifications into a separate collection

For more information about this error, try `rustc --explain E0502`.
error: could not compile `collections` (bin "collections") due to 1 previous error
```

- E0502 again, with a label just for loops: `this for loop borrows v immutably, preventing mutation within its body`. The loop holds `&v` from the first pass to the last, and the push needs `&mut v` in the middle.
- The help names two ways out: loop over indexes, `for i in 0..v.len()`, which borrows only for each `v[i]`, or collect what to add in a second vector and add it after the loop. The Book: "The reference to the vector that the for loop holds prevents simultaneous modification of the whole vector."

## Several types in one vector

A vector holds one type. For a row of a spreadsheet that mixes integers, decimals and text, the Book's answer is an enum with a variant for each kind:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
enum SpreadsheetCell {
    Int(i32),
    Float(f64),
    Text(String),
}

fn main() {
    let row = vec![
        SpreadsheetCell::Int(3),
        SpreadsheetCell::Text(String::from("blue")),
        SpreadsheetCell::Float(10.12),
    ];
    for cell in &row {
        match cell {
            SpreadsheetCell::Int(n) => println!("int {n}"),
            SpreadsheetCell::Float(x) => println!("float {x}"),
            SpreadsheetCell::Text(s) => println!("text {s}"),
        }
    }
    println!("{row:?}");
}
$ cargo run -q
int 3
text blue
float 10.12
[Int(3), Text("blue"), Float(10.12)]
```

- `SpreadsheetCell` has three variants, each holding a different type, and all three are the one type `SpreadsheetCell`. So `row` is a `Vec<SpreadsheetCell>`.
- `for cell in &row` gives a `&SpreadsheetCell`, and the `match` has one arm per variant, each binding the value inside: `n` is a `&i32`, `x` a `&f64`, `s` a `&String`, references because the loop borrows.
- `#[derive(Debug)]` prints each variant with its name: `[Int(3), Text("blue"), Float(10.12)]`.

Without the enum:

```console runnable
$ cat src/main.rs
fn main() {
    let row = vec![3, "blue", 10.12];
    println!("{}", row.len());
}
$ cargo build -q
error[E0308]: mismatched types
 --> src/main.rs:2:23
  |
2 |     let row = vec![3, "blue", 10.12];
  |                       ^^^^^^ expected integer, found `&str`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `collections` (bin "collections") due to 1 previous error
```

- [E0308](https://doc.rust-lang.org/error_codes/E0308.html): `expected integer, found &str`. The first element made this a vector of integers, and `"blue"` is a `&str`.
- The Book: "Rust needs to know what types will be in the vector at compile time so that it knows exactly how much memory on the heap will be needed to store each element." With the enum, every element has the enum's size, and the `match` must handle every variant, so the compiler checks that each kind of cell is handled.
- When you don't know the set of types ahead of time, an enum can't list them. The Book points to trait objects for that, which come later in the course.

## Dropping a vector

The `Noisy` type from the ownership rules lesson prints when it is dropped. This one holds a `&'static str`, a string literal, instead of a `char`:

```console runnable
$ cat src/main.rs
struct Noisy(&'static str);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

fn main() {
    {
        let v = vec![Noisy("a"), Noisy("b"), Noisy("c")];
        println!("{} items, end of scope", v.len());
    }
    println!("after the scope");
}
$ cargo run -q
3 items, end of scope
drop a
drop b
drop c
after the scope
```

- The vector of three `Noisy`s is made in an inner block.
- At the block's `}`, `v` goes out of scope. Dropping the vector drops each element, in order, `a`, `b`, `c`, and then frees the vector's memory. The Book: "When the vector gets dropped, all of its contents are also dropped".
- Only then does `after the scope` print. The borrow checker makes sure no reference into the vector outlives it, so nothing can point at the dropped elements.

## Check yourself

```quiz
id: element-type
question: "Which line compiles on its own, as the only line in `main`?"
options:
  - text: "`let v: Vec<String> = Vec::new();`"
    correct: true
  - text: "`let v = Vec::new();`"
    why: "E0282: nothing says what the vector will hold."
  - text: "`let v = vec![1, \"two\"];`"
    why: "E0308: every element of a vector has the same type."
explain: "An empty vector needs its element type from an annotation or from a later `push`; `vec![…]` with values infers it."
```

```quiz
id: get-or-index
question: "With `let v = vec![1, 2, 3];`, what do `v.get(3)` and `&v[3]` do?"
options:
  - text: "`v.get(3)` is `None`; `&v[3]` panics with index out of bounds"
    correct: true
  - text: "Both are `None`"
    why: "Indexing has no `Option` to return, so past the end it panics."
  - text: "Both give `3`"
    why: "Indexes start at 0: the `3` is at index 2, and index 3 is past the end."
explain: "Use `get` when a missing index is normal and the program should carry on; index when a bad index is a bug."
```

```quiz
id: push-while-borrowed
question: "Why does `let first = &v[0]; v.push(6); println!(\"{first}\");` fail to compile?"
options:
  - text: "The push may move every element to a new block of memory, leaving `first` pointing at freed memory"
    correct: true
  - text: "`v` is not declared `mut`"
    why: "That would be E0596. This is E0502: a mutable borrow while `first`, a shared borrow, is still used."
  - text: "References into a vector can only be taken from its last element"
    why: "Any element can be borrowed; the borrow just has to end before the vector changes."
explain: "Use `first` before the push, or clone the element out: either way, no reference is alive when the vector grows."
```

```quiz
id: loop-by-value
question: "`names` is a `Vec<String>`. After `for s in names { … }`, what can you do with `names`?"
options:
  - text: "Nothing: the loop called `into_iter`, which moved the vector"
    correct: true
  - text: "Read it: the loop only looked at the elements"
    why: "That is `for s in &names`. Without the `&`, the loop takes the vector itself."
  - text: "Push to it: the loop took the elements and left it empty"
    why: "The vector itself moved into the loop and was dropped at the end, so `names` can't be used at all."
explain: "Loop over `&names` to read, over `&mut names` to change the elements, and over `names` to take them."
```

```quiz
id: add-one
question: "Which loop adds 1 to every element of `let mut v = vec![1, 2, 3];`?"
options:
  - text: "`for x in &mut v { *x += 1; }`"
    correct: true
  - text: "`for x in &v { *x += 1; }`"
    why: "`&v` gives shared references, which can't change the element."
  - text: "`for x in &mut v { x += 1; }`"
    why: "`x` is a `&mut i32`. `*x` is the element; `x` alone is the reference."
explain: "A mutable reference changes the element through `*`."
```

```quiz
id: move-out
question: "`let names = vec![String::from(\"ana\")]; let s = names[0];` fails with E0507. Which change compiles?"
options:
  - text: "`let s = &names[0];`"
    correct: true
  - text: "`let mut s = names[0];`"
    why: "`mut` on `s` doesn't change that `names[0]` would move the `String` out of the vector."
  - text: "`let s: String = names[0];`"
    why: "Naming the type doesn't help: indexing can't move a `String` out."
explain: "Borrow the element, clone it, or take it out with `pop`, `remove` or `std::mem::take`, which need `names` to be `mut`."
```

```quiz
id: enum-row
question: "Why can a `Vec<SpreadsheetCell>` hold an `i32`, an `f64` and a `String`?"
options:
  - text: "Each value is inside a variant of one enum, so every element has the type `SpreadsheetCell`"
    correct: true
  - text: "A `Vec` can mix types as long as each one implements `Debug`"
    why: "A `Vec<T>` has one element type; mixing types directly is E0308."
  - text: "The `match` converts each value to the vector's type"
    why: "The `match` reads the elements; the enum is what makes them one type."
explain: "When the set of types isn't known ahead of time, the Book points to trait objects instead."
```

```command
id: explain-e0507
question: Print rustc's full explanation of E0507, moving a value out of something that is only borrowed.
accept: [rustc --explain E0507]
pattern: '^rustc --explain E0507$'
placeholder: rustc …
```

## Practice

```task
id: safe-lookup
title: Look up without panicking
goal: |
  `~/lab/crates/grades` prints two scores and then panics: `index out of bounds: the len is 3 but the index is 7`. Index 7 is in `wanted`, but there is no score at 7. Read each score with `get` instead of indexing, and print `no score at 7` for an index that has no score. Keep `wanted` as it is.
hints:
  - "`scores.get(i)` returns `Some` with a reference to the score, or `None`."
  - "`match scores.get(i) { Some(score) => …, None => … }`, with a `println!` in each arm."
  - "The `None` arm prints `no score at {i}`."
folder: /home/learner/lab/crates/grades
setup: |
  @include shared/vectors.sh
checks:
  - name: cargo run prints the scores and the missing index
    run: sy-run /home/learner/lab/crates/grades
    expect: |
      score 0: 72
      score 2: 95
      no score at 7
  - name: scores is not indexed
    run: grep -c 'scores\[' /home/learner/lab/crates/grades/src/main.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/grades
    expect: ok
solution: |
  cd /home/learner/lab/crates/grades
  cat > src/main.rs <<'RS'
  fn main() {
      let mut scores = vec![72, 88];
      scores.push(95);
      let wanted = [0, 2, 7];
      for i in wanted {
          match scores.get(i) {
              Some(score) => println!("score {i}: {score}"),
              None => println!("no score at {i}"),
          }
      }
  }
  RS
  cargo build
```

```task
id: push-after-reading
title: Read before you push
goal: |
  `~/lab/crates/queue` fails with E0502: `next` borrows the first name, `push` adds a third name, and `next` is printed after the push. Reorder the lines so the reference is used before the push, without cloning anything. The program must print `next up: ana`, then `3 waiting`.
hints:
  - "The error's three labels show the borrow, the push, and the later use of `next`."
  - "A borrow lasts until its last use, so the push must come after `println!(\"next up: {next}\");`."
  - "Move `queue.push(String::from(\"cy\"));` down one line."
folder: /home/learner/lab/crates/queue
setup: |
  @include shared/vectors.sh
checks:
  - name: cargo run prints the next name and the count
    run: sy-run /home/learner/lab/crates/queue
    expect: |
      next up: ana
      3 waiting
  - name: nothing is cloned
    run: grep -c -E '\.(clone|to_owned|to_string)\(' /home/learner/lab/crates/queue/src/main.rs
    expect: "0"
  - name: the third name is still pushed
    run: grep -c 'queue.push(' /home/learner/lab/crates/queue/src/main.rs
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/queue
    expect: ok
solution: |
  cd /home/learner/lab/crates/queue
  cat > src/main.rs <<'RS'
  fn main() {
      let mut queue = vec![String::from("ana"), String::from("bo")];
      let next = &queue[0];
      println!("next up: {next}");
      queue.push(String::from("cy"));
      println!("{} waiting", queue.len());
  }
  RS
  cargo build
```

```task
id: mixed-row
title: Add up a mixed row
goal: |
  `~/lab/crates/sheet` is a library with a spreadsheet `Cell` enum, like the lesson's `SpreadsheetCell`, and two functions left as `todo!()`. Write them: `total` adds up the row's `Int` and `Float` cells as an `f64`, and `texts` returns the row's `Text` cells as `&str`s, in order. Keep the three variants as they are.
hints:
  - "`for cell in row` gives a `&Cell`; `match cell` with one arm per variant."
  - "`*n as f64` turns an `Int`'s `&i64` into an `f64`. A `Float`'s `x` is a `&f64`, and `sum += x` accepts it."
  - "In `texts`: `if let Cell::Text(s) = cell { found.push(s.as_str()); }`"
folder: /home/learner/lab/crates/sheet
setup: |
  @include shared/vectors.sh
checks:
  - name: total and texts pass the tests
    run: |
      sy-test /home/learner/lab/crates/sheet <<'RS'
      use sheet::{Cell, texts, total};

      #[test]
      fn sums_the_numbers() {
          let row = vec![
              Cell::Int(3),
              Cell::Text(String::from("blue")),
              Cell::Float(0.5),
              Cell::Int(-1),
          ];
          assert_eq!(total(&row), 2.5);
          assert_eq!(total(&[]), 0.0);
      }

      #[test]
      fn collects_the_texts() {
          let row = vec![
              Cell::Text(String::from("a")),
              Cell::Int(1),
              Cell::Text(String::from("b")),
          ];
          assert_eq!(texts(&row), vec!["a", "b"]);
          assert!(texts(&[Cell::Float(1.0)]).is_empty());
      }
      RS
    expect: ok
  - name: Cell keeps its three variants
    run: grep -c -E '^\s+(Int\(i64\)|Float\(f64\)|Text\(String\)),$' /home/learner/lab/crates/sheet/src/lib.rs
    expect: "3"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/sheet
    expect: ok
solution: |
  cd /home/learner/lab/crates/sheet
  cat > src/lib.rs <<'RS'
  /// One cell of a spreadsheet row.
  #[derive(Debug)]
  pub enum Cell {
      Int(i64),
      Float(f64),
      Text(String),
  }

  /// The sum of the row's numbers, ints and floats; text cells add nothing.
  pub fn total(row: &[Cell]) -> f64 {
      let mut sum = 0.0;
      for cell in row {
          match cell {
              Cell::Int(n) => sum += *n as f64,
              Cell::Float(x) => sum += x,
              Cell::Text(_) => {}
          }
      }
      sum
  }

  /// The row's text cells, in order.
  pub fn texts(row: &[Cell]) -> Vec<&str> {
      let mut found = Vec::new();
      for cell in row {
          if let Cell::Text(s) = cell {
              found.push(s.as_str());
          }
      }
      found
  }
  RS
  cargo build
```
