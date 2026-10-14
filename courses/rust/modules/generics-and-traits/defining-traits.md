---
id: defining-traits
title: "Defining traits"
summary: "A trait names a set of methods that many types can share. This lesson defines `Summary` for a news aggregator, implements it for two structs, and calls its method from another crate, which needs the trait in scope. It reads the errors for an impl that misspells a method, changes its signature or leaves one out, writes default methods, including one that calls a method each type must write, and ends with a function that takes any type with the trait and an impl of the trait for `Vec`."
minutes: 40
objectives:
  - Define a trait with required methods, and implement it for your own types with `impl Trait for Type`
  - Bring a trait into scope to call its methods, and read E0599's help when it isn't
  - Read E0407, E0046 and E0053 for an impl that doesn't match its trait
  - Write default methods, including ones that call required methods, and override a default
  - Write a function generic over a trait, read E0277 for a type without it, and implement your own trait for a type from the standard library
sources:
  - title: The Rust Programming Language, Defining Shared Behavior with Traits
    url: https://doc.rust-lang.org/book/ch10-02-traits.html
  - title: The Rust Reference, Traits
    url: https://doc.rust-lang.org/reference/items/traits.html
  - title: The Rust Reference, Implementations
    url: https://doc.rust-lang.org/reference/items/implementations.html
resources:
  - title: Rust By Example, Traits
    url: https://doc.rust-lang.org/rust-by-example/trait.html
    kind: guide
    note: "A `Sheep` with an `Animal` trait: required methods, a default method, and an override, in one short program."
  - title: Error code E0407
    url: https://doc.rust-lang.org/error_codes/E0407.html
    kind: reference
    note: "A method in an impl that the trait doesn't declare, with the two usual causes: a misspelled name, or the wrong trait."
  - title: Error code E0053
    url: https://doc.rust-lang.org/error_codes/E0053.html
    kind: reference
    note: "A method whose parameters or return type differ from the trait's declaration of it."
---

## Shared behavior

The Book opens its chapter on traits with what one is: "A trait defines the functionality a particular type has and can share with other types. We can use traits to define shared behavior in an abstract way." Its note for readers who know other languages: "Traits are similar to a feature often called interfaces in other languages, although with some differences."

You've implemented two traits from the standard library already: `Display`, in Module 4, with its one method, `fmt`, and `Error`, in Module 8. This lesson defines a trait of its own. The Reference: "A trait describes an abstract interface that types can implement."

## A trait and two impls

The Book's example is a library for a media aggregator, a program that shows summaries of what it collects: news articles and social media posts. Every kind of item needs a summary, so the library declares a trait with one method, `summarize`, and implements it for two structs:

```console runnable
$ cargo new --lib aggregator
    Creating library `aggregator` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/lib.rs
pub trait Summary {
    fn summarize(&self) -> String;
}

pub struct NewsArticle {
    pub headline: String,
    pub location: String,
    pub author: String,
    pub content: String,
}

impl Summary for NewsArticle {
    fn summarize(&self) -> String {
        format!("{}, by {} ({})", self.headline, self.author, self.location)
    }
}

pub struct SocialPost {
    pub username: String,
    pub content: String,
    pub reply: bool,
    pub repost: bool,
}

impl Summary for SocialPost {
    fn summarize(&self) -> String {
        format!("{}: {}", self.username, self.content)
    }
}
$ cat src/main.rs
use aggregator::{SocialPost, Summary};

fn main() {
    let post = SocialPost {
        username: String::from("horse_ebooks"),
        content: String::from("of course, as you probably already know, people"),
        reply: false,
        repost: false,
    };

    println!("1 new post: {}", post.summarize());
}
$ cargo run -q
1 new post: horse_ebooks: of course, as you probably already know, people
```

- `cargo new --lib` makes a library package, with `src/lib.rs`. The package also has a `src/main.rs`, so it has two crates: the library, and a program that uses it under the package's name, `aggregator`, as Module 6 showed.
- `pub trait Summary` declares the trait. It's `pub`, so code outside the library, `main.rs` included, can use it.
- Inside the braces, `fn summarize(&self) -> String;` is a method's signature with a semicolon in place of a body. Each type that implements the trait writes the body. The Book: "The compiler will enforce that any type that has the Summary trait will have the method summarize defined with this signature exactly."
- `impl Summary for NewsArticle` implements the trait for a type. The Book: "after impl, we put the trait name we want to implement, then use the for keyword, and then specify the name of the type we want to implement the trait for." Inside it, `summarize` has the trait's signature and a body.
- The two bodies differ: an article's summary is its headline, author and location, and a post's is its username and text. One trait, two behaviors.
- `main.rs` imports the trait as well as the struct, and `post.summarize()` calls the method like any other. The program prints the post's summary.

