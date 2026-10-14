---
id: oop-patterns
title: "Object-oriented patterns"
summary: "Rust has objects and encapsulation, and no inheritance. This lesson builds the Book's `AveragedCollection` and reads the three errors its privacy gives, finds the NaN and the overflow privacy doesn't stop, and shows why an override can't call the default method it replaces. Then it writes the Book's blog post three ways: as the state pattern with `Box<dyn State>`, where every wrong call compiles and does nothing, as an enum, and as one type per state, where the same calls are compile errors. It reads every error along the way: why the `Option` and the lifetimes are there, why a default `approve` can't return `self`, and what Clippy says about each design."
minutes: 60
objectives:
  - "Say which of objects, encapsulation and inheritance Rust has, and what it has in place of inheritance"
  - "Keep a struct's invariant with private fields and methods, and read E0616, E0624 and E0451"
  - "Share code between a default method and an override through a function both call"
  - "Implement the state pattern with `Option<Box<dyn State>>`, `self: Box<Self>` and `Option::take`, and explain each"
  - "Encode states as types whose methods consume `self`, so that a wrong transition doesn't compile"
  - "Compare the trait-object, enum and type versions: where the rules live, what is checked when, and what each costs"
sources:
  - title: The Rust Programming Language, 18. Object-Oriented Programming Features
    url: https://doc.rust-lang.org/book/ch18-00-oop.html
  - title: The Rust Programming Language, 18.1 Characteristics of Object-Oriented Languages
    url: https://doc.rust-lang.org/book/ch18-01-what-is-oo.html
  - title: The Rust Programming Language, 18.3 Implementing an Object-Oriented Design Pattern
    url: https://doc.rust-lang.org/book/ch18-03-oo-design-patterns.html
  - title: Rust error codes, E0616
    url: https://doc.rust-lang.org/error_codes/E0616.html
  - title: Rust error codes, E0624
    url: https://doc.rust-lang.org/error_codes/E0624.html
  - title: Rust error codes, E0451
    url: https://doc.rust-lang.org/error_codes/E0451.html
  - title: Rust error codes, E0507
    url: https://doc.rust-lang.org/error_codes/E0507.html
  - title: Rust error codes, E0277
    url: https://doc.rust-lang.org/error_codes/E0277.html
  - title: Rust error codes, E0310
    url: https://doc.rust-lang.org/error_codes/E0310.html
  - title: Rust error codes, E0382
    url: https://doc.rust-lang.org/error_codes/E0382.html
  - title: Rust error codes, E0599
    url: https://doc.rust-lang.org/error_codes/E0599.html
resources:
  - title: The Typestate Pattern in Rust
    url: https://cliffle.com/blog/rust-typestate/
    kind: article
    note: "The types version of the blog, under its name: \"an API design pattern that encodes information about an object’s run-time state in its compile-time type.\" It shows why moves make the pattern work in Rust, and why C++, where a moved-from value is still usable, can't enforce it, then goes on to states that carry data and a state type parameter."
  - title: Rust Design Patterns, Deref polymorphism
    url: https://rust-unofficial.github.io/patterns/anti_patterns/deref.html
    kind: article
    note: "An anti-pattern you'll meet in code written by people who miss inheritance: \"Misuse the Deref trait to emulate inheritance between structs, and thus reuse methods.\" Method calls reach the inner struct, and nothing else of inheritance comes with it: \"This pattern does not introduce subtyping between Foo and Bar like inheritance in Java or C++ does.\""
---

## Is Rust object oriented?

The Book's chapter on object-oriented programming opens: "Many competing definitions describe what OOP is, and by some of these definitions Rust is object oriented but by others it is not." It takes the characteristics that "OOP languages share", "namely, objects, encapsulation, and inheritance", and checks each against Rust. This lesson does the same with code, then implements a design pattern from object-oriented languages, and a version that suits Rust better.

**Objects.** The Book quotes the definition of the Gang of Four's *Design Patterns*: "Object-oriented programs are made up of objects. An object packages both data and the procedures that operate on that data. The procedures are typically called methods or operations." By that definition, Rust has objects: "Structs and enums have data, and impl blocks provide methods on structs and enums." It doesn't call them objects, and nothing is missing.

**Encapsulation** and **inheritance** take the next two sections.

## Encapsulation: `AveragedCollection`

Encapsulation "means that the implementation details of an object aren’t accessible to code using that object." The Book's example is a list of `i32`s that keeps the average of its numbers in a field, so that reading the average doesn't add them all up. A library package for it:

```console runnable
$ cargo new averaged --lib
    Creating library `averaged` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

- `cargo new averaged --lib` makes a library package, `averaged`, with `src/lib.rs` and no `src/main.rs`. Every package in this lesson is in `~/lab`.
- `Creating library` says which kind. The `note:` line is printed by every `cargo new`, with the address of the reference for `Cargo.toml`'s keys.

The struct and its methods, the Book's Listing 18-2 with a `new` added, and a `src/main.rs` that uses them. A package with both files has two crates, as in [[modules-and-crates]]: the library, and a binary that reaches it as `averaged::`, from outside, as any other crate would:

```console runnable
$ cat src/lib.rs
pub struct AveragedCollection {
    list: Vec<i32>,
    average: f64,
}

impl AveragedCollection {
    pub fn new() -> AveragedCollection {
        AveragedCollection {
            list: Vec::new(),
            average: 0.0,
        }
    }

    pub fn add(&mut self, value: i32) {
        self.list.push(value);
        self.update_average();
    }

    pub fn remove(&mut self) -> Option<i32> {
        let result = self.list.pop();
        match result {
            Some(value) => {
                self.update_average();
                Some(value)
            }
            None => None,
        }
    }

    pub fn average(&self) -> f64 {
        self.average
    }

    fn update_average(&mut self) {
        let total: i32 = self.list.iter().sum();
        self.average = total as f64 / self.list.len() as f64;
    }
}
$ cat src/main.rs
use averaged::AveragedCollection;

fn main() {
    let mut numbers = AveragedCollection::new();
    numbers.add(4);
    numbers.add(9);
    numbers.add(5);
    println!("average {}", numbers.average());
    let last = numbers.remove();
    println!("removed {last:?}, average {}", numbers.average());
}
$ cargo run -q
average 6
removed Some(5), average 6.5
```

- `pub struct AveragedCollection` is public. Its fields, `list` and `average`, have no `pub`: only code in the module that defines them, here the whole of `lib.rs`, can read or write them.
- `new` is public, and returns an empty list with an average of `0.0`. The Book's listing has no `new`, and doesn't need one in the same module. A crate outside, like the binary, can't make an `AveragedCollection` without one, as shown below.
- `add` pushes the value and calls `update_average`. `remove` pops the last value: `pop` returns an `Option<i32>`, `None` for an empty list. If there was one, it updates the average and returns it.
- `average` returns the field, a copy of the `f64`, and nothing can change the field through it.
- `update_average` has no `pub`. It adds the list up into an `i32` with `iter().sum()`, converts the total and the length to `f64` with `as`, and divides.
- `cargo run -q` builds both crates and runs the binary. 4, 9 and 5 average to 6. `{}` prints an `f64` that has no fractional part without a `.0`: `average 6`.
- `remove` takes out the 5, the last number added: `Some(5)`, printed with `{last:?}`, and 4 and 9 average to 6.5.

The Book: "The public methods add, remove, and average are the only ways to access or modify data in an instance of AveragedCollection." Three things the binary might try, and the error each gives. Pushing to the list directly:

```console runnable
$ grep -n 'numbers.list' src/main.rs
8:    numbers.list.push(100);
$ cargo build -q
error[E0616]: field `list` of struct `AveragedCollection` is private
 --> src/main.rs:8:13
  |
8 |     numbers.list.push(100);
  |             ^^^^ private field

For more information about this error, try `rustc --explain E0616`.
error: could not compile `averaged` (bin "averaged") due to 1 previous error
```

- `grep -n` prints the line with its number: line 8 of `main.rs` is now `numbers.list.push(100);`.
- E0616: "Attempted to access a private field on a struct." The label is `private field`. A push that skipped `update_average` would have left the average stale, which is what the privacy is for: "otherwise, the average field might become out of sync when the list changes."

Calling the private method:

```console runnable
$ grep -n 'update_average' src/main.rs
8:    numbers.update_average();
$ cargo build -q
error[E0624]: method `update_average` is private
  --> src/main.rs:8:13
   |
 8 |     numbers.update_average();
   |             ^^^^^^^^^^^^^^ private method
   |
  ::: src/lib.rs:34:5
   |
