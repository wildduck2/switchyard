---
id: blanket-impls-and-coherence
title: "Blanket impls and coherence"
summary: "`3.to_string()` works because the standard library implements `ToString` once, for every type with `Display`: a blanket impl. This lesson finds that impl in std's source, writes one of its own, and meets the rules that keep impls from colliding. Two impls that could cover one type are E0119, even when the overlap would only come from a future version of std. A foreign trait for a foreign type is E0117, the orphan rule, and E0210 for a type parameter. The way around it is a newtype, a wrapper of your own."
minutes: 40
objectives:
  - Explain where a blanket impl's methods come from, and find `ToString`'s blanket impl in the standard library's source
  - "Write a blanket impl, `impl<T: Bound> Trait for T`, and read E0119 for an impl that overlaps it, including the overlap a future version of a dependency could cause"
  - State the orphan rule, and read E0117 and E0210 for impls it forbids
  - Wrap a foreign type in a newtype to implement a foreign trait for it
  - Read E0119 for a derived trait that is also implemented by hand
sources:
  - title: The Rust Programming Language, Defining Shared Behavior with Traits
    url: https://doc.rust-lang.org/book/ch10-02-traits.html
  - title: The Rust Programming Language, Advanced Traits
    url: https://doc.rust-lang.org/book/ch20-02-advanced-traits.html
  - title: The Rust Reference, Implementations
    url: https://doc.rust-lang.org/reference/items/implementations.html#trait-implementation-coherence
  - title: The Rust Reference, Glossary
    url: https://doc.rust-lang.org/reference/glossary.html
  - title: Error code E0117
    url: https://doc.rust-lang.org/error_codes/E0117.html
  - title: Error code E0119
    url: https://doc.rust-lang.org/error_codes/E0119.html
  - title: Error code E0210
    url: https://doc.rust-lang.org/error_codes/E0210.html
resources:
  - title: RFC 2451, Re-Rebalancing Coherence
    url: https://rust-lang.github.io/rfcs/2451-re-rebalancing-coherence.html
    kind: spec
    note: "The change that lets `impl From<Local> for Vec<T>` compile: the rule about the first local type and the type parameters before it, with the reasoning behind each case."
  - title: Rust By Example, Derive
    url: https://doc.rust-lang.org/rust-by-example/trait/derive.html
    kind: guide
    note: "The traits `#[derive]` can implement, each of which is an impl like one written by hand."
---

## An impl for every T

Two calls that work, though neither type has an impl of `ToString` written for it:

```console runnable
$ cargo new blanket
    Creating binary (application) `blanket` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::fmt;

struct Celsius(f64);

impl fmt::Display for Celsius {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "{:.1}°C", self.0)
    }
}

fn main() {
    let number = 3.to_string();
    let temperature = Celsius(21.5).to_string();
    println!("{number} and {temperature}");
}
$ cargo run -q
3 and 21.5°C
```

- `Celsius` is a tuple struct with `Display`, written by hand: `{:.1}` prints the `f64` to one decimal place, followed by `°C`.
- `3.to_string()` and `Celsius(21.5).to_string()` make a `String` of each value, as `{}` would print it: `3` and `21.5°C`.
- `to_string` is the one method of the trait `ToString`. `Celsius` has no `impl ToString`, and neither does `i32`.

The Book: "We can also conditionally implement a trait for any type that implements another trait. Implementations of a trait on any type that satisfies the trait bounds are called blanket implementations and are used extensively in the Rust standard library." `ToString` has one, and its source is installed with the toolchain:

```console runnable
$ grep -n -A5 'ToString for T ' "$(rustc --print sysroot)/lib/rustlib/src/rust/library/alloc/src/string.rs"
2928:impl<T: fmt::Display + ?Sized> ToString for T {
2929-    #[inline]
2930-    fn to_string(&self) -> String {
2931-        <Self as SpecToString>::spec_to_string(self)
2932-    }
2933-}
--
2941:impl<T: fmt::Display + ?Sized> SpecToString for T {
2942-    // A common guideline is to not inline generic functions. However,
2943-    // removing `#[inline]` from this method causes non-negligible regressions.
2944-    // See <https://github.com/rust-lang/rust/pull/74852>, the last attempt
2945-    // to try to remove it.
2946-    #[inline]
```

- `rustc --print sysroot` prints the toolchain's folder, and `$(…)` puts that path into the command. The file is `string.rs` from `alloc`, the part of the standard library that holds `String`.
- `grep -n` prints line numbers, and `-A5` the five lines after each match. `--` separates the two matches.
- Line 2928 is the blanket impl: `impl<T: fmt::Display + ?Sized> ToString for T`. Every type `T` that implements `Display` gets `ToString`, and `?Sized` lets `T` be `str` too.
- The body passes the work to another trait of the standard library's, `SpecToString`, which has a blanket impl of its own: the second match, at line 2941.

So `Celsius` got `to_string` from its `Display` impl. The Book: "Blanket implementations appear in the documentation for the trait in the “Implementors” section."

## A blanket impl of your own

A blanket impl is a generic impl: it declares a type parameter, bounds it, and implements the trait for the parameter itself. `Shout` for every type with `Display`:

```console runnable
$ cat src/main.rs
use std::fmt::{self, Display};

trait Shout {
    fn shout(&self) -> String;
}

impl<T: Display> Shout for T {
    fn shout(&self) -> String {
        format!("{}!", self.to_string().to_uppercase())
    }
}

struct Celsius(f64);

impl fmt::Display for Celsius {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "{:.1}°c", self.0)
    }
}

