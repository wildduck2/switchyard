---
id: a-program-with-structs
title: A program with structs
summary: "Follow the Book's rectangles program through three versions, separate variables, a tuple and a struct, and see what each one tells a reader. Then print the struct: `{}` needs `Display`, which no struct has until you write it, while `{:?}` and `{:#?}` need `Debug`, which `#[derive(Debug)]` writes for you. `dbg!` prints an expression with its file and line on stderr and hands the value back."
minutes: 35
objectives:
  - Refactor a program from loose variables to a tuple to a struct, and pass the struct to a function by reference
  - Read E0277 for a missing `Display` or `Debug` implementation, and derive `Debug`
  - Print values with `{:?}` and `{:#?}`, and read the derived format of nested structs, vectors, strings and tuples
  - Use `dbg!` on expressions and references, and say where its output goes and what it returns
sources:
  - title: The Rust Programming Language, An Example Program Using Structs
    url: https://doc.rust-lang.org/book/ch05-02-example-structs.html
  - title: Trait std::fmt::Debug
    url: https://doc.rust-lang.org/std/fmt/trait.Debug.html
  - title: Macro std::dbg
    url: https://doc.rust-lang.org/std/macro.dbg.html
resources:
  - title: Module std::fmt
    url: https://doc.rust-lang.org/std/fmt/index.html
    kind: reference
    note: Every formatting trait, `Display`, `Debug` and the rest, and the full syntax of `{}` placeholders.
  - title: Clippy lint dbg_macro
    url: https://rust-lang.github.io/rust-clippy/master/index.html#dbg_macro
    kind: reference
    note: An opt-in lint that finds `dbg!` calls left in code.
---

## The area of a rectangle

The Book's program works out the area of a rectangle given its width and height in pixels. It is written three times, and each version says a little more about what its data means. Make a package for it:

```console runnable
$ cd /home/learner/lab
$ cargo new rectangles
    Creating binary (application) `rectangles` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd rectangles
```

The first version keeps the width and the height in two variables:

```console runnable
$ cat src/main.rs
fn main() {
    let width1 = 30;
    let height1 = 50;

    println!(
        "The area of the rectangle is {} square pixels.",
        area(width1, height1)
    );
}

fn area(width: u32, height: u32) -> u32 {
    width * height
}
$ cargo run -q
The area of the rectangle is 1500 square pixels.
```

It works. The Book: "The area function is supposed to calculate the area of one rectangle, but the function we wrote has two parameters, and it's not clear anywhere in our program that the parameters are related." With a second rectangle in the program, nothing stops a mix-up:

```console runnable
$ cat src/main.rs
fn main() {
    let width1 = 30;
    let height1 = 50;
    let width2 = 10;
    let height2 = 40;

    println!("first: {}", area(width1, height1));
    println!("second: {}", area(width1, height2));
}

fn area(width: u32, height: u32) -> u32 {
    width * height
}
$ cargo run -q
warning: unused variable: `width2`
 --> src/main.rs:4:9
  |
4 |     let width2 = 10;
  |         ^^^^^^ help: if this is intentional, prefix it with an underscore: `_width2`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

first: 1500
second: 1200
```

`area(width1, height2)` takes the first rectangle's width and the second's height. The compiler accepts it, since both are `u32`s, and prints 1200, the area of no rectangle in the program. The only hint is a warning that `width2` is never used.

## A tuple

The second version puts both numbers in one tuple:

```console runnable
$ cat src/main.rs
fn main() {
    let rect1 = (30, 50);

    println!(
        "The area of the rectangle is {} square pixels.",
        area(rect1)
    );
}

fn area(dimensions: (u32, u32)) -> u32 {
    dimensions.0 * dimensions.1
}
$ cargo run -q
The area of the rectangle is 1500 square pixels.
```

