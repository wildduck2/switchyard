---
id: higher-ranked-bounds
title: "Higher-ranked trait bounds"
summary: "A function that calls a closure with a reference to its own local can't name the reference's lifetime as a parameter: the caller picks every parameter, and a local dies before the call returns. `for<'a>` says the bound holds for every lifetime instead. This lesson sees the named lifetime fail with E0597, writes `for<'a>` bounds on `Fn` and on traits implemented for `&'a C`, fixes a closure that returns a borrow, uses `fn` pointers and `dyn Fn` that take any lifetime, and sees the subtyping between a higher-ranked type and one lifetime of it."
minutes: 45
objectives:
  - "Explain why a lifetime parameter can't describe a borrow of a function's own local, and what `for<'a>` says instead"
  - "Write `for<'a>` bounds on `Fn` traits and on traits implemented for `&'a C`"
  - "Fix a closure that returns a borrow of its argument by giving it its signature from a bound"
  - "Use `fn` pointers and `dyn Fn` that take references of any lifetime, and say which way their subtyping goes"
sources:
  - title: "The Rustonomicon, Higher-Rank Trait Bounds"
    url: https://doc.rust-lang.org/nomicon/hrtb.html
  - title: "The Rust Reference, Higher-ranked trait bounds"
    url: https://doc.rust-lang.org/reference/trait-bounds.html#higher-ranked-trait-bounds
resources:
  - title: "The Rust Reference, Lifetime elision"
    url: https://doc.rust-lang.org/reference/lifetime-elision.html
    kind: reference
    note: "The rules that fill in a lifetime left out of a function, a `fn` pointer type or an `Fn` bound, which is where most `for<'a>` bounds come from without being written, and the different rules for a trait object's default lifetime."
---

## A lifetime the caller can't pick

A generic function's lifetime parameters are picked by its caller, like its type parameters. That leaves no way to name the lifetime of a borrow the function makes of its own local. `~/lab/hrtb` is a binary for seeing it. `call_on_zero` lends a closure a reference to a local, with the reference's lifetime left out:

```console runnable
$ cargo new hrtb
    Creating binary (application) `hrtb` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn call_on_zero<F: Fn(&i32) -> i32>(f: F) -> i32 {
    let zero = 0;
    f(&zero)
}

fn main() {
    println!("{}", call_on_zero(|n| n + 1));
}
$ cargo run -q
1
```

- `F: Fn(&i32) -> i32`: `F` is a closure that takes a reference to an `i32`, and the bound doesn't say for how long.
- `f(&zero)` lends it `zero`, which lives only until `call_on_zero` returns. The closure adds one: `1`.

Naming the lifetime, the way module 10 named the lifetimes in a signature, breaks it:

```console runnable
$ cat src/main.rs
fn call_on_zero<'a, F: Fn(&'a i32) -> i32>(f: F) -> i32 {
    let zero = 0;
    f(&zero)
}

fn main() {
    println!("{}", call_on_zero(|n| n + 1));
}
$ cargo build -q
error[E0597]: `zero` does not live long enough
  --> src/main.rs:3:7
   |
 1 | fn call_on_zero<'a, F: Fn(&'a i32) -> i32>(f: F) -> i32 {
   |                 -- lifetime `'a` defined here
 2 |     let zero = 0;
   |         ---- binding `zero` declared here
 3 |     f(&zero)
   |     --^^^^^-
   |     | |
   |     | borrowed value does not live long enough
   |     argument requires that `zero` is borrowed for `'a`
 4 | }
   | - `zero` dropped here while still borrowed
   |
note: requirement that the value outlives `'a` introduced here
  --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/ops/function.rs:76:34
   |
