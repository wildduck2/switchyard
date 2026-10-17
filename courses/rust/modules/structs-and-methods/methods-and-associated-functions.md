---
id: methods-and-associated-functions
title: Methods and associated functions
summary: "Move functions into an `impl` block and they become methods, called with a dot on an instance. Choose the receiver, `&self`, `&mut self` or `self`, for what the method does with the instance, let automatic referencing add the `&` at the call, and write associated functions such as constructors, called with `::`. Split an `impl` into several blocks, and read the errors for a wrong receiver, a missing method and an `impl` on a type from another crate."
minutes: 40
objectives:
  - Define methods in an `impl` block, and say what `self`, `&self`, `&mut self` and `Self` mean
  - Choose a method's receiver from what it does to the instance, and read E0596, E0594 and E0382 when the receiver and the call do not agree
  - Call methods with automatic referencing and as plain functions, `Rectangle::area(&rect)`
  - Write associated functions and constants, call them with `::`, split an `impl` into several blocks, and read E0599, E0592 and E0116
sources:
  - title: The Rust Programming Language, Method Syntax
    url: https://doc.rust-lang.org/book/ch05-03-method-syntax.html
  - title: The Rust Reference, Implementations
    url: https://doc.rust-lang.org/reference/items/implementations.html
resources:
  - title: Clippy lint wrong_self_convention
    url: https://rust-lang.github.io/rust-clippy/master/index.html#wrong_self_convention
    kind: reference
    note: The table of method-name prefixes, `as_`, `from_`, `into_`, `is_`, `to_`, and the receiver each one usually takes.
  - title: Rust API Guidelines, Naming
    url: https://rust-lang.github.io/api-guidelines/naming.html
    kind: reference
    note: C-CONV and C-CTOR, the conventions for conversion methods and for constructors named `new`.
---

## From a function to a method

`area` in the `rectangles` package is a function that takes a `&Rectangle`. Move it into an `impl` block, and it becomes a **method** of `Rectangle`:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

impl Rectangle {
    fn area(&self) -> u32 {
        self.width * self.height
    }
}

fn main() {
    let rect1 = Rectangle {
        width: 30,
        height: 50,
    };

    println!(
        "The area of the rectangle is {} square pixels.",
        rect1.area()
    );
}
$ cargo run -q
The area of the rectangle is 1500 square pixels.
```

The Book: "Everything within this `impl` block will be associated with the `Rectangle` type." The parameter `rectangle: &Rectangle` became `&self`, and the call `area(&rect1)` became `rect1.area()`.

- `Self`, with a capital S, is the type the `impl` block is for. The Book: "Within an `impl` block, the type `Self` is an alias for the type that the `impl` block is for." Here `Self` is `Rectangle`.
- `self`, lowercase, is the first parameter of every method: the instance the method is called on. The Book: "The `&self` is actually short for `self: &Self`." `area` borrows the instance, as the function borrowed its `&Rectangle`.
- Inside the method, `self.width` reads a field through that reference.

The Book on why: "The main reason for using methods instead of functions, in addition to providing method syntax and not having to repeat the type of `self` in every method's signature, is for organization." Everything a `Rectangle` can do is in its `impl` blocks, and a reader looks there.

## Calling a method

`rect1.area()` passes `&rect1`, though the call has no `&`. Five calls of the same method:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

impl Rectangle {
    fn area(&self) -> u32 {
        self.width * self.height
    }
}

fn main() {
    let rect1 = Rectangle {
        width: 30,
        height: 50,
    };
    let r = &rect1;
    let rr = &r;

    println!("rect1.area()             {}", rect1.area());
    println!("Rectangle::area(&rect1)  {}", Rectangle::area(&rect1));
    println!("(&rect1).area()          {}", (&rect1).area());
    println!("r.area()                 {}", r.area());
    println!("rr.area()                {}", rr.area());
}
$ cargo run -q
rect1.area()             1500
Rectangle::area(&rect1)  1500
(&rect1).area()          1500
r.area()                 1500
rr.area()                1500
```

- `Rectangle::area(&rect1)` calls the method as a plain function, the type's name, `::`, and the instance as the first argument. A method is a function whose first parameter is `self`, and the dot is a shorter way to call it.
- `rect1.area()` is the same call. The compiler added the `&`.
- `r.area()` and `rr.area()` work through one and two references. The compiler followed them with `*` until it reached a `Rectangle`.