The Book: "Tuples let us add a bit of structure, and we're now passing just one argument. But in another way, this version is less clear: Tuples don't name their elements, so we have to index into the parts of the tuple, making our calculation less obvious." Area does not care which number is which, but a function that drew the rectangle would, and nothing in the type says that `.0` is the width.

## A struct

The third version names the whole and its parts:

```console runnable
$ cat src/main.rs
struct Rectangle {
    width: u32,
    height: u32,
}

fn main() {
    let rect1 = Rectangle {
        width: 30,
        height: 50,
    };

    println!(
        "The area of the rectangle is {} square pixels.",
        area(&rect1)
    );
    println!("rect1 is still {} wide", rect1.width);
}

fn area(rectangle: &Rectangle) -> u32 {
    rectangle.width * rectangle.height
}
$ cargo run -q
The area of the rectangle is 1500 square pixels.
rect1 is still 30 wide
```

The Book: "Our `area` function is now defined with one parameter, which we've named `rectangle`, whose type is an immutable borrow of a struct `Rectangle` instance." `area` borrows: `main` keeps `rect1` and uses it again on the next line. Reading `rectangle.width` through the reference copies the `u32` out and moves nothing. The Book: "accessing fields of a borrowed struct instance does not move the field values, which is why you often see borrows of structs".

Take the `Rectangle` by value instead, and `main` loses it:

```console runnable
$ cat src/main.rs
struct Rectangle {
    width: u32,
    height: u32,
}

fn main() {
    let rect1 = Rectangle {
        width: 30,
        height: 50,
    };

    println!(
        "The area of the rectangle is {} square pixels.",
        area(rect1)
    );
    println!("rect1 is still {} wide", rect1.width);
}

fn area(rectangle: Rectangle) -> u32 {
    rectangle.width * rectangle.height
}
$ cargo build
   Compiling rectangles v0.1.0 (/home/learner/lab/rectangles)
error[E0382]: borrow of moved value: `rect1`
  --> src/main.rs:16:40
   |
 7 |     let rect1 = Rectangle {
   |         ----- move occurs because `rect1` has type `Rectangle`, which does not implement the `Copy` trait
...
14 |         area(rect1)
   |              ----- value moved here
15 |     );
16 |     println!("rect1 is still {} wide", rect1.width);
   |                                        ^^^^^^^^^^^ value borrowed here after move
   |
note: consider changing this parameter type in function `area` to borrow instead if owning the value isn't necessary
  --> src/main.rs:19:20
   |
19 | fn area(rectangle: Rectangle) -> u32 {
   |    ----            ^^^^^^^^^ this parameter takes ownership of the value
   |    |
   |    in this function
note: if `Rectangle` implemented `Clone`, you could clone the value
  --> src/main.rs:1:1
   |
 1 | struct Rectangle {
   | ^^^^^^^^^^^^^^^^ consider implementing `Clone` for this type
...
14 |         area(rect1)
   |              ----- you could clone this value

For more information about this error, try `rustc --explain E0382`.
error: could not compile `rectangles` (bin "rectangles") due to 1 previous error
```

