---
id: trait-bounds-and-impl-trait
title: "Trait bounds and impl Trait"
summary: "A bound says what a type parameter must be able to do. This lesson writes bounds both ways, `<T: Summary>` and `impl Summary`, and finds where they differ: two parameters of one type, and a turbofish. It combines bounds with `+`, moves them into a `where` clause, gives a generic struct methods that only some of its types get, returns `impl Trait`, a type the caller can't name or see into, and meets the bound every type parameter has without asking: `Sized`."
minutes: 45
objectives:
  - "Write a bound as `<T: Trait>` or as `impl Trait` in a parameter, and choose the first when two parameters must have one type or a caller needs the turbofish"
  - Combine bounds with `+`, and write them in a `where` clause, including a bound on a type that isn't a parameter
  - Give a generic type methods that exist only for the `T`s that meet a bound, and read E0599 when a `T` doesn't
  - Return `impl Trait`, and read E0609 and E0308 for what the caller can't do with it and for a function that returns two types
  - Read E0277 for the implicit `Sized` bound, and relax it with `?Sized`
sources:
  - title: The Rust Programming Language, Defining Shared Behavior with Traits
    url: https://doc.rust-lang.org/book/ch10-02-traits.html
  - title: The Rust Reference, Trait and lifetime bounds
    url: https://doc.rust-lang.org/reference/trait-bounds.html
  - title: The Rust Reference, Impl trait
    url: https://doc.rust-lang.org/reference/types/impl-trait.html
  - title: The Rust Reference, Generic parameters
    url: https://doc.rust-lang.org/reference/items/generics.html#where-clauses
  - title: The Rust Reference, Special types and traits
    url: https://doc.rust-lang.org/reference/special-types-and-traits.html#sized
resources:
  - title: Rust By Example, Bounds
    url: https://doc.rust-lang.org/rust-by-example/generics/bounds.html
    kind: guide
    note: "Bounds on functions and on impl blocks, with an empty trait used only as a bound."
  - title: Rust By Example, Where clauses
    url: https://doc.rust-lang.org/rust-by-example/generics/where.html
    kind: guide
    note: "A `where` clause that bounds `Option<T>`, a type that isn't a parameter itself."
  - title: Rust By Example, impl Trait
    url: https://doc.rust-lang.org/rust-by-example/trait/impl_trait.html
    kind: guide
    note: "`impl Trait` as a parameter and as a return type, with a function that returns an iterator built from several adapters."
  - title: Error code E0609
    url: https://doc.rust-lang.org/error_codes/E0609.html
    kind: reference
    note: "A field access on a type that has no field with that name."
---

## Two ways to write a bound

A package, `bounds`, has a smaller `Summary` than the last lesson's, two types that implement it, and a function that makes a value of each. The program's top part stays the same for most of this lesson:

```console runnable
$ cargo new bounds
    Creating binary (application) `bounds` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ head -n 39 src/main.rs
trait Summary {
    fn summarize(&self) -> String;
}

struct Article {
    headline: String,
    author: String,
}

impl Summary for Article {
    fn summarize(&self) -> String {
        format!("{}, by {}", self.headline, self.author)
    }
}

struct Post {
    username: String,
    content: String,
}

impl Summary for Post {
    fn summarize(&self) -> String {
        format!("{}: {}", self.username, self.content)
    }
}

fn article() -> Article {
    Article {
        headline: String::from("Penguins win the Stanley Cup Championship!"),
        author: String::from("Iceburgh"),
    }
}

fn post() -> Post {
    Post {
        username: String::from("horse_ebooks"),
        content: String::from("of course, as you probably already know, people"),
    }
}
$ sed -n '/^fn notify/,$p' src/main.rs
fn notify(item: &impl Summary) {
    println!("Breaking news! {}", item.summarize());
}

fn notify_generic<T: Summary>(item: &T) {
    println!("Breaking news! {}", item.summarize());
}

fn main() {
    notify(&article());
    notify(&post());
    notify_generic(&article());
    notify_generic(&post());
}
$ cargo run -q
Breaking news! Penguins win the Stanley Cup Championship!, by Iceburgh
Breaking news! horse_ebooks: of course, as you probably already know, people
Breaking news! Penguins win the Stanley Cup Championship!, by Iceburgh
Breaking news! horse_ebooks: of course, as you probably already know, people
```

- `head -n 39` prints the first 39 lines: the trait, `Article` and `Post` with an impl each, and `article()` and `post()`, which return a value of each type, so each example can make one in a few characters.
- `sed -n '/^fn notify/,$p'` prints from the line that starts with `fn notify` to the end of the file.
- `notify(item: &impl Summary)` takes a reference to any type that implements `Summary`. The Book: "Instead of a concrete type for the item parameter, we specify the impl keyword and the trait name. This parameter accepts any type that implements the specified trait."
- `notify_generic<T: Summary>(item: &T)` is the form from the last two lessons, a type parameter with a bound, and it prints the same lines.