34 |     fn update_average(&mut self) {
   |     ---------------------------- private method defined here

For more information about this error, try `rustc --explain E0624`.
error: could not compile `averaged` (bin "averaged") due to 1 previous error
```

- E0624: "A private item was used outside of its scope." `private method`, and the `::: src/lib.rs:34:5` block shows the method's definition in the other file: `private method defined here`.

Building one with a struct literal, an average of 100 for the numbers 1, 2 and 3:

```console runnable
$ cat src/main.rs
use averaged::AveragedCollection;

fn main() {
    let numbers = AveragedCollection {
        list: vec![1, 2, 3],
        average: 100.0,
    };
    println!("average {}", numbers.average());
}
$ cargo build -q
error[E0451]: fields `list` and `average` of struct `AveragedCollection` are private
 --> src/main.rs:5:9
  |
4 |     let numbers = AveragedCollection {
  |                   ------------------ in this type
5 |         list: vec![1, 2, 3],
  |         ^^^^ private field
6 |         average: 100.0,
  |         ^^^^^^^ private field

For more information about this error, try `rustc --explain E0451`.
error: could not compile `averaged` (bin "averaged") due to 1 previous error
```

- E0451: "A struct constructor with private fields was invoked." Each private field is labeled, and `in this type` points at the struct's name. A struct literal needs every field to be visible, which is why `new` has to exist: with private fields, it's the only way for another crate to make one.

What the privacy buys: "Because we’ve encapsulated the implementation details of the struct AveragedCollection, we can easily change aspects, such as the data structure, in the future." The list could become a `HashSet<i32>`, and the binary would build unchanged: it never names `list`.

### What Clippy says about `new`

```console runnable
$ cargo clippy -q
warning: you should consider adding a `Default` implementation for `AveragedCollection`
  --> src/lib.rs:7:5
   |
 7 | /     pub fn new() -> AveragedCollection {
 8 | |         AveragedCollection {
 9 | |             list: Vec::new(),
10 | |             average: 0.0,
11 | |         }
12 | |     }
   | |_____^
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#new_without_default
   = note: `#[warn(clippy::new_without_default)]` on by default
help: try adding this
   |
38 ~ }
39 + 
40 + impl Default for AveragedCollection {
41 +     fn default() -> Self {
42 +         Self::new()
43 +     }
44 + }
   |
```

- `new_without_default`: a public `new()` that takes no arguments, on a type with no `Default`. Code that is generic over `T: Default`, or a struct with `#[derive(Default)]` that holds one, can't make an `AveragedCollection`.
- `help: try adding this` shows the lines to add after line 38, the file's last `}`: an `impl Default` whose `default` calls `new`.
- The other way is `#[derive(Default)]` on the struct: an empty `Vec` and `0.0`, which is what `new` returns. The practice starters have one or the other, since `sy-lint` makes every Clippy warning an error.

### What privacy doesn't fix

Privacy keeps the average in step with the list. It doesn't make the average right. A new collection, then one number, then none:

```console runnable
$ cat src/main.rs
use averaged::AveragedCollection;

fn main() {
    let mut numbers = AveragedCollection::new();
    println!("new: {}", numbers.average());
    numbers.add(7);
    println!("one number: {}", numbers.average());
    numbers.remove();
    println!("none left: {}", numbers.average());
}
$ cargo run -q
new: 0
one number: 7
none left: NaN
```

- `new: 0` is the `0.0` that `new` put in the field.
- `one number: 7` is 7 divided by 1.
- `none left: NaN`: after the last `remove`, `update_average` divides a total of 0 by a length of 0, and 0.0 / 0.0 in `f64` is NaN, "not a number". A list with no numbers has an average of 0 or NaN, depending on whether it ever had one.

And numbers near the top of `i32`:

```console runnable
$ cat src/main.rs
use averaged::AveragedCollection;

fn main() {
    let mut numbers = AveragedCollection::new();
    numbers.add(i32::MAX);
    println!("one number: {}", numbers.average());
    numbers.add(i32::MAX);
    println!("two numbers: {}", numbers.average());
}
$ cargo run -q
one number: 2147483647

thread 'main' (5502) panicked at /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/iter/traits/accum.rs:206:1:
attempt to add with overflow
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- One `i32::MAX`, 2147483647, averages to itself.
- Two overflow the `i32` that `sum` adds into, and a debug build checks: `attempt to add with overflow`. The panic is reported where the addition is, in the standard library's `accum.rs`, which implements `Sum` for the integer types. `(2059)` is the operating system's ID for the thread, different on every run, and the program stops before the second line.

Both bugs are inside `lib.rs`, and so is the fix: `average()` returning an `Option<f64>`, and a total kept in an `i64`. The binary has to change for the new return type, but nothing else can have depended on the fields, since nothing else could reach them. The third practice task makes that change.

## Inheritance: default methods

"If a language must have inheritance to be object oriented, then Rust is not such a language. There is no way to define a struct that inherits the parent struct’s fields and method implementations without using a macro." The Book names two reasons to reach for inheritance, and what Rust has for each:

- **Reusing code.** "You can do this in a limited way in Rust code using default trait method implementations": a trait's method with a body, which every type that implements the trait gets, and can override, "similar to a child class overriding the implementation of a method inherited from a parent class."
- **Polymorphism**, "to enable a child type to be used in the same places as the parent type." Rust has generics with trait bounds, "sometimes called bounded parametric polymorphism", and trait objects, the first lesson of this module: "Rust takes the different approach of using trait objects instead of inheritance to achieve polymorphism at runtime."

A binary package, with a trait whose `greet` has a default body:

```console runnable
$ cargo new greet
    Creating binary (application) `greet` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
trait Greet {
    fn name(&self) -> String;

    fn greet(&self) -> String {
        format!("hello, {}", self.name())
    }
}

struct Plain;

struct Loud;

impl Greet for Plain {
    fn name(&self) -> String {
        String::from("plain")
    }
}

impl Greet for Loud {
    fn name(&self) -> String {
        String::from("loud")
    }

    fn greet(&self) -> String {
        format!("HELLO, {}!", self.name().to_uppercase())
    }
}

fn main() {
    let greeters: Vec<Box<dyn Greet>> = vec![Box::new(Plain), Box::new(Loud)];
    for greeter in &greeters {
        println!("{}", greeter.greet());
    }
}
$ cargo run -q
hello, plain
HELLO, LOUD!
```

- `fn name(&self) -> String;` has no body, so every type that implements `Greet` must write it.
- `fn greet(&self) -> String { … }` has one: the default. It calls `self.name()`, a method the trait only declares. A default body can call every method of its trait, and the implementing type supplies them.
- `struct Plain;` and `struct Loud;` are unit structs, types with no fields, and `Plain` is also their one value.
- `Plain` writes `name` only, and gets the default `greet`: `hello, plain`.
- `Loud` writes both, and its `greet` replaces the default: `HELLO, LOUD!`.
- `Vec<Box<dyn Greet>>` holds both, and `greeter.greet()` goes through each one's vtable: the default's code for `Plain`, the override for `Loud`.

### No `super`

A method that overrides a parent's can usually call it: `super.greet()` in Java. `Loud` would like to shout the plain greeting, and `Greet::greet(self)`, the fully qualified call, looks like the way to ask for the trait's:

```console runnable
$ sed -n '/^impl Greet for Loud/,/^}/p' src/main.rs
impl Greet for Loud {
    fn name(&self) -> String {
        String::from("loud")
    }

    fn greet(&self) -> String {
        Greet::greet(self).to_uppercase()
    }
}
$ cargo build -q
warning: function cannot return without recursing
  --> src/main.rs:24:5
   |
24 |     fn greet(&self) -> String {
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^ cannot return without recursing
25 |         Greet::greet(self).to_uppercase()
   |         ------------------ recursive call site
   |
   = help: a `loop` may express intention better if this is on purpose
   = note: `#[warn(unconditional_recursion)]` on by default

$ cargo run -q; echo "exit status $?"
warning: function cannot return without recursing
  --> src/main.rs:24:5
   |
24 |     fn greet(&self) -> String {
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^ cannot return without recursing
25 |         Greet::greet(self).to_uppercase()
   |         ------------------ recursive call site
   |
   = help: a `loop` may express intention better if this is on purpose
   = note: `#[warn(unconditional_recursion)]` on by default

hello, plain

thread 'main' (5640) has overflowed its stack
fatal runtime error: stack overflow, aborting
Aborted
exit status 134
```

- `sed -n '/^impl Greet for Loud/,/^}/p'` prints the lines from the one that starts `impl Greet for Loud` to the next line that is only `}`.
- `Greet::greet(self)` calls `Greet`'s `greet` for the type of `self`, `Loud`: that's the method it's written in. Once a type overrides a default, the default is no longer that type's method, and there is no path that names it.
- `unconditional_recursion`: every way through the function calls the function again, so it can never return. It's a warning, so the build succeeds.
- `cargo run` shows the warning again: Cargo keeps a build's warnings and prints them each time it reuses that build.
- `hello, plain` prints. `Loud`'s `greet` then calls itself until the thread's stack is full, `has overflowed its stack`, and Rust stops the process, `fatal runtime error: stack overflow, aborting`. That isn't a panic, which unwinds: the process ends at once on the `SIGABRT` signal. `Aborted` is the shell, and 134 is 128 plus `SIGABRT`'s 6, as in [[error-handling]].

### A function both can call

What a parent's method is for here, a body that the default and an override both use, can be a function outside the trait:

```console runnable
$ cat src/main.rs
trait Greet {
    fn name(&self) -> String;

    fn greet(&self) -> String {
        plain_greeting(self)
    }
}

fn plain_greeting<G: Greet + ?Sized>(greeter: &G) -> String {
    format!("hello, {}", greeter.name())
}

struct Plain;

struct Loud;

impl Greet for Plain {
    fn name(&self) -> String {
        String::from("plain")
    }
}

impl Greet for Loud {
    fn name(&self) -> String {
        String::from("loud")
    }

    fn greet(&self) -> String {
        plain_greeting(self).to_uppercase()
    }
}

fn main() {
    let greeters: Vec<Box<dyn Greet>> = vec![Box::new(Plain), Box::new(Loud)];
    for greeter in &greeters {
        println!("{}", greeter.greet());
    }
}
$ cargo run -q
hello, plain
HELLO, LOUD
```

- `plain_greeting` takes a reference to any type `G` that implements `Greet`, and builds the plain greeting.
- The default `greet` returns `plain_greeting(self)`. `Loud`'s override calls the same function and upper-cases the result: `HELLO, LOUD`, the plain greeting shouted, with no `!` now.
- `+ ?Sized` lets `G` be a type without a size known at compile time. Without it:

```console runnable
$ grep -n 'fn plain_greeting' src/main.rs
9:fn plain_greeting<G: Greet>(greeter: &G) -> String {
$ cargo build -q
error[E0277]: the size for values of type `Self` cannot be known at compilation time
 --> src/main.rs:5:24
  |
5 |         plain_greeting(self)
  |         -------------- ^^^^ doesn't have a size known at compile-time
  |         |
  |         required by a bound introduced by this call
  |
note: required by an implicit `Sized` bound in `plain_greeting`
 --> src/main.rs:9:19
  |
9 | fn plain_greeting<G: Greet>(greeter: &G) -> String {
  |                   ^ required by the implicit `Sized` requirement on this type parameter in `plain_greeting`
help: consider further restricting `Self`
  |
4 |     fn greet(&self) -> String where Self: Sized {
  |                               +++++++++++++++++
help: consider relaxing the implicit `Sized` restriction
  |
9 | fn plain_greeting<G: Greet + ?Sized>(greeter: &G) -> String {
  |                            ++++++++

For more information about this error, try `rustc --explain E0277`.
error: could not compile `greet` (bin "greet") due to 1 previous error
```

- E0277 is in the default body, line 5. There, `self` is a `&Self`, and `Self` is whichever type implements `Greet`, which can be `dyn Greet` itself, a type with no size known at compile time. A type parameter is `Sized` unless it says otherwise, so `plain_greeting` can't take it: `required by an implicit `Sized` bound in `plain_greeting``.
- The first `help:` is `where Self: Sized` on `greet`: that takes `greet` out of the vtable, as in the last lesson, and `greeter.greet()` on a `Box<dyn Greet>` would stop compiling.
- The second is `?Sized` on `G`, which lets `plain_greeting` take a `&dyn Greet` too. That keeps every call working, and it's the one the program uses.

## The state pattern

The Book's section 18.3: "The state pattern is an object-oriented design pattern. The crux of the pattern is that we define a set of states a value can have internally. The states are represented by a set of state objects, and the value’s behavior changes based on its state." Its example is a blog post that goes through a workflow:

- "A blog post starts as an empty draft."
- "When the draft is done, a review of the post is requested."
- "When the post is approved, it gets published."
- "Only published blog posts return content to print so that unapproved posts can’t accidentally be published."

"Any other changes attempted on a post should have no effect." A library package, and a binary that takes a post through the workflow and prints its content at each step, where the Book's Listing 18-11 has `assert_eq!`s:

```console runnable
$ cargo new blog --lib
    Creating library `blog` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use blog::Post;

fn main() {
    let mut post = Post::new();

    post.add_text("I ate a salad for lunch today");
    println!("draft: {:?}", post.content());

    post.request_review();
    println!("pending review: {:?}", post.content());

    post.approve();
    println!("published: {:?}", post.content());

    println!("a Post is {} bytes", size_of::<Post>());
}
```

- `post.content()` is printed with `{:?}`, so an empty string shows as `""`.
- `size_of::<Post>()` is the size of a `Post` in bytes, for comparing the versions below. `size_of` needs no `use`: it's in the prelude.

`src/lib.rs`, the Book's Listings 18-12 to 18-18 together:

```console runnable
$ cat src/lib.rs
pub struct Post {
    state: Option<Box<dyn State>>,
    content: String,
}

impl Post {
    pub fn new() -> Post {
        Post {
            state: Some(Box::new(Draft {})),
            content: String::new(),
        }
    }

    pub fn add_text(&mut self, text: &str) {
        self.content.push_str(text);
    }

    pub fn content(&self) -> &str {
        self.state.as_ref().unwrap().content(self)
    }

    pub fn request_review(&mut self) {
        if let Some(s) = self.state.take() {
            self.state = Some(s.request_review())
        }
    }

    pub fn approve(&mut self) {
        if let Some(s) = self.state.take() {
            self.state = Some(s.approve())
        }
    }
}

trait State {
    fn request_review(self: Box<Self>) -> Box<dyn State>;
    fn approve(self: Box<Self>) -> Box<dyn State>;

    fn content<'a>(&self, post: &'a Post) -> &'a str {
        ""
    }
}

struct Draft {}

impl State for Draft {
    fn request_review(self: Box<Self>) -> Box<dyn State> {
        Box::new(PendingReview {})
    }

    fn approve(self: Box<Self>) -> Box<dyn State> {
        self
    }
}

struct PendingReview {}

impl State for PendingReview {
    fn request_review(self: Box<Self>) -> Box<dyn State> {
        self
    }

    fn approve(self: Box<Self>) -> Box<dyn State> {
        Box::new(Published {})
    }
}

struct Published {}

impl State for Published {
    fn request_review(self: Box<Self>) -> Box<dyn State> {
        self
    }

    fn approve(self: Box<Self>) -> Box<dyn State> {
        self
    }

    fn content<'a>(&self, post: &'a Post) -> &'a str {
        &post.content
    }
}
$ cargo run -q
warning: unused variable: `post`
  --> src/lib.rs:39:27
   |
39 |     fn content<'a>(&self, post: &'a Post) -> &'a str {
   |                           ^^^^ help: if this is intentional, prefix it with an underscore: `_post`
   |
   = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

draft: ""
pending review: ""
published: "I ate a salad for lunch today"
a Post is 40 bytes
```

**`Post`.**

- `state: Option<Box<dyn State>>` holds the state object: a trait object in a box. The `Option` has one job, explained below.
- `content: String` is the text, kept in the post whatever the state.
- `new` starts every post with `Some(Box::new(Draft {}))`. "Because the state field of Post is private, there is no way to create a Post in any other state!"
- `add_text` pushes onto `content`, and doesn't look at the state.
- `content` asks the state. `self.state.as_ref()` turns the `&Option<Box<dyn State>>` into an `Option<&Box<dyn State>>`, so `unwrap` gives back a reference, and nothing is moved out of `self`, which is only borrowed. The `unwrap` never panics: every method leaves a `Some` in the field when it returns. Then `.content(self)` calls the state's `content` through the vtable, and hands it the post.
- `request_review` and `approve` are the same three steps: `self.state.take()` moves the box out of the field and leaves `None`, `if let Some(s)` names it, and `s.request_review()` consumes it and returns the next state, which goes back into the field.

**`State`**, with no `pub`, so other crates see `Post` only.

- `self: Box<Self>` as the receiver: "This syntax means the method is only valid when called on a Box holding the type. This syntax takes ownership of Box<Self>, invalidating the old state so that the state value of the Post can transform into a new state." The last lesson called such methods through a `Box<dyn Trait>`, and so does `Post`.
- `content` has a default body, which returns `""`. Only `Published` overrides it, with `&post.content`.
- `content<'a>(&self, post: &'a Post) -> &'a str`: the `&str` it returns borrows from the post, not from the state.