76 | pub const trait Fn<Args: Tuple>: [const] FnMut<Args> {
   |                                  ^^^^^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0597`.
error: could not compile `hrtb` (bin "hrtb") due to 1 previous error
```

- `call_on_zero<'a, F: Fn(&'a i32) -> i32>`: `'a` is a parameter, so the caller picks it, and whatever it picks lasts at least as long as the call, from before it starts to after it returns.
- `zero` is made inside the call and dropped at its end: "borrowed value does not live long enough", and the label underneath says why, "argument requires that `zero` is borrowed for `'a`".
- The note points to where the requirement comes from, the `Fn` trait in the standard library's source.

The Reference, for a function with this body: "Only a higher-ranked bound can be used here, because the lifetime of the reference is shorter than any possible lifetime parameter on the function".

## for<'a>

A **higher-ranked trait bound** says a bound holds for every lifetime. The Reference: "Trait bounds may be higher ranked over lifetimes. These bounds specify a bound that is true for all lifetimes." It's written `for<'a>`, which the Rustonomicon reads as "for all choices of 'a". This program writes it out twice:

```console runnable
$ cat src/main.rs
fn call_on_zero<F>(f: F) -> i32
where
    F: for<'a> Fn(&'a i32) -> i32,
{
    let zero = 0;
    f(&zero)
}

struct Closure<F> {
    data: (u8, u16),
    func: F,
}

impl<F> Closure<F>
where
    for<'a> F: Fn(&'a (u8, u16)) -> &'a u8,
{
    fn call(&self) -> &u8 {
        (self.func)(&self.data)
    }
}

fn do_it(data: &(u8, u16)) -> &u8 {
    &data.0
}

fn main() {
    println!("{}", call_on_zero(|n| n + 1));
    let clo = Closure {
        data: (7, 1),
        func: do_it,
    };
    println!("{}", clo.call());
}
$ cargo run -q
1
7
```

- `F: for<'a> Fn(&'a i32) -> i32`: `F` must take a `&'a i32` for every `'a`, including the short lifetime of `&zero`, which no caller could name. It "basically produces an infinite list of trait bounds that F must satisfy".
- `Closure` and `do_it` are the Rustonomicon's example. `call(&self) -> &u8` lends `func` a borrow of `self.data`, and gets back a `&u8` that lives as long: `for<'a> F: Fn(&'a (u8, u16)) -> &'a u8`. The Rustonomicon on why no single lifetime would do: "the lifetime we care about can’t be named until we enter the body of call! Also, that isn’t some fixed lifetime; call works with any lifetime &self happens to have at that point."
- The two programs print `1` and `7`, the `data.0` that `do_it` borrows.

`for<'a>` can go before the type, `for<'a> F: Fn(...)`, as `Closure` has it, or before the trait, `F: for<'a> Fn(...)`, as `call_on_zero` has it. The Reference calls the two equivalent: "the only difference is the scope of the lifetime parameter, which extends only to the end of the following trait instead of the whole bound."

The first `call_on_zero`, `F: Fn(&i32) -> i32`, was already higher-ranked. Lifetime elision fills in a lifetime left out of an `Fn` bound with a `for<'a>`: "lifetime arguments can be elided in function item, function pointer, and closure trait signatures". So the Rustonomicon finds `for<'a>` written out rarely: "There aren’t many places outside of the Fn traits where we encounter HRTBs, and even for those we have a nice magic sugar for the common cases." It has to be written when a lifetime appears in a bound that elision doesn't cover, which the rest of this lesson is about.

## A closure that returns a borrow

A closure written on its own, with its argument's type annotated and its return type left to inference, can't return a borrow of the argument:

```console runnable
$ cat src/main.rs
fn main() {
    let first = |pair: &(u8, u16)| &pair.0;
    let data = (7, 1);
    println!("{}", first(&data));
}
$ cargo build -q
error: lifetime may not live long enough
 --> src/main.rs:2:36
  |
2 |     let first = |pair: &(u8, u16)| &pair.0;
  |                        -         - ^^^^^^^ returning this value requires that `'1` must outlive `'2`
  |                        |         |
  |                        |         return type of closure is &'2 u8
  |                        let's call the lifetime of this reference `'1`

error: could not compile `hrtb` (bin "hrtb") due to 1 previous error
```

- `'1` is the lifetime of the `&(u8, u16)` the closure is called with: for an annotated argument, a lifetime of each call.
- `'2` is the lifetime of the `&u8` it returns, inferred as one lifetime for the closure, not tied to `'1`. Returning `&pair.0` "requires that `'1` must outlive `'2`", which can't be known.
- No error code here. The error comes from the borrow checker comparing two lifetimes, as `shrink_mut`'s did in lesson 1.