The two forms are one feature. The Book: "The impl Trait syntax works for straightforward cases but is actually syntax sugar for a longer form known as a trait bound." The Reference calls `impl Summary` in a parameter an anonymous type parameter: "impl Trait in argument position is syntactic sugar for a generic type parameter like <T: Trait>, except that the type is anonymous and doesn’t appear in the GenericParams list." The compiler makes a copy of `notify` for each type it's called with, as it does for `notify_generic`.

## Where the two differ

Each `impl Summary` is a parameter of its own. With two of them, the two arguments can be of two types; with one `T`, they must be of one:

```console runnable
$ sed -n '/^fn both/,$p' src/main.rs
fn both(first: &impl Summary, second: &impl Summary) {
    println!("{} | {}", first.summarize(), second.summarize());
}

fn both_same<T: Summary>(first: &T, second: &T) {
    println!("{} | {}", first.summarize(), second.summarize());
}

fn main() {
    both(&article(), &post());
    both_same(&article(), &post());
}
$ cargo build -q
error[E0308]: mismatched types
  --> src/main.rs:51:27
   |
51 |     both_same(&article(), &post());
   |     ---------             ^^^^^^^ expected `&Article`, found `&Post`
   |     |
   |     arguments to this function are incorrect
   |
   = note: expected reference `&Article`
              found reference `&Post`
note: function defined here
  --> src/main.rs:45:4
   |
45 | fn both_same<T: Summary>(first: &T, second: &T) {
   |    ^^^^^^^^^                        ----------

For more information about this error, try `rustc --explain E0308`.
error: could not compile `bounds` (bin "bounds") due to 1 previous error
```

- `both` takes two `&impl Summary`, which are two anonymous parameters, and `both(&article(), &post())` passes an `Article` and a `Post`. It compiles.
- `both_same<T: Summary>(first: &T, second: &T)` uses one `T` for both. The first argument makes `T` `Article`, so the second must be a `&Article` too.
- [E0308](https://doc.rust-lang.org/error_codes/E0308.html): "expected `&Article`, found `&Post`". The note points at the function, and its label underlines `second: &T`, the parameter that didn't match.

The Book: "If we want to force both parameters to have the same type, however, we must use a trait bound."

A named `T` can also be given at the call, with the turbofish. An anonymous one can't:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    notify_generic::<Post>(&post());
    notify::<Post>(&post());
}
$ cargo build -q
error[E0107]: function takes 0 generic arguments but 1 generic argument was supplied
  --> src/main.rs:51:5
   |
51 |     notify::<Post>(&post());
   |     ^^^^^^-------- help: remove the unnecessary generics
   |     |
   |     expected 0 generic arguments
   |
note: function defined here, with 0 generic parameters
  --> src/main.rs:41:4
   |