**The states.** Each is a struct with no fields, written with braces and made with `Draft {}`, as the Book writes them.

- `Draft`: `request_review` returns a new boxed `PendingReview`, and `approve` returns `self`, unchanged.
- `PendingReview`: `request_review` returns `self`, and `approve` a boxed `Published`.
- `Published`: both return `self`.

**The run.**

- The warning: the default `content` never uses `post`. That's the Book's code, and Rust warns about an unused parameter as about an unused variable: prefix it with `_` if that's intended.
- `draft: ""` and `pending review: ""` come from the default `content`, through `Draft` and `PendingReview`.
- `published: "I ate a salad for lunch today"` comes from `Published`'s.
- `a Post is 40 bytes`: 24 for the `String`, its pointer, capacity and length, and 16 for the `Option<Box<dyn State>>`. A box of a trait object is two pointers, one to the value and one to its vtable. A `Box` is never null, so `None` is stored as a null pointer, and the `Option` takes no extra space.

`_post` in the default silences the warning:

```console runnable
$ grep -n 'fn content' src/lib.rs
18:    pub fn content(&self) -> &str {
39:    fn content<'a>(&self, _post: &'a Post) -> &'a str {
79:    fn content<'a>(&self, post: &'a Post) -> &'a str {
$ cargo run -q
draft: ""
pending review: ""
published: "I ate a salad for lunch today"
a Post is 40 bytes
```

- `grep -n 'fn content'` shows the three: `Post`'s on line 18, the trait's default on line 39, now with `_post`, and `Published`'s on line 79.

### Every other change does nothing

The Book: "if we try to approve a draft blog post before we’ve requested a review, the post should remain an unpublished draft." A binary that does things out of order:

```console runnable
$ cat src/main.rs
use blog::Post;

fn main() {
    let mut post = Post::new();

    post.add_text("I ate a salad for lunch today");
    post.approve();
    println!("approved as a draft: {:?}", post.content());

    post.request_review();
    post.request_review();
    println!("asked for review twice: {:?}", post.content());

    post.approve();
    post.add_text(", and a pear");
    println!("text added once published: {:?}", post.content());
}
$ cargo run -q
approved as a draft: ""
asked for review twice: ""
text added once published: "I ate a salad for lunch today, and a pear"
```

- `approve` on a draft: `Draft`'s `approve` returns `self`, so it's still a draft, `""`.
- `request_review` twice: the second call reaches `PendingReview`'s, which returns `self`.
- `add_text` after publishing: `add_text` doesn't ask the state, so the text goes in, and a published post changes. The Book leaves this one as an exercise: "Allow users to add text content only when a post is in the Draft state." The first practice task does it.

Each of these compiles and runs, and either does nothing, which is what the workflow asks for, or the wrong thing. Either way, nothing tells the caller that the call made no sense. Keep that in mind for the types version.

### Why `take` and the `Option`

