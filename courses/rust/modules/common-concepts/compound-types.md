---
id: compound-types
title: Compound types
summary: "A tuple groups a fixed number of values of any types; an array, a fixed number of values of one type. Build both, take them apart with patterns and with indexes, and meet the unit type, `()`. Then index past the end of an array, once with a number rustc can see and once with one typed in while the program runs, and read the two very different results."
minutes: 35
objectives:
  - Build tuples, read their fields by index, and destructure them with `let` patterns, `_` and `..`
  - Say what the unit type `()` is and where it comes from
  - Build arrays with a list or `[value; length]`, write their types, index them, and destructure them
  - Tell the compile-time error for a constant index out of bounds from the runtime panic for one computed while the program runs, and avoid both with `get`
sources:
  - title: The Rust Programming Language, Data Types (Compound Types)
    url: https://doc.rust-lang.org/book/ch03-02-data-types.html#compound-types
  - title: The Rust Reference, Tuple types
    url: https://doc.rust-lang.org/reference/types/tuple.html
  - title: The Rust Reference, Array types
    url: https://doc.rust-lang.org/reference/types/array.html
  - title: The Rust Reference, Array and array index expressions
    url: https://doc.rust-lang.org/reference/expressions/array-expr.html
resources:
  - title: Primitive type array
    url: https://doc.rust-lang.org/std/primitive.array.html
    kind: reference
    note: Every method on an array, and the methods it gets from slices, `get` and `len` among them.
  - title: Primitive type tuple
    url: https://doc.rust-lang.org/std/primitive.tuple.html
    kind: reference
    note: What tuples implement, such as comparison and `Debug`, and up to how many fields.
  - title: Primitive type unit
    url: https://doc.rust-lang.org/std/primitive.unit.html
    kind: reference
    note: The type `()`, with the Reference's and std's view of it.
---

## Two ways to group values

"_Compound types_ can group multiple values into one type. Rust has two primitive compound types: tuples and arrays." A **tuple** holds a fixed number of values, each of its own type; an **array** holds a fixed number of values that all have the same type. This lesson's packages are under `~/lab/compound`.

## Tuples

"A _tuple_ is a general way of grouping together a number of values with a variety of types into one compound type. Tuples have a fixed length: Once declared, they cannot grow or shrink in size." The Book's tuple, and the two ways to get its values out:

```console runnable
$ cd /home/learner/lab/compound
$ cargo new tuples
    Creating binary (application) `tuples` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd tuples
$ cat src/main.rs
fn main() {
    let tup: (i32, f64, u8) = (500, 6.4, 1);

    let (x, y, z) = tup;
    println!("The value of y is: {y}");
    println!("x and z: {x} {z}");

    let five_hundred = tup.0;
    let six_point_four = tup.1;
    let one = tup.2;
    println!("by index: {five_hundred} {six_point_four} {one}");

    println!("the whole tuple: {tup:?}");
}
$ cargo run
   Compiling tuples v0.1.0 (/home/learner/lab/compound/tuples)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.27s
     Running `target/debug/tuples`
The value of y is: 6.4
x and z: 500 1
by index: 500 6.4 1
the whole tuple: (500, 6.4, 1)
```

- `(500, 6.4, 1)` is a tuple: values in parentheses, separated by commas. Its type is written the same way, with types: `(i32, f64, u8)`. The annotation is optional, as for any `let`.
- `let (x, y, z) = tup;` is a pattern with three names, matched against the tuple's three values. "This is called _destructuring_ because it breaks the single tuple into three parts."
- `tup.0`, `tup.1`, `tup.2` read one field by its index, counting from 0. The index is a number written in the code, never a variable: each field may have its own type, and the compiler must know which one an expression reads.
- `{:?}` prints the whole tuple with **Debug** formatting, the format for programmers rather than users. `{}`, the **Display** format, is not defined for tuples, because there is no one right way to show one to a user.

A field that does not exist is a compile error, and the note lists the ones that do:

```console runnable
$ cat src/main.rs
fn main() {
    let tup: (i32, f64, u8) = (500, 6.4, 1);
    println!("{}", tup.3);
}
$ cargo build
   Compiling tuples v0.1.0 (/home/learner/lab/compound/tuples)
error[E0609]: no field `3` on type `(i32, f64, u8)`
 --> src/main.rs:3:24
  |
3 |     println!("{}", tup.3);
  |                        ^ unknown field
  |
  = note: available fields are: `0`, `1`, `2`

For more information about this error, try `rustc --explain E0609`.
error: could not compile `tuples` (bin "tuples") due to 1 previous error
```