The same closure compiles when it's passed straight to a function whose bound says what it is:

```console runnable
$ cat src/main.rs
fn returns_borrow<F>(f: F) -> F
where
    F: for<'a> Fn(&'a (u8, u16)) -> &'a u8,
{
    f
}

fn main() {
    let first = returns_borrow(|pair| &pair.0);
    let data = (7, 1);
    println!("{}", first(&data));
}
$ cargo run -q
7
```

- `returns_borrow` takes an `F: for<'a> Fn(&'a (u8, u16)) -> &'a u8` and returns it.
- The closure `|pair| &pair.0`, with no annotation at all, is passed straight to it, and the compiler takes its signature from the bound: the result borrows from the argument. It prints `7`.
- A small function like this is the usual fix for a closure stored in a variable and used later.

## Bounds on references to a type

The `for<'a>` that must be written out is usually on a trait implemented for a reference. The Reference's example is `for<'a> &'a T: PartialEq<i32>`, which "could then be used to compare a &'a T with any lifetime to an i32". Iterating over a collection without taking it is the common case. `Vec<i64>`, `[i64; 2]`, `VecDeque<i64>` and `BTreeSet<i64>` all implement `IntoIterator` for a shared reference to themselves, giving `&i64`s, and one bound covers them all:

```console runnable
$ cat src/main.rs
use std::collections::{BTreeSet, VecDeque};

fn total<C>(values: C) -> i64
where
    for<'a> &'a C: IntoIterator<Item = &'a i64>,
{
    let sum: i64 = (&values).into_iter().sum();
    let count = (&values).into_iter().count();
    println!("{count} values");
    sum
}

fn main() {
    println!("{}", total(vec![1, 2, 3]));
    println!("{}", total([10, 20]));
    println!("{}", total(VecDeque::from([5, 5])));
    println!("{}", total(BTreeSet::from([3, 1, 3])));
}
$ cargo run -q
3 values
6
2 values
30
2 values
10
2 values
4
```

- `for<'a> &'a C: IntoIterator<Item = &'a i64>`: for every lifetime `'a`, a `&'a C` can be turned into an iterator over `&'a i64`s.
- `(&values).into_iter()` borrows `values`, a local of `total`, twice, once to sum and once to count. Both borrows are shorter than any lifetime a caller could name.
- `BTreeSet::from([3, 1, 3])` keeps one `3`: `2 values` that add up to `4`.

Naming the lifetime as a parameter fails the way `call_on_zero` did:

```console runnable
$ cat src/main.rs
fn total<'a, C: 'a>(values: C) -> i64
where
    &'a C: IntoIterator<Item = &'a i64>,
{
    (&values).into_iter().sum()
}

fn main() {
    println!("{}", total(vec![1, 2, 3]));
}
$ cargo build -q
error[E0597]: `values` does not live long enough
 --> src/main.rs:5:5
  |
1 | fn total<'a, C: 'a>(values: C) -> i64
  |          --         ------ binding `values` declared here
  |          |
  |          lifetime `'a` defined here
...
5 |     (&values).into_iter().sum()
  |     ^^^^^^^^^------------
  |     |
  |     borrowed value does not live long enough
  |     argument requires that `values` is borrowed for `'a`
6 | }
  | - `values` dropped here while still borrowed

For more information about this error, try `rustc --explain E0597`.
error: could not compile `hrtb` (bin "hrtb") due to 1 previous error
```

- `'a` is the caller's again, so `&values` must last for `'a`, longer than the call, and `values` is dropped at its end: E0597, "argument requires that `values` is borrowed for `'a`".
- `C: 'a` is there because a `&'a C` is only a valid type when `C` outlives `'a`.

The first task of this lesson is this bound on a struct's `impl` block.

## Function pointers and trait objects

A `fn` pointer type and a `dyn Fn` trait object are higher-ranked too, when their lifetimes are left out. The Reference's examples:

- `type FunPtr1 = fn(&str) -> &str;` is elided, and its expanded form is `type FunPtr2 = for<'a> fn(&'a str) -> &'a str;`.
- `type FunTrait1 = dyn Fn(&str) -> &str;` is elided, and `type FunTrait2 = dyn for<'a> Fn(&'a str) -> &'a str;` is its expanded form.