The Book: "We need to set state to None temporarily rather than setting it directly with code like self.state = self.state.request_review(); to get ownership of the state value." That code, with `state: Box<dyn State>` and no `Option`:

```console runnable
$ sed -n '/^pub struct Post/,/^}/p;/^    pub fn request_review/,/^    }/p;/^    pub fn approve/,/^    }/p' src/lib.rs
pub struct Post {
    state: Box<dyn State>,
    content: String,
}
    pub fn request_review(&mut self) {
        self.state = self.state.request_review();
    }
    pub fn approve(&mut self) {
        self.state = self.state.approve();
    }
$ cargo build -q
error[E0507]: cannot move out of `self.state` which is behind a mutable reference
  --> src/lib.rs:23:22
   |
23 |         self.state = self.state.request_review();
   |                      ^^^^^^^^^^ ---------------- `self.state` moved due to this method call
   |                      |
   |                      move occurs because `self.state` has type `Box<dyn State>`, which does not implement the `Copy` trait
   |
note: `State::request_review` takes ownership of the receiver `self`, which moves `self.state`
  --> src/lib.rs:32:23
   |
32 |     fn request_review(self: Box<Self>) -> Box<dyn State>;
   |                       ^^^^
help: you could `clone` the value and consume it, if the following trait bounds could be satisfied: `dyn State: Sized` and `dyn State: Clone`
   |
23 |         self.state = <Box<dyn State> as Clone>::clone(&self.state).request_review();
   |                      ++++++++++++++++++++++++++++++++++          +

error[E0507]: cannot move out of `self.state` which is behind a mutable reference
  --> src/lib.rs:27:22
   |
27 |         self.state = self.state.approve();
   |                      ^^^^^^^^^^ --------- `self.state` moved due to this method call
   |                      |
   |                      move occurs because `self.state` has type `Box<dyn State>`, which does not implement the `Copy` trait
   |
note: `State::approve` takes ownership of the receiver `self`, which moves `self.state`
  --> src/lib.rs:33:16
   |
33 |     fn approve(self: Box<Self>) -> Box<dyn State>;
   |                ^^^^
help: you could `clone` the value and consume it, if the following trait bounds could be satisfied: `dyn State: Sized` and `dyn State: Clone`
   |
27 |         self.state = <Box<dyn State> as Clone>::clone(&self.state).approve();
   |                      ++++++++++++++++++++++++++++++++++          +

For more information about this error, try `rustc --explain E0507`.
error: could not compile `blog` (lib) due to 2 previous errors
```

- The `sed -n` prints three ranges of the changed `lib.rs`: the struct, and the two methods, each now replacing the state in one line.
- E0507, "A borrowed value was moved out.", twice. `self` is a `&mut Post`, and `request_review` takes its receiver by value, so `self.state.request_review()` would move the box out of a `Post` that is only borrowed. Between the move and the assignment, `self.state` would hold nothing, and if `request_review` panicked there, the caller's `Post` would be left with a field that was moved away. Rust doesn't allow that, even for one line.
- The `note:` names the method that takes ownership: `State::request_review` takes `self`, here `self: Box<Self>`.
- The `help:` would clone the box and consume the copy, "if the following trait bounds could be satisfied: `dyn State: Sized` and `dyn State: Clone`". They can't: no `dyn` type is `Sized`, and `Clone` can't be a supertrait of a dyn-compatible trait, from the last lesson.

`take` is the way through: it puts `None` in the field and returns what was there, so the field is never empty, and `if let Some(s)` handles the `None` that can't happen. `std::mem::replace` with a placeholder state would work too, without the `Option`, at the cost of a state that means nothing.

### Why the lifetimes

The Book: "We’re taking a reference to a post as an argument and returning a reference to part of that post, so the lifetime of the returned reference is related to the lifetime of the post argument." Without the `'a`s:

```console runnable
$ grep -n 'fn content' src/lib.rs
18:    pub fn content(&self) -> &str {
39:    fn content(&self, _post: &Post) -> &str {
79:    fn content(&self, post: &Post) -> &str {
$ cargo build -q
error: lifetime may not live long enough
  --> src/lib.rs:80:9
   |
79 |     fn content(&self, post: &Post) -> &str {
   |                -            - let's call the lifetime of this reference `'1`
   |                |
   |                let's call the lifetime of this reference `'2`
80 |         &post.content
   |         ^^^^^^^^^^^^^ method was supposed to return data with lifetime `'2` but it is returning data with lifetime `'1`
   |
help: consider introducing a named lifetime parameter and update trait if needed
   |
79 |     fn content<'a>(&self, post: &'a Post) -> &'a str {
   |               ++++               ++           ++

error: could not compile `blog` (lib) due to 1 previous error
```

- The `sed` behind this removed `<'a>` and the `'a`s from both `content`s of the trait; `grep -n` shows them.
- A method's `&self` gives its lifetime to the returned reference, as in [[lifetimes]], so `content(&self, post: &Post) -> &str` promises a `&str` that lives as long as the state. `Published`'s returns `&post.content`, which lives as long as the post: `lifetime may not live long enough`. rustc names the two `'1`, the post's reference, and `'2`, the state's.
- Only `Published`'s is an error. The default returns `""`, a `&'static str`, which lives long enough for anything.
- The `help:` is the Book's signature: one lifetime `'a`, on `post` and on the result.

### Why not a default `approve`

`Draft`'s `approve`, `PendingReview`'s `request_review` and both of `Published`'s methods have the same body: `self`. The Book: "we might try to make default implementations for the request_review and approve methods on the State trait that return self. However, this wouldn’t work: When using State as a trait object, the trait doesn’t know what the concrete self will be exactly, so the return type isn’t known at compile time." A default `approve`, and `Draft` and `Published` without theirs:

```console runnable
$ sed -n '/^trait State/,/^}/p;/^impl State for Draft/,/^}/p;/^impl State for Published/,/^}/p' src/lib.rs
trait State {
    fn request_review(self: Box<Self>) -> Box<dyn State>;
    fn approve(self: Box<Self>) -> Box<dyn State> {
        self
    }

    fn content<'a>(&self, _post: &'a Post) -> &'a str {
        ""
    }
}
impl State for Draft {
    fn request_review(self: Box<Self>) -> Box<dyn State> {
        Box::new(PendingReview {})
    }
}
impl State for Published {
    fn request_review(self: Box<Self>) -> Box<dyn State> {
        self
    }

    fn content<'a>(&self, post: &'a Post) -> &'a str {
        &post.content
    }
}
$ grep -c 'fn approve' src/lib.rs
3
$ cargo build -q
error[E0277]: the size for values of type `Self` cannot be known at compilation time
  --> src/lib.rs:38:9
   |
38 |         self
   |         ^^^^ doesn't have a size known at compile-time
   |
   = note: required for the cast from `Box<Self>` to `Box<(dyn State + 'static)>`
help: consider further restricting `Self`
   |
37 |     fn approve(self: Box<Self>) -> Box<dyn State> where Self: Sized {
   |                                                   +++++++++++++++++

For more information about this error, try `rustc --explain E0277`.
error: could not compile `blog` (lib) due to 1 previous error
```

- The `sed` prints the trait and the two impls that lost their `approve`. `grep -c` counts three `fn approve` lines left: the trait's default, `PendingReview`'s, and `Post`'s.
- E0277, on the `self` that the default returns. A default body is checked once, for every type that might implement the trait, `dyn State` included. Turning a `Box<Self>` into a `Box<dyn State>` makes a trait object, and only a value of a sized type can become one: `required for the cast from `Box<Self>` to `Box<(dyn State + 'static)>``.
- The `help:` suggests `where Self: Sized`, the last lesson's way of keeping a method out of the vtable:

```console runnable
$ sed -n '/^trait State/,/^}/p' src/lib.rs
trait State {
    fn request_review(self: Box<Self>) -> Box<dyn State>;
    fn approve(self: Box<Self>) -> Box<dyn State>
    where
        Self: Sized,
    {
        self
    }

    fn content<'a>(&self, _post: &'a Post) -> &'a str {
        ""
    }
}
$ cargo build -q
error: the `approve` method cannot be invoked on a trait object
  --> src/lib.rs:30:33
   |
30 |             self.state = Some(s.approve())
   |                                 ^^^^^^^
...
39 |         Self: Sized,
   |               ----- this has a `Sized` requirement

error[E0310]: the parameter type `Self` may not live long enough
  --> src/lib.rs:41:9
   |
37 |     fn approve(self: Box<Self>) -> Box<dyn State>
   |                                        --------- this `dyn Trait` has an implicit `'static` lifetime bound
...
41 |         self
   |         ^^^^
   |         |
   |         the parameter type `Self` must be valid for the static lifetime...
   |         ...so that the type `Self` will meet its required lifetime bounds
   |
help: consider adding an explicit lifetime bound
   |
35 | trait State where Self: 'static {
   |             +++++++++++++++++++

For more information about this error, try `rustc --explain E0310`.
error: could not compile `blog` (lib) due to 2 previous errors
```

- "the `approve` method cannot be invoked on a trait object": in `Post::approve`, `s` is a `Box<dyn State>`, and a method with `where Self: Sized` has no place in the vtable. The bound fixed the default by taking away the one call `approve` exists for.
- E0310 comes on top. A `Box<dyn State>` in a function's signature is a `Box<dyn State + 'static>`, a trait object that holds no borrowed data, as the label says: `this `dyn Trait` has an implicit `'static` lifetime bound`. A `Self` that holds a reference couldn't become one, so the `help:` would require `Self: 'static` of every state.

So each state writes its own `self`. The Book suggests a macro for the copies.

### What Clippy says about `Post`

```console runnable
$ cargo clippy -q
warning: you should consider adding a `Default` implementation for `Post`
  --> src/lib.rs:7:5
   |
 7 | /     pub fn new() -> Post {
 8 | |         Post {
 9 | |             state: Some(Box::new(Draft {})),
10 | |             content: String::new(),
11 | |         }
12 | |     }
   | |_____^
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#new_without_default
   = note: `#[warn(clippy::new_without_default)]` on by default