A pattern must have as many parts as the tuple:

```console runnable
$ cat src/main.rs
fn main() {
    let tup: (i32, f64, u8) = (500, 6.4, 1);
    let (x, y) = tup;
    println!("{x} {y}");
}
$ cargo build
   Compiling tuples v0.1.0 (/home/learner/lab/compound/tuples)
error[E0308]: mismatched types
 --> src/main.rs:3:9
  |
3 |     let (x, y) = tup;
  |         ^^^^^^   --- this expression has type `(i32, f64, u8)`
  |         |
  |         expected a tuple with 3 elements, found one with 2 elements
  |
  = note: expected tuple `(i32, f64, u8)`
             found tuple `(_, _)`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `tuples` (bin "tuples") due to 1 previous error
```

[E0308](https://doc.rust-lang.org/error_codes/E0308.html), mismatched types: a tuple's length is part of its type, so a two-part pattern cannot match a three-part tuple. The note writes the pattern's type as `(_, _)`: two of anything, but two. When you need fewer names, say so in the pattern:

```console runnable
$ cat src/main.rs
fn main() {
    let tup = (500, 6.4, 1);
    let (a, _, c) = tup;
    let (first, ..) = tup;
    println!("{a} {c} {first}");

    let nested = ((1, 2), 3);
    println!("{}", nested.0.1);

    let mut point = (0, 0);
    point.0 = 5;
    println!("{point:?}");

    let one = (5,);
    println!("{one:?}");
}
$ cargo run -q
500 1 500
2
(5, 0)
(5,)
```

- `_` matches a value and does not bind it, so `let (a, _, c)` skips the middle field.
- `..` stands for all the fields not named: `let (first, ..)` takes the first and ignores the rest.
- `nested.0.1` reads field 1 of field 0: the tuple `(1, 2)` inside, then its `2`.
- A tuple declared `mut` can have its fields assigned: `point.0 = 5;`.
- `(5,)` is a tuple with one field, and its comma makes it one. Without the comma, parentheses only group, as in arithmetic:

```console runnable
$ cat src/main.rs
fn main() {
    let five = (5);
    println!("{five}");
}
$ cargo build
   Compiling tuples v0.1.0 (/home/learner/lab/compound/tuples)
warning: unnecessary parentheses around assigned value
 --> src/main.rs:2:16
  |
2 |     let five = (5);
  |                ^ ^
  |
  = note: `#[warn(unused_parens)]` (part of `#[warn(unused)]`) on by default
help: remove these parentheses
  |
2 -     let five = (5);
2 +     let five = 5;
  |

warning: `tuples` (bin "tuples") generated 1 warning (run `cargo fix --bin "tuples" -p tuples` to apply 1 suggestion)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.13s
```

`five` is the number 5, an `i32`, and the `unused_parens` lint says the parentheses do nothing.

## The unit type

"The tuple without any values has a special name, _unit_. This value and its corresponding type are both written `()` and represent an empty value or an empty return type. Expressions implicitly return the unit value if they don’t return any other value."

```console runnable
$ cat src/main.rs
fn main() {
    let nothing = ();
    let printed = println!("hello");
    println!("{nothing:?} {printed:?}");
    println!("{}", size_of::<()>());
    println!("{}", size_of::<(i32, f64, u8)>());
}
$ cargo run -q
hello
() ()
0
16
```

`println!` returns nothing useful, so it returns `()`, and `printed` holds it. `()` takes no memory at all: `size_of::<()>()` is 0. You will meet `()` most often in error messages, as the type of a function or a block that returns nothing; this module's Functions lesson shows one.

The last line is a surprise: a tuple of an `i32`, an `f64` and a `u8`, 4 + 8 + 1 = 13 bytes of values, takes 16. The compiler may lay out a tuple's fields in any order and adds padding so each field sits at an address its type allows; [[types-and-layout]] covers layout.

## Arrays

"Unlike a tuple, every element of an array must have the same type. Unlike arrays in some other languages, arrays in Rust have a fixed length."

```console runnable
$ cd /home/learner/lab/compound
$ cargo new arrays
    Creating binary (application) `arrays` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd arrays
$ cat src/main.rs
fn main() {
    let a = [1, 2, 3, 4, 5];
    let b: [i32; 5] = [1, 2, 3, 4, 5];
    let c = [3; 5];
    let months = ["January", "February", "March", "April", "May", "June", "July",
                  "August", "September", "October", "November", "December"];

    println!("{a:?}");
    println!("{c:?}, {} elements", c.len());
    println!("{} to {}, {} months", months[0], months[11], months.len());
    println!("{}", a == b);
    println!("{} bytes", size_of::<[i32; 5]>());
}
$ cargo run
   Compiling arrays v0.1.0 (/home/learner/lab/compound/arrays)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.19s
     Running `target/debug/arrays`
[1, 2, 3, 4, 5]
[3, 3, 3, 3, 3], 5 elements
January to December, 12 months
true
20 bytes
```

- `[1, 2, 3, 4, 5]` lists the elements. The type of `b` is written `[i32; 5]`: the element type, a semicolon, and the length.
- `[3; 5]` is five copies of `3`: "the same as writing `let a = [3, 3, 3, 3, 3];` but in a more concise way."
- `months[0]` and `months[11]` index the array; indexes start at 0, so the last element of 12 is index 11. `len()` gives the length.
- Arrays of the same type compare element by element: `a == b` is `true`.
- An `[i32; 5]` is five `i32`s side by side, 5 × 4 = 20 bytes, with no length stored anywhere: the length is part of the type, which the compiler knows. "An array is a single chunk of memory of a known, fixed size that can be allocated on the stack."

A list of twelve months is the Book's example of when an array fits: "you know it will always contain 12 elements". When the number of elements can change, use a **vector**, `Vec`, which grows: "If you’re unsure whether to use an array or a vector, chances are you should use a vector." [[collections]] covers vectors.

Every element must have the type of the first:

```console runnable
$ cat src/main.rs
fn main() {
    let mixed = [1, "two", 3];
    println!("{mixed:?}");
}
$ cargo build
   Compiling arrays v0.1.0 (/home/learner/lab/compound/arrays)
error[E0308]: mismatched types
 --> src/main.rs:2:21
  |
2 |     let mixed = [1, "two", 3];
  |                     ^^^^^ expected integer, found `&str`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `arrays` (bin "arrays") due to 1 previous error
```

And the length in the type must match the list:

```console runnable
$ cat src/main.rs
fn main() {
    let b: [i32; 3] = [1, 2, 3, 4];
    println!("{b:?}");
}
$ cargo build
   Compiling arrays v0.1.0 (/home/learner/lab/compound/arrays)
error[E0308]: mismatched types
 --> src/main.rs:2:23
  |
2 |     let b: [i32; 3] = [1, 2, 3, 4];
  |            --------   ^^^^^^^^^^^^ expected an array with a size of 3, found one with a size of 4
  |            |
  |            expected due to this
  |
help: consider specifying the actual array length
  |
2 -     let b: [i32; 3] = [1, 2, 3, 4];
2 +     let b: [i32; 4] = [1, 2, 3, 4];
  |

For more information about this error, try `rustc --explain E0308`.
error: could not compile `arrays` (bin "arrays") due to 1 previous error
```

An `[i32; 3]` and an `[i32; 4]` are different types, as a two-part and a three-part tuple are. The help shows the type the list has, `[i32; 4]`; leaving the annotation out does the same.

Arrays take patterns too, and copy like numbers do:

```console runnable
$ cat src/main.rs
fn main() {
    let a = [1, 2, 3, 4, 5];
    let [first, .., last] = a;
    let [x, y, z] = [10, 20, 30];
    println!("{first} {last} {x} {y} {z}");

    let mut grid = [[0; 3]; 2];
    grid[1][2] = 7;
    println!("{grid:?}");

    let mut copy = a;
    copy[0] = 99;
    println!("{a:?} {copy:?}");
}
$ cargo run -q
1 5 10 20 30
[[0, 0, 0], [0, 0, 7]]
[1, 2, 3, 4, 5] [99, 2, 3, 4, 5]
```

- `let [first, .., last] = a;` takes the first and last elements; `..` matches the three between. `let [x, y, z]` names all three of a three-element array.
- `[[0; 3]; 2]` is an array of two arrays of three: a grid, indexed row first, `grid[1][2]`.
- `let mut copy = a;` copies all five elements, so changing `copy` leaves `a` as it was. Arrays of numbers are copied on assignment; [[ownership]] covers which types copy and which move.

A pattern with a different number of elements fails, unless `..` takes up the rest:

```console runnable
$ cat src/main.rs
fn main() {
    let a = [1, 2, 3, 4, 5];
    let [p, q] = a;
    println!("{p} {q}");
}
$ cargo build
   Compiling arrays v0.1.0 (/home/learner/lab/compound/arrays)
error[E0527]: pattern requires 2 elements but array has 5
 --> src/main.rs:3:9
  |
3 |     let [p, q] = a;
  |         ^^^^^^ expected 5 elements

For more information about this error, try `rustc --explain E0527`.
error: could not compile `arrays` (bin "arrays") due to 1 previous error
```

## An index past the end

Indexing checks the index against the length. When the index is a constant the compiler can see, it checks while compiling:

```console runnable
$ cat src/main.rs
fn main() {
    let a = [1, 2, 3, 4, 5];
    let element = a[10];
    println!("{element}");
}
$ cargo build
   Compiling arrays v0.1.0 (/home/learner/lab/compound/arrays)
error: this operation will panic at runtime
 --> src/main.rs:3:19
  |
3 |     let element = a[10];
  |                   ^^^^^ index out of bounds: the length is 5 but the index is 10
  |
  = note: `#[deny(unconditional_panic)]` on by default

error: could not compile `arrays` (bin "arrays") due to 1 previous error
```

The `deny` lint `unconditional_panic` again, as for a division by zero in this module's Scalar types lesson: this line would panic every time it ran. When the index is only known as the program runs, the check runs with it. The Book's program reads an index from standard input:

```console runnable
$ cat src/main.rs
use std::io;

fn main() {
    let a = [1, 2, 3, 4, 5];

    println!("Please enter an array index.");

    let mut index = String::new();

    io::stdin()
        .read_line(&mut index)
        .expect("Failed to read line");

    let index: usize = index
        .trim()
        .parse()
        .expect("Index entered was not a number");

    let element = a[index];

    println!("The value of the element at index {index} is: {element}");
}
$ echo 2 | cargo run -q
Please enter an array index.
The value of the element at index 2 is: 3
$ echo 10 | cargo run -q
Please enter an array index.

thread 'main' (11897) panicked at src/main.rs:19:19:
index out of bounds: the len is 5 but the index is 10
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

`echo 2 |` types `2` and Enter into the program. Index 2 is the third element, `3`. Index 10 is past the end, and the program panics at line 19, the `a[index]`, with the length and the index in the message, and never reaches the last `println!`. "This check has to happen at runtime, especially in this case, because the compiler can’t possibly know what value a user will enter when they run the code later."

The Book says what the panic is worth: "This is an example of Rust’s memory safety principles in action. In many low-level languages, this kind of check is not done, and when you provide an incorrect index, invalid memory can be accessed. Rust protects you against this kind of error by immediately exiting instead of allowing the memory access and continuing."

A program that should carry on instead asks first. `get` returns the element if the index is in range, as an `Option`:

```console runnable
$ cat src/main.rs
fn main() {
    let a = [1, 2, 3, 4, 5];
    println!("{:?} {:?}", a.get(2), a.get(10));

    match a.get(10) {
        Some(value) => println!("a[10] is {value}"),
        None => println!("a has no element 10"),
    }
}
$ cargo run -q
Some(3) None
a has no element 10
```

`a.get(2)` is `Some(3)` and `a.get(10)` is `None`, and a `match` handles both, as the guessing game handled `Ok` and `Err`. [[enums-and-patterns]] covers `Option` and `match` in full.

An index must also be a `usize`, the type for sizes and positions:

```console runnable
$ cat src/main.rs
fn main() {
    let a = [1, 2, 3, 4, 5];
    let i: i32 = 2;
    println!("{}", a[i]);
}
$ cargo build
   Compiling arrays v0.1.0 (/home/learner/lab/compound/arrays)
error[E0277]: the type `[{integer}]` cannot be indexed by `i32`
   --> src/main.rs:4:22
    |
  4 |     println!("{}", a[i]);
    |                      ^ slice indices are of type `usize` or ranges of `usize`
    |
    = help: the trait `SliceIndex<[{integer}]>` is not implemented for `i32`
help: `usize` implements trait `SliceIndex<T>`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/slice/index.rs:179:1
    |
179 | const unsafe impl<T> SliceIndex<[T]> for usize {
    | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `SliceIndex<[T]>`
    |
   ::: /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/bstr/traits.rs:197:1
    |
197 | unsafe impl SliceIndex<ByteStr> for usize {
    | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `SliceIndex<ByteStr>`
    = note: required for `[{integer}]` to implement `Index<i32>`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `arrays` (bin "arrays") due to 1 previous error
```

[E0277](https://doc.rust-lang.org/error_codes/E0277.html): the type `[{integer}]` cannot be indexed by `i32`, and the label says what can: `usize`, or a range of `usize`. The `help` under it points into the standard library's source, at the `impl` that makes `usize` an index. `[{integer}]` is a **slice**, any number of elements side by side, which an array turns into for indexing; [[ownership]] covers slices. Declare the index a `usize`, or convert it, as this module's Numeric conversions lesson shows.

## Check yourself

```quiz
id: tuple-field
question: "`let t = (500, 6.4, 1);`. What is `t.1`?"
options:
  - text: "`6.4`"
    correct: true
  - text: "`500`"
    why: Fields are counted from 0, so `t.0` is 500.
  - text: An error, because a tuple's fields need names
    why: A tuple's fields are numbered; a struct's are named, as [[structs-and-methods]] shows.
explain: "`t.0`, `t.1` and `t.2` are the fields, and `t.3` is E0609, no field `3`."
```

```quiz
id: tuple-pattern
question: "`let (x, y) = (1, 2.0, 3);` What does rustc say?"
options:
  - text: E0308, because a pattern of two cannot match a tuple of three
    correct: true
  - text: Nothing; `x` is 1, `y` is 2.0 and the 3 is dropped
    why: A tuple's length is part of its type, and the pattern must match all of it.
  - text: It builds, with a warning about the unused third field
    why: It is an error, `expected a tuple with 3 elements, found one with 2 elements`.
explain: "`let (x, y, _) = …` or `let (x, y, ..) = …` names two and ignores the rest."
```

```quiz
id: unit-value
question: "What is `()`?"
options:
  - text: The unit type and its only value, which expressions return when they return nothing else
    correct: true
  - text: An empty array
    why: An empty array is `[]`, with a type such as `[i32; 0]`.
  - text: A function call with no function
    why: "`()` alone is a value, the empty tuple."
explain: "`let printed = println!(\"hello\");` makes `printed` a `()`. It takes no memory: `size_of::<()>()` is 0."
```

```quiz
id: array-type
question: "What are the value and the type of `[3; 5]`?"
options:
  - text: "Five 3s, `[i32; 5]`"
    correct: true
  - text: "The two numbers 3 and 5, `[i32; 2]`"
    why: "A semicolon inside brackets means \"this value, this many times\"; a list uses commas."
  - text: "Three 5s, `[i32; 3]`"
    why: The value comes first and the length second, as in the type `[i32; 5]`.
explain: "`[3; 5]` is `[3, 3, 3, 3, 3]`."
```

```quiz
id: index-when
question: "An array has 5 elements. `a[10]` with the 10 written in the code, and `a[index]` with `index` read from the user as 10: when is each one caught?"
options:
  - text: "`a[10]` stops the build; `a[index]` builds, and panics when the program runs"
    correct: true
  - text: Both stop the build
    why: The compiler cannot know what a user will type.
  - text: Both read memory past the array
    why: Rust checks every index against the length and panics rather than read past the end.
explain: "The constant is caught by the `unconditional_panic` lint. A runtime index is checked as the program runs: \"index out of bounds: the len is 5 but the index is 10\"."
```

```quiz
id: get-none
question: "`let a = [1, 2, 3, 4, 5];` What is `a.get(10)`?"
options:
  - text: "`None`"
    correct: true
  - text: A panic
    why: Indexing with `a[10]` panics; `get` returns an `Option` instead.
  - text: "`0`"
    why: Rust has no default value for a missing element.
explain: "`a.get(2)` is `Some(3)`. A `match` on the result handles both cases without a panic."
```

```quiz
id: index-type
question: "`let i: i32 = 2;` and then `a[i]`. Why does rustc reject it?"
options:
  - text: Indexes are `usize`, and Rust does not convert an `i32` to one by itself
    correct: true
  - text: An array cannot be indexed by a variable
    why: "The Book's program indexes with `index`, a variable, a `usize`."
  - text: "`i32` cannot hold the number 2"
    why: "It can; the type, not the value, is the problem."
explain: "E0277: the type `[{integer}]` cannot be indexed by `i32`. `let i: usize = 2;` works, and so does a conversion."
```

```command
id: pipe-index
question: "In the folder of the Book's index program, run it with Cargo and give it the input `4` through a pipe, as this lesson did with `2`."
accept: [echo 4 | cargo run]
pattern: '^echo (4|"4"|''4'') \| cargo run( -q| --quiet)?$'
placeholder: echo …
```

## Practice

Each task's **Prepare the sandbox for this task** button makes its package in `~/lab/compound`, if it is not there: `point`, `week` and `pick`.

```task
id: fix-point
title: A point's coordinates
goal: |
  `~/lab/compound/point` prints a point's three coordinates, but does not build, and two of its lines read the wrong field. Fix it so that it prints `x = 3`, `y = -4` and `z = 12`, one per line.
hints:
  - "rustc's note lists the fields a three-part tuple has."
  - "The first field is `.0`."
folder: /home/learner/lab/compound/point
setup: |
  @include shared/compound.sh
checks:
  - name: The program prints x = 3, y = -4 and z = 12
    run: sy-run /home/learner/lab/compound/point
    expect: |-
      x = 3
      y = -4
      z = 12
solution: |
  cd /home/learner/lab/compound/point
  sed -i 's/point\.1/point.0/; s/point\.2/point.1/; s/point\.3/point.2/' src/main.rs
  cargo run
```

```task
id: fix-week
title: A week of days
goal: |
  `~/lab/compound/week` lists the days of the week in an array, but the array's type does not fit them. Fix it so that it prints `7 days, from Mon to Sun`.
hints:
  - "An array's length is part of its type: `[&str; 5]` holds exactly five."
folder: /home/learner/lab/compound/week
setup: |
  @include shared/compound.sh
checks:
  - name: The program prints 7 days, from Mon to Sun
    run: sy-run /home/learner/lab/compound/week
    expect: 7 days, from Mon to Sun
solution: |
  cd /home/learner/lab/compound/week
  sed -i 's/\[&str; 5\]/[\&str; 7]/' src/main.rs
  cargo run
```

```task
id: no-panic-pick
title: An index past the end, without a panic
goal: |
  `~/lab/compound/pick` is the Book's program that reads an array index from standard input, and it panics for an index past the end. Make it print `There is no element 10` for the input `10`, and the same for any index past the end, while an index in range prints the element as before.
hints:
  - "`a.get(index)` returns `Some(element)` or `None`."
  - "A `match` with an arm for each prints one line or the other."
folder: /home/learner/lab/compound/pick
setup: |
  @include shared/compound.sh
checks:
  - name: The input 10 prints There is no element 10
    run: echo 10 | sy-run /home/learner/lab/compound/pick
    expect: |-
      Please enter an array index.
      There is no element 10
  - name: The input 5, one past the end, prints There is no element 5
    run: echo 5 | sy-run /home/learner/lab/compound/pick
    expect: |-
      Please enter an array index.
      There is no element 5
  - name: The input 4 still prints the last element, 5
    run: echo 4 | sy-run /home/learner/lab/compound/pick
    expect: |-
      Please enter an array index.
      The value of the element at index 4 is: 5
solution: |
  cd /home/learner/lab/compound/pick
  cat > src/main.rs <<'RS'
  use std::io;

  fn main() {
      let a = [1, 2, 3, 4, 5];

      println!("Please enter an array index.");

      let mut index = String::new();

      io::stdin()
          .read_line(&mut index)
          .expect("Failed to read line");

      let index: usize = index
          .trim()
          .parse()
          .expect("Index entered was not a number");

      match a.get(index) {
          Some(element) => println!("The value of the element at index {index} is: {element}"),
          None => println!("There is no element {index}"),
      }
  }
  RS
  echo 10 | cargo run
```