So a `Vec` of them holds functions that each take a reference of any lifetime, and return one that borrows from it:

```console runnable
$ cat src/main.rs
fn shout(s: &str) -> &str {
    s.trim_end_matches('!')
}

fn main() {
    let steps: Vec<fn(&str) -> &str> = vec![str::trim, shout];
    let boxed: Vec<Box<dyn Fn(&str) -> &str>> = vec![
        Box::new(str::trim_start),
        Box::new(|s| s.split(',').next().unwrap_or(s)),
    ];
    for line in ["  hi!! ", "a,b"] {
        let owned = line.to_string();
        let mut s: &str = &owned;
        for step in &steps {
            s = step(s);
        }
        for step in &boxed {
            s = step(s);
        }
        println!("{line:?} -> {s:?}");
    }
}
$ cargo run -q
"  hi!! " -> "hi"
"a,b" -> "a"
```

- `steps` holds two `fn(&str) -> &str`: `str::trim`, a method used as a function, and `shout`. `boxed` holds two `Box<dyn Fn(&str) -> &str>`, a method and a closure.
- `owned` is a `String` made in each round of the loop and dropped at its end, and every step is applied to it, each to the slice the last one returned.
- `"  hi!! "` loses its spaces to `trim` and its `!`s to `shout`. `"a,b"` keeps only what's before the comma.

A `Vec<fn(&'a str) -> &'a str>` with one named `'a` could only take lines that all live for that one `'a`. The second task of this lesson is a struct of rules declared that way.

## A subtype of every lifetime

Lesson 1 quoted the Reference: "Subtyping is restricted to two cases: variance with respect to lifetimes and between types with higher ranked lifetimes." This is the second case. "Higher-ranked function pointers and trait objects have another subtype relation. They are subtypes of types that are given by substitutions of the higher-ranked lifetimes."

```console runnable
$ cat src/main.rs
fn identity(x: &i32) -> &i32 {
    x
}

fn only_static(x: &'static i32) -> &'static i32 {
    x
}

fn main() {
    let general: for<'a> fn(&'a i32) -> &'a i32 = identity;
    let narrow: fn(&'static i32) -> &'static i32 = general;
    println!("{}", narrow(&5));

    let wrong: for<'a> fn(&'a i32) -> &'a i32 = only_static;
    println!("{}", wrong(&6));
}
$ cargo build -q
error[E0308]: mismatched types
  --> src/main.rs:14:49
   |
14 |     let wrong: for<'a> fn(&'a i32) -> &'a i32 = only_static;
   |                ------------------------------   ^^^^^^^^^^^ one type is more general than the other
   |                |
   |                expected due to this
   |
   = note: expected fn pointer `for<'a> fn(&'a _) -> &'a _`
                 found fn item `fn(&'static _) -> &'static _ {only_static}`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `hrtb` (bin "hrtb") due to 1 previous error
```

- `general` is a `for<'a> fn(&'a i32) -> &'a i32`. Putting `'static` in for `'a` gives `fn(&'static i32) -> &'static i32`, and `general` is a subtype of that, so `narrow = general` compiles: a function that takes any reference certainly takes a `'static` one.
- The other way fails. `only_static` takes only a `&'static i32`, so it can't be used where a function of every lifetime is wanted: E0308, "one type is more general than the other".
- The note gives both types, with `_` for `i32`. The expected one has `for<'a>`, and the found one is `fn(&'static _) -> &'static _ {only_static}`, the function item's type.

"one type is more general than the other" is the error that a type with a single lifetime gets wherever a higher-ranked one is required.

## Check yourself

```quiz
id: caller-picks
question: "Why does `fn call_on_zero<'a, F: Fn(&'a i32) -> i32>(f: F)` fail to lend `f` a reference to its local `zero`?"
options:
  - text: "The caller picks `'a`, which lasts at least as long as the call, and `zero` is dropped before the call returns"
    correct: true
  - text: "A closure can't take a reference to an `i32`"
    why: "The elided `Fn(&i32) -> i32` took one and printed `1`."
  - text: "`'a` must be written as `'static`"
    why: "`zero` doesn't live for `'static` either. It needs a lifetime shorter than the call, which no parameter can be."