## The trait must be in scope

A trait's methods can only be called where the trait itself is in scope. Without `Summary` in the `use`:

```console runnable
$ sed -n 1p src/main.rs
use aggregator::SocialPost;
$ cargo build -q
error[E0599]: no method named `summarize` found for struct `SocialPost` in the current scope
  --> src/main.rs:11:37
   |
11 |     println!("1 new post: {}", post.summarize());
   |                                     ^^^^^^^^^ method not found in `SocialPost`
   |
  ::: src/lib.rs:2:8
   |
 2 |     fn summarize(&self) -> String;
   |        --------- the method is available for `SocialPost` here
   |
   = help: items from traits can only be used if the trait is in scope
help: trait `Summary` which provides `summarize` is implemented but not in scope; perhaps you want to import it
   |
 1 + use aggregator::Summary;
   |

For more information about this error, try `rustc --explain E0599`.
error: could not compile `aggregator` (bin "aggregator") due to 1 previous error
```

- [E0599](https://doc.rust-lang.org/error_codes/E0599.html): "no method named `summarize` found for struct `SocialPost` in the current scope". The type has the method, and the error says so, with a second snippet from `src/lib.rs`: "the method is available for `SocialPost` here".
- The help gives the rule: "items from traits can only be used if the trait is in scope", and the fix: "trait `Summary` which provides `summarize` is implemented but not in scope; perhaps you want to import it". The `+` line adds `use aggregator::Summary;`.
- A type can implement any number of traits, from any number of crates. Only the ones in scope add their methods to it.

The Book on calling a trait's methods: "The only difference is that the user must bring the trait into scope as well as the types."

## The impl must match the trait

The Reference: "A trait implementation must define all non-default associated items declared by the implemented trait, may redefine default associated items defined by the implemented trait, and cannot define any other items." A misspelled method breaks two of those rules at once:

```console runnable
$ sed -n '/^impl Summary for SocialPost/,$p' src/lib.rs
impl Summary for SocialPost {
    fn summarise(&self) -> String {
        format!("{}: {}", self.username, self.content)
    }
}
$ cargo build -q
error[E0407]: method `summarise` is not a member of trait `Summary`
  --> src/lib.rs:26:5
   |
26 |       fn summarise(&self) -> String {
   |       ^  --------- help: there is an associated function with a similar name: `summarize`
   |  _____|
   | |
27 | |         format!("{}: {}", self.username, self.content)
28 | |     }
   | |_____^ not a member of trait `Summary`

error[E0046]: not all trait items implemented, missing: `summarize`
  --> src/lib.rs:25:1
   |
 2 |     fn summarize(&self) -> String;
   |     ------------------------------ `summarize` from trait
...
25 | impl Summary for SocialPost {
   | ^^^^^^^^^^^^^^^^^^^^^^^^^^^ missing `summarize` in implementation

Some errors have detailed explanations: E0046, E0407.
For more information about an error, try `rustc --explain E0046`.
error: could not compile `aggregator` (lib) due to 2 previous errors
```

- [E0407](https://doc.rust-lang.org/error_codes/E0407.html): "method `summarise` is not a member of trait `Summary`". The impl defines a method the trait doesn't declare, and the help finds the name it was close to: "there is an associated function with a similar name: `summarize`".
- [E0046](https://doc.rust-lang.org/error_codes/E0046.html): "not all trait items implemented, missing: `summarize`", the error from Module 8 for a `Display` without `fmt`. The impl has no `summarize`, and the note points at its declaration in the trait.
- Both errors come from one typo. "Some errors have detailed explanations" lists both codes, and `rustc --explain` prints either.

The method's name can be right and its signature wrong. Here the post's summary is its text, borrowed instead of copied into a `String`:

```console runnable
$ sed -n '/^impl Summary for SocialPost/,$p' src/lib.rs
impl Summary for SocialPost {
    fn summarize(&self) -> &str {
        &self.content
    }
}
$ cargo build -q
error[E0053]: method `summarize` has an incompatible type for trait
  --> src/lib.rs:26:28
   |
26 |     fn summarize(&self) -> &str {
   |                            ^^^^ expected `String`, found `&str`
   |
note: type in trait
  --> src/lib.rs:2:28
   |
 2 |     fn summarize(&self) -> String;
   |                            ^^^^^^
   = note: expected signature `fn(&SocialPost) -> String`
              found signature `fn(&SocialPost) -> &str`
help: change the output type to match the trait
   |
26 -     fn summarize(&self) -> &str {
26 +     fn summarize(&self) -> String {
   |

For more information about this error, try `rustc --explain E0053`.
error: could not compile `aggregator` (lib) due to 1 previous error
```

- [E0053](https://doc.rust-lang.org/error_codes/E0053.html): "method `summarize` has an incompatible type for trait". The return type is `&str`, and the trait says `String`.
- The note quotes the trait's declaration, then compares the two signatures in full: "expected signature `fn(&SocialPost) -> String`", "found signature `fn(&SocialPost) -> &str`". In both, `&self` is spelled out as the type it is here, `&SocialPost`.
- The help changes the impl to match the trait. Every caller of `summarize` relies on the trait's signature, so it's the impl that has to change, here back to `format!`, which makes a `String`.

## Default implementations

A method in a trait can have a body. The Reference: "If the trait function defines a body, this definition acts as a default for any implementation which does not override it." `summarize` gets a default, and the article's impl becomes empty:

```console runnable
$ cat src/lib.rs
pub trait Summary {
    fn summarize(&self) -> String {
        String::from("(Read more...)")
    }
}

pub struct NewsArticle {
    pub headline: String,
    pub location: String,
    pub author: String,
    pub content: String,
}

impl Summary for NewsArticle {}

pub struct SocialPost {
    pub username: String,
    pub content: String,
    pub reply: bool,
    pub repost: bool,
}

impl Summary for SocialPost {
    fn summarize(&self) -> String {
        format!("{}: {}", self.username, self.content)
    }
}
$ cat src/main.rs
use aggregator::{NewsArticle, SocialPost, Summary};

fn main() {
    let article = NewsArticle {
        headline: String::from("Penguins win the Stanley Cup Championship!"),
        location: String::from("Pittsburgh, PA, USA"),
        author: String::from("Iceburgh"),
        content: String::from(
            "The Pittsburgh Penguins once again are the best \
             hockey team in the NHL.",
        ),
    };
    let post = SocialPost {
        username: String::from("horse_ebooks"),
        content: String::from("of course, as you probably already know, people"),
        reply: false,
        repost: false,
    };

    println!("New article available! {}", article.summarize());
    println!("1 new post: {}", post.summarize());
}
$ cargo run -q
New article available! (Read more...)
1 new post: horse_ebooks: of course, as you probably already know, people
```

- In the trait, `summarize` has a body: `String::from("(Read more...)")`. It's still one of the trait's methods, so `use aggregator::{…, Summary}` still brings it in.
- `impl Summary for NewsArticle {}` writes no methods. The impl is still needed: it's what makes `NewsArticle` a `Summary`, and the article uses the default, `(Read more...)`.
- `impl Summary for SocialPost` didn't change. It writes its own `summarize`, which overrides the default, and the post still prints its username and text. The Book: "the syntax for overriding a default implementation is the same as the syntax for implementing a trait method that doesn’t have a default implementation."
- The `content` of the article is one string literal over two lines: a `\` at the end of a line inside a string skips the line break and the spaces at the start of the next line.

## Defaults that call required methods

A default can call the trait's other methods, even ones without a body. The Book: "In this way, a trait can provide a lot of useful functionality and only require implementors to specify a small part of it." `Summary` now requires `summarize_author`, and its default `summarize` uses it:

```console runnable
$ cat src/lib.rs
pub trait Summary {
    fn summarize_author(&self) -> String;

    fn summarize(&self) -> String {
        format!("(Read more from {}...)", self.summarize_author())
    }
}

pub struct NewsArticle {
    pub headline: String,
    pub location: String,
    pub author: String,
    pub content: String,
}

impl Summary for NewsArticle {
    fn summarize_author(&self) -> String {
        self.author.clone()
    }

    fn summarize(&self) -> String {
        format!("{}, by {} ({})", self.headline, self.author, self.location)
    }
}

pub struct SocialPost {
    pub username: String,
    pub content: String,
    pub reply: bool,
    pub repost: bool,
}

impl Summary for SocialPost {
    fn summarize_author(&self) -> String {
        format!("@{}", self.username)
    }
}
$ cargo run -q
New article available! Penguins win the Stanley Cup Championship!, by Iceburgh (Pittsburgh, PA, USA)
1 new post: (Read more from @horse_ebooks...)
```

- `summarize_author` has no body, so it's required: every type that implements `Summary` writes it. `summarize` has a default that calls `self.summarize_author()`, which it can do because every implementor has one.
- `SocialPost` writes only `summarize_author`, `@` and the username. Its `summarize` is the default, which builds `(Read more from @horse_ebooks...)` around it.
- `NewsArticle` writes both. Its `summarize` overrides the default, so its `summarize_author` isn't called by the program at all, but it still has to be there: it's required.
- `main.rs` is the one from the last section, unchanged.

An override replaces the default completely. The Book: "it isn’t possible to call the default implementation from an overriding implementation of that same method."

Leaving out a required method is the error from before, with the other method's name:

```console runnable
$ sed -n '/^impl Summary for SocialPost/,$p' src/lib.rs
impl Summary for SocialPost {}
$ cargo build -q
error[E0046]: not all trait items implemented, missing: `summarize_author`
  --> src/lib.rs:33:1
   |
 2 |     fn summarize_author(&self) -> String;
   |     ------------------------------------- `summarize_author` from trait
...
33 | impl Summary for SocialPost {}
   | ^^^^^^^^^^^^^^^^^^^^^^^^^^^ missing `summarize_author` in implementation

For more information about this error, try `rustc --explain E0046`.
error: could not compile `aggregator` (lib) due to 1 previous error
```

- E0046 again: "not all trait items implemented, missing: `summarize_author`". `summarize` isn't listed: its default counts as an implementation.

## Code for any type with the trait

A function can take any type that implements `Summary`, with a type parameter and a bound, as `largest` took any `T: PartialOrd` in the last lesson. The next lesson is about bounds; here is the first one on a trait of your own:

```console runnable
$ sed -n '/^pub fn notify/,$p' src/lib.rs
pub fn notify<T: Summary>(item: &T) {
    println!("Breaking news! {}", item.summarize());
}
$ cat src/main.rs
use aggregator::{NewsArticle, SocialPost, notify};

fn main() {
    let article = NewsArticle {
        headline: String::from("Penguins win the Stanley Cup Championship!"),
        location: String::from("Pittsburgh, PA, USA"),
        author: String::from("Iceburgh"),
        content: String::from(
            "The Pittsburgh Penguins once again are the best \
             hockey team in the NHL.",
        ),
    };
    let post = SocialPost {
        username: String::from("horse_ebooks"),
        content: String::from("of course, as you probably already know, people"),
        reply: false,
        repost: false,
    };

    notify(&article);
    notify(&post);
}
$ cargo run -q
Breaking news! Penguins win the Stanley Cup Championship!, by Iceburgh (Pittsburgh, PA, USA)
Breaking news! (Read more from @horse_ebooks...)
```

- `notify<T: Summary>(item: &T)` takes a reference to any `T` that implements `Summary`, and the bound is what lets the body call `item.summarize()`.
- `main.rs` imports `notify` but not `Summary`: it calls no method of the trait itself. `notify`'s body does, and the trait is in scope where it's written, in `lib.rs`.
- `notify(&article)` compiles a copy of `notify` for `NewsArticle`, and `notify(&post)` one for `SocialPost`. Each prints its own summary: the article overrides `summarize`, and the post uses the default.

A type without the trait can't be passed:

```console runnable
$ sed -n '/notify(&article)/,$p' src/main.rs
    notify(&article);
    notify(&post);
    notify(&42);
}
$ cargo build -q
error[E0277]: the trait bound `{integer}: Summary` is not satisfied
  --> src/main.rs:22:12
   |
22 |     notify(&42);
   |     ------ ^^^ the trait `Summary` is not implemented for `{integer}`
   |     |
   |     required by a bound introduced by this call
   |
help: the following other types implement trait `Summary`
  --> src/lib.rs:16:1
   |
16 | impl Summary for NewsArticle {
   | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `NewsArticle`
...
33 | impl Summary for SocialPost {
   | ^^^^^^^^^^^^^^^^^^^^^^^^^^^ `SocialPost`
note: required by a bound in `notify`
  --> src/lib.rs:39:18
   |
39 | pub fn notify<T: Summary>(item: &T) {
   |                  ^^^^^^^ required by this bound in `notify`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `aggregator` (bin "aggregator") due to 1 previous error
```

- [E0277](https://doc.rust-lang.org/error_codes/E0277.html): "the trait bound `{integer}: Summary` is not satisfied". `42` is an integer of a type not settled yet, and no integer type implements `Summary`.
- The help lists the types that do implement it, with the impls that make them: `NewsArticle` at line 16 and `SocialPost` at line 33 of `lib.rs`.
- The note points at the bound that was broken, `T: Summary` in `notify`'s signature.

## Your trait on someone else's type

The types needn't be your own. The Book: "We can also implement Summary on Vec<T> in our aggregator crate because the trait Summary is local to our aggregator crate." A thread of posts summarizes the whole thread:

```console runnable
$ sed -n '/^impl Summary for Vec<SocialPost>/,$p' src/lib.rs
impl Summary for Vec<SocialPost> {
    fn summarize_author(&self) -> String {
        let mut names = Vec::new();
        for post in self {
            names.push(post.summarize_author());
        }
        names.join(", ")
    }

    fn summarize(&self) -> String {
        format!("{} posts from {}", self.len(), self.summarize_author())
    }
}
$ cat src/main.rs
use aggregator::{SocialPost, notify};

fn post(username: &str, content: &str) -> SocialPost {
    SocialPost {
        username: String::from(username),
        content: String::from(content),
        reply: false,
        repost: false,
    }
}

fn main() {
    let thread = vec![
        post("horse_ebooks", "of course"),
        post("ferris", "a crab"),
        post("corro", "unsafe"),
    ];

    notify(&thread);
}
$ cargo run -q
Breaking news! 3 posts from @horse_ebooks, @ferris, @corro
```

- `impl Summary for Vec<SocialPost>` implements the library's trait for a type from the standard library, `Vec`, holding the library's posts. `Summary` is defined in this crate, so the impl is allowed.
- In `summarize_author`, `self` is a `&Vec<SocialPost>`, and `for post in self` borrows each post in turn. `post.summarize_author()` is the post's own method, `@` and its username. `names.join(", ")` joins the names with commas.
- In `summarize`, `self.len()` is the `Vec`'s method, and `self.summarize_author()` is the method just written, the one for `Vec<SocialPost>`.
- In `main.rs`, `post` is a helper that builds a `SocialPost` from a username and a text, to keep the `vec!` short.
- `notify(&thread)` passes a `&Vec<SocialPost>`, and `T` is `Vec<SocialPost>`: the bound is satisfied by the new impl.

The other way around is limited. Both a trait and a type from other crates, such as `Display` for `Vec<T>`, can't be put together in your crate. The Book calls the rule "coherence, and more specifically the orphan rule", and lesson 4 is about it.

## Check yourself

```quiz
id: trait-declaration
question: "In `pub trait Summary { fn summarize(&self) -> String; }`, what does the semicolon after the signature mean?"
options:
  - text: "The method has no body in the trait: each type that implements `Summary` must write it"
    correct: true
  - text: "The method is empty and returns an empty `String`"
    why: "There is no body to run. Without one, the method is required, and an impl that leaves it out fails with E0046."
  - text: "The method can't be called outside the trait"
    why: "Any code with the trait in scope can call it, on any type that implements the trait."
explain: "A signature with a semicolon is a required method. A signature with a body is a default, which an impl may keep or override."
```

```quiz
id: trait-in-scope
question: "`main.rs` imports `aggregator::SocialPost` but not `aggregator::Summary`, and calls `post.summarize()`. What happens?"
options:
  - text: "E0599: the method exists, but a trait's methods can only be called with the trait in scope"
    correct: true
  - text: "It works: the method is implemented for `SocialPost`, and the struct is imported"
    why: "The help says it: \"items from traits can only be used if the trait is in scope\"."
  - text: "E0046: the impl isn't visible outside the library"
    why: "Impls have no visibility of their own. The method was found, as the error's note shows; it just can't be called without the trait."
explain: "Add `use aggregator::Summary;`. A function such as `notify` that calls the method in the library doesn't need the import in `main.rs`."
```

```quiz
id: typo-errors
question: "An impl spells the trait's method `summarise` instead of `summarize`. Which errors does it get?"
options:
  - text: "E0407 for `summarise`, which the trait doesn't declare, and E0046 for `summarize`, which the impl leaves out"
    correct: true
  - text: "Only E0407: the compiler suggests the right name and uses it"
    why: "The help suggests the name, but nothing is renamed. `summarize` is still missing from the impl, which is E0046."
  - text: "None: `summarise` becomes an extra method of the type"
    why: "A trait impl \"cannot define any other items\", as the Reference puts it. Extra methods go in an `impl SocialPost` block."
explain: "One typo breaks two rules: the impl defines a method the trait doesn't have, and doesn't define one it does."
```

```quiz
id: default-and-required
question: "A trait has `fn summarize_author(&self) -> String;` and `fn summarize(&self) -> String { … self.summarize_author() … }`. What must `impl Summary for SocialPost` write?"
options:
  - text: "`summarize_author`; it may also override `summarize`"
    correct: true
  - text: "Both methods: a default that calls a required method has to be written again"
    why: "The default's body is used for every type that doesn't override it, and it calls whichever `summarize_author` that type wrote."
  - text: "Nothing: the impl can be empty, since `summarize` has a body"
    why: "`summarize_author` has no body, so it's required, and an empty impl fails with E0046."
explain: "Required methods are the small part each type writes; defaults built on them come with the trait."
```

```quiz
id: override-calls-default
question: "`NewsArticle` overrides the default `summarize`. Can its `summarize` call the default version as well?"
options:
  - text: "No: an override replaces the default, and there is no way to call the default from it"
    correct: true
  - text: "Yes, with `self.summarize()`"
    why: "That calls the override itself, the one being written, so the method would call itself forever."
  - text: "Yes, with `Summary::summarize(self)`"
    why: "That still names the method for `NewsArticle`, which is the override. The Book: \"it isn’t possible to call the default implementation from an overriding implementation of that same method.\""
explain: "To share a default's work with an override, put it in another method of the trait, and call that from both."
```

```quiz
id: foreign-impl
question: "In the `aggregator` crate, which of these impls is allowed?"
options:
  - text: "`impl Summary for Vec<SocialPost>`: `Summary` is defined in `aggregator`"
    correct: true
  - text: "`impl std::fmt::Display for Vec<SocialPost>`: `SocialPost` is defined in `aggregator`"
    why: "`Display` and `Vec` both come from the standard library. Lesson 4 shows the error, E0117, and the rule behind it."
  - text: "Neither: a trait can only be implemented for types the crate defines"
    why: "The Book's own example implements `Summary` for `Vec<T>`. A trait from your crate can be implemented for any type."
explain: "An impl needs the trait or the type to be local. `Display` for your own `SocialPost` is fine, and so is your `Summary` for `Vec`."
```

```command
id: explain-e0407
question: Print rustc's full explanation of E0407, the error for a method in a trait impl that the trait doesn't declare.
accept: [rustc --explain E0407]
pattern: '^rustc --explain E0407$'
placeholder: rustc …
```

## Practice

```task
id: a-trait-of-your-own
title: A trait of your own
goal: |
  `~/lab/crates/shapes` has two structs, `Circle` and `Rect`, and nothing else. Give them a trait to share:

  - a public trait `Shape` with two required methods, `area(&self) -> f64` and `name(&self) -> String`, and a default method, `describe(&self) -> String`, which returns the name and the area to two decimal places: `circle with an area of 3.14`
  - `Shape` for `Circle`: the area is π r², and the name is `circle`
  - `Shape` for `Rect`: the area is the width times the height, and the name is `square` when the two sides are equal and `rectangle` otherwise
  - any other type that implements `Shape` gets `describe` by writing only `area` and `name`
hints:
  - "`describe` has a body in the trait, so it's a default. It can call `self.name()` and `self.area()`: every type that implements the trait has them."
  - "`format!(\"{:.2}\", x)` prints `x` to two decimal places, and `std::f64::consts::PI` is π."
  - "A default isn't written again in the impls: `impl Shape for Circle` has only `area` and `name`."
folder: /home/learner/lab/crates/shapes
setup: |
  @include shared/defining-traits.sh
checks:
  - name: Shape passes the tests
    run: |
      sy-test /home/learner/lab/crates/shapes <<'RS'
      use shapes::{Circle, Rect, Shape};

      #[test]
      fn circles() {
          let c = Circle { radius: 1.0 };
          assert_eq!(c.name(), "circle");
          assert!((c.area() - std::f64::consts::PI).abs() < 1e-9);
          assert_eq!(c.describe(), "circle with an area of 3.14");
          assert_eq!(Circle { radius: 2.0 }.describe(), "circle with an area of 12.57");
      }

      #[test]
      fn rectangles_and_squares() {
          assert_eq!(Rect { width: 2.0, height: 3.0 }.describe(), "rectangle with an area of 6.00");
          assert_eq!(Rect { width: 2.5, height: 2.5 }.describe(), "square with an area of 6.25");
      }

      struct Unit;

      impl Shape for Unit {
          fn area(&self) -> f64 {
              1.0
          }

          fn name(&self) -> String {
              String::from("unit square")
          }
      }

      #[test]
      fn describe_is_a_default() {
          assert_eq!(Unit.describe(), "unit square with an area of 1.00");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/shapes
    expect: ok
solution: |
  cd /home/learner/lab/crates/shapes
  cat > src/lib.rs <<'RS'
  use std::f64::consts::PI;

  /// A flat shape with an area.
  pub trait Shape {
      /// The area, in square units.
      fn area(&self) -> f64;

      /// What the shape is called, such as `circle`.
      fn name(&self) -> String;

      /// The name and the area, to two decimal places.
      fn describe(&self) -> String {
          format!("{} with an area of {:.2}", self.name(), self.area())
      }
  }

  /// A circle, by its radius.
  pub struct Circle {
      pub radius: f64,
  }

  /// A rectangle, by its sides.
  pub struct Rect {
      pub width: f64,
      pub height: f64,
  }

  impl Shape for Circle {
      fn area(&self) -> f64 {
          PI * self.radius * self.radius
      }

      fn name(&self) -> String {
          String::from("circle")
      }
  }

  impl Shape for Rect {
      fn area(&self) -> f64 {
          self.width * self.height
      }

      fn name(&self) -> String {
          if self.width == self.height {
              String::from("square")
          } else {
              String::from("rectangle")
          }
      }
  }
  RS
  cargo build
```

```task
id: generic-over-a-trait
title: Code for every alert
goal: |
  `~/lab/crates/alerts` has a trait, `Alert`, with two required methods, `level` and `message`, and a default one, `line`. Two types implement it: `DiskFull` and `Timeout`. But the functions that use alerts were written twice, once per type: `worst_disk` and `worst_timeout`, `report_disks` and `report_timeouts`. Replace the four with two generic functions that work for any type that implements `Alert`:

  - `worst(alerts)` returns the alert with the highest level, the first one on a tie, or `None` for no alerts
  - `report(alerts)` returns each alert's `line()`, each followed by a line break
  - the four old functions are gone
hints:
  - "`pub fn worst<T: Alert>(alerts: &[T]) -> Option<&T>`: with the bound, the body can call `level()` and `line()` on each `T`."
  - "The bodies don't change; only the types in the signatures do."
folder: /home/learner/lab/crates/alerts
setup: |
  @include shared/defining-traits.sh
checks:
  - name: worst and report pass the tests
    run: |
      sy-test /home/learner/lab/crates/alerts <<'RS'
      use alerts::{Alert, DiskFull, Timeout, report, worst};

      fn disk(mount: &str, percent: u8) -> DiskFull {
          DiskFull { mount: mount.to_string(), percent }
      }

      fn timeout(service: &str, seconds: u32) -> Timeout {
          Timeout { service: service.to_string(), seconds }
      }

      #[test]
      fn the_worst() {
          let disks = [disk("/", 40), disk("/home", 97), disk("/var", 99)];
          assert_eq!(worst(&disks).unwrap().mount, "/home");
          let timeouts = [timeout("db", 12), timeout("api", 45)];
          assert_eq!(worst(&timeouts).unwrap().service, "api");
          assert!(worst::<DiskFull>(&[]).is_none());
      }

      #[test]
      fn reports() {
          assert_eq!(report(&[disk("/home", 97)]), "[4] /home is 97% full\n");
          assert_eq!(
              report(&[timeout("db", 12), timeout("api", 45)]),
              "[3] db did not answer in 12s\n[5] api did not answer in 45s\n"
          );
          assert_eq!(report::<Timeout>(&[]), "");
      }

      struct Note(&'static str);

      impl Alert for Note {
          fn level(&self) -> u8 {
              1
          }

          fn message(&self) -> String {
              self.0.to_string()
          }
      }

      #[test]
      fn any_alert() {
          let notes = [Note("backup done"), Note("certificate renewed")];
          assert_eq!(worst(&notes).unwrap().0, "backup done");
          assert_eq!(report(&notes), "[1] backup done\n[1] certificate renewed\n");
      }
      RS
    expect: ok
  - name: The four old functions are gone
    run: grep -c -E 'fn (worst|report)_' /home/learner/lab/crates/alerts/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/alerts
    expect: ok
solution: |
  cd /home/learner/lab/crates/alerts
  cat > src/lib.rs <<'RS'
  /// Something wrong that a person should hear about.
  pub trait Alert {
      /// How bad it is, from 1, a note, to 5, an emergency.
      fn level(&self) -> u8;

      /// What is wrong, in a few words.
      fn message(&self) -> String;

      /// The alert as one line of a report, such as `[4] /home is 97% full`.
      fn line(&self) -> String {
          format!("[{}] {}", self.level(), self.message())
      }
  }

  /// A disk filling up.
  pub struct DiskFull {
      pub mount: String,
      pub percent: u8,
  }

  impl Alert for DiskFull {
      fn level(&self) -> u8 {
          if self.percent >= 95 { 4 } else { 2 }
      }

      fn message(&self) -> String {
          format!("{} is {}% full", self.mount, self.percent)
      }
  }

  /// A service that took too long to answer.
  pub struct Timeout {
      pub service: String,
      pub seconds: u32,
  }

  impl Alert for Timeout {
      fn level(&self) -> u8 {
          if self.seconds >= 30 { 5 } else { 3 }
      }

      fn message(&self) -> String {
          format!("{} did not answer in {}s", self.service, self.seconds)
      }
  }

  /// The alert with the highest level, the first one on a tie, or `None` for no alerts.
  pub fn worst<T: Alert>(alerts: &[T]) -> Option<&T> {
      let mut worst: Option<&T> = None;
      for alert in alerts {
          match worst {
              Some(w) if w.level() >= alert.level() => {}
              _ => worst = Some(alert),
          }
      }
      worst
  }

  /// The alerts as a report, one line each.
  pub fn report<T: Alert>(alerts: &[T]) -> String {
      let mut report = String::new();
      for alert in alerts {
          report.push_str(&alert.line());
          report.push('\n');
      }
      report
  }
  RS
  cargo build
```

```task
id: defaults-and-overrides
title: Keep a default, override a default
goal: |
  `~/lab/crates/outbox` has a trait, `Notifier`, with two required methods, `send` and `sent`, and a default one, `send_all`, which calls `send` for each message. It also has two structs: `Outbox`, which keeps every message it's sent, and `Tally`, which only counts them. Implement `Notifier` for both:

  - for `Outbox`, `send` keeps a copy of the message in `messages`, and `sent` is how many it has kept
  - for `Tally`, `send` adds 1 to `count`, and `sent` is the count
  - `Outbox` keeps the default `send_all`. `Tally` overrides it: it adds the number of messages to `count` at once, instead of calling `send` once for each
hints:
  - "`send` takes `&mut self`, so it can change the struct: `self.messages.push(message.to_string())`."
  - "To override a default, write the method in the impl with the trait's signature: `fn send_all(&mut self, messages: &[&str]) { … }` in `impl Notifier for Tally`."
  - "`Tally`'s `send` doesn't use the message. Name the parameter `_message`, and the compiler won't warn that it's unused."
folder: /home/learner/lab/crates/outbox
setup: |
  @include shared/defining-traits.sh
checks:
  - name: Outbox and Tally pass the tests
    run: |
      sy-test /home/learner/lab/crates/outbox <<'RS'
      use outbox::{Notifier, Outbox, Tally};

      fn notify_all<N: Notifier>(notifier: &mut N) {
          notifier.send("disk full");
          notifier.send_all(&["backup done", "certificate renewed"]);
      }

      #[test]
      fn an_outbox_keeps_the_messages() {
          let mut outbox = Outbox { messages: Vec::new() };
          notify_all(&mut outbox);
          assert_eq!(outbox.messages, ["disk full", "backup done", "certificate renewed"]);
          assert_eq!(outbox.sent(), 3);
      }

      #[test]
      fn a_tally_counts_them() {
          let mut tally = Tally { count: 0 };
          notify_all(&mut tally);
          assert_eq!(tally.sent(), 3);
          tally.send_all(&["ping"; 1000]);
          assert_eq!(tally.sent(), 1003);
      }
      RS
    expect: ok
  - name: Tally overrides send_all
    run: sed -n '/^impl Notifier for Tally/,/^}/p' /home/learner/lab/crates/outbox/src/lib.rs | grep -c 'fn send_all'
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/outbox
    expect: ok
solution: |
  cd /home/learner/lab/crates/outbox
  cat > src/lib.rs <<'RS'
  /// Something that delivers messages.
  pub trait Notifier {
      /// Delivers one message.
      fn send(&mut self, message: &str);

      /// How many messages this notifier has delivered.
      fn sent(&self) -> usize;

      /// Delivers each message, in order.
      fn send_all(&mut self, messages: &[&str]) {
          for message in messages {
              self.send(message);
          }
      }
  }

  /// Keeps every message it is sent, for a test or a log.
  pub struct Outbox {
      pub messages: Vec<String>,
  }

  /// Counts messages without keeping them.
  pub struct Tally {
      pub count: usize,
  }

  impl Notifier for Outbox {
      fn send(&mut self, message: &str) {
          self.messages.push(message.to_string());
      }

      fn sent(&self) -> usize {
          self.messages.len()
      }
  }

  impl Notifier for Tally {
      fn send(&mut self, _message: &str) {
          self.count += 1;
      }

      fn sent(&self) -> usize {
          self.count
      }

      fn send_all(&mut self, messages: &[&str]) {
          self.count += messages.len();
      }
  }
  RS
  cargo build
```
