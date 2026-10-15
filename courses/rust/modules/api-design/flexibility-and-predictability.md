---
id: flexibility-and-predictability
title: "Flexibility and predictability"
summary: "A flexible API asks callers for as little as it needs, and a predictable one behaves the way Rust's conventions say it will. This lesson takes `tint` through both: a constructor that takes a `String` without copying it, an `average` that accepts any iterator of colors instead of a `&Vec`, a `mix` that's a method and not a `+`, a search that returns what it found along the way, and a builder for gradients, with the trap a borrowing builder sets for a `let`."
minutes: 45
objectives:
  - "Take ownership of an argument a function keeps, and borrow one it only reads, so the caller decides where data is copied"
  - "Accept `impl IntoIterator`, `impl Into<String>` or `impl AsRef<...>` where a function needs only that, and weigh what generics cost"
  - "Make operations with a clear receiver methods, keep conversions on the more specific type, and give constructors the `new`, `with_` and `from_` names"
  - "Return everything a function computed that a caller might need, in a return value, never through an out-parameter"
  - "Overload operators only for operations that behave like them, and implement `Deref` only for smart pointers"
  - "Write a non-consuming builder with `&mut self` methods, and explain when a builder must consume itself instead"
sources:
  - title: "Rust API Guidelines: Predictability"
    url: https://rust-lang.github.io/api-guidelines/predictability.html
  - title: "Rust API Guidelines: Flexibility"
    url: https://rust-lang.github.io/api-guidelines/flexibility.html
  - title: "Rust API Guidelines: Type safety"
    url: https://rust-lang.github.io/api-guidelines/type-safety.html
  - title: "std::convert::AsRef"
    url: https://doc.rust-lang.org/std/convert/trait.AsRef.html
  - title: "std::ops::Deref"
    url: https://doc.rust-lang.org/std/ops/trait.Deref.html
resources:
  - title: "Rust Design Patterns: Builder"
    url: https://rust-unofficial.github.io/patterns/patterns/creational/builder.html
    kind: article
    note: "The builder pattern as a pattern, with its trade-offs against constructors and `Default`."
  - title: "Rust Design Patterns: Deref polymorphism"
    url: https://rust-unofficial.github.io/patterns/anti_patterns/deref.html
    kind: article
    note: "Why using `Deref` to make one struct act like another, as if it inherited from it, surprises callers: the anti-pattern behind C-DEREF."
---
## What flexibility and predictability ask for

Lesson 2 made `tint`'s types work with the rest of Rust. This lesson is about its functions: what they ask callers to hand over, what they hand back, and whether they behave the way their shape suggests. Two chapters of the guidelines cover it, plus the builder from a third:

| Code | Guideline | In this lesson |
|---|---|---|
| C-CALLER-CONTROL | Caller decides where to copy and place data | `Palette::new` takes `impl Into<String>` |
| C-GENERIC | Functions minimize assumptions about parameters by using generics | `average` over any iterator of colors |
| C-METHOD | Functions with a clear receiver are methods | `Rgb::mix` |
| C-OVERLOAD | Operator overloads are unsurprising | why `mix` isn't `+` |
| C-CONV-SPECIFIC | Conversions live on the most specific type involved | `from_hex` and `to_hex` on `Rgb` |
| C-CTOR | Constructors are static, inherent methods | `new`, `with_` and `from_` |
| C-INTERMEDIATE | Functions expose intermediate results to avoid duplicate work | `binary_search`, `insert`, and `nearest` in the practice |
| C-NO-OUT | Functions do not take out-parameters | `split_at_luma` in the practice |
| C-DEREF | Only smart pointers implement `Deref` and `DerefMut` | `AsRef` instead, in the practice |
| C-SMART-PTR | Smart pointers do not add inherent methods | `Box::into_raw` |
| C-OBJECT | Traits are object-safe if they may be useful as a trait object | `Read` and `Write` |
| C-BUILDER | Builders enable construction of complex values | `Gradient` |

The lesson starts from `tint 4`: lesson 2's end, with the practice's `FromIterator`, `Extend`, `IntoIterator` and derives on `Palette`.

## Who copies the name

`Palette::new` takes the name as a `&str` and keeps a `String`, so it has to copy. `examples/owned.rs` checks whether it did, by comparing where the caller's text lives with where the palette's name lives. `as_ptr` returns the address of a string's first byte:

```console runnable
$ grep -n -A6 'pub fn new' src/palette.rs
17:    pub fn new(name: &str) -> Palette {
18-        Palette {
19-            name: name.to_string(),
20-            colors: Vec::new(),
21-        }
22-    }
23-
$ cat examples/owned.rs
use tint::Palette;

fn main() {
    let name = String::from("sunset");
    let buffer = name.as_ptr();
    let p = Palette::new(&name);
    println!("same buffer: {}", p.name().as_ptr() == buffer);
}
$ cargo run -q --example owned
same buffer: false
```

`name.to_string()` allocates a new buffer and copies the bytes into it, so the two addresses differ. That's right when the caller wants to keep `name`. It's a waste when the caller built the `String` only to name the palette: it pays for a copy, and then drops its own. The function made the choice for the caller, and C-CALLER-CONTROL says it shouldn't: "If a function requires ownership of an argument, it should take ownership of the argument rather than borrowing and cloning the argument."

`new(name: String)` would follow the rule, but every `Palette::new("warm")` would then need a `.to_string()`. `impl Into<String>` takes both: anything that converts into a `String`, through the `From` impls lesson 2 relied on. A sed changes the signature and the body:

```console runnable
$ sed -i 's/pub fn new(name: &str) -> Palette {/pub fn new(name: impl Into<String>) -> Palette {/; s/name: name.to_string(),/name: name.into(),/' src/palette.rs
$ grep -n -B1 -A6 'pub fn new' src/palette.rs
16-    /// An empty palette called `name`.
17:    pub fn new(name: impl Into<String>) -> Palette {
18-        Palette {
19-            name: name.into(),
20-            colors: Vec::new(),
21-        }
22-    }
23-
$ cat examples/owned.rs
use tint::Palette;

fn main() {
    let name = String::from("sunset");
    let buffer = name.as_ptr();
    let p = Palette::new(&name);
    println!("borrowed: same buffer: {}", p.name().as_ptr() == buffer);

    let name = String::from("sunrise");
    let buffer = name.as_ptr();
    let p = Palette::new(name);
    println!("moved: same buffer: {}", p.name().as_ptr() == buffer);

    let p = Palette::new("warm");
    println!("{}", p.name());
}
$ cargo run -q --example owned
borrowed: same buffer: false
moved: same buffer: true
warm
```

The three calls convert three different types:

- `&name` is a `&String`. The standard library's `From<&String> for String` clones it, so the buffer is new, as before. The caller kept `name`, so a copy is what it asked for.
- `name` is a `String`, moved into `new`. `From<T> for T`, the impl every type has, returns it as it is: `name.into()` is the same buffer, and nothing is copied.
- `"warm"` is a `&str`, and `From<&str> for String` copies it, as `to_string` did.

The caller decides by what it passes, which is the guideline's point. The other half of it goes the other way: "If a function does not require ownership of an argument, it should take a shared or exclusive borrow of the argument rather than taking ownership and dropping the argument." `Palette::name` and `write_to`'s `&self` follow that half already.

The cost of `impl Into<String>` is that `new` is now generic. Each type it's called with gets its own copy of the function, which for a function this small is nothing, and its signature is a little harder to read. There's one subtler change: a generic parameter isn't a place where Rust applies deref coercion. A caller that passed a `&Box<str>`, which used to coerce to `&str`, now gets an error, because `&Box<str>` doesn't implement `Into<String>`. The last lesson of this module is about which changes like that break callers.

## Any colors, not a `&Vec`

`tint` gets a function to average colors, written the first way that comes to mind, taking a `&Vec<Rgb>`. It goes in `src/lib.rs`, before `impl fmt::Display for Rgb`:

```console runnable
$ sed -n '/^\/\/\/ The average/,/^}/p' src/lib.rs
/// The average of the colors: each level the mean of theirs, rounded down. `None` if there are
/// none.
pub fn average(colors: &Vec<Rgb>) -> Option<Rgb> {
    if colors.is_empty() {
        return None;
    }
    let n = colors.len() as u64;
    let sum = |level: fn(&Rgb) -> u8| colors.iter().map(|c| u64::from(level(c))).sum::<u64>();
    Some(Rgb {
        r: (sum(|c| c.r) / n) as u8,
        g: (sum(|c| c.g) / n) as u8,
        b: (sum(|c| c.b) / n) as u8,
    })
}
$ cat examples/average.rs
use tint::{BLACK, Palette, Rgb, WHITE, average};

fn show(c: Option<Rgb>) -> String {
    c.map_or("none".to_string(), |c| c.to_string())
}

fn main() {
    let warm: Palette = ["#ff8800", "#cc3300", "#ffd700"]
        .iter()
        .map(|h| h.parse::<Rgb>().unwrap())
        .collect();
    let colors: Vec<Rgb> = warm.clone().into_vec();
    println!("a Vec: {}", show(average(&colors)));
    println!("an array: {}", show(average(&[BLACK, WHITE])));
    println!("a palette: {}", show(average(&warm)));
    println!(
        "bright ones: {}",
        show(average(warm.iter().filter(|c| c.luma() > 100)))
    );
}
$ cargo run -q --example average
error[E0308]: mismatched types
  --> examples/average.rs:14:43
   |
14 |     println!("an array: {}", show(average(&[BLACK, WHITE])));
   |                                   ------- ^^^^^^^^^^^^^^^ expected `&Vec<Rgb>`, found `&[Rgb; 2]`
   |                                   |
   |                                   arguments to this function are incorrect
   |
   = note: expected reference `&Vec<Rgb>`
              found reference `&[Rgb; 2]`
note: function defined here
  --> src/lib.rs:87:8
   |
87 | pub fn average(colors: &Vec<Rgb>) -> Option<Rgb> {
   |        ^^^^^^^

error[E0308]: mismatched types
  --> examples/average.rs:15:44
   |
15 |     println!("a palette: {}", show(average(&warm)));
   |                                    ------- ^^^^^ expected `&Vec<Rgb>`, found `&Palette`
   |                                    |
   |                                    arguments to this function are incorrect
   |
   = note: expected reference `&Vec<Rgb>`
              found reference `&Palette`
note: function defined here
  --> src/lib.rs:87:8
   |
87 | pub fn average(colors: &Vec<Rgb>) -> Option<Rgb> {
   |        ^^^^^^^

error[E0308]: mismatched types
  --> examples/average.rs:18:22
   |
18 |         show(average(warm.iter().filter(|c| c.luma() > 100)))
   |              ------- ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ expected `&Vec<Rgb>`, found `Filter<Iter<'_>, {closure@...}>`
   |              |
   |              arguments to this function are incorrect
   |
   = note: expected reference `&Vec<Rgb>`
                 found struct `Filter<tint::palette::Iter<'_>, {closure@examples/average.rs:18:41: 18:44}>`
note: function defined here
  --> src/lib.rs:87:8
   |