help: try adding this
   |
33 ~ }
34 + 
35 + impl Default for Post {
36 +     fn default() -> Self {
37 +         Self::new()
38 +     }
39 + }
   |
```

The same lint as `AveragedCollection`'s. Here `#[derive(Default)]` would be wrong: it would set `state` to `None`, a post in no state at all, and `content`'s `unwrap` would panic. The `impl Default` that Clippy suggests calls `new`, so a default post is a draft. The first practice task's starter has it.

## Why not an enum

"You may have been wondering why we didn’t use an enum with the different possible post states as variants. That’s certainly a possible solution; try it and compare the end results to see which you prefer!" Here it is, with the first `main.rs`:

```console runnable
$ cat src/lib.rs
pub struct Post {
    state: State,
    content: String,
}

enum State {
    Draft,
    PendingReview,
    Published,
}

impl Post {
    pub fn new() -> Post {
        Post {
            state: State::Draft,
            content: String::new(),
        }
    }

    pub fn add_text(&mut self, text: &str) {
        self.content.push_str(text);
    }

    pub fn content(&self) -> &str {
        match self.state {
            State::Published => &self.content,
            State::Draft | State::PendingReview => "",
        }
    }

    pub fn request_review(&mut self) {
        if let State::Draft = self.state {
            self.state = State::PendingReview;
        }
    }

    pub fn approve(&mut self) {
        if let State::PendingReview = self.state {
            self.state = State::Published;
        }
    }
}
$ cargo run -q
draft: ""
pending review: ""
published: "I ate a salad for lunch today"
a Post is 32 bytes
```

- `enum State { Draft, PendingReview, Published }`: three variants with no data, in place of three structs and a trait.
- `content` matches on the state. `State::Draft | State::PendingReview` is one arm for two variants, and returns `""`.
- `request_review` changes the state only when it's `State::Draft`. `if let State::Draft = self.state` compares, and moves nothing out, since the variants hold nothing: no `take`, no `Option`, no box.
- The same three lines print, then `a Post is 32 bytes`: 24 for the `String` and 1 for the `State`, which tells three variants apart, then 7 bytes of padding, since a struct's size is a multiple of its alignment, 8 here because of the `String`'s pointer.

The Book on the cost: "One disadvantage of using an enum is that every place that checks the value of the enum will need a match expression or similar to handle every possible variant." Here the rules are spread over `Post`'s methods: what a published post does is in one arm of `content`, the absence of an `if let` in `request_review`, and another in `approve`. With the trait objects, it's all in `impl State for Published`. What the enum gives back: one type, no allocation, and a `match` without a `_` arm stops compiling when a new variant is added, so the compiler lists every place that has to handle it.

## Encoding the states as types

The Book's second version: "Rather than encapsulating the states and transitions completely so that outside code has no knowledge of them, we’ll encode the states into different types. Consequently, Rust’s type-checking system will prevent attempts to use draft posts where only published posts are allowed by issuing a compiler error." `src/lib.rs`, the Book's Listings 18-19 and 18-20, with the first `main.rs` still in place:

```console runnable
$ cat src/lib.rs
pub struct Post {
    content: String,
}

pub struct DraftPost {
    content: String,
}

impl Post {
    pub fn new() -> DraftPost {
        DraftPost {
            content: String::new(),
        }
    }

    pub fn content(&self) -> &str {
        &self.content
    }
}

impl DraftPost {
    pub fn add_text(&mut self, text: &str) {
        self.content.push_str(text);
    }

    pub fn request_review(self) -> PendingReviewPost {
        PendingReviewPost {
            content: self.content,
        }
    }
}

pub struct PendingReviewPost {
    content: String,
}

impl PendingReviewPost {
    pub fn approve(self) -> Post {
        Post {
            content: self.content,
        }
    }
}
$ cargo build -q
error[E0599]: no method named `content` found for struct `DraftPost` in the current scope
 --> src/main.rs:7:34
  |
7 |     println!("draft: {:?}", post.content());
  |                                  ^^^^^^^ private field, not a method

error[E0599]: no method named `content` found for struct `DraftPost` in the current scope
  --> src/main.rs:10:43
   |
10 |     println!("pending review: {:?}", post.content());
   |                                           ^^^^^^^ private field, not a method

error[E0599]: no method named `approve` found for struct `DraftPost` in the current scope
  --> src/main.rs:12:10
   |
12 |     post.approve();
   |          ^^^^^^^ method not found in `DraftPost`

error[E0599]: no method named `content` found for struct `DraftPost` in the current scope
  --> src/main.rs:13:38
   |
13 |     println!("published: {:?}", post.content());
   |                                      ^^^^^^^ private field, not a method

For more information about this error, try `rustc --explain E0599`.
error: could not compile `blog` (bin "blog") due to 4 previous errors
```

- Three structs, each with the text: `DraftPost`, `PendingReviewPost`, and `Post`, which now means a published post. There is no `state` field: a post's type is its state.
- `Post::new()` returns a `DraftPost`. "Because content is private and there aren’t any functions that return Post, it’s not possible to create an instance of Post right now."
- `DraftPost` has `add_text` and `request_review`, and no `content`.
- `request_review(self)` and `approve(self)` take `self` by value. Each consumes the post it's called on, and returns a value of the next type, with the text moved over: `content: self.content`.
- `PendingReviewPost` has `approve` only. `Post` has `content` only.

The first `main.rs` no longer builds: four E0599s, one for each call the new types don't have.

- `post.content()` on line 7: `post` is a `DraftPost`, which has a private field named `content` and no method by that name. The label says so, `private field, not a method`, since `post.content` without the `()` is how a field would be read.
- Line 10's `post.content()`, the same. `post.request_review();` on line 9 isn't an error: a `DraftPost` has that method. It returns a `PendingReviewPost`, and the line drops it.
- `post.approve()` on line 12: `method not found in `DraftPost``.
- Line 13's `post.content()`, the same as line 7.

`post` is also used after `request_review` consumed it. That's for the borrow checker to report, and it only checks code that has passed type checking.

The binary as the Book's Listing 18-21 has it, with each step bound to a new `post`:

```console runnable
$ cat src/main.rs
use blog::Post;

fn main() {
    let mut post = Post::new();

    post.add_text("I ate a salad for lunch today");

    let post = post.request_review();

    let post = post.approve();

    println!("published: {:?}", post.content());

    println!("a Post is {} bytes", size_of::<Post>());
}
$ cargo run -q
published: "I ate a salad for lunch today"
a Post is 24 bytes
```

- `let post = post.request_review();` consumes the `DraftPost` and binds the `PendingReviewPost` to a new `post`, which shadows the old one. `let post = post.approve();` does the same with a `Post`.
- Only the first binding is `mut`, for `add_text`, which takes `&mut self`. The later ones are consumed, never changed.
- The `draft:` and `pending review:` lines are gone. They can't be written now, and they don't need to be: a post that isn't published has no content to read.
- `a Post is 24 bytes`: a `String` and nothing else.

What this costs, the Book: "The changes we needed to make to main to reassign post mean that this implementation doesn’t quite follow the object-oriented state pattern anymore: The transformations between the states are no longer encapsulated entirely within the Post implementation." What it gets: "invalid states are now impossible because of the type system and the type checking that happens at compile time!"

### Clippy on `Post::new`

```console runnable
$ cargo clippy -q
warning: methods called `new` usually return `Self`
  --> src/lib.rs:10:5
   |
10 | /     pub fn new() -> DraftPost {
11 | |         DraftPost {
12 | |             content: String::new(),
13 | |         }
14 | |     }
   | |_____^
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#new_ret_no_self
   = note: `#[warn(clippy::new_ret_no_self)]` on by default

$ cargo clippy --explain new_ret_no_self | head -6
### What it does
Checks for `new` not returning a type that contains `Self`.

### Why is this bad?
As a convention, `new` methods are used to make a new
instance of a type.
```

- `new_ret_no_self`: a method named `new` that returns something other than its own type. `Post::new` returning a `DraftPost` is the Book's design, so the second practice task's starter keeps it, with `#[allow(clippy::new_ret_no_self)]` on the method and a comment saying why.
- `cargo clippy --explain` prints a lint's documentation; `head -6` keeps its first six lines: what the lint checks, and why: "As a convention, `new` methods are used to make a new instance of a type."

### The same mistakes, at compile time

The calls that did nothing in the state pattern don't compile here. Reading a draft's content, the first `main.rs`'s line 7 put back:

```console runnable
$ grep -n 'draft' src/main.rs
7:    println!("draft: {:?}", post.content());
$ cargo build -q
error[E0599]: no method named `content` found for struct `DraftPost` in the current scope
 --> src/main.rs:7:34
  |
7 |     println!("draft: {:?}", post.content());
  |                                  ^^^^^^^ private field, not a method

For more information about this error, try `rustc --explain E0599`.
error: could not compile `blog` (bin "blog") due to 1 previous error
```

Adding text after asking for review:

