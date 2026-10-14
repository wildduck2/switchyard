---
id: trait-objects
title: "Trait objects"
summary: "A `Vec` holds values of one type. When the types aren't known while the code is written, because a library's users will add their own, a trait object holds any value whose type implements a trait: `Box<dyn Draw>`, `&dyn Draw`, `Rc<dyn Draw>`. This lesson builds the Book's `gui` library, then takes a trait object apart: `size_of` shows it is two words, `rust-gdb` reads the vtable the second word points at, `nm` and `objdump` show the difference between a generic's copy per type and one function that calls through the vtable. Then what a trait object can't do, why `dyn` is required, the `'static` a `Box<dyn Draw>` carries, and when an enum or a generic is the better choice."
minutes: 60
objectives:
  - "Hold values of different types in one `Vec<Box<dyn Trait>>`, and read the E0308 and E0277 that come before it"
  - "Use a trait object behind `&`, `Box` and `Rc`, and say why `dyn Trait` alone can't be a variable or a `Vec`'s element"
  - "Measure a trait object pointer with `size_of`, and read the four words of a vtable in `rust-gdb`"
  - "Tell static dispatch from dynamic dispatch in the symbols `nm` lists and the call `objdump` shows"
  - "Give a trait object a lifetime shorter than `'static` when its value holds references"
  - "Choose between an enum, a generic and a trait object for a set of types"
sources:
  - title: The Rust Programming Language, 18.2 Using Trait Objects to Abstract over Shared Behavior
    url: https://doc.rust-lang.org/book/ch18-02-trait-objects.html
  - title: The Rust Reference, Trait objects
    url: https://doc.rust-lang.org/reference/types/trait-object.html
  - title: The Rust Reference, Dynamically sized types
    url: https://doc.rust-lang.org/reference/dynamically-sized-types.html
  - title: The Rust Reference, Type coercions
    url: https://doc.rust-lang.org/reference/type-coercions.html
  - title: The Rust Reference, Default trait object lifetimes
    url: https://doc.rust-lang.org/reference/lifetime-elision.html#default-trait-object-lifetimes
  - title: The standard library, Sized
    url: https://doc.rust-lang.org/std/marker/trait.Sized.html
  - title: The standard library, size_of_val
    url: https://doc.rust-lang.org/std/mem/fn.size_of_val.html
  - title: Rust error codes, E0277
    url: https://doc.rust-lang.org/error_codes/E0277.html
  - title: Rust error codes, E0308
    url: https://doc.rust-lang.org/error_codes/E0308.html
  - title: Rust error codes, E0597
    url: https://doc.rust-lang.org/error_codes/E0597.html
  - title: Rust error codes, E0609
    url: https://doc.rust-lang.org/error_codes/E0609.html
  - title: Rust error codes, E0782
    url: https://doc.rust-lang.org/error_codes/E0782.html
resources:
  - title: RFC 2113, dyn Trait syntax
    url: https://rust-lang.github.io/rfcs/2113-dyn-trait-syntax.html
    kind: article
    note: "Why `dyn` was added: the bare syntax \"makes traits and trait objects appear indistinguishable\", and is \"often ambiguous and confusing, even to veterans\". The RFC added `dyn` and a lint against the bare form. Since the 2021 edition, the bare form is an error, E0782."
  - title: The Rustonomicon, Exotically Sized Types
    url: https://doc.rust-lang.org/nomicon/exotic-sizes.html
    kind: guide
    note: "Dynamically sized types, trait objects among them, from the side of a library that has to handle them: \"Any pointer to a DST consequently becomes a wide pointer consisting of the pointer and the information that 'completes' them\"."
---

## One `Vec`, many types

A `Vec` holds values of one type. In [[collections]], the `SpreadsheetCell` enum got around that for a row of cells holding integers, floats and text: one enum, a variant per kind of value. The Book: "This is a perfectly good solution when our interchangeable items are a fixed set of types that we know when our code is compiled. However, sometimes we want our library user to be able to extend the set of types that are valid in a particular situation."

The Book's example is a GUI library, `gui`, that draws a list of components. It provides `Button`, and the programs that use it will add their own kinds: "one programmer might add an Image, and another might add a SelectBox." The library can't name those types in an enum, since it doesn't know them. What it knows is that each can be drawn. A library package:

```console runnable
$ cargo new gui --lib
    Creating library `gui` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

- `cargo new gui --lib` makes a library package, with `src/lib.rs`. A `src/main.rs` written beside it is a binary crate with the package's name, which uses the library as `gui`, as in [[modules-and-crates]].
- The `note` is Cargo pointing at the reference for `Cargo.toml`'s keys. It prints it for every new package.

The library has the `Draw` trait, Listing 18-3, and `Button`, Listing 18-7, whose `draw` prints what a real one would draw. The program has the Book's `SelectBox`, Listing 18-8, and puts one of each in a `Vec`:

```console runnable
$ cat src/lib.rs
pub trait Draw {
    fn draw(&self);
}

pub struct Button {
    pub width: u32,
    pub height: u32,
    pub label: String,
}

impl Draw for Button {
    fn draw(&self) {
        println!("Button {}x{}: [ {} ]", self.width, self.height, self.label);
    }
}
$ cat src/main.rs
use gui::{Button, Draw};

struct SelectBox {
    width: u32,
    height: u32,
    options: Vec<String>,
}

impl Draw for SelectBox {
    fn draw(&self) {
        println!(
            "SelectBox {}x{}: {}",
            self.width,
            self.height,
            self.options.join(" | ")
        );
    }
}

fn main() {
    let components = vec![
        SelectBox {
            width: 75,
            height: 10,
            options: vec![
                String::from("Yes"),
                String::from("Maybe"),
                String::from("No"),
            ],
        },
        Button {
            width: 50,
            height: 10,
            label: String::from("OK"),
        },
    ];
    for component in &components {
        component.draw();
    }
}
$ cargo run -q
error[E0308]: mismatched types
  --> src/main.rs:31:9
   |
31 | /         Button {
32 | |             width: 50,
33 | |             height: 10,
34 | |             label: String::from("OK"),
35 | |         },
   | |_________^ expected `SelectBox`, found `Button`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `gui` (bin "gui") due to 1 previous error
```

- `Draw` has one method, `draw(&self)`. `Button` implements it in the library, and `SelectBox` implements it in `main.rs`: a trait from another crate, for a type of this one.
- `SelectBox`'s `draw` joins its options with `" | "`. Its `println!` is spread over several lines, the way rustfmt lays out a call whose arguments are too long for one.
- E0308, `expected SelectBox, found Button`. The error's page: "Expected type did not match the received type." `vec!` gives every element one type, and the first element, a `SelectBox`, decided it. The underline covers the whole `Button` literal, the value of the wrong type.

## `Box<dyn Draw>`: a trait object

The Book: "A trait object points to both an instance of a type implementing our specified trait and a table used to look up trait methods on that type at runtime. We create a trait object by specifying some sort of pointer, such as a reference or a `Box<T>` smart pointer, then the `dyn` keyword, and then specifying the relevant trait."

`Screen`, Listing 18-5, holds its components as `Box<dyn Draw>`, and `run` draws each. In `main.rs`, the `use` line also brings in `Screen`, and `main` is Listing 18-9:

```console runnable
$ cat src/lib.rs
pub trait Draw {
    fn draw(&self);
}

pub struct Screen {
    pub components: Vec<Box<dyn Draw>>,
}

impl Screen {
    pub fn run(&self) {
        for component in self.components.iter() {
            component.draw();
        }
    }
}

pub struct Button {
    pub width: u32,
    pub height: u32,
    pub label: String,
}

impl Draw for Button {
    fn draw(&self) {
        println!("Button {}x{}: [ {} ]", self.width, self.height, self.label);
    }
}
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let screen = Screen {
        components: vec![
            Box::new(SelectBox {
                width: 75,
                height: 10,
                options: vec![
                    String::from("Yes"),
                    String::from("Maybe"),
                    String::from("No"),
                ],
            }),
            Box::new(Button {
                width: 50,
                height: 10,
                label: String::from("OK"),
            }),
        ],
    };

    screen.run();
}
$ cargo run -q
SelectBox 75x10: Yes | Maybe | No
Button 50x10: [ OK ]
```

- `pub components: Vec<Box<dyn Draw>>`. The Book: "This vector is of type `Box<dyn Draw>`, which is a trait object; it's a stand-in for any type inside a `Box` that implements the `Draw` trait."
- In `run`, `component` is a `&Box<dyn Draw>`, and `component.draw()` goes through the `&` and the `Box` to the `dyn Draw`, as method calls do. Which `draw` runs depends on the value in the box.
- `Box::new(SelectBox { … })` is a `Box<SelectBox>`, and `Box::new(Button { … })` a `Box<Button>`. Each is turned into a `Box<dyn Draw>` where one is expected: an **unsized coercion**, in the Reference's words "`T` to `dyn U`, when `T` implements `U + Sized`, and `U` is dyn compatible", applied through the pointer.
- `SelectBox 75x10: Yes | Maybe | No` and `Button 50x10: [ OK ]`: `run` called `SelectBox`'s `draw`, then `Button`'s. "When we wrote the library, we didn't know that someone might add the `SelectBox` type, but our `Screen` implementation was able to operate on the new type and draw it because `SelectBox` implements the `Draw` trait".

The Book compares it to duck typing, "being concerned only with the messages a value responds to rather than the value's concrete type", with a difference: "we never have to check whether a value implements a particular method at runtime or worry about getting errors if a value doesn't implement a method but we call it anyway. Rust won't compile our code if the values don't implement the traits that the trait objects need." Listing 18-10 puts a `String` on the screen:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let screen = Screen {
        components: vec![Box::new(String::from("Hi"))],
    };

    screen.run();
}
$ cargo run -q
warning: unused import: `Button`
 --> src/main.rs:1:11
  |
1 | use gui::{Button, Draw, Screen};
  |           ^^^^^^
  |
  = note: `#[warn(unused_imports)]` (part of `#[warn(unused)]`) on by default

