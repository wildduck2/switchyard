---
id: disambiguation-and-supertraits
title: "Disambiguation and supertraits"
summary: "A type can have a method of its own and trait methods with the same name. This lesson calls each one by name, with `Trait::method(&value)` and `<Type as Trait>::function()`, and reads E0034, E0790 and E0283. It follows the order in which a method call is looked up, which makes an inherent method hide a trait's, and a trait out of scope invisible. Then it requires a supertrait, uses its items in a default method, a generic function and a trait object, and ends with the newtype pattern: what `Deref` gives a wrapper, and what it doesn't."
minutes: 55
objectives:
  - "Call a method or an associated function of a particular trait with fully qualified syntax, and read E0034, E0790 and E0283"
  - "Follow the order of method lookup: receiver types one at a time, inherent methods before trait methods, and only traits in scope"
  - "Require a supertrait, use its items in default methods, generic functions and trait objects, and read the E0277 it gives"
  - "Wrap an external type in a newtype to implement an external trait on it, and say what `Deref` adds to the wrapper and what it doesn't"
sources:
  - title: The Rust Programming Language, 20.2 Advanced Traits
    url: https://doc.rust-lang.org/book/ch20-02-advanced-traits.html
  - title: The Rust Reference, Method-call expressions
    url: https://doc.rust-lang.org/reference/expressions/method-call-expr.html
  - title: The Rust Reference, Paths
    url: https://doc.rust-lang.org/reference/paths.html#qualified-paths
  - title: The Rust Reference, Traits
    url: https://doc.rust-lang.org/reference/items/traits.html#supertraits
  - title: The Rust Reference, Type coercions
    url: https://doc.rust-lang.org/reference/type-coercions.html#unsized-coercions
  - title: The standard library, Deref
    url: https://doc.rust-lang.org/std/ops/trait.Deref.html
  - title: Rust error codes, E0034
    url: https://doc.rust-lang.org/error_codes/E0034.html
  - title: Rust error codes, E0790
    url: https://doc.rust-lang.org/error_codes/E0790.html
  - title: Rust error codes, E0283
    url: https://doc.rust-lang.org/error_codes/E0283.html
  - title: Rust error codes, E0061
    url: https://doc.rust-lang.org/error_codes/E0061.html
  - title: Rust error codes, E0599
    url: https://doc.rust-lang.org/error_codes/E0599.html
  - title: Rust error codes, E0277
    url: https://doc.rust-lang.org/error_codes/E0277.html
  - title: Rust error codes, E0596
    url: https://doc.rust-lang.org/error_codes/E0596.html
  - title: Rust error codes, E0308
    url: https://doc.rust-lang.org/error_codes/E0308.html
resources:
  - title: Rust Design Patterns, Deref polymorphism
    url: https://rust-unofficial.github.io/patterns/anti_patterns/deref.html
    kind: guide
    note: "The anti-pattern this lesson's `Wrapper` comes close to: `Deref` used to borrow another type's methods, as inheritance would. \"traits implemented by Foo are not automatically implemented for Bar, so this pattern interacts badly with bounds checking and thus generic programming.\" The page ends with the alternatives: write the methods out, or use a delegation crate."
  - title: Rust API Guidelines, C-DEREF
    url: https://rust-lang.github.io/api-guidelines/predictability.html#c-deref
    kind: guide
    note: "\"Only smart pointers implement Deref and DerefMut\": the rules for `Deref` \"are designed specifically to accommodate smart pointers, and so the traits should be used only for that purpose.\" Its examples include `String`, \"a smart pointer to str\"."
---

## Two traits, one method name

The Book: "Nothing in Rust prevents a trait from having a method with the same name as another trait’s method, nor does Rust prevent you from implementing both traits on one type." A type can have a method of its own with that name as well. The Book's example, in a new package:

```console runnable
$ cargo new flying
    Creating binary (application) `flying` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

- `cargo new flying` makes a binary package. Every package in this lesson is in `~/lab`, and each is a binary.

Two traits, `Pilot` and `Wizard`, each with a `fly` method, both implemented for `Human`, which has a `fly` of its own:

```console runnable
$ cat src/main.rs
trait Pilot {
    fn fly(&self);
}

trait Wizard {
    fn fly(&self);
}

struct Human;

impl Pilot for Human {
    fn fly(&self) {
        println!("This is your captain speaking.");
    }
}

impl Wizard for Human {
    fn fly(&self) {
        println!("Up!");
    }
}

impl Human {
    fn fly(&self) {
        println!("*waving arms furiously*");
    }
}

fn main() {
    let person = Human;
    person.fly();
}
$ cargo run -q
warning: trait `Pilot` is never used
 --> src/main.rs:1:7
  |