```console runnable
$ cat src/main.rs
use blog::Post;

fn main() {
    let mut post = Post::new();

    post.add_text("I ate a salad for lunch today");

    let pending = post.request_review();
    post.add_text(" and a pear");

    let post = pending.approve();
    println!("published: {:?}", post.content());
}
$ cargo build -q
error[E0382]: borrow of moved value: `post`
  --> src/main.rs:9:5
   |
 4 |     let mut post = Post::new();
   |         -------- move occurs because `post` has type `DraftPost`, which does not implement the `Copy` trait
...
 8 |     let pending = post.request_review();
   |                        ---------------- `post` moved due to this method call
 9 |     post.add_text(" and a pear");
   |     ^^^^ value borrowed here after move
   |
note: `blog::DraftPost::request_review` takes ownership of the receiver `self`, which moves `post`
  --> src/lib.rs:26:27
   |
26 |     pub fn request_review(self) -> PendingReviewPost {
   |                           ^^^^

For more information about this error, try `rustc --explain E0382`.
error: could not compile `blog` (bin "blog") due to 1 previous error
```

- E0382, "borrow of moved value": `request_review` took `post`, and `post.add_text` on line 9 borrows a value that is gone. The `note:` names the method that took it, `takes ownership of the receiver `self``.
- In the state pattern, the same call compiled, and the text went in or didn't, depending on the state at run time.

Approving twice:

```console runnable
$ cat src/main.rs
use blog::Post;

fn main() {
    let mut post = Post::new();

    post.add_text("I ate a salad for lunch today");

    let post = post.request_review();

    let post = post.approve();
    let post = post.approve();

    println!("published: {:?}", post.content());
}
$ cargo build -q
error[E0599]: no method named `approve` found for struct `Post` in the current scope
  --> src/main.rs:11:21
   |
11 |     let post = post.approve();
   |                     ^^^^^^^ method not found in `Post`
   |
note: there's an earlier shadowed binding `post` of type `PendingReviewPost` that has method `approve` available
  --> src/main.rs:8:9
   |
 8 |     let post = post.request_review();
   |         ^^^^ `post` of type `PendingReviewPost` that has method `approve` defined earlier here
 9 |
10 |     let post = post.approve();
   |         ---- earlier `post` shadowed here with type `Post`

For more information about this error, try `rustc --explain E0599`.
error: could not compile `blog` (bin "blog") due to 1 previous error
```

- E0599: the second `approve`'s `post` is the `Post` of line 10, and a `Post` has no `approve`.
- The `note:` finds the earlier `post` that had one: `there's an earlier shadowed binding `post` of type `PendingReviewPost` that has method `approve` available`, and shows where it was shadowed.
- In the state pattern, a second `approve` returned `self` and did nothing. The second practice task gives this design a post that needs two approvals, with a type for a post approved once.

## Comparing the three

| | State pattern, `Box<dyn State>` | Enum | A type per state |
| --- | --- | --- | --- |
| Where a state's rules are | its own `impl State` | an arm in each method of `Post` | its own `impl` |
| A call that makes no sense, like `approve` on a draft | compiles, does nothing | compiles, does nothing | doesn't compile |
| What the caller sees | one type, `Post` | one type, `Post` | a type per state, and a `let` for each step |
| A new state | a struct and its `impl State`, and a change to each state that moves to it | a variant, and a change to every `match` | a struct and its methods, and a change to each method that returns it |
| `size_of::<Post>()` | 40 bytes | 32 bytes | 24 bytes |

The Book on the coupling in the first column: "One downside of the state pattern is that, because the states implement the transitions between states, some of the states are coupled to each other." A `Scheduled` state between `PendingReview` and `Published` would change `PendingReview`'s `approve`.

What makes the third column work is ownership: `request_review(self)` moves the draft into the method, so once it's called, there is no draft left to misuse. The Book's last word: "Object-oriented patterns won’t always be the best solution in Rust due to certain features, like ownership, that object-oriented languages don’t have." The resources have more on this design, under its usual name, the typestate pattern.

## Check yourself

```quiz
id: oop-three-traits
question: "Of the three characteristics the Book checks, objects, encapsulation and inheritance, which does Rust have?"
options:
  - text: "Objects and encapsulation, not inheritance"
    correct: true
  - text: "All three: a trait is an inheritable class"
    why: "\"There is no way to define a struct that inherits the parent struct’s fields and method implementations without using a macro.\" A type that implements a trait gets default methods, never fields."
  - text: "Encapsulation only: structs aren't objects"
    why: "By the Gang of Four's definition, \"An object packages both data and the procedures that operate on that data\", and a struct with an `impl` block does."
explain: "Data with methods, and `pub` to choose what's visible. In place of inheritance: default methods for code reuse, generics and trait objects for polymorphism."
```

```quiz
id: averaged-literal-e0451
question: "`main.rs` builds an `AveragedCollection { list: vec![1, 2, 3], average: 100.0 }`. What happens?"
options:
  - text: "E0451: the fields are private, so a crate outside can't use a struct literal"
    correct: true
  - text: "It builds, and `average()` returns 100"
    why: "That's the wrong average the privacy is there to prevent. The literal names private fields, and rustc refused it: `private field`, twice."
  - text: "It builds, and `average()` returns 2: the average is recomputed"
    why: "`average` returns the field as it is. Nothing recomputes it but `update_average`, which only `add` and `remove` call."
explain: "\"A struct constructor with private fields was invoked.\" Another crate has to call `new`, which is why the lesson added one."
```

```quiz
id: averaged-nan
question: "A new `AveragedCollection` gets `add(7)` then `remove()`. What does `average()` return?"
options:
  - text: "NaN: 0.0 divided by 0.0"
    correct: true
  - text: "0, as for a new collection"
    why: "A new one has the `0.0` that `new` set. After `remove`, `update_average` runs on an empty list, and `total as f64 / self.list.len() as f64` is 0.0 / 0.0. The run printed `none left: NaN`."
  - text: "It panics: dividing by zero"
    why: "Integer division by zero panics. This one is in `f64`, where 0.0 / 0.0 is NaN, and nothing panics."
explain: "Privacy keeps the average in step with the list, and doesn't make it right. The third task returns `Option<f64>`."
```

```quiz
id: greet-no-super
question: "Inside `Loud`'s override of `greet`, what does `Greet::greet(self)` call?"
options:
  - text: "`Loud`'s own `greet`, so it recurses until the stack overflows"
    correct: true
  - text: "The trait's default `greet`, like `super.greet()` in Java"
    why: "Once `Loud` overrides `greet`, `Greet::greet` for a `Loud` is the override. The warning said it: `cannot return without recursing`, and the run ended in `has overflowed its stack`."
  - text: "Nothing: it doesn't compile"
    why: "It compiled, with an `unconditional_recursion` warning, and ran until it aborted with status 134."
explain: "A default that an override wants to reuse goes in a function both call, like `plain_greeting`."
```

```quiz
id: greet-helper-sized
question: "Why does `plain_greeting` need `G: Greet + ?Sized` to be called from `Greet`'s default `greet`?"
options:
  - text: "In a default body, `Self` might be `dyn Greet`, which has no size known at compile time"
    correct: true
  - text: "Because `plain_greeting` returns a `String`"
    why: "A `String` is sized. E0277 pointed at `self`, the argument: `doesn't have a size known at compile-time`."
  - text: "Because `Greet` has a default method"
    why: "The defaults aren't the reason. Any generic function called with a `&Self` from inside a trait needs `?Sized`, since every type parameter is `Sized` unless it says otherwise."
explain: "The other fix rustc offered, `where Self: Sized` on `greet`, would take `greet` off the vtable, and `greeter.greet()` on a `Box<dyn Greet>` would stop compiling."
```

```quiz
id: state-option-take
question: "Why is `Post`'s state an `Option<Box<dyn State>>`, and not a `Box<dyn State>`?"
options:
  - text: "So `take` can move the state out of a `&mut Post` and leave `None`, since the transition consumes the old state"
    correct: true
  - text: "So a post can have no state at all"
    why: "Every method leaves a `Some` behind, which is why `content`'s `unwrap` never panics. The `None` exists only between `take` and the assignment."
  - text: "Because `Box<dyn State>` isn't allowed as a struct field"
    why: "It is. The error was in the methods: E0507, `cannot move out of `self.state` which is behind a mutable reference`."
explain: "`self.state = self.state.request_review();` would move the box out of a borrowed struct. `take` swaps `None` in, so the field is never empty."
```

```quiz
id: state-default-approve
question: "Why can't `State` have a default `approve` that returns `self`?"
options:
  - text: "The default is checked for every possible `Self`, and only a sized, `'static` one can become a `Box<dyn State>`; `where Self: Sized` takes `approve` off the vtable"
    correct: true
  - text: "Default methods can't take `self: Box<Self>`"
    why: "They can. The error was E0277 on the `self` it returned: `the size for values of type `Self` cannot be known at compilation time`."
  - text: "Defaults can't return trait objects"
    why: "A default can return a `Box<dyn State>` it made from a concrete type, like `Box::new(Draft {})`. Returning `self` is the problem, since `Self` isn't known."
explain: "With `where Self: Sized`, the default compiled, and `s.approve()` in `Post` didn't: \"the `approve` method cannot be invoked on a trait object\"."
```

```quiz
id: state-content-lifetime
question: "Without `'a`, `fn content(&self, post: &Post) -> &str` fails in `Published`'s impl. Why?"
options:
  - text: "Elision ties the result to `&self`, the state, and `&post.content` borrows from the post"
    correct: true
  - text: "A trait method can't return a reference"
    why: "The default's `\"\"` compiled without the `'a`: a `&'static str` lives long enough for any lifetime."
  - text: "`post` must be `&mut Post` to read its field"
    why: "Reading a field needs only `&`. rustc's message was `lifetime may not live long enough`, with `'1` for `post` and `'2` for `self`."