41 | fn notify(item: &impl Summary) {
   |    ^^^^^^
   = note: `impl Trait` cannot be explicitly specified as a generic argument

For more information about this error, try `rustc --explain E0107`.
error: could not compile `bounds` (bin "bounds") due to 1 previous error
```

- `notify_generic::<Post>(&post())` is fine: `T` is named, and `::<Post>` gives it.
- [E0107](https://doc.rust-lang.org/error_codes/E0107.html): "function takes 0 generic arguments but 1 generic argument was supplied". `notify` has no generic parameters you can name, and the note says why: "`impl Trait` cannot be explicitly specified as a generic argument".

The Reference adds a warning for anyone who publishes a library: "Changing a parameter from either one to the other can constitute a breaking change for the callers of a function, since this changes the number of generic arguments." A caller who wrote `notify_generic::<Post>` would see this error after a change to `impl Summary`.

## More than one bound

A parameter can need several traits. `+` joins them, in both forms. `headline` prints an item with `{}`, which needs `Display`, and summarizes it:

```console runnable
$ sed -n '/^fn headline/,$p' src/main.rs
fn headline(item: &(impl Summary + Display)) {
    println!("{item}");
    println!("  {}", item.summarize());
}

fn main() {
    headline(&post());
    println!("{}", article().summarize());
}
$ cargo build -q
error[E0277]: `Post` doesn't implement `std::fmt::Display`
  --> src/main.rs:49:14
   |
49 |     headline(&post());
   |     -------- ^^^^^^^ unsatisfied trait bound
   |     |
   |     required by a bound introduced by this call
   |
help: the trait `std::fmt::Display` is not implemented for `Post`
  --> src/main.rs:18:1
   |
18 | struct Post {
   | ^^^^^^^^^^^
note: required by a bound in `headline`
  --> src/main.rs:43:36
   |
43 | fn headline(item: &(impl Summary + Display)) {
   |                                    ^^^^^^^ required by this bound in `headline`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `bounds` (bin "bounds") due to 1 previous error
```

- `&(impl Summary + Display)` needs the parentheses. Without them, the compiler can't tell whether `+ Display` belongs to `impl Summary` or to the whole reference type, and stops with "ambiguous `+` in a type". The other form is `<T: Summary + Display>`.
- `use std::fmt::Display;` is back at the top of the file, so the line numbers moved by two.
- [E0277](https://doc.rust-lang.org/error_codes/E0277.html): "`Post` doesn't implement `std::fmt::Display`". `Post` meets one bound of the two. The help points at `struct Post`, the type without the impl, and the note at the bound that failed, `Display`, in `headline`'s signature.
- The last line of `main` summarizes an article, so `article()` is still used. `headline` can't take an `Article`, which has no `Display` either.

`Display` can't be derived. It's written by hand, as in Module 4:

```console runnable
$ sed -n '/^impl Display for Post/,/^}/p' src/main.rs
impl Display for Post {
    fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        write!(f, "@{} posted", self.username)
    }
}
$ cargo run -q
@horse_ebooks posted
  horse_ebooks: of course, as you probably already know, people
Penguins win the Stanley Cup Championship!, by Iceburgh
```

- `impl Display for Post` writes `@`, the username and `posted`. `std::fmt::Formatter` and `std::fmt::Result` are written out in full, since only `Display` is imported.
- `headline(&post())` prints the post with `{item}`, `Display`'s `@horse_ebooks posted`, then its summary, indented by two spaces.

## Where clauses

Bounds between the function's name and its parameters make a long signature. The Book: "Rust has alternate syntax for specifying trait bounds inside a where clause after the function signature." Here, in a new `src/main.rs`:

```console runnable
$ cat src/main.rs
use std::fmt::Display;

fn show_all<I>(items: I)
where
    I: IntoIterator,
    I::Item: Display,
{
    for item in items {
        println!("- {item}");
    }
}

fn main() {
    show_all(vec![3, 1, 4]);
    show_all(["pear", "plum"]);
}
$ cargo run -q
- 3
- 1
- 4
- pear
- plum
```

- `where` comes after the parameters (and after the return type, if there is one), before the body. Each bound is a line of its own, and the signature's first line is only the name and the parameters. The Book: "This function’s signature is less cluttered: The function name, parameter list, and return type are close together, similar to a function without lots of trait bounds."
- `I: IntoIterator` says that `items` can be looped over. `IntoIterator` is the trait that `for` uses: `for item in items` works for any type that implements it, and both `Vec<i32>` and the array `["pear", "plum"]` do.
- `I::Item` is the type of each item the loop gives: `i32` for the `Vec`, `&str` for the array. `Item` is a type that each impl of `IntoIterator` names, and `I::Item` is the one for `I`.
- `I::Item: Display` bounds that type, which isn't a parameter of `show_all`. The Reference: "Where clauses provide another way to specify bounds on type and lifetime parameters as well as a way to specify bounds on types that aren’t type parameters."
- `show_all` prints each item after a `-`, the numbers first, then the fruit.

## Methods for some T

A bound can go on an `impl` block of a generic type, and then the block's methods exist only for the types that meet it. The Book's `Pair<T>`:

```console runnable
$ cat src/main.rs
use std::fmt::Display;

struct Pair<T> {
    x: T,
    y: T,
}

impl<T> Pair<T> {
    fn new(x: T, y: T) -> Self {
        Self { x, y }
    }
}

impl<T: Display + PartialOrd> Pair<T> {
    fn cmp_display(&self) {
        if self.x >= self.y {
            println!("The largest member is x = {}", self.x);
        } else {
            println!("The largest member is y = {}", self.y);
        }
    }
}

fn main() {
    let numbers = Pair::new(3, 7);
    numbers.cmp_display();

    let lists = Pair::new(vec![1, 2], vec![3]);
    println!("{} and {} items", lists.x.len(), lists.y.len());
    lists.cmp_display();
}
$ cargo build -q
error[E0599]: the method `cmp_display` exists for struct `Pair<Vec<{integer}>>`, but its trait bounds were not satisfied
   --> src/main.rs:30:11
    |
  3 | struct Pair<T> {
    | -------------- method `cmp_display` not found for this struct
...
 30 |     lists.cmp_display();
    |           ^^^^^^^^^^^ method cannot be called on `Pair<Vec<{integer}>>` due to unsatisfied trait bounds
    |
   ::: /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/vec/mod.rs:436:1
    |
436 | pub struct Vec<T, #[unstable(feature = "allocator_api", issue = "32838")] A: Allocator = Global> {
    | ------------------------------------------------------------------------------------------------ doesn't satisfy `Vec<{integer}>: std::fmt::Display`
    |
note: trait bound `Vec<{integer}>: std::fmt::Display` was not satisfied
   --> src/main.rs:14:9
    |
 14 | impl<T: Display + PartialOrd> Pair<T> {
    |         ^^^^^^^               -------
    |         |
    |         unsatisfied trait bound introduced here

For more information about this error, try `rustc --explain E0599`.
error: could not compile `bounds` (bin "bounds") due to 1 previous error
$ sed -i '/lists.cmp_display/d' src/main.rs
$ cargo run -q
The largest member is y = 7
2 and 1 items
```

- The first block, `impl<T> Pair<T>`, has no bound: every `Pair` has `new`. `Self` is the type the block is for, `Pair<T>`, so `new` returns a `Pair<T>`.
- The second, `impl<T: Display + PartialOrd> Pair<T>`, has `cmp_display`, which compares `x` and `y` with `>=` and prints the larger with `{}`. It uses both traits, and only a `Pair` whose `T` has both gets the method.
- `Pair::new(3, 7)` is a `Pair` of integers, which have both, and `Pair::new(vec![1, 2], vec![3])` a `Pair` of `Vec`s, which can be compared but have no `Display`.
- [E0599](https://doc.rust-lang.org/error_codes/E0599.html): "the method `cmp_display` exists for struct `Pair<Vec<{integer}>>`, but its trait bounds were not satisfied". The method was found, unlike a misspelled one.
- The second snippet comes from the standard library's own source, in the toolchain's folder under `~/.rustup`: `Vec`'s definition, labelled "doesn't satisfy `Vec<{integer}>: std::fmt::Display`". `Vec` has a second, unstable type parameter, its allocator, with a default, `Global`, which is why the line is long.
- The note points at the bound that failed, `Display`, in the second `impl`.
- `sed -i '/lists.cmp_display/d'` deletes the line that called it. The program then runs: 7 is the larger member of the numbers, and the `Vec`s still have `new` and their own `len`, 2 and 1 items.

The Book: "we can implement methods conditionally for types that implement the specified traits."

## Returning impl Trait

`impl Trait` also goes in the return type. The function returns one concrete type, and the caller is told only that it implements the trait. The Reference: "the function chooses the return type, but only promises that it will implement Trait." The caller can use what the trait provides and nothing else:

```console runnable
$ sed -n '/^fn returns_summarizable/,$p' src/main.rs
fn returns_summarizable() -> impl Summary {
    post()
}

fn main() {
    let item = returns_summarizable();
    println!("{}", item.summarize());
    println!("{}", item.username);
}
$ cargo build -q
error[E0609]: no field `username` on type `impl Summary`
  --> src/main.rs:48:25
   |
48 |     println!("{}", item.username);
   |                         ^^^^^^^^ unknown field

For more information about this error, try `rustc --explain E0609`.
error: could not compile `bounds` (bin "bounds") due to 1 previous error
$ sed -i '/item.username/d' src/main.rs
$ cargo run -q
warning: struct `Article` is never constructed
 --> src/main.rs:5:8
  |
5 | struct Article {
  |        ^^^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

warning: function `article` is never used
  --> src/main.rs:27:4
   |
27 | fn article() -> Article {
   |    ^^^^^^^

horse_ebooks: of course, as you probably already know, people
```

- `returns_summarizable` returns a `Post`, and its signature says only `impl Summary`.
- [E0609](https://doc.rust-lang.org/error_codes/E0609.html): "no field `username` on type `impl Summary`". The value is a `Post`, with a `username`, but the caller can't see that. All it can do with an `impl Summary` is call `Summary`'s methods.
- After `sed -i` deletes the line, `item.summarize()` works, and prints the post's summary.
- The two warnings are for `Article` and `article()`, which this program never uses: the function returns a `Post`. Warnings don't stop a build.

A function returning `impl Trait` must return one type, whichever path it takes:

```console runnable
$ sed -n '/^fn returns_summarizable/,$p' src/main.rs
fn returns_summarizable(switch: bool) -> impl Summary {
    if switch { article() } else { post() }
}

fn main() {
    println!("{}", returns_summarizable(true).summarize());
}
$ cargo build -q
error[E0308]: `if` and `else` have incompatible types
  --> src/main.rs:42:36
   |
42 |     if switch { article() } else { post() }
   |                 ---------          ^^^^^^ expected `Article`, found `Post`
   |                 |
   |                 expected because of this
   |
help: you could change the return type to be a boxed trait object
   |
41 - fn returns_summarizable(switch: bool) -> impl Summary {
41 + fn returns_summarizable(switch: bool) -> Box<dyn Summary> {
   |
help: if you change the return type to expect trait objects, box the returned expressions
   |
42 |     if switch { Box::new(article()) } else { Box::new(post()) }
   |                 +++++++++         +          +++++++++      +

For more information about this error, try `rustc --explain E0308`.
error: could not compile `bounds` (bin "bounds") due to 1 previous error
```

- [E0308](https://doc.rust-lang.org/error_codes/E0308.html): "`if` and `else` have incompatible types". The `if` returns an `Article`, so the `else` must too, and it returns a `Post`.
- The Book: "you can only use impl Trait if you’re returning a single type." `impl Summary` stands for one type, chosen when the function is compiled, not a different type on each call.
- The help suggests `Box<dyn Summary>`, a trait object, as `Box<dyn Error>` was in Module 8: a value of any type that implements `Summary`, on the heap, chosen when the program runs. Each branch then boxes its value with `Box::new`.

## Where impl Trait shines

The Book: "Closures and iterators create types that only the compiler knows or types that are very long to specify." A function that returns an iterator is the usual case. In a new `src/main.rs`:

```console runnable
$ cat src/main.rs
fn evens(limit: u32) -> impl Iterator<Item = u32> {
    (0..limit).step_by(2)
}

fn main() {
    let numbers: Vec<u32> = evens(10).collect();
    println!("{numbers:?}");
    let total: u32 = evens(100).sum();
    println!("{total}");
}
$ cargo run -q
[0, 2, 4, 6, 8]
2450
```

- `0..limit` is a range of the numbers from 0 up to `limit`, not included, and `.step_by(2)` takes every second one: 0, 2, 4 and so on.
- `impl Iterator<Item = u32>` says the function returns some iterator whose items are `u32`s. `Item = u32` names the type of the items, the way `I::Item` did for `IntoIterator`.
- `.collect()` gathers the items into the type the annotation asks for, a `Vec<u32>`: `[0, 2, 4, 6, 8]`. `.sum()` adds them up: the even numbers below 100 add up to 2450.

The compiler knows the real type, and won't tell the caller. Asking for the wrong type shows what it calls it:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let numbers: Vec<u32> = evens(10).collect();
    println!("{numbers:?}");
    let nothing: () = evens(100);
}
$ cargo build -q
error[E0308]: mismatched types
 --> src/main.rs:8:23
  |
1 | fn evens(limit: u32) -> impl Iterator<Item = u32> {
  |                         ------------------------- the found opaque type
...
8 |     let nothing: () = evens(100);
  |                  --   ^^^^^^^^^^ expected `()`, found opaque type
  |                  |
  |                  expected due to this
  |
  = note: expected unit type `()`
           found opaque type `impl Iterator<Item = u32>`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `bounds` (bin "bounds") due to 1 previous error
```

- [E0308](https://doc.rust-lang.org/error_codes/E0308.html): "expected `()`, found opaque type". An opaque type is a type known to the compiler and hidden from the code that uses it, which can only use the trait it implements.
- The note gives it in full, `impl Iterator<Item = u32>`, and the label on the signature calls it "the found opaque type".

The type can be named. It's a range inside a `StepBy`:

```console runnable
$ cat src/main.rs
use std::iter::StepBy;
use std::ops::Range;

fn evens(limit: u32) -> StepBy<Range<u32>> {
    (0..limit).step_by(2)
}

fn main() {
    let numbers: Vec<u32> = evens(10).collect();
    println!("{numbers:?}");
}
$ cargo run -q
[0, 2, 4, 6, 8]
```

- `step_by` returns a `StepBy<Range<u32>>`: the iterator adapter `StepBy`, from `std::iter`, wrapped around a `Range<u32>`, from `std::ops`. The function works as before.
- Every adapter wraps the one before it, so a longer chain of them has a longer type, and changing the chain changes the type in the signature. With `impl Iterator<Item = u32>`, neither the caller nor the signature changes.

## The bound you didn't write: Sized

Every type parameter has one bound of its own. The Reference: "Type parameters (except Self in traits) are Sized by default". `Sized` is the trait for types whose size the compiler knows: "The Sized trait indicates that the size of this type is known at compile-time". A `&str` is a reference to a `str`, which is text of any length, so `str` has no size known at compile time:

```console runnable
$ cat src/main.rs
use std::fmt::Display;

fn shout<T: Display>(text: &T) {
    println!("{}!", text.to_string().to_uppercase());
}

fn main() {
    shout(&String::from("hello"));
    shout("hello");
}
$ cargo build -q
error[E0277]: the size for values of type `str` cannot be known at compilation time
 --> src/main.rs:9:11
  |
9 |     shout("hello");
  |     ----- ^^^^^^^ doesn't have a size known at compile-time
  |     |
  |     required by a bound introduced by this call
  |
  = help: the trait `Sized` is not implemented for `str`
note: required by an implicit `Sized` bound in `shout`
 --> src/main.rs:3:10
  |
3 | fn shout<T: Display>(text: &T) {
  |          ^ required by the implicit `Sized` requirement on this type parameter in `shout`
help: consider relaxing the implicit `Sized` restriction
  |
3 | fn shout<T: Display + ?Sized>(text: &T) {
  |                     ++++++++

For more information about this error, try `rustc --explain E0277`.
error: could not compile `bounds` (bin "bounds") due to 1 previous error
```

- `shout(&String::from("hello"))` makes `T` a `String`, whose size is known: a pointer, a length and a capacity.
- `shout("hello")` passes a `&str`. `&T` matches it with `T` as `str`, and the call fails.
- [E0277](https://doc.rust-lang.org/error_codes/E0277.html): "the size for values of type `str` cannot be known at compilation time". The note names the bound: "required by an implicit `Sized` bound in `shout`".
- The help relaxes it: `T: Display + ?Sized`. The Reference: "These implicit Sized bounds may be relaxed by using the special ?Sized bound."

```console runnable
$ sed -n 3p src/main.rs
fn shout<T: Display + ?Sized>(text: &T) {
$ cargo run -q
HELLO!
HELLO!
```

- `?Sized` means `T` may or may not be `Sized`. `shout` takes `T` only behind a reference, `&T`, and a reference to a `str` is an ordinary value, a pointer and a length, so the body works for both.
- `str` implements `Display`, and both calls print `HELLO!`.

## Check yourself

```quiz
id: impl-or-bound
question: "Which signature makes `first` and `second` the same type, as well as `Summary`?"
options:
  - text: "`fn pair<T: Summary>(first: &T, second: &T)`"
    correct: true
  - text: "`fn pair(first: &impl Summary, second: &impl Summary)`"
    why: "Each `impl Summary` is an anonymous type parameter of its own, so the two arguments can be an `Article` and a `Post`."
  - text: "`fn pair(first: &Summary, second: &Summary)`"
    why: "A trait name alone isn't a type in edition 2024: it's an error without `dyn`. `&dyn Summary` is a trait object, and it would let the two be different types too."
explain: "One named parameter, used twice, is one type. The E0308 for `both_same(&article(), &post())` said it: expected `&Article`, found `&Post`."
```

```quiz
id: turbofish-anonymous
question: "Why does `notify::<Post>(&post())` fail for `fn notify(item: &impl Summary)`?"
options:
  - text: "`impl Summary` is an anonymous type parameter, and a turbofish can't name it"
    correct: true
  - text: "`Post` doesn't implement `Summary`"
    why: "It does: `notify(&post())` compiles. The error is E0107, about the number of generic arguments."
  - text: "A turbofish only works on methods, not functions"
    why: "`notify_generic::<Post>(&post())` is a function with a turbofish, and it compiles."
explain: "E0107's note: \"`impl Trait` cannot be explicitly specified as a generic argument\". It's also why switching between the two forms can break callers."
```

```quiz
id: where-clause
question: "In `fn show_all<I>(items: I) where I: IntoIterator, I::Item: Display`, what does `I::Item: Display` require?"
options:
  - text: "That each item the loop gives can be printed with `{}`"
    correct: true
  - text: "That `I` itself implements `Display`"
    why: "`I` is the collection, such as a `Vec<i32>`, which has no `Display`. The bound is on its items, `I::Item`."
  - text: "Nothing yet: bounds in a `where` clause are checked when the function is called"
    why: "Bounds are checked at compile time wherever they're written. A call with items that can't be displayed fails with E0277."
explain: "A `where` clause can bound any type, here `I::Item`, the type of `I`'s items, which isn't a parameter of the function."
```

```quiz
id: conditional-method
question: "`impl<T: Display + PartialOrd> Pair<T> { fn cmp_display(&self) … }`. What happens when a `Pair<Vec<i32>>` calls `cmp_display`?"
options:
  - text: "E0599: the method exists, but `Vec<i32>` doesn't meet the bounds"
    correct: true
  - text: "It compiles, and prints the `Vec`s with `{:?}` instead"
    why: "The method's body uses `{}`, `Display`, and nothing picks another trait for it. The call doesn't compile."
  - text: "E0277 at `impl<T: Display + PartialOrd>`: a bound on an impl must hold for every `T`"
    why: "A bound on an impl block selects the types that get its methods. Other `Pair`s still exist and still have `new`."
explain: "The error said \"the method `cmp_display` exists for struct `Pair<Vec<{integer}>>`, but its trait bounds were not satisfied\", and the note pointed at `Display`."
```

```quiz
id: what-the-caller-sees
question: "`fn make() -> impl Summary` returns a `Post`. What can the caller do with the value?"
options:
  - text: "Call `Summary`'s methods, and nothing else"
    correct: true
  - text: "Read its fields: it's a `Post`"
    why: "It is a `Post`, but the caller isn't told so. Reading `username` was E0609, \"no field `username` on type `impl Summary`\"."
  - text: "Anything: the compiler replaces `impl Summary` with `Post` at the call"
    why: "The compiler knows the type, and keeps it hidden from the caller: it's an opaque type."
explain: "The function chooses the type and promises only the trait. It could return another type that implements `Summary` later, and no caller would break."
```

```quiz
id: return-two-types
question: "A function returns `impl Summary`, an `Article` from one branch and a `Post` from the other. Why does it fail?"
options:
  - text: "`impl Summary` stands for one type, fixed when the function is compiled"
    correct: true
  - text: "`Article` and `Post` would need to implement `Summary` in the same crate"
    why: "They do, and it doesn't help: the error is E0308, `if` and `else` with incompatible types."
  - text: "`impl Trait` can only be returned from a function with no `if`"
    why: "Any code can choose what to return, as long as every path returns the same type."
explain: "For a type chosen at run time, the help suggested a trait object, `Box<dyn Summary>`, boxing each branch's value."
```

```quiz
id: question-sized
question: "Why does `shout(\"hello\")` fail for `fn shout<T: Display>(text: &T)`, until the bound is `T: Display + ?Sized`?"
options:
  - text: "`T` is `str`, and every type parameter must be `Sized` unless its bounds say `?Sized`"
    correct: true
  - text: "`str` doesn't implement `Display`"
    why: "It does: with `?Sized`, the same call prints `HELLO!`."
  - text: "A string literal can't be passed by reference"
    why: "`\"hello\"` is a reference already, a `&str`. Matching it against `&T` makes `T` the `str` behind it."
explain: "`str` has no size known at compile time. `?Sized` lifts the implicit bound, which is fine here because `shout` only uses `T` behind a reference."
```

```command
id: explain-e0609
question: Print rustc's full explanation of E0609, the error for a field that the type doesn't have, such as `username` on an `impl Summary`.
accept: [rustc --explain E0609]
pattern: '^rustc --explain E0609$'
placeholder: rustc …
```

## Practice

```task
id: bounds-for-a-function
title: The bounds a function needs
goal: |
  `~/lab/crates/podium` has one function, `podium`, which takes a slice of scores and returns the three best, best first: `1st: 98, 2nd: 87, 3rd: 75`. It only takes `u32`s. Make it generic, so that it ranks anything that can be ranked:

  - `podium` takes a slice of any type `T` and works as before: numbers, words, `char`s and types of your own
  - `T` has exactly the bounds the body needs, no more, and they're written in a `where` clause
hints:
  - "Change `&[u32]` to `&[T]`, build, and read the errors: each names a trait the body uses."
  - "`sort` needs the values to be totally ordered: `Ord`. `to_vec` copies the slice into a `Vec`, which needs `Clone`. `{score}` in `format!` needs `Display`, from `std::fmt`."
  - "A `where` clause goes between the return type and the body: `-> String where T: Ord + Clone + Display {`. `cargo fmt` puts it on lines of its own."
folder: /home/learner/lab/crates/podium
setup: |
  @include shared/trait-bounds-and-impl-trait.sh
checks:
  - name: podium passes the tests
    run: |
      sy-test /home/learner/lab/crates/podium <<'RS'
      use podium::podium;

      #[derive(Clone, PartialEq, Eq, PartialOrd, Ord)]
      struct Time(u32);

      impl std::fmt::Display for Time {
          fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
              write!(f, "{}:{:02}", self.0 / 60, self.0 % 60)
          }
      }

      #[test]
      fn numbers() {
          assert_eq!(podium(&[75u32, 98, 87, 60]), "1st: 98, 2nd: 87, 3rd: 75");
          assert_eq!(podium(&[-3, 5]), "1st: 5, 2nd: -3");
          assert_eq!(podium::<u8>(&[]), "");
      }

      #[test]
      fn words_and_chars() {
          assert_eq!(podium(&["pear", "apple", "plum", "fig"]), "1st: plum, 2nd: pear, 3rd: fig");
          assert_eq!(podium(&[String::from("b"), String::from("a")]), "1st: b, 2nd: a");
          assert_eq!(podium(&['x', 'y', 'z', 'a']), "1st: z, 2nd: y, 3rd: x");
      }

      #[test]
      fn a_type_of_your_own() {
          assert_eq!(podium(&[Time(95), Time(130), Time(61)]), "1st: 2:10, 2nd: 1:35, 3rd: 1:01");
      }
      RS
    expect: ok
  - name: The bounds are in a where clause
    run: grep -c '^where' /home/learner/lab/crates/podium/src/lib.rs
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/podium
    expect: ok
solution: |
  cd /home/learner/lab/crates/podium
  cat > src/lib.rs <<'RS'
  use std::fmt::Display;

  /// The three best scores, best first, as `1st: 98, 2nd: 87, 3rd: 75`, or fewer for fewer scores.
  pub fn podium<T>(scores: &[T]) -> String
  where
      T: Ord + Clone + Display,
  {
      let mut sorted = scores.to_vec();
      sorted.sort();
      sorted.reverse();
      let mut places = Vec::new();
      for (place, score) in ["1st", "2nd", "3rd"].iter().zip(sorted) {
          places.push(format!("{place}: {score}"));
      }
      places.join(", ")
  }
  RS
  cargo build
```

```task
id: bounds-where-needed
title: Bounds where they're needed
goal: |
  `~/lab/crates/interval` has an `Interval` of `i32`s, from `low` to `high`, with `new`, `contains` and a `Display` that prints `[13, 19]`. Make it generic, `Interval<T>`, with each bound only where it's needed:

  - `Interval::new(low, high)` works for any `T`, even one that can't be compared or printed
  - `contains(&value)` works for any `T` that can be compared with `<=`, and includes both ends
  - an `Interval<T>` displays as `[low, high]` for any `T` that implements `Display`
hints:
  - "`new` goes in a block with no bounds: `impl<T> Interval<T>`. `contains` goes in a second block, `impl<T: PartialOrd> Interval<T>`."
  - "A trait impl can have bounds too: `impl<T: fmt::Display> fmt::Display for Interval<T>`. It implements `Display` for every `Interval<T>` whose `T` implements it."
folder: /home/learner/lab/crates/interval
setup: |
  @include shared/trait-bounds-and-impl-trait.sh
checks:
  - name: Interval passes the tests
    run: |
      sy-test /home/learner/lab/crates/interval <<'RS'
      use interval::Interval;

      #[test]
      fn numbers() {
          let teens = Interval::new(13, 19);
          assert!(teens.contains(&13) && teens.contains(&19));
          assert!(!teens.contains(&20) && !teens.contains(&12));
          assert_eq!(teens.to_string(), "[13, 19]");
          let unit = Interval::new(0.0, 1.0);
          assert!(unit.contains(&0.5));
          assert_eq!(unit.to_string(), "[0, 1]");
      }

      #[test]
      fn letters_and_words() {
          let early = Interval::new('a', 'f');
          assert!(early.contains(&'c') && !early.contains(&'x'));
          let words = Interval::new(String::from("apple"), String::from("banana"));
          assert!(words.contains(&String::from("avocado")));
          assert_eq!(words.to_string(), "[apple, banana]");
      }

      struct Colour;

      #[test]
      fn any_type() {
          let any = Interval::new(Colour, Colour);
          let Interval { low: Colour, high: Colour } = any;
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/interval
    expect: ok
solution: |
  cd /home/learner/lab/crates/interval
  cat > src/lib.rs <<'RS'
  use std::fmt;

  /// The values from `low` to `high`, both included.
  pub struct Interval<T> {
      pub low: T,
      pub high: T,
  }

  impl<T> Interval<T> {
      /// The interval from `low` to `high`.
      pub fn new(low: T, high: T) -> Interval<T> {
          Interval { low, high }
      }
  }

  impl<T: PartialOrd> Interval<T> {
      /// Whether `value` is in the interval.
      pub fn contains(&self, value: &T) -> bool {
          &self.low <= value && value <= &self.high
      }
  }

  impl<T: fmt::Display> fmt::Display for Interval<T> {
      fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
          write!(f, "[{}, {}]", self.low, self.high)
      }
  }
  RS
  cargo build
```

```task
id: return-impl-trait
title: Return an iterator
goal: |
  `~/lab/crates/countdown` has two functions that build a `Vec`: `countdown(from)`, the numbers from `from` down to 1, and `every_other(items)`, every other item of a slice of `String`s, starting with the first, as copies. A caller that only wants to loop over the result, sum it or count it pays for the `Vec` anyway. Make both return an iterator instead, without naming its type:

  - `countdown(from)` returns `impl Iterator<Item = u32>`
  - `every_other(items)` returns `impl Iterator<Item = &String>`: references to the items, not copies
hints:
  - "`(1..=from)` is an iterator from 1 to `from`, both included, and `.rev()` turns it around."
  - "`items.iter()` is an iterator of references to the items, and `.step_by(2)` takes every other one, starting with the first."
  - "The body is the iterator itself, with no loop and no `Vec`: `fn countdown(from: u32) -> impl Iterator<Item = u32> { (1..=from).rev() }`."
folder: /home/learner/lab/crates/countdown
setup: |
  @include shared/trait-bounds-and-impl-trait.sh
checks:
  - name: countdown and every_other pass the tests
    run: |
      sy-test /home/learner/lab/crates/countdown <<'RS'
      use countdown::{countdown, every_other};

      #[test]
      fn counting_down() {
          assert_eq!(countdown(3).collect::<Vec<u32>>(), [3, 2, 1]);
          assert_eq!(countdown(0).count(), 0);
          assert_eq!(countdown(100).sum::<u32>(), 5050);
      }

      #[test]
      fn every_other_item() {
          let fruit: Vec<String> = ["fig", "kiwi", "lime", "pear", "plum"].map(String::from).to_vec();
          let picked: Vec<&String> = every_other(&fruit).collect();
          assert_eq!(picked, ["fig", "lime", "plum"]);
          assert_eq!(every_other(&[]).count(), 0);
      }
      RS
    expect: ok
  - name: Both return impl Iterator
    run: grep -c -- '-> impl Iterator' /home/learner/lab/crates/countdown/src/lib.rs
    expect: "2"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/countdown
    expect: ok
solution: |
  cd /home/learner/lab/crates/countdown
  cat > src/lib.rs <<'RS'
  /// The numbers from `from` down to 1.
  pub fn countdown(from: u32) -> impl Iterator<Item = u32> {
      (1..=from).rev()
  }

  /// Every other item, starting with the first.
  pub fn every_other(items: &[String]) -> impl Iterator<Item = &String> {
      items.iter().step_by(2)
  }
  RS
  cargo build
```
