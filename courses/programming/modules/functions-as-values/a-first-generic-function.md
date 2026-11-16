---
id: a-first-generic-function
title: A first generic function
summary: "One `largest` for whole numbers, decimals, letters and words: a generic function has a type parameter, a stand-in for a type. A trait is a promise a type keeps, such as \"can be compared\", and a bound on the type parameter says which promise it needs. You write your own trait, keep one of Rust's, and make the ticket roll a real iterator."
minutes: 45
objectives:
  - Write a generic function with a type parameter, and bound it with a trait so its body can compare
  - Define a trait, keep it for two structs with `impl ... for`, and write a function for any type that keeps it
  - Keep Rust's `Display` promise so that `{}` prints a struct, and its `Iterator` promise so that `for` and chains work on one
  - Read the errors for a missing bound, a type that does not keep a promise, and a promise kept only in part
sources:
  - title: The Rust Programming Language, Generic Data Types
    url: https://doc.rust-lang.org/book/ch10-01-syntax.html
  - title: The Rust Programming Language, Defining Shared Behavior with Traits
    url: https://doc.rust-lang.org/book/ch10-02-traits.html
  - title: Trait std::fmt::Display
    url: https://doc.rust-lang.org/std/fmt/trait.Display.html
  - title: The Rust Programming Language, The Iterator Trait and the next Method
    url: https://doc.rust-lang.org/book/ch13-02-iterators.html#the-iterator-trait-and-the-next-method
resources:
  - title: Rust by Example, Generics
    url: https://doc.rust-lang.org/rust-by-example/generics.html
    kind: guide
    note: Generic functions, structs and bounds, each with a short program.
  - title: Rust by Example, Traits
    url: https://doc.rust-lang.org/rust-by-example/trait.html
    kind: guide
    note: Traits with more than one method, and methods a trait gives every type for free.
  - title: Trait std::cmp::PartialOrd
    url: https://doc.rust-lang.org/std/cmp/trait.PartialOrd.html
    kind: reference
    note: "The promise behind `<` and `>`, and why decimals keep it while they do not keep `Ord`."
---

In [[lists]] you wrote `largest` for a list of `i32`. Now the thermometer gives decimals, the report cards give letters, and the library wants the title that comes last in the dictionary. The loop is the same each time; only the type of the items changes. Four copies of one function, one per type, is the duplication this module set out to remove, and a closure cannot help: what changes is not a test but a type.

## The same body for different types

Here are two copies, the way you would write them with what you know. They return a reference to the largest item, the lending of [[memory-and-ownership]], so the item stays in the list:

```rust
fn largest_i32(list: &[i32]) -> &i32 {
    let mut best = &list[0];
    for item in list {
        if item > best {
            best = item;
        }
    }
    best
}

fn largest_char(list: &[char]) -> &char {
    let mut best = &list[0];
    for item in list {
        if item > best {
            best = item;
        }
    }
    best
}

fn main() {
    let marks = vec![72, 45, 91, 38];
    let grades = vec!['b', 'a', 'd', 'c'];
    println!("largest mark: {}", largest_i32(&marks));
    println!("largest letter: {}", largest_char(&grades));
}
```

```console
$ cargo run
   Compiling largest v0.1.0 (/home/learner/lab/functions-as-values/largest)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/largest`
largest mark: 91
largest letter: d
```

- `&list[0]` is a reference to the first item, and `best` keeps a reference to the largest so far. `item > best` compares two references, which compares the values behind them.
- The two bodies are the same, letter for letter. Only `i32` and `char` in the first lines differ.

## A type parameter

A function's parameters are stand-ins for values, chosen by each call. A **type parameter** is a stand-in for a type, chosen the same way. You met one in [[enums-and-options]]: the `T` in `Option<T>`. A function gets one in angle brackets after its name, and can then use it wherever it would write a type. A function with a type parameter is called **generic**: it is written once for a whole family of types.

```rust
fn largest<T>(list: &[T]) -> &T {
    let mut best = &list[0];
    for item in list {
        if item > best {
            best = item;
        }
    }
    best
}

fn main() {
    let marks = vec![72, 45, 91, 38];
    println!("largest mark: {}", largest(&marks));
}
```

```console
$ cargo run
   Compiling largest v0.1.0 (/home/learner/lab/functions-as-values/largest)
error[E0369]: binary operation `>` cannot be applied to type `&T`
 --> src/main.rs:4:17
  |
