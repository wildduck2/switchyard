---
id: dyn-compatibility
title: "dyn compatibility"
summary: "Not every trait can be a trait object. `Clone` can't, and neither can a trait with a method that returns `Self`, takes a type parameter, has no `self`, or returns `impl Trait`, nor one with a constant. This lesson breaks a `Shape` trait each of those ways and reads E0038 for each, then fixes each: `where Self: Sized` takes a method off the vtable, which `rust-gdb` shows, `&mut dyn Write` replaces a type parameter, `self: Box<Self>` replaces `self`, `?Sized` lets a generic function take a `dyn Shape`, and a `box_clone` method makes a `Vec<Box<dyn Shape>>` cloneable after all."
minutes: 55
objectives:
  - "Read E0038 and name the rule a trait breaks"
  - "Keep a method out of the vtable with `where Self: Sized`, and say where it can still be called"
  - "Replace a type parameter, an associated function, a constant or an `impl Trait` return with something a vtable can hold"
  - "Call a method that consumes its value on a `Box<dyn Trait>`, through `self: Box<Self>`"
  - "Pass a trait object to a generic function with `?Sized`"
  - "Clone a `Vec<Box<dyn Trait>>` with a `box_clone` method"
sources:
  - title: The Rust Programming Language, 18.2 Using Trait Objects to Abstract over Shared Behavior
    url: https://doc.rust-lang.org/book/ch18-02-trait-objects.html
  - title: The Rust Reference, Traits, Dyn compatibility
    url: https://doc.rust-lang.org/reference/items/traits.html#dyn-compatibility
  - title: Rust error codes, E0038
    url: https://doc.rust-lang.org/error_codes/E0038.html
  - title: Rust error codes, E0161
    url: https://doc.rust-lang.org/error_codes/E0161.html
  - title: Rust error codes, E0277
    url: https://doc.rust-lang.org/error_codes/E0277.html
  - title: Rust error codes, E0599
    url: https://doc.rust-lang.org/error_codes/E0599.html
  - title: The standard library, Sized
    url: https://doc.rust-lang.org/std/marker/trait.Sized.html
  - title: The standard library, Iterator
    url: https://doc.rust-lang.org/std/iter/trait.Iterator.html
resources:
  - title: RFC 255, object safety
    url: https://rust-lang.github.io/rfcs/0255-object-safety.html
    kind: article
    note: "Where the rules come from, in 2014, under their old name: \"Restrict which traits can be used to make trait objects.\" Before it, any trait made a trait object, and only the methods that couldn't be called on one were refused. Its motivation is the same as E0038's today: a trait object should be usable where its trait is expected."
  - title: The dyn-clone crate
    url: https://docs.rs/dyn-clone/latest/dyn_clone/
    kind: docs
    note: "The `box_clone` of this lesson, as a library: a `DynClone` supertrait, \"implemented by any type that implements std::clone::Clone\", and a macro that writes `impl Clone for Box<dyn MyTrait>`."
---

## Which traits can be trait objects

At the end of its section on trait objects, the Book says there are "rules about where you can and cannot use dynamic dispatch, called dyn compatibility. Those rules are beyond the scope of this discussion, but you can read more about them in the reference." This lesson is about those rules.

The Reference: "A dyn-compatible trait can be the base trait of a trait object." E0038's page names the two things about trait objects the rules come from:

- "Trait object types are dynamically sized types (DSTs), and trait objects of these types can only be accessed through pointers, such as `&dyn Trait` or `Box<dyn Trait>`. The size of such a pointer is known, but the size of the `dyn Trait` object pointed-to by the pointer is opaque to code working with it".
- "The pointer used to access a trait object is paired with an extra pointer to a “virtual method table” or “vtable”, which is used to implement dynamic dispatch to the object’s implementations of the trait’s methods."

Every rule keeps a trait object's methods callable without knowing the value's size or type, through one vtable per type. The rules were called object safety until recently, and older posts and error messages use that name.

A binary package for this lesson:

```console runnable
$ cargo new canvas
    Creating binary (application) `canvas` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

`cargo new canvas` without `--lib` makes a binary package, with `src/main.rs`. Every program in this lesson is that one file. A `Shape` trait, two shapes and a `main` that draws them through `Box<dyn Shape>`, as in the last lesson:

```console runnable
$ cat src/main.rs
use std::f64::consts::PI;

#[derive(Clone)]
struct Circle {
    radius: f64,
}

#[derive(Clone)]
struct Square {
    side: f64,
}

trait Shape {
    fn name(&self) -> String;
    fn area(&self) -> f64;
}

impl Shape for Circle {
    fn name(&self) -> String {
        String::from("circle")
    }

    fn area(&self) -> f64 {
        PI * self.radius * self.radius
    }
}

impl Shape for Square {
    fn name(&self) -> String {
        String::from("square")
    }

    fn area(&self) -> f64 {
        self.side * self.side
    }
}

fn main() {
    let shapes: Vec<Box<dyn Shape>> = vec![
        Box::new(Circle { radius: 1.0 }),
        Box::new(Square { side: 2.0 }),
    ];
    for shape in &shapes {
        println!("{}: {:.2}", shape.name(), shape.area());
    }
}
$ cargo run -q
circle: 3.14
square: 4.00
```

- `use std::f64::consts::PI` brings in π as an `f64`.
- `#[derive(Clone)]` on `Circle` and `Square` implements `Clone` for both. Nothing uses it yet.
- `{:.2}` prints a float with two decimals: `3.14` for the circle of radius 1, `4.00` for the square of side 2.

## Cloning a list of trait objects

A `Vec` of shapes, copied with `clone`, which both shapes implement:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let shapes: Vec<Box<dyn Shape>> = vec![
        Box::new(Circle { radius: 1.0 }),
        Box::new(Square { side: 2.0 }),
    ];
    let copy: Vec<Box<dyn Shape>> = shapes.clone();
    println!("{} shapes, {} copies", shapes.len(), copy.len());
}
$ cargo build -q
error[E0599]: the method `clone` exists for struct `Vec<Box<dyn Shape>>`, but its trait bounds were not satisfied
   --> src/main.rs:43:44
    |
 43 |       let copy: Vec<Box<dyn Shape>> = shapes.clone();
    |                                              ^^^^^ method cannot be called on `Vec<Box<dyn Shape>>` due to unsatisfied trait bounds
    |
   ::: /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/boxed.rs:236:1
    |
236 | / pub struct Box<
237 | |     T: ?Sized,
238 | |     #[unstable(feature = "allocator_api", issue = "32838")] A: Allocator = Global,
239 | | >(Unique<T>, A);
    | |_- doesn't satisfy `Box<dyn Shape>: Clone`
    |
   ::: /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/vec/mod.rs:436:1
    |
436 |   pub struct Vec<T, #[unstable(feature = "allocator_api", issue = "32838")] A: Allocator = Global> {
    |   ------------------------------------------------------------------------------------------------ doesn't satisfy `Vec<Box<dyn Shape>>: Clone`
    |
    = note: the following trait bounds were not satisfied:
            `Box<dyn Shape>: Clone`
            which is required by `Vec<Box<dyn Shape>>: Clone`

For more information about this error, try `rustc --explain E0599`.
error: could not compile `canvas` (bin "canvas") due to 1 previous error
```

`sed -n '/^fn main/,$p'` prints `main.rs` from the line that starts with `fn main` to the end. Above it, the file is the program as it was. The build fails with E0599, "the method `clone` exists for struct `Vec<Box<dyn Shape>>`, but its trait bounds were not satisfied". The error's page: "This error occurs when a method is used on a type which doesn’t implement it".

- `Vec<T>` implements `Clone` when `T` does, so the method exists, and the bounds are what's missing.
- The two `:::` blocks point into the standard library's source: at `Box`, which "doesn't satisfy `Box<dyn Shape>: Clone`", and at `Vec`, which "doesn't satisfy `Vec<Box<dyn Shape>>: Clone`". The `A: Allocator = Global` in both is a parameter for the memory allocator, unstable, which every `Box` and `Vec` in this course leaves at its default, `Global`.
- The note gives the chain: `` `Box<dyn Shape>: Clone` which is required by `Vec<Box<dyn Shape>>: Clone` ``. A `Box<T>` is `Clone` when `T` is, and cloning it clones the value into a new allocation. So `dyn Shape` would have to be `Clone`.

## `Clone` as a supertrait: E0038

`trait Shape: Clone` requires every `Shape` to implement `Clone`, as a supertrait does in [[generics-and-traits]]. `Circle` and `Square` do:

```console runnable
$ sed -n '/^trait Shape/,/^}/p' src/main.rs
trait Shape: Clone {
    fn name(&self) -> String;
    fn area(&self) -> f64;
}
$ cargo build -q
error[E0038]: the trait `Shape` is not dyn compatible
  --> src/main.rs:39:29
   |