fn main() {
    println!("{}", "hello".shout());
    println!("{}", 42.shout());
    println!("{}", Celsius(21.5).shout());
}
$ cargo run -q
HELLO!
42!
21.5°C!
```

- `impl<T: Display> Shout for T` implements `Shout` for every `T` that implements `Display`. The body can use `to_string` on `self`: `T` has `Display`, so it has `ToString`, through std's blanket impl.
- `"hello"`, `42` and `Celsius(21.5)` get `shout` without an impl of their own. `T` is `&str`, `i32` and `Celsius` in the three calls.
- This `Celsius` writes `°c`, and `to_uppercase` turns the whole text into capitals, the degree's `c` included.

## Impls that overlap

One trait, one type, one impl: if two impls could both apply to a type, the compiler would have to choose, and it refuses. A second impl for `String`, which has `Display`:

```console runnable
$ sed -n '/^impl Shout for String/,$p' src/main.rs
impl Shout for String {
    fn shout(&self) -> String {
        format!("{}!!!", self.to_uppercase())
    }
}
$ cargo build -q
error[E0119]: conflicting implementations of trait `Shout` for type `String`
  --> src/main.rs:27:1
   |
 7 | impl<T: Display> Shout for T {
   | ---------------------------- first implementation here
...
27 | impl Shout for String {
   | ^^^^^^^^^^^^^^^^^^^^^ conflicting implementation for `String`

For more information about this error, try `rustc --explain E0119`.
error: could not compile `blanket` (bin "blanket") due to 1 previous error
```

- [E0119](https://doc.rust-lang.org/error_codes/E0119.html): "conflicting implementations of trait `Shout` for type `String`". The error index: "There are conflicting trait implementations for the same type."
- "first implementation here" is the blanket impl at line 7, which covers `String` already, and the impl at line 27 is the conflicting one.
- The Reference: "Two trait implementations overlap when there is a non-empty intersection of the traits the implementation is for, the implementations can be instantiated with the same type." Here both can be instantiated with `String`.

A type without `Display` would seem safe. `Vec<char>` has no `Display`:

```console runnable
$ sed -n '/^impl Shout for Vec/,$p' src/main.rs
impl Shout for Vec<char> {
    fn shout(&self) -> String {
        let text: String = self.iter().collect();
        format!("{}!", text.to_uppercase())
    }
}
$ cargo build -q
error[E0119]: conflicting implementations of trait `Shout` for type `Vec<char>`
  --> src/main.rs:27:1
   |
 7 | impl<T: Display> Shout for T {
   | ---------------------------- first implementation here
...
27 | impl Shout for Vec<char> {
   | ^^^^^^^^^^^^^^^^^^^^^^^^ conflicting implementation for `Vec<char>`
   |
   = note: upstream crates may add a new impl of trait `std::fmt::Display` for type `std::vec::Vec<char>` in future versions

For more information about this error, try `rustc --explain E0119`.
error: could not compile `blanket` (bin "blanket") due to 1 previous error
```

- E0119 again, for `Vec<char>`. The blanket impl doesn't cover it today.
- The note gives the reason: "upstream crates may add a new impl of trait `std::fmt::Display` for type `std::vec::Vec<char>` in future versions". `Display` and `Vec` both belong to the standard library, which can add that impl in any release. The two impls would then overlap, and this program would stop compiling after a Rust update.
- The compiler checks for overlap that's possible, not only overlap that exists. Your code may only rely on what other crates can't change without breaking theirs.

A type of your own has no such risk:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    println!("{}", "hello".shout());
    println!("{}", 42.shout());
    println!("{}", Celsius(21.5).shout());
    println!("{}", Siren.shout());
}

struct Siren;

impl Shout for Siren {
    fn shout(&self) -> String {
        String::from("WEE-OOO-WEE-OOO!")
    }
}
$ cargo run -q
HELLO!
42!
21.5°C!
WEE-OOO-WEE-OOO!
```

- `Siren` is defined in this crate, and has no `Display`. No other crate can implement `Display` for it: that impl would need to be in this crate, where the compiler can see it. So `impl Shout for Siren` can't overlap the blanket impl, and it compiles.
- The blanket impl and the impl for one type now live side by side: three calls use the first, and `Siren.shout()` the second.

The Reference sums up both checks: "A trait implementation is considered incoherent if either the orphan rules check fails or there are overlapping implementation instances." Overlap is one; the orphan rule is the other.

## The orphan rule

A new package, `orphans`, tries to print a `Vec<String>` with `{}`:

```console runnable
$ cargo new orphans
    Creating binary (application) `orphans` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::fmt;

impl fmt::Display for Vec<String> {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "[{}]", self.join(", "))
    }
}

fn main() {
    let names = vec![String::from("Ada"), String::from("Grace")];
    println!("{names}");
}
$ cargo build -q
error[E0117]: only traits defined in the current crate can be implemented for types defined outside of the crate
 --> src/main.rs:3:1
  |
3 | impl fmt::Display for Vec<String> {
  | ^^^^^^^^^^^^^^^^^^^^^^-----------
  |                       |
  |                       `Vec` is not defined in the current crate
  |
  = note: impl doesn't have any local type before any uncovered type parameters
  = note: for more information see https://doc.rust-lang.org/reference/items/implementations.html#orphan-rules
  = note: define and implement a trait or new type instead

For more information about this error, try `rustc --explain E0117`.
error: could not compile `orphans` (bin "orphans") due to 1 previous error
```

- [E0117](https://doc.rust-lang.org/error_codes/E0117.html): "only traits defined in the current crate can be implemented for types defined outside of the crate". `Display` is std's, and so is `Vec`.
- The first note uses the Reference's terms: the impl has no local type, a type defined in this crate, and the second links the Reference's section on the orphan rules.
- The third note gives the two ways out: a trait of your own, or a type of your own.

The Reference: "The orphan rule states that a trait implementation is only allowed if either the trait or at least one of the types in the implementation is defined in the current crate." And why: "An orphan implementation is one that implements a foreign trait for a foreign type. If these were freely allowed, two crates could implement the same trait for the same type in incompatible ways, creating a situation where adding or updating a dependency could break compilation due to conflicting implementations." The Book: "This rule ensures that other people’s code can’t break your code and vice versa."

A type of yours inside the `Vec` doesn't change it:

```console runnable
$ cat src/main.rs
use std::fmt;

struct Celsius(f64);

impl fmt::Display for Vec<Celsius> {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "{} readings", self.len())
    }
}

fn main() {
    println!("{}", vec![Celsius(21.5), Celsius(19.0)]);
}
$ cargo build -q
error[E0117]: only traits defined in the current crate can be implemented for types defined outside of the crate
 --> src/main.rs:5:1
  |
5 | impl fmt::Display for Vec<Celsius> {
  | ^^^^^^^^^^^^^^^^^^^^^^------------
  |                       |
  |                       `Vec` is not defined in the current crate
  |
  = note: impl doesn't have any local type before any uncovered type parameters
  = note: for more information see https://doc.rust-lang.org/reference/items/implementations.html#orphan-rules
  = note: define and implement a trait or new type instead

For more information about this error, try `rustc --explain E0117`.
error: could not compile `orphans` (bin "orphans") due to 1 previous error
```

- The same E0117, for `Vec<Celsius>`, though `Celsius` is local. The type of the impl is `Vec`, with `Celsius` as its argument, and `Vec` is foreign.
- The Reference's glossary, on local types: "struct Foo is considered local, but Vec<Foo> is not. LocalType<ForeignType> is local."

## The newtype pattern

The Book: "It’s possible to get around this restriction using the newtype pattern, which involves creating a new type in a tuple struct." The tuple struct has one field, the foreign type, and the struct is local:

```console runnable
$ cat src/main.rs
use std::fmt;

struct Names(Vec<String>);

impl fmt::Display for Names {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "[{}]", self.0.join(", "))
    }
}

fn main() {
    let names = Names(vec![String::from("Ada"), String::from("Grace")]);
    println!("{names}");
    println!("{} names", names.0.len());
}
$ cargo run -q
[Ada, Grace]
2 names
```

- `struct Names(Vec<String>)` is a tuple struct with one field, the `Vec`. `Names` is defined in this crate, so `impl fmt::Display for Names` is allowed.
- In `fmt`, `self.0` is the `Vec`, and `join(", ")` joins its names with commas, inside square brackets.
- `names.0.len()` reaches the `Vec` the same way. `Names` has none of `Vec`'s methods, only `Display`. The Book: "The downside of using this technique is that Wrapper is a new type, so it doesn’t have the methods of the value it’s holding."
- The wrapper costs nothing when the program runs. The Book: "There is no runtime performance penalty for using this pattern, and the wrapper type is elided at compile time."

## A local type anywhere

The rule asks for a local type somewhere in the impl, and the trait's own type arguments count. `From<Celsius>` is a foreign trait with a local argument, and `f64` a foreign type:

```console runnable
$ cat src/main.rs
struct Celsius(f64);

impl From<Celsius> for f64 {
    fn from(temperature: Celsius) -> f64 {
        temperature.0
    }
}

fn main() {
    let degrees = f64::from(Celsius(21.5));
    println!("{degrees}");
}
$ cargo run -q
21.5
```

- `impl From<Celsius> for f64` converts a `Celsius` into an `f64`, the number inside it. `From` and `f64` are std's, and `Celsius` is local, so it's allowed. Lesson 5 is about `From`.
- `f64::from(Celsius(21.5))` calls it, and the program prints `21.5`.

The Reference states the rule for `impl<P1..=Pn> Trait<T1..=Tn> for T0` in two parts: "At least one of the types T0..=Tn must be a local type. Let Ti be the first such type." and "No uncovered type parameters P1..=Pn may appear in T0..Ti (excluding Ti)". Here `T0` is `f64` and `T1` is `Celsius`, the first local type, and the impl has no type parameters at all.

## Uncovered type parameters

A type parameter on its own could be any type, other crates' types included. The glossary: an uncovered type is "A type which does not appear as an argument to another type. For example, T is uncovered, but the T in Vec<T> is covered." A blanket impl of a foreign trait:

```console runnable
$ cat src/main.rs
use std::fmt;

trait Shout {
    fn shout(&self) -> String;
}

impl<T: Shout> fmt::Display for T {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "{}", self.shout())
    }
}

fn main() {}
$ cargo build -q
error[E0210]: type parameter `T` must be used as an argument to some local type (e.g., `MyStruct<T>`)
 --> src/main.rs:7:6
  |
7 | impl<T: Shout> fmt::Display for T {
  |      ^ uncovered type parameter
  |
  = note: implementing a foreign trait is only possible if at least one of the types for which it is implemented is local
  = note: only traits defined in the current crate can be implemented for a type parameter

For more information about this error, try `rustc --explain E0210`.
error: could not compile `orphans` (bin "orphans") due to 1 previous error
```

- `impl<T: Shout> fmt::Display for T` would implement std's `Display` for every type with `Shout`. `Shout` is local, but it's only a bound: the impl is for `T`, and `T` could be a type from another crate.
- [E0210](https://doc.rust-lang.org/error_codes/E0210.html): "type parameter `T` must be used as an argument to some local type (e.g., `MyStruct<T>`)". `T` is uncovered, and the label says so.
- The two notes restate the rule: a foreign trait needs a local type in the impl, and "only traits defined in the current crate can be implemented for a type parameter". `impl<T: Display> Shout for T` was fine because `Shout` is local.

The Reference on what this gives library authors: "The orphan rule enables library authors to add new implementations to their traits without fear that they’ll break downstream code."

## A derive is an impl

`#[derive(Clone)]` writes an impl of `Clone`, and it counts like one written by hand:

```console runnable
$ cat src/main.rs
#[derive(Debug, Clone)]
struct Point {
    x: i32,
    y: i32,
}

impl Clone for Point {
    fn clone(&self) -> Point {
        Point {
            x: self.x,
            y: self.y,
        }
    }
}

fn main() {
    let p = Point { x: 1, y: 2 };
    println!("{:?}", p.clone());
}
$ cargo build -q
error[E0119]: conflicting implementations of trait `Clone` for type `Point`
 --> src/main.rs:1:17
  |
1 | #[derive(Debug, Clone)]
  |                 ^^^^^ conflicting implementation for `Point`
...
7 | impl Clone for Point {
  | -------------------- first implementation here

For more information about this error, try `rustc --explain E0119`.
error: could not compile `orphans` (bin "orphans") due to 1 previous error
```

- E0119: "conflicting implementations of trait `Clone` for type `Point`". The derive at line 1 is one impl, and `impl Clone for Point` at line 7 is the other.
- Keep one: take `Clone` out of the derive to keep the impl by hand, or delete the impl to keep the derive.

## Check yourself

```quiz
id: where-to-string
question: "`Celsius` implements `Display` and nothing else. Why does `Celsius(21.5).to_string()` compile?"
options:
  - text: "std has a blanket impl, `impl<T: Display + ?Sized> ToString for T`, which covers every type with `Display`"
    correct: true
  - text: "`to_string` is a method of `Display`"
    why: "`Display` has one method, `fmt`. `to_string` belongs to `ToString`, which `Celsius` gets through the blanket impl."
  - text: "`{}` and `to_string` are the same macro"
    why: "`to_string` is a method of a trait. It uses `Display`'s `fmt`, as `{}` does, which is why the two print the same."
explain: "The blanket impl in `alloc/src/string.rs` gives `ToString` to every `T` that implements `Display`."
```

```quiz
id: overlap-string
question: "With `impl<T: Display> Shout for T` in the crate, why is `impl Shout for String` an error?"
options:
  - text: "`String` implements `Display`, so the blanket impl covers it already: two impls of `Shout` for one type"
    correct: true
  - text: "`String` is a foreign type, and `Shout` can't be implemented for it"
    why: "`Shout` is local, and a local trait can be implemented for any type. The error is E0119, overlap, not the orphan rule."
  - text: "A blanket impl must be the only impl of its trait"
    why: "`impl Shout for Siren` compiles beside it: `Siren` can never have `Display` from another crate, so the two can't overlap."
explain: "E0119's \"first implementation here\" points at the blanket impl, which already includes `String`."
```

```quiz
id: future-overlap
question: "`Vec<char>` doesn't implement `Display`. Why is `impl Shout for Vec<char>` still E0119 next to `impl<T: Display> Shout for T`?"
options:
  - text: "The standard library may add `Display` for `Vec<char>` in a future version, and the impls would then overlap"
    correct: true
  - text: "`Vec<char>` implements `Display` through `char`"
    why: "It doesn't: a `Vec` of any type has no `Display`. The note says \"upstream crates may add a new impl\", not that one exists."
  - text: "A blanket impl covers every type, whatever its bound"
    why: "The bound limits it to types with `Display`. `Siren`, without `Display`, got an impl of its own."
explain: "The compiler checks for overlap that a dependency could cause without breaking its own rules, so an update can't break your build."
```

```quiz
id: orphan-which
question: "In your crate, which of these impls breaks the orphan rule?"
options:
  - text: "`impl fmt::Display for Vec<Celsius>`, with `Celsius` your own type"
    correct: true
  - text: "`impl From<Celsius> for f64`"
    why: "`Celsius`, a type argument of the trait, is local, and it's the first local type. The impl compiles."
  - text: "`impl Shout for Vec<String>`, with `Shout` your own trait"
    why: "A local trait can be implemented for any type. The orphan rule is about foreign traits."
explain: "`Vec<Celsius>` is a `Vec`, a foreign type, whatever its argument. The glossary: \"struct Foo is considered local, but Vec<Foo> is not.\""
```

```quiz
id: newtype-cost
question: "`struct Names(Vec<String>)` implements `Display`. What does the wrapper cost?"
options:
  - text: "Nothing at run time, but `Names` has none of `Vec`'s methods: the code reaches them through `.0`"
    correct: true
  - text: "A copy of the `Vec` each time `Display` runs"
    why: "`fmt` takes `&self`, and `self.0` reaches the `Vec` inside without a copy."
  - text: "An extra pointer, from `Names` to the `Vec`"
    why: "A tuple struct holds its field directly. The Book: \"the wrapper type is elided at compile time.\""
explain: "The Book: \"There is no runtime performance penalty for using this pattern\"; the downside is that the new type \"doesn’t have the methods of the value it’s holding\"."
```

```quiz
id: uncovered-param
question: "Why is `impl<T: Shout> fmt::Display for T` rejected, though `Shout` is your own trait?"
options:
  - text: "The impl is for `T`, an uncovered type parameter, which could be any type from any crate: E0210"
    correct: true
  - text: "A blanket impl can only be written for a trait from the standard library"
    why: "`impl<T: Display> Shout for T` is a blanket impl of a local trait, and it compiles."
  - text: "`Display` can't have a bound in its impl"
    why: "Bounds are fine. The problem is the type: `Shout` is a bound on `T`, not a local type in the impl."
explain: "A foreign trait needs a local type in the impl. A bound doesn't make `T` local; `T` inside a local type, as in `MyStruct<T>`, would be covered."
```

```quiz
id: derive-and-impl
question: "A struct has `#[derive(Debug, Clone)]` and an `impl Clone for Point`. What happens?"
options:
  - text: "E0119: the derive is an impl of `Clone` too, and there are two"
    correct: true
  - text: "The impl written by hand replaces the derived one"
    why: "Nothing chooses between them: two impls of one trait for one type is a conflict."
  - text: "The derived `Clone` is used, and the impl is ignored with a warning"
    why: "It's an error, not a warning, and the build stops."
explain: "Remove `Clone` from the derive to keep the impl by hand, or the impl to keep the derive."
```

```command
id: explain-e0117
question: Print rustc's full explanation of E0117, the error for implementing a trait from another crate for a type from another crate.
accept: [rustc --explain E0117]
pattern: '^rustc --explain E0117$'
placeholder: rustc …
```

## Practice

```task
id: a-blanket-impl
title: One impl for every printable type
goal: |
  `~/lab/crates/labels` has a trait, `Tag`, whose one method, `tag`, writes a value in square brackets for a log line: `[42]`, `[disk full]`. It has three impls, for `i32`, `f64` and `&str`, with the same body. A `char`, a `String` or a type of your own gets no `tag` at all. Replace the three with one blanket impl:

  - `tag` works for every type that implements `Display`, and writes the value as `{}` would, in square brackets
  - `line(level, values)` works as before, for a slice of any of those types
  - there is no impl for one type left: `impl Tag for i32`, `f64` and `&str` are gone
hints:
  - "The three bodies only use `{self}` in `format!`, and `{}` works for any type that implements `Display`."
  - "A blanket impl declares a type parameter and implements the trait for it: `impl<T: Display> Tag for T { … }`, with `use std::fmt::Display;` at the top."
  - "The old impls have to go: with the blanket impl, `i32` already implements `Tag`, and a second impl for it is E0119."
folder: /home/learner/lab/crates/labels
setup: |
  @include shared/blanket-impls-and-coherence.sh
checks:
  - name: Tag passes the tests
    run: |
      sy-test /home/learner/lab/crates/labels <<'RS'
      use labels::{Tag, line};
      use std::fmt;

      struct Celsius(f64);

      impl fmt::Display for Celsius {
          fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
              write!(f, "{:.1}°C", self.0)
          }
      }

      #[test]
      fn the_three_types() {
          assert_eq!(42.tag(), "[42]");
          assert_eq!(2.5.tag(), "[2.5]");
          assert_eq!("disk full".tag(), "[disk full]");
          assert_eq!(line("INFO", &[200, 404]), "INFO [200] [404]");
      }

      #[test]
      fn more_types() {
          assert_eq!('x'.tag(), "[x]");
          assert_eq!(String::from("ok").tag(), "[ok]");
          assert_eq!(7u64.tag(), "[7]");
          assert_eq!(false.tag(), "[false]");
      }

      #[test]
      fn a_type_of_your_own() {
          assert_eq!(Celsius(21.5).tag(), "[21.5°C]");
          assert_eq!(line("WARN", &[Celsius(81.0), Celsius(79.5)]), "WARN [81.0°C] [79.5°C]");
      }
      RS
    expect: ok
  - name: There is no impl for one type
    run: grep -c -E '^impl Tag for' /home/learner/lab/crates/labels/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/labels
    expect: ok
solution: |
  cd /home/learner/lab/crates/labels
  cat > src/lib.rs <<'RS'
  use std::fmt::Display;

  /// A value written in square brackets, for a log line: `[42]`, `[disk full]`.
  pub trait Tag {
      fn tag(&self) -> String;
  }

  impl<T: Display> Tag for T {
      fn tag(&self) -> String {
          format!("[{self}]")
      }
  }

  /// A log line: the level, then each value's tag, separated by spaces.
  pub fn line<T: Tag>(level: &str, values: &[T]) -> String {
      let mut line = String::from(level);
      for value in values {
          line.push(' ');
          line.push_str(&value.tag());
      }
      line
  }
  RS
  cargo build
```

```task
id: newtype
title: A playlist that prints
goal: |
  `~/lab/crates/playlist` has a `Song`, which displays as `Intro (1:05)`, and keeps a playlist as a `Vec<Song>`. It doesn't build: it implements `Display` for `Vec<Song>`, and the orphan rule says no. Make it build, with a type of its own for a playlist:

  - a public tuple struct `Playlist` that wraps the songs in a public field, so `Playlist(songs)` makes one and `playlist.0` is the `Vec<Song>`
  - a `Playlist` displays one song per line, numbered from 1, each followed by a line break: `1. Intro (1:05)` then `2. Outro (4:20)`
  - `playlist.seconds()` is the length of the whole playlist, in seconds
hints:
  - "Build it and read E0117: `Display` comes from `std`, and so does `Vec`. A `Song` inside it doesn't make `Vec<Song>` a type of yours."
  - "`pub struct Playlist(pub Vec<Song>);` is a type of yours, so `impl fmt::Display for Playlist` is allowed. In the body, `self.0` is the `Vec`."
  - "`seconds` goes in an `impl Playlist` block: add up `song.seconds` for each song in `&self.0`."
folder: /home/learner/lab/crates/playlist
setup: |
  @include shared/blanket-impls-and-coherence.sh
checks:
  - name: Playlist passes the tests
    run: |
      sy-test /home/learner/lab/crates/playlist <<'RS'
      use playlist::{Playlist, Song};

      fn song(title: &str, seconds: u32) -> Song {
          Song { title: title.to_string(), seconds }
      }

      #[test]
      fn display() {
          let list = Playlist(vec![song("Intro", 65), song("Outro", 260)]);
          assert_eq!(list.to_string(), "1. Intro (1:05)\n2. Outro (4:20)\n");
          assert_eq!(Playlist(Vec::new()).to_string(), "");
      }

      #[test]
      fn length() {
          let mut list = Playlist(vec![song("Intro", 65)]);
          assert_eq!(list.seconds(), 65);
          list.0.push(song("Outro", 260));
          assert_eq!(list.seconds(), 325);
          assert_eq!(Playlist(Vec::new()).seconds(), 0);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/playlist
    expect: ok
solution: |
  cd /home/learner/lab/crates/playlist
  cat > src/lib.rs <<'RS'
  use std::fmt;

  /// A song, which displays as its title and its length: `Intro (1:05)`.
  pub struct Song {
      pub title: String,
      pub seconds: u32,
  }

  impl fmt::Display for Song {
      fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
          write!(
              f,
              "{} ({}:{:02})",
              self.title,
              self.seconds / 60,
              self.seconds % 60
          )
      }
  }

  /// The songs of a playlist, in the order they play.
  pub struct Playlist(pub Vec<Song>);

  /// A playlist displays one song per line, numbered from 1.
  impl fmt::Display for Playlist {
      fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
          for (i, song) in self.0.iter().enumerate() {
              writeln!(f, "{}. {song}", i + 1)?;
          }
          Ok(())
      }
  }

  impl Playlist {
      /// The length of the whole playlist, in seconds.
      pub fn seconds(&self) -> u32 {
          let mut total = 0;
          for song in &self.0 {
              total += song.seconds;
          }
          total
      }
  }
  RS
  cargo build
```

```task
id: resolve-a-conflict
title: Two impls that might overlap
goal: |
  `~/lab/crates/sizes` has a trait, `Size`, for how many bytes a value takes up, with two impls: a blanket impl for every type that implements `Display`, which counts the bytes of what it prints, and an impl for `Vec<u8>`, raw bytes, which counts the bytes themselves. It doesn't build: E0119. Make it build, and keep both kinds of value:

  - `size` works for every type that implements `Display`, types of other crates included, and is the length in bytes of what it prints: `"héllo".size()` is 6
  - raw bytes go in a public tuple struct, `Bytes`, that wraps a `Vec<u8>` in a public field, and `Bytes(bytes).size()` is the number of bytes
hints:
  - "Build it and read the note under E0119. `Vec<u8>` doesn't implement `Display` today, but `std` is allowed to add that impl, and then `Vec<u8>` would have two impls of `Size`."
  - "The blanket impl has to stay: it's the only impl that covers types the crate has never seen. Put the bytes in a type of your own instead: `pub struct Bytes(pub Vec<u8>);`."
  - "Only your crate can implement `Display` for `Bytes`, and it doesn't, so the compiler knows `impl Size for Bytes` can't overlap the blanket impl. In the body, `self.0.len()` is the number of bytes."
folder: /home/learner/lab/crates/sizes
setup: |
  @include shared/blanket-impls-and-coherence.sh
checks:
  - name: Size passes the tests
    run: |
      sy-test /home/learner/lab/crates/sizes <<'RS'
      use sizes::{Bytes, Size};
      use std::fmt;

      struct Celsius(f64);

      impl fmt::Display for Celsius {
          fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
              write!(f, "{:.1}°C", self.0)
          }
      }

      #[test]
      fn anything_printable() {
          assert_eq!("héllo".size(), 6);
          assert_eq!(String::from("hello").size(), 5);
          assert_eq!(1234.size(), 4);
          assert_eq!((-1.5).size(), 4);
          assert_eq!(Celsius(21.5).size(), 7);
      }

      #[test]
      fn raw_bytes() {
          assert_eq!(Bytes(vec![0, 255, 7]).size(), 3);
          assert_eq!(Bytes(b"GIF89a".to_vec()).size(), 6);
          assert_eq!(Bytes(Vec::new()).size(), 0);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/sizes
    expect: ok
solution: |
  cd /home/learner/lab/crates/sizes
  cat > src/lib.rs <<'RS'
  use std::fmt::Display;

  /// How many bytes a value takes up when it's written out.
  pub trait Size {
      fn size(&self) -> usize;
  }

  /// Anything that can be printed: the length of what it prints, in bytes.
  impl<T: Display> Size for T {
      fn size(&self) -> usize {
          self.to_string().len()
      }
  }

  /// Raw bytes, such as the contents of an image file.
  pub struct Bytes(pub Vec<u8>);

  /// Raw bytes: one each.
  impl Size for Bytes {
      fn size(&self) -> usize {
          self.0.len()
      }
  }
  RS
  cargo build
```