4 |         if item > best {
  |            ---- ^ ---- &T
  |            |
  |            &T
  |
help: consider restricting type parameter `T` with trait `PartialOrd`
  |
1 | fn largest<T: std::cmp::PartialOrd>(list: &[T]) -> &T {
  |             ++++++++++++++++++++++

For more information about this error, try `rustc --explain E0369`.
error: could not compile `largest` (bin "largest") due to 1 previous error
```

`fn largest<T>(list: &[T]) -> &T` reads: "for any type `T`, `largest` takes a slice of `T`s and gives back a reference to a `T`". The error is at the `>`, and it is fair. Rust checks the body once, for every type `T` could be, and some types cannot be compared: which of two library books is "bigger"? Rust will not build a function that might be called with a type it cannot work on. The help says how to promise that `T` can be compared.

## A trait is a promise

A **trait** is a promise a type can keep: a named set of things the type can do. The compiler has used the word in its messages since [[expressions-and-operators]], [[errors-as-values]] called it a promise a type keeps, and [[structs]] met two traits by name, `Debug` and `PartialEq`, which `#[derive]` kept for you. **`PartialOrd`** is the promise "can be compared with `<` and `>`". Whole numbers, decimals, characters and text keep it.

Writing `T: PartialOrd` puts a **trait bound** on the type parameter: `T` may be any type, as long as it keeps that promise. Inside the function, Rust then knows that `>` works:

```rust
fn largest<T: PartialOrd>(list: &[T]) -> &T {
    let mut best = &list[0];
    for item in list {
        if item > best {
            best = item;
        }
    }
    best
}

fn main() {
    let marks = vec![72, 45, 91, 38];
    let grades = vec!['b', 'a', 'd', 'c'];
    let temps = vec![12.5, -3.0, 20.25, 8.0];
    let fruit = vec!["pear", "apple", "plum", "fig"];
    println!("largest mark: {}", largest(&marks));
    println!("largest letter: {}", largest(&grades));
    println!("warmest: {}", largest(&temps));
    println!("last in the dictionary: {}", largest(&fruit));
}
```

```console
$ cargo run
   Compiling largest v0.1.0 (/home/learner/lab/functions-as-values/largest)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/largest`
largest mark: 91
largest letter: d
warmest: 20.25
last in the dictionary: plum
```

```text
fn largest<T: PartialOrd>(list: &[T]) -> &T
           ^  ^^^^^^^^^^
           |  the promise T must keep: can be compared with < and >
           a stand-in for a type, chosen at each call

largest(&marks)    T is i32     i32 keeps PartialOrd     builds
largest(&temps)    T is f64     f64 keeps PartialOrd     builds
largest(&shelf)    T is Book    Book does not            error E0277
```

- One function now serves four types. At each call Rust sees what the list holds and uses that type for `T`.
- Text compares the way a dictionary orders words, letter by letter: "plum" comes after "pear" because `l` comes after `e`.
- Decimals keep `PartialOrd` but not `Ord`, the stricter promise that `max` needed in the lesson on summing and searching. That is why this `largest` works on temperatures and `max` did not. The "partial" is for "not a number", which cannot be compared with anything: `>` with it is always `false`.

A type that does not keep the promise is refused at the call:

```rust
fn largest<T: PartialOrd>(list: &[T]) -> &T {
    let mut best = &list[0];
    for item in list {
        if item > best {
            best = item;
        }
    }
    best
}

struct Book {
    title: String,
    pages: u32,
}

fn main() {
    let shelf = vec![
        Book { title: String::from("Dune"), pages: 412 },
        Book { title: String::from("Matilda"), pages: 240 },
    ];
    let biggest = largest(&shelf);
    println!("{} has {} pages", biggest.title, biggest.pages);
}
```

```console
$ cargo run
   Compiling largest v0.1.0 (/home/learner/lab/functions-as-values/largest)
error[E0277]: can't compare `Book` with `Book`
  --> src/main.rs:21:27
   |
21 |     let biggest = largest(&shelf);
   |                   ------- ^^^^^^ no implementation for `Book < Book` and `Book > Book`
   |                   |
   |                   required by a bound introduced by this call
   |
   = help: the trait `PartialOrd` is not implemented for `Book`
note: required by a bound in `largest`
  --> src/main.rs:1:15
   |
 1 | fn largest<T: PartialOrd>(list: &[T]) -> &T {
   |               ^^^^^^^^^^ required by this bound in `largest`
help: consider annotating `Book` with `#[derive(PartialOrd)]`
   |
11 + #[derive(PartialOrd)]
12 | struct Book {
   |

For more information about this error, try `rustc --explain E0277`.
error: could not compile `largest` (bin "largest") due to 1 previous error
```

E0277 says the promise is not kept: "the trait `PartialOrd` is not implemented for `Book`". To **implement** a trait for a type is to keep its promise for that type. For a book you would rather say what "largest" means, the most pages, and `max_by_key(|b| b.pages)` from the lesson on summing and searching does that.

## Your own trait

A trait you write yourself lists the methods its promise is made of, each with its signature and no body:

```rust
trait Describe {
    fn describe(&self) -> String;
}

struct Book {
    title: String,
    author: String,
}

struct Train {
    departs: String,
    from: String,
    to: String,
}

impl Describe for Book {
    fn describe(&self) -> String {
        format!("{} by {}", self.title, self.author)
    }
}

impl Describe for Train {
    fn describe(&self) -> String {
        format!("the {} from {} to {}", self.departs, self.from, self.to)
    }
}

fn announce<T: Describe>(item: &T) {
    println!("Now: {}", item.describe());
}

fn main() {
    let book = Book { title: String::from("Dune"), author: String::from("Frank Herbert") };
    let train = Train {
        departs: String::from("09:15"),
        from: String::from("Leeds"),
        to: String::from("York"),
    };
    println!("{}", book.describe());
    announce(&book);
    announce(&train);
}
```

```console
$ cargo run
   Compiling traits v0.1.0 (/home/learner/lab/functions-as-values/traits)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/traits`
Dune by Frank Herbert
Now: Dune by Frank Herbert
Now: the 09:15 from Leeds to York
```

- `trait Describe { fn describe(&self) -> String; }` is the promise: a type that keeps it has a method `describe` that looks at the value and gives back a `String`. The `;` in place of a body says "every type writes its own".
- `impl Describe for Book { ... }` keeps the promise for `Book`. It is the `impl` block of [[structs]] with `Describe for` added, and it must contain every method the trait lists, with the same signature.
- Each type says it its own way. The trait fixes only what the method is called and what it takes and gives.
- `announce<T: Describe>` is generic: it takes any type that keeps `Describe`, and inside it, `describe` is all it can call. It works on books and trains, and on any type you make keep the promise later, without being changed.

Most languages have some form of this. Java and C# call such a promise an **interface**; Rust calls it a trait. A type handed to `announce` without keeping the promise is refused with the same E0277 as the book: "the trait bound `Recipe: Describe` is not satisfied", and rustc even lists the types that do keep it (the whole message is in the mistakes below).

## Keeping one of Rust's promises: Display

`{}` in `println!` prints a value only if its type keeps a promise called **`Display`**: "can be shown to a person". Numbers and text keep it; your own structs do not, until you say how:

```rust
struct Book {
    title: String,
    author: String,
}

fn main() {
    let book = Book { title: String::from("Dune"), author: String::from("Frank Herbert") };
    println!("{}", book);
}
```

```console
$ cargo run
   Compiling traits v0.1.0 (/home/learner/lab/functions-as-values/traits)
error[E0277]: `Book` doesn't implement `std::fmt::Display`
 --> src/main.rs:8:20
  |
8 |     println!("{}", book);
  |               --   ^^^^ `Book` cannot be formatted with the default formatter
  |               |
  |               required by this formatting parameter
  |
help: the trait `std::fmt::Display` is not implemented for `Book`
 --> src/main.rs:1:1
  |
1 | struct Book {
  | ^^^^^^^^^^^
  = note: in format strings you may be able to use `{:?}` (or `{:#?}` for pretty-print) instead

For more information about this error, try `rustc --explain E0277`.
error: could not compile `traits` (bin "traits") due to 1 previous error
```

Here the promise is kept:

```rust
use std::fmt;

struct Book {
    title: String,
    author: String,
}

impl fmt::Display for Book {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "{} by {}", self.title, self.author)
    }
}

fn main() {
    let book = Book { title: String::from("Dune"), author: String::from("Frank Herbert") };
    println!("{}", book);
    println!("On loan: {}.", book);
    let label = book.to_string();
    println!("{} letters", label.len());
}
```

```console
$ cargo run
   Compiling traits v0.1.0 (/home/learner/lab/functions-as-values/traits)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/traits`
Dune by Frank Herbert
On loan: Dune by Frank Herbert.
21 letters
```

- `use std::fmt;` lets the program write `fmt::Display` for the trait, which lives in the standard library's `fmt` part, as `HashMap` lived in `collections` in [[maps-and-sets]].
- The one method `Display` asks for is `fmt`, and its signature is fixed by the trait: copy it from the documentation as it is. `f` is where the text goes.
- `write!` is `format!` that writes into `f` instead of making a new `String`. Its answer, an `fmt::Result`, says whether the writing worked, a `Result` as in [[errors-as-values]]; give it back as the method's last expression.
- Keeping `Display` gives you more than `{}`: Rust's library gives `to_string()` to every type that keeps it, so yours gets it for free.

This is the "Rust's own way to make `{}` print a type of yours" that [[errors-as-values]] promised: an error type can keep `Display` the same way, in place of a `message` method.

## `impl Fn`, seen again

The first lesson of this module wrote `test: impl Fn(i32) -> bool` and asked you to read it as a sentence. Now it can be read word by word. `Fn(i32) -> bool` is a trait: the promise "can be called with an `i32` and gives back a `bool`", which every such closure and function keeps. `impl Fn(i32) -> bool` in a parameter's type means "some type that keeps this promise", which is a short way to write a type parameter with a bound. These two say exactly the same:

```text
fn count_matching(temps: &[i32], test: impl Fn(i32) -> bool) -> usize
fn count_matching<F: Fn(i32) -> bool>(temps: &[i32], test: F) -> usize
```

```rust
fn count_matching<F: Fn(i32) -> bool>(temps: &[i32], test: F) -> usize {
    let mut count = 0;
    for t in temps {
        if test(*t) {
            count += 1;
        }
    }
    count
}

fn main() {
    let temps = [4, -2, 0, 22, 25, -5, 18, 21, 7, -1, 30, 15, 9, 24];
    let limit = 24;
    println!("frosty days: {}", count_matching(&temps, |t| t < 0));
    println!("days over {}: {}", limit, count_matching(&temps, |t| t > limit));
}
```

```console
$ cargo run
   Compiling traits v0.1.0 (/home/learner/lab/functions-as-values/traits)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/traits`
frosty days: 3
days over 24: 2
```

The same goes for traits of your own: `fn announce(item: &impl Describe)` means the same as `fn announce<T: Describe>(item: &T)`. Use the short form when the type is named once; the long form lets two parameters share one `T`.

## Types with a type parameter

A struct can have a type parameter too. `Vec<T>`, `Option<T>` and `HashMap<K, V>` are made this way, and so can your own types be:

```rust
#[derive(Debug)]
struct Reading<T> {
    place: String,
    value: T,
}

fn main() {
    let rain = Reading { place: String::from("Oslo"), value: 12.5 };
    let visitors = Reading { place: String::from("the museum"), value: 340 };
    let sky = Reading { place: String::from("Leeds"), value: "cloudy" };
    println!("{:?}", rain);
    println!("{:?}", visitors);
    println!("{} is {}", sky.place, sky.value);
}
```

```console
$ cargo run
   Compiling traits v0.1.0 (/home/learner/lab/functions-as-values/traits)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/traits`
Reading { place: "Oslo", value: 12.5 }
Reading { place: "the museum", value: 340 }
Leeds is cloudy
```

`rain` is a `Reading<f64>`, `visitors` a `Reading<i32>` and `sky` a `Reading<&str>`. One definition, three types, each worked out from the value given for `value`.

## Making the ticket roll a real iterator

In the iterators lesson you built `TicketRoll` with a `next` method of its own. Rust's iterators are made the same way: each type keeps a promise called **`Iterator`**, whose one required method is that `next`. Keep it, and every adapter and consumer of this module works on your type:

```rust
struct TicketRoll {
    next_number: u32,
    last: u32,
}

impl Iterator for TicketRoll {
    type Item = u32;

    fn next(&mut self) -> Option<u32> {
        if self.next_number > self.last {
            return None;
        }
        let ticket = self.next_number;
        self.next_number += 1;
        Some(ticket)
    }
}

fn main() {
    let roll = TicketRoll { next_number: 41, last: 45 };
    for ticket in roll {
        print!("{} ", ticket);
    }
    println!();

    let roll = TicketRoll { next_number: 41, last: 45 };
    let even: Vec<u32> = roll.filter(|t| t % 2 == 0).collect();
    println!("even tickets: {:?}", even);

    let roll = TicketRoll { next_number: 1, last: 10 };
    let total: u32 = roll.sum();
    println!("1 to 10 adds up to {}", total);
}
```

```console
$ cargo run
   Compiling traits v0.1.0 (/home/learner/lab/functions-as-values/traits)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/traits`
41 42 43 44 45 
even tickets: [42, 44]
1 to 10 adds up to 55
```

- `type Item = u32;` is the second thing the promise asks for: the type of the items `next` hands out. A trait can ask a type to name a type, as well as to have methods.
- `next` is the method from the task, moved into `impl Iterator for TicketRoll`.
- In return, the roll gets `for`, `filter`, `collect`, `sum` and every other method in this module, written once in Rust's library for every type that keeps `Iterator`. That is the payoff of a trait: code written against the promise works for every type that keeps it, even types that did not exist when the code was written.

The Rust course goes further, in [its Generics and traits module](#/learn/rust/generics-and-traits/generic-types) and [its Closures and iterators module](#/learn/rust/closures-and-iterators/iterator-trait): methods a trait gives for free, traits for types you did not write, and the kinds of closure.

## Check yourself

```rust
fn largest<T: PartialOrd>(list: &[T]) -> &T {
    let mut best = &list[0];
    for item in list {
        if item > best {
            best = item;
        }
    }
    best
}

fn main() {
    let a = largest(&[3, 7, 2]);
    let b = largest(&[-1.5, -0.5, -3.0]);
    let c = largest(&["kiwi", "banana", "cherry"]);
    println!("{} {} {}", a, b, c);
}
```

```quiz
id: predict-largest-of-three-types
question: What does this program print?
options:
  - text: "`7 -0.5 kiwi`"
    correct: true
  - text: "`7 -3 kiwi`"
    why: "-0.5 is the largest of the three: it is the closest to 0, and the others are further below it."
  - text: "`7 -0.5 banana`"
    why: "Text compares like a dictionary: `k` comes after `b` and `c`, so kiwi is the largest."
  - text: "`7 -0.5 cherry`"
    why: "Text is not compared by length: the first letters decide, and `k` comes last."
explain: "One generic function, three types: `T` is `i32`, then `f64`, then `&str`, each compared its own way."
```

```rust
trait Area {
    fn area(&self) -> u32;
}

struct Room {
    width: u32,
    length: u32,
}

struct Garden {
    side: u32,
}

impl Area for Room {
    fn area(&self) -> u32 {
        self.width * self.length
    }
}

impl Area for Garden {
    fn area(&self) -> u32 {
        self.side * self.side
    }
}

fn total_area<T: Area>(places: &[T]) -> u32 {
    places.iter().map(|place| place.area()).sum()
}

fn main() {
    let rooms = [Room { width: 3, length: 4 }, Room { width: 2, length: 5 }];
    let gardens = [Garden { side: 6 }];
    println!("{} {}", total_area(&rooms), total_area(&gardens));
}
```

```quiz
id: predict-total-area
question: What does this program print?
options:
  - text: "`22 36`"
    correct: true
  - text: "`14 12`"
    why: "`area` multiplies: 3 * 4 + 2 * 5 is 22, and the garden is 6 * 6."
  - text: "`22 6`"
    why: "A garden's `area` is `self.side * self.side`, 36."
  - text: It does not build, because `total_area` cannot take both rooms and gardens
    why: "Each call has a list of one type: `T` is `Room` in the first call and `Garden` in the second, and both keep `Area`."
explain: "`total_area` is written once, against the promise. Each type's own `area` runs."
```

```rust
use std::fmt;

struct Temperature {
    degrees: f64,
}

impl fmt::Display for Temperature {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "{} degrees", self.degrees)
    }
}

fn main() {
    let today = Temperature { degrees: 21.5 };
    println!("It is {} today.", today);
}
```

```quiz
id: predict-display
question: What does this program print?
options:
  - text: "`It is 21.5 degrees today.`"
    correct: true
  - text: "`It is Temperature { degrees: 21.5 } today.`"
    why: "That is what `{:?}` with `#[derive(Debug)]` would print. `{}` uses the `fmt` you wrote."
  - text: "`It is 21.5 today.`"
    why: "`write!` writes the whole of `\"{} degrees\"`, with the word after the number."
  - text: "It does not build: `Temperature` doesn't implement `std::fmt::Display`"
    why: "It does: `impl fmt::Display for Temperature` keeps the promise."
explain: "`{}` calls the type's `fmt`, which writes the number and the word into the sentence."
```

```rust
struct TicketRoll {
    next_number: u32,
    last: u32,
}

impl Iterator for TicketRoll {
    type Item = u32;

    fn next(&mut self) -> Option<u32> {
        if self.next_number > self.last {
            return None;
        }
        let ticket = self.next_number;
        self.next_number += 1;
        Some(ticket)
    }
}

fn main() {
    let roll = TicketRoll { next_number: 3, last: 6 };
    let odd: Vec<u32> = roll.filter(|t| t % 2 == 1).collect();
    println!("{:?}", odd);
}
```

```quiz
id: predict-roll-filter
question: What does this program print?
options:
  - text: "`[3, 5]`"
    correct: true
  - text: "`[3, 4, 5, 6]`"
    why: "The `filter` keeps the odd tickets only."
  - text: "`[4, 6]`"
    why: "`t % 2 == 1` is true for odd numbers, 3 and 5."
  - text: "It does not build: `TicketRoll` is not an iterator"
    why: "`impl Iterator for TicketRoll` makes it one, and `filter` and `collect` come with that."
explain: "The roll hands out 3, 4, 5 and 6, and the `filter`, which comes with `Iterator`, keeps 3 and 5."
```

```quiz
id: missing-bound
question: "`fn largest<T>(list: &[T]) -> &T` compares two items with `>` in its body. What does rustc say?"
options:
  - text: "E0369: binary operation `>` cannot be applied to type `&T`, with a help to restrict `T` with `PartialOrd`"
    correct: true
  - text: Nothing; it builds, and fails only when called with a type that cannot be compared
    why: "Rust checks a generic body once, for every type `T` could be, before any call."
  - text: "E0277: the trait bound `T: Display` is not satisfied"
    why: "The body never prints. What it needs is `>`, which is `PartialOrd`."
explain: "Add the bound the help suggests: `fn largest<T: PartialOrd>(list: &[T]) -> &T`."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their packages in `~/lab/functions-as-values`, if they are not there yet: three libraries, `biggest`, `catalogue` and `ticket_iter`.

```task
id: generic-largest
title: One largest for every type
goal: |
  `~/lab/functions-as-values/biggest` has `largest(list)`, which works only for a list of `i32`. Make it generic, so that it works for whole numbers, decimals, characters and text, and still returns a reference to the largest item: `largest(&[12.5, 20.25])` is a reference to `20.25`, and `largest(&["pear", "plum"])` to `"plum"`. No warnings.
hints:
  - "Give the function a type parameter, `<T>`, and write `T` wherever it says `i32`."
  - "The body compares with `>`, so `T` must keep the `PartialOrd` promise: `<T: PartialOrd>`."
folder: /home/learner/lab/functions-as-values/biggest
setup: |
  @include shared/generic.sh
checks:
  - name: largest still works for whole numbers
    run: |
      sy-test /home/learner/lab/functions-as-values/biggest <<'RS'
      use biggest::largest;

      #[test]
      fn whole_numbers() {
          assert_eq!(*largest(&[72, 45, 91, 38]), 91);
          assert_eq!(*largest(&[-3, -8]), -3);
          assert_eq!(*largest(&[5]), 5);
      }
      RS
    expect: ok
  - name: largest works for decimals
    run: |
      sy-test /home/learner/lab/functions-as-values/biggest <<'RS'
      use biggest::largest;

      #[test]
      fn decimals() {
          assert_eq!(*largest(&[12.5, -3.0, 20.25, 8.0]), 20.25);
          assert_eq!(*largest(&[-1.5, -0.5]), -0.5);
      }
      RS
    expect: ok
  - name: largest works for characters and text
    run: |
      sy-test /home/learner/lab/functions-as-values/biggest <<'RS'
      use biggest::largest;

      #[test]
      fn letters_and_words() {
          assert_eq!(*largest(&['b', 'd', 'a']), 'd');
          assert_eq!(*largest(&["pear", "plum", "fig"]), "plum");
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/functions-as-values/biggest
    expect: no warnings
solution: |
  cd /home/learner/lab/functions-as-values/biggest
  cat > src/lib.rs <<'RS'
  // The largest item of a list. The list is never empty.
  pub fn largest<T: PartialOrd>(list: &[T]) -> &T {
      let mut best = &list[0];
      for item in list {
          if item > best {
              best = item;
          }
      }
      best
  }
  RS
  cargo build
```

```task
id: keep-describe
title: Keep the Describe promise
goal: |
  `~/lab/functions-as-values/catalogue` has a trait, `Describe`, two structs, `Book` and `Train`, and a function, `announcement`, and it does not build. Make it build, with no warnings:

  - keep `Describe` for `Book`, so that a book with title `Dune` and author `Frank Herbert` describes itself as `Dune by Frank Herbert`;
  - keep `Describe` for `Train`, so that a train that departs `09:15` from `Leeds` to `York` describes itself as `the 09:15 from Leeds to York`;
  - make `announcement` generic, so that it takes any type that keeps `Describe` and gives its description with `Now: ` in front, such as `Now: the 09:15 from Leeds to York`.
hints:
  - "`impl Describe for Book { fn describe(&self) -> String { ... } }`, and `format!` builds the sentence from `self.title` and `self.author`."
  - "`announcement` takes only a `Book` now. Give it a type parameter with a bound: `pub fn announcement<T: Describe>(item: &T) -> String`."
folder: /home/learner/lab/functions-as-values/catalogue
setup: |
  @include shared/generic.sh
checks:
  - name: A book and a train describe themselves
    run: |
      sy-test /home/learner/lab/functions-as-values/catalogue <<'RS'
      use catalogue::{Book, Describe, Train};

      #[test]
      fn a_book() {
          let book = Book { title: String::from("Dune"), author: String::from("Frank Herbert") };
          assert_eq!(book.describe(), "Dune by Frank Herbert");
      }

      #[test]
      fn a_train() {
          let train = Train { departs: String::from("09:15"), from: String::from("Leeds"), to: String::from("York") };
          assert_eq!(train.describe(), "the 09:15 from Leeds to York");
      }
      RS
    expect: ok
  - name: announcement takes a book and a train
    run: |
      sy-test /home/learner/lab/functions-as-values/catalogue <<'RS'
      use catalogue::{announcement, Book, Train};

      #[test]
      fn announces_both() {
          let book = Book { title: String::from("Matilda"), author: String::from("Roald Dahl") };
          let train = Train { departs: String::from("17:40"), from: String::from("York"), to: String::from("Hull") };
          assert_eq!(announcement(&book), "Now: Matilda by Roald Dahl");
          assert_eq!(announcement(&train), "Now: the 17:40 from York to Hull");
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/functions-as-values/catalogue
    expect: no warnings
solution: |
  cd /home/learner/lab/functions-as-values/catalogue
  cat > src/lib.rs <<'RS'
  // A promise: a type that keeps it can describe itself in a few words.
  pub trait Describe {
      fn describe(&self) -> String;
  }

  pub struct Book {
      pub title: String,
      pub author: String,
  }

  pub struct Train {
      pub departs: String,
      pub from: String,
      pub to: String,
  }

  impl Describe for Book {
      fn describe(&self) -> String {
          format!("{} by {}", self.title, self.author)
      }
  }

  impl Describe for Train {
      fn describe(&self) -> String {
          format!("the {} from {} to {}", self.departs, self.from, self.to)
      }
  }

  // The item's description with "Now: " in front.
  pub fn announcement<T: Describe>(item: &T) -> String {
      format!("Now: {}", item.describe())
  }
  RS
  cargo build
```

```task
id: ticket-iterator
title: A real iterator
optional: true
goal: |
  `~/lab/functions-as-values/ticket_iter` has the `TicketRoll` of the iterators lesson, with its own `next` method. Make it keep Rust's `Iterator` promise instead, so that a `for` loop, `sum` and `collect` work on a roll: the tickets of `TicketRoll::new(41, 45)` add up to 215. Keep `new` as it is, and no warnings.
hints:
  - "`next` moves out of `impl TicketRoll` into a new block, `impl Iterator for TicketRoll { ... }`."
  - "The promise also asks for the type of the items: `type Item = u32;` inside that block."
folder: /home/learner/lab/functions-as-values/ticket_iter
setup: |
  @include shared/generic.sh
checks:
  - name: sum and collect work on a roll
    run: |
      sy-test /home/learner/lab/functions-as-values/ticket_iter <<'RS'
      use ticket_iter::TicketRoll;

      #[test]
      fn sums_and_collects() {
          assert_eq!(TicketRoll::new(41, 45).sum::<u32>(), 215);
          assert_eq!(TicketRoll::new(3, 6).collect::<Vec<u32>>(), vec![3, 4, 5, 6]);
          assert_eq!(TicketRoll::new(7, 6).count(), 0);
      }
      RS
    expect: ok
  - name: A for loop and a chain work on a roll
    run: |
      sy-test /home/learner/lab/functions-as-values/ticket_iter <<'RS'
      use ticket_iter::TicketRoll;

      #[test]
      fn loops_and_chains() {
          let mut seen = Vec::new();
          for ticket in TicketRoll::new(1, 3) {
              seen.push(ticket);
          }
          assert_eq!(seen, vec![1, 2, 3]);
          let even: Vec<u32> = TicketRoll::new(41, 45).filter(|t| t % 2 == 0).collect();
          assert_eq!(even, vec![42, 44]);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/functions-as-values/ticket_iter
    expect: no warnings
solution: |
  cd /home/learner/lab/functions-as-values/ticket_iter
  cat > src/lib.rs <<'RS'
  // A roll of numbered tickets, like the one at a deli counter.
  pub struct TicketRoll {
      pub next_number: u32,
      pub last: u32,
  }

  impl TicketRoll {
      // A roll of the tickets from first to last, both included.
      pub fn new(first: u32, last: u32) -> TicketRoll {
          TicketRoll { next_number: first, last }
      }
  }

  impl Iterator for TicketRoll {
      type Item = u32;

      // The next ticket, or None once the roll has run out.
      fn next(&mut self) -> Option<u32> {
          if self.next_number > self.last {
              return None;
          }
          let ticket = self.next_number;
          self.next_number += 1;
          Some(ticket)
      }
  }
  RS
  cargo build
```

````mistakes Common mistakes with generics and traits
- **A type parameter with no bound.** The body may use only what the bound promises, and with no bound, nothing:

  ```text
  error[E0369]: binary operation `>` cannot be applied to type `&T`
   --> src/main.rs:4:17
    |
  4 |         if item > best {
    |            ---- ^ ---- &T
  ...
  help: consider restricting type parameter `T` with trait `PartialOrd`
    |
  1 | fn largest<T: std::cmp::PartialOrd>(list: &[T]) -> &T {
    |             ++++++++++++++++++++++
  ```

  `T: PartialOrd` is enough; the `std::cmp::` in the help is the trait's full name, and the short one works.
- **Calling with a type that does not keep the promise.** "can't compare `Book` with `Book`" is one form of E0277; here is another, from `announce(&soup)` with a `Recipe` that has no `impl Describe`:

  ```text
  error[E0277]: the trait bound `Recipe: Describe` is not satisfied
    --> src/main.rs:28:14
     |
  28 |     announce(&soup);
     |     -------- ^^^^^ unsatisfied trait bound
     |     |
     |     required by a bound introduced by this call
     |
  help: the trait `Describe` is not implemented for `Recipe`
    --> src/main.rs:10:1
     |
  10 | struct Recipe {
     | ^^^^^^^^^^^^^
  help: the trait `Describe` is implemented for `Book`
  ```

  Keep the promise with an `impl ... for` block, or a `#[derive]` where Rust offers one, or call something else.
- **Keeping a promise only in part.** An `impl` block for a trait must have every method the trait lists, with the right names:

  ```text
  error[E0407]: method `summary` is not a member of trait `Describe`
    --> src/main.rs:10:5
     |
  10 | /     fn summary(&self) -> String {
  11 | |         format!("a recipe for {}", self.name)
  12 | |     }
     | |_____^ not a member of trait `Describe`

  error[E0046]: not all trait items implemented, missing: `describe`
   --> src/main.rs:9:1
    |
  2 |     fn describe(&self) -> String;
    |     ----------------------------- `describe` from trait
  ...
  9 | impl Describe for Recipe {
    | ^^^^^^^^^^^^^^^^^^^^^^^^ missing `describe` in implementation
  ```

  A misspelled method name gives both errors at once: the wrong name is not part of the promise, and the right one is missing.
- **Printing a struct with `{}` before it keeps `Display`.** "`Book` doesn't implement `std::fmt::Display`", with a note that suggests `{:?}`. Use `{:?}` with `#[derive(Debug)]` for yourself, or keep `Display` for the people who read the output.
- **Calling iterator methods on a struct with its own `next`.** A method named `next` is not the promise:

  ```text
  error[E0599]: `TicketRoll` is not an iterator
    --> src/main.rs:19:27
     |
   1 | struct TicketRoll {
     | ----------------- method `sum` not found for this struct because it doesn't satisfy `TicketRoll: Iterator`
  ...
  19 |     let total: u32 = roll.sum();
     |                           ^^^ `TicketRoll` is not an iterator
  ```

  Put `next` in an `impl Iterator for TicketRoll` block.
- **Forgetting `type Item`.** The `Iterator` promise asks for the item type as well as `next`:

  ```text
  error[E0046]: not all trait items implemented, missing: `Item`
   --> src/main.rs:6:1
    |
  6 | impl Iterator for TicketRoll {
    | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^ missing `Item` in implementation
    |
    = help: implement the missing item: `type Item = /* Type */;`
  ```
````

## Words from this lesson

- **type parameter**: a stand-in for a type, written in angle brackets such as `<T>`, chosen at each use.
- **generic**: written once for many types, with a type parameter; a generic function or a generic struct.
- **trait**: a promise a type can keep, a named set of methods the type has.
- **trait bound**: `T: SomeTrait`, which says a type parameter may be any type that keeps that promise.
- **implement**: keep a trait's promise for a type, with an `impl Trait for Type` block.
- **`PartialOrd`**: the promise "can be compared with `<` and `>`", kept by numbers, decimals, characters and text.
- **`Display`**: the promise "can be shown to a person", which `{}` needs and which gives `to_string()`.
- **`Iterator`**: the promise kept by every iterator: a `next` method and an `Item` type, and in return every adapter and consumer.
- **interface**: what Java, C# and many other languages call a promise like a trait.