explain: "\"Only a higher-ranked bound can be used here, because the lifetime of the reference is shorter than any possible lifetime parameter on the function\"."
```

```quiz
id: for-all
question: "What does `F: for<'a> Fn(&'a i32) -> i32` require of `F`?"
options:
  - text: "That it can be called with a `&'a i32` for every lifetime `'a`"
    correct: true
  - text: "That it be called with a reference that lives for `'a`, which the caller picks"
    why: "That's `F: Fn(&'a i32) -> i32` with `'a` a parameter of the function."
  - text: "That it be called only with `'static` references"
    why: "`call_on_zero` called it with `&zero`, a borrow of a local."
explain: "It \"basically produces an infinite list of trait bounds that F must satisfy\"."
```

```quiz
id: elided
question: "What is the bound `F: Fn(&i32) -> i32`, with no lifetime written?"
options:
  - text: "`F: for<'a> Fn(&'a i32) -> i32`"
    correct: true
  - text: "`F: Fn(&'static i32) -> i32`"
    why: "Elision doesn't pick `'static` for an argument: `call_on_zero` lent the closure a local."
  - text: "An error: the lifetime must be named"
    why: "It compiled, and printed `1`."
explain: "\"lifetime arguments can be elided in function item, function pointer, and closure trait signatures\", and an elided argument lifetime in an `Fn` bound becomes a `for<'a>`."
```

```quiz
id: position
question: "What's the difference between `for<'a> F: Fn(&'a T)` and `F: for<'a> Fn(&'a T)`?"
options:
  - text: "Only how far `'a` reaches: the whole bound, or just the trait after it"
    correct: true
  - text: "The first requires one `'a`, the second every `'a`"
    why: "Both are higher-ranked. The Reference calls them equivalent."
  - text: "The second can only be used on closures"
    why: "Any `F` that implements the trait meets either."
explain: "\"the only difference is the scope of the lifetime parameter, which extends only to the end of the following trait instead of the whole bound\"."
```

```quiz
id: closure-return
question: "`let first = |pair: &(u8, u16)| &pair.0;` fails with \"lifetime may not live long enough\". What fixes it?"
options:
  - text: "Passing the closure straight to a function with a bound `F: for<'a> Fn(&'a (u8, u16)) -> &'a u8`"
    correct: true
  - text: "Annotating the argument's type more fully, as `&(u8, u16)`"
    why: "It was annotated. The return type is what isn't tied to the argument."
  - text: "Making the closure `move`"
    why: "It captures nothing. The problem is its signature: `'1` for the argument, `'2` for the result."
explain: "The compiler took the closure's signature from `returns_borrow`'s bound, and it printed `7`."
```

```quiz
id: ref-bound
question: "Which bound lets `fn total<C>(values: C) -> i64` sum `(&values).into_iter()`?"
options:
  - text: "`for<'a> &'a C: IntoIterator<Item = &'a i64>`"
    correct: true
  - text: "`C: IntoIterator<Item = i64>`"
    why: "That's for iterating `values` by value, which takes it. `&values` needs `IntoIterator` for `&C`."
  - text: "`&'a C: IntoIterator<Item = &'a i64>`, with `'a` and `C: 'a` parameters of `total`"
    why: "`&values` must then be borrowed for the caller's `'a`, and `values` is dropped at the end of the call: E0597."
explain: "The borrow of `values` is shorter than any lifetime a caller could name."
```

```quiz
id: dyn
question: "A `Vec<Box<dyn Fn(&str) -> &str>>` holds functions that..."
options:
  - text: "Each take a `&str` of any lifetime, and return one that borrows from it"
    correct: true
  - text: "Each take a `&'static str`"
    why: "They were applied to a `String` made in each round of the loop."
  - text: "All take `&str`s of one lifetime, fixed when the `Vec` is made"
    why: "That's `dyn Fn(&'a str) -> &'a str` with `'a` named: the second task's bug."