The Book calls this **automatic referencing and dereferencing**: "When you call a method with `object.something()`, Rust automatically adds in `&`, `&mut`, or `*` so that `object` matches the signature of the method." It replaces C and C++'s `->` operator: "Rust doesn't have an equivalent to the `->` operator". "This automatic referencing behavior works because methods have a clear receiver—the type of `self`. Given the receiver and name of a method, Rust can figure out definitively whether the method is reading (`&self`), mutating (`&mut self`), or consuming (`self`)."

## A method with a field's name

A method can have the same name as a field:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

impl Rectangle {
    fn width(&self) -> bool {
        self.width > 0
    }
}

fn main() {
    let rect1 = Rectangle {
        width: 30,
        height: 50,
    };

    if rect1.width() {
        println!("The rectangle has a nonzero width; it is {}", rect1.width);
    }
    println!("and it is {} high", rect1.height);
}
$ cargo run -q
The rectangle has a nonzero width; it is 30
and it is 50 high
```

`rect1.width()` with parentheses calls the method, which returns a `bool`. `rect1.width` without them reads the field, a `u32`. The Book: "Often, but not always, when we give a method the same name as a field we want it to only return the value in the field and do nothing else. Methods like this are called getters, and Rust does not implement them automatically for struct fields as some other languages do." Getters matter once a field is private, which is how a struct keeps its fields consistent.

## More parameters

Parameters after `self` work as in any function. The Book's `can_hold` takes a second `Rectangle` and says whether it fits inside the first:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

impl Rectangle {
    fn area(&self) -> u32 {
        self.width * self.height
    }

    fn can_hold(&self, other: &Rectangle) -> bool {
        self.width > other.width && self.height > other.height
    }
}

fn main() {
    let rect1 = Rectangle {
        width: 30,
        height: 50,
    };
    let rect2 = Rectangle {
        width: 10,
        height: 40,
    };
    let rect3 = Rectangle {
        width: 60,
        height: 45,
    };

    println!("Can rect1 hold rect2? {}", rect1.can_hold(&rect2));
    println!("Can rect1 hold rect3? {}", rect1.can_hold(&rect3));
    println!("rect1 covers {}, rect2 {}", rect1.area(), rect2.area());
    println!("{rect3:?}");
}
$ cargo run -q
Can rect1 hold rect2? true
Can rect1 hold rect3? false
rect1 covers 1500, rect2 400
Rectangle { width: 60, height: 45 }
```

`rect1.can_hold(&rect2)` borrows both: `rect1` through the receiver, added by the compiler, and `rect2` through the argument, written by hand. Only the receiver gets automatic referencing; other arguments are passed exactly as written.

## Three receivers

The Book: "Methods can take ownership of `self`, borrow `self` immutably, as we've done here, or borrow `self` mutably, just as they can any other parameter." One `impl` with all three:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

impl Rectangle {
    fn area(&self) -> u32 {
        self.width * self.height
    }

    fn scale(&mut self, factor: u32) {
        self.width *= factor;
        self.height *= factor;
    }

    fn into_square(self) -> Rectangle {
        let side = self.width.max(self.height);
        Rectangle {
            width: side,
            height: side,
        }
    }
}