explain: "`content<'a>(&self, post: &'a Post) -> &'a str` says the text lives as long as the post."
```

```quiz
id: enum-post-size
question: "Why is the enum version's `Post` 32 bytes, when the trait-object version's is 40?"
options:
  - text: "The `State` enum takes one byte, padded to 8; the `Option<Box<dyn State>>` is two pointers, 16 bytes"
    correct: true
  - text: "The enum is stored on the heap"
    why: "Nothing in the enum version is boxed: the `State` is in the `Post`. That's why `request_review` needs no `take`."
  - text: "The enum version's `String` is smaller"
    why: "A `String` is 24 bytes in every version: pointer, capacity and length. The types version's `Post` is that alone, 24 bytes."
explain: "24 for the `String` in each. The trait object adds a data pointer and a vtable pointer, and the enum one tag byte and 7 of padding."
```

```quiz
id: types-misuse-time
question: "In the types version, what happens to `post.add_text(\" and a pear\")` written after `let pending = post.request_review();`?"
options:
  - text: "It doesn't compile: E0382, `request_review` took ownership of `post`"
    correct: true
  - text: "It runs, and the text is ignored, as in the state pattern"
    why: "That's the state pattern's behavior, decided at run time. Here `post` was moved into `request_review(self)`, and the borrow checker rejects the use."
  - text: "It runs, and the text is added to the pending post"
    why: "A `PendingReviewPost` has no `add_text`, and `post` no longer has a value: `value borrowed here after move`."
explain: "Ownership is what makes the types version work: a state that has been left can't be used."
```

```quiz
id: types-approve-twice
question: "In the types version, `let post = post.approve(); let post = post.approve();` fails. What does rustc say?"
options:
  - text: "E0599: a `Post` has no `approve`, and a note points at the earlier `post` that had one"
    correct: true
  - text: "E0382: `post` was moved by the first `approve`"
    why: "The second `approve` is called on the new `post`, the `Post` the first returned, which is a fresh value. It's the method that's missing."
  - text: "Nothing: the second `approve` returns `self`"
    why: "That's the state pattern's `Published::approve`. Here `Post` only has `content`."
explain: "`there's an earlier shadowed binding `post` of type `PendingReviewPost` that has method `approve` available`."
```

```command
id: clippy-explain-new-ret
question: "Print Clippy's documentation of the lint that fired on `Post::new` in the types version."
accept: [cargo clippy --explain new_ret_no_self]
pattern: '^cargo clippy --explain (clippy::)?new_ret_no_self( \| (head|less).*)?$'
placeholder: cargo clippy …
```

## Practice

```task
id: state-reject-twice
title: Rejections and a second approval
goal: |
  `~/lab/crates/statepost` is the lesson's state-pattern blog post, with a `status()` that names the state a post is in, and a `reject` that is `todo!()`. Keep the state pattern, and add the Book's three suggestions:

  - `reject()` sends a post that is waiting for review back to draft, and does nothing to a draft or a published post
  - a post needs two `approve()` calls to be published: after one, its status is still `"pending review"`, and after a rejection it needs two again
  - `add_text` adds text to a draft only, and does nothing to a post in any other state
hints:
  - "Add `fn reject(self: Box<Self>) -> Box<dyn State>;` to `State`, write it for each of the three states, and give `Post` a `reject` like its `approve`: `take` the state, call its `reject`, and put the result back."
  - "`PendingReview` can count its approvals in a field, `approvals: u32`. `Draft`'s `request_review` starts it at 0, and `PendingReview`'s `approve` returns a `PendingReview` with one more, or a `Published` once there are two."
  - "A rejected post becomes `Box::new(Draft {})`. Its next `request_review` makes a new `PendingReview` that starts at 0, so the count starts over with nothing more to write."
  - "The Book's hint for `add_text`: \"have the state object responsible for what might change about the content but not responsible for modifying the Post.\" A method `fn text_to_add<'a>(&self, text: &'a str) -> &'a str` in `State`, with a default that returns `\"\"` and a `Draft` version that returns `text`, lets `Post::add_text` push whatever its state returns."
folder: /home/learner/lab/crates/statepost
setup: |
  @include shared/oop-patterns.sh
checks:
  - name: statepost passes the tests
    run: |
      sy-test /home/learner/lab/crates/statepost <<'RS'
      use statepost::Post;

      fn drafted() -> Post {
          let mut post = Post::new();
          post.add_text("I ate a salad for lunch today");
          post
      }

      #[test]
      fn two_approvals_publish() {
          let mut post = drafted();
          post.request_review();
          assert_eq!(post.status(), "pending review");
          post.approve();
          assert_eq!(post.status(), "pending review", "one approval isn't enough");
          assert_eq!(post.content(), "");
          post.approve();
          assert_eq!(post.status(), "published");
          assert_eq!(post.content(), "I ate a salad for lunch today");
      }

      #[test]
      fn reject_sends_a_post_back_to_draft() {
          let mut post = drafted();
          post.request_review();
          post.reject();
          assert_eq!(post.status(), "draft");
          post.add_text(", and a pear");
          post.request_review();
          post.approve();
          post.approve();
          assert_eq!(post.content(), "I ate a salad for lunch today, and a pear");
      }

      #[test]
      fn a_rejection_takes_back_an_approval() {
          let mut post = drafted();
          post.request_review();
          post.approve();
          post.reject();
          assert_eq!(post.status(), "draft");
          post.request_review();
          post.approve();
          assert_eq!(post.status(), "pending review", "after a rejection, two approvals again");
          post.approve();
          assert_eq!(post.status(), "published");
      }

      #[test]
      fn reject_does_nothing_to_a_draft_or_a_published_post() {
          let mut post = drafted();
          post.reject();
          assert_eq!(post.status(), "draft");
          post.request_review();
          post.approve();
          post.approve();
          post.reject();
          assert_eq!(post.status(), "published");
          assert_eq!(post.content(), "I ate a salad for lunch today");
      }

      #[test]
      fn text_goes_into_a_draft_only() {
          let mut post = drafted();
          post.request_review();
          post.add_text(" while waiting");
          post.approve();
          post.add_text(" when approved once");
          post.approve();
          post.add_text(" once published");
          assert_eq!(post.content(), "I ate a salad for lunch today");
      }

      #[test]
      fn approving_a_draft_does_nothing() {
          let mut post = drafted();
          post.approve();
          post.approve();
          assert_eq!(post.status(), "draft");
          assert_eq!(post.content(), "");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/statepost
    expect: ok
solution: |
  cd /home/learner/lab/crates/statepost
  cat > src/lib.rs <<'RS'
  //! A blog post that goes from draft to review to published, as a state pattern: the post holds a
  //! state object, and each state decides what its methods do.

  /// How many approvals publish a post.
  const APPROVALS_NEEDED: u32 = 2;

  pub struct Post {
      state: Option<Box<dyn State>>,
      content: String,
  }

  impl Default for Post {
      fn default() -> Post {
          Post::new()
      }
  }

  impl Post {
      pub fn new() -> Post {
          Post {
              state: Some(Box::new(Draft {})),
              content: String::new(),
          }
      }

      pub fn add_text(&mut self, text: &str) {
          let text = self.state.as_ref().unwrap().text_to_add(text);
          self.content.push_str(text);
      }

      pub fn content(&self) -> &str {
          self.state.as_ref().unwrap().content(self)
      }

      /// The state the post is in: "draft", "pending review" or "published".
      pub fn status(&self) -> &'static str {
          self.state.as_ref().unwrap().status()
      }

      pub fn request_review(&mut self) {
          if let Some(s) = self.state.take() {
              self.state = Some(s.request_review())
          }
      }

      pub fn approve(&mut self) {
          if let Some(s) = self.state.take() {
              self.state = Some(s.approve())
          }
      }

      /// Sends a post that is waiting for review back to draft.
      pub fn reject(&mut self) {
          if let Some(s) = self.state.take() {
              self.state = Some(s.reject())
          }
      }
  }

  trait State {
      fn request_review(self: Box<Self>) -> Box<dyn State>;
      fn approve(self: Box<Self>) -> Box<dyn State>;
      fn reject(self: Box<Self>) -> Box<dyn State>;
      fn status(&self) -> &'static str;

      fn content<'a>(&self, _post: &'a Post) -> &'a str {
          ""
      }

      /// The part of `text` that `add_text` adds to the post: none of it, but in a draft.
      fn text_to_add<'a>(&self, _text: &'a str) -> &'a str {
          ""
      }
  }

  struct Draft {}

  impl State for Draft {
      fn request_review(self: Box<Self>) -> Box<dyn State> {
          Box::new(PendingReview { approvals: 0 })
      }

      fn approve(self: Box<Self>) -> Box<dyn State> {
          self
      }

      fn reject(self: Box<Self>) -> Box<dyn State> {
          self
      }

      fn status(&self) -> &'static str {
          "draft"
      }

      fn text_to_add<'a>(&self, text: &'a str) -> &'a str {
          text
      }
  }

  struct PendingReview {
      approvals: u32,
  }

  impl State for PendingReview {
      fn request_review(self: Box<Self>) -> Box<dyn State> {
          self
      }

      fn approve(self: Box<Self>) -> Box<dyn State> {
          let approvals = self.approvals + 1;
          if approvals < APPROVALS_NEEDED {
              Box::new(PendingReview { approvals })
          } else {
              Box::new(Published {})
          }
      }

      fn reject(self: Box<Self>) -> Box<dyn State> {
          Box::new(Draft {})
      }

      fn status(&self) -> &'static str {
          "pending review"
      }
  }

  struct Published {}

  impl State for Published {
      fn request_review(self: Box<Self>) -> Box<dyn State> {
          self
      }

      fn approve(self: Box<Self>) -> Box<dyn State> {
          self
      }

      fn reject(self: Box<Self>) -> Box<dyn State> {
          self
      }

      fn status(&self) -> &'static str {
          "published"
      }

      fn content<'a>(&self, post: &'a Post) -> &'a str {
          &post.content
      }
  }
  RS
  cargo build