1 | trait Pilot {
  |       ^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

warning: trait `Wizard` is never used
 --> src/main.rs:5:7
  |
5 | trait Wizard {
  |       ^^^^^^

*waving arms furiously*
```

- `impl Pilot for Human` and `impl Wizard for Human` each give `Human` a `fly`, and `impl Human` gives it a third, an inherent method: one implemented on the type itself.
- `person.fly()` called the inherent one: `*waving arms furiously*`. The Book: "When we call fly on an instance of Human, the compiler defaults to calling the method that is directly implemented on the type".
- The two warnings say `trait `Pilot` is never used` and `trait `Wizard` is never used`: nothing calls their methods, so as far as the program goes, the traits could be deleted. The `note:` names the lint, `dead_code`, once for both.

### Naming the trait

To call a trait's `fly`, name the trait, and pass the value as the first argument:

```console runnable
$ sed -n '29,36p' src/main.rs
fn main() {
    let person = Human;
    Pilot::fly(&person);
    Wizard::fly(&person);
    person.fly();
    Human::fly(&person);
    <Human as Wizard>::fly(&person);
}
$ cargo run -q
This is your captain speaking.
Up!
*waving arms furiously*
*waving arms furiously*
Up!
```

- `sed -n '29,36p'` prints lines 29 to 36 of the file: the new `main`.
- `Pilot::fly(&person)` calls `Pilot`'s `fly` for `Human`: `This is your captain speaking.` A method is a function whose first parameter is `self`, so `&self` is passed as an ordinary argument, `&person`. Which impl to use comes from that argument's type, `&Human`.
- `Wizard::fly(&person)` calls `Wizard`'s: `Up!`.
- `person.fly()` and `Human::fly(&person)` both call the inherent one. The Book: "We could also write Human::fly(&person), which is equivalent to the person.fly() that we used in Listing 20-19, but this is a bit longer to write if we don’t need to disambiguate."
- `<Human as Wizard>::fly(&person)` names the type and the trait: `Wizard`'s `fly`, as implemented for `Human`. This is fully qualified syntax, the next section's subject. The traits are used now, so the warnings are gone.

### Two candidates and no inherent method

Without the inherent `fly`, `person.fly()` has two trait methods to choose from, and nothing that picks one:

```console runnable
$ grep -n '^impl' src/main.rs
11:impl Pilot for Human {
17:impl Wizard for Human {
$ cargo build -q
error[E0034]: multiple applicable items in scope
  --> src/main.rs:25:12
   |
25 |     person.fly();
   |            ^^^ multiple `fly` found
   |
note: candidate #1 is defined in an impl of the trait `Pilot` for the type `Human`
  --> src/main.rs:12:5
   |
12 |     fn fly(&self) {
   |     ^^^^^^^^^^^^^
note: candidate #2 is defined in an impl of the trait `Wizard` for the type `Human`
  --> src/main.rs:18:5
   |
18 |     fn fly(&self) {
   |     ^^^^^^^^^^^^^
help: disambiguate the method for candidate #1
   |
25 -     person.fly();
25 +     Pilot::fly(&person);
   |
help: disambiguate the method for candidate #2
   |
25 -     person.fly();
25 +     Wizard::fly(&person);
   |

For more information about this error, try `rustc --explain E0034`.
error: could not compile `flying` (bin "flying") due to 1 previous error
```

- `grep -n '^impl'` shows the impls left: `Pilot` on line 11 and `Wizard` on line 17. `impl Human` is gone.
- E0034, "The compiler doesn’t know what method to call because more than one method has the same prototype." `multiple `fly` found`, at line 25.
- The two `note:`s give the candidates, `candidate #1 is defined in an impl of the trait `Pilot` for the type `Human`` on line 12, and `candidate #2`, `Wizard`'s, on line 18.
- The two `help:`s are the fix, one per candidate: `Pilot::fly(&person)` or `Wizard::fly(&person)`. The `-` line is the one to remove, and the `+` line is its replacement.

A type implementing two traits whose methods share a name is not an error. Calling the name with the dot is, when no inherent method takes precedence.

## Associated functions without `self`

`Pilot::fly(&person)` works because the `&person` argument says which type's impl to use. An associated function with no `self` parameter has no such argument. The Book's example: an animal shelter that names every puppy Spot.

```console runnable
$ cargo new shelter
    Creating binary (application) `shelter` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

```console runnable
$ cat src/main.rs
trait Animal {
    fn baby_name() -> String;
}

struct Dog;

impl Dog {
    fn baby_name() -> String {
        String::from("Spot")
    }
}

impl Animal for Dog {
    fn baby_name() -> String {
        String::from("puppy")
    }
}

fn main() {
    println!("A baby dog is called a {}", Dog::baby_name());
}
$ cargo run -q
warning: trait `Animal` is never used
 --> src/main.rs:1:7
  |
1 | trait Animal {
  |       ^^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

A baby dog is called a Spot
```

- `trait Animal` has `baby_name`, an associated function that returns a `String` and takes no `self`.
- `impl Dog` gives `Dog` an inherent `baby_name`, `"Spot"`. `impl Animal for Dog` gives it the trait's, `"puppy"`.
- `Dog::baby_name()` is a path, and a path to `Dog`'s items finds the inherent one first: `A baby dog is called a Spot`. Nothing calls the trait's, so `Animal` is `never used`.

To get `"puppy"`, naming the trait the way `Pilot::fly` did isn't enough:

```console runnable
$ grep -n 'baby_name()' src/main.rs
2:    fn baby_name() -> String;
8:    fn baby_name() -> String {
14:    fn baby_name() -> String {
20:    println!("A baby dog is called a {}", Animal::baby_name());
$ cargo build -q
error[E0790]: cannot call associated function on trait without specifying the corresponding `impl` type
  --> src/main.rs:20:43
   |
 2 |     fn baby_name() -> String;
   |     ------------------------- `Animal::baby_name` defined here
...
20 |     println!("A baby dog is called a {}", Animal::baby_name());
   |                                           ^^^^^^^^^^^^^^^^^^^ cannot call associated function of trait
   |
help: use the fully-qualified path to the only available implementation
   |
20 |     println!("A baby dog is called a {}", <Dog as Animal>::baby_name());
   |                                           +++++++       +

For more information about this error, try `rustc --explain E0790`.
error: could not compile `shelter` (bin "shelter") due to 1 previous error
```

- `grep -n 'baby_name()'` shows the four `baby_name`s: the trait's declaration on line 2, `Dog`'s own on line 8, the impl's on line 14, and the call on line 20, now `Animal::baby_name()`.
- E0790, "You need to specify a specific implementation of the trait in order to call the method." `cannot call associated function of trait`: `Animal::baby_name` is declared on line 2, and has a body only in impls, one per type. With no argument to take a type from, rustc can't choose. The Book: "Because Animal::baby_name doesn’t have a self parameter, and there could be other types that implement the Animal trait, Rust can’t figure out which implementation of Animal::baby_name we want."
- The `help:` offers `<Dog as Animal>::baby_name()`, since `Dog` is `the only available implementation`. The `+` marks under the line show the characters it adds: `<Dog as ` and `>`.

With a second implementation, `Cat`, the help offers both:

```console runnable
$ sed -n '19,29p' src/main.rs
struct Cat;

impl Animal for Cat {
    fn baby_name() -> String {
        String::from("kitten")
    }
}

fn main() {
    println!("A baby dog is called a {}", Animal::baby_name());
}
$ cargo build -q
error[E0790]: cannot call associated function on trait without specifying the corresponding `impl` type
  --> src/main.rs:28:43
   |
 2 |     fn baby_name() -> String;
   |     ------------------------- `Animal::baby_name` defined here
...
28 |     println!("A baby dog is called a {}", Animal::baby_name());
   |                                           ^^^^^^^^^^^^^^^^^^^ cannot call associated function of trait
   |
help: use a fully-qualified path to one of the available implementations
   |
28 |     println!("A baby dog is called a {}", <Dog as Animal>::baby_name());
   |                                           +++++++       +
28 |     println!("A baby dog is called a {}", <Cat as Animal>::baby_name());
   |                                           +++++++       +

For more information about this error, try `rustc --explain E0790`.
error: could not compile `shelter` (bin "shelter") due to 1 previous error
```

- `sed -n '19,29p'` shows the new lines: `struct Cat`, an `impl Animal for Cat` whose `baby_name` is `"kitten"`, and the same `main`.
- The error is the same E0790, now at line 28. The `help:` says `use a fully-qualified path to one of the available implementations`, and gives two lines: `<Dog as Animal>` and `<Cat as Animal>`. The choice is the program's, and rustc won't make it.

### Fully qualified syntax

The Book: "In general, fully qualified syntax is defined as follows:"

```rust
<Type as Trait>::function(receiver_if_method, next_arg, ...);
```

The Reference: "Fully qualified paths allow for disambiguating the path for trait implementations and for specifying canonical paths." Written out, and with a generic function that gets the type from its type parameter:

```console runnable
$ sed -n '27,37p' src/main.rs
fn baby_name_of<A: Animal>() -> String {
    A::baby_name()
}

fn main() {
    println!("A baby dog is called a {}", <Dog as Animal>::baby_name());
    println!("A baby cat is called a {}", <Cat as Animal>::baby_name());
    println!("{} and {}", baby_name_of::<Dog>(), baby_name_of::<Cat>());
    println!("{}", Dog::baby_name());
}
$ cargo run -q
A baby dog is called a puppy
A baby cat is called a kitten
puppy and kitten
Spot
```

- `<Dog as Animal>::baby_name()` is the function from `Animal`'s impl for `Dog`: `A baby dog is called a puppy`. The Book: "we want to treat the Dog type as an Animal for this function call." `<Cat as Animal>::baby_name()` gives `kitten`.
- `fn baby_name_of<A: Animal>() -> String` calls `A::baby_name()`. Inside the function, `A` is a type parameter, and the only `baby_name` it has is the one from its bound, `Animal`, so `A::baby_name()` needs no `as`. `baby_name_of::<Dog>()` sets `A` to `Dog`, with the turbofish, `::<…>`: `puppy and kitten`.
- `Dog::baby_name()` still finds the inherent one: `Spot`. The shelter's own name and the trait's live side by side, each reachable.

The Book: "you’re allowed to omit any part of this syntax that Rust can figure out from other information in the program." Leaving out `::<Cat>` leaves rustc nothing to figure it out from:

```console runnable
$ grep -n 'baby_name_of' src/main.rs
27:fn baby_name_of<A: Animal>() -> String {
34:    println!("{} and {}", baby_name_of::<Dog>(), baby_name_of());
$ cargo build -q
error[E0283]: type annotations needed
  --> src/main.rs:34:50
   |
34 |     println!("{} and {}", baby_name_of::<Dog>(), baby_name_of());
   |                                                  ^^^^^^^^^^^^ cannot infer type of the type parameter `A` declared on the function `baby_name_of`
   |
   = note: the type must implement `Animal`
help: the following types implement trait `Animal`
  --> src/main.rs:13:1
   |
13 | impl Animal for Dog {
   | ^^^^^^^^^^^^^^^^^^^ `Dog`
...
21 | impl Animal for Cat {
   | ^^^^^^^^^^^^^^^^^^^ `Cat`
note: required by a bound in `baby_name_of`
  --> src/main.rs:27:20
   |
27 | fn baby_name_of<A: Animal>() -> String {
   |                    ^^^^^^ required by this bound in `baby_name_of`
help: consider specifying a concrete type for the type parameter `A`
   |
34 |     println!("{} and {}", baby_name_of::<Dog>(), baby_name_of::</* Type */>());
   |                                                              ++++++++++++++

For more information about this error, try `rustc --explain E0283`.
error: could not compile `shelter` (bin "shelter") due to 1 previous error
```

- `grep -n 'baby_name_of'` shows the definition on line 27 and the call on line 34, whose second call is now `baby_name_of()`.
- E0283, "The compiler could not infer a type and asked for a type annotation." `cannot infer type of the type parameter `A` declared on the function `baby_name_of``: the function takes no arguments, and its return type, `String`, doesn't mention `A`, so nothing at the call decides it.
- `the type must implement `Animal``, and the `help:` lists the types that do: `Dog`, from the impl on line 13, and `Cat`, on line 21. The `note:` points at the bound on line 27 that requires it.
- The last `help:` is the turbofish, with `/* Type */` for the type to choose.

## How a method call is looked up

`person.fly()` found the inherent `fly`, and failed with two trait methods. The Reference spells out the search. First: "The first step is to build a list of candidate receiver types. Obtain these by repeatedly dereferencing the receiver expression’s type, adding each type encountered to the list, then finally attempting an array unsized coercion at the end, and adding the result type if that is successful." Then: "Then, for each candidate T, add &T and &mut T to the list immediately after T." For a receiver of type `Human`, that's `Human`, `&Human` and `&mut Human`. And for each one in order:

> Then, for each candidate type T, search for a visible method with a receiver of that type in the following places:
>
> - T’s inherent methods (methods implemented directly on T).
> - Any of the methods provided by a visible trait implemented by T. If T is a type parameter, methods provided by trait bounds on T are looked up first. Then all remaining methods in scope are looked up.

The search stops at the first candidate type that has a method of the name. Inherent methods come before trait methods at each step, and each step is one receiver type. The Reference's own example of where that leads, in a new package:

```console runnable
$ cargo new lookup
    Creating binary (application) `lookup` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

```console runnable
$ cat src/main.rs
struct Foo {}

trait Bar {
    fn bar(&self);
}

impl Foo {
    fn bar(&mut self) {
        println!("In struct impl!")
    }
}

impl Bar for Foo {
    fn bar(&self) {
        println!("In trait impl!")
    }
}

fn main() {
    let mut f = Foo {};
    f.bar();
    Foo::bar(&mut f);
    Bar::bar(&f);
}
$ cargo run -q
In trait impl!
In struct impl!
In trait impl!
```

- `Foo` has an inherent `bar(&mut self)` and `Bar`'s `bar(&self)`.
- `f.bar()` printed `In trait impl!`. The Reference: "The below code will print “In trait impl!”, because &self methods are looked up first, the trait method is found before the struct’s &mut self method is found." The candidates are `Foo`, `&Foo`, `&mut Foo`. Nothing takes `self` by value, so the first step finds nothing. At `&Foo`, the trait's `bar(&self)` matches, and the search ends there. The inherent `bar` would only have come at `&mut Foo`.
- `Foo::bar(&mut f)` is a path, which finds the inherent `bar`: `In struct impl!`. `Bar::bar(&f)` names the trait: `In trait impl!`.

The order holds even when the method it finds can't be called. A `Collect` trait whose `insert` adds a `char` at the end, implemented for `String`:

```console runnable
$ cat src/main.rs
trait Collect {
    fn insert(&mut self, item: char);
}

impl Collect for String {
    fn insert(&mut self, item: char) {
        self.push(item);
    }
}

fn main() {
    let mut s = String::new();
    s.insert('é');
    println!("{s}");
}
$ cargo build -q
error[E0061]: this method takes 2 arguments but 1 argument was supplied
    --> src/main.rs:13:7
     |
  13 |     s.insert('é');
     |       ^^^^^^ --- argument #1 of type `usize` is missing
     |
note: method defined here
    --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/string.rs:1742:12
     |
1742 |     pub fn insert(&mut self, idx: usize, ch: char) {
     |            ^^^^^^
help: provide the argument
     |
  13 |     s.insert(/* usize */, 'é');
     |              ++++++++++++

For more information about this error, try `rustc --explain E0061`.
error: could not compile `lookup` (bin "lookup") due to 1 previous error
```

- `String` has an inherent `insert` already, and both it and `Collect`'s take `&mut self`, so both are found at the same step, `&mut String`. The inherent one comes first, and is chosen.
- E0061, "An invalid number of arguments was passed when calling a function." The method found is `String::insert`, `pub fn insert(&mut self, idx: usize, ch: char)`, line 1742 of the standard library's `string.rs`, which inserts a `char` at a byte index. `argument #1 of type `usize` is missing`.
- The `help:` would make the call fit that method, `s.insert(/* usize */, 'é')`, which isn't the one wanted at all. A method is chosen by its name and its receiver type. The arguments are checked against it after it's chosen.

Naming the trait skips the search:

```console runnable
$ grep -n 'insert(' src/main.rs
2:    fn insert(&mut self, item: char);
6:    fn insert(&mut self, item: char) {
13:    Collect::insert(&mut s, 'é');
$ cargo run -q
é
```

- `Collect::insert(&mut s, 'é')` on line 13 calls `Collect`'s `insert`, which pushes the `char`: `é`. The previous lesson's `Container` crate needed the same call for the same reason.

### A trait out of scope

The Reference's list searched "a visible trait": a trait has to be in scope for its methods to be found by the dot. A trait in a module, with the call outside it:

```console runnable
$ cat src/main.rs
mod shapes {
    pub trait Area {
        fn area(&self) -> f64;
    }

    pub struct Square(pub f64);

    impl Area for Square {
        fn area(&self) -> f64 {
            self.0 * self.0
        }
    }
}

fn main() {
    let square = shapes::Square(3.0);
    println!("{}", square.area());
}
$ cargo build -q
error[E0599]: no method named `area` found for struct `Square` in the current scope
  --> src/main.rs:17:27
   |
 3 |         fn area(&self) -> f64;
   |            ---- the method is available for `Square` here
...
 6 |     pub struct Square(pub f64);
   |     ----------------- method `area` not found for this struct
...
17 |     println!("{}", square.area());
   |                           ^^^^ method not found in `Square`
   |
   = help: items from traits can only be used if the trait is in scope
help: trait `Area` which provides `area` is implemented but not in scope; perhaps you want to import it
   |
 1 + use crate::shapes::Area;
   |

For more information about this error, try `rustc --explain E0599`.
error: could not compile `lookup` (bin "lookup") due to 1 previous error
```

- `mod shapes` declares a public trait `Area`, a public tuple struct `Square`, and `impl Area for Square`. `main` makes a `Square` through the path `shapes::Square`, and calls `square.area()`.
- E0599, "This error occurs when a method is used on a type which doesn’t implement it". Here `Square` does implement it: `the method is available for `Square` here`, on line 3. `items from traits can only be used if the trait is in scope`, and `Area` isn't in scope in `main`.
- The `help:` would import it: `use crate::shapes::Area;`, at line 1. With that line, `square.area()` would compile.

A path to the trait works without the import:

```console runnable
$ sed -n '15,18p' src/main.rs
fn main() {
    let square = shapes::Square(3.0);
    println!("{}", shapes::Area::area(&square));
}
$ cargo run -q
9
```

- `shapes::Area::area(&square)` names the trait by its path, so nothing needs to be in scope but `shapes`: `9`, 3 times 3. `{}` prints an `f64` with no fractional part as `9`.

## Supertraits

The Book: "Sometimes you might write a trait definition that depends on another trait: For a type to implement the first trait, you want to require that type to also implement the second trait. You would do this so that your trait definition can make use of the associated items of the second trait. The trait your trait definition is relying on is called a supertrait of your trait." The Book's `OutlinePrint`, which frames a value in stars using the value's `Display` text:

```console runnable
$ cargo new outline
    Creating binary (application) `outline` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

```console runnable
$ cat src/main.rs
use std::fmt;

trait OutlinePrint: fmt::Display {
    fn outline_print(&self) {
        let output = self.to_string();
        let len = output.len();
        println!("{}", "*".repeat(len + 4));
        println!("*{}*", " ".repeat(len + 2));
        println!("* {output} *");
        println!("*{}*", " ".repeat(len + 2));
        println!("{}", "*".repeat(len + 4));
    }
}

struct Point {
    x: i32,
    y: i32,
}

impl OutlinePrint for Point {}

fn main() {
    let p = Point { x: 1, y: 3 };
    p.outline_print();
}
$ cargo build -q
error[E0277]: `Point` doesn't implement `std::fmt::Display`
  --> src/main.rs:20:23
   |
20 | impl OutlinePrint for Point {}
   |                       ^^^^^ unsatisfied trait bound
   |
help: the trait `std::fmt::Display` is not implemented for `Point`
  --> src/main.rs:15:1
   |
15 | struct Point {
   | ^^^^^^^^^^^^
note: required by a bound in `OutlinePrint`
  --> src/main.rs:3:21
   |
 3 | trait OutlinePrint: fmt::Display {
   |                     ^^^^^^^^^^^^ required by this bound in `OutlinePrint`

error[E0277]: `Point` doesn't implement `std::fmt::Display`
  --> src/main.rs:24:7
   |
24 |     p.outline_print();
   |       ^^^^^^^^^^^^^ unsatisfied trait bound
   |
help: the trait `std::fmt::Display` is not implemented for `Point`
  --> src/main.rs:15:1
   |
15 | struct Point {
   | ^^^^^^^^^^^^
note: required by a bound in `OutlinePrint::outline_print`
  --> src/main.rs:3:21
   |
 3 | trait OutlinePrint: fmt::Display {
   |                     ^^^^^^^^^^^^ required by this bound in `OutlinePrint::outline_print`
 4 |     fn outline_print(&self) {
   |        ------------- required by a bound in this associated function

For more information about this error, try `rustc --explain E0277`.
error: could not compile `outline` (bin "outline") due to 2 previous errors
```

- `trait OutlinePrint: fmt::Display` declares `Display` a supertrait of `OutlinePrint`: any type that implements `OutlinePrint` must implement `Display` too. The Book: "This technique is similar to adding a trait bound to the trait."
- `outline_print` is a default method, with a body in the trait. It calls `self.to_string()`, which every `Display` type has, through `ToString`. `len` is the text's length, and the frame is `len + 4` stars wide: two stars and two spaces around the text.
- `impl OutlinePrint for Point {}` takes the default method, and `Point` has no `Display`. Two E0277s, "You tried to use a type which doesn’t implement some trait in a place which expected that trait." The first is at the impl, line 20: `required by a bound in `OutlinePrint``, the supertrait on line 3. The second is at the call on line 24, since `outline_print` itself requires `Self: Display` through the same bound.
- `help: the trait `std::fmt::Display` is not implemented for `Point``, pointing at the struct on line 15.

Implementing `Display` for `Point` satisfies it:

```console runnable
$ sed -n '22,32p' src/main.rs
impl fmt::Display for Point {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "({}, {})", self.x, self.y)
    }
}

fn main() {
    let p = Point { x: 1, y: 3 };
    p.outline_print();
}
$ cargo run -q
**********
*        *
* (1, 3) *
*        *
**********
```

- `sed -n '22,32p'` shows the new lines: `impl fmt::Display for Point`, which writes `(1, 3)`, and the same `main`.
- The frame: `(1, 3)` is 6 bytes, so 10 stars, a line of 8 spaces between two stars, `* (1, 3) *`, and the first two lines again. It's the Book's output, line for line.

### Why the supertrait

Without `: fmt::Display`, the trait's own body doesn't compile:

```console runnable
$ grep -n 'trait OutlinePrint' src/main.rs
3:trait OutlinePrint {
$ cargo build -q
error[E0599]: the method `to_string` exists for reference `&Self`, but its trait bounds were not satisfied
 --> src/main.rs:5:27
  |
5 |         let output = self.to_string();
  |                           ^^^^^^^^^ method cannot be called on `&Self` due to unsatisfied trait bounds
  |
  = note: the following trait bounds were not satisfied:
          `Self: std::fmt::Display`
          which is required by `Self: ToString`
          `&Self: std::fmt::Display`
          which is required by `&Self: ToString`
  = help: items from traits can only be used if the type parameter is bounded by the trait
help: the following trait defines an item `to_string`, perhaps you need to add a supertrait for it:
  |
3 | trait OutlinePrint: ToString {
  |                   ++++++++++

For more information about this error, try `rustc --explain E0599`.
error: could not compile `outline` (bin "outline") due to 1 previous error
```

- `grep -n` shows line 3 now reads `trait OutlinePrint {`.
- E0599, but not "no method found": `the method `to_string` exists for reference `&Self`, but its trait bounds were not satisfied`. Inside the trait, `Self` is any type that implements `OutlinePrint`, and nothing says that type is `Display`. `to_string` exists for `Display` types only: `Self: std::fmt::Display` `which is required by `Self: ToString``. The `&Self` lines are the same check for the reference.
- `items from traits can only be used if the type parameter is bounded by the trait`: `Self` in a trait is treated like a type parameter.
- The `help:` suggests a supertrait, `trait OutlinePrint: ToString`. That would work too, since `to_string` is all the body uses. `Display` is the Book's choice, which also gives `{}` formatting. `ToString` itself is implemented for every `Display` type, by a blanket impl in the standard library.

The capture puts `: fmt::Display` back after this build.

### What a bound on the subtrait gives

The Reference: "Supertraits are traits that are required to be implemented for a type to implement a specific trait. Furthermore, anywhere a generic or trait object is bounded by a trait, it has access to the associated items of its supertraits." A generic function bounded by `OutlinePrint` only:

```console runnable
$ sed -n '28,36p' src/main.rs
fn show_all<T: OutlinePrint>(items: &[T]) {
    for item in items {
        println!("{item} is {} bytes", item.to_string().len());
    }
}

fn main() {
    show_all(&[Point { x: 1, y: 3 }, Point { x: -10, y: 20 }]);
}
$ cargo run -q
warning: method `outline_print` is never used
 --> src/main.rs:4:8
  |
3 | trait OutlinePrint: fmt::Display {
  |       ------------ method in this trait
4 |     fn outline_print(&self) {
  |        ^^^^^^^^^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

(1, 3) is 6 bytes
(-10, 20) is 9 bytes
```

- `fn show_all<T: OutlinePrint>(items: &[T])` says nothing of `Display`, and `{item}` formats with `Display`, and `item.to_string()` uses it. The bound `T: OutlinePrint` implies `T: Display`.
- `(1, 3) is 6 bytes` and `(-10, 20) is 9 bytes`: `len()` counts bytes, and each character here is one byte.
- The warning: `method `outline_print` is never used`. `main` no longer calls it, and rustc points at the trait it's `in`.

### And a trait object

The same holds for `dyn OutlinePrint`, along with a second type, `Label`, whose text is `"café"`:

```console runnable
$ sed -n '28,52p' src/main.rs
struct Label(String);

impl fmt::Display for Label {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "{}", self.0)
    }
}

impl OutlinePrint for Label {}

fn as_display(item: &dyn OutlinePrint) -> &dyn fmt::Display {
    item
}

fn main() {
    let items: Vec<Box<dyn OutlinePrint>> = vec![
        Box::new(Point { x: 1, y: 3 }),
        Box::new(Label(String::from("café"))),
    ];
    for item in &items {
        println!("{item} {}", as_display(item.as_ref()));
        item.outline_print();
    }
}
$ cargo run -q
(1, 3) (1, 3)
**********
*        *
* (1, 3) *
*        *
**********
café café
*********
*       *
* café *
*       *
*********
```

- `sed -n '28,52p'` shows the new lines. `show_all` is gone. `struct Label(String)` implements `Display` by writing its string, and `OutlinePrint` with the default method.
- `items` is a `Vec<Box<dyn OutlinePrint>>`, holding a `Point` and a `Label`. A trait object is bounded by its trait, so `{item}` uses `Display` for `dyn OutlinePrint`, and the default `outline_print` runs for each.
- `fn as_display(item: &dyn OutlinePrint) -> &dyn fmt::Display` returns `item` as it is. That's trait upcasting, a coercion the Reference lists: "dyn T to dyn U, when U is one of T’s supertraits." The data pointer stays the same, and the vtable pointer becomes one for `Display`. `item.as_ref()` turns the `&Box<dyn OutlinePrint>` into a `&dyn OutlinePrint` to pass.
- `(1, 3) (1, 3)` and `café café`: the same text through both.
- The `café` frame is broken: 9 stars, a line of 7 spaces, and `* café *`, one character shorter than the lines around it. `len()` is the length in bytes, and `é` takes two bytes in UTF-8, so `café` is 5 bytes and 4 characters, and the frame is one character too wide. The second practice task frames by characters.

## The newtype pattern

[[generics-and-traits]] showed the orphan rule, which allows an impl of a trait for a type only if the trait or the type is local to the crate, and got around it with a newtype: a tuple struct with one field, which is a local type. The Book: "There is no runtime performance penalty for using this pattern, and the wrapper type is elided at compile time." Its example puts `Display` on a `Vec<String>`:

```console runnable
$ cargo new wrapper
    Creating binary (application) `wrapper` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

```console runnable
$ cat src/main.rs
use std::fmt;

struct Wrapper(Vec<String>);

impl fmt::Display for Wrapper {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "[{}]", self.0.join(", "))
    }
}

fn main() {
    let w = Wrapper(vec![String::from("hello"), String::from("world")]);
    println!("w = {w}");
}
$ cargo run -q
w = [hello, world]
```

- `struct Wrapper(Vec<String>)` is local, so `impl fmt::Display for Wrapper` is allowed, though `Display` and `Vec` are both the standard library's.
- `self.0.join(", ")` joins the strings in the field with `, `, and `write!` puts them in brackets: `w = [hello, world]`.

### What the wrapper doesn't have

The Book: "The downside of using this technique is that Wrapper is a new type, so it doesn’t have the methods of the value it’s holding." Asking it for the vector's length:

```console runnable
$ sed -n '11,14p' src/main.rs
fn main() {
    let w = Wrapper(vec![String::from("hello"), String::from("world")]);
    println!("w = {w}, {} words", w.len());
}
$ cargo build -q
error[E0599]: no method named `len` found for struct `Wrapper` in the current scope
  --> src/main.rs:13:37
   |
 3 | struct Wrapper(Vec<String>);
   | -------------- method `len` not found for this struct
...
13 |     println!("w = {w}, {} words", w.len());
   |                                     ^^^ method not found in `Wrapper`
   |
   = help: items from traits can only be used if the trait is implemented and in scope
   = note: the following trait defines an item `len`, perhaps you need to implement it:
           candidate #1: `ExactSizeIterator`
help: one of the expressions' fields has a method of the same name
   |
13 |     println!("w = {w}, {} words", w.0.len());
   |                                     ++

For more information about this error, try `rustc --explain E0599`.
error: could not compile `wrapper` (bin "wrapper") due to 1 previous error
```

- `sed -n '11,14p'` shows the new `main`, which calls `w.len()`.
- E0599, `no method named `len` found for struct `Wrapper``: a `Wrapper` has the methods of its own impls, and no others.
- The `note:` says that a trait defines a `len`, `ExactSizeIterator`, which `Wrapper` could implement. It isn't an iterator, so that's not the fix.
- The `help:` is: `w.0.len()`, `one of the expressions' fields has a method of the same name`.

### Deref

The Book: "If we wanted the new type to have every method the inner type has, implementing the Deref trait on the Wrapper to return the inner type would be a solution". [[smart-pointers]] implemented `Deref` for a box. For the wrapper:

```console runnable
$ grep -n '^use' src/main.rs
1:use std::fmt;
2:use std::ops::Deref;
$ sed -n '12,26p' src/main.rs
impl Deref for Wrapper {
    type Target = Vec<String>;

    fn deref(&self) -> &Vec<String> {
        &self.0
    }
}

fn main() {
    let w = Wrapper(vec![String::from("hello"), String::from("world")]);
    println!("w = {w}, {} words", w.len());
    println!("{} {}", w[0], w.join("-"));
    println!("{:?}", w.iter().map(|s| s.len()).collect::<Vec<_>>());
}
$ cargo run -q
w = [hello, world], 2 words
hello hello-world
[5, 5]
```

- `use std::ops::Deref;` on line 2 brings the trait into scope.
- `impl Deref for Wrapper` with `type Target = Vec<String>`, and `deref` returns a reference to the field.
- `w.len()` compiles now: `Wrapper` has no `len`, so method lookup dereferences it, through `Deref`, to a `Vec<String>`, which has one. That's the first step of the Reference's lookup, "repeatedly dereferencing the receiver expression’s type". `2 words`.
- `w[0]`: the Reference, for an index expression, "Just as with methods, Rust will also insert dereference operations on a repeatedly to find an implementation." `hello`.
- `w.join("-")` dereferences twice: `Wrapper` to `Vec<String>`, then `Vec<String>` to `[String]`, the slice that has `join`: `hello-world`.
- `w.iter().map(|s| s.len())` uses the slice's `iter`, and collects each word's length: `[5, 5]`.

`Deref` gives `&self` access to the inner value, and that's all. Three things that don't follow:

```console runnable
$ sed -n '20,24p' src/main.rs
fn main() {
    let mut w = Wrapper(vec![String::from("hello"), String::from("world")]);
    w.push(String::from("again"));
    println!("w = {w}");
}
$ cargo build -q
warning: variable does not need to be mutable
  --> src/main.rs:21:9
   |
21 |     let mut w = Wrapper(vec![String::from("hello"), String::from("world")]);
   |         ----^
   |         |
   |         help: remove this `mut`
   |
   = note: `#[warn(unused_mut)]` (part of `#[warn(unused)]`) on by default

error[E0596]: cannot borrow data in dereference of `Wrapper` as mutable
  --> src/main.rs:22:5
   |
22 |     w.push(String::from("again"));
   |     ^ cannot borrow as mutable
   |
   = help: trait `DerefMut` is required to modify through a dereference, but it is not implemented for `Wrapper`

For more information about this error, try `rustc --explain E0596`.
error: could not compile `wrapper` (bin "wrapper") due to 1 previous error; 1 warning emitted
```

- `w.push(…)` needs a `&mut Vec<String>`, and `Deref` gives only a `&Vec<String>`. E0596, "This error occurs because you tried to mutably borrow a non-mutable variable." Here it's `data in dereference of `Wrapper``, and `trait `DerefMut` is required to modify through a dereference, but it is not implemented for `Wrapper``.
- The warning, `variable does not need to be mutable`: the only use of `w` is the `deref`, which takes `&self`, so the `mut` on line 21 changes nothing.

```console runnable
$ sed -n '20,24p' src/main.rs
fn main() {
    let w = Wrapper(vec![String::from("hello"), String::from("world")]);
    let copy: Wrapper = w.clone();
    println!("{copy}");
}
$ cargo build -q
error[E0308]: mismatched types
  --> src/main.rs:22:25
   |
22 |     let copy: Wrapper = w.clone();
   |               -------   ^^^^^^^^^ expected `Wrapper`, found `Vec<String>`
   |               |
   |               expected due to this
   |
   = note: expected struct `Wrapper`
              found struct `Vec<String>`
help: try wrapping the expression in `Wrapper`
   |
22 |     let copy: Wrapper = Wrapper(w.clone());
   |                         ++++++++         +

For more information about this error, try `rustc --explain E0308`.
error: could not compile `wrapper` (bin "wrapper") due to 1 previous error
```

- `Wrapper` doesn't implement `Clone`, so `w.clone()` keeps looking, through `Deref`, and finds `Vec<String>`'s `clone`, which returns a `Vec<String>`.
- E0308, "Expected type did not match the received type." `expected `Wrapper`, found `Vec<String>``. The `help:` wraps the clone again: `Wrapper(w.clone())`. The traits a `Vec` implements are not the `Wrapper`'s, and the methods that come through `Deref` return the inner type's types.

```console runnable
$ sed -n '20,25p' src/main.rs
fn main() {
    let w = Wrapper(vec![String::from("hello"), String::from("world")]);
    for word in &w {
        println!("{word}");
    }
}
$ cargo build -q
error[E0277]: `&Wrapper` is not an iterator
  --> src/main.rs:22:17
   |
22 |     for word in &w {
   |                 ^^ `&Wrapper` is not an iterator
   |
   = help: the trait `Iterator` is not implemented for `&Wrapper`
   = note: required for `&Wrapper` to implement `IntoIterator`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `wrapper` (bin "wrapper") due to 1 previous error
```

- `for word in &w` isn't a method call: it calls `IntoIterator::into_iter(&w)`, which requires `&Wrapper: IntoIterator`. A trait bound doesn't dereference, so `Vec`'s impl isn't found.
- E0277, ``&Wrapper` is not an iterator`: `the trait `Iterator` is not implemented for `&Wrapper``, and every `Iterator` is `IntoIterator`, which is what `for` wanted: `required for `&Wrapper` to implement `IntoIterator``.
- `for word in w.iter()` would work, since that's a method call, as would `for word in &w.0`.

### Deref or not

`Deref` is the standard library's trait for smart pointers. Its documentation:

> In general, deref traits should be implemented if:
>
> - a value of the type transparently behaves like a value of the target type;
> - the implementation of the deref function is cheap; and
> - users of the type will not be surprised by any deref coercion behavior.
>
> In general, deref traits should not be implemented if:
>
> - the deref implementations could fail unexpectedly; or
> - the type has methods that are likely to collide with methods on the target type; or
> - committing to deref coercion as part of the public API is not desirable.

A newtype often exists to be a different type: one with fewer operations, or checks the inner type doesn't make. The Book: "If we didn’t want the Wrapper type to have all the methods of the inner type (for example, to restrict the Wrapper type’s behavior) we would have to implement just the methods we do want manually." A `Deref` to a slice, `[String]`, instead of the `Vec`, is a middle way: it gives the reading methods, `len`, indexing, `iter`, `join`, and no `push`, since a slice can't grow, even with `DerefMut`. The third practice task builds such a type.

## Check yourself

```quiz
id: inherent-first
question: "`Human` has an inherent `fly` and implements `Pilot` and `Wizard`, which each have a `fly`. What does `person.fly()` call?"
options:
  - text: "The inherent `fly`"
    correct: true
  - text: "Nothing: it's E0034, multiple applicable items"
    why: "That was the error after the inherent `fly` was removed. With it, the inherent method is found first and the call compiles: `*waving arms furiously*`."
  - text: "`Pilot`'s, whose impl comes first in the file"
    why: "The order of impls in a file doesn't matter. Inherent methods are searched before trait methods."
explain: "\"the compiler defaults to calling the method that is directly implemented on the type\". `Pilot::fly(&person)` and `Wizard::fly(&person)` reach the others."
```

```quiz
id: trait-path-method
question: "Which call runs `Wizard`'s `fly` for a `person: Human`?"
options:
  - text: "`Wizard::fly(&person)`"
    correct: true
  - text: "`Human::fly(&person)`"
    why: "That's the same as `person.fly()`: the inherent method, `*waving arms furiously*`."
  - text: "`person.Wizard::fly()`"
    why: "A method call takes a single name after the dot. A trait's method by name is a path call, with the receiver as the first argument."
explain: "The trait's path picks the trait, and the type of `&person` picks the impl. `<Human as Wizard>::fly(&person)` says both outright."
```

```quiz
id: e0790-why
question: "Why is `Animal::baby_name()` an error when `Dog` is the only type that implements `Animal`?"
options:
  - text: "It has no `self` argument, so nothing in the call says which type's impl to use"
    correct: true
  - text: "A trait's associated functions can't be called outside the trait"
    why: "They can, with a type: `<Dog as Animal>::baby_name()` printed `puppy`."
  - text: "`Dog`'s inherent `baby_name` hides the trait's"
    why: "`Dog::baby_name()` finds the inherent one, but `Animal::baby_name()` names the trait. The error was E0790, about the missing type."
explain: "\"there could be other types that implement the Animal trait\". The help only offered `<Dog as Animal>` because it was the one impl so far, and added `<Cat as Animal>` when there were two."
```

```quiz
id: qualified-syntax-parts
question: "In `<Dog as Animal>::baby_name()`, what does `Dog as Animal` say?"
options:
  - text: "Use the `baby_name` from `Animal`'s impl for `Dog`"
    correct: true
  - text: "Convert a `Dog` value into an `Animal` value first"
    why: "No value is converted: there is no `Dog` value in the call at all. The `<… as …>` is part of the path, and picks an impl."
  - text: "Call `Dog`'s inherent `baby_name`, and check that `Dog` implements `Animal`"
    why: "The inherent one is `Dog::baby_name()`, `Spot`. The qualified path printed `puppy`."
explain: "`<Type as Trait>::function(receiver_if_method, next_arg, ...)`. The Book: \"we want to treat the Dog type as an Animal for this function call.\""
```

```quiz
id: e0283-turbofish
question: "`fn baby_name_of<A: Animal>() -> String`. Why does `baby_name_of()` fail, while `baby_name_of::<Cat>()` works?"
options:
  - text: "No argument or return type mentions `A`, so only the turbofish can set it"
    correct: true
  - text: "Generic functions always need a turbofish"
    why: "Most don't: when an argument's type involves the parameter, rustc infers it. Here nothing does."
  - text: "Both `Dog` and `Cat` implement `Animal`, and rustc refuses to pick between impls"
    why: "Two impls aren't the problem: with only `Dog`'s impl, `baby_name_of()` is still E0283. A function's type parameter is set at the call, not chosen from the impls."
explain: "E0283: `cannot infer type of the type parameter `A``. The help listed the types that implement `Animal`, and suggested `baby_name_of::</* Type */>()`."
```

```quiz
id: lookup-ref-first
question: "`Foo` has an inherent `bar(&mut self)`, and `Bar`'s `bar(&self)`. With `let mut f = Foo {};`, what does `f.bar()` call?"
options:
  - text: "`Bar`'s `bar`: `&Foo` comes before `&mut Foo` in the lookup"
    correct: true
  - text: "The inherent `bar`: inherent methods always win"
    why: "Inherent methods win within one receiver type. The receiver types are tried in order, `Foo`, `&Foo`, `&mut Foo`, and the trait's `&self` method matches at `&Foo`, before the inherent one's turn."
  - text: "Neither: it's E0034, multiple applicable items"
    why: "The two are found at different steps, so there is never more than one candidate at once. It printed `In trait impl!`."
explain: "\"because &self methods are looked up first, the trait method is found before the struct’s &mut self method is found.\""
```

```quiz
id: lookup-arguments
question: "`trait Collect { fn insert(&mut self, item: char); }` is implemented for `String`. Why is `s.insert('é')` E0061?"
options:
  - text: "`String`'s own `insert(idx, ch)` is found first, and the arguments don't fit it"
    correct: true
  - text: "`Collect` isn't in scope"
    why: "It's defined in the same file, so it is. A trait out of scope gives E0599."
  - text: "rustc picks the method whose arguments fit, and none fit"
    why: "`Collect::insert` would fit. Lookup picks by the name and the receiver type only, and the inherent method comes first; its arguments are checked after."
explain: "Both methods take `&mut self`, so both are found at `&mut String`, and inherent methods are searched first. `Collect::insert(&mut s, 'é')` printed `é`."
```

```quiz
id: trait-in-scope
question: "`shapes::Square` implements `shapes::Area`. `main` has no `use`. Which line compiles?"
options:
  - text: "`shapes::Area::area(&square)`"
    correct: true
  - text: "`square.area()`"
    why: "E0599: `items from traits can only be used if the trait is in scope`. With `use crate::shapes::Area;` it would compile."
  - text: "`Square::area(&square)`"
    why: "`Square` isn't in scope either, only `shapes`. And `shapes::Square::area(&square)` looks up `area` on the type, which needs the trait in scope like the dot does."
explain: "A path that names the trait doesn't need it imported. The dot only searches traits in scope."
```

```quiz
id: supertrait-meaning
question: "What does `trait OutlinePrint: fmt::Display` require?"
options:
  - text: "Every type that implements `OutlinePrint` implements `Display` too"
    correct: true
  - text: "`OutlinePrint` implements `Display` for every type"
    why: "It implements nothing. `impl OutlinePrint for Point {}` was refused with E0277 until `Point` had its own `Display` impl."
  - text: "`OutlinePrint`'s methods are added to `Display`"
    why: "`Display` is unchanged. The bound goes the other way: an `OutlinePrint` type has `Display`'s items."
explain: "\"Supertraits are traits that are required to be implemented for a type to implement a specific trait.\" In exchange, the trait's methods, and any code bounded by it, can use `Display`."
```

```quiz
id: supertrait-in-generics
question: "`fn show_all<T: OutlinePrint>(items: &[T])` formats `{item}`. Why does that compile without `T: Display`?"
options:
  - text: "`Display` is a supertrait of `OutlinePrint`, so `T: OutlinePrint` implies it"
    correct: true
  - text: "`{}` works for every type"
    why: "It needs `Display`: `Point` had to implement it before `outline_print` would compile."
  - text: "Generic functions don't check their bounds until called"
    why: "A generic function's body is checked once, against its bounds. `{item}` compiled because the bounds include `Display`."
explain: "\"anywhere a generic or trait object is bounded by a trait, it has access to the associated items of its supertraits.\" That held for `dyn OutlinePrint` too, and `&dyn OutlinePrint` coerced to `&dyn fmt::Display`."
```

```quiz
id: outline-bytes
question: "The `café` frame was a character too wide. Why?"
options:
  - text: "`len()` counts bytes, and `é` is two bytes in UTF-8"
    correct: true
  - text: "`Display` for `Label` added a space"
    why: "It wrote `self.0` and nothing else: `café café` printed it next to itself with one space between."
  - text: "`repeat` counts characters, and `len` bytes, which disagree for spaces"
    why: "Stars and spaces are one byte each. The mismatch is in the text: 5 bytes, 4 characters."
explain: "The frame is `len + 4` wide, 9 stars, and the text line is 8 characters. `chars().count()` would count 4."
```

```quiz
id: newtype-orphan
question: "Why does `impl fmt::Display for Wrapper` compile, when `impl fmt::Display for Vec<String>` wouldn't?"
options:
  - text: "`Wrapper` is defined in this crate, so the orphan rule allows the impl"
    correct: true
  - text: "`Wrapper` derives `Display` from its field"
    why: "Nothing is derived: the impl writes `[`, the joined strings, and `]` itself."
  - text: "The orphan rule doesn't apply to binary crates"
    why: "It applies to every crate: `Display` and `Vec` both come from the standard library, so neither is local here."
explain: "An impl needs the trait or the type to be local. A one-field tuple struct makes a local type, at no runtime cost."
```

```quiz
id: deref-not-traits
question: "`Wrapper` implements `Deref<Target = Vec<String>>` and nothing else besides `Display`. Which of these compiles?"
options:
  - text: "`let n = w.len();`"
    correct: true
  - text: "`w.push(String::from(\"again\"));`"
    why: "E0596: pushing needs a `&mut Vec<String>`, and `Deref` only gives `&`. `DerefMut` would be required."
  - text: "`let copy: Wrapper = w.clone();`"
    why: "E0308: `Wrapper` isn't `Clone`, so `clone` came through `Deref` from `Vec<String>`, and returned a `Vec<String>`."
  - text: "`for word in &w {}`"
    why: "E0277: `for` needs `&Wrapper: IntoIterator`, a trait bound, and trait bounds don't look through `Deref`."
explain: "Method calls look through `Deref`, so `&self` methods of `Vec` and of `[String]` work. Traits and mutation don't come with it."
```

```command
id: explain-e0790
question: "Print rustc's long explanation of the error for calling a trait's associated function with no way to tell which type's impl to use."
accept: [rustc --explain E0790]
pattern: '^rustc --explain E0790( \| (head|less).*)?$'
placeholder: rustc …
```

## Practice

```task
id: shelter-qualified
title: Names and sounds by trait
goal: |
  `~/lab/crates/shelter` has the lesson's `Animal` trait, now with a `sound` method too, and a `Robot` trait with a `sound` of its own. `Dog` keeps the shelter's inherent `baby_name`, `"Spot"`, and `RoboDog` implements both traits. Write the three functions at the end, which are `todo!()`:

  - `baby_name_of::<A>()`, the baby name from `A`'s `Animal` impl: `"puppy"` for `Dog`, `"kitten"` for `Cat`, `"pup"` for `RoboDog`
  - `baby_names()`, the `Animal` baby names of a dog and of a cat, in that order
  - `both_sounds(&RoboDog)`, the animal's sound, then the robot's, with `, ` between them: `"woof, beep"`

  `Dog::baby_name()` must still be `"Spot"`.
hints:
  - "`baby_name_of` has a type parameter bounded by `Animal`, so `A::baby_name()` can only mean the trait's."
  - "`Dog::baby_name()` is the inherent one, and `Animal::baby_name()` is E0790. `<Dog as Animal>::baby_name()` names the type and the trait."
  - "`dog.sound()` is E0034, since `RoboDog` has two `sound`s. `Animal::sound(dog)` and `Robot::sound(dog)` pick one each: `dog` is already a reference."
folder: /home/learner/lab/crates/shelter
setup: |
  @include shared/disambiguation-and-supertraits.sh
checks:
  - name: shelter passes the tests
    run: |
      sy-test /home/learner/lab/crates/shelter <<'RS'
      use shelter::{Animal, Cat, Dog, RoboDog, baby_name_of, baby_names, both_sounds};

      #[test]
      fn baby_name_by_the_animal_impl() {
          assert_eq!(baby_name_of::<Dog>(), "puppy");
          assert_eq!(baby_name_of::<Cat>(), "kitten");
          assert_eq!(baby_name_of::<RoboDog>(), "pup");
      }

      #[test]
      fn a_dog_then_a_cat() {
          assert_eq!(baby_names(), ["puppy", "kitten"]);
      }

      #[test]
      fn the_shelter_still_calls_puppies_spot() {
          assert_eq!(Dog::baby_name(), "Spot");
      }

      #[test]
      fn a_robot_dog_makes_both_sounds() {
          assert_eq!(both_sounds(&RoboDog), "woof, beep");
          assert_eq!(Animal::sound(&RoboDog), "woof");
          assert_eq!(<Cat as Animal>::sound(&Cat), "meow");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/shelter
    expect: ok
solution: |
  cd /home/learner/lab/crates/shelter
  cat > src/lib.rs <<'RS'
  //! An animal shelter's names for its animals, and a robot dog that is an animal and a robot.

  /// What every animal has.
  pub trait Animal {
      /// What a young one of this kind is called.
      fn baby_name() -> String;

      /// The sound it makes.
      fn sound(&self) -> String;
  }

  /// What every robot has.
  pub trait Robot {
      /// The sound it makes.
      fn sound(&self) -> String;
  }

  pub struct Dog;

  impl Dog {
      /// The shelter calls every puppy Spot.
      pub fn baby_name() -> String {
          String::from("Spot")
      }
  }

  impl Animal for Dog {
      fn baby_name() -> String {
          String::from("puppy")
      }

      fn sound(&self) -> String {
          String::from("woof")
      }
  }

  pub struct Cat;

  impl Animal for Cat {
      fn baby_name() -> String {
          String::from("kitten")
      }

      fn sound(&self) -> String {
          String::from("meow")
      }
  }

  pub struct RoboDog;

  impl Animal for RoboDog {
      fn baby_name() -> String {
          String::from("pup")
      }

      fn sound(&self) -> String {
          String::from("woof")
      }
  }

  impl Robot for RoboDog {
      fn sound(&self) -> String {
          String::from("beep")
      }
  }

  /// What a young `A` is called, by its `Animal` impl.
  pub fn baby_name_of<A: Animal>() -> String {
      A::baby_name()
  }

  /// The `Animal` baby names of a dog and of a cat, in that order.
  pub fn baby_names() -> Vec<String> {
      vec![<Dog as Animal>::baby_name(), <Cat as Animal>::baby_name()]
  }

  /// A robot dog's two sounds, the animal's, then the robot's, with ", " between them.
  pub fn both_sounds(dog: &RoboDog) -> String {
      format!("{}, {}", Animal::sound(dog), Robot::sound(dog))
  }
  RS
  cargo build
```

```task
id: outline-chars
title: A frame that fits
goal: |
  `~/lab/crates/outline` has a `Point` and a `Label(String)`, both `Display`, and an empty trait, `OutlinePrint`, that both implement. Make it the lesson's trait, with the frame fixed:

  - every `OutlinePrint` type must be `Display`, and a type that isn't can't implement it
  - a default method `outline(&self) -> String`, the value's `Display` text framed in stars: five lines joined by `\n`, with no newline after the last, as wide as the text in characters, not bytes
  - a default method `outline_print(&self)` that prints the frame
  - `outline_all(items)`, which takes a slice of `&dyn OutlinePrint` and returns their frames, in order, each followed by a newline

  For `Point { x: 1, y: 3 }`, `outline()` is the Book's frame, and for `Label("café")`, every line is 8 characters wide.
hints:
  - "`pub trait OutlinePrint: fmt::Display` makes `Display` a supertrait. Then `self.to_string()` works in the default methods, and `impl OutlinePrint for` a type without `Display` is E0277."
  - "`output.chars().count()` is the width in characters. The frame is that plus 4: two stars and two spaces around the text."
  - "`format!(\"{stars}\\n{space}\\n* {output} *\\n{space}\\n{stars}\")` builds the five lines, with `stars` and `space` made by `repeat`."
  - "In `outline_all`, `item.outline()` works on a `&dyn OutlinePrint`: the default method is in the trait, so it's in the vtable."
folder: /home/learner/lab/crates/outline
setup: |
  @include shared/disambiguation-and-supertraits.sh
checks:
  - name: outline passes the tests
    run: |
      sy-test /home/learner/lab/crates/outline <<'RS'
      use outline::{Label, OutlinePrint, Point, outline_all};

      #[test]
      fn the_books_frame() {
          let frame = Point { x: 1, y: 3 }.outline();
          assert_eq!(frame, "**********\n*        *\n* (1, 3) *\n*        *\n**********");
      }

      #[test]
      fn as_wide_as_the_characters() {
          let frame = Label(String::from("café")).outline();
          let widths: Vec<usize> = frame.lines().map(|line| line.chars().count()).collect();
          assert_eq!(widths, [8, 8, 8, 8, 8]);
          assert_eq!(frame.lines().nth(2), Some("* café *"));
      }

      #[test]
      fn an_empty_label() {
          assert_eq!(Label(String::new()).outline(), "****\n*  *\n*  *\n*  *\n****");
      }

      #[test]
      fn all_the_frames_in_order() {
          let p = Point { x: -1, y: 0 };
          let l = Label(String::from("é"));
          let all = outline_all(&[&p, &l]);
          assert_eq!(all, format!("{}\n{}\n", p.outline(), l.outline()));
          assert_eq!(all.lines().count(), 10);
          assert_eq!(outline_all(&[]), "");
      }
      RS
    expect: ok
  - name: a type that isn't Display can't implement OutlinePrint
    run: |
      sy-test /home/learner/lab/crates/outline <<'RS' | grep -q 'error\[E0277\]' && echo refused || echo "OutlinePrint doesn't require Display"
      struct Silent;

      impl outline::OutlinePrint for Silent {}
      RS
    expect: refused
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/outline
    expect: ok
solution: |
  cd /home/learner/lab/crates/outline
  cat > src/lib.rs <<'RS'
  //! Values framed in a box of stars.

  use std::fmt;

  /// Types that can frame themselves in stars. The frame is built from the value's `Display`
  /// text, so every `OutlinePrint` type must be `Display` too.
  pub trait OutlinePrint: fmt::Display {
      /// The frame: five lines, with no newline after the last.
      fn outline(&self) -> String {
          let output = self.to_string();
          let width = output.chars().count();
          let stars = "*".repeat(width + 4);
          let space = format!("*{}*", " ".repeat(width + 2));
          format!("{stars}\n{space}\n* {output} *\n{space}\n{stars}")
      }

      /// Prints the frame.
      fn outline_print(&self) {
          println!("{}", self.outline());
      }
  }

  pub struct Point {
      pub x: i32,
      pub y: i32,
  }

  impl fmt::Display for Point {
      fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
          write!(f, "({}, {})", self.x, self.y)
      }
  }

  impl OutlinePrint for Point {}

  pub struct Label(pub String);

  impl fmt::Display for Label {
      fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
          write!(f, "{}", self.0)
      }
  }

  impl OutlinePrint for Label {}

  /// The items' frames, in order, each followed by a newline.
  pub fn outline_all(items: &[&dyn OutlinePrint]) -> String {
      let mut all = String::new();
      for item in items {
          all.push_str(&item.outline());
          all.push('\n');
      }
      all
  }
  RS
  cargo build
```

```task
id: words-newtype
title: A list that only grows by its rules
goal: |
  `~/lab/crates/wordlist` has `Words`, a newtype around a `Vec<String>` for a list of distinct words, kept in the order each was first added. Its field is private. Give it:

  - `add(&mut self, word)`, which adds a `&str` at the end, unless it's in the list already
  - `Display`, the words in brackets with `, ` between them: `[to, be]`, and `[]` for none
  - `FromIterator<&str>`, so that `.collect()` builds a `Words` from string slices, skipping repeats as `add` does
  - `Deref` to a slice of the words, so that `len`, `is_empty`, indexing, `iter`, `contains` and `join` work on a `Words`

  Nothing may add a word without `add`'s check: `w.push(…)` must not compile.
hints:
  - "`self.0.iter().any(|known| known == word)` says whether `word` is in the list. A `&String` compares with a `&str`."
  - "`impl<'a> FromIterator<&'a str> for Words` has one method, `fn from_iter<I: IntoIterator<Item = &'a str>>(words: I) -> Self`. Start from `Words::default()` and `add` each word."
  - "`impl Deref for Words` with `type Target = [String];`, and `&self.0` as the body: a `&Vec<String>` coerces to a `&[String]`. A slice has every reading method, and no `push`."
  - "A `Deref` to `Vec<String>` would give `push` too, as soon as there's a `DerefMut`. Without one, `push` is E0596, and with a slice it's E0599: either way it doesn't compile."
folder: /home/learner/lab/crates/wordlist
setup: |
  @include shared/disambiguation-and-supertraits.sh
checks:
  - name: wordlist passes the tests
    run: |
      sy-test /home/learner/lab/crates/wordlist <<'RS'
      use wordlist::Words;

      #[test]
      fn add_skips_a_word_already_there() {
          let mut w = Words::default();
          w.add("to");
          w.add("be");
          w.add("to");
          assert_eq!(w.to_string(), "[to, be]");
      }

      #[test]
      fn an_empty_list() {
          let w = Words::default();
          assert_eq!(w.to_string(), "[]");
          assert!(w.is_empty());
      }

      #[test]
      fn collect_distinct_words_in_order() {
          let w: Words = "to be or not to be".split(' ').collect();
          assert_eq!(w.to_string(), "[to, be, or, not]");
          assert_eq!(w.len(), 4);
      }

      #[test]
      fn read_through_deref() {
          let w: Words = ["fast", "safe", "fast"].into_iter().collect();
          assert_eq!(w[1], "safe");
          assert!(w.contains(&String::from("fast")));
          assert_eq!(w.iter().map(|word| word.len()).sum::<usize>(), 8);
          assert_eq!(w.join(" "), "fast safe");
      }
      RS
    expect: ok
  - name: push doesn't compile
    run: |
      sy-test /home/learner/lab/crates/wordlist <<'RS' | grep -q -E 'error\[E0(599|596)\]' && echo refused || echo "a word can still be pushed past add"
      #[test]
      fn push_past_add() {
          let mut w: wordlist::Words = ["a"].into_iter().collect();
          w.push(String::from("a"));
      }
      RS
    expect: refused
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/wordlist
    expect: ok
solution: |
  cd /home/learner/lab/crates/wordlist
  cat > src/lib.rs <<'RS'
  //! A list of distinct words, in the order they were first seen.

  use std::fmt;
  use std::ops::Deref;

  /// Distinct words, in the order they were first added. The field is private, so the only ways
  /// to add a word are the ones here, which skip a word already in the list.
  #[derive(Default)]
  pub struct Words(Vec<String>);

  impl Words {
      /// Adds `word` at the end, unless it's in the list already.
      pub fn add(&mut self, word: &str) {
          if !self.0.iter().any(|known| known == word) {
              self.0.push(word.to_string());
          }
      }
  }

  impl fmt::Display for Words {
      fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
          write!(f, "[{}]", self.0.join(", "))
      }
  }

  impl<'a> FromIterator<&'a str> for Words {
      fn from_iter<I: IntoIterator<Item = &'a str>>(words: I) -> Self {
          let mut list = Words::default();
          for word in words {
              list.add(word);
          }
          list
      }
  }

  impl Deref for Words {
      type Target = [String];

      fn deref(&self) -> &[String] {
          &self.0
      }
  }
  RS
  cargo build
```