fn main() {
    let mut rect = Rectangle {
        width: 30,
        height: 50,
    };
    println!("{rect:?}, area {}", rect.area());

    rect.scale(2);
    println!("{rect:?}, area {}", rect.area());

    let square = rect.into_square();
    println!("{square:?}, area {}", square.area());
}
$ cargo run -q
Rectangle { width: 30, height: 50 }, area 1500
Rectangle { width: 60, height: 100 }, area 6000
Rectangle { width: 100, height: 100 }, area 10000
```

```diagram method-receivers
What each receiver asks of the caller. `rect.area()` and `rect.scale(2)` borrow `rect` and give it back; `rect.into_square()` moves it into the method.
```

| Receiver | Short for | The method may | The caller |
| --- | --- | --- | --- |
| `&self` | `self: &Self` | read the fields | keeps the value and can use it after the call |
| `&mut self` | `self: &mut Self` | read and change the fields | needs a `let mut` binding, and keeps the value |
| `self` | `self: Self` | do anything: it owns the value | loses the value, unless the method returns it |

The Book on the last one: "Having a method that takes ownership of the instance by using just `self` as the first parameter is rare; this technique is usually used when the method transforms `self` into something else and you want to prevent the caller from using the original instance after the transformation." `into_square` turns a rectangle into a square, and the old rectangle is gone.

A receiver is a promise the call must keep. Call `scale`, which takes `&mut self`, on a binding without `mut`:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

impl Rectangle {
    fn scale(&mut self, factor: u32) {
        self.width *= factor;
        self.height *= factor;
    }
}

fn main() {
    let rect = Rectangle {
        width: 30,
        height: 50,
    };
    rect.scale(2);
    println!("{rect:?}");
}
$ cargo build
   Compiling rectangles v0.1.0 (/home/learner/lab/rectangles)
error[E0596]: cannot borrow `rect` as mutable, as it is not declared as mutable
  --> src/main.rs:19:5
   |
19 |     rect.scale(2);
   |     ^^^^ cannot borrow as mutable
   |
help: consider changing this to be mutable
   |
15 |     let mut rect = Rectangle {
   |         +++

For more information about this error, try `rustc --explain E0596`.
error: could not compile `rectangles` (bin "rectangles") due to 1 previous error
```