```

```task
id: typestate-two-approvals
title: Two approvals, as types
goal: |
  `~/lab/crates/typepost` is the lesson's blog post with a type for each state: `Post::new()` makes a `DraftPost`, its `request_review()` a `PendingReviewPost`, whose `approve()` publishes a `Post`. Make a post need two approvals, and let reviewers reject it, all checked at compile time:

  - `approve()` on a `PendingReviewPost` returns an `ApprovedOncePost`, and `approve()` on that returns the published `Post`
  - `reject()` on a `PendingReviewPost` or an `ApprovedOncePost` returns a `DraftPost` with the post's text, which takes more text and can be sent for review again
  - neither a `PendingReviewPost` nor an `ApprovedOncePost` has a `content` or an `add_text` method, so code that calls one doesn't compile
hints:
  - "`ApprovedOncePost` is a struct like the others: `pub`, with a private `content: String`. Each transition moves the text into the next one, as `approve` does now: `ApprovedOncePost { content: self.content }`."
  - "Every transition takes `self`, so the post it's called on is gone afterwards, and the compiler rejects any later use of it: that's what keeps a rejected post from being approved."
  - "The second check compiles a test that calls `content()` and `add_text()` on a `&PendingReviewPost` and an `&ApprovedOncePost`, and prints each E0599 rustc gives. It expects four, one per call."
folder: /home/learner/lab/crates/typepost
setup: |
  @include shared/oop-patterns.sh
checks:
  - name: typepost passes the tests
    run: |
      sy-test /home/learner/lab/crates/typepost <<'RS'
      use typepost::{ApprovedOncePost, DraftPost, PendingReviewPost, Post};

      fn drafted() -> DraftPost {
          let mut post = Post::new();
          post.add_text("I ate a salad for lunch today");
          post
      }

      #[test]
      fn two_approvals_publish() {
          let pending: PendingReviewPost = drafted().request_review();
          let once: ApprovedOncePost = pending.approve();
          let post: Post = once.approve();
          assert_eq!(post.content(), "I ate a salad for lunch today");
      }

      #[test]
      fn a_new_post_is_empty() {
          let post = Post::new().request_review().approve().approve();
          assert_eq!(post.content(), "");
      }

      #[test]
      fn a_rejected_post_is_a_draft_again() {
          let mut draft: DraftPost = drafted().request_review().reject();
          draft.add_text(", and a pear");
          let post = draft.request_review().approve().approve();
          assert_eq!(post.content(), "I ate a salad for lunch today, and a pear");
      }

      #[test]
      fn a_post_approved_once_can_be_rejected() {
          let mut draft: DraftPost = drafted().request_review().approve().reject();
          draft.add_text("!");
          let post = draft.request_review().approve().approve();
          assert_eq!(post.content(), "I ate a salad for lunch today!");
      }
      RS
    expect: ok
  - name: posts waiting for approval have no content and take no text
    run: |
      sy-test /home/learner/lab/crates/typepost <<'RS' | grep -o 'no method named `[a-z_]*` found for [a-z ]*`[^`]*`' | sort
      use typepost::{ApprovedOncePost, PendingReviewPost};

      pub fn read_pending(post: &PendingReviewPost) -> &str {
          post.content()
      }

      pub fn read_approved_once(post: &ApprovedOncePost) -> &str {
          post.content()
      }

      pub fn write_pending(post: &mut PendingReviewPost) {
          post.add_text("more");
      }

      pub fn write_approved_once(post: &mut ApprovedOncePost) {
          post.add_text("more");
      }
      RS
    expect: |
      no method named `add_text` found for mutable reference `&mut ApprovedOncePost`
      no method named `add_text` found for mutable reference `&mut PendingReviewPost`
      no method named `content` found for reference `&ApprovedOncePost`
      no method named `content` found for reference `&PendingReviewPost`
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/typepost
    expect: ok
solution: |
  cd /home/learner/lab/crates/typepost
  cat > src/lib.rs <<'RS'
  //! A blog post whose states are types: a `DraftPost` takes text, a `PendingReviewPost` waits for
  //! review, and only a published `Post` has content to read.

  pub struct Post {
      content: String,
  }

  pub struct DraftPost {
      content: String,
  }

  impl Post {
      // `new` returns a draft, not a `Post`, which Clippy warns about
      #[allow(clippy::new_ret_no_self)]
      pub fn new() -> DraftPost {
          DraftPost {
              content: String::new(),
          }
      }

      pub fn content(&self) -> &str {
          &self.content
      }
  }

  impl DraftPost {
      pub fn add_text(&mut self, text: &str) {
          self.content.push_str(text);
      }

      pub fn request_review(self) -> PendingReviewPost {
          PendingReviewPost {
              content: self.content,
          }
      }
  }

  pub struct PendingReviewPost {
      content: String,
  }

  impl PendingReviewPost {
      pub fn approve(self) -> ApprovedOncePost {
          ApprovedOncePost {
              content: self.content,
          }
      }

      pub fn reject(self) -> DraftPost {
          DraftPost {
              content: self.content,
          }
      }
  }

  /// A post one reviewer has approved, which needs a second approval to be published.
  pub struct ApprovedOncePost {
      content: String,
  }

  impl ApprovedOncePost {
      pub fn approve(self) -> Post {
          Post {
              content: self.content,
          }
      }

      pub fn reject(self) -> DraftPost {
          DraftPost {
              content: self.content,
          }
      }
  }
  RS
  cargo build
```

```task
id: averaged-option
title: An average that's always right
goal: |
  `~/lab/crates/averaged` is the Book's `AveragedCollection`. Its average is NaN once the last number is removed, and adding two `i32::MAX` panics. Fix both inside the struct, where the fields are private and nothing else can depend on them:

  - `average()` returns an `Option<f64>`: `None` when there are no numbers, whether there never were any or they were all removed, and never NaN
  - any `i32`s can be added, `i32::MAX` and `i32::MIN` included, without a panic, and their average is exact
  - `remove()` still takes out the last number added, and returns `None` when there is none
hints:
  - "Keep a running total in a field, `total: i64`: add each number in `add`, subtract it in `remove`, and the list never has to be summed again. Every `i32` fits in an `i64`, and so does any sum of fewer than four billion of them."
  - "`i64::from(value)` converts an `i32`, and can't lose anything, unlike some `as` casts."
  - "An `average: Option<f64>` field holds `None` for an empty list. In `update_average`: `if self.list.is_empty() { None } else { Some(self.total as f64 / self.list.len() as f64) }`."
  - "`let value = self.list.pop()?;` returns `None` from `remove` when the list is empty, and names the number otherwise."
folder: /home/learner/lab/crates/averaged
setup: |
  @include shared/oop-patterns.sh
checks:
  - name: averaged passes the tests
    run: |
      sy-test /home/learner/lab/crates/averaged <<'RS'
      use averaged::AveragedCollection;

      #[test]
      fn no_numbers_no_average() {
          let mut numbers = AveragedCollection::new();
          assert_eq!(numbers.average(), None);
          numbers.add(7);
          assert_eq!(numbers.average(), Some(7.0));
          assert_eq!(numbers.remove(), Some(7));
          assert_eq!(numbers.average(), None, "the last number is gone");
          assert_eq!(numbers.remove(), None);
          assert_eq!(numbers.average(), None);
      }

      #[test]
      fn the_average_follows_adds_and_removes() {
          let mut numbers = AveragedCollection::new();
          numbers.add(4);
          numbers.add(9);
          numbers.add(5);
          assert_eq!(numbers.average(), Some(6.0));
          assert_eq!(numbers.remove(), Some(5));
          assert_eq!(numbers.average(), Some(6.5));
      }

      #[test]
      fn big_numbers_do_not_overflow() {
          let mut numbers = AveragedCollection::new();
          numbers.add(i32::MAX);
          numbers.add(i32::MAX);
          assert_eq!(numbers.average(), Some(2147483647.0));
          numbers.add(i32::MIN);
          numbers.add(i32::MIN);
          assert_eq!(numbers.average(), Some(-0.5));
          assert_eq!(numbers.remove(), Some(i32::MIN));
          numbers.remove();
          numbers.remove();
          assert_eq!(numbers.average(), Some(2147483647.0));
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/averaged
    expect: ok
solution: |
  cd /home/learner/lab/crates/averaged
  cat > src/lib.rs <<'RS'
  //! A list of numbers that keeps its average up to date, as the Book's `AveragedCollection` does.

  #[derive(Default)]
  pub struct AveragedCollection {
      list: Vec<i32>,
      total: i64,
      average: Option<f64>,
  }

  impl AveragedCollection {
      pub fn new() -> AveragedCollection {
          AveragedCollection::default()
      }

      pub fn add(&mut self, value: i32) {
          self.list.push(value);
          self.total += i64::from(value);
          self.update_average();
      }

      pub fn remove(&mut self) -> Option<i32> {
          let value = self.list.pop()?;
          self.total -= i64::from(value);
          self.update_average();
          Some(value)
      }

      pub fn average(&self) -> Option<f64> {
          self.average
      }

      fn update_average(&mut self) {
          self.average = if self.list.is_empty() {
              None
          } else {
              Some(self.total as f64 / self.list.len() as f64)
          };
      }
  }
  RS
  cargo build
```