explain: "Elided, `dyn Fn(&str) -> &str` is `dyn for<'a> Fn(&'a str) -> &'a str`."
```

```quiz
id: hr-subtype
question: "With `fn identity(x: &i32) -> &i32` and `fn only_static(x: &'static i32) -> &'static i32`, which compiles?"
options:
  - text: "Using a `for<'a> fn(&'a i32) -> &'a i32` holding `identity` as a `fn(&'static i32) -> &'static i32`"
    correct: true
  - text: "`let f: for<'a> fn(&'a i32) -> &'a i32 = only_static;`"
    why: "E0308, \"one type is more general than the other\": `only_static` can't take a shorter reference."
  - text: "Neither: a function pointer's type must match exactly"
    why: "\"Higher-ranked function pointers and trait objects have another subtype relation.\""
explain: "A higher-ranked type is a subtype of every type made by putting one lifetime in for its `'a`."
```

```command
id: explain
question: "Read the compiler's explanation of the error that `only_static` got."
accept: [rustc --explain E0308]
pattern: '^rustc --explain[ =]E0308$'
placeholder: rustc …
```

## Practice

```task
id: series
title: A series over any collection
goal: |
  `~/lab/series` is a library with `Series<C>`, which owns a collection of `i64` readings and summarizes it: `summary` gives the count, the smallest, the largest and the total, or `None` when it's empty, and `above` counts the readings over a limit. Its methods are only written for `Series<Vec<i64>>`.

  Make them work for any `C` whose shared reference iterates over `&i64`: a `Vec`, an array, a `VecDeque`, a `BTreeSet`, or a type of your own with only an `impl IntoIterator for &Readings`. A `Series` must still own its collection, and nothing may be cloned or collected into a new one.
hints:
  - "`self.values.iter()` only exists on some types. `(&self.values).into_iter()` uses `IntoIterator` for `&C`, which every collection of this kind has."
  - "The bound is on `&'a C` for the lifetime of a borrow of `self`, which the `impl` block can't name: `where for<'a> &'a C: IntoIterator<Item = &'a i64>`."
  - "The `Item` of `&Vec<i64>`'s iterator is `&i64`. `.copied()` turns it into `i64`."
folder: /home/learner/lab/series
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/series/Cargo.toml ]; then
    pkg /home/learner/lab/series
    cat > /home/learner/lab/series/src/lib.rs <<'RS'
  /// The count, smallest, largest and total of a series' readings.
  #[derive(Debug, Clone, Copy, PartialEq, Eq)]
  pub struct Summary {
      pub count: usize,
      pub min: i64,
      pub max: i64,
      pub total: i64,
  }

  /// A series of readings, kept in a collection of type `C`.
  pub struct Series<C> {
      values: C,
  }

  impl<C> Series<C> {
      pub fn new(values: C) -> Series<C> {
          Series { values }
      }
  }

  impl Series<Vec<i64>> {
      /// The summary of the readings, or `None` when there are none.
      pub fn summary(&self) -> Option<Summary> {
          let min = self.values.iter().copied().min()?;
          let max = self.values.iter().copied().max()?;
          Some(Summary {
              count: self.values.len(),
              min,
              max,
              total: self.values.iter().sum(),
          })
      }

      /// How many readings are over `limit`.
      pub fn above(&self, limit: i64) -> usize {
          self.values.iter().filter(|&&v| v > limit).count()
      }
  }
  RS
  fi