[E0382](https://doc.rust-lang.org/error_codes/E0382.html), "borrow of moved value: `rect1`": `Rectangle` is not `Copy`, so passing it moves it into `area`, which drops it when it returns. The compiler offers two ways out. The first note points at the parameter, "this parameter takes ownership of the value", and suggests borrowing. The second says the value could be cloned "if `Rectangle` implemented `Clone`"; `Clone` is one of the traits a struct can derive. Borrowing is the right fix here, since `area` only reads.

The three versions side by side:

| Version | Signature | What the signature says |
| --- | --- | --- |
| Variables | `fn area(width: u32, height: u32) -> u32` | two numbers, related or not |
| Tuple | `fn area(dimensions: (u32, u32)) -> u32` | two numbers that travel together, unnamed |
| Struct | `fn area(rectangle: &Rectangle) -> u32` | one rectangle, borrowed, with a named width and height |

## Printing a struct with `{}`

Printing `rect1` while debugging would help. `{}` does not work:

```console runnable
$ cat src/main.rs
struct Rectangle {
    width: u32,
    height: u32,
}

fn main() {
    let rect1 = Rectangle {
        width: 30,
        height: 50,
    };

    println!("rect1 is {rect1}");
}
$ cargo build
   Compiling rectangles v0.1.0 (/home/learner/lab/rectangles)
error[E0277]: `Rectangle` doesn't implement `std::fmt::Display`
  --> src/main.rs:12:24
   |
12 |     println!("rect1 is {rect1}");
   |                        ^^^^^^^ `Rectangle` cannot be formatted with the default formatter
   |
help: the trait `std::fmt::Display` is not implemented for `Rectangle`
  --> src/main.rs:1:1
   |
 1 | struct Rectangle {
   | ^^^^^^^^^^^^^^^^
   = note: in format strings you may be able to use `{:?}` (or `{:#?}` for pretty-print) instead

For more information about this error, try `rustc --explain E0277`.
error: could not compile `rectangles` (bin "rectangles") due to 1 previous error
```

[E0277](https://doc.rust-lang.org/error_codes/E0277.html): "`Rectangle` doesn't implement `std::fmt::Display`". `{}` formats a value with its `Display` implementation, the format meant for people. The Book: "The primitive types we've seen so far implement `Display` by default because there's only one way you'd want to show a `1` or any other primitive type to a user." A struct could be shown many ways, with or without braces, commas or field names, so "Rust doesn't try to guess what we want, and structs don't have a provided implementation of `Display`". You write one yourself, in an `impl` block, when a struct has a format for people. The note at the end points somewhere else: `{:?}`.

## `Debug` and `#[derive(Debug)]`

`{:?}` formats a value with its `Debug` implementation, the format meant for programmers. `Rectangle` has none yet:

```console runnable
$ cat src/main.rs
struct Rectangle {
    width: u32,
    height: u32,
}

fn main() {
    let rect1 = Rectangle {
        width: 30,
        height: 50,
    };

    println!("rect1 is {rect1:?}");
}
$ cargo build
   Compiling rectangles v0.1.0 (/home/learner/lab/rectangles)
error[E0277]: `Rectangle` doesn't implement `Debug`
  --> src/main.rs:12:24
   |
12 |     println!("rect1 is {rect1:?}");
   |                        ^^^^^^^^^ `Rectangle` cannot be formatted using `{:?}` because it doesn't implement `Debug`
   |
   = help: the trait `Debug` is not implemented for `Rectangle`
help: consider annotating `Rectangle` with `#[derive(Debug)]`
   |
 1 + #[derive(Debug)]
 2 | struct Rectangle {
   |

For more information about this error, try `rustc --explain E0277`.
error: could not compile `rectangles` (bin "rectangles") due to 1 previous error
```

E0277 again, now for `Debug`, with a help line that writes the fix: `#[derive(Debug)]` above the struct. The Book: "Rust does include functionality to print out debugging information, but we have to explicitly opt in to make that functionality available for our struct." `#[derive(Debug)]` is an attribute. It asks the compiler to write the `Debug` implementation from the struct's definition:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

fn main() {
    let rect1 = Rectangle {
        width: 30,
        height: 50,
    };

    println!("rect1 is {rect1:?}");
}
$ cargo run -q
warning: fields `width` and `height` are never read
 --> src/main.rs:3:5
  |
2 | struct Rectangle {
  |        --------- fields in this struct
3 |     width: u32,
  |     ^^^^^
4 |     height: u32,
  |     ^^^^^^
  |
  = note: `Rectangle` has a derived impl for the trait `Debug`, but this is intentionally ignored during dead code analysis
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

rect1 is Rectangle { width: 30, height: 50 }
```

`rect1 is Rectangle { width: 30, height: 50 }`. The `Debug` documentation describes the derived format: "When derived for structs, it will use the name of the struct, then `{`, then a comma-separated list of each field's name and `Debug` value, then `}`."

The program also warns that `width` and `height` are never read, and the note says why: "`Rectangle` has a derived impl for the trait `Debug`, but this is intentionally ignored during dead code analysis." Printing a field with `Debug` does not count as reading it. The programs below also print the area, which reads both fields.

## Pretty printing with `{:#?}`

The Book: "When we have larger structs, it's useful to have output that's a bit easier to read; in those cases, we can use `{:#?}` instead of `{:?}`". The `#` is the **alternate** flag, and for `Debug` it means one field per line:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

fn main() {
    let rect1 = Rectangle {
        width: 30,
        height: 50,
    };

    println!("rect1 is {rect1:#?}");
    println!("area {}", rect1.width * rect1.height);
}
$ cargo run -q
rect1 is Rectangle {
    width: 30,
    height: 50,
}
area 1500
```

Each field is on its own line, indented four spaces, with a comma after every field, the last one too.

## Nested values

The derived `Debug` formats each field with that field's own `Debug`, so a struct inside a struct, a vector and a tuple all show up:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

#[derive(Debug)]
struct Layout {
    name: String,
    panels: Vec<Rectangle>,
    margin: (u32, u32),
}

fn main() {
    let layout = Layout {
        name: String::from("two panels"),
        panels: vec![
            Rectangle {
                width: 30,
                height: 50,
            },
            Rectangle {
                width: 10,
                height: 40,
            },
        ],
        margin: (4, 2),
    };

    println!("{layout:?}");
    println!("{layout:#?}");
    println!(
        "{}: {} panels, the first {} pixels, margin {:?}",
        layout.name,
        layout.panels.len(),
        area(&layout.panels[0]),
        layout.margin
    );
}

fn area(rectangle: &Rectangle) -> u32 {
    rectangle.width * rectangle.height
}
$ cargo run -q
Layout { name: "two panels", panels: [Rectangle { width: 30, height: 50 }, Rectangle { width: 10, height: 40 }], margin: (4, 2) }
Layout {
    name: "two panels",
    panels: [
        Rectangle {
            width: 30,
            height: 50,
        },
        Rectangle {
            width: 10,
            height: 40,
        },
    ],
    margin: (
        4,
        2,
    ),
}
two panels: 2 panels, the first 1500 pixels, margin (4, 2)
```

Read the first line, the `{:?}` output:

- `name: "two panels"`: a `String` prints in double quotes in `Debug`, so that an empty string or one with spaces at the ends is visible. `Display` prints it without quotes, as the last line shows.
- `panels: [Rectangle { … }, Rectangle { … }]`: a `Vec` prints its elements in square brackets, each with its own `Debug`.
- `margin: (4, 2)`: a tuple prints in parentheses.

In `{:#?}`, the alternate flag passes down to every level: each vector element and each tuple element gets its own line, so even `(4, 2)` takes four lines.

The derive needs every field to have `Debug`. Take the derive off `Rectangle` and keep it on `Layout`:

```console runnable
$ cat src/main.rs
struct Rectangle {
    width: u32,
    height: u32,
}

#[derive(Debug)]
struct Layout {
    name: String,
    panels: Vec<Rectangle>,
}

fn main() {
    let layout = Layout {
        name: String::from("one panel"),
        panels: vec![Rectangle {
            width: 30,
            height: 50,
        }],
    };

    println!("{layout:?}");
}
$ cargo build
   Compiling rectangles v0.1.0 (/home/learner/lab/rectangles)
error[E0277]: `Rectangle` doesn't implement `Debug`
    --> src/main.rs:9:5
     |
   6 | #[derive(Debug)]
     |          ----- in this derive macro expansion
...
   9 |     panels: Vec<Rectangle>,
     |     ^^^^^^^^^^^^^^^^^^^^^^ the trait `Debug` is not implemented for `Rectangle`
     |
help: the trait `Debug` is implemented for `Vec<T, A>`
    --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/vec/mod.rs:4376:1
     |
4376 | impl<T: fmt::Debug, A: Allocator> fmt::Debug for Vec<T, A> {
     | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
help: consider annotating `Rectangle` with `#[derive(Debug)]`
     |
   1 + #[derive(Debug)]
   2 | struct Rectangle {
     |

For more information about this error, try `rustc --explain E0277`.
error: could not compile `rectangles` (bin "rectangles") due to 1 previous error
```

E0277 points at the field `panels: Vec<Rectangle>`, "in this derive macro expansion". The help line shows why the `Vec` itself does not help: `impl<T: fmt::Debug, A: Allocator> fmt::Debug for Vec<T, A>`, from the standard library's source, says that a `Vec<T>` has `Debug` only when `T` does. The `Debug` documentation: "This trait can be used with `#[derive]` if all fields implement `Debug`."

`Debug` output is for people reading it while they debug, not for programs to parse. The documentation: "Derived `Debug` formats are not stable, and so may change with future Rust versions."

## `dbg!`

`dbg!` is a macro for looking at values while a program runs. The Book: it "takes ownership of an expression (as opposed to `println!`, which takes a reference), prints the file and line number of where that `dbg!` macro call occurs in your code along with the resultant value of that expression, and returns ownership of the value."

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

fn main() {
    let scale = 2;
    let rect1 = Rectangle {
        width: dbg!(30 * scale),
        height: 50,
    };

    println!("area {}", rect1.width * rect1.height);
    dbg!(&rect1);
}
$ cargo run -q
[src/main.rs:10:16] 30 * scale = 60
area 3000
[src/main.rs:15:5] &rect1 = Rectangle {
    width: 60,
    height: 50,
}
$ cargo run -q 2>/dev/null
area 3000
$ cargo run -q >/dev/null
[src/main.rs:10:16] 30 * scale = 60
[src/main.rs:15:5] &rect1 = Rectangle {
    width: 60,
    height: 50,
}
```

`[src/main.rs:10:16]` is the file, the line and the column of the `dbg!` call. `30 * scale = 60` is the expression's source text and its value. Because `dbg!` hands the value back, `width: dbg!(30 * scale)` sets `width` to 60, as `width: 30 * scale` would. `dbg!(&rect1)` prints the reference's target with the pretty `{:#?}` format.

The Book: "Calling the `dbg!` macro prints to the standard error console stream (`stderr`), as opposed to `println!`, which prints to the standard output console stream (`stdout`)." The terminal shows both, interleaved. `2>/dev/null` discards stderr and leaves only `println!`'s line; `>/dev/null` discards stdout and leaves only `dbg!`'s. A program's real output stays clean, and the debugging lines can be thrown away or kept apart.

`dbg!` takes ownership. Pass it `rect1` itself, and `rect1` is gone:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

fn main() {
    let rect1 = Rectangle {
        width: 30,
        height: 50,
    };

    dbg!(rect1);
    println!("area {}", rect1.width * rect1.height);
}
$ cargo build
   Compiling rectangles v0.1.0 (/home/learner/lab/rectangles)
error[E0382]: use of moved value: `rect1`
  --> src/main.rs:14:39
   |
 8 |     let rect1 = Rectangle {
   |         ----- move occurs because `rect1` has type `Rectangle`, which does not implement the `Copy` trait
...
13 |     dbg!(rect1);
   |     ----------- value moved here
14 |     println!("area {}", rect1.width * rect1.height);
   |                                       ^^^^^^^^^^^^ value used here after move
   |
help: consider borrowing instead of transferring ownership
   |
13 |     dbg!(&rect1);
   |          +

For more information about this error, try `rustc --explain E0382`.
error: could not compile `rectangles` (bin "rectangles") due to 1 previous error
```

E0382, "use of moved value: `rect1`", with the fix as a help line: `dbg!(&rect1);`. The documentation: "If the type of the expression does not implement `Copy` and you don't want to give up ownership, you can instead borrow with `dbg!(&expr)` for some expression `expr`." The value can also be taken back from `dbg!`, since it returns it. Two more forms: several arguments, and none.

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

fn main() {
    let rect1 = Rectangle {
        width: 30,
        height: 50,
    };

    let rect1 = dbg!(rect1);
    let (w, h) = dbg!(rect1.width, rect1.height);
    dbg!();
    println!("area {}", w * h);
}
$ cargo run -q
[src/main.rs:13:17] rect1 = Rectangle {
    width: 30,
    height: 50,
}
[src/main.rs:14:18] rect1.width = 30
[src/main.rs:14:18] rect1.height = 50
[src/main.rs:15:5]
area 1500
$ cargo run -q --release
[src/main.rs:13:17] rect1 = Rectangle {
    width: 30,
    height: 50,
}
[src/main.rs:14:18] rect1.width = 30
[src/main.rs:14:18] rect1.height = 50
[src/main.rs:15:5]
area 1500
```

- `let rect1 = dbg!(rect1);` moves `rect1` in and back out again, into a new `rect1`.
- `dbg!(rect1.width, rect1.height)` prints each argument on its own line and returns both as a tuple, `(30, 50)`. The documentation: "if you want to `dbg!(..)` multiple values, it will treat them as a tuple (and return it, too)".
- `dbg!()` prints only where it is, `[src/main.rs:15:5]`: a quick way to see that a line ran.
- `--release` changes nothing. The documentation: "The `dbg!` macro works exactly the same in release builds."

`dbg!` is for a debugging session, not for the code you keep. The documentation: "you should avoid having uses of it in version control for long periods (other than in tests and similar)". Clippy can find the leftovers with the `dbg_macro` lint, which is off unless you ask for it:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

fn main() {
    let rect1 = Rectangle {
        width: 30,
        height: 50,
    };

    let rect1 = dbg!(rect1);
    println!("area {}", rect1.width * rect1.height);
}
$ cargo clippy -q -- -W clippy::dbg_macro
warning: the `dbg!` macro is intended as a debugging tool
  --> src/main.rs:13:17
   |
13 |     let rect1 = dbg!(rect1);
   |                 ^^^^^^^^^^^
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#dbg_macro
   = note: requested on the command line with `-W clippy::dbg-macro`
help: remove the invocation before committing it to a version control system
   |
13 -     let rect1 = dbg!(rect1);
13 +     let rect1 = rect1;
   |
```

## Check yourself

```quiz
id: signature-says
question: "Which signature tells a reader that the two numbers belong to one rectangle, and leaves the caller its value?"
options:
  - text: "`fn area(rectangle: &Rectangle) -> u32`"
    correct: true
  - text: "`fn area(width: u32, height: u32) -> u32`"
    why: "Nothing ties the two parameters together. `area(width1, height2)` compiles and gives the area of no rectangle."
  - text: "`fn area(rectangle: Rectangle) -> u32`"
    why: "It names the parts, but it takes ownership: the caller's `Rectangle` moves in, and using it afterwards is E0382."
explain: "A struct names the whole and its parts, and a `&` borrows it, so `main` keeps `rect1`."
```

```quiz
id: display-or-debug
question: "`Rectangle` has `#[derive(Debug)]`. Why does `println!(\"{rect1}\")` still fail?"
options:
  - text: "`{}` needs `Display`, and no struct has a `Display` implementation until one is written for it"
    correct: true
  - text: "`{}` can only print numbers"
    why: "`{}` prints anything with `Display`: numbers, `String`s, `&str`s, `char`s, `bool`s."
  - text: "The derive should have been `#[derive(Display)]`"
    why: "The standard library has no derive for `Display`. There is no single right way to show a struct to a user, so you write it."
explain: "`{}` uses `Display`, `{:?}` and `{:#?}` use `Debug`. A derive writes `Debug`; `Display` is an `impl` block you write."
```

```quiz
id: dbg-output
question: "What does `let w = dbg!(30 * scale);` do, with `scale` equal to 2?"
options:
  - text: "It prints `[src/main.rs:LINE:COLUMN] 30 * scale = 60` to stderr and sets `w` to 60"
    correct: true
  - text: "It prints `60` to stdout and sets `w` to `()`"
    why: "`dbg!` prints to stderr, with the location and the expression's text, and returns the value it was given."
  - text: "It prints nothing in a release build"
    why: "The documentation: \"The `dbg!` macro works exactly the same in release builds.\""
explain: "`dbg!` can wrap any expression without changing what it evaluates to. Its output goes to stderr, so `2>/dev/null` hides it."
```

```quiz
id: dbg-borrow
question: "`dbg!(rect1);` followed by `rect1.width` fails with E0382. Which call prints `rect1` and leaves it usable?"
options:
  - text: "`dbg!(&rect1);`"
    correct: true
  - text: "`dbg!(rect1,);`"
    why: "A trailing comma changes nothing. One argument is still one value, and `rect1` still moves in."
  - text: "`dbg!(*rect1);`"
    why: "`*` follows a reference, and `rect1` is not one. That is E0614, and moving out of it would not be allowed anyway."
explain: "`dbg!` takes ownership of what it is given. Give it a reference, or take the value back with `let rect1 = dbg!(rect1);`."
```

```quiz
id: derive-needs-fields
question: "`#[derive(Debug)] struct Layout { panels: Vec<Rectangle> }` fails with E0277, and `Rectangle` has no derive. Why?"
options:
  - text: "The derived code formats each field with `Debug`, and a `Vec<Rectangle>` has `Debug` only if `Rectangle` does"
    correct: true
  - text: "A `Vec` can never be printed with `{:?}`"
    why: "`Vec<T>` has `Debug` whenever `T` has it: `vec![1, 2]` prints `[1, 2]`."
  - text: "Only one struct in a program can derive `Debug`"
    why: "Every struct can have its own derive. Here `Rectangle` needs one too."
explain: "A derive works from the fields. Add `#[derive(Debug)]` to `Rectangle`, and `Layout`'s derive compiles."
```

```quiz
id: the-alternate-flag
question: "What does the `#` in `{rect1:#?}` ask for?"
options:
  - text: "The alternate form of `Debug`: one field per line, indented, with a comma after every field including the last"
    correct: true
  - text: "A hexadecimal rendering of the struct's bytes"
    correct: false
  - text: "`Display` instead of `Debug`, when the type has one"
    correct: false
  - text: "The field names only, without their values"
    correct: false
explain: "It is the same flag that turns `{:x}` into `{:#x}` with its `0x` prefix. What alternate means is decided by the trait that is formatting."
```

```command
id: run-without-stderr
question: Run the package quietly and throw away everything it prints to stderr, so only stdout shows.
accept: [cargo run -q 2>/dev/null, cargo run --quiet 2>/dev/null]
pattern: '^cargo run (-q|--quiet) 2> ?/dev/null$'
placeholder: cargo run …
```

## Practice

```task
id: frame-to-struct
title: From a tuple to a struct
goal: |
  `~/lab/records/frame` keeps a frame's width and height in a tuple, `(30, 50)`, and reads them as `.0` and `.1`. Make it a struct named `Frame` with fields `width` and `height`, and make `perimeter` borrow it, `fn perimeter(frame: &Frame) -> u32`. It should still print `The perimeter is 160 pixels.` and `The frame is 30 by 50.`, with Clippy clean.
hints:
  - "Define `struct Frame { width: u32, height: u32 }`, build `frame` with `Frame { width: 30, height: 50 }`, and read `frame.width` and `frame.height`."
  - "A `Frame` is not `Copy`, unlike the tuple. Pass `&frame` to `perimeter`, or `main` cannot print it afterwards."
folder: /home/learner/lab/records/frame
setup: |
  @include shared/rectangles.sh
checks:
  - name: cargo run prints the perimeter and the size
    run: sy-run /home/learner/lab/records/frame
    expect: |
      The perimeter is 160 pixels.
      The frame is 30 by 50.
  - name: perimeter borrows a Frame
    run: "grep -c -F 'fn perimeter(frame: &Frame) -> u32' /home/learner/lab/records/frame/src/main.rs"
    match: '^[1-9]'
  - name: no tuple indexes are left
    run: grep -c -E '[a-z]\.[01]([^0-9]|$)' /home/learner/lab/records/frame/src/main.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/records/frame
    expect: ok
solution: |
  cd /home/learner/lab/records/frame
  cat > src/main.rs <<'RS'
  struct Frame {
      width: u32,
      height: u32,
  }

  fn main() {
      let frame = Frame {
          width: 30,
          height: 50,
      };

      println!("The perimeter is {} pixels.", perimeter(&frame));
      println!("The frame is {} by {}.", frame.width, frame.height);
  }

  fn perimeter(frame: &Frame) -> u32 {
      2 * (frame.width + frame.height)
  }
  RS
  cargo run
```

```task
id: derive-debug
title: Derive Debug
goal: |
  `~/lab/records/panel` prints a `Panel` with `{}` and fails with E0277. Derive `Debug` for it and print it with the pretty `Debug` format, one field per line.
hints:
  - "`{}` needs `Display`. Which placeholder uses `Debug`, one field per line?"
  - "`#[derive(Debug)]` goes on the line above `struct Panel`, and the placeholder is `{panel:#?}`."
folder: /home/learner/lab/records/panel
setup: |
  @include shared/rectangles.sh
checks:
  - name: cargo run pretty-prints the panel
    run: sy-run /home/learner/lab/records/panel
    expect: |
      Panel {
          title: "logs",
          size: (
              80,
              24,
          ),
          visible: true,
      }
  - name: Panel derives Debug
    run: grep -c -F 'derive(Debug)' /home/learner/lab/records/panel/src/main.rs
    match: '^[1-9]'
solution: |
  cd /home/learner/lab/records/panel
  sed -i '1i #[derive(Debug)]' src/main.rs
  sed -i 's/println!("{panel}");/println!("{panel:#?}");/' src/main.rs
  cargo run
```

```task
id: borrow-for-dbg
title: Borrow for dbg!
goal: |
  `~/lab/records/probe` passes `rect` to `dbg!` and then fails with E0382 on the next line. Keep the `dbg!` call printing the rectangle and make the program compile, so stdout shows `area 1500`. Then wrap `10 * scale` in `dbg!` too, so stderr also shows the width as it is worked out.
hints:
  - "`dbg!` takes ownership of its argument. Give it a reference, or take the value back with `let rect = dbg!(rect);`."
  - "`width: dbg!(10 * scale),` prints `10 * scale = 30` and still sets the width to 30."
folder: /home/learner/lab/records/probe
setup: |
  @include shared/rectangles.sh
checks:
  - name: cargo run prints the area on stdout
    run: sy-run /home/learner/lab/records/probe
    expect: area 1500
  - name: dbg! prints the rectangle on stderr
    run: cd /home/learner/lab/records/probe && cargo run -q 2>&1 >/dev/null | grep -c -E '^.src/main.rs:[0-9]+:[0-9]+. &?rect = Rectangle'
    match: '^[1-9]'
  - name: dbg! prints the width as it is worked out
    run: cd /home/learner/lab/records/probe && cargo run -q 2>&1 >/dev/null | grep -c -F '10 * scale = 30'
    match: '^[1-9]'
solution: |
  cd /home/learner/lab/records/probe
  sed -i 's/        width: 10 \* scale,/        width: dbg!(10 * scale),/; s/    dbg!(rect);/    dbg!(\&rect);/' src/main.rs
  cargo run
```