[E0596](https://doc.rust-lang.org/error_codes/E0596.html): "cannot borrow `rect` as mutable, as it is not declared as mutable". The call would have to make a `&mut rect`, and an immutable binding cannot lend one. The same happens through a shared reference:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

impl Rectangle {
    fn scale(&mut self, factor: u32) {
        self.width *= factor;
        self.height *= factor;
    }
}

fn double(rect: &Rectangle) {
    rect.scale(2);
}

fn main() {
    let mut rect = Rectangle {
        width: 30,
        height: 50,
    };
    double(&rect);
    println!("{rect:?}");
}
$ cargo build
   Compiling rectangles v0.1.0 (/home/learner/lab/rectangles)
error[E0596]: cannot borrow `*rect` as mutable, as it is behind a `&` reference
  --> src/main.rs:15:5
   |
15 |     rect.scale(2);
   |     ^^^^ `rect` is a `&` reference, so it cannot be borrowed as mutable
   |
help: consider changing this to be a mutable reference
   |
14 | fn double(rect: &mut Rectangle) {
   |                  +++

warning: variable does not need to be mutable
  --> src/main.rs:19:9
   |
19 |     let mut rect = Rectangle {
   |         ----^^^^
   |         |
   |         help: remove this `mut`
   |
   = note: `#[warn(unused_mut)]` (part of `#[warn(unused)]`) on by default

For more information about this error, try `rustc --explain E0596`.
warning: `rectangles` (bin "rectangles") generated 1 warning
error: could not compile `rectangles` (bin "rectangles") due to 1 previous error; 1 warning emitted
```

"cannot borrow `*rect` as mutable, as it is behind a `&` reference": `double` holds a `&Rectangle`, and a `&mut` cannot be made from a `&`. The help line suggests `rect: &mut Rectangle`, and the warning shows a second sign: `main`'s `mut` is never used, since no `&mut rect` is ever made.

Use `rect` after a method that takes `self`:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

impl Rectangle {
    fn into_square(self) -> Rectangle {
        let side = self.width.max(self.height);
        Rectangle {
            width: side,
            height: side,
        }
    }
}

fn main() {
    let rect = Rectangle {
        width: 30,
        height: 50,
    };
    let square = rect.into_square();
    println!("{square:?} was {rect:?}");
}
$ cargo build
   Compiling rectangles v0.1.0 (/home/learner/lab/rectangles)
error[E0382]: borrow of moved value: `rect`
  --> src/main.rs:23:31
   |
18 |     let rect = Rectangle {
   |         ---- move occurs because `rect` has type `Rectangle`, which does not implement the `Copy` trait
...
22 |     let square = rect.into_square();
   |                       ------------- `rect` moved due to this method call
23 |     println!("{square:?} was {rect:?}");
   |                               ^^^^ value borrowed here after move
   |
note: `Rectangle::into_square` takes ownership of the receiver `self`, which moves `rect`
  --> src/main.rs:8:20
   |
 8 |     fn into_square(self) -> Rectangle {
   |                    ^^^^

For more information about this error, try `rustc --explain E0382`.
error: could not compile `rectangles` (bin "rectangles") due to 1 previous error
```

E0382, with a note that names the cause: "`Rectangle::into_square` takes ownership of the receiver `self`, which moves `rect`".

A method that takes `self` owns its instance, but the binding `self` is immutable unless it says otherwise:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

impl Rectangle {
    fn scale(self, factor: u32) -> Rectangle {
        self.width *= factor;
        self.height *= factor;
        self
    }
}

fn main() {
    let rect = Rectangle {
        width: 30,
        height: 50,
    };
    let bigger = rect.scale(2);
    println!("{bigger:?}");
}
$ cargo build
   Compiling rectangles v0.1.0 (/home/learner/lab/rectangles)
error[E0594]: cannot assign to `self.width`, as `self` is not declared as mutable
 --> src/main.rs:9:9
  |
9 |         self.width *= factor;
  |         ^^^^^^^^^^^^^^^^^^^^ cannot assign
  |
help: consider changing this to be mutable
  |
8 |     fn scale(mut self, factor: u32) -> Rectangle {
  |              +++

error[E0594]: cannot assign to `self.height`, as `self` is not declared as mutable
  --> src/main.rs:10:9
   |
10 |         self.height *= factor;
   |         ^^^^^^^^^^^^^^^^^^^^^ cannot assign
   |
help: consider changing this to be mutable
   |
 8 |     fn scale(mut self, factor: u32) -> Rectangle {
   |              +++

For more information about this error, try `rustc --explain E0594`.
error: could not compile `rectangles` (bin "rectangles") due to 2 previous errors
```

[E0594](https://doc.rust-lang.org/error_codes/E0594.html) for each assignment, with the fix `mut self`: a mutable binding of the owned value, as `mut` on any parameter. `mut self` and `&mut self` are different things. `mut self` takes ownership and allows changes to the method's own copy of the binding; `&mut self` borrows the caller's value and changes it in place.

## Associated functions

The Book: "All functions defined within an `impl` block are called associated functions because they're associated with the type named after the `impl`. We can define associated functions that don't have `self` as their first parameter (and thus are not methods) because they don't need an instance of the type to work with." A constructor is one:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

impl Rectangle {
    fn square(size: u32) -> Self {
        Self {
            width: size,
            height: size,
        }
    }

    fn area(&self) -> u32 {
        self.width * self.height
    }
}

fn main() {
    let sq = Rectangle::square(3);
    println!("{sq:?}, area {}", sq.area());
    println!("chained: {}", Rectangle::square(4).area());
}
$ cargo run -q
Rectangle { width: 3, height: 3 }, area 9
chained: 16
```

`square` returns `Self`, a `Rectangle`, and builds it with `Self { … }`, the same as `Rectangle { … }`. It has no instance to be called on, so the call names the type: `Rectangle::square(3)`. The Book: "This function is namespaced by the struct: The `::` syntax is used for both associated functions and namespaces created by modules." `Rectangle::square(4).area()` calls a method on the value the function returns.

With a dot, the compiler explains the difference:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

impl Rectangle {
    fn square(size: u32) -> Self {
        Self {
            width: size,
            height: size,
        }
    }
}

fn main() {
    let rect = Rectangle {
        width: 30,
        height: 50,
    };
    let sq = rect.square(3);
    println!("{sq:?} {rect:?}");
}
$ cargo build
   Compiling rectangles v0.1.0 (/home/learner/lab/rectangles)
error[E0599]: no method named `square` found for struct `Rectangle` in the current scope
  --> src/main.rs:21:19
   |
 2 | struct Rectangle {
   | ---------------- method `square` not found for this struct
...
21 |     let sq = rect.square(3);
   |                   ^^^^^^ this is an associated function, not a method
   |
   = note: found the following associated functions; to be used as methods, functions must have a `self` parameter
note: the candidate is defined in an impl for the type `Rectangle`
  --> src/main.rs:8:5
   |
 8 |     fn square(size: u32) -> Self {
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^
help: use associated function syntax instead
   |
21 -     let sq = rect.square(3);
21 +     let sq = Rectangle::square(3);
   |

For more information about this error, try `rustc --explain E0599`.
error: could not compile `rectangles` (bin "rectangles") due to 1 previous error
```

[E0599](https://doc.rust-lang.org/error_codes/E0599.html): "no method named `square` found", "this is an associated function, not a method", and the note "to be used as methods, functions must have a `self` parameter". The help line rewrites the call as `Rectangle::square(3)`.

Constructors are usually called `new`. The Book: "These are often called `new`, but `new` isn't a special name and isn't built into the language." Rust has no constructor syntax: any associated function that returns `Self` is one, and a type can have several, such as `square` and `new`. An `impl` block can also hold **associated constants**. The Reference: "Inherent implementations can contain associated functions (including methods) and associated constants."

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

impl Rectangle {
    const MAX_SIDE: u32 = 1000;

    fn new(width: u32, height: u32) -> Self {
        Self {
            width: width.min(Self::MAX_SIDE),
            height: height.min(Self::MAX_SIDE),
        }
    }
}

fn main() {
    let small = Rectangle::new(30, 50);
    let huge = Rectangle::new(5000, 20);
    println!("{small:?}, {} wide", small.width);
    println!(
        "{huge:?}, {} high, sides up to {}",
        huge.height,
        Rectangle::MAX_SIDE
    );
}
$ cargo run -q
Rectangle { width: 30, height: 50 }, 30 wide
Rectangle { width: 1000, height: 20 }, 20 high, sides up to 1000
```

`const MAX_SIDE: u32 = 1000;` belongs to `Rectangle`: inside the `impl` it is `Self::MAX_SIDE`, outside it `Rectangle::MAX_SIDE`. `new` uses it to cap each side, so `Rectangle::new(5000, 20)` is 1000 wide. A constructor is the one place every instance passes through, which makes it the place to enforce rules like this one.

A method that does not exist is E0599 too, with a shorter message:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

impl Rectangle {
    fn area(&self) -> u32 {
        self.width * self.height
    }
}

fn main() {
    let rect = Rectangle {
        width: 30,
        height: 50,
    };
    println!("{} {}", rect.area(), rect.perimeter());
}
$ cargo build
   Compiling rectangles v0.1.0 (/home/learner/lab/rectangles)
error[E0599]: no method named `perimeter` found for struct `Rectangle` in the current scope
  --> src/main.rs:18:41
   |
 2 | struct Rectangle {
   | ---------------- method `perimeter` not found for this struct
...
18 |     println!("{} {}", rect.area(), rect.perimeter());
   |                                         ^^^^^^^^^ method not found in `Rectangle`

For more information about this error, try `rustc --explain E0599`.
error: could not compile `rectangles` (bin "rectangles") due to 1 previous error
```

"method not found in `Rectangle`": no `impl` block for `Rectangle` defines `perimeter`.

## Several `impl` blocks

The Book: "Each struct is allowed to have multiple `impl` blocks." Two blocks work as one:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

impl Rectangle {
    fn area(&self) -> u32 {
        self.width * self.height
    }
}

impl Rectangle {
    fn can_hold(&self, other: &Rectangle) -> bool {
        self.width > other.width && self.height > other.height
    }
}

fn main() {
    let rect1 = Rectangle {
        width: 30,
        height: 50,
    };
    let rect2 = Rectangle {
        width: 10,
        height: 40,
    };
    println!("{} {}", rect1.area(), rect1.can_hold(&rect2));
    println!("{rect2:?}");
}
$ cargo run -q
1500 true
Rectangle { width: 10, height: 40 }
```

Every block adds to the same set of names, so a name can be defined only once across all of them:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

impl Rectangle {
    fn area(&self) -> u32 {
        self.width * self.height
    }
}

impl Rectangle {
    fn area(&self) -> u64 {
        self.width as u64 * self.height as u64
    }
}

fn main() {
    let rect1 = Rectangle {
        width: 30,
        height: 50,
    };
    println!("{}", rect1.area());
}
$ cargo build
   Compiling rectangles v0.1.0 (/home/learner/lab/rectangles)
error[E0592]: duplicate definitions with name `area`
  --> src/main.rs:8:5
   |
 8 |     fn area(&self) -> u32 {
   |     ^^^^^^^^^^^^^^^^^^^^^ duplicate definitions for `area`
...
14 |     fn area(&self) -> u64 {
   |     --------------------- other definition for `area`

error[E0034]: multiple applicable items in scope
  --> src/main.rs:24:26
   |
24 |     println!("{}", rect1.area());
   |                          ^^^^ multiple `area` found
   |
note: candidate #1 is defined in an impl for the type `Rectangle`
  --> src/main.rs:8:5
   |
 8 |     fn area(&self) -> u32 {
   |     ^^^^^^^^^^^^^^^^^^^^^
note: candidate #2 is defined in an impl for the type `Rectangle`
  --> src/main.rs:14:5
   |
14 |     fn area(&self) -> u64 {
   |     ^^^^^^^^^^^^^^^^^^^^^

Some errors have detailed explanations: E0034, E0592.
For more information about an error, try `rustc --explain E0034`.
error: could not compile `rectangles` (bin "rectangles") due to 2 previous errors
```

[E0592](https://doc.rust-lang.org/error_codes/E0592.html), "duplicate definitions with name `area`", even with a different return type: methods are found by name alone. The call then fails too, [E0034](https://doc.rust-lang.org/error_codes/E0034.html), "multiple applicable items in scope". Several blocks are useful with generics and traits, in [[generics-and-traits]].

## Only for your own types

An `impl` block like these, without a trait, is an **inherent implementation**. Try one for `String`:

```console runnable
$ cat src/main.rs
impl String {
    fn shout(&self) -> String {
        self.to_uppercase()
    }
}

fn main() {
    println!("{}", String::from("hi").shout());
}
$ cargo build
   Compiling rectangles v0.1.0 (/home/learner/lab/rectangles)
error[E0116]: cannot define inherent `impl` for a type outside of the crate where the type is defined
 --> src/main.rs:1:1
  |
1 | impl String {
  | ^^^^^^^^^^^ impl for type defined outside of crate
  |
  = help: consider defining a trait and implementing it for the type or using a newtype wrapper like `struct MyType(ExternalType);` and implement it
  = note: for more details about the orphan rules, see <https://doc.rust-lang.org/reference/items/implementations.html?highlight=orphan#orphan-rules>

error[E0599]: no method named `shout` found for struct `String` in the current scope
 --> src/main.rs:8:39
  |
8 |     println!("{}", String::from("hi").shout());
  |                                       ^^^^^ method not found in `String`

Some errors have detailed explanations: E0116, E0599.
For more information about an error, try `rustc --explain E0116`.
error: could not compile `rectangles` (bin "rectangles") due to 2 previous errors
```

[E0116](https://doc.rust-lang.org/error_codes/E0116.html): "cannot define inherent `impl` for a type outside of the crate where the type is defined". The Reference: "An implementing type must be defined within the same crate as the original type definition." `String` belongs to the standard library, so only the standard library can add inherent methods to it; otherwise two crates could each add a `shout` and clash. The help line names the two ways around it: a trait, in [[generics-and-traits]], or a newtype that wraps the `String`.

## Names that promise a receiver

A method's name tells callers what to expect, by convention. [[ownership]] covered the API Guidelines' C-CONV prefixes: `as_` is a free view of a borrowed value, `to_` an expensive conversion of a borrowed value, and `into_` consumes `self`. Clippy checks names against receivers with `wrong_self_convention`:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
struct Rectangle {
    width: u32,
    height: u32,
}

impl Rectangle {
    fn into_square(&self) -> Rectangle {
        let side = self.width.max(self.height);
        Rectangle {
            width: side,
            height: side,
        }
    }
}

fn main() {
    let rect = Rectangle {
        width: 30,
        height: 50,
    };
    let square = rect.into_square();
    println!("{square:?} was {rect:?}");
}
$ cargo clippy -q
warning: methods called `into_*` usually take `self` by value
 --> src/main.rs:8:20
  |
8 |     fn into_square(&self) -> Rectangle {
  |                    ^^^^^
  |
  = help: consider choosing a less ambiguous name
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#wrong_self_convention
  = note: `#[warn(clippy::wrong_self_convention)]` on by default
```

"methods called `into_*` usually take `self` by value": an `into_square` that borrows promises a move it does not do, and its caller keeps a `rect` they might expect to be gone. Either take `self`, or give the method a name that matches a borrow, such as `to_square`.

## Check yourself

```quiz
id: receiver-to-change
question: "A method changes a struct's fields, and the caller goes on using the struct after the call. Which receiver does it take?"
options:
  - text: "`&mut self`"
    correct: true
  - text: "`self`"
    why: "`self` moves the struct into the method. The caller cannot use it afterwards unless the method returns it."
  - text: "`&self`"
    why: "A shared borrow cannot change the fields. Assigning through it is an error."
explain: "`&mut self` borrows the caller's value mutably and gives it back. The caller's binding must be `let mut`, or the call is E0596."
```

```quiz
id: auto-ref
question: "`rect` is a `Rectangle`, and `area` takes `&self`. What does `rect.area()` pass to `area`?"
options:
  - text: "`&rect`, added by automatic referencing"
    correct: true
  - text: "A copy of `rect`"
    why: "`Rectangle` is not `Copy`, and `&self` asks for a reference, not a value."
  - text: "`rect` itself, moved into the method"
    why: "Only a `self` receiver moves. For `&self` the compiler borrows."
explain: "`rect.area()` is `Rectangle::area(&rect)`. The compiler adds `&`, `&mut` or `*` to the receiver to match the method's signature."
```

```quiz
id: call-associated
question: "`impl Rectangle` has `fn square(size: u32) -> Self`. How is it called?"
options:
  - text: "`Rectangle::square(3)`"
    correct: true
  - text: "`rect.square(3)`"
    why: "`square` has no `self` parameter, so it is not a method: E0599, \"this is an associated function, not a method\"."
  - text: "`Rectangle.square(3)`"
    why: "A dot needs a value on its left. A type's associated items are reached with `::`."
explain: "Associated functions without `self` are namespaced by the type: `Rectangle::square`, `String::from`, `Vec::new`."
```

```quiz
id: after-into
question: "`fn into_square(self) -> Rectangle` is called as `let sq = rect.into_square();`. What can `main` do with `rect` afterwards?"
options:
  - text: "Nothing: `rect` was moved into the method"
    correct: true
  - text: "Read it: the method only borrowed it"
    why: "The receiver is `self`, by value. The compiler's note says it: \"takes ownership of the receiver `self`, which moves `rect`\"."
  - text: "Use it, as long as it was declared `let mut rect`"
    why: "`mut` allows changing a value you still own. It does not undo a move."
explain: "A `self` method consumes its instance. Assign a new value to `rect`, or keep using what the method returned, `sq`."
```

```quiz
id: inherent-elsewhere
question: "Why does `impl String { fn shout(&self) -> String { … } }` fail with E0116?"
options:
  - text: "An inherent `impl` must be in the crate that defines the type, and `String` is defined in the standard library"
    correct: true
  - text: "`String` already has a method named `shout`"
    why: "It has none. The error is about where the `impl` is, whatever it contains."
  - text: "An `impl` block can only return the type it is for"
    why: "Methods can return anything. `area` returns a `u32`."
explain: "Only `String`'s own crate can add inherent methods to it. Elsewhere, add methods through a trait, or wrap the `String` in a newtype of your own."
```

```quiz
id: field-and-method-one-name
question: "A `Rectangle` has a field `width` and a method `width`. What tells them apart, and why is that allowed?"
options:
  - text: "The parentheses: `rect.width()` calls the method and `rect.width` reads the field — Rust does not generate getters, so a getter named after its field is the convention"
    correct: true
  - text: "Nothing: the method shadows the field, which is why the compiler warns"
    correct: false
  - text: "The types: the compiler picks whichever fits the surrounding expression"
    correct: false
  - text: "It is not allowed; a method may not take a field's name"
    correct: false
explain: "The pair matters once the field is private: the getter is then the only way to read it, and naming it after the field is what makes the call read like a field access."
```

```command
id: clippy-quiet
question: Run Clippy on the package in the current folder, without Cargo's progress lines.
accept: [cargo clippy -q, cargo clippy --quiet]
pattern: '^cargo clippy (-q|--quiet)$'
placeholder: cargo clippy …
```

## Practice

```task
id: fix-the-receivers
title: Fix the receivers
goal: |
  `~/lab/records/counter` has a `Counter` whose methods all take `self`, and `main` fails with E0594 and E0382. Change only the two receivers, of `increment` and `get`, so that the program prints `count 2` and then `count 3`, with Clippy clean.
hints:
  - "`increment` changes the count, and `main` uses the counter again afterwards. Which receiver changes a value and gives it back?"
  - "`get` only reads. `mut self` would not help either method: the counter would still move into each call."
folder: /home/learner/lab/records/counter
setup: |
  @include shared/methods.sh
checks:
  - name: cargo run prints both counts
    run: sy-run /home/learner/lab/records/counter
    expect: |
      count 2
      count 3
  - name: increment borrows mutably
    run: grep -c -F 'fn increment(&mut self)' /home/learner/lab/records/counter/src/main.rs
    match: '^[1-9]'
  - name: get borrows
    run: grep -c -F 'fn get(&self)' /home/learner/lab/records/counter/src/main.rs
    match: '^[1-9]'
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/records/counter
    expect: ok
solution: |
  cd /home/learner/lab/records/counter
  sed -i 's/fn increment(self)/fn increment(\&mut self)/; s/fn get(self)/fn get(\&self)/' src/main.rs
  cargo run
```

```task
id: square-and-can-hold
title: A constructor and a method
goal: |
  `~/lab/records/fit` calls `Rectangle::square(20)` and `rect1.can_hold(…)`, and neither exists yet (E0599). Add both to the `impl` block: `square` makes a rectangle with both sides `size`, and `can_hold` is true when the other rectangle is strictly narrower and strictly lower than `self`. Leave `main` as it is.
hints:
  - "`square` has no instance to work on, so it takes no `self`: `fn square(size: u32) -> Self`."
  - "`can_hold` reads two rectangles and changes neither: `fn can_hold(&self, other: &Rectangle) -> bool`."
folder: /home/learner/lab/records/fit
setup: |
  @include shared/methods.sh
checks:
  - name: cargo run prints three answers and the square
    run: sy-run /home/learner/lab/records/fit
    expect: |
      Can rect1 hold rect2? true
      Can rect1 hold rect3? false
      Can rect1 hold sq? true
      sq is Rectangle { width: 20, height: 20 }, area 400
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/records/fit
    expect: ok
solution: |
  cd /home/learner/lab/records/fit
  cat > src/main.rs <<'RS'
  #[derive(Debug)]
  struct Rectangle {
      width: u32,
      height: u32,
  }

  impl Rectangle {
      fn area(&self) -> u32 {
          self.width * self.height
      }

      fn square(size: u32) -> Self {
          Self {
              width: size,
              height: size,
          }
      }

      fn can_hold(&self, other: &Rectangle) -> bool {
          self.width > other.width && self.height > other.height
      }
  }

  fn main() {
      let rect1 = Rectangle {
          width: 30,
          height: 50,
      };
      let rect2 = Rectangle {
          width: 10,
          height: 40,
      };
      let rect3 = Rectangle {
          width: 60,
          height: 45,
      };
      let sq = Rectangle::square(20);

      println!("Can rect1 hold rect2? {}", rect1.can_hold(&rect2));
      println!("Can rect1 hold rect3? {}", rect1.can_hold(&rect3));
      println!("Can rect1 hold sq? {}", rect1.can_hold(&sq));
      println!("sq is {sq:?}, area {}", sq.area());
  }
  RS
  cargo run
```

```task
id: take-self
title: Into means take self
goal: |
  `~/lab/records/ticket` has an `into_title` method that borrows the ticket and clones its title, and Clippy flags it with `wrong_self_convention`. Make `into_title` take ownership of the ticket and hand back its title without cloning, so the program prints the same two lines with Clippy clean.
hints:
  - "A method named `into_…` takes `self` by value. What does that allow the method to do with `self.title`?"
  - "A method that owns `self` can move a field out of it: `self.title` with no `.clone()`."
folder: /home/learner/lab/records/ticket
setup: |
  @include shared/methods.sh
checks:
  - name: cargo run prints the summary and the title
    run: sy-run /home/learner/lab/records/ticket
    expect: |
      #7: Fix the login page
      Fix the login page
  - name: nothing is cloned
    run: grep -c -F '.clone()' /home/learner/lab/records/ticket/src/main.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/records/ticket
    expect: ok
solution: |
  cd /home/learner/lab/records/ticket
  sed -i 's/fn into_title(&self) -> String {/fn into_title(self) -> String {/; s/        self.title.clone()/        self.title/' src/main.rs
  cargo clippy
  cargo run
```