checks:
  - name: Series works for every collection a reference iterates
    run: |
      sy-test /home/learner/lab/series <<'RS'
      use series::{Series, Summary};
      use std::collections::{BTreeSet, VecDeque};

      struct Readings {
          first: i64,
          rest: [i64; 2],
      }

      impl<'a> IntoIterator for &'a Readings {
          type Item = &'a i64;
          type IntoIter = std::iter::Chain<std::iter::Once<&'a i64>, std::slice::Iter<'a, i64>>;

          fn into_iter(self) -> Self::IntoIter {
              std::iter::once(&self.first).chain(self.rest.iter())
          }
      }

      fn summary(count: usize, min: i64, max: i64, total: i64) -> Option<Summary> {
          Some(Summary { count, min, max, total })
      }

      #[test]
      fn a_vec() {
          let series = Series::new(vec![4, -2, 9]);
          assert_eq!(series.summary(), summary(3, -2, 9, 11));
          assert_eq!(series.above(3), 2);
          assert_eq!(series.above(4), 1);
          assert_eq!(Series::new(Vec::<i64>::new()).summary(), None);
      }

      #[test]
      fn other_collections() {
          assert_eq!(Series::new([1, 2]).summary(), summary(2, 1, 2, 3));
          let deque = Series::new(VecDeque::from([7, 7, 1]));
          assert_eq!(deque.summary(), summary(3, 1, 7, 15));
          assert_eq!(deque.above(5), 2);
          let set = Series::new(BTreeSet::from([5, 3, 5]));
          assert_eq!(set.summary(), summary(2, 3, 5, 8));
          assert_eq!(Series::new([0i64; 0]).summary(), None);
      }

      #[test]
      fn a_type_with_only_a_reference_iterator() {
          let readings = Readings { first: 10, rest: [-5, 20] };
          let series = Series::new(readings);
          assert_eq!(series.summary(), summary(3, -5, 20, 25));
          assert_eq!(series.above(0), 2);
      }
      RS
    expect: ok
    timeout: 120
  - name: Nothing is cloned or collected
    run: grep -c -E '\.(clone|collect|to_vec|to_owned)\b' /home/learner/lab/series/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/series
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/series
  cat > src/lib.rs <<'RS'
  /// The count, smallest, largest and total of a series' readings.
  #[derive(Debug, Clone, Copy, PartialEq, Eq)]
  pub struct Summary {
      pub count: usize,
      pub min: i64,
      pub max: i64,
      pub total: i64,
  }

  /// A series of readings, kept in a collection of type `C`.
  pub struct Series<C> {
      values: C,
  }

  impl<C> Series<C> {
      pub fn new(values: C) -> Series<C> {
          Series { values }
      }
  }

  impl<C> Series<C>
  where
      for<'a> &'a C: IntoIterator<Item = &'a i64>,
  {
      /// The summary of the readings, or `None` when there are none.
      pub fn summary(&self) -> Option<Summary> {
          let min = self.values().min()?;
          let max = self.values().max()?;
          Some(Summary {
              count: self.values().count(),
              min,
              max,
              total: self.values().sum(),
          })
      }

      /// How many readings are over `limit`.
      pub fn above(&self, limit: i64) -> usize {
          self.values().filter(|&v| v > limit).count()
      }

      fn values(&self) -> impl Iterator<Item = i64> {
          (&self.values).into_iter().copied()
      }
  }
  RS
  cargo build
```

```task
id: extractors
title: Rules for lines of any lifetime
goal: |
  `~/lab/extractors` is a library with `Extractors`, a list of rules that each try to pull a value out of a line, as a slice of it. `first` applies them in order and gives the first value found, and `defaults()` builds a list that finds `id=...`, then the text between brackets.

  `Extractors` has a lifetime parameter, and its rules, of type `Rule<'a>`, take a `&'a str`, so one list can only read lines that all live for that one `'a`. A program that builds the rules once and reads lines into a `String` each time round a loop can't use it. Take the lifetime parameter away, so that the same rules read lines of any lifetime, and each value still borrows from its line.
hints:
  - "`Rule` can lose its parameter too. `Box<dyn Fn(&str) -> Option<&str>>` has no lifetime to fix: elided, it's `dyn for<'a> Fn(&'a str) -> Option<&'a str>`, a function of every lifetime."
  - "`add`'s bound needs the same change: `F: Fn(&str) -> Option<&str> + 'static`. A closure passed to it gets its signature from the bound."
  - "`first`'s result borrows from `line`, not from the rules. With `&self` in the signature, elision would give the result `self`'s lifetime, so name the line's: `fn first<'l>(&self, line: &'l str) -> Option<&'l str>`."