39 |     let shapes: Vec<Box<dyn Shape>> = vec![
   |                             ^^^^^ `Shape` is not dyn compatible
   |
note: for a trait to be dyn compatible it needs to allow building a vtable
      for more information, visit <https://doc.rust-lang.org/reference/items/traits.html#dyn-compatibility>
  --> src/main.rs:13:14
   |
13 | trait Shape: Clone {
   |       -----  ^^^^^ ...because it requires `Self: Sized`
   |       |
   |       this trait is not dyn compatible...
   = help: the following types implement `Shape`:
             Circle
             Square
           consider defining an enum where each variant holds one of these types,
           implementing `Shape` for this new enum and using it instead

For more information about this error, try `rustc --explain E0038`.
error: could not compile `canvas` (bin "canvas") due to 1 previous error
```

E0038, "the trait `Shape` is not dyn compatible", at the `dyn Shape` in `main`.

- The note: "for a trait to be dyn compatible it needs to allow building a vtable", with a link to the Reference's rules.
- The labels under line 13: `Shape` is "this trait is not dyn compatible...", and `Clone` is "...because it requires `Self: Sized`".
- The help lists the types that implement `Shape`, and suggests what the last lesson's table offered for a fixed set of types: "consider defining an enum where each variant holds one of these types, implementing `Shape` for this new enum and using it instead".

`Clone` in the standard library's source:

```console runnable
$ grep -n -E '^pub const trait Clone|^    fn clone\(&self\) -> Self' $(rustc --print sysroot)/lib/rustlib/src/rust/library/core/src/clone.rs
194:pub const trait Clone: Sized {
236:    fn clone(&self) -> Self;
```

- `pub const trait Clone: Sized` at line 194 of `core/src/clone.rs`. `Sized` is a supertrait of `Clone`. The `const` lets some types be cloned in constant expressions, an unstable feature the standard library uses, and doesn't matter here.
- `fn clone(&self) -> Self;` at line 236 returns a `Self` by value, which needs a size known at compile time.

The Reference's rule: "`Sized` must not be a supertrait. In other words, it must not require `Self: Sized`." Every trait object type is unsized, and the next section shows why that rules out such a trait.

## `dyn Shape` is a type that implements `Shape`

The trait back to `name` and `area`, with no supertrait. A generic function that takes any `Shape`, called with a `Circle`, then with the `dyn Shape` in each box:

```console runnable
$ sed -n '/^fn describe/,$p' src/main.rs
fn describe<T: Shape>(shape: &T) {
    println!("{} with an area of {:.2}", shape.name(), shape.area());
}

fn main() {
    describe(&Circle { radius: 1.0 });
    let shapes: Vec<Box<dyn Shape>> = vec![
        Box::new(Circle { radius: 2.0 }),
        Box::new(Square { side: 2.0 }),
    ];
    for shape in &shapes {
        describe(shape.as_ref());
    }
}
$ cargo build -q
error[E0277]: the size for values of type `dyn Shape` cannot be known at compilation time
  --> src/main.rs:49:18
   |
49 |         describe(shape.as_ref());
   |         -------- ^^^^^^^^^^^^^^ doesn't have a size known at compile-time
   |         |
   |         required by a bound introduced by this call
   |
   = help: the trait `Sized` is not implemented for `dyn Shape`
note: required by an implicit `Sized` bound in `describe`
  --> src/main.rs:38:13
   |
38 | fn describe<T: Shape>(shape: &T) {
   |             ^ required by the implicit `Sized` requirement on this type parameter in `describe`
help: consider removing this method call, as the receiver has type `&Box<dyn Shape>` and `&Box<dyn Shape>: Sized` trivially holds
   |
49 -         describe(shape.as_ref());
49 +         describe(shape);
   |
help: consider relaxing the implicit `Sized` restriction
   |
38 | fn describe<T: Shape + ?Sized>(shape: &T) {
   |                      ++++++++

For more information about this error, try `rustc --explain E0277`.
error: could not compile `canvas` (bin "canvas") due to 1 previous error
```

E0277: "the size for values of type `dyn Shape` cannot be known at compilation time".

- `shape.as_ref()` turns the `&Box<dyn Shape>` into a `&dyn Shape`, so `T` would be `dyn Shape`.
- The note points at `describe`'s `T`: "required by an implicit `Sized` bound in `describe`". The `Sized` docs: "All type parameters have an implicit bound of `Sized`. The special syntax `?Sized` can be used to remove this bound if it’s not appropriate."
- The first help suggests calling `describe(shape)`, since `&Box<dyn Shape>: Sized` "trivially holds". The second relaxes the bound with `?Sized`.

The first help, followed:

```console runnable
$ grep -n 'describe(shape' src/main.rs
49:        describe(shape);
$ cargo build -q
error[E0277]: the trait bound `Box<dyn Shape>: Shape` is not satisfied
  --> src/main.rs:49:18
   |
49 |         describe(shape);
   |         -------- ^^^^^ the trait `Shape` is not implemented for `Box<dyn Shape>`
   |         |
   |         required by a bound introduced by this call
   |
help: the following other types implement trait `Shape`
  --> src/main.rs:18:1
   |
18 | impl Shape for Circle {
   | ^^^^^^^^^^^^^^^^^^^^^ `Circle`
...
28 | impl Shape for Square {
   | ^^^^^^^^^^^^^^^^^^^^^ `Square`
note: required by a bound in `describe`
  --> src/main.rs:38:16
   |
38 | fn describe<T: Shape>(shape: &T) {
   |                ^^^^^ required by this bound in `describe`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `canvas` (bin "canvas") due to 1 previous error
```

E0277 again: ``the trait bound `Box<dyn Shape>: Shape` is not satisfied``. With `describe(shape)`, `T` is `Box<dyn Shape>`, a type that has a size and doesn't implement `Shape`: only `Circle` and `Square` do, the help lists. The first help looked at `Sized` alone. The second:

```console runnable
$ grep -n '^fn describe' src/main.rs
38:fn describe<T: Shape + ?Sized>(shape: &T) {
$ cargo run -q
circle with an area of 3.14
circle with an area of 12.57
square with an area of 4.00
$ nm -C target/debug/canvas | grep ' canvas::describe'
0000000000009698 t canvas::describe::<dyn canvas::Shape>
0000000000009790 t canvas::describe::<canvas::Circle>
```

- `T: Shape + ?Sized` removes the `Sized` bound. `shape` is a `&T`, a reference, which has a size whatever `T` is.
- The three lines: the circle of radius 1 passed directly, then the circle of radius 2 and the square from the boxes.
- `nm -C` lists two copies of `describe`: `describe::<canvas::Circle>`, and `describe::<dyn canvas::Shape>`. Monomorphization made one with `T` set to `dyn Shape`, whose calls to `name` and `area` go through the vtable.

`dyn Shape` filled in a `T: Shape`: the trait object type implements its trait. E0038's page: "Rust requires (and defines) that every trait object type `dyn Trait` automatically implements `Trait`." That is why `Clone` can't be a supertrait of a trait object's trait: "any `dyn Trait` is also unsized, and so it can never implement a sized trait like `Trait:Sized`. So, rather than allow an exception to the rule that `dyn Trait` always implements `Trait`, Rust chooses to prohibit such a `dyn Trait` from existing at all."

The `Sized` docs explain why traits have no `Sized` bound of their own: "The one exception is the implicit `Self` type of a trait. A trait does not have an implicit `Sized` bound as this is incompatible with trait objects where, by definition, the trait needs to work with all possible implementors, and thus could be any size." Each trait's page in the standard library's documentation has a "Dyn Compatibility" section. `Sized`'s says "This trait is not dyn compatible."

## A method that returns `Self`

Back to `main` drawing the two shapes. A method that makes a shape scaled by a factor returns the same type as the shape it's called on, `Self`, and each impl returns its own type:

```console runnable
$ sed -n '/^trait Shape/,/^}/p' src/main.rs
trait Shape {
    fn name(&self) -> String;
    fn scaled(&self, by: f64) -> Self;
    fn area(&self) -> f64;
}
$ sed -n '/fn scaled.*{$/,/^    }$/p' src/main.rs
    fn scaled(&self, by: f64) -> Self {
        Circle {
            radius: self.radius * by,
        }
    }
    fn scaled(&self, by: f64) -> Self {
        Square {
            side: self.side * by,
        }
    }
$ cargo build -q
error[E0038]: the trait `Shape` is not dyn compatible
  --> src/main.rs:52:29
   |
52 |     let shapes: Vec<Box<dyn Shape>> = vec![
   |                             ^^^^^ `Shape` is not dyn compatible
   |
note: for a trait to be dyn compatible it needs to allow building a vtable
      for more information, visit <https://doc.rust-lang.org/reference/items/traits.html#dyn-compatibility>
  --> src/main.rs:15:34
   |
13 | trait Shape {
   |       ----- this trait is not dyn compatible...
14 |     fn name(&self) -> String;
15 |     fn scaled(&self, by: f64) -> Self;
   |                                  ^^^^ ...because method `scaled` references the `Self` type in its return type
   = help: consider moving `scaled` to another trait
   = help: the following types implement `Shape`:
             Circle
             Square
           consider defining an enum where each variant holds one of these types,
           implementing `Shape` for this new enum and using it instead

For more information about this error, try `rustc --explain E0038`.
error: could not compile `canvas` (bin "canvas") due to 1 previous error
```

- The second `sed` prints each range of lines from one with `fn scaled` that ends in `{`, where an impl's method starts, to the next line that is four spaces and `}`, where it ends. Each `scaled` makes a new shape of its own type, its size times `by`: `Circle`'s returns a `Circle`, `Square`'s a `Square`.
- E0038, "...because method `scaled` references the `Self` type in its return type", under the `Self` of line 15.

The error's page: for a trait object, "the compiler cannot predict the return type", as in its example `let y = x.foo(); // What type is y?`. For `shapes[0].scaled(2.0)`, the result would be a `Circle` or a `Square`, which only the vtable knows at run time, and the caller would need its size to make room for it. "(Note that `&self` and `&mut self` are okay, it’s additional `Self` types which cause this problem.)" A `&self` is a pointer, the same size whatever is behind it.

The help, "consider moving `scaled` to another trait", is one way. The next section has another.

## `where Self: Sized`: a method trait objects don't get

E0038's page: "If only some methods aren’t dyn-compatible, you can add a `where Self: Sized` bound on them to mark them as explicitly unavailable to trait objects." `scaled` with the bound, and a `main` that scales a circle and a square before boxing them:

```console runnable
$ sed -n '/^trait Shape/,/^}/p' src/main.rs
trait Shape {
    fn name(&self) -> String;
    fn scaled(&self, by: f64) -> Self
    where
        Self: Sized;
    fn area(&self) -> f64;
}
$ sed -n '/fn scaled.*{$/,/^    }$/p' src/main.rs
    fn scaled(&self, by: f64) -> Self {
        Circle {
            radius: self.radius * by,
        }
    }
    fn scaled(&self, by: f64) -> Self {
        Square {
            side: self.side * by,
        }
    }
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let big = Circle { radius: 1.0 }.scaled(2.0);
    println!("{}: {:.2}", big.name(), big.area());
    let shapes: Vec<Box<dyn Shape>> =
        vec![Box::new(big), Box::new(Square { side: 2.0 }.scaled(0.5))];
    for shape in &shapes {
        println!("{}: {:.2}", shape.name(), shape.area());
    }
}
$ cargo run -q
circle: 12.57
circle: 12.57
square: 1.00
```

- `where Self: Sized` on the method holds for `Circle` and `Square`, and not for `dyn Shape`. rustfmt puts a method's `where` on lines of its own, as it does a function's. The impls don't repeat it.
- `Circle { radius: 1.0 }.scaled(2.0)` is a `Circle` of radius 2, area 12.57. `big` is a `Circle`, not a trait object, so `scaled` is there for it.
- rustfmt fit the `vec!` on one line, under the `let`. `Square { side: 2.0 }.scaled(0.5)` is a square of side 1.
- The output: `big`'s name and area, then the two boxes: the same circle, moved into its box, and the square, `1.00`.

Calling it on a trait object:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let big = Circle { radius: 1.0 }.scaled(2.0);
    println!("{}: {:.2}", big.name(), big.area());
    let shapes: Vec<Box<dyn Shape>> =
        vec![Box::new(big), Box::new(Square { side: 2.0 }.scaled(0.5))];
    let half = shapes[0].scaled(0.5);
    for shape in &shapes {
        println!("{}: {:.2}", shape.name(), shape.area());
    }
}
$ cargo build -q
error: the `scaled` method cannot be invoked on a trait object
  --> src/main.rs:58:26
   |
17 |         Self: Sized;
   |               ----- this has a `Sized` requirement
...
58 |     let half = shapes[0].scaled(0.5);
   |                          ^^^^^^

error: could not compile `canvas` (bin "canvas") due to 1 previous error
```

"the `scaled` method cannot be invoked on a trait object", an error with no code. `shapes[0]` is a `Box<dyn Shape>`, and `.scaled` reaches through the box to `dyn Shape`, for which the bound doesn't hold: the label points at it, "this has a `Sized` requirement". The page: "Now, `foo()` can no longer be called on a trait object, but you will now be allowed to make a trait object, and that will be able to call any dyn-compatible methods."

## What the vtable holds

With `scaled` under `where Self: Sized`, a `total` that adds the areas of a slice of trait objects, and `rust-gdb` stopped inside it:

```console runnable
$ sed -n '/^fn total/,$p' src/main.rs
fn total(shapes: &[Box<dyn Shape>]) -> f64 {
    let mut sum = 0.0;
    for shape in shapes {
        sum += shape.area();
    }
    sum
}

fn main() {
    let shapes: Vec<Box<dyn Shape>> = vec![
        Box::new(Circle { radius: 0.5 }.scaled(2.0)),
        Box::new(Square { side: 2.0 }),
    ];
    for shape in &shapes {
        println!("{}", shape.name());
    }
    println!("total {:.2}", total(&shapes));
}
$ cat vtable.gdb
set print symbol off
set print asm-demangle on
break src/main.rs:56
run
ptype (*shape).vtable
print/x *(*shape).vtable
info symbol (*(*shape).vtable)[3]
info symbol (*(*shape).vtable)[4]
$ cargo build -q
$ rust-gdb -q -batch -x vtable.gdb target/debug/canvas
Breakpoint 1 at 0xa404: file src/main.rs, line 56.
[Thread debugging using libthread_db enabled]
Using host libthread_db library "/usr/lib/aarch64-linux-gnu/libthread_db.so.1".
circle
square

Breakpoint 1, canvas::total (shapes=&[alloc::boxed::Box<dyn canvas::Shape, alloc::alloc::Global>](size=2) = {...}) at src/main.rs:56
56	        sum += shape.area();
type = *mut [usize; 5]
$1 = [0x0, 0x8, 0x8, 0xaaaac695a464, 0xaaaac695a438]
<canvas::Circle as canvas::Shape>::name in section .text of /home/learner/lab/canvas/target/debug/canvas
<canvas::Circle as canvas::Shape>::area in section .text of /home/learner/lab/canvas/target/debug/canvas
```

- `total` takes a `&[Box<dyn Shape>]` and calls `area` through each. `main` scales a circle of radius 0.5 to one of radius 1, prints each name, then the total, which this run never prints: `-batch` ends gdb, and the program with it, once the script's last command has run at the breakpoint.
- The script is the last lesson's, with one more command. The two `set print` lines keep gdb from naming the symbol beside each address, and print the names it does give as Rust paths. `break src/main.rs:56` stops at `sum += shape.area();`, the first time round the loop, at the circle.
- `ptype` prints the type of an expression: here, of the vtable pointer in the fat pointer `shape`. `print/x` prints the words it points to in hex, and `info symbol` names the function at an address, the fourth and fifth words.
- gdb puts the breakpoint at the line's address in the file, `0xa404`, and the two `libthread_db` lines are its own, as in the last lesson.
- `circle` and `square` are the program's own output, printed before `total` is called.
- At the breakpoint, gdb prints `total`'s argument as a slice of two `Box<dyn canvas::Shape>`, `(size=2)`, without its contents, `{...}`.
- `type = *mut [usize; 5]`: `Shape`'s vtables are five words long. The last lesson's `Draw` had four: drop, size, alignment and its one method. `Shape` has three methods, and two slots for them.
- `$1`: the first word is `0x0`, a null pointer. A `Circle` holds one `f64`, and dropping it needs no code, so there is no drop function to point to. Then the size, `0x8`, and the alignment, `0x8`: one `f64`.
- `info symbol` names the last two: `<canvas::Circle as canvas::Shape>::name` and `<canvas::Circle as canvas::Shape>::area`. `scaled`, declared between them, has no slot: a method that trait objects can't call doesn't go in the vtable.

The rules are about what a vtable can hold: one function pointer per method, chosen when the trait object is made, and called with nothing more than the pointer to the value and the method's other arguments.

## Generic methods

A method that draws the shape to anything that implements `fmt::Write`, the trait of `String` and the formatter, with a type parameter for the writer:

```console runnable
$ sed -n '/^trait Shape/,/^}/p' src/main.rs
trait Shape {
    fn name(&self) -> String;
    fn area(&self) -> f64;
    fn draw_on<W: fmt::Write>(&self, out: &mut W) -> fmt::Result;
}
$ sed -n '/fn draw_on.*{$/,/^    }$/p' src/main.rs
    fn draw_on<W: fmt::Write>(&self, out: &mut W) -> fmt::Result {
        write!(out, "(r={})", self.radius)
    }
    fn draw_on<W: fmt::Write>(&self, out: &mut W) -> fmt::Result {
        write!(out, "[{}x{}]", self.side, self.side)
    }
$ cargo build -q
error[E0038]: the trait `Shape` is not dyn compatible
  --> src/main.rs:50:29
   |
50 |     let shapes: Vec<Box<dyn Shape>> = vec![
   |                             ^^^^^ `Shape` is not dyn compatible
   |
note: for a trait to be dyn compatible it needs to allow building a vtable
      for more information, visit <https://doc.rust-lang.org/reference/items/traits.html#dyn-compatibility>
  --> src/main.rs:18:8
   |
15 | trait Shape {
   |       ----- this trait is not dyn compatible...
...
18 |     fn draw_on<W: fmt::Write>(&self, out: &mut W) -> fmt::Result;
   |        ^^^^^^^ ...because method `draw_on` has generic type parameters
   = help: consider moving `draw_on` to another trait
   = help: the following types implement `Shape`:
             Circle
             Square
           consider defining an enum where each variant holds one of these types,
           implementing `Shape` for this new enum and using it instead

For more information about this error, try `rustc --explain E0038`.
error: could not compile `canvas` (bin "canvas") due to 1 previous error
```

Each impl's `draw_on` writes the shape with `write!`, whose first argument can be any `fmt::Write`. E0038, "...because method `draw_on` has generic type parameters". A generic method is a copy per type it's called with, made by monomorphization where it's called. A vtable is made when a trait object is made, with one slot for `draw_on`, and can't know which writers any caller will pass. The page: "with trait objects we have to make a table containing every object that implements the trait. Now, if it has type parameters, we need to add implementations for every type that implements the trait, and there could theoretically be an infinite number of types."

`impl Trait` in an argument is a type parameter too, as in [[generics-and-traits]]:

```console runnable
$ grep -n 'fn draw_on' src/main.rs
18:    fn draw_on(&self, out: &mut impl fmt::Write) -> fmt::Result;
30:    fn draw_on(&self, out: &mut impl fmt::Write) -> fmt::Result {
44:    fn draw_on(&self, out: &mut impl fmt::Write) -> fmt::Result {
$ cargo build -q 2>&1 | grep -E '^error|because'
error[E0038]: the trait `Shape` is not dyn compatible
   |        ^^^^^^^ ...because method `draw_on` has generic type parameters
error: could not compile `canvas` (bin "canvas") due to 1 previous error
```

- The trait and both impls take `&mut impl fmt::Write` now: the three lines `grep -n` shows.
- `grep -E '^error|because'` keeps the error's first line and the label with its reason: the same, "has generic type parameters".

The page's fix: "consider replacing the type parameter with another trait object (e.g., if `T: OtherTrait`, use `on: Box<dyn OtherTrait>`)". A `&mut dyn fmt::Write` takes any writer, through its own vtable:

```console runnable
$ sed -n '/^trait Shape/,/^}/p' src/main.rs
trait Shape {
    fn name(&self) -> String;
    fn area(&self) -> f64;
    fn draw_on(&self, out: &mut dyn fmt::Write) -> fmt::Result;
}
$ sed -n '/fn draw_on.*{$/,/^    }$/p' src/main.rs
    fn draw_on(&self, out: &mut dyn fmt::Write) -> fmt::Result {
        write!(out, "(r={})", self.radius)
    }
    fn draw_on(&self, out: &mut dyn fmt::Write) -> fmt::Result {
        write!(out, "[{}x{}]", self.side, self.side)
    }
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let shapes: Vec<Box<dyn Shape>> = vec![
        Box::new(Circle { radius: 1.0 }),
        Box::new(Square { side: 2.0 }),
    ];
    let mut page = String::new();
    for shape in &shapes {
        println!("{}: {:.2}", shape.name(), shape.area());
        shape.draw_on(&mut page).unwrap();
    }
    println!("{page}");
}
$ cargo run -q
circle: 3.14
square: 4.00
(r=1)[2x2]
```

- `draw_on` is one function per shape now. `&mut page`, a `&mut String`, is coerced to `&mut dyn fmt::Write` at the call.
- The impls changed their signatures only: `write!` works on a `&mut dyn fmt::Write` as on any `fmt::Write`. `draw_on` returns a `fmt::Result`, and `main` unwraps it: writing to a `String` doesn't fail.
- The names and areas, then `(r=1)[2x2]`: the page, with each shape's drawing.

## `Self` in a parameter

A method that compares a shape with another of its own type:

```console runnable
$ sed -n '/^trait Shape/,/^}/p' src/main.rs
trait Shape {
    fn name(&self) -> String;
    fn area(&self) -> f64;
    fn same_as(&self, other: &Self) -> bool;
}
$ sed -n '/fn same_as.*{$/,/^    }$/p' src/main.rs
    fn same_as(&self, other: &Self) -> bool {
        self.radius == other.radius
    }
    fn same_as(&self, other: &Self) -> bool {
        self.side == other.side
    }
$ cargo build -q
error[E0038]: the trait `Shape` is not dyn compatible
  --> src/main.rs:48:29
   |
48 |     let shapes: Vec<Box<dyn Shape>> = vec![
   |                             ^^^^^ `Shape` is not dyn compatible
   |
note: for a trait to be dyn compatible it needs to allow building a vtable
      for more information, visit <https://doc.rust-lang.org/reference/items/traits.html#dyn-compatibility>
  --> src/main.rs:16:30
   |
13 | trait Shape {
   |       ----- this trait is not dyn compatible...
...
16 |     fn same_as(&self, other: &Self) -> bool;
   |                              ^^^^^ ...because method `same_as` references the `Self` type in this parameter
   = help: consider moving `same_as` to another trait
   = help: the following types implement `Shape`:
             Circle
             Square
           consider defining an enum where each variant holds one of these types,
           implementing `Shape` for this new enum and using it instead

For more information about this error, try `rustc --explain E0038`.
error: could not compile `canvas` (bin "canvas") due to 1 previous error
```

`Circle`'s `same_as` compares two radii, and `Square`'s two sides. E0038, "...because method `same_as` references the `Self` type in this parameter". The Reference's example has the reason in a comment: "`other` may be a different concrete type of the receiver." With two `Box<dyn Shape>`, `a.same_as(&b)` could pass a `Square` to `Circle`'s `same_as`, which reads `other.radius`.

## Functions without `self`, and constants

An associated function, with no `self`:

```console runnable
$ sed -n '/^trait Shape/,/^}/p' src/main.rs
trait Shape {
    fn name(&self) -> String;
    fn area(&self) -> f64;
    fn kind() -> String;
}
$ sed -n '/fn kind.*{$/,/^    }$/p' src/main.rs
    fn kind() -> String {
        String::from("round")
    }
    fn kind() -> String {
        String::from("four sides")
    }
$ cargo build -q
error[E0038]: the trait `Shape` is not dyn compatible
  --> src/main.rs:48:29
   |
48 |     let shapes: Vec<Box<dyn Shape>> = vec![
   |                             ^^^^^ `Shape` is not dyn compatible
   |
note: for a trait to be dyn compatible it needs to allow building a vtable
      for more information, visit <https://doc.rust-lang.org/reference/items/traits.html#dyn-compatibility>
  --> src/main.rs:16:8
   |
13 | trait Shape {
   |       ----- this trait is not dyn compatible...
...
16 |     fn kind() -> String;
   |        ^^^^ ...because associated function `kind` has no `self` parameter
   = help: the following types implement `Shape`:
             Circle
             Square
           consider defining an enum where each variant holds one of these types,
           implementing `Shape` for this new enum and using it instead
help: consider turning `kind` into a method by giving it a `&self` argument
   |
16 |     fn kind(&self) -> String;
   |             +++++
help: alternatively, consider constraining `kind` so it does not apply to trait objects
   |
16 |     fn kind() -> String where Self: Sized;
   |                         +++++++++++++++++

For more information about this error, try `rustc --explain E0038`.
error: could not compile `canvas` (bin "canvas") due to 1 previous error
```

`kind` describes the type, the same for every circle, `"round"`, and for every square, `"four sides"`. E0038, "...because associated function `kind` has no `self` parameter". The page: "Methods that do not take a `self` parameter can’t be called since there won’t be a way to get a pointer to the method table for them." A call through a trait object starts from the value's vtable, and `kind` has no value.

The two helps are the two fixes: give it a `&self`, or add `where Self: Sized`, after which `Circle::kind()` works and `dyn Shape` has no `kind`.

An associated constant:

```console runnable
$ sed -n '/^trait Shape/,/^}/p' src/main.rs
trait Shape {
    const CORNERS: u32;
    fn name(&self) -> String;
    fn area(&self) -> f64;
}
$ grep -n 'const CORNERS' src/main.rs
14:    const CORNERS: u32;
28:    const CORNERS: u32 = 0;
40:    const CORNERS: u32 = 4;
$ cargo build -q
error[E0038]: the trait `Shape` is not dyn compatible
  --> src/main.rs:44:29
   |
44 |     let shapes: Vec<Box<dyn Shape>> = vec![
   |                             ^^^^^ `Shape` is not dyn compatible
   |
note: for a trait to be dyn compatible it needs to allow building a vtable
      for more information, visit <https://doc.rust-lang.org/reference/items/traits.html#dyn-compatibility>
  --> src/main.rs:14:11
   |
13 | trait Shape {
   |       ----- this trait is not dyn compatible...
14 |     const CORNERS: u32;
   |           ^^^^^^^ ...because it contains associated const `CORNERS`
   = help: consider moving `CORNERS` to another trait
   = help: the following types implement `Shape`:
             Circle
             Square
           consider defining an enum where each variant holds one of these types,
           implementing `Shape` for this new enum and using it instead

For more information about this error, try `rustc --explain E0038`.
error: could not compile `canvas` (bin "canvas") due to 1 previous error
```

`grep -n` shows the constant declared in the trait, line 14, and given a value in each impl: 0 corners for a circle, 4 for a square. E0038, "...because it contains associated const `CORNERS`". The page: "Just like static functions, associated constants aren’t stored on the method table." Its fix: "A simple workaround is to use a helper method instead": `fn corners(&self) -> u32`. A constant can't take `where Self: Sized`, so the help offers moving it to another trait.

## `impl Trait` in the return type

A method that returns the corners as an iterator, written as `impl Iterator`, as in [[closures-and-iterators]]:

```console runnable
$ sed -n '/^trait Shape/,/^}/p' src/main.rs
trait Shape {
    fn name(&self) -> String;
    fn area(&self) -> f64;
    fn corners(&self) -> impl Iterator<Item = (f64, f64)>;
}
$ sed -n '/fn corners.*{$/,/^    }$/p' src/main.rs
    fn corners(&self) -> impl Iterator<Item = (f64, f64)> {
        std::iter::empty()
    }
    fn corners(&self) -> impl Iterator<Item = (f64, f64)> {
        let s = self.side;
        [(0.0, 0.0), (s, 0.0), (s, s), (0.0, s)].into_iter()
    }
$ cargo build -q
error[E0038]: the trait `Shape` is not dyn compatible
  --> src/main.rs:49:29
   |
49 |     let shapes: Vec<Box<dyn Shape>> = vec![
   |                             ^^^^^ `Shape` is not dyn compatible
   |
note: for a trait to be dyn compatible it needs to allow building a vtable
      for more information, visit <https://doc.rust-lang.org/reference/items/traits.html#dyn-compatibility>
  --> src/main.rs:16:26
   |
13 | trait Shape {
   |       ----- this trait is not dyn compatible...
...
16 |     fn corners(&self) -> impl Iterator<Item = (f64, f64)>;
   |                          ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ ...because method `corners` references an `impl Trait` type in its return type
   = help: consider moving `corners` to another trait
   = help: the following types implement `Shape`:
             Circle
             Square
           consider defining an enum where each variant holds one of these types,
           implementing `Shape` for this new enum and using it instead

For more information about this error, try `rustc --explain E0038`.
error: could not compile `canvas` (bin "canvas") due to 1 previous error
```

The two `corners` return different types: `Circle`'s an `iter::Empty<(f64, f64)>`, an iterator with no items, and `Square`'s an `array::IntoIter<(f64, f64), 4>`, over the array's four points by value. `impl Iterator` names neither, and a call on a `Circle` gets the `Circle`'s type, known at compile time.

E0038, "...because method `corners` references an `impl Trait` type in its return type". Through a `dyn Shape`, a caller couldn't know which of the types it gets, nor its size, as with `-> Self`. The Reference lists it among the rules for a method trait objects can call: "Not have an opaque return type", which it spells out as "Not be an `async fn` (which has a hidden `Future` type)" and "Not have a return position `impl Trait` type".

A `Box<dyn Iterator>` has one type and one size, whatever iterator is in it:

```console runnable
$ sed -n '/^trait Shape/,/^}/p' src/main.rs
trait Shape {
    fn name(&self) -> String;
    fn area(&self) -> f64;
    fn corners(&self) -> Box<dyn Iterator<Item = (f64, f64)>>;
}
$ sed -n '/fn corners.*{$/,/^    }$/p' src/main.rs
    fn corners(&self) -> Box<dyn Iterator<Item = (f64, f64)>> {
        Box::new(std::iter::empty())
    }
    fn corners(&self) -> Box<dyn Iterator<Item = (f64, f64)>> {
        let s = self.side;
        Box::new([(0.0, 0.0), (s, 0.0), (s, s), (0.0, s)].into_iter())
    }
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let shapes: Vec<Box<dyn Shape>> = vec![
        Box::new(Circle { radius: 1.0 }),
        Box::new(Square { side: 2.0 }),
    ];
    for shape in &shapes {
        let corners: Vec<(f64, f64)> = shape.corners().collect();
        println!("{} ({:.2}): {:?}", shape.name(), shape.area(), corners);
    }
}
$ cargo run -q
circle (3.14): []
square (4.00): [(0.0, 0.0), (2.0, 0.0), (2.0, 2.0), (0.0, 2.0)]
```

- `Circle`'s `corners` boxes `std::iter::empty()`, and `Square`'s the array's iterator: two types, in boxes of one type.
- `main` collects each shape's corners into a `Vec<(f64, f64)>`. `shape.corners()` returns a `Box<dyn Iterator<Item = (f64, f64)>>`, and `collect` calls `next` through its vtable. `{:?}` prints the `Vec`.
- `circle (3.14): []` and the square's four corners.

## Receivers: `self` and `self: Box<Self>`

A method that consumes the shape and returns a label, taking `self` by value:

```console runnable
$ sed -n '/^trait Shape/,/^}/p' src/main.rs
trait Shape {
    fn name(&self) -> String;
    fn area(&self) -> f64;
    fn into_label(self) -> String;
}
$ sed -n '/fn into_label.*{$/,/^    }$/p' src/main.rs
    fn into_label(self) -> String {
        format!("circle r={}", self.radius)
    }
    fn into_label(self) -> String {
        format!("square {}x{}", self.side, self.side)
    }
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let shapes: Vec<Box<dyn Shape>> = vec![
        Box::new(Circle { radius: 1.0 }),
        Box::new(Square { side: 2.0 }),
    ];
    for shape in shapes {
        println!("{} has an area of {:.2}", shape.name(), shape.area());
        println!("{}", shape.into_label());
    }
}
$ cargo build -q
error[E0161]: cannot move a value of type `dyn Shape`
  --> src/main.rs:54:24
   |
54 |         println!("{}", shape.into_label());
   |                        ^^^^^ the size of `dyn Shape` cannot be statically determined

For more information about this error, try `rustc --explain E0161`.
error: could not compile `canvas` (bin "canvas") due to 1 previous error
```

Each impl's `into_label` formats the shape's size into a `String`, and takes `self`: the call uses the shape up. `main`'s loop, `for shape in shapes`, takes each box out of the `Vec` by value.

No E0038: the trait is still dyn compatible. The error is at the call, E0161, ``cannot move a value of type `dyn Shape` ``: "the size of `dyn Shape` cannot be statically determined". The error's page: "A value was moved whose size was not known at compile time." Calling `into_label` would move the `dyn Shape` out of its box, into the method's `self`, and a move needs the size. The Reference counts a `self` receiver among the methods that trait objects can't call: "receiver type of `Self` (i.e. `self`) implies" the `where Self: Sized` bound.

The receivers a trait object can call, in the Reference's list: `&Self`, `&mut Self`, `Box<Self>`, `Rc<Self>`, `Arc<Self>`, and `Pin<P>` of one of those. `self: Box<Self>` takes the box, which has a size, two words:

```console runnable
$ sed -n '/^trait Shape/,/^}/p' src/main.rs
trait Shape {
    fn name(&self) -> String;
    fn area(&self) -> f64;
    fn into_label(self: Box<Self>) -> String;
}
$ sed -n '/fn into_label.*{$/,/^    }$/p' src/main.rs
    fn into_label(self: Box<Self>) -> String {
        format!("circle r={}", self.radius)
    }
    fn into_label(self: Box<Self>) -> String {
        format!("square {}x{}", self.side, self.side)
    }
$ cargo run -q
circle has an area of 3.14
circle r=1
square has an area of 4.00
square 2x2
```

- `fn into_label(self: Box<Self>) -> String` takes the shape in its box. The impls changed their receivers only: in `Circle`'s, `self` is a `Box<Circle>`, and `self.radius` reads through it.
- `main` is the same as before.
- `for shape in shapes` moves each `Box<dyn Shape>` out of the `Vec`, and `shape.into_label()` passes it to the method through the vtable, consuming it.

## `Iterator` and `where Self: Sized`

`Iterator` is dyn compatible, though most of its methods are generic:

```console runnable
$ grep -n -A4 '^    fn map<B, F>(self, f: F)' $(rustc --print sysroot)/lib/rustlib/src/rust/library/core/src/iter/traits/iterator.rs
831:    fn map<B, F>(self, f: F) -> Map<Self, F>
832-    where
833-        Self: Sized,
834-        F: FnMut(Self::Item) -> B,
835-    {
$ grep -c 'Self: Sized' $(rustc --print sysroot)/lib/rustlib/src/rust/library/core/src/iter/traits/iterator.rs
72
$ grep -rn 'Iterator for Box<I, A>' $(rustc --print sysroot)/lib/rustlib/src/rust/library/alloc/src/
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/boxed/iter.rs:19:impl<I: Iterator + ?Sized, A: Allocator> Iterator for Box<I, A> {
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/boxed/iter.rs:62:impl<I: DoubleEndedIterator + ?Sized, A: Allocator> DoubleEndedIterator for Box<I, A> {
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/boxed/iter.rs:71:impl<I: ExactSizeIterator + ?Sized, A: Allocator> ExactSizeIterator for Box<I, A> {
/home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/boxed/iter.rs:81:impl<I: FusedIterator + ?Sized, A: Allocator> FusedIterator for Box<I, A> {}
$ cat src/main.rs
fn evens(limit: u32) -> Box<dyn Iterator<Item = u32>> {
    Box::new((0..limit).filter(|n| n % 2 == 0))
}

fn main() {
    let mut numbers = evens(7);
    println!("{:?}", numbers.next());
    let tens: Vec<u32> = numbers.map(|n| n * 10).collect();
    println!("{tens:?}");
}
$ cargo run -q
Some(0)
[20, 40, 60]
```

- `$(rustc --print sysroot)` is the toolchain's folder, which holds the standard library's source. `grep -A4` prints four lines after each match.
- `map`, at line 831 of `iterator.rs`, takes `self` and a closure type `F`, and has `Self: Sized` in its `where` clause. `grep -c` counts 72 lines with `Self: Sized` in the file: nearly every method that takes a closure or returns an adapter has it. `next` doesn't, and is the method a `dyn Iterator`'s vtable is for. The trait's page: "This trait is dyn compatible."
- `grep -rn` searches the whole `alloc` folder, with line numbers. `alloc/src/boxed/iter.rs` line 19: `impl<I: Iterator + ?Sized, A: Allocator> Iterator for Box<I, A>`. A `Box` of any iterator, `dyn Iterator` included through the `?Sized`, is an iterator itself, and the `Box` has a size. The other three lines do the same for three more iterator traits.
- `evens` returns a `Box<dyn Iterator<Item = u32>>`. `numbers.next()` is `Some(0)`, through the vtable. `numbers.map(…)` calls `map` on the `Box`, which meets `Self: Sized`, and `collect` gathers what's left, times ten: `[20, 40, 60]`.

E0038's page says the same of any trait whose methods have `where Self: Sized`: "The functionality will still be available to all other implementers, including `Box<dyn Trait>` which is itself sized (assuming you `impl Trait for Box<dyn Trait>`)."

## Cloning trait objects after all

`Clone` can't be a supertrait, but `Shape` can have a method that clones the shape into a new box: `&self` in, `Box<dyn Shape>` out, neither of them `Self`. And `Box<dyn Shape>` can implement `Clone` with it:

```console runnable
$ sed -n '/^trait Shape/,/^}/p' src/main.rs
trait Shape {
    fn name(&self) -> String;
    fn area(&self) -> f64;
    fn box_clone(&self) -> Box<dyn Shape>;
}
$ sed -n '/^impl Shape for Square/,$p' src/main.rs
impl Shape for Square {
    fn name(&self) -> String {
        String::from("square")
    }

    fn area(&self) -> f64 {
        self.side * self.side
    }

    fn box_clone(&self) -> Box<dyn Shape> {
        Box::new(self.clone())
    }
}

impl Clone for Box<dyn Shape> {
    fn clone(&self) -> Self {
        self.box_clone()
    }
}

fn main() {
    let shapes: Vec<Box<dyn Shape>> = vec![
        Box::new(Circle { radius: 1.0 }),
        Box::new(Square { side: 2.0 }),
    ];
    let copy = shapes.clone();
    for (shape, copied) in shapes.iter().zip(&copy) {
        let same = std::ptr::addr_eq(&**shape, &**copied);
        println!(
            "{}: {:.2}, the same value: {same}",
            copied.name(),
            copied.area()
        );
    }
}
$ cargo run -q
circle: 3.14, the same value: false
square: 4.00, the same value: false
```

- `box_clone` returns a `Box<dyn Shape>`, a type that doesn't change with the shape, so the trait stays dyn compatible. Each impl clones its own value, `self.clone()`, the derived `Clone`, and boxes it.
- `impl Clone for Box<dyn Shape>` implements a standard trait for a standard type, `Box`, and the orphan rule of [[generics-and-traits]] allows it. The Reference: "for the purposes of coherence, fundamental types are special. The `T` in `Box<T>` is not considered covered, and `Box<LocalType>` is considered local." A trait object of this crate's trait, `dyn Shape`, counts as a local type.
- `sed` shows `Square`'s impl and what follows it. `Circle`'s impl, above it, has the same `box_clone`.
- `self.box_clone()` reaches through the `&Box<dyn Shape>` to the `dyn Shape`, and calls the value's own `box_clone` through the vtable.
- `shapes.clone()` compiles: `Box<dyn Shape>` is `Clone`, so `Vec<Box<dyn Shape>>` is.
- `shapes.iter().zip(&copy)` pairs each shape with its copy. `shape` is a `&Box<dyn Shape>`: `*shape` is the box, `**shape` the `dyn Shape` in it, and `&**shape` a `&dyn Shape`. `std::ptr::addr_eq` compares the two addresses and ignores the vtable pointers: `false` both times, each copy is a new allocation.

## The rules in one place

The Reference's rules, each with what E0038 says when it's broken and a way around it:

| The trait has | E0038 says | A way around it |
|---|---|---|
| `Sized` as a supertrait, like `Clone` | "...because it requires `Self: Sized`" | A method that returns `Box<dyn Trait>` instead, like `box_clone` |
| A method that returns `Self` | "...references the `Self` type in its return type" | `where Self: Sized` on the method |
| A method with `Self` in a parameter | "...references the `Self` type in this parameter" | `where Self: Sized` on the method |
| A method with a type parameter, or `impl Trait` in an argument | "...has generic type parameters" | A trait object in its place, `&mut dyn fmt::Write`, or `where Self: Sized` |
| A function with no `self` | "...has no `self` parameter" | A `&self` parameter, or `where Self: Sized` |
| An associated constant | "...contains associated const" | A method that returns the value |
| `impl Trait` in a method's return type | "...references an `impl Trait` type in its return type" | A `Box<dyn Trait>` return, or `where Self: Sized` |
| A supertrait that isn't dyn compatible | The supertrait's reason | The same fix in the supertrait |

A method that takes `self` by value doesn't stop the trait from being dyn compatible: it can't be called on a trait object, E0161, and `self: Box<Self>` makes it callable.

## Check yourself

```quiz
id: clone-not-dyn
question: "Why is `trait Shape: Clone { … }` not dyn compatible?"
options:
  - text: "`Clone` requires `Sized`, and `dyn Shape`, which must implement `Shape`, is unsized"
    correct: true
  - text: "`Clone` is a standard trait, and a supertrait must come from the same crate"
    why: "Supertraits can come from any crate: a trait with `fmt::Debug` as a supertrait is dyn compatible. E0038 pointed at `Clone`: \"...because it requires `Self: Sized`\"."
  - text: "`Circle` and `Square` derive `Clone` instead of implementing it"
    why: "A derived `Clone` is an ordinary impl. The error is about `dyn Shape`, which no impl can make sized."
explain: "`pub const trait Clone: Sized`. Every `dyn Trait` implements `Trait`, and it can't be `Sized`, so a trait that requires `Self: Sized` has no trait object at all."
```

```quiz
id: returns-self-not-dyn
question: "Why does `fn scaled(&self, by: f64) -> Self;` make `Shape` dyn incompatible, when `fn area(&self) -> f64;` doesn't?"
options:
  - text: "Through a `dyn Shape`, the caller can't know the type or size of the `Self` it would get back"
    correct: true
  - text: "A method that makes a new value can't be in a trait"
    why: "`box_clone` makes a new value, and `Shape` stayed dyn compatible: it returns a `Box<dyn Shape>`, one type whatever the shape."
  - text: "`&self` and `Self` can't both appear in one signature"
    why: "They can, and with `where Self: Sized` the same `scaled` compiled. The page: \"`&self` and `&mut self` are okay, it’s additional `Self` types which cause this problem.\""
explain: "E0038: \"the compiler cannot predict the return type\". The help offers moving the method to another trait, and `where Self: Sized` keeps it in this one, for the types that aren't trait objects."
```

```quiz
id: where-sized-calls
question: "`scaled` has `where Self: Sized`. Which call compiles?"
options:
  - text: "`Circle { radius: 1.0 }.scaled(2.0)`"
    correct: true
  - text: "`shapes[0].scaled(0.5)`, with `shapes` a `Vec<Box<dyn Shape>>`"
    why: "That's the call that failed: \"the `scaled` method cannot be invoked on a trait object\". It reaches through the box to `dyn Shape`, which isn't `Sized`."
  - text: "Neither: a method with a `where` clause on `Self` can't be called at all"
    why: "`big` was made with `Circle { radius: 1.0 }.scaled(2.0)` and printed `circle: 12.57`."
explain: "`where Self: Sized` keeps the method for every sized type, and takes it away from trait objects only, which is what lets the trait be one."
```

```quiz
id: vtable-five-words
question: "`Shape` has `name`, `scaled` with `where Self: Sized`, and `area`. Why is a `Shape` vtable five words, `*mut [usize; 5]`?"
options:
  - text: "Drop, size and alignment, then `name` and `area`: `scaled` has no slot"
    correct: true
  - text: "Drop, size and alignment, then `name` and `scaled`: `area` was optimized away"
    why: "`info symbol` named the fourth and fifth words `<canvas::Circle as canvas::Shape>::name` and `::area`. A debug build optimizes nothing away."
  - text: "Size, alignment and all three methods: a `Circle` has no drop"
    why: "The drop slot is there, and it's the `0x0`: null, because dropping a `Circle` needs no code. Then `0x8`, `0x8`."
explain: "A method that trait objects can't call, like one with `where Self: Sized`, doesn't get a slot."
```

```quiz
id: generic-method-fix
question: "`fn draw_on<W: fmt::Write>(&self, out: &mut W) -> fmt::Result;` makes `Shape` dyn incompatible. Which signature keeps `draw_on` callable through a `dyn Shape`?"
options:
  - text: "`fn draw_on(&self, out: &mut dyn fmt::Write) -> fmt::Result;`"
    correct: true
  - text: "`fn draw_on(&self, out: &mut impl fmt::Write) -> fmt::Result;`"
    why: "`impl Trait` in an argument is a type parameter: the same E0038, \"has generic type parameters\"."
  - text: "`fn draw_on<W: fmt::Write>(&self, out: &mut W) -> fmt::Result where Self: Sized;`"
    why: "That makes the trait dyn compatible, but takes `draw_on` away from trait objects: it can't be called through a `dyn Shape`."
explain: "A vtable has one slot per method, and a generic method would need a copy per writer type. One function that takes the writer as a trait object fills the slot."
```

```quiz
id: no-self-fixes
question: "`fn kind() -> String;` in `Shape` gives E0038. What did rustc suggest?"
options:
  - text: "Giving it a `&self` parameter, or adding `where Self: Sized`"
    correct: true
  - text: "Making it a `const`"
    why: "An associated constant is also a reason for E0038: \"...because it contains associated const\"."
  - text: "Making it `pub`"
    why: "Trait items have no visibility of their own. The reason was \"has no `self` parameter\": a call through a trait object starts from a value."
explain: "With `&self`, `kind` goes in the vtable. With `where Self: Sized`, `Circle::kind()` still works and `dyn Shape` has no `kind`."
```

```quiz
id: e0161-box-self
question: "`fn into_label(self) -> String;` compiles, and `shape.into_label()` on a `Box<dyn Shape>` fails with E0161. What fixes it?"
options:
  - text: "`fn into_label(self: Box<Self>) -> String;`, in the trait and the impls"
    correct: true
  - text: "`where Self: Sized` on `into_label`"
    why: "That's what a `self` receiver implies already: trait objects can't call it. The call needs a receiver a trait object can pass."
  - text: "`*shape.into_label()`"
    why: "The call has to move the `dyn Shape` into `self`, whose size isn't known: \"the size of `dyn Shape` cannot be statically determined\". A `*` doesn't change that."
explain: "`Box<Self>` is one of the receivers the Reference lists, with `&Self`, `&mut Self`, `Rc<Self>`, `Arc<Self>` and `Pin<P>`. The method takes the box, which has a size."
```

```quiz
id: sized-param-dyn
question: "`describe<T: Shape>(shape: &T)` can't take a `&dyn Shape`. Which change lets it, without changing the calls?"
options:
  - text: "`T: Shape + ?Sized`"
    correct: true
  - text: "Calling `describe(shape)` with the `&Box<dyn Shape>`, as the first help suggested"
    why: "That changes the call, and fails: ``the trait bound `Box<dyn Shape>: Shape` is not satisfied``. `T` would be the `Box`."
  - text: "`T: Shape + Sized`"
    why: "`Sized` is the bound that's already there, implicitly, and the one `dyn Shape` doesn't meet."
explain: "`?Sized` removes the implicit bound. `nm` then listed `describe::<dyn canvas::Shape>`: `dyn Shape` filled in `T`, because a trait object type implements its trait."
```

```quiz
id: box-iterator-map
question: "`map` has `where Self: Sized`. Why can `numbers.map(|n| n * 10)` be called on `numbers`, a `Box<dyn Iterator<Item = u32>>`?"
options:
  - text: "`Box<I>` implements `Iterator` for any `I: Iterator + ?Sized`, and the `Box` is sized: `map` is called on the box"
    correct: true
  - text: "`map` is in `dyn Iterator`'s vtable"
    why: "It can't be: it has a type parameter, `F`, and `where Self: Sized`. The vtable is for `next`."
  - text: "A `Box` makes any method callable on what's in it"
    why: "Only the methods that `dyn Iterator` has. `map` is reached because the box itself is an iterator, through the impl in `boxed/iter.rs`."
explain: "E0038's page: the functionality \"will still be available to all other implementers, including `Box<dyn Trait>` which is itself sized\"."
```

```quiz
id: box-clone-how
question: "How does `impl Clone for Box<dyn Shape>` clone a value whose type it doesn't know?"
options:
  - text: "It calls `box_clone` through the vtable, and each type's `box_clone` clones itself into a new box"
    correct: true
  - text: "It copies the bytes of the value, whose size the vtable gives"
    why: "A byte copy would share the value's heap memory, a `String`'s for one. `box_clone` calls each type's own `clone`. And `addr_eq` said the copies are new values."
  - text: "It can't: the program used `Rc` instead"
    why: "`shapes.clone()` compiled and printed both shapes, each `the same value: false`."
explain: "`box_clone` takes `&self` and returns `Box<dyn Shape>`, so the trait stays dyn compatible, and each impl is `Box::new(self.clone())`."
```

```command
id: nm-describe-copies
question: "List the symbols of `target/debug/canvas` with their names demangled, and keep the lines with `describe`."
accept: [nm -C target/debug/canvas | grep describe, "nm -C target/debug/canvas | grep ' canvas::describe'"]
pattern: '^nm (-C|--demangle) target/debug/canvas \| grep .*describe.*$'
placeholder: nm …
```

## Practice

```task
id: dyn-clone-layers
title: A drawing that can be copied
goal: |
  `~/lab/crates/layers` keeps a drawing's layers as `Box<dyn Layer>`: a `Dot` and a `Label` so far, both `Clone`. A `Drawing` can't be copied, since `Box<dyn Layer>` isn't `Clone`, and `duplicate_top` is `todo!()`. Make it so that:

  - `drawing.clone()` copies every layer, and moving the copy's layers leaves the original's where they were
  - a `Box<dyn Layer>` can be cloned, into a new box
  - every type that implements `Layer` and `Clone` can be copied this way without writing anything more: a type of the caller's, with only `describe` and `shift` and a derived `Clone`, works too
  - `duplicate_top()` puts a copy of the top layer on top, moved 1 across and 1 down, and does nothing to a drawing with no layers
hints:
  - "`Clone` can't be a supertrait of `Layer`, E0038. A method that returns a `Box<dyn Layer>` can be in it, like the lesson's `box_clone`, and `impl Clone for Box<dyn Layer>` can call it."
  - "For every `Clone` layer to have that method without writing it, put it in a trait of its own, `CloneLayer`, implement that trait once for every `T: Layer + Clone + 'static`, and make it a supertrait: `pub trait Layer: CloneLayer`. The `'static` is there because the `Box<dyn Layer>` it returns means `Box<dyn Layer + 'static>`."
  - "In `impl Clone for Box<dyn Layer>`, `self.clone_box()` goes through the box to the `dyn Layer`, and calls the layer's own `clone_box` through the vtable."
  - "Once `Box<dyn Layer>` is `Clone`, `#[derive(Clone)]` on `Drawing` compiles. In `duplicate_top`, `self.layers.last().cloned()` is an `Option<Box<dyn Layer>>`: a copy of the top layer, or `None`."
folder: /home/learner/lab/crates/layers
setup: |
  @include shared/dyn-compatibility.sh
checks:
  - name: layers passes the tests
    run: |
      sy-test /home/learner/lab/crates/layers <<'RS'
      use layers::{Dot, Drawing, Label, Layer};

      fn sketch() -> Drawing {
          let mut drawing = Drawing::new();
          drawing.add(Dot { x: 1, y: 2 });
          drawing.add(Label {
              x: 0,
              y: 5,
              text: String::from("hi"),
          });
          drawing
      }

      #[test]
      fn a_copy_has_the_same_layers() {
          let drawing = sketch();
          let copy = drawing.clone();
          assert_eq!(copy.describe(), ["dot at (1, 2)", "\"hi\" at (0, 5)"]);
      }

      #[test]
      fn moving_the_copy_leaves_the_original() {
          let drawing = sketch();
          let mut copy = drawing.clone();
          copy.shift(10, 10);
          assert_eq!(drawing.describe(), ["dot at (1, 2)", "\"hi\" at (0, 5)"]);
          assert_eq!(copy.describe(), ["dot at (11, 12)", "\"hi\" at (10, 15)"]);
      }

      #[test]
      fn a_boxed_layer_clones_into_a_new_box() {
          let layer: Box<dyn Layer> = Box::new(Dot { x: 3, y: 4 });
          let copy = layer.clone();
          assert!(!std::ptr::addr_eq(&*layer, &*copy), "the copy is a new value");
          assert_eq!(copy.describe(), "dot at (3, 4)");
      }

      #[derive(Clone)]
      struct Star {
          x: i32,
          y: i32,
      }

      impl Layer for Star {
          fn describe(&self) -> String {
              format!("star at ({}, {})", self.x, self.y)
          }

          fn shift(&mut self, dx: i32, dy: i32) {
              self.x += dx;
              self.y += dy;
          }
      }

      #[test]
      fn any_clone_layer_can_be_copied() {
          let mut drawing = Drawing::new();
          drawing.add(Star { x: 0, y: 0 });
          let mut copy = drawing.clone();
          copy.shift(2, 0);
          assert_eq!(drawing.describe(), ["star at (0, 0)"]);
          assert_eq!(copy.describe(), ["star at (2, 0)"]);
      }

      #[test]
      fn duplicate_top_copies_the_top_layer() {
          let mut drawing = sketch();
          drawing.duplicate_top();
          assert_eq!(
              drawing.describe(),
              ["dot at (1, 2)", "\"hi\" at (0, 5)", "\"hi\" at (1, 6)"]
          );
          let mut empty = Drawing::new();
          empty.duplicate_top();
          assert!(empty.describe().is_empty());
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/layers
    expect: ok
solution: |
  cd /home/learner/lab/crates/layers
  cat > src/lib.rs <<'RS'
  //! The layers of a drawing, kept as trait objects, and a drawing that can be copied.

  /// A layer of a drawing: something drawn at a position, that can be moved.
  pub trait Layer: CloneLayer {
      /// What the layer draws, and where.
      fn describe(&self) -> String;

      /// Moves the layer `dx` across and `dy` down.
      fn shift(&mut self, dx: i32, dy: i32);
  }

  /// Copies a layer into a new box. Every layer that is `Clone` has it.
  pub trait CloneLayer {
      fn clone_box(&self) -> Box<dyn Layer>;
  }

  impl<T: Layer + Clone + 'static> CloneLayer for T {
      fn clone_box(&self) -> Box<dyn Layer> {
          Box::new(self.clone())
      }
  }

  impl Clone for Box<dyn Layer> {
      fn clone(&self) -> Self {
          self.clone_box()
      }
  }

  #[derive(Clone)]
  pub struct Dot {
      pub x: i32,
      pub y: i32,
  }

  impl Layer for Dot {
      fn describe(&self) -> String {
          format!("dot at ({}, {})", self.x, self.y)
      }

      fn shift(&mut self, dx: i32, dy: i32) {
          self.x += dx;
          self.y += dy;
      }
  }

  #[derive(Clone)]
  pub struct Label {
      pub x: i32,
      pub y: i32,
      pub text: String,
  }

  impl Layer for Label {
      fn describe(&self) -> String {
          format!("{:?} at ({}, {})", self.text, self.x, self.y)
      }

      fn shift(&mut self, dx: i32, dy: i32) {
          self.x += dx;
          self.y += dy;
      }
  }

  /// A drawing: its layers, the bottom one first.
  #[derive(Clone, Default)]
  pub struct Drawing {
      layers: Vec<Box<dyn Layer>>,
  }

  impl Drawing {
      pub fn new() -> Drawing {
          Drawing::default()
      }

      /// Adds a layer on top of the others.
      pub fn add(&mut self, layer: impl Layer + 'static) {
          self.layers.push(Box::new(layer));
      }

      /// What each layer draws, the bottom one first.
      pub fn describe(&self) -> Vec<String> {
          self.layers.iter().map(|layer| layer.describe()).collect()
      }

      /// Moves every layer.
      pub fn shift(&mut self, dx: i32, dy: i32) {
          for layer in &mut self.layers {
              layer.shift(dx, dy);
          }
      }

      /// Puts a copy of the top layer on top, moved 1 across and 1 down.
      pub fn duplicate_top(&mut self) {
          if let Some(mut copy) = self.layers.last().cloned() {
              copy.shift(1, 1);
              self.layers.push(copy);
          }
      }
  }
  RS
  cargo build
```

```task
id: dyn-plugins
title: A registry of plugins
goal: |
  `~/lab/crates/plugins` doesn't build: its `Registry` keeps plugins as `Box<dyn Plugin>`, and `Plugin` isn't dyn compatible, E0038. Make it dyn compatible, and keep what it does:

  - `Upper::new()` and `Words::new()` still make a plugin, and so does `P::new()` in a function generic over `P: Plugin`
  - a plugin's name can be read through a `&dyn Plugin`, with `plugin.name()`, in place of the constant
  - `run` can be called through a `&dyn Plugin`, and still writes to any `fmt::Write`: a `String`, or a type of the caller's

  Then write the two `todo!()`s: `names()` returns the plugins' names, and `run_all(input)` runs each plugin on `input`, in the order they were added, and returns one line for each, ending in a newline: the plugin's name, a colon and a space, then what it wrote.
hints:
  - "`cargo build` lists one reason per E0038 label: the constant, `new` with no `self`, and `run` with a type parameter. Each has its own fix, in the lesson's table."
  - "`fn name(&self) -> &'static str` replaces the constant: a method goes in the vtable, a constant doesn't. `names()` already returns `&'static str`s."
  - "`fn new() -> Self where Self: Sized;` keeps `new` for `Upper`, `Words` and any `P: Plugin`, and leaves it out of the vtable. The impls don't repeat the `where`."
  - "`fn run(&self, input: &str, out: &mut dyn fmt::Write) -> fmt::Result;` takes any writer through its own vtable, and a `&mut String` coerces to it. `write!` works on it as before."
  - "In `run_all`, `write!` to a `String` needs `fmt::Write` in scope: `use std::fmt::{self, Write};`. Then `write!(out, \"{}: \", plugin.name())?`, `plugin.run(input, &mut out)?` and `out.push('\\n')` for each plugin."
folder: /home/learner/lab/crates/plugins
setup: |
  @include shared/dyn-compatibility.sh
checks:
  - name: plugins passes the tests
    run: |
      sy-test /home/learner/lab/crates/plugins <<'RS'
      use plugins::{Plugin, Registry, Upper, Words};
      use std::fmt;

      fn fresh<P: Plugin>() -> P {
          P::new()
      }

      #[test]
      fn names_through_trait_objects() {
          let plugins: Vec<Box<dyn Plugin>> = vec![Box::new(Upper::new()), Box::new(fresh::<Words>())];
          let names: Vec<_> = plugins.iter().map(|plugin| plugin.name()).collect();
          assert_eq!(names, ["upper", "words"]);
      }

      #[test]
      fn run_writes_to_a_string() {
          let upper: &dyn Plugin = &Upper;
          let mut out = String::new();
          upper.run("quiet please", &mut out).unwrap();
          assert_eq!(out, "QUIET PLEASE");
          let words: &dyn Plugin = &Words;
          out.clear();
          words.run("one two  three", &mut out).unwrap();
          assert_eq!(out, "3 words");
      }

      struct Count(usize);

      impl fmt::Write for Count {
          fn write_str(&mut self, s: &str) -> fmt::Result {
              self.0 += s.chars().count();
              Ok(())
          }
      }

      #[test]
      fn run_writes_to_any_writer() {
          let plugin: Box<dyn Plugin> = Box::new(Upper);
          let mut count = Count(0);
          plugin.run("abc", &mut count).unwrap();
          assert_eq!(count.0, 3);
      }

      #[test]
      fn the_registry_runs_every_plugin() {
          let mut registry = Registry::new();
          registry.add(Words);
          registry.add(fresh::<Upper>());
          assert_eq!(registry.names(), ["words", "upper"]);
          assert_eq!(
              registry.run_all("hello wide world").unwrap(),
              "words: 3 words\nupper: HELLO WIDE WORLD\n"
          );
          assert_eq!(Registry::new().run_all("x").unwrap(), "");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/plugins
    expect: ok
solution: |
  cd /home/learner/lab/crates/plugins
  cat > src/lib.rs <<'RS'
  //! Text plugins, kept in a registry as trait objects and run one after the other.

  use std::fmt::{self, Write};

  /// A plugin: it reads a text and writes what it makes of it.
  pub trait Plugin {
      /// The plugin's name.
      fn name(&self) -> &'static str;

      /// A plugin with its default settings.
      fn new() -> Self
      where
          Self: Sized;

      /// Writes what the plugin makes of `input` to `out`.
      fn run(&self, input: &str, out: &mut dyn fmt::Write) -> fmt::Result;
  }

  /// Writes the text in capitals.
  pub struct Upper;

  impl Plugin for Upper {
      fn name(&self) -> &'static str {
          "upper"
      }

      fn new() -> Self {
          Upper
      }

      fn run(&self, input: &str, out: &mut dyn fmt::Write) -> fmt::Result {
          write!(out, "{}", input.to_uppercase())
      }
  }

  /// Writes how many words the text has.
  pub struct Words;

  impl Plugin for Words {
      fn name(&self) -> &'static str {
          "words"
      }

      fn new() -> Self {
          Words
      }

      fn run(&self, input: &str, out: &mut dyn fmt::Write) -> fmt::Result {
          write!(out, "{} words", input.split_whitespace().count())
      }
  }

  /// The plugins, in the order they were added.
  #[derive(Default)]
  pub struct Registry {
      plugins: Vec<Box<dyn Plugin>>,
  }

  impl Registry {
      pub fn new() -> Registry {
          Registry::default()
      }

      /// Adds a plugin after the others.
      pub fn add(&mut self, plugin: impl Plugin + 'static) {
          self.plugins.push(Box::new(plugin));
      }

      /// The plugins' names, in the order they were added.
      pub fn names(&self) -> Vec<&'static str> {
          self.plugins.iter().map(|plugin| plugin.name()).collect()
      }

      /// Runs each plugin on `input`, in the order they were added, and returns a line for
      /// each: its name, a colon and a space, and what it wrote.
      pub fn run_all(&self, input: &str) -> Result<String, fmt::Error> {
          let mut out = String::new();
          for plugin in &self.plugins {
              write!(out, "{}: ", plugin.name())?;
              plugin.run(input, &mut out)?;
              out.push('\n');
          }
          Ok(out)
      }
  }
  RS
  cargo build
```

```task
id: dyn-chores
title: A queue of chores, each finished once
goal: |
  `~/lab/crates/chores` keeps chores in a queue, as `Box<dyn Chore>`. A chore's `finish` takes it by value: finishing a chore uses it up. `finish_next` and `finish_all` are `todo!()`, and calling `finish` on a chore from the queue fails with E0161. Make `finish` callable on a `Box<dyn Chore>`, still using the chore up, so that a chore type of the caller's whose `finish` takes its box works too, and write:

  - `finish_next()` finishes the chore at the front of the queue, takes it out, and returns its line, or `None` when there are no chores
  - `finish_all()` finishes every chore, the front one first, and returns their lines
hints:
  - "`self` by value needs the chore's size, and through a `dyn Chore` there is none: \"the size of `dyn Chore` cannot be statically determined\". A `Box<Self>` receiver is one the Reference lists for trait objects."
  - "`fn finish(self: Box<Self>) -> String;` in the trait, and the same in both impls. `self.to` and `self.subject` read through the box as before."
  - "`self.chores.pop_front()` takes the front chore out of the `VecDeque`, an `Option<Box<dyn Chore>>`, and `.map(|chore| chore.finish())` finishes it."
  - "`finish_all` takes the queue by value, so `self.chores.into_iter()` gives each `Box<dyn Chore>` by value, the front one first."
folder: /home/learner/lab/crates/chores
setup: |
  @include shared/dyn-compatibility.sh
checks:
  - name: chores passes the tests
    run: |
      sy-test /home/learner/lab/crates/chores <<'RS'
      use chores::{Chore, Email, Payment, Queue};

      fn email() -> Email {
          Email {
              to: String::from("ana"),
              subject: String::from("lunch"),
          }
      }

      #[test]
      fn finish_through_a_box() {
          let chore: Box<dyn Chore> = Box::new(email());
          assert_eq!(chore.title(), "email to ana");
          assert_eq!(chore.finish(), "sent \"lunch\" to ana");
      }

      #[test]
      fn the_queue_finishes_in_order() {
          let mut queue = Queue::new();
          queue.push(email());
          queue.push(Payment {
              to: String::from("bo"),
              cents: 1250,
          });
          assert_eq!(queue.titles(), ["email to ana", "payment to bo"]);
          assert_eq!(queue.finish_next().as_deref(), Some("sent \"lunch\" to ana"));
          assert_eq!(queue.titles(), ["payment to bo"]);
          assert_eq!(queue.finish_next().as_deref(), Some("paid bo 12.50"));
          assert_eq!(queue.finish_next(), None);
      }

      struct Note(String);

      impl Chore for Note {
          fn title(&self) -> String {
              format!("note: {}", self.0)
          }

          fn finish(self: Box<Self>) -> String {
              self.0
          }
      }

      #[test]
      fn finish_all_uses_up_the_queue() {
          let mut queue = Queue::new();
          queue.push(Note(String::from("water the plants")));
          queue.push(Payment {
              to: String::from("cy"),
              cents: 7,
          });
          queue.push(email());
          assert_eq!(
              queue.finish_all(),
              ["water the plants", "paid cy 0.07", "sent \"lunch\" to ana"]
          );
          assert!(Queue::new().finish_all().is_empty());
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/chores
    expect: ok
solution: |
  cd /home/learner/lab/crates/chores
  cat > src/lib.rs <<'RS'
  //! Chores waiting in a queue as trait objects, each finished once.

  use std::collections::VecDeque;

  /// A chore: something to do, once.
  pub trait Chore {
      /// What the chore is.
      fn title(&self) -> String;

      /// Does the chore, and returns a line that says what was done. The chore is used up.
      fn finish(self: Box<Self>) -> String;
  }

  /// An email to send.
  pub struct Email {
      pub to: String,
      pub subject: String,
  }

  impl Chore for Email {
      fn title(&self) -> String {
          format!("email to {}", self.to)
      }

      fn finish(self: Box<Self>) -> String {
          format!("sent {:?} to {}", self.subject, self.to)
      }
  }

  /// An amount to pay, in cents.
  pub struct Payment {
      pub to: String,
      pub cents: u64,
  }

  impl Chore for Payment {
      fn title(&self) -> String {
          format!("payment to {}", self.to)
      }

      fn finish(self: Box<Self>) -> String {
          format!(
              "paid {} {}.{:02}",
              self.to,
              self.cents / 100,
              self.cents % 100
          )
      }
  }

  /// The chores waiting, the first one in front.
  #[derive(Default)]
  pub struct Queue {
      chores: VecDeque<Box<dyn Chore>>,
  }

  impl Queue {
      pub fn new() -> Queue {
          Queue::default()
      }

      /// Adds a chore at the back of the queue.
      pub fn push(&mut self, chore: impl Chore + 'static) {
          self.chores.push_back(Box::new(chore));
      }

      /// The titles of the chores waiting, the front one first.
      pub fn titles(&self) -> Vec<String> {
          self.chores.iter().map(|chore| chore.title()).collect()
      }

      /// Finishes the chore at the front of the queue and returns its line, or `None` when
      /// there are no chores.
      pub fn finish_next(&mut self) -> Option<String> {
          self.chores.pop_front().map(|chore| chore.finish())
      }

      /// Finishes every chore, the front one first, and returns their lines.
      pub fn finish_all(self) -> Vec<String> {
          self.chores
              .into_iter()
              .map(|chore| chore.finish())
              .collect()
      }
  }
  RS
  cargo build
```