87 | pub fn average(colors: &Vec<Rgb>) -> Option<Rgb> {
   |        ^^^^^^^

For more information about this error, try `rustc --explain E0308`.
error: could not compile `tint` (example "average") due to 3 previous errors
```

`examples/average.rs` calls it four ways, and only the first compiles. `&[BLACK, WHITE]` is a reference to an array, `&warm` a reference to a palette, and `warm.iter().filter(...)` an iterator that yields the bright colors. All three have colors to average, and `average` can't take any of them, because it asked for one container type. Clippy flags the parameter even before a caller tries:

```console runnable
$ cargo clippy
    Checking tint v0.1.0 (/home/learner/lab/tint)
warning: writing `&Vec` instead of `&[_]` involves a new object where a slice will do
  --> src/lib.rs:87:24
   |
87 | pub fn average(colors: &Vec<Rgb>) -> Option<Rgb> {
   |                        ^^^^^^^^^
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#ptr_arg
   = note: `#[warn(clippy::ptr_arg)]` on by default
help: change this to
   |
87 - pub fn average(colors: &Vec<Rgb>) -> Option<Rgb> {
87 + pub fn average(colors: &[Rgb]) -> Option<Rgb> {
   |

warning: `tint` (lib) generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
```

`ptr_arg` suggests `&[Rgb]`, a slice, which a `&Vec<Rgb>` and a `&[Rgb; 2]` both coerce to. That would fix the first two calls. The palette and the filtered iterator still couldn't be passed, and a caller would have to `collect` them into a `Vec` first, an allocation only to call `average`.

C-GENERIC goes further than clippy: "The fewer assumptions a function makes about its inputs, the more widely usable it becomes." `average` reads each color once, in order, so all it needs is something to iterate over. The guideline's own example is `fn foo<I: IntoIterator<Item = i64>>(iter: I)`, preferred over `&[i64]`, `&Vec<i64>` or any other collection "if the function only needs to iterate over the data."

There's one wrinkle. A `&Vec<Rgb>` yields `&Rgb`, and an array by value yields `Rgb`, so the item type can't be fixed as either. `Borrow<Rgb>` covers both: the standard library implements `Borrow<T>` for `T` itself and for `&T`, and `c.borrow()` gives a `&Rgb` from either:

```console runnable
$ sed -n '/^use std::borrow/p; /^\/\/\/ The average/,/^}/p' src/lib.rs
use std::borrow::Borrow;
/// The average of the colors: each level the mean of theirs, rounded down. `None` if there are
/// none.
pub fn average<I>(colors: I) -> Option<Rgb>
where
    I: IntoIterator,
    I::Item: Borrow<Rgb>,
{
    let (mut r, mut g, mut b, mut n) = (0u64, 0u64, 0u64, 0u64);
    for c in colors {
        let c = c.borrow();
        r += u64::from(c.r);
        g += u64::from(c.g);
        b += u64::from(c.b);
        n += 1;
    }
    if n == 0 {
        return None;
    }
    Some(Rgb {
        r: (r / n) as u8,
        g: (g / n) as u8,
        b: (b / n) as u8,
    })
}
$ cargo run -q --example average
a Vec: #ee8600
an array: #7f7f7f
a palette: #ee8600
bright ones: #ffaf00
```

`use std::borrow::Borrow;` brings the trait in, so `c.borrow()` can be called. The body counts as it goes, because an iterator doesn't know its length in advance; an empty one still returns `None`. All four calls compile now:

- `average(&colors)` iterates a `&Vec<Rgb>`, yielding `&Rgb`. The three colors average to `#ee8600`: red is `(255 + 204 + 255) / 3`, 238, which is `ee`.
- `average(&[BLACK, WHITE])` iterates a `&[Rgb; 2]`: each level is `255 / 2`, 127, `7f`, rounded down.
- `average(&warm)` uses the `IntoIterator for &Palette` from lesson 2's practice. Without that impl, a palette couldn't be passed here at all.
- The filter keeps the two colors whose luma is over 100, `#ff8800` and `#ffd700`.

The guideline lists what the generic version costs, too. "Code size. Specializing generic functions means that the function body is duplicated." Four different argument types here make four copies of `average` in the binary, each optimized for its type. And "Signature verbosity": the `where` clause is three lines that `&Vec<Rgb>` didn't need. For a function as widely useful as an average, both are worth it. For a function only ever called with one type, they aren't.

The standard library does the same in many places. `File::open` takes any `P: AsRef<Path>`, so it accepts `"f.txt"`, a `Path`, a `PathBuf` or a `String`. `AsRef` is the right bound when a function needs to borrow its argument as one specific type, and the practice gives `Palette` an `AsRef<[Rgb]>` for exactly that.

## A method, not an operator

Mixing two colors, the color halfway between them, is an operation with a clear receiver, so C-METHOD makes it a method rather than a free function like `average`. The guideline prefers a method, `frob(&self, w: widget)`, over a function, `frob(foo: &Foo, w: widget)`, "for any operation that is clearly associated with a particular type." A method needs no import, borrows its receiver automatically, and shows up in `Rgb`'s rustdoc page, where a caller looks for what a color can do. It goes in `impl Rgb`, before `from_name`:

```console runnable
$ sed -n '/The color halfway/,/^    }/p' src/lib.rs
    /// The color halfway between this one and `other`: each level the mean of the two, rounded
    /// down.
    pub fn mix(self, other: Rgb) -> Rgb {
        let mid = |a: u8, b: u8| ((u16::from(a) + u16::from(b)) / 2) as u8;
        Rgb {
            r: mid(self.r, other.r),
            g: mid(self.g, other.g),
            b: mid(self.b, other.b),
        }
    }
```

`self` is taken by value because `Rgb` is `Copy`, as `to_grey` takes it. The levels are added as `u16`, because 255 + 255 doesn't fit in a `u8`.

Mixing looks like it could be an operator: `black + white` reads well. C-OVERLOAD says why it shouldn't be: "implement Mul only for an operation that bears some resemblance to multiplication (and shares the expected properties, e.g. associativity), and so on for the other traits." `examples/mix.rs` checks associativity:

```console runnable
$ cat examples/mix.rs
use tint::{BLACK, Rgb, WHITE, average};

fn main() {
    let red = Rgb::from([255, 0, 0]);
    println!("(black mix white) mix red: {}", BLACK.mix(WHITE).mix(red));
    println!("black mix (white mix red): {}", BLACK.mix(WHITE.mix(red)));
    println!(
        "average of the three:      {}",
        average([BLACK, WHITE, red]).unwrap()
    );
}
$ cargo run -q --example mix
(black mix white) mix red: #bf3f3f
black mix (white mix red): #7f3f3f
average of the three:      #aa5555
```

`(a + b) + c` and `a + (b + c)` are the same for numbers, and a reader of `black + white + red` would expect a color made equally of the three. Mixing isn't associative: mixing black and white first and then red gives red half the weight, `#bf3f3f`, while mixing white and red first and then black gives black half the weight, `#7f3f3f`. Neither is the even blend, which is `average`'s `#aa5555`. As `+`, the first line would be what `black + white + red` means, because Rust groups `+` from the left, and nothing at the call site would warn that the order matters. As a method, the chain of calls shows the order.

Operators belong to types where they mean what they mean for numbers: `Add` for vectors in a geometry library, `Mul` for matrices, `BitOr` for flag sets, where `|` combines flags. [[trait-objects-and-advanced-traits]] showed how to implement them.

## Conversions and constructors

`Rgb` already follows C-CONV-SPECIFIC, from lesson 1: "Conversions should live with the more specific of the involved types." Every color can be written as a string, but few strings are colors, so `Rgb` is the more specific type, and it holds both directions: `Rgb::from_hex` takes a `&str` and `to_hex` makes a `String`. The standard library does the same with `str` and bytes: `str` has both `as_bytes` and `from_utf8`. The alternative, a `to_rgb` method on `str`, would need a trait for `tint` to add a method to a standard type, and every crate with a conversion would want its own.

C-CTOR names the ways to make a value. A constructor is a static inherent method, with no `self`, so callers write `Palette::new("warm")` with the type's name in front. Its names follow a convention:

- `new` is the primary constructor: `Palette::new(name)`, `Box::new(value)`, and the gradient builder's `Gradient::new(from, to)` below. It can take arguments.
- Secondary constructors add `with_` and what they take, like `Vec::with_capacity`. A type with many of them should have a builder instead.
- Conversion constructors start with `from_`: `Rgb::from_hex`, `Rgb::from_name`, `String::from_utf8`. They differ from a `From` impl in three ways, the guideline says: a `from_` function can be `unsafe`, can take extra arguments like `u64::from_str_radix`'s radix, and can say what its input means where the type alone doesn't, as `from_utf8` says the bytes are UTF-8.
- Some domains have their own words, like `File::open` and `TcpStream::connect`.

"Note that it is common and expected for types to implement both Default and a new constructor. For types that have both, they should have the same behavior." `Palette` has both, but its `new` takes a name, so `Default`, an empty palette with an empty name, isn't the same constructor with a different spelling. The rule is for a `new()` with no arguments, which should give what `Default` gives.

C-SMART-PTR is a rule for smart pointers, types like `Box` and `Rc` that implement `Deref`: they shouldn't add methods that take `self`. That's why `Box::into_raw` is called as `Box::into_raw(b)`, and `Rc::strong_count` as `Rc::strong_count(&rc)` ([[smart-pointers]]). With `Deref`, `b.chars()` on a `Box<str>` calls a `str` method, so if `b.into_raw()` were a method too, a reader couldn't tell whose method it was. `tint` has no smart pointers, but a crate that defines one should give it associated functions, not methods.

## Answers with their working

C-INTERMEDIATE is about what a function returns: "Many functions that answer a question also compute interesting related data. If this data is potentially of interest to the client, consider exposing it in the API." The guidelines' examples come from the standard library, and `examples/search.rs` runs two of them:

```console runnable
$ cat examples/search.rs
use std::collections::HashMap;

fn main() {
    let levels = [16u8, 64, 128, 200];
    println!("{:?}", levels.binary_search(&128));
    println!("{:?}", levels.binary_search(&100));
    let mut sizes = HashMap::new();
    println!("{:?}", sizes.insert("warm", 3));
    println!("{:?}", sizes.insert("warm", 5));
}
$ cargo run -q --example search
Ok(2)
Err(2)
None
Some(3)
```

`binary_search` doesn't return a `bool`. Finding 128 returns `Ok(2)`, where it is. Not finding 100 returns `Err(2)`: the index where 100 would go to keep the array sorted, which the search had to work out anyway. A caller inserting into a sorted `Vec` uses that index directly, instead of searching a second time. `HashMap::insert` returns the value it replaced: `None` the first time, `Some(3)` the second, so a caller who needs the old value doesn't look it up before inserting.

C-NO-OUT is about how a function returns more than one thing. The guideline prefers `fn foo() -> (Bar, Bar)` to `fn foo(output: &mut Bar) -> Bar` "for returning multiple Bar values." In languages without tuples, a second result goes through a pointer argument. In Rust, "Compound return types like tuples and structs are efficiently compiled and do not require heap allocation." The exception is a function meant to fill something the caller already owns, to reuse it: `Read::read(&mut self, buf: &mut [u8])` writes into the caller's buffer, so a loop can read a whole file through one buffer.

The practice puts both to work: a `nearest` that returns the index and distance it found along with the color, and a `split_at_luma` that returns two palettes in a tuple.

## Deref is for smart pointers

`Palette` wraps a `Vec<Rgb>`, and slices have dozens of useful methods: `first`, `len`, `contains`, `windows`, `sort`. One impl would give a palette all of them: `impl Deref for Palette { type Target = [Rgb]; ... }`, and then `palette.first()` would work through auto-deref, as `String`'s methods reach `str`'s ([[smart-pointers]]).

C-DEREF says no: "The Deref traits are used implicitly by the compiler in many circumstances, and interact with method resolution. The relevant rules are designed specifically to accommodate smart pointers, and so the traits should be used only for that purpose." The guidelines' examples are `Box<T>`, `String` as a smart pointer to `str`, `Rc<T>`, `Arc<T>` and `Cow<'a, T>`: types whose whole job is to hold or point to a value of another type.

A palette isn't that: it's a named list of colors. Implementing `Deref` would make it look like a slice with extras, the "Deref polymorphism" anti-pattern in this lesson's resources, and it causes real problems:

- Method resolution looks at `Palette`'s own methods first, then the slice's. `Palette::iter` returns `tint::palette::Iter`, but a slice's `iter` returns `std::slice::Iter`, and the reader has to know which one wins. A method `tint` adds later can silently replace a slice method that callers were using.
- Every slice method becomes part of `tint`'s API, which can't change without breaking callers, including ones `tint` never meant to offer, like `sort` through `DerefMut`, which would reorder a palette the crate might want to keep in insertion order.
- Generic code doesn't see it: a function bound by `T: AsRef<[Rgb]>` doesn't accept a palette just because it derefs to a slice.

The explicit way is `AsRef<[Rgb]>` and `AsMut<[Rgb]>`, which lend the colors as a slice when a caller asks, and a few methods of the palette's own, like `len`. The practice adds them.

C-OBJECT is about traits rather than types, and `tint` doesn't define one. When a crate does, it decides early whether the trait will be used as `dyn Trait`. "If a trait is meant to be used as an object, its methods should take and return trait objects rather than use generics." A generic method makes a trait not dyn-compatible, as [[trait-objects-and-advanced-traits]] showed, unless the method has `where Self: Sized`, which leaves it out of the trait object. `Iterator` does that for its generic adapters, so `dyn Iterator` works, and `io::Read`, often used as `dyn Read`, marks its generic methods, like `chain`, the same way.

## A builder for gradients

A gradient is a palette that steps evenly from one color to another. Making one takes two colors, how many steps, and a name, and the last two have sensible defaults. A constructor with four arguments would make every caller pass all four; one constructor per combination would make four constructors. C-BUILDER's answer is a builder: a type that collects the settings a step at a time and then makes the value, the way `std::process::Command` collects a program's arguments before `spawn`.

The guideline's rules: the builder's constructor takes only what's required, here the two colors; each setting is a method that returns the builder, so calls chain; and one or more terminal methods build the result. `src/gradient.rs` is a new module:

```console runnable
$ cat src/gradient.rs
//! Gradients: palettes that step evenly from one color to another.

use crate::{Palette, Rgb};

/// A gradient from one color to another, set up a step at a time and then made into a [`Palette`]
/// with [`Gradient::palette`].
#[derive(Clone, Debug)]
pub struct Gradient {
    from: Rgb,
    to: Rgb,
    steps: usize,
    name: String,
}

impl Gradient {
    /// A gradient from `from` to `to`, of 5 colors, called `gradient`.
    pub fn new(from: Rgb, to: Rgb) -> Gradient {
        Gradient {
            from,
            to,
            steps: 5,
            name: "gradient".to_string(),
        }
    }

    /// Sets how many colors the palette has, both ends included.
    pub fn steps(&mut self, steps: usize) -> &mut Gradient {
        self.steps = steps;
        self
    }

    /// Sets the palette's name.
    pub fn name(&mut self, name: impl Into<String>) -> &mut Gradient {
        self.name = name.into();
        self
    }

    /// The palette: `steps` colors from `from` to `to`, evenly spaced, each level rounded down.
    pub fn palette(&self) -> Palette {
        let last = self.steps.saturating_sub(1).max(1) as i32;
        let level =
            |a: u8, b: u8, i: i32| (i32::from(a) + (i32::from(b) - i32::from(a)) * i / last) as u8;
        let mut palette = Palette::new(self.name.clone());
        for i in 0..self.steps as i32 {
            palette.push(Rgb {
                r: level(self.from.r, self.to.r, i),
                g: level(self.from.g, self.to.g, i),
                b: level(self.from.b, self.to.b, i),
            });
        }
        palette
    }
}
```

`Gradient` is its own name for the builder, as the guidelines suggest when there's a better one than `PaletteBuilder`: `Command` is the builder for a child process. The setters take and return `&mut self`, and the terminal method, `palette`, takes `&self`, because making a palette doesn't need to take anything out of the builder. That's the guidelines' preferred kind, the non-consuming builder. The level of step `i` is `from + (to - from) * i / last`, in `i32` so the difference can be negative, and `last` is at least 1 so a one-step gradient doesn't divide by zero.

`src/lib.rs` declares the module and re-exports the type, as it does `Palette`. `examples/gradient.rs` uses it both ways the guideline shows: a one-liner, and a configuration that depends on a condition:

```console runnable
$ grep -n -E '^pub (mod|use)' src/lib.rs
3:pub mod gradient;
4:pub mod palette;
6:pub use gradient::Gradient;
7:pub use palette::Palette;
$ cat examples/gradient.rs
use tint::{BLACK, Gradient, Palette, Rgb, WHITE};

fn show(p: &Palette) {
    let hex: Vec<String> = p.iter().map(|c| c.to_string()).collect();
    println!("{}: {}", p.name(), hex.join(" "));
}

fn main() {
    show(&Gradient::new(BLACK, WHITE).steps(3).palette());

    let mut fade = Gradient::new(Rgb::from([255, 136, 0]), WHITE);
    fade.name("fade");
    if std::env::args().any(|a| a == "--fine") {
        fade.steps(9);
    }
    show(&fade.palette());
}
$ cargo run -q --example gradient
gradient: #000000 #7f7f7f #ffffff
fade: #ff8800 #ffa53f #ffc37f #ffe1bf #ffffff
$ cargo run -q --example gradient -- --fine
gradient: #000000 #7f7f7f #ffffff
fade: #ff8800 #ff961f #ffa53f #ffb45f #ffc37f #ffd29f #ffe1bf #fff0df #ffffff
```

The one-liner chains `new`, `steps` and `palette` in one expression. The second gradient is built in a variable, `fade`, because whether it gets 9 steps depends on a command-line flag: the `if` calls `fade.steps(9)` on its own line, and the return value is ignored. With `--fine`, the fade has 9 colors. Both shapes work because every method borrows: "By using borrows throughout, Command can be used conveniently for both one-liner and more complex constructions".

Borrowing has one trap. A caller who wants to keep a configured gradient in a variable might write it as a chain:

```console runnable
$ cat examples/trap.rs
use tint::{BLACK, Gradient, WHITE};

fn main() {
    let grey = Gradient::new(BLACK, WHITE).steps(3);
    println!("{}", grey.palette().iter().count());
}
$ cargo run -q --example trap
error[E0716]: temporary value dropped while borrowed
 --> examples/trap.rs:4:16
  |
4 |     let grey = Gradient::new(BLACK, WHITE).steps(3);
  |                ^^^^^^^^^^^^^^^^^^^^^^^^^^^         - temporary value is freed at the end of this statement
  |                |
  |                creates a temporary value which is freed while still in use
5 |     println!("{}", grey.palette().iter().count());
  |                    ---- borrow later used here
  |
help: consider using a `let` binding to create a longer lived value
  |
4 ~     let mut binding = Gradient::new(BLACK, WHITE);
5 ~     let grey = binding.steps(3);
  |

For more information about this error, try `rustc --explain E0716`.
error: could not compile `tint` (example "trap") due to 1 previous error
```

E0716 is the temporary's lifetime from [[advanced-lifetimes]]: `Gradient::new(BLACK, WHITE)` is a temporary, dropped at the end of the `let` statement, and `steps(3)` returns a `&mut Gradient` that borrows it. `grey` would outlive the value it points to. The one-liner didn't hit this because it used the temporary within the same statement. rustc's `help` is the fix: put the builder in a variable first, then configure it:

```console runnable
$ cat examples/trap.rs
use tint::{BLACK, Gradient, WHITE};

fn main() {
    let mut grey = Gradient::new(BLACK, WHITE);
    grey.steps(3);
    println!("{}", grey.palette().iter().count());
}
$ cargo run -q --example trap
3
$ rm examples/trap.rs
```

The guideline's other kind, the consuming builder, is for when the terminal method must take ownership: "Sometimes builders must transfer ownership when constructing the final type T, meaning that the terminal methods must take self rather than &self." Its example is a task builder holding a `Box<dyn Write>` for the task's output, which has to move into the task. Then every setter should take and return `self` by value too, so one-liners still work, and configuration in steps reassigns the builder: `task = task.named("my_task_2");`. `std::thread::Builder` is one: `thread::Builder::new().name(n).spawn(f)` consumes it. `Gradient` needs nothing moved out, so it borrows.

## Checking again

Clippy, over everything, with serde on:

```console runnable
$ cargo clippy --all-targets --features serde
   Compiling proc-macro2 v1.0.107
   Compiling unicode-ident v1.0.27
   Compiling quote v1.0.47
   Compiling serde_core v1.0.229
   Compiling syn v3.0.9
   Compiling serde v1.0.229
    Checking zmij v1.0.23
    Checking itoa v1.0.18
    Checking memchr v2.8.3
    Checking serde_json v1.0.154
   Compiling serde_derive v1.0.229
    Checking tint v0.1.0 (/home/learner/lab/tint)
warning: the borrowed expression implements the required traits
  --> examples/average.rs:14:43
   |
14 |     println!("an array: {}", show(average(&[BLACK, WHITE])));
   |                                           ^^^^^^^^^^^^^^^ help: change this to: `[BLACK, WHITE]`
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#needless_borrows_for_generic_args
   = note: `#[warn(clippy::needless_borrows_for_generic_args)]` on by default

warning: `tint` (example "average") generated 1 warning (run `cargo clippy --fix --example "average" -p tint -- ` to apply 1 suggestion)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 2.07s
```

`needless_borrows_for_generic_args` is a result of the change to `average`. With a `&Vec<Rgb>` parameter, the `&` in `average(&[BLACK, WHITE])` was required. Now `average` takes any `IntoIterator`, and an array by value is one, so the borrow is unnecessary. Clippy flags only the array. Taking the `&` off the other calls would compile too, but it would move `colors` and `warm` into `average`, and `warm` is used again on the next lines. Drop the array's:

```console runnable
$ sed -i 's/average(&\[BLACK, WHITE\])/average([BLACK, WHITE])/' examples/average.rs
$ cargo clippy --all-targets --features serde
    Checking tint v0.1.0 (/home/learner/lab/tint)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.02s
$ cargo run -q --example average
a Vec: #ee8600
an array: #7f7f7f
a palette: #ee8600
bright ones: #ffaf00
$ cargo test -q 2>&1 | grep 'test result'
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

Same colors, no warnings, and the tests pass.

## Summary

- A function that keeps an argument takes it by value, or as `impl Into<...>`, so a caller who's done with its value moves it in without a copy. A function that only reads an argument borrows it (C-CALLER-CONTROL).
- A function that only iterates takes `impl IntoIterator`, with `Borrow<T>` on the item when both `T` and `&T` should be accepted. Generics cost code size and a longer signature, and are worth it for widely used functions (C-GENERIC).
- An operation with a clear receiver is a method. An operator is implemented only where it behaves like the operator, associativity included, which `mix` doesn't (C-METHOD, C-OVERLOAD).
- Conversions live on the more specific type, constructors are `new`, `with_...` and `from_...`, and smart pointers use associated functions, not methods (C-CONV-SPECIFIC, C-CTOR, C-SMART-PTR).
- Functions return what they worked out along the way, in the return value, not through `&mut` out-parameters, except to fill a buffer the caller owns (C-INTERMEDIATE, C-NO-OUT).
- `Deref` is only for smart pointers. A type that wraps a collection lends it with `AsRef` and `AsMut` (C-DEREF).
- A builder collects settings and builds with a terminal method. Non-consuming builders, `&mut self` in and out, work as one-liners and in steps, but a `let` of a chain on a temporary is E0716. Consuming builders take `self` throughout, for when the terminal method must take ownership (C-BUILDER).
## Check yourself

```quiz
id: into-string
question: "`Palette::new` takes `name: impl Into<String>` and stores `name.into()`. A caller passes a `String` it owns: `Palette::new(name)`. What happens to the text?"
options:
  - text: "It moves into the palette without a copy: `From<T> for T` returns the same `String`, buffer and all"
    correct: true
  - text: "It's copied, because `into` always makes a new `String`"
    why: "`into` for a `String` into a `String` uses the impl every type has, `From<T> for T`, which returns its argument. The lesson's `as_ptr` check printed `moved: same buffer: true`."
  - text: "It doesn't compile: `impl Into<String>` accepts `&str` only"
    why: "`impl Into<String>` accepts any type with a conversion into `String`: `&str`, `&String`, `String`, `Box<str>`, and more."
explain: "That's C-CALLER-CONTROL: a function that keeps an argument takes ownership, so a caller who's done with its value hands it over, and a caller who isn't passes `&name` and pays for the copy it asked for."
```

```quiz
id: borrow-item
question: "Why does `average` bound its items by `I::Item: Borrow<Rgb>` rather than taking `I: IntoIterator<Item = Rgb>`?"
options:
  - text: "So it accepts iterators of `&Rgb`, like `&Vec<Rgb>` and `&Palette`, as well as iterators of `Rgb`, like an array by value"
    correct: true
  - text: "Because a `for` loop needs its items to implement `Borrow`"
    why: "A `for` loop needs only `IntoIterator`. `Borrow` is there so `c.borrow()` gives a `&Rgb` whether the item is a color or a reference to one."
  - text: "To avoid generics, so `average` is compiled only once"
    why: "`average` is still generic over `I`, and gets a copy for each argument type. `Borrow` widens which item types it accepts, not how it's compiled."
explain: "The standard library implements `Borrow<T>` for `T` and for `&T`. With `Item = Rgb`, `average(&colors)` would fail, because iterating a `&Vec<Rgb>` yields `&Rgb`."
```

```quiz
id: slice-param
question: "Clippy suggested changing `average(colors: &Vec<Rgb>)` to `average(colors: &[Rgb])`. Which call would that still reject?"
options:
  - text: "`average(warm.iter().filter(|c| c.luma() > 100))`"
    correct: true
  - text: "`average(&colors)`, with `colors` a `Vec<Rgb>`"
    why: "A `&Vec<Rgb>` coerces to `&[Rgb]` at a call site, through `Vec`'s `Deref`. That's why clippy suggests the slice."
  - text: "`average(&[BLACK, WHITE])`"
    why: "A reference to an array coerces to a slice, so this one would compile."
explain: "A filtered iterator isn't a slice: a caller would have to `collect` it into a `Vec` first. `&warm` would be rejected too, because a palette doesn't deref to a slice. Taking `impl IntoIterator` accepts all of them, which is C-GENERIC."
```

```quiz
id: mix-operator
question: "Why is mixing two colors the method `a.mix(b)` and not `a + b`?"
options:
  - text: "Mixing isn't associative: `(a mix b) mix c` and `a mix (b mix c)` are different colors, and `+` suggests they'd be the same"
    correct: true
  - text: "`Add` can't be implemented for a type that's `Copy`"
    why: "It can: `i32` is `Copy` and implements `Add`, and so could `Rgb`. The guideline is about what the operator promises, not what compiles."
  - text: "Operators can only be implemented for the standard library's types"
    why: "Any crate can implement `std::ops::Add` for its own types."
explain: "C-OVERLOAD: \"implement Mul only for an operation that bears some resemblance to multiplication\", and the same for the other operators. `black + white + red` would mean `(black + white) + red`, giving red half the weight, with nothing at the call site to show it."
```

```quiz
id: binary-search-err
question: "`[16u8, 64, 128, 200].binary_search(&100)` returns `Err(2)`. What is the `2`?"
options:
  - text: "The index where 100 would go to keep the array sorted"
    correct: true
  - text: "How many comparisons the search made before giving up"
    why: "The search doesn't report its work. `Err` holds a position the search found on the way, which a caller can use."
  - text: "The index of the nearest value, 128"
    why: "128 is at index 2, but that's not what the `2` means: it's where 100 would be inserted, between 64 at index 1 and 128."
explain: "C-INTERMEDIATE: a function that worked something out returns it, if a caller might need it. Inserting into a sorted `Vec` with `binary_search` and then `insert(i, x)` searches once."
```

```quiz
id: out-parameter
question: "Which signature follows C-NO-OUT for a method that splits a palette into dark and light colors?"
options:
  - text: "`fn split_at_luma(&self, threshold: u8) -> (Palette, Palette)`"
    correct: true
  - text: "`fn split_at_luma(&self, threshold: u8, light: &mut Palette) -> Palette`"
    why: "That's an out-parameter: the caller makes an empty palette for the method to fill. A tuple returns both, and \"Compound return types like tuples and structs are efficiently compiled and do not require heap allocation.\""
  - text: "`fn split_at_luma(&mut self, threshold: u8)`, leaving the dark colors in `self` and dropping the rest"
    why: "That loses half the answer and changes the caller's palette. The question asks for both groups."
explain: "The guideline's exception is a function meant to fill something the caller owns so it can be reused, like `Read::read(&mut self, buf: &mut [u8])`. Two new palettes aren't that."
```

```quiz
id: no-deref
question: "Why shouldn't `Palette` implement `Deref<Target = [Rgb]>` to get the slice methods?"
options:
  - text: "`Deref` is for smart pointers: it would make every slice method part of `tint`'s API and mix them into `Palette`'s method resolution"
    correct: true
  - text: "`Deref` can't have an unsized target like `[Rgb]`"
    why: "It can: `String` derefs to `str` and `Vec<T>` to `[T]`, both unsized."
  - text: "A type that implements `Deref` can't be `Send`"
    why: "`Box<T>`, `String` and `Vec<T>` implement `Deref` and are `Send`. `Deref` has nothing to do with threads."
explain: "C-DEREF: \"The relevant rules are designed specifically to accommodate smart pointers, and so the traits should be used only for that purpose.\" `AsRef<[Rgb]>` lends the colors as a slice when a caller asks for it, which the practice adds."
```

```quiz
id: builder-trap
question: "`let grey = Gradient::new(BLACK, WHITE).steps(3);` fails with E0716 when `grey` is used on the next line. Why?"
options:
  - text: "`steps` returns a `&mut Gradient` borrowing the temporary that `new` made, and the temporary is dropped at the end of the `let`"
    correct: true
  - text: "`steps` takes `self` by value, so the builder is gone after the call"
    why: "`steps` takes `&mut self`. A consuming builder would have made this line work, since `grey` would own the builder."
  - text: "`Gradient` doesn't implement `Copy`"
    why: "Copying isn't involved: the problem is a reference that outlives what it points to."
explain: "The one-liner `Gradient::new(BLACK, WHITE).steps(3).palette()` works because it uses the temporary within one statement. To keep a configured builder, put it in a variable first: `let mut grey = Gradient::new(BLACK, WHITE); grey.steps(3);`."
```

```quiz
id: consuming-builder
question: "When should a builder's methods take and return `self` by value, instead of `&mut self`?"
options:
  - text: "When its terminal method has to move something out of the builder into what it builds, like a `Box<dyn Write>` for a task's output"
    correct: true
  - text: "Whenever callers want one-liners"
    why: "A non-consuming builder works as a one-liner too, as `Gradient::new(BLACK, WHITE).steps(3).palette()` does."
  - text: "When the builder has more than a few settings"
    why: "The number of settings doesn't decide it. Ownership does: whether making the value needs to take what the builder holds."
explain: "The guidelines prefer non-consuming builders. A consuming one, like `std::thread::Builder`, takes `self` throughout so one-liners still work, and configuring it in steps means reassigning: `task = task.named(...)`."
```
## Practice

```task
id: palette-slices
title: Lend the palette as a slice, without Deref
goal: |
  Functions that only read or change a run of colors should take a palette, a `Vec<Rgb>` or an array alike, and the flexible bound for that is `AsRef<[Rgb]>`, or `AsMut<[Rgb]>` to change them. In `~/lab/tint`'s `src/palette.rs`, give `Palette`:

  - `AsRef<[Rgb]>` and `AsMut<[Rgb]>`, lending its colors as a slice.
  - `len` and `is_empty` methods, how many colors it has and whether it has none.

  Don't implement `Deref<Target = [Rgb]>`: a palette is not a smart pointer (C-DEREF), and `palette.first()` should stay an error. Keep `cargo clippy --all-targets` silent.
hints:
  - "`impl AsRef<[Rgb]> for Palette` has one method, `fn as_ref(&self) -> &[Rgb]`, and `&self.colors` is a `&Vec<Rgb>` that coerces to `&[Rgb]` there. `AsMut` is the same with `&mut`."
  - "A function written as `fn f<C: AsRef<[Rgb]>>(colors: C)` takes `&palette` as well as `palette`, because the standard library implements `AsRef<U>` for `&T` whenever `T` implements it. `AsMut` does the same for `&mut T`."
  - "Clippy's `len_without_is_empty` lint fires on a public `len` without a public `is_empty`, which is why the two come together."
folder: /home/learner/lab/tint
setup: |
  @include shared/tint.sh
  tint 5
checks:
  - name: "A function bound by `AsRef<[Rgb]>` takes a palette and a `Vec`"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::{BLACK, Palette, Rgb, WHITE};

      fn brightest<C: AsRef<[Rgb]>>(colors: C) -> Option<Rgb> {
          colors.as_ref().iter().copied().max_by_key(|c| c.luma())
      }

      fn main() {
          let mut p = Palette::new("greys");
          p.push(BLACK);
          p.push(Rgb::from([128, 128, 128]));
          let v = vec![WHITE, BLACK];
          println!("{} {}", brightest(&p).unwrap(), brightest(&v).unwrap());
          println!("{}", brightest(p).unwrap());
      }
      RS
    expect: |
      #808080 #ffffff
      #808080
    timeout: 120
  - name: "A function bound by `AsMut<[Rgb]>` changes the palette's colors"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::{BLACK, Palette, Rgb, WHITE};

      fn darken<C: AsMut<[Rgb]>>(mut colors: C) {
          for c in colors.as_mut() {
              *c = c.mix(BLACK);
          }
      }

      fn main() {
          let mut p = Palette::new("warm");
          p.push(WHITE);
          p.push(Rgb::from([255, 136, 0]));
          darken(&mut p);
          let hex: Vec<String> = p.iter().map(|c| c.to_string()).collect();
          println!("{}", hex.join(" "));
      }
      RS
    expect: "#7f7f7f #7f4400"
    timeout: 120
  - name: "`len` and `is_empty`"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::{Palette, WHITE};

      fn main() {
          let mut p = Palette::new("warm");
          print!("{} {} ", p.len(), p.is_empty());
          p.push(WHITE);
          println!("{} {}", p.len(), p.is_empty());
      }
      RS
    expect: "0 true 1 false"
    timeout: 120
  - name: "`Palette` doesn't deref to a slice"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::{Palette, WHITE};

      fn main() {
          let mut p = Palette::new("warm");
          p.push(WHITE);
          println!("Palette derefs to a slice: {:?}", p.first());
      }
      RS
    match: "error\\[E0599\\]: no method named `first` found for struct `Palette`.*"
    timeout: 120
  - name: "`cargo clippy --all-targets` has no warnings"
    run: |
      @include shared/tint-check.sh
      tint_copy || exit 0
      log=$(cargo clippy --offline --all-targets --target-dir $T -- -D warnings 2>&1) && echo "clippy: clean" || printf '%s\n' "$log" | grep -E '^(error|warning)' | sort -u | head -n 5
    expect: "clippy: clean"
    timeout: 180
solution: |
  cd /home/learner/lab/tint
  cat >> src/palette.rs <<'RS'

  impl Palette {
      /// How many colors the palette has.
      pub fn len(&self) -> usize {
          self.colors.len()
      }

      /// Whether the palette has no colors.
      pub fn is_empty(&self) -> bool {
          self.colors.is_empty()
      }
  }

  impl AsRef<[Rgb]> for Palette {
      /// The palette's colors, as a slice.
      fn as_ref(&self) -> &[Rgb] {
          &self.colors
      }
  }

  impl AsMut<[Rgb]> for Palette {
      /// The palette's colors, as a slice that can be changed.
      fn as_mut(&mut self) -> &mut [Rgb] {
          &mut self.colors
      }
  }
  RS
  cargo clippy --all-targets
  cargo test -q
```

```task
id: palette-nearest
title: Search and split without throwing work away
goal: |
  Two more questions about a palette, each with an answer that's more than one value. In `~/lab/tint`'s `src/palette.rs`:

  - Add a public struct `Nearest`, with public fields `index: usize`, `color: Rgb` and `distance: u32`, and `Palette::nearest(&self, target: Rgb) -> Option<Nearest>`: the palette's color closest to `target`, where it is, and how far away. The distance is squared: the sum of the squares of the differences of the three levels. When two colors are as close, the first wins. An empty palette has none. Like `binary_search`, the method returns what it found along the way instead of making the caller look again (C-INTERMEDIATE).
  - Add `Palette::split_at_luma(&self, threshold: u8) -> (Palette, Palette)`: the colors whose `luma` is below `threshold`, then the rest, each in order and each palette with this palette's name. Both results come back in the return value, not through a `&mut` argument (C-NO-OUT).

  Keep `cargo clippy --all-targets` silent.
hints:
  - "`self.iter().enumerate()` gives `(index, &color)` pairs. Map each to a `Nearest`, and `min_by_key(|n| n.distance)` keeps the first of equal minimums and returns `None` for an empty palette."
  - "Each level is a `u8`, so subtract as `i32`: `(i32::from(a) - i32::from(b)).pow(2)`. The largest distance, three levels each 255 apart, is 195,075, which fits a `u32`."
  - "`Iterator::partition` splits an iterator in two by a test: `self.iter().copied().partition(|c| c.luma() < threshold)` makes the two `Vec<Rgb>`s."
folder: /home/learner/lab/tint
setup: |
  @include shared/tint.sh
  tint 5
checks:
  - name: "`nearest` returns the index, color and squared distance"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::palette::Nearest;
      use tint::{Palette, Rgb};

      fn main() {
          let warm: Palette = ["#ff8800", "#cc3300", "#ffd700"].iter().map(|h| h.parse::<Rgb>().unwrap()).collect();
          let n: Nearest = warm.nearest(Rgb::from([255, 153, 0])).unwrap();
          println!("{} {} {}", n.index, n.color, n.distance);
      }
      RS
    expect: "0 #ff8800 289"
    timeout: 120
  - name: "The first of two equally near colors wins, and an empty palette has none"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::{BLACK, Palette, Rgb};

      fn main() {
          let p: Palette = [BLACK, Rgb::from([2, 2, 2])].into_iter().collect();
          let n = p.nearest(Rgb::from([1, 1, 1])).unwrap();
          let none = Palette::new("empty").nearest(BLACK).map(|n| n.index);
          println!("{} {} {none:?}", n.index, n.distance);
      }
      RS
    expect: "0 3 None"
    timeout: 120
  - name: "`split_at_luma` returns the dark colors and the rest, both named"
    run: |
      @include shared/tint-check.sh
      tint_client <<'RS'
      use tint::{Palette, Rgb};

      fn show(p: &Palette) -> String {
          let hex: Vec<String> = p.iter().map(|c| c.to_string()).collect();
          format!("{}: {}", p.name(), hex.join(" "))
      }

      fn main() {
          let mut warm = Palette::new("warm");
          warm.extend(["#ff8800", "#cc3300", "#ffd700"].iter().map(|h| h.parse::<Rgb>().unwrap()));
          let (dark, light) = warm.split_at_luma(128);
          println!("{} | {} | {}", show(&dark), show(&light), warm.iter().count());
      }
      RS
    expect: "warm: #cc3300 | warm: #ff8800 #ffd700 | 3"
    timeout: 120
  - name: "`cargo clippy --all-targets` has no warnings"
    run: |
      @include shared/tint-check.sh
      tint_copy || exit 0
      log=$(cargo clippy --offline --all-targets --target-dir $T -- -D warnings 2>&1) && echo "clippy: clean" || printf '%s\n' "$log" | grep -E '^(error|warning)' | sort -u | head -n 5
    expect: "clippy: clean"
    timeout: 180
solution: |
  cd /home/learner/lab/tint
  cat >> src/palette.rs <<'RS'

  /// The color in a palette nearest another, as [`Palette::nearest`] finds it.
  #[derive(Clone, Copy, Debug, PartialEq, Eq)]
  pub struct Nearest {
      /// Where the color is in the palette.
      pub index: usize,
      /// The color.
      pub color: Rgb,
      /// How far it is from the target, squared: the sum of the squares of the three levels'
      /// differences.
      pub distance: u32,
  }

  impl Palette {
      /// The color nearest `target`, with where it is and how far, or `None` if the palette is
      /// empty. Of two colors as near, the first.
      pub fn nearest(&self, target: Rgb) -> Option<Nearest> {
          let square = |a: u8, b: u8| (i32::from(a) - i32::from(b)).pow(2) as u32;
          self.iter()
              .enumerate()
              .map(|(index, &color)| Nearest {
                  index,
                  color,
                  distance: square(color.r, target.r)
                      + square(color.g, target.g)
                      + square(color.b, target.b),
              })
              .min_by_key(|n| n.distance)
      }

      /// The colors whose luma is below `threshold`, then the rest, each in order and each palette
      /// with this one's name.
      pub fn split_at_luma(&self, threshold: u8) -> (Palette, Palette) {
          let (dark, light): (Vec<Rgb>, Vec<Rgb>) =
              self.iter().copied().partition(|c| c.luma() < threshold);
          let named = |colors| Palette {
              name: self.name.clone(),
              colors,
          };
          (named(dark), named(light))
      }
  }
  RS
  cargo clippy --all-targets
  cargo test -q
```