folder: /home/learner/lab/extractors
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/extractors/Cargo.toml ]; then
    pkg /home/learner/lab/extractors
    cat > /home/learner/lab/extractors/src/lib.rs <<'RS'
  /// A rule: the value it finds in a line, borrowed from the line.
  type Rule<'a> = Box<dyn Fn(&'a str) -> Option<&'a str>>;

  /// Rules that each try to pull a value out of a line, tried in order.
  #[derive(Default)]
  pub struct Extractors<'a> {
      rules: Vec<Rule<'a>>,
  }

  impl<'a> Extractors<'a> {
      /// Adds a rule, tried after the ones already there.
      pub fn add<F>(&mut self, rule: F)
      where
          F: Fn(&'a str) -> Option<&'a str> + 'static,
      {
          self.rules.push(Box::new(rule));
      }

      /// The value of the first rule that finds one in `line`.
      pub fn first(&self, line: &'a str) -> Option<&'a str> {
          self.rules.iter().find_map(|rule| rule(line))
      }
  }

  /// Finds `id=...` up to the next space, then the text between `[` and `]`.
  pub fn defaults<'a>() -> Extractors<'a> {
      let mut rules = Extractors::default();
      rules.add(|line| {
          let start = line.find("id=")? + 3;
          let rest = &line[start..];
          Some(rest.split(' ').next().unwrap_or(rest))
      });
      rules.add(|line| {
          let start = line.find('[')? + 1;
          let len = line[start..].find(']')?;
          Some(&line[start..start + len])
      });
      rules
  }
  RS
  fi
checks:
  - name: One set of rules reads lines of any lifetime
    run: |
      sy-test /home/learner/lab/extractors <<'RS'
      use extractors::{Extractors, defaults};

      #[test]
      fn finds_values() {
          let rules = defaults();
          assert_eq!(rules.first("user id=42 ok"), Some("42"));
          assert_eq!(rules.first("level [warn] disk"), Some("warn"));
          assert_eq!(rules.first("[x] id=7"), Some("7"));
          assert_eq!(rules.first("nothing here"), None);
      }

      #[test]
      fn reads_lines_made_in_a_loop() {
          let rules = defaults();
          let mut found = Vec::new();
          for i in 0..3 {
              let line = format!("seq id=n{i} [skip]");
              let value = rules.first(&line).map(str::to_owned);
              found.push(value);
          }
          assert_eq!(found, [Some("n0".into()), Some("n1".into()), Some("n2".into())]);
      }

      #[test]
      fn rules_outlive_the_lines() {
          let mut rules = Extractors::default();
          rules.add(|line| line.strip_prefix("key:"));
          {
              let owned = String::from("key:value");
              let value = rules.first(&owned);
              assert_eq!(value, Some("value"));
          }
          assert_eq!(rules.first("other"), None);
          let _: &'static str = rules.first("key:static").unwrap();
      }
      RS
    expect: ok
    timeout: 120
  - name: Extractors has no lifetime parameter
    run: grep -c -E 'Extractors<' /home/learner/lab/extractors/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/extractors
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/extractors
  cat > src/lib.rs <<'RS'
  /// A rule: the value it finds in a line, borrowed from the line.
  type Rule = Box<dyn Fn(&str) -> Option<&str>>;

  /// Rules that each try to pull a value out of a line, tried in order.
  #[derive(Default)]
  pub struct Extractors {
      rules: Vec<Rule>,
  }

  impl Extractors {
      /// Adds a rule, tried after the ones already there.
      pub fn add<F>(&mut self, rule: F)
      where
          F: Fn(&str) -> Option<&str> + 'static,
      {
          self.rules.push(Box::new(rule));
      }

      /// The value of the first rule that finds one in `line`.
      pub fn first<'l>(&self, line: &'l str) -> Option<&'l str> {
          self.rules.iter().find_map(|rule| rule(line))
      }
  }

  /// Finds `id=...` up to the next space, then the text between `[` and `]`.
  pub fn defaults() -> Extractors {
      let mut rules = Extractors::default();
      rules.add(|line| {
          let start = line.find("id=")? + 3;
          let rest = &line[start..];
          Some(rest.split(' ').next().unwrap_or(rest))
      });
      rules.add(|line| {
          let start = line.find('[')? + 1;
          let len = line[start..].find(']')?;
          Some(&line[start..start + len])
      });
      rules
  }
  RS
  cargo build
```