error[E0277]: the trait bound `String: Draw` is not satisfied
  --> src/main.rs:22:26
   |
22 |         components: vec![Box::new(String::from("Hi"))],
   |                          ^^^^^^^^^^^^^^^^^^^^^^^^^^^^ the trait `Draw` is not implemented for `String`
   |
help: the following other types implement trait `Draw`
  --> src/main.rs:9:1
   |
 9 | impl Draw for SelectBox {
   | ^^^^^^^^^^^^^^^^^^^^^^^ `SelectBox`
   |
  ::: src/lib.rs:23:1
   |
23 | impl Draw for Button {
   | ^^^^^^^^^^^^^^^^^^^^ `Button`
   = note: required for the cast from `Box<String>` to `Box<dyn Draw>`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `gui` (bin "gui") due to 1 previous error; 1 warning emitted
```

- The warning first: `Button` is imported and not used, since this `main` makes none. `unused_imports` is one of the lints of the `unused` group, on by default.
- E0277, ``the trait bound `String: Draw` is not satisfied``, at the `Box::new`. The help lists the types that do implement `Draw`: `SelectBox` at line 9 of `main.rs`, and, after the `:::` that marks another file, `Button` at line 23 of `lib.rs`. The Book's `main.rs` has no `SelectBox`, and its help names the one type there is: ``the trait `Draw` is implemented for `Button` ``.
- The note says which step needed the trait: ``required for the cast from `Box<String>` to `Box<dyn Draw>` ``. The unsized coercion applies only to a type that implements `Draw`.

## The first element picks the type

The vector can also be built first and handed to `Screen` after:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let components = vec![
        Box::new(SelectBox {
            width: 75,
            height: 10,
            options: vec![String::from("Yes"), String::from("No")],
        }),
        Box::new(Button {
            width: 50,
            height: 10,
            label: String::from("OK"),
        }),
    ];
    let screen = Screen { components };
    screen.run();
}
$ cargo run -q
error[E0308]: mismatched types
   --> src/main.rs:27:18
    |
 27 |           Box::new(Button {
    |  _________--------_^
    | |         |
    | |         arguments to this function are incorrect
 28 | |             width: 50,
 29 | |             height: 10,
 30 | |             label: String::from("OK"),
 31 | |         }),
    | |_________^ expected `SelectBox`, found `Button`
    |
note: associated function defined here
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/boxed.rs:288:12
    |
288 |     pub fn new(x: T) -> Self {
    |            ^^^

error[E0308]: mismatched types
  --> src/main.rs:33:27
   |
33 |     let screen = Screen { components };
   |                           ^^^^^^^^^^ expected `Vec<Box<dyn Draw>>`, found `Vec<Box<SelectBox>>`
   |
   = note: expected struct `Vec<Box<(dyn Draw + 'static)>>`
              found struct `Vec<Box<SelectBox>>`
   = help: `SelectBox` implements `Draw` so you could box the found value and coerce it to the trait object `Box<dyn Draw>`, you will have to change the expected type as well

For more information about this error, try `rustc --explain E0308`.
error: could not compile `gui` (bin "gui") due to 2 previous errors
```

Two errors, both E0308:

- The first is at the second `Box::new`. `let components = vec![…]` says nothing about the type it wants, so the first element, a `Box<SelectBox>`, makes the elements `Box<SelectBox>`. The second `Box::new` must then make a `Box<SelectBox>`, and its argument is a `Button`: ``expected `SelectBox`, found `Button` ``. The note shows where `Box::new` is defined, line 288 of `boxed.rs` in the toolchain's copy of the standard library, `pub fn new(x: T) -> Self`: the `T` that was inferred as `SelectBox`.
- The second is at `Screen { components }`: ``expected `Vec<Box<dyn Draw>>`, found `Vec<Box<SelectBox>>` ``. A `Vec` of one is not coerced into a `Vec` of the other: a coercion changes one pointer, and here every element of the vector would have to change, from a one-word `Box<SelectBox>` to a two-word `Box<dyn Draw>`, as the sizes further down show. The note writes the expected type out in full, `Vec<Box<(dyn Draw + 'static)>>`, a `'static` that comes back at the end of this lesson.
- The help suggests boxing the value and changing the expected type, which doesn't fit here: the values are boxed already, and it's the `Vec`'s element type that has to be `Box<dyn Draw>` from the start.

A type on the `let` gives every element the type it should have:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let components: Vec<Box<dyn Draw>> = vec![
        Box::new(SelectBox {
            width: 75,
            height: 10,
            options: vec![String::from("Yes"), String::from("No")],
        }),
        Box::new(Button {
            width: 50,
            height: 10,
            label: String::from("OK"),
        }),
    ];
    let screen = Screen { components };
    screen.run();
}
$ cargo run -q
SelectBox 75x10: Yes | No
Button 50x10: [ OK ]
```

Where the coercion happens is in `vec!`'s source:

```console runnable
$ grep -n 'macro_rules! vec' $(rustc --print sysroot)/lib/rustlib/src/rust/library/alloc/src/macros.rs
43:macro_rules! vec {
$ sed -n '50,62p' $(rustc --print sysroot)/lib/rustlib/src/rust/library/alloc/src/macros.rs
    ($($x:expr),+ $(,)?) => (
        // Using `write_box_via_move` produces a dramatic improvement in stack usage for unoptimized
        // programs using this code path to construct large Vecs. We can't use `write_via_move`
        // because this entire invocation has to remain a call chain without `let` bindings, or else
        // inference and temporary lifetimes change and things break (see `vec-macro-rvalue-scope`,
        // `vec-macro-coercions`, and `autoderef-vec-box-fn-36786` tests).
        //
        // `box_assume_init_into_vec_unsafe` isn't actually safe but the way we use it here is. We
        // can't use an unsafe block as that would also wrap `$x`.
        $crate::boxed::box_assume_init_into_vec_unsafe(
            $crate::intrinsics::write_box_via_move($crate::boxed::Box::new_uninit(), [$($x),+])
        )
    );
```

- `rustc --print sysroot` prints where the toolchain is installed, and the standard library's source is under it, in `lib/rustlib/src`. `vec!` is defined at line 43 of `alloc/src/macros.rs`.
- Its third arm, for a list of expressions, `$($x:expr),+`, puts them in an array, `[$($x),+]`, which goes into a new box and becomes the `Vec`'s buffer. The comments are about stack use in debug builds.
- The Reference lists array literals among the places a coercion happens: "Array literals, where the array has type `[U; n]`. Each sub-expression in the array literal is a coercion site for coercion to type `U`." With the `let`'s type, `U` is `Box<dyn Draw>`, so each `Box::new(…)` is coerced. Without it, nothing says what `U` should be, and the first element's type is taken.

## `&dyn Draw` and `Rc<dyn Draw>`

`Box` is one of the pointers a trait object can be behind. A reference is another, and so is any smart pointer from [[smart-pointers]]. `main.rs` imports `Button` and `Draw`, and `std::rc::Rc`:

```console runnable
$ sed -n '/^fn draw_twice/,$p' src/main.rs
fn draw_twice(item: &dyn Draw) {
    item.draw();
    item.draw();
}

fn main() {
    let ok = Button {
        width: 50,
        height: 10,
        label: String::from("OK"),
    };
    let choice = SelectBox {
        width: 75,
        height: 10,
        options: vec![String::from("Yes"), String::from("No")],
    };

    let items: [&dyn Draw; 2] = [&choice, &ok];
    for item in items {
        item.draw();
    }
    draw_twice(&ok);

    let shared: Rc<dyn Draw> = Rc::new(Button {
        width: 20,
        height: 5,
        label: String::from("Help"),
    });
    let again = Rc::clone(&shared);
    again.draw();
    println!("{} owners", Rc::strong_count(&shared));
}
$ cargo run -q
SelectBox 75x10: Yes | No
Button 50x10: [ OK ]
Button 50x10: [ OK ]
Button 50x10: [ OK ]
Button 20x5: [ Help ]
2 owners
```

- `draw_twice(item: &dyn Draw)` takes a reference to any value whose type implements `Draw`. It's one function, not a generic one: there is one `draw_twice` in the binary, whatever it's called with.
- `let items: [&dyn Draw; 2] = [&choice, &ok];` is an array of two trait objects that borrow `choice` and `ok`. With the array's type given, each `&SelectBox` and `&Button` is coerced. The loop prints `SelectBox 75x10: Yes | No` and `Button 50x10: [ OK ]`.
- `draw_twice(&ok)` passes a `&Button` where a `&dyn Draw` is expected, a coercion at a function argument, and prints the button twice.
- `Rc::new(Button { … })` is an `Rc<Button>`, coerced to the `Rc<dyn Draw>` the `let` asks for. `Rc::clone` gives the same value a second owner. `again.draw()` prints `Button 20x5: [ Help ]`, and `Rc::strong_count` says `2 owners`.

A `&dyn Draw` borrows, a `Box<dyn Draw>` owns, and an `Rc<dyn Draw>` shares, as each pointer does for any other type.

## Why `dyn Draw` needs a pointer

The Reference: "Due to the opaqueness of which concrete type the value is of, trait objects are dynamically sized types. Like all DSTs, trait objects are used behind some type of pointer". A `dyn Draw` without one, in a `Vec` and in a variable:

```console runnable
$ sed -n '/^struct Panel/,$p' src/main.rs
struct Panel {
    items: Vec<dyn Draw>,
}

fn main() {
    let ok = Button {
        width: 50,
        height: 10,
        label: String::from("OK"),
    };
    let item: dyn Draw = ok;
}
$ cargo build -q
error[E0277]: the size for values of type `(dyn Draw + 'static)` cannot be known at compilation time
   --> src/main.rs:21:12
    |
 21 |     items: Vec<dyn Draw>,
    |            ^^^^^^^^^^^^^ doesn't have a size known at compile-time
    |
    = help: the trait `Sized` is not implemented for `(dyn Draw + 'static)`
note: required by an implicit `Sized` bound in `Vec`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/vec/mod.rs:436:16
    |
436 | pub struct Vec<T, #[unstable(feature = "allocator_api", issue = "32838")] A: Allocator = Global> {
    |                ^ required by the implicit `Sized` requirement on this type parameter in `Vec`

error[E0308]: mismatched types
  --> src/main.rs:30:26
   |
30 |     let item: dyn Draw = ok;
   |               --------   ^^ expected `dyn Draw`, found `Button`
   |               |
   |               expected due to this
   |
   = note: expected trait object `dyn Draw`
                    found struct `Button`
   = help: `Button` implements `Draw` so you could box the found value and coerce it to the trait object `Box<dyn Draw>`, you will have to change the expected type as well

error[E0277]: the size for values of type `dyn Draw` cannot be known at compilation time
  --> src/main.rs:30:9
   |
30 |     let item: dyn Draw = ok;
   |         ^^^^ doesn't have a size known at compile-time
   |
   = help: the trait `Sized` is not implemented for `dyn Draw`
   = note: all local variables must have a statically known size
help: consider borrowing here
   |
30 |     let item: &dyn Draw = ok;
   |               +

Some errors have detailed explanations: E0277, E0308.
For more information about an error, try `rustc --explain E0277`.
error: could not compile `gui` (bin "gui") due to 3 previous errors
```

- E0277 at `Vec<dyn Draw>`: ``the size for values of type `(dyn Draw + 'static)` cannot be known at compilation time``. A `SelectBox` and a `Button` could be different sizes, and so could a type that doesn't exist yet. The note points at `Vec`'s definition: ``required by an implicit `Sized` bound in `Vec` ``. The `Sized` docs: "All type parameters have an implicit bound of `Sized`." A `Vec` keeps its elements side by side, each the same size, and needs to know that size.
- E0308 at `let item: dyn Draw = ok;`: ``expected `dyn Draw`, found `Button` ``. A value is never coerced into a trait object, only a pointer to one. The help suggests the box.
- E0277 again, for the variable: "all local variables must have a statically known size". The Reference: "Variables, function parameters, const items, and static items must be `Sized`." The help, "consider borrowing here", adds the `&` to the type. `ok` would need one too: `let item: &dyn Draw = &ok;`.

## Two words: a fat pointer

The Reference: "Pointer types to DSTs are sized but have twice the size of pointers to sized types, since they also store metadata". A new component, `Checkbox`, and the sizes of the pointers:

```console runnable
$ sed -n '/^struct Checkbox/,$p' src/main.rs
struct Checkbox {
    checked: bool,
}

impl Draw for Checkbox {
    fn draw(&self) {
        println!("Checkbox: [{}]", if self.checked { "x" } else { " " });
    }
}

fn main() {
    println!("&Button: {} bytes", size_of::<&Button>());
    println!("&dyn Draw: {} bytes", size_of::<&dyn Draw>());
    println!("Box<dyn Draw>: {} bytes", size_of::<Box<dyn Draw>>());
    println!("Rc<dyn Draw>: {} bytes", size_of::<Rc<dyn Draw>>());

    let components: Vec<Box<dyn Draw>> = vec![
        Box::new(SelectBox {
            width: 75,
            height: 10,
            options: vec![String::from("Yes"), String::from("No")],
        }),
        Box::new(Button {
            width: 50,
            height: 10,
            label: String::from("OK"),
        }),
        Box::new(Checkbox { checked: true }),
    ];
    for component in &components {
        let item: &dyn Draw = &**component;
        println!("size {}, align {}", size_of_val(item), align_of_val(item));
    }
}
$ cargo run -q
&Button: 8 bytes
&dyn Draw: 16 bytes
Box<dyn Draw>: 16 bytes
Rc<dyn Draw>: 16 bytes
size 32, align 8
size 32, align 8
size 1, align 1
```

- `&Button: 8 bytes`: an address, on a 64-bit machine.
- `&dyn Draw`, `Box<dyn Draw>` and `Rc<dyn Draw>` are 16 bytes each: the address of the value and a second word. "Pointers to trait objects store a pointer to a vtable." A pointer with that extra word is called a **fat pointer**, or a wide one, as `&str` and `&[T]` are, with a length as their extra word.
- `size_of` and `size_of_val` need no `use`: the prelude has had them since Rust 1.80.
- `let item: &dyn Draw = &**component;` gets from a `&Box<dyn Draw>` to the `&dyn Draw` inside: one `*` for the reference, one for the `Box`, and `&` to borrow what's left. `size_of_val(component)` would have measured the `Box`.
- `size_of_val` docs: "Returns the size of the pointed-to value in bytes. … when `T` has no statically-known size, e.g., a slice `[T]` or a trait object, then `size_of_val` can be used to get the dynamically-known size." `align_of_val` does the same for the alignment.
- `size 32, align 8` for `SelectBox`: two `u32`s, 4 bytes each, and a `Vec<String>`, 24, aligned to 8 for the `Vec`'s pointer. `Button` is 32 too, with a `String` in place of the `Vec`. `Checkbox` holds one `bool`: `size 1, align 1`.

The compiler doesn't know which type is behind `item`, so `size_of_val` can't be worked out from the type. It reads the size from the second word's target.

## Inside a trait object: the vtable

The Reference describes what the second word points at. Each pointer to a trait object includes:

- "a pointer to an instance of a type `T` that implements `SomeTrait`"
- "a virtual method table, often just called a vtable, which contains, for each method of `SomeTrait` and its supertraits that `T` implements, a pointer to `T`'s implementation (i.e. a function pointer)."

`rust-gdb` can read one. `main` puts three components on the screen, a `SelectBox` and two `Button`s, and a gdb script stops at each `component.draw()`:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let screen = Screen {
        components: vec![
            Box::new(SelectBox {
                width: 75,
                height: 10,
                options: vec![
                    String::from("Yes"),
                    String::from("Maybe"),
                    String::from("No"),
                ],
            }),
            Box::new(Button {
                width: 50,
                height: 10,
                label: String::from("OK"),
            }),
            Box::new(Button {
                width: 50,
                height: 10,
                label: String::from("Cancel"),
            }),
        ],
    };

    screen.run();
}
$ cat vtable.gdb
set print symbol off
set print asm-demangle on
break src/lib.rs:12
run
print *component
print/x *(*component).vtable
info symbol (*(*component).vtable)[0]
info symbol (*(*component).vtable)[3]
continue
print *component
print/x *(*component).vtable
info symbol (*(*component).vtable)[0]
info symbol (*(*component).vtable)[3]
continue
print *component
$ cargo build -q
$ rust-gdb -q -batch -x vtable.gdb target/debug/gui
Breakpoint 1 at 0xc174: file src/lib.rs, line 12.
[Thread debugging using libthread_db enabled]
Using host libthread_db library "/usr/lib/aarch64-linux-gnu/libthread_db.so.1".

Breakpoint 1, gui::Screen::run (self=0xffffc6609060) at src/lib.rs:12
12	            component.draw();
$1 = alloc::boxed::Box<dyn gui::Draw, alloc::alloc::Global> {pointer: 0xaaaadef83220, vtable: 0xaaaad587dfb8}
$2 = [0xaaaad582945c, 0x20, 0x8, 0xaaaad582bacc]
core::ptr::drop_glue::<gui::SelectBox> in section .text of /home/learner/lab/gui/target/debug/gui
<gui::SelectBox as gui::Draw>::draw in section .text of /home/learner/lab/gui/target/debug/gui
SelectBox 75x10: Yes | Maybe | No

Breakpoint 1, gui::Screen::run (self=0xffffc6609060) at src/lib.rs:12
12	            component.draw();
$3 = alloc::boxed::Box<dyn gui::Draw, alloc::alloc::Global> {pointer: 0xaaaadef831f0, vtable: 0xaaaad587dfd8}
$4 = [0xaaaad5829414, 0x20, 0x8, 0xaaaad582c194]
core::ptr::drop_glue::<gui::Button> in section .text of /home/learner/lab/gui/target/debug/gui
<gui::Button as gui::Draw>::draw in section .text of /home/learner/lab/gui/target/debug/gui
Button 50x10: [ OK ]

Breakpoint 1, gui::Screen::run (self=0xffffc6609060) at src/lib.rs:12
12	            component.draw();
$5 = alloc::boxed::Box<dyn gui::Draw, alloc::alloc::Global> {pointer: 0xaaaadef83e80, vtable: 0xaaaad587dfd8}
```

`cargo build -q` builds the debug binary, `target/debug/gui`, with the debug information gdb reads. `rust-gdb` is gdb with Rust's pretty-printers loaded: `-q` leaves out its banner, `-x vtable.gdb` runs the commands in the file, and `-batch` exits when they're done. The script, line by line:

- `set print symbol off` stops gdb from naming the symbol beside each address it prints, and `set print asm-demangle on` makes it print the names it does give as Rust paths, not mangled `_R…` symbols.
- `break src/lib.rs:12` puts a breakpoint on line 12 of `lib.rs`, `component.draw();` in `run`, and `run` starts the program.
- `print *component` prints the `Box<dyn Draw>`. `print/x *(*component).vtable` prints, in hex, what its `vtable` field points at. `info symbol ADDRESS` names the function at an address: here the first and the fourth of those words.
- `continue` runs to the next stop. Each stop is one component.

The output:

- `Breakpoint 1 at 0xc174` is the breakpoint's place in the file before the program runs. `Thread debugging using libthread_db enabled` and the line after it are gdb loading its helper for threads, which it does for every program.
- `Breakpoint 1, gui::Screen::run (self=0xffffc6609060)`: stopped in `run`. `self` is the `Screen`'s address, on the stack, and the next line is the line about to run.
- `$1` is the first `Box<dyn Draw>`, its full type with its allocator, `Global`. Two fields: `pointer`, the `SelectBox` on the heap, and `vtable`.
- `$2` is the vtable, four words: an address, `0x20`, `0x8`, an address. `0x20` is 32 and `0x8` is 8: the `size 32, align 8` that `size_of_val` and `align_of_val` printed, which they read from here.
- The first word is `core::ptr::drop_glue::<gui::SelectBox>`, the code that drops a `SelectBox`: its `Vec` and the `String`s in it. When a `Box<dyn Draw>` is dropped, it calls this through the vtable, then frees the allocation with the size and alignment beside it. The fourth is `<gui::SelectBox as gui::Draw>::draw`, the one method of `Draw`. Both are `in section .text`, the program's code.
- `SelectBox 75x10: Yes | Maybe | No` is the `draw` that `continue` let run.
- At the second stop, `$3`, the first `Button`: a new `pointer`, and a `vtable` 32 bytes after the first one, `…dfd8` against `…dfb8`. `$4` holds `Button`'s drop glue, the same size and alignment, and `<gui::Button as gui::Draw>::draw`.
- At the third stop, `$5`, the second `Button`: another `pointer`, and the same `vtable` as the first `Button`. There is one vtable for each type that is used as a `dyn Draw`, made at compile time, and every trait object of that type points at it.

Your addresses will differ, and so will a second run's: Linux loads the program at a random place each time it starts. Distances inside the program stay the same, so the vtables are still 32 bytes apart, and the last three hex digits stay.

Where the vtables are is in gdb's list of the program's sections, `info files`:

```console runnable
$ cat where.gdb
set print symbol off
break src/lib.rs:12
run
print (*component).vtable
info files
$ rust-gdb -q -batch -x where.gdb target/debug/gui | grep -E '^\$1|\.data\.rel\.ro$'
$1 = (*mut [usize; 4]) 0xaaaac939dfb8
	0x0000aaaac939dd90 - 0x0000aaaac939fad8 is .data.rel.ro
```

- `print (*component).vtable` shows the field's type, `*mut [usize; 4]`: a pointer to four words.
- `info files` prints a line for each section of the program and of each library it loaded, with its address range. `grep` keeps `$1` and the lines that end in `.data.rel.ro`. A library's line goes on with `in` and the library's path, so only the program's own is left.
- The vtable, at `…dfb8` in this run, is between `…dd90` and `…fad8`: in the program's `.data.rel.ro`. That section holds data that is read-only once the program has started, but that has addresses in it, which can only be filled in after the program is loaded at its random place. The function addresses in a vtable are such data.

```diagram trait-object-layout
The lesson's Screen holds three Box<dyn Draw>: each is two words, a pointer to its value and a pointer to the vtable of the value's type. The two Buttons share one vtable.
```

## Static and dynamic dispatch

The Book: "The code that results from monomorphization is doing static dispatch, which is when the compiler knows what method you're calling at compile time. This is opposed to dynamic dispatch, which is when the compiler can't tell at compile time which method you're calling. In dynamic dispatch cases, the compiler emits code that at runtime will know which method to call."

Two functions in the library that draw a list, one generic and one with trait objects, and a `main` that uses both:

```console runnable
$ sed -n '/inline/,$p' src/lib.rs
#[inline(never)]
pub fn draw_each<T: Draw>(items: &[T]) {
    for item in items {
        item.draw();
    }
}

#[inline(never)]
pub fn draw_each_dyn(items: &[&dyn Draw]) {
    for item in items {
        item.draw();
    }
}
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let ok = Button {
        width: 50,
        height: 10,
        label: String::from("OK"),
    };
    let cancel = Button {
        width: 50,
        height: 10,
        label: String::from("Cancel"),
    };
    let choice = SelectBox {
        width: 75,
        height: 10,
        options: vec![String::from("Yes"), String::from("No")],
    };

    gui::draw_each(&[ok, cancel]);
    gui::draw_each(&[choice]);

    let help = Button {
        width: 20,
        height: 5,
        label: String::from("Help"),
    };
    let check = SelectBox {
        width: 30,
        height: 5,
        options: vec![String::from("On"), String::from("Off")],
    };
    gui::draw_each_dyn(&[&help, &check]);
}
$ cargo run -q
Button 50x10: [ OK ]
Button 50x10: [ Cancel ]
SelectBox 75x10: Yes | No
Button 20x5: [ Help ]
SelectBox 30x5: On | Off
$ nm -C target/debug/gui | grep ' gui::draw_each'
000000000000908c t gui::draw_each::<gui::Button>
00000000000090f0 t gui::draw_each::<gui::SelectBox>
000000000000c194 T gui::draw_each_dyn
```

- `draw_each<T: Draw>(items: &[T])` takes a slice of one type, whichever it is. `draw_each_dyn(items: &[&dyn Draw])` takes a slice of trait objects, whose values can be of any types.
- `#[inline(never)]` tells the compiler to keep each a function of its own, never copied into the code that calls it, so that `nm` and `objdump` can find it.
- `draw_each(&[ok, cancel])` draws two `Button`s, `draw_each(&[choice])` one `SelectBox`, and `draw_each_dyn(&[&help, &check])` a `Button` and a `SelectBox` from one slice.
- `nm -C` lists the binary's symbols with their names demangled, and `grep` keeps the `draw_each` ones, as in [[generics-and-traits]]. `draw_each::<gui::Button>` and `draw_each::<gui::SelectBox>`: monomorphization made a copy of the generic function for each type it was called with, in the binary that called it, `t`, a local symbol. `draw_each_dyn` is one function, `T`, a global symbol of the library, whatever the types of the values it's given.

The generic version takes one type per call:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let ok = Button {
        width: 50,
        height: 10,
        label: String::from("OK"),
    };
    let choice = SelectBox {
        width: 75,
        height: 10,
        options: vec![String::from("Yes"), String::from("No")],
    };

    gui::draw_each(&[ok, choice]);
}
$ cargo build -q
error[E0308]: mismatched types
  --> src/main.rs:32:26
   |
32 |     gui::draw_each(&[ok, choice]);
   |                          ^^^^^^ expected `Button`, found `SelectBox`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `gui` (bin "gui") due to 1 previous error
```

E0308, ``expected `Button`, found `SelectBox` ``: `T` is `Button`, from the first element. The Book: "A generic type parameter can be substituted with only one concrete type at a time, whereas trait objects allow for multiple concrete types to fill in for the trait object at runtime."

## The call through the vtable

With `main` back to the version that called both functions, built in release mode, `objdump` shows the code the compiler made for each:

```console runnable
$ cargo build -q --release
$ objdump -d -C --no-show-raw-insn target/release/gui | grep -A16 '<gui::draw_each_dyn>:'
00000000000092fc <gui::draw_each_dyn>:
    92fc:	cbz	x1, 9330 <gui::draw_each_dyn+0x34>
    9300:	stp	x29, x30, [sp, #-32]!
    9304:	stp	x20, x19, [sp, #16]
    9308:	mov	x29, sp
    930c:	add	x20, x0, x1, lsl #4
    9310:	mov	x19, x0
    9314:	ldp	x0, x8, [x19], #16
    9318:	ldr	x8, [x8, #24]
    931c:	blr	x8
    9320:	cmp	x19, x20
    9324:	b.ne	9314 <gui::draw_each_dyn+0x18>  // b.any
    9328:	ldp	x20, x19, [sp, #16]
    932c:	ldp	x29, x30, [sp], #32
    9330:	ret

0000000000009334 <<gui::Button as gui::Draw>::draw>:
$ objdump -d -C --no-show-raw-insn target/release/gui | grep -A12 '<gui::draw_each::<gui::Button>>:'
00000000000089a8 <gui::draw_each::<gui::Button>>:
    89a8:	stp	x29, x30, [sp, #-32]!
    89ac:	str	x19, [sp, #16]
    89b0:	mov	x29, sp
    89b4:	mov	x19, x0
    89b8:	bl	9334 <<gui::Button as gui::Draw>::draw>
    89bc:	add	x0, x19, #0x20
    89c0:	ldr	x19, [sp, #16]
    89c4:	ldp	x29, x30, [sp], #32
    89c8:	b	9334 <<gui::Button as gui::Draw>::draw>

00000000000089cc <gui::draw_each::<gui::SelectBox>>:
    89cc:	b	904c <<gui::SelectBox as gui::Draw>::draw>
```

- `cargo build --release` builds with optimizations, into `target/release`. `objdump -d` disassembles the program's code, `-C` demangles the names, and `--no-show-raw-insn` leaves out each instruction's bytes. `grep -A16` prints the line with the function's name and the 16 after it.
- The sandbox's machine is 64-bit Arm, aarch64, so these are Arm instructions. A slice comes in two registers: `x0`, the address of its first element, and `x1`, its length.
- `cbz x1, 9330`: an empty slice goes straight to the `ret` at `9330`. The two `stp` save the registers the function will use on the stack, `mov x29, sp` sets the frame pointer, and the two `ldp` at the end put the registers back.
- `add x20, x0, x1, lsl #4`: the end of the slice, its start plus the length times 16, since each `&dyn Draw` is 16 bytes. `x19` walks from the start.
- The loop is three instructions. `ldp x0, x8, [x19], #16` loads one element's two words: `x0`, the value's address, which becomes `draw`'s `self`, and `x8`, the vtable's. Then `x19` moves 16 bytes on. `ldr x8, [x8, #24]` loads the word 24 bytes into the vtable: the fourth, `draw`. `blr x8` calls whatever address that is. `cmp` and `b.ne` go round again until `x19` reaches the end.
- The last line is the start of the next function in the binary, `Button`'s `draw`.

On an x86-64 machine, `objdump` prints x86 instructions instead, with the same steps: two words from the slice, the word 24 bytes into the vtable, and a call to whatever address it holds.

The copy of `draw_each` for `Button`:

- No loop, and no length. This copy has one caller, `main`, which gives it two `Button`s, and the compiler, which can see that, made the code for exactly that.
- `bl 9334 <<gui::Button as gui::Draw>::draw>` calls `Button`'s `draw` directly, by its address. `add x0, x19, #0x20` moves to the next `Button`, 32 bytes on, the size of a `Button`, and `b 9334` jumps to `draw` for it, as the function's last call.
- The copy for `SelectBox`, one element, is a single jump to `SelectBox`'s `draw`.

Static dispatch lets the compiler see what's called and shape the code around it. The Book on the other kind: "This lookup incurs a runtime cost that doesn't occur with static dispatch. Dynamic dispatch also prevents the compiler from choosing to inline a method's code, which in turn prevents some optimizations". In return, `draw_each_dyn` is one function for every type, and one slice can mix them. "However, we did get extra flexibility in the code that we wrote in Listing 18-5 and were able to support in Listing 18-9, so it's a trade-off to consider."

## What a trait object forgets

A trait object knows its value's type implements `Draw`, and nothing else about it:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let components: Vec<Box<dyn Draw>> = vec![Box::new(Button {
        width: 50,
        height: 10,
        label: String::from("OK"),
    })];
    for component in &components {
        println!("{}", component.label);
    }
}
$ cargo build -q
error[E0609]: no field `label` on type `&Box<dyn Draw>`
  --> src/main.rs:27:34
   |
27 |         println!("{}", component.label);
   |                                  ^^^^^ unknown field

For more information about this error, try `rustc --explain E0609`.
error: could not compile `gui` (bin "gui") due to 1 previous error
```

E0609, ``no field `label` on type `&Box<dyn Draw>` ``. The error's page: "Attempted to access a nonexistent field in a struct." The value in the box is a `Button`, with a `label`, but the type `dyn Draw` has no fields, and the vtable has only `drop`, the size, the alignment and `draw`. The Book: "Trait objects differ from objects in other languages in that we can't add data to a trait object. Trait objects aren't as generally useful as objects in other languages: Their specific purpose is to allow abstraction across common behavior." What the code that holds a trait object needs from the value, the trait has to provide as a method.

## `dyn` is required

Change line 6 of `src/lib.rs` to leave out `dyn`:

```console runnable
$ grep -n 'components:' src/lib.rs
6:    pub components: Vec<Box<Draw>>,
$ cargo build -q
error[E0782]: expected a type, found a trait
 --> src/lib.rs:6:29
  |
6 |     pub components: Vec<Box<Draw>>,
  |                             ^^^^
  |
help: you can add the `dyn` keyword if you want a trait object
  |
6 |     pub components: Vec<Box<dyn Draw>>,
  |                             +++

For more information about this error, try `rustc --explain E0782`.
error: could not compile `gui` (lib) due to 1 previous error
```

- `grep -n` prints the matching line with its number: `Vec<Box<Draw>>`.
- E0782, "expected a type, found a trait". `Draw` is a trait, and a type is expected. The help adds `dyn`. The error's page: "Trait objects must include the `dyn` keyword." Without it, a trait object reads like a type named after the trait: "This makes it harder to see that `arg` is a trait object and not a simply a heap allocated type called `Foo`."
- The Reference: "Before the 2021 edition, the `dyn` keyword may be omitted. In the 2021 edition and beyond, the `dyn` keyword is required semantically." This package is edition 2024, from `cargo new`.

Put `dyn` back before going on.

## Trait objects and lifetimes

So far each trait object owned its value, or borrowed one that outlived it. A component that borrows its text, `Label`, added to `lib.rs`:

```console runnable
$ sed -n '/pub struct Label/,$p' src/lib.rs
pub struct Label<'a> {
    pub text: &'a str,
}

impl Draw for Label<'_> {
    fn draw(&self) {
        println!("Label: {}", self.text);
    }
}
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let name = String::from("Ana");
    let screen = Screen {
        components: vec![
            Box::new(Label { text: &name }),
            Box::new(Button {
                width: 50,
                height: 10,
                label: String::from("OK"),
            }),
            Box::new(SelectBox {
                width: 75,
                height: 10,
                options: vec![String::from("Yes"), String::from("No")],
            }),
        ],
    };
    screen.run();
}
$ cargo build -q
error[E0597]: `name` does not live long enough
  --> src/main.rs:24:36
   |
21 |     let name = String::from("Ana");
   |         ---- binding `name` declared here
...
24 |             Box::new(Label { text: &name }),
   |             -----------------------^^^^^---
   |             |                      |
   |             |                      borrowed value does not live long enough
   |             coercion requires that `name` is borrowed for `'static`
...
38 | }
   | - `name` dropped here while still borrowed
   |
   = note: due to object lifetime defaults, `Box<dyn Draw>` actually means `Box<(dyn Draw + 'static)>`

For more information about this error, try `rustc --explain E0597`.
error: could not compile `gui` (bin "gui") due to 1 previous error
```

- `Label<'a>` holds a `&'a str`, so its type has a lifetime parameter, as in [[lifetimes]]. `impl Draw for Label<'_>` implements `Draw` for a `Label` of any lifetime.
- `main` borrows `name` for the label, and puts the label on a `Screen` with a `Button` and a `SelectBox`.
- E0597, `` `name` does not live long enough ``. The error's page: "This error occurs because a value was dropped while it was still borrowed." The labels say why the borrow has to be that long: ``coercion requires that `name` is borrowed for `'static` ``, and the note: ``due to object lifetime defaults, `Box<dyn Draw>` actually means `Box<(dyn Draw + 'static)>` ``. `name` is dropped at the end of `main`, at line 38, and a `'static` borrow would have to last for the rest of the program.

The Reference: "Since a trait object can contain references, the lifetimes of those references need to be expressed as part of the trait object. This lifetime is written as `Trait + 'a`. There are defaults that allow this lifetime to usually be inferred with a sensible choice." For a trait with no lifetime bounds of its own, like `Draw`, the default depends on the pointer:

- "These two are the same because `Box<T>` has no lifetime bound on `T`": `Box<dyn Foo>` and `Box<dyn Foo + 'static>`. A `Box<dyn Draw>` may hold no borrow shorter than `'static`.
- "so are these, because `&'a T` requires `T: 'a`": `&'a dyn Foo` and `&'a (dyn Foo + 'a)`. A `&dyn Draw` may hold borrows as long as the reference itself, which is why `draw_twice(&ok)` and `[&choice, &ok]` needed nothing more.

The `'static` lesson of [[lifetimes]] met the same default in a function's signature: E0310, for a generic `T` boxed as a `Box<dyn Debug>`.

`Screen` can say the shorter lifetime, with a lifetime parameter of its own:

```console runnable
$ sed -n '/^pub struct Screen/,/^}/p; /^impl Screen/,/^}/p' src/lib.rs
pub struct Screen<'a> {
    pub components: Vec<Box<dyn Draw + 'a>>,
}
impl Screen<'_> {
    pub fn run(&self) {
        for component in self.components.iter() {
            component.draw();
        }
    }
}
$ cargo run -q
Label: Ana
Button 50x10: [ OK ]
SelectBox 75x10: Yes | No
```

- `Screen<'a>` holds `Vec<Box<dyn Draw + 'a>>`: boxes whose values may borrow for `'a`. `impl Screen<'_>` implements `run` for a `Screen` of any lifetime.
- `main` didn't change. `Screen { components: … }` infers `'a`, a lifetime no longer than `name`'s, and the screen is dropped before `name` is.
- `Label: Ana`, then the button and the select box.

## Enum, generic or trait object

Three ways to work with values of several types:

|  | Enum | Generic, `T: Draw` | Trait object, `dyn Draw` |
|---|---|---|---|
| The set of types | Fixed, the enum's variants | Open: any type that implements the trait | Open: any type that implements the trait |
| Adding a type | A new variant, and an arm in every `match` | An `impl` of the trait | An `impl` of the trait |
| Mixed types in one `Vec` | Yes | No, one type per use: E0308 | Yes |
| Which code runs | A `match` on the variant | Decided at compile time, a copy per type | Looked up in the vtable at run time |
| What code can reach | Each variant's fields, by `match` | The trait's methods | The trait's methods only: E0609 |
| Size | The largest variant, plus its tag | The type's own | A two-word pointer, with the value behind it |

The Book on choosing generics: "If you'll only ever have homogeneous collections, using generics and trait bounds is preferable because the definitions will be monomorphized at compile time to use the concrete types." An enum suits a set of types the code knows completely and matches on. A trait object suits a set that other code will add to, mixed in one place, called through the methods they share.

Not every trait can be a trait object. The Book: "Rust has some rules about where you can and cannot use dynamic dispatch, called dyn compatibility." They are the next lesson.

## Check yourself

```quiz
id: vec-of-two-types
question: "`vec![SelectBox { … }, Button { … }]` fails with E0308, though both types implement `Draw`. Why?"
options:
  - text: "A `Vec` holds one type, and the first element made it `SelectBox`"
    correct: true
  - text: "`Button` comes from the library and `SelectBox` from the program"
    why: "Which crate defines each doesn't matter. Two types from the same crate fail the same way: a `Vec`'s elements all have one type."
  - text: "`Draw` isn't in scope in `main.rs`"
    why: "It is, `use gui::{Button, Draw}`, and the error doesn't mention it: ``expected `SelectBox`, found `Button` ``."
explain: "Implementing the same trait doesn't make two types one type. `Vec<Box<dyn Draw>>` does: each element is a `Box<dyn Draw>`, whatever is in the box."
```

```quiz
id: trait-object-two-words
question: "On a 64-bit machine, `size_of::<&Button>()` is 8. What is `size_of::<&dyn Draw>()`, and why?"
options:
  - text: "16: the address of the value and the address of the vtable for its type"
    correct: true
  - text: "8: a reference is an address, whatever it points at"
    why: "The lesson printed `&dyn Draw: 16 bytes`. A pointer to a dynamically sized type carries a second word, its metadata."
  - text: "The size of the largest type that implements `Draw`, plus 8"
    why: "The value isn't in the pointer at all. `Box<dyn Draw>` and `Rc<dyn Draw>` were 16 bytes too."
explain: "The Reference: \"Pointer types to DSTs are sized but have twice the size of pointers to sized types, since they also store metadata … Pointers to trait objects store a pointer to a vtable.\""
```

```quiz
id: vtable-four-words
question: "`rust-gdb` printed `Button`'s vtable as four words. What are they, in order?"
options:
  - text: "A pointer to `Button`'s drop glue, its size, its alignment, a pointer to `<Button as Draw>::draw`"
    correct: true
  - text: "The `Button`'s `width`, `height`, and its `label`'s pointer and length"
    why: "Those are the value's fields, which are on the heap, behind the `Box`'s other word. The vtable belongs to the type, not to one `Button`."
  - text: "A pointer to `draw`, then three unused words"
    why: "`info symbol` named the first word `core::ptr::drop_glue::<gui::Button>`, and the middle two were `0x20` and `0x8`: 32 and 8, the size and alignment that `size_of_val` and `align_of_val` printed."
explain: "Drop, size and alignment are what any owner of a trait object needs to drop the value and free its memory. After them, one pointer for each method of the trait."
```

```quiz
id: vtable-per-type
question: "A `Screen` holds a `SelectBox` and two `Button`s. How many vtables do its three `Box<dyn Draw>` point at?"
options:
  - text: "Two: one for `SelectBox`, and one that both `Button`s share"
    correct: true
  - text: "Three, one per box"
    why: "The second and third boxes had the same `vtable`, `…dfd8`, and different `pointer`s. A vtable is made once per type, at compile time."
  - text: "One, for `Draw`"
    why: "The `SelectBox`'s vtable held `<gui::SelectBox as gui::Draw>::draw` and the `Button`'s `<gui::Button as gui::Draw>::draw`: each type has its own."
explain: "Each `Box<dyn Draw>` has its own `pointer`, to its own value, and a `vtable` pointer to the table for its value's type."
```

```quiz
id: let-type-coerces
question: "`let components = vec![Box::new(SelectBox { … }), Box::new(Button { … })];` fails, and `let components: Vec<Box<dyn Draw>> = vec![…]` with the same elements compiles. What does the type on the `let` change?"
options:
  - text: "It says what each element should be, so each `Box::new(…)` is coerced to `Box<dyn Draw>`"
    correct: true
  - text: "It makes `Box::new` box its argument as a trait object straight away"
    why: "`Box::new` still makes a `Box<SelectBox>` and a `Box<Button>`. The coercion turns each into a `Box<dyn Draw>` afterwards, in the array `vec!` builds."
  - text: "Nothing: the first version only fails because `components` is used later"
    why: "The first error is inside `vec!`, before `components` is used: the first element made `T` `SelectBox`, and the second `Box::new` was given a `Button`."
explain: "`vec!` puts its elements in an array literal, and the Reference: \"Each sub-expression in the array literal is a coercion site for coercion to type `U`.\" Without the `let`'s type, nothing says what `U` is."
```

```quiz
id: nm-generic-and-dyn
question: "`nm -C` lists `gui::draw_each::<gui::Button>`, `gui::draw_each::<gui::SelectBox>` and one `gui::draw_each_dyn`. Why one `draw_each_dyn`?"
options:
  - text: "It isn't generic: it calls `draw` through each element's vtable, so one function works for every type"
    correct: true
  - text: "It was only called once"
    why: "`draw_each` was called twice and has two copies because it was called with two types. A non-generic function has one copy however it's called."
  - text: "The compiler merged its copies for `Button` and `SelectBox`"
    why: "There were never copies to merge: `draw_each_dyn` takes `&[&dyn Draw]`, a type with no parameter to fill in."
explain: "Monomorphization makes a copy of a generic function per type. A trait object moves the choice of method to run time, so one function serves every type."
```

```quiz
id: blr-through-vtable
question: "In `draw_each_dyn`'s loop, `ldp x0, x8, [x19], #16` is followed by `ldr x8, [x8, #24]` and `blr x8`. What does `ldr x8, [x8, #24]` load?"
options:
  - text: "The pointer to the value's `draw`, the vtable's fourth word"
    correct: true
  - text: "The value's 24th byte"
    why: "`x8` holds the vtable's address, the second word of the `&dyn Draw`. The value's address went into `x0`, to be `draw`'s `self`."
  - text: "The size of the value"
    why: "The size is the vtable's second word, at offset 8. Offset 24 is the fourth word, and the next instruction calls it."
explain: "Each word is 8 bytes: drop at 0, size at 8, alignment at 16, `draw` at 24. `blr x8` calls whatever address was there."
```

```quiz
id: trait-object-no-field
question: "`component` is a `&Box<dyn Draw>` holding a `Button`. Why does `component.label` fail with E0609?"
options:
  - text: "Through a trait object, only the trait's methods can be reached, and `Draw` has no `label`"
    correct: true
  - text: "`label` is private"
    why: "`Button`'s fields are all `pub`. The error is ``no field `label` on type `&Box<dyn Draw>` ``: the type the code sees is `dyn Draw`, not `Button`."
  - text: "Fields can't be read through a `Box`"
    why: "They can: a `Box<Button>` would give `label` by deref. It's the `dyn Draw` that has no fields."
explain: "The Book: \"we can't add data to a trait object.\" A trait method that returns what the caller needs is the way to it."
```

```quiz
id: label-needs-static
question: "A `Label` borrows a `String` from `main`, and `Box::new(label)` goes into a `Vec<Box<dyn Draw>>`. Why E0597?"
options:
  - text: "`Box<dyn Draw>` means `Box<dyn Draw + 'static>`, so the label's borrow would have to be `'static`"
    correct: true
  - text: "A `Box` can't hold a value that borrows"
    why: "It can, with a lifetime on the trait object: `Box<dyn Draw + 'a>` compiled and printed `Label: Ana`."
  - text: "`name` is dropped before the screen"
    why: "The screen is declared after `name`, so it's dropped first. The note gives the reason: ``due to object lifetime defaults, `Box<dyn Draw>` actually means `Box<(dyn Draw + 'static)>` ``."
explain: "The Reference: `Box<dyn Foo>` and `Box<dyn Foo + 'static>` \"are the same because `Box<T>` has no lifetime bound on `T`\", while `&'a dyn Foo` is `&'a (dyn Foo + 'a)`."
```

```quiz
id: dyn-local-unsized
question: "Why is `let item: dyn Draw = ok;` an error, when `let item: &dyn Draw = &ok;` is fine?"
options:
  - text: "A local variable needs a size known at compile time, and `dyn Draw`'s depends on the value"
    correct: true
  - text: "`dyn` can only be written inside `Box<…>`"
    why: "`&dyn Draw`, `Rc<dyn Draw>` and `[&dyn Draw; 2]` all compiled in this lesson."
  - text: "`ok` would be moved"
    why: "Moving `ok` is allowed. The error is E0277: \"all local variables must have a statically known size\"."
explain: "The Reference: \"Variables, function parameters, const items, and static items must be `Sized`.\" A pointer to a `dyn Draw` has a known size, two words."
```

```command
id: objdump-release-gui
question: "Disassemble the release build of `gui`, `target/release/gui`, with the names demangled and without the bytes of each instruction."
accept: [objdump -d -C --no-show-raw-insn target/release/gui]
pattern: '^objdump (-d -C|-C -d|-dC|-Cd|--disassemble --demangle|--demangle --disassemble) --no-show-raw-insn target/release/gui$'
placeholder: objdump …
```

## Practice

```task
id: trait-object-shapes
title: Shapes in one list
goal: |
  `~/lab/crates/shapes` has a `Shape` trait, with a `name` and an `area`, implemented by `Circle` and `Rect`. A list of shapes of different types is a `&[Box<dyn Shape>]`. `Square` doesn't implement `Shape` yet, and the two functions are `todo!()`. Write:

  - `Shape` for `Square`: named `square`, with an area of `side * side`
  - `total_area(shapes)` returns the sum of the shapes' areas, and 0 for no shapes
  - `largest(shapes)` returns the shape with the largest area, borrowed from the list, or `None` for an empty list
hints:
  - "`shapes.iter()` gives a `&Box<dyn Shape>` for each shape, and `.map(|shape| shape.area()).sum()` adds the areas: the return type tells `sum` to make an `f64`."
  - "`f64` isn't `Ord`, since `NaN` is neither less than nor greater than anything, so `max` and `max_by_key` won't compare areas. `max_by(|a, b| a.area().total_cmp(&b.area()))` will: `total_cmp` puts every `f64` in an order."
  - "`max_by` gives an `Option<&Box<dyn Shape>>`. `.map(|shape| shape.as_ref())`, or `&**shape`, turns the `&Box<dyn Shape>` into the `&dyn Shape` to return, borrowed for as long as the list is."
folder: /home/learner/lab/crates/shapes
setup: |
  @include shared/trait-objects.sh
checks:
  - name: shapes passes the tests
    run: |
      sy-test /home/learner/lab/crates/shapes <<'RS'
      use shapes::{largest, total_area, Circle, Rect, Shape, Square};
      use std::f64::consts::PI;

      #[test]
      fn square_is_a_shape() {
          let square: Box<dyn Shape> = Box::new(Square { side: 3.0 });
          assert_eq!(square.name(), "square");
          assert_eq!(square.area(), 9.0);
      }

      #[test]
      fn total_of_mixed_shapes() {
          let shapes: Vec<Box<dyn Shape>> = vec![
              Box::new(Rect { width: 2.0, height: 3.0 }),
              Box::new(Square { side: 2.0 }),
              Box::new(Circle { radius: 1.0 }),
          ];
          let total = total_area(&shapes);
          assert!((total - (6.0 + 4.0 + PI)).abs() < 1e-9, "the total is {total}");
          assert_eq!(total_area(&[]), 0.0);
      }

      #[test]
      fn largest_borrows_from_the_list() {
          let shapes: Vec<Box<dyn Shape>> = vec![
              Box::new(Square { side: 3.0 }),
              Box::new(Circle { radius: 2.0 }),
              Box::new(Rect { width: 1.0, height: 10.0 }),
          ];
          let big = largest(&shapes).expect("the list has shapes");
          assert_eq!(big.name(), "circle");
          assert!(std::ptr::addr_eq(big, &*shapes[1]), "the circle in the list, not a copy");
          assert!(largest(&[]).is_none());
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/shapes
    expect: ok
solution: |
  cd /home/learner/lab/crates/shapes
  cat > src/lib.rs <<'RS'
  //! Shapes of different types, in one list of trait objects.

  use std::f64::consts::PI;

  /// A shape with a name and an area.
  pub trait Shape {
      fn name(&self) -> String;
      fn area(&self) -> f64;
  }

  pub struct Circle {
      pub radius: f64,
  }

  impl Shape for Circle {
      fn name(&self) -> String {
          String::from("circle")
      }

      fn area(&self) -> f64 {
          PI * self.radius * self.radius
      }
  }

  pub struct Rect {
      pub width: f64,
      pub height: f64,
  }

  impl Shape for Rect {
      fn name(&self) -> String {
          String::from("rect")
      }

      fn area(&self) -> f64 {
          self.width * self.height
      }
  }

  pub struct Square {
      pub side: f64,
  }

  impl Shape for Square {
      fn name(&self) -> String {
          String::from("square")
      }

      fn area(&self) -> f64 {
          self.side * self.side
      }
  }

  /// The sum of the shapes' areas.
  pub fn total_area(shapes: &[Box<dyn Shape>]) -> f64 {
      shapes.iter().map(|shape| shape.area()).sum()
  }

  /// The shape with the largest area, or `None` when there are none.
  pub fn largest(shapes: &[Box<dyn Shape>]) -> Option<&dyn Shape> {
      shapes
          .iter()
          .max_by(|a, b| a.area().total_cmp(&b.area()))
          .map(|shape| shape.as_ref())
  }
  RS
  cargo build
```

```task
id: trait-object-filters
title: A pipeline of filters
goal: |
  `~/lab/crates/filters` runs a text through filters, one after the other. A `Filter` turns a text into another, and a `Pipeline` holds its filters as `Box<dyn Filter>`, in the order they were added. Nothing implements `Filter` yet, and `then` and `run` are `todo!()`. Write:

  - `Filter` for `Trim`, which removes the whitespace at both ends, and for `Replace`, which replaces every `from` with `to`
  - `Filter` for every closure that takes a `&str` and returns a `String`, with one `impl`
  - `then(filter)` adds a filter at the end of the pipeline, and returns the pipeline, so that calls can be chained: `Pipeline::new().then(Trim).then(…)`
  - `run(text)` passes the text through each filter in the order they were added, and returns what comes out of the last one, or the text as it was when there are none
hints:
  - "`str` has the methods: `text.trim()` and `text.replace(&self.from, &self.to)`. `trim` returns a `&str`, and `.to_string()` makes the `String` to return."
  - "`impl<F: Fn(&str) -> String> Filter for F` implements `Filter` for every type that can be called that way, closures among them. Inside, `self(text)` calls the closure."
  - "`Box::new(filter)` with `filter: impl Filter` fails with E0310, ``the parameter type `impl Filter` may not live long enough``: the `Vec` holds `Box<dyn Filter>`, which means `Box<dyn Filter + 'static>`. The help adds the bound: `impl Filter + 'static`."
  - "`then(mut self, …)` takes the pipeline by value and may change it: push the box, then return `self`."
  - "In `run`, keep the text so far in a `String`, and replace it with what each filter returns: `text = filter.apply(&text);`."
folder: /home/learner/lab/crates/filters
setup: |
  @include shared/trait-objects.sh
checks:
  - name: filters passes the tests
    run: |
      sy-test /home/learner/lab/crates/filters <<'RS'
      use filters::{Filter, Pipeline, Replace, Trim};

      fn underscores() -> Replace {
          Replace {
              from: String::from(" "),
              to: String::from("_"),
          }
      }

      #[test]
      fn each_filter_alone() {
          assert_eq!(Trim.apply("  a b  "), "a b");
          assert_eq!(underscores().apply("a b c"), "a_b_c");
      }

      #[test]
      fn runs_in_the_order_added() {
          let trim_first = Pipeline::new().then(Trim).then(underscores());
          assert_eq!(trim_first.run("  a b c  "), "a_b_c");
          let trim_last = Pipeline::new().then(underscores()).then(Trim);
          assert_eq!(trim_last.run("  a b c  "), "__a_b_c__");
      }

      #[test]
      fn closures_are_filters() {
          let shout = |s: &str| s.to_uppercase();
          assert_eq!(shout.apply("hey"), "HEY");
          let pipeline = Pipeline::new()
              .then(Trim)
              .then(shout)
              .then(|s: &str| format!("{s}!"));
          assert_eq!(pipeline.run("  hey "), "HEY!");
      }

      #[test]
      fn no_filters_change_nothing() {
          assert_eq!(Pipeline::new().run(" as is "), " as is ");
          assert_eq!(Pipeline::default().run("x"), "x");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/filters
    expect: ok
solution: |
  cd /home/learner/lab/crates/filters
  cat > src/lib.rs <<'RS'
  //! A pipeline of text filters, each a trait object.

  /// Something that turns a text into another.
  pub trait Filter {
      fn apply(&self, text: &str) -> String;
  }

  /// Removes the whitespace at both ends.
  pub struct Trim;

  impl Filter for Trim {
      fn apply(&self, text: &str) -> String {
          text.trim().to_string()
      }
  }

  /// Replaces every `from` with `to`.
  pub struct Replace {
      pub from: String,
      pub to: String,
  }

  impl Filter for Replace {
      fn apply(&self, text: &str) -> String {
          text.replace(&self.from, &self.to)
      }
  }

  impl<F: Fn(&str) -> String> Filter for F {
      fn apply(&self, text: &str) -> String {
          self(text)
      }
  }

  /// Filters, run one after the other in the order they were added.
  #[derive(Default)]
  pub struct Pipeline {
      filters: Vec<Box<dyn Filter>>,
  }

  impl Pipeline {
      /// A pipeline with no filters.
      pub fn new() -> Pipeline {
          Pipeline::default()
      }

      /// Adds `filter` at the end, and returns the pipeline.
      pub fn then(mut self, filter: impl Filter + 'static) -> Pipeline {
          self.filters.push(Box::new(filter));
          self
      }

      /// Passes `text` through each filter, and returns what comes out of the last.
      pub fn run(&self, text: &str) -> String {
          let mut text = text.to_string();
          for filter in &self.filters {
              text = filter.apply(&text);
          }
          text
      }
  }
  RS
  cargo build
```

```task
id: trait-object-tee
title: A tee that borrows its sinks
goal: |
  `~/lab/crates/tee` has a `Tee`: a `fmt::Write` that writes everything written to it to several others, its sinks, the way the `tee` command copies its input to several files. It owns its sinks, as `Box<dyn fmt::Write>`, so once a `String` is added, nobody can read what was written to it. Make the `Tee` borrow its sinks instead, so that a `String` can be read once the `Tee` is no longer used, and write `write_str`:

  - `add(sink)` takes a `&mut` to any `fmt::Write`: a `String`, or a type of the caller's
  - `sinks()` returns how many sinks there are
  - `write_str(s)` writes `s` to each sink, in the order they were added. When a sink fails, it returns that sink's error and writes to none of the sinks after it
hints:
  - "A struct that holds references needs a lifetime parameter: `pub struct Tee<'a> { sinks: Vec<&'a mut dyn fmt::Write> }`. The trait object's lifetime defaults to the reference's, so a `&'a mut String` coerces to a `&'a mut dyn fmt::Write`."
  - "`impl<'a> Tee<'a>` for the methods, since `add` names `'a`. The `fmt::Write` impl doesn't name it: `impl fmt::Write for Tee<'_>`."
  - "`for sink in &mut self.sinks` gives a `&mut &mut dyn fmt::Write`, and `sink.write_str(s)?` calls the sink's `write_str` and returns the first error."
  - "`write!` and `writeln!` on a `fmt::Write` call `write_str` for each piece of text, so `write_str` is all they need."
folder: /home/learner/lab/crates/tee
setup: |
  @include shared/trait-objects.sh
checks:
  - name: tee passes the tests
    run: |
      sy-test /home/learner/lab/crates/tee <<'RS'
      use std::fmt::{self, Write};
      use tee::Tee;

      #[test]
      fn writes_to_every_sink() {
          let mut first = String::new();
          let mut second = String::new();
          let mut tee = Tee::new();
          tee.add(&mut first);
          tee.add(&mut second);
          assert_eq!(tee.sinks(), 2);
          write!(tee, "x = {}", 1).unwrap();
          tee.write_str("; done").unwrap();
          assert_eq!(first, "x = 1; done");
          assert_eq!(second, "x = 1; done");
      }

      struct Count(usize);

      impl Write for Count {
          fn write_str(&mut self, s: &str) -> fmt::Result {
              self.0 += s.chars().count();
              Ok(())
          }
      }

      #[test]
      fn sinks_of_different_types() {
          let mut text = String::new();
          let mut count = Count(0);
          let mut tee = Tee::new();
          tee.add(&mut text);
          tee.add(&mut count);
          writeln!(tee, "hello world").unwrap();
          assert_eq!(text, "hello world\n");
          assert_eq!(count.0, 12);
      }

      struct Full;

      impl Write for Full {
          fn write_str(&mut self, _: &str) -> fmt::Result {
              Err(fmt::Error)
          }
      }

      #[test]
      fn a_failing_sink_stops_the_write() {
          let mut full = Full;
          let mut text = String::new();
          let mut tee = Tee::new();
          tee.add(&mut full);
          tee.add(&mut text);
          assert!(write!(tee, "lost").is_err());
          assert_eq!(text, "", "nothing is written after the sink that failed");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/tee
    expect: ok
solution: |
  cd /home/learner/lab/crates/tee
  cat > src/lib.rs <<'RS'
  //! A writer that copies what is written to it to several others.

  use std::fmt;

  /// Writes everything written to it to each of its sinks.
  #[derive(Default)]
  pub struct Tee<'a> {
      sinks: Vec<&'a mut dyn fmt::Write>,
  }

  impl<'a> Tee<'a> {
      /// A tee with no sinks.
      pub fn new() -> Tee<'a> {
          Tee::default()
      }

      /// Adds a sink, after the others.
      pub fn add(&mut self, sink: &'a mut dyn fmt::Write) {
          self.sinks.push(sink);
      }

      /// How many sinks there are.
      pub fn sinks(&self) -> usize {
          self.sinks.len()
      }
  }

  impl fmt::Write for Tee<'_> {
      fn write_str(&mut self, s: &str) -> fmt::Result {
          for sink in &mut self.sinks {
              sink.write_str(s)?;
          }
          Ok(())
      }
  }
  RS
  cargo build
```
