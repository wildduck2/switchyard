---
id: generic-associated-types
title: "Generic associated types"
summary: "An associated type can take parameters of its own. `type Item<'a>` is what lets a trait hand out an item that borrows the collection it came from, which `Iterator` cannot say: its `Item` has nowhere to put the lifetime of the borrow. This lesson writes the lending iterator the standard library's `Iterator` can't be, reads the where clauses the compiler requires on a generic associated type and why, holds one item at a time because the borrow checker allows no more, sees a bound written `for<'a>` ask for `'static` and a bound written on the type itself not, and finds the same shape under an `async fn` in a trait."
minutes: 45
objectives:
  - "Explain why `Iterator::Item` cannot borrow from the iterator, and what a parameter on the associated type changes"
  - "Write a trait with `type Item<'a>` and the where clauses the compiler requires on it"
  - "Say which where clauses are required on a generic associated type, and which uses of a lifetime don't count"
  - "Choose between a bound on the associated type and a `for<'a>` bound at the use site, and say what the second one costs"
sources:
  - title: "The Rust Reference, Associated items"
    url: https://doc.rust-lang.org/reference/items/associated-items.html
  - title: "Generic associated types to be stable in Rust 1.65"
    url: https://blog.rust-lang.org/2022/10/28/gats-stabilization/
resources:
  - title: "The generic associated types initiative"
    url: https://github.com/rust-lang/generic-associated-types-initiative
    kind: reference
    note: "Where the limitations left in the first stabilization are tracked, including the one this lesson's last error runs into."
  - title: "std::iter::Iterator"
    url: https://doc.rust-lang.org/std/iter/trait.Iterator.html
    kind: reference
    note: "The trait whose `Item` has no lifetime parameter, which is why every adapter in the standard library hands out items that outlive the call."
---

## An item that borrows the iterator

A window over a slice is two elements of it. An iterator that hands out windows one at a time has to say what its item is, and `Iterator` has one place to say it: `type Item`. `~/lab/gat` is a binary for finding out what can go there.

```console runnable
$ cargo new gat
    Creating binary (application) `gat` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

The item wants to be a reference that lives as long as the borrow of the iterator that produced it — the `&mut self` of the call. [[lifetimes]] named such a thing in a function signature. In an `impl` there is nowhere to put the name:

```console runnable
$ cat src/main.rs
struct Windows<'s> {
    s: &'s [u8],
    i: usize,
}

impl<'s> Iterator for Windows<'s> {
    type Item = &'a [u8];

    fn next(&mut self) -> Option<Self::Item> {
        let w = self.s.get(self.i..self.i + 2)?;
        self.i += 1;
        Some(w)
    }
}

fn main() {}
$ cargo build -q
error[E0261]: use of undeclared lifetime name `'a`
 --> src/main.rs:7:18
  |
7 |     type Item = &'a [u8];
  |                  ^^ undeclared lifetime
  |
help: consider introducing lifetime `'a` here
  |
6 | impl<'a, 's> Iterator for Windows<'s> {
  |      +++

For more information about this error, try `rustc --explain E0261`.
error: could not compile `gat` (bin "gat") due to 1 previous error
```

- `type Item = &'a [u8];` names a lifetime the `impl` never declared, and E0261 says so: an undeclared lifetime name.
- The help offers to declare it on the `impl` block, which would be a lifetime the implementer picks once, for the whole `impl` — not one per call of `next`. That is the shape of the problem, not a fix for it.

What the `impl` can name is its own `'s`, the lifetime of the slice the windows come from:

```console runnable
$ cat src/main.rs
struct Windows<'s> {
    s: &'s [u8],
    i: usize,
}

impl<'s> Iterator for Windows<'s> {
    type Item = &'s [u8];

    fn next(&mut self) -> Option<Self::Item> {
        let w = self.s.get(self.i..self.i + 2)?;
        self.i += 1;
        Some(w)
    }
}

fn main() {
    let owned = b"abcd".to_vec();
    let all: Vec<&[u8]> = Windows { s: &owned, i: 0 }.collect();
    println!("{} windows at once: {:?}", all.len(), all);
}
$ cargo run -q
3 windows at once: [[97, 98], [98, 99], [99, 100]]
```

- This compiles, and it is the standard library's answer: `slice::Windows` hands out `&'s [T]`, borrowed from the original slice rather than from the iterator.
- Which is why `collect` works on it. The three windows are alive at the same time, in one `Vec`, after the iterator that produced them is gone. `[97, 98]` is `ab` in bytes.
- It also means the iterator cannot hand out anything it owns itself, which is the case that needs this lesson: a buffer it refills, a cursor into a file, a window it is allowed to hand out mutably.

## A lifetime on the associated type

An associated type may take parameters, exactly as a function or a struct may: lifetimes, types and constants. A trait whose item borrows the iterator takes a lifetime:

```console runnable
$ cat src/main.rs
trait Lending {
    type Item<'a>;

    fn next<'a>(&'a mut self) -> Option<Self::Item<'a>>;
}

fn main() {}
$ cargo build -q
error: missing required bound on `Item`
 --> src/main.rs:2:5
  |
2 |     type Item<'a>;
  |     ^^^^^^^^^^^^^-
  |                  |
  |                  help: add the required where clause: `where Self: 'a`
  |
  = note: this bound is currently required to ensure that impls have maximum flexibility
  = note: we are soliciting feedback, see issue #87479 <https://github.com/rust-lang/rust/issues/87479> for more information

error: could not compile `gat` (bin "gat") due to 1 previous error
```

- `type Item<'a>;` declares the parameter, and the trait's `next` takes `&'a mut self` and returns `Self::Item<'a>` — the item's lifetime is the borrow's.
- The compiler refuses the declaration on its own: a required bound on `Item` is missing, and the help writes it out, `where Self: 'a`. Its note says the bound is there so that implementations keep their full range of choices.
- The Reference puts the rule this way: "these where clauses are required in order to maximize the allowed definitions of the associated type in impls". `Self: 'a` is provable inside `next` from `&'a mut self` — a reference to `Self` that lives for `'a` proves `Self` outlives `'a` — so the trait has to say it where the type is declared too.

With the bound written, the trait is the lending iterator:

```console runnable
$ cat src/main.rs
trait Lending {
    type Item<'a>
    where
        Self: 'a;

    fn next(&mut self) -> Option<Self::Item<'_>>;
}

struct Windows<'s> {
    s: &'s [u8],
    i: usize,
}

impl<'s> Lending for Windows<'s> {
    type Item<'a>
        = &'a [u8]
    where
        Self: 'a;

    fn next(&mut self) -> Option<Self::Item<'_>> {
        let w = self.s.get(self.i..self.i + 2)?;
        self.i += 1;
        Some(w)
    }
}

fn main() {
    let owned = b"abcd".to_vec();
    let mut w = Windows { s: &owned, i: 0 };
    while let Some(window) = w.next() {
        print!("{:?} ", std::str::from_utf8(window).unwrap());
    }
    println!();
}
$ cargo run -q
"ab" "bc" "cd" 
```

- `type Item<'a> = &'a [u8] where Self: 'a;` — rustfmt puts the value and the where clause on their own lines, which is how a GAT reads in most code you'll meet.
- `fn next(&mut self) -> Option<Self::Item<'_>>` uses the anonymous lifetime: the item borrows for as long as this call's borrow of `self`. Writing `fn next<'a>(&'a mut self) -> Option<Self::Item<'a>>` says the same thing.
- The loop prints each window in turn. The blog post that announced the feature describes what the trait buys in one line: "Fundamentally, this version of the trait allows the next function to return an item that borrows from self."

## One at a time

The item borrows the iterator, so the iterator is borrowed for as long as the item lives. Two items at once is two mutable borrows:

```console runnable
$ cat src/main.rs
trait Lending {
    type Item<'a>
    where
        Self: 'a;

    fn next(&mut self) -> Option<Self::Item<'_>>;
}

struct Windows<'s> {
    s: &'s [u8],
    i: usize,
}

impl<'s> Lending for Windows<'s> {
    type Item<'a>
        = &'a [u8]
    where
        Self: 'a;

    fn next(&mut self) -> Option<Self::Item<'_>> {
        let w = self.s.get(self.i..self.i + 2)?;
        self.i += 1;
        Some(w)
    }
}

fn main() {
    let owned = b"abcd".to_vec();
    let mut w = Windows { s: &owned, i: 0 };
    let first = w.next();
    let second = w.next();
    println!("{first:?} {second:?}");
}
$ cargo build -q
error[E0499]: cannot borrow `w` as mutable more than once at a time
  --> src/main.rs:31:18
   |
30 |     let first = w.next();
   |                 - first mutable borrow occurs here
31 |     let second = w.next();
   |                  ^ second mutable borrow occurs here
32 |     println!("{first:?} {second:?}");
   |                ----- first borrow later used here

For more information about this error, try `rustc --explain E0499`.
error: could not compile `gat` (bin "gat") due to 1 previous error
```

- E0499: `w` can't be borrowed mutably twice. The first item is still alive when the second call asks for the iterator again.
- This is not a limitation of the feature; it is what the feature says. An item that borrows the iterator cannot outlive the next call, which is why a lending iterator has no `collect` and cannot be the `Iterator` the standard library's adapters take.
- It is also the trade: `Iterator` hands out items you can keep and buys that by never lending from itself.

## Lending a slice it may change

The item can borrow mutably, which `Iterator` cannot express at all. Each window is handed out for one turn of the loop, and the loop may write through it:

```console runnable
$ cat src/main.rs
trait Lending {
    type Item<'a>
    where
        Self: 'a;

    fn next(&mut self) -> Option<Self::Item<'_>>;
}

struct WindowsMut<'s, T> {
    s: &'s mut [T],
    i: usize,
}

impl<'s, T> Lending for WindowsMut<'s, T> {
    type Item<'a>
        = &'a mut [T]
    where
        Self: 'a;

    fn next(&mut self) -> Option<Self::Item<'_>> {
        let w = self.s.get_mut(self.i..self.i + 2)?;
        self.i += 1;
        Some(w)
    }
}

fn main() {
    let mut xs = [1, 2, 3, 4];
    let mut w = WindowsMut { s: &mut xs, i: 0 };
    while let Some(pair) = w.next() {
        pair[0] += pair[1];
    }
    println!("{xs:?}");
}
$ cargo run -q
[3, 5, 7, 4]
```

- `type Item<'a> = &'a mut [T]` where the iterator holds `&'s mut [T]`. `get_mut` reborrows the slice for the length of this call.
- Each turn adds the second element of the window to the first, over the array the iterator was handed: `1, 2, 3, 4` becomes `3, 5, 7, 4`. The last element has no window of two starting at it, so `next` returns `None` and the loop stops.
- Nothing is copied and nothing is collected. Two windows overlap, so handing out two at once would be two mutable borrows of the same element — the error from the previous section is what keeps that from happening.

## Which where clauses are required

The bound the compiler asked for is not `Self: 'a` in general; it is whatever the trait's own functions prove. The Reference states the rule: "any clauses that can be proven to hold on functions (using the parameters of the function or trait) where a GAT appears as an input or output must also be written on the GAT itself".

A trait with two functions over the same associated type proves less than either one alone:

```console runnable
$ cat src/main.rs
trait Check<T> {
    type Checker<'x>;

    fn create_checker<'a>(item: &'a T) -> Self::Checker<'a>;
    fn do_check(checker: Self::Checker<'_>);
}

struct Longest;

impl Check<String> for Longest {
    type Checker<'x> = &'x str;

    fn create_checker<'a>(item: &'a String) -> Self::Checker<'a> {
        item.as_str()
    }

    fn do_check(checker: Self::Checker<'_>) {
        println!("{} characters", checker.chars().count());
    }
}

fn main() {
    let s = "a string of some length".to_string();
    Longest::do_check(Longest::create_checker(&s));
}
$ cargo run -q
23 characters
```

- `Checker<'x>` is an output of `create_checker`, where `&'a T` proves `T: 'a`, and an input of `do_check`, where nothing is known about the lifetime at all.
- So no bound is required, and the trait compiles as written. The Reference: "the intersection of the bounds from the different functions are used, rather than the union".
- `Longest` implements it with `&'x str` as the checker and counts the characters: 23.

Take the second function away and the bound appears:

```console runnable
$ cat src/main.rs
trait Check<T> {
    type Checker<'x>;

    fn create_checker<'a>(item: &'a T) -> Self::Checker<'a>;
}

fn main() {}
$ cargo build -q
error: missing required bound on `Checker`
 --> src/main.rs:2:5
  |
2 |     type Checker<'x>;
  |     ^^^^^^^^^^^^^^^^-
  |                     |
  |                     help: add the required where clause: `where T: 'x`
  |
  = note: this bound is currently required to ensure that impls have maximum flexibility
  = note: we are soliciting feedback, see issue #87479 <https://github.com/rust-lang/rust/issues/87479> for more information

error: could not compile `gat` (bin "gat") due to 1 previous error
```

- With only `create_checker` left, every use of `Checker` is one where `T: 'x` holds, so the declaration has to carry it. The help writes the clause it wants: `where T: 'x`.
- Adding a function that uses the type more loosely removes the requirement again. This is the one rule about GATs that surprises people: the required bounds come from the trait's functions, so editing one can change what another is allowed to say.

One use of a lifetime never counts:

```console runnable
$ cat src/main.rs
trait StaticReturn {
    type Y<'a>;

    fn foo(&self) -> Self::Y<'static>;
}

struct Fixed;

impl StaticReturn for Fixed {
    type Y<'a> = &'a str;

    fn foo(&self) -> Self::Y<'static> {
        "a string in the binary"
    }
}

fn main() {
    println!("{}", Fixed.foo());
}
$ cargo run -q
a string in the binary
```

- `foo` returns `Self::Y<'static>`, and `'static` outlives everything, so nothing is proven about a shorter lifetime. The Reference: "any explicit uses of 'static on GATs in the trait do not count towards the required bounds".
- The implementation's `Y<'a>` is `&'a str`, so `Y<'static>` is `&'static str`, which a literal in the binary is.

## A bound for every lifetime

Printing the items needs `Debug`. The bound could go at the use site, over every lifetime the item might have, with the `for<'a>` of this module's higher-ranked bounds:

```console runnable
$ cat src/main.rs
use std::fmt::Debug;

trait Lending {
    type Item<'a>
    where
        Self: 'a;

    fn next(&mut self) -> Option<Self::Item<'_>>;
}

struct WindowsMut<'s, T> {
    s: &'s mut [T],
    i: usize,
}

impl<'s, T> Lending for WindowsMut<'s, T> {
    type Item<'a>
        = &'a mut [T]
    where
        Self: 'a;

    fn next(&mut self) -> Option<Self::Item<'_>> {
        let w = self.s.get_mut(self.i..self.i + 2)?;
        self.i += 1;
        Some(w)
    }
}

fn print_items<L>(mut l: L)
where
    L: Lending,
    for<'a> L::Item<'a>: Debug,
{
    while let Some(item) = l.next() {
        print!("{item:?} ");
    }
    println!();
}

fn main() {
    let mut xs = [1, 2, 3, 4];
    print_items(WindowsMut { s: &mut xs, i: 0 });
}
$ cargo run -q
error[E0597]: `xs` does not live long enough
  --> src/main.rs:42:33
   |
41 |     let mut xs = [1, 2, 3, 4];
   |         ------ binding `xs` declared here
42 |     print_items(WindowsMut { s: &mut xs, i: 0 });
   |     ----------------------------^^^^^^^---------
   |     |                           |
   |     |                           borrowed value does not live long enough
   |     argument requires that `xs` is borrowed for `'static`
43 | }
   | - `xs` dropped here while still borrowed
   |
note: due to a current limitation of the type system, this implies a `'static` lifetime
  --> src/main.rs:32:5
   |
32 |     for<'a> L::Item<'a>: Debug,
   |     ^^^^^^^^^^^^^^^^^^^^^^^^^^
note: requirement that the value outlives `'static` introduced here
  --> src/main.rs:32:26
   |
32 |     for<'a> L::Item<'a>: Debug,
   |                          ^^^^^

For more information about this error, try `rustc --explain E0597`.
error: could not compile `gat` (bin "gat") due to 1 previous error
```

- The function compiles. The call does not: E0597 says the array doesn't live long enough, and that the argument requires it to be borrowed for `'static`.
- The compiler names the cause in the note under the bound: a current limitation of the type system makes this bound imply a `'static` lifetime. The blog post said as much on the day the feature stabilized — "there are limitations in the initial stabilization that we plan to remove in the future" — and this is the one most code runs into.
- Nothing about the array is wrong. A local borrowed for `'static` is impossible by construction, so the bound can never be satisfied by a local, which makes the function unusable for every caller that doesn't own its data forever.

The bound belongs on the associated type instead, in the trait:

```console runnable
$ cat src/main.rs
use std::fmt::Debug;

trait Lending {
    type Item<'a>: Debug
    where
        Self: 'a;

    fn next(&mut self) -> Option<Self::Item<'_>>;
}

struct Windows<'s> {
    s: &'s [u8],
    i: usize,
}

impl<'s> Lending for Windows<'s> {
    type Item<'a>
        = &'a [u8]
    where
        Self: 'a;

    fn next(&mut self) -> Option<Self::Item<'_>> {
        let w = self.s.get(self.i..self.i + 2)?;
        self.i += 1;
        Some(w)
    }
}

fn print_items<L: Lending>(mut l: L) {
    while let Some(item) = l.next() {
        print!("{item:?} ");
    }
    println!();
}

fn main() {
    let owned = b"abcd".to_vec();
    print_items(Windows { s: &owned, i: 0 });
}
$ cargo run -q
[97, 98] [98, 99] [99, 100] 
```

- `type Item<'a>: Debug where Self: 'a;` — every implementation's item must be `Debug`, for every lifetime, and the compiler knows it from the trait rather than from a clause at the call site.
- `print_items<L: Lending>` needs no bound of its own now, and the local array is borrowed for as long as the call, which is all it was ever asked for.
- The rule of thumb: a bound a trait can state about its own associated type goes in the trait. `for<'a>` at the use site is for bounds the trait doesn't know about, and until the limitation above is lifted, it costs the caller `'static`.

## The shape async traits already use

An `async fn` in a trait returns a future that borrows `self` for as long as it runs. That is an associated type with a lifetime parameter, and this module's lesson on `impl Trait` captures saw the compiler write one. Written by hand, next to the `async fn` that generates it:

```console runnable
$ cat src/main.rs
use std::future::Future;
use std::pin::pin;
use std::task::{Context, Poll, Waker};

trait Store {
    async fn get(&self, key: &str) -> Option<&str>;
}

trait StoreByHand {
    type Get<'a>: Future<Output = Option<&'a str>>
    where
        Self: 'a;

    fn get<'a>(&'a self, key: &'a str) -> Self::Get<'a>;
}

struct Pairs(Vec<(String, String)>);

impl Store for Pairs {
    async fn get(&self, key: &str) -> Option<&str> {
        self.0
            .iter()
            .find(|(k, _)| k == key)
            .map(|(_, v)| v.as_str())
    }
}

impl StoreByHand for Pairs {
    type Get<'a>
        = std::future::Ready<Option<&'a str>>
    where
        Self: 'a;

    fn get<'a>(&'a self, key: &'a str) -> Self::Get<'a> {
        std::future::ready(
            self.0
                .iter()
                .find(|(k, _)| k == key)
                .map(|(_, v)| v.as_str()),
        )
    }
}

fn now<F: Future>(f: F) -> F::Output {
    let mut f = pin!(f);
    let mut cx = Context::from_waker(Waker::noop());
    match f.as_mut().poll(&mut cx) {
        Poll::Ready(v) => v,
        Poll::Pending => panic!("a future that was not ready"),
    }
}

fn main() {
    let p = Pairs(vec![("home".to_string(), "/home/learner".to_string())]);
    println!("{:?}", now(Store::get(&p, "home")));
    println!("{:?}", now(StoreByHand::get(&p, "away")));
}
$ cargo run -q
Some("/home/learner")
None
```

- `trait Store` has `async fn get(&self, key: &str) -> Option<&str>`. The compiler turns it into an associated type parameterized by the borrows of `self` and `key`, bounded by `Future`, exactly like `StoreByHand::Get<'a>`.
- `StoreByHand` writes it out: `type Get<'a>: Future<Output = Option<&'a str>> where Self: 'a;`, and `get` returns `Self::Get<'a>`. The implementation picks `std::future::Ready`, the future `std::future::ready` makes, which is ready on the first poll.
- `now` polls a future once with the no-op waker from [[async-fundamentals]] and takes the value, so the two calls can be compared side by side: the `async fn` finds the key, and the hand-written one is asked for a key that isn't there and answers `None`.
- The difference between the two is what you can say about them. The `async fn`'s type has no name, so a caller cannot write a bound on it; `Get<'a>` can be named, bounded and required to be `Send` by a trait that wants to be used across threads, which is the reason [[async-fundamentals]] reaches for this form.

```task
id: the-lending-cursor
title: A cursor that lends its lines
goal: |
  `~/lab/lending` is a library with `Log`, which owns the text of a log and hands out one line at a time, and `Counts`, which owns a slice of counters and hands out one counter at a time to be bumped. Both are meant to lend: the line borrows the log, and the counter borrows the counters. The `Lending` trait is written; both `next` bodies are `todo!()`.

  Write them. A line is the text up to the next newline, the newline is not part of it, and the last line needs no newline after it. `Counts` hands out each counter in turn as `&mut u32`. Nothing may be copied, cloned or collected: the items are references into what each type owns.
hints:
  - "`type Item<'a>` is already declared in each impl. The bodies are what's missing."
  - "`self.text[self.at..]` is the rest of the text. `find('\\n')` gives the offset of the next newline in it, if there is one."
  - "Move `at` past the newline before returning, so the next call starts on the next line. When there is no newline left, the rest of the text is the last line and `at` goes to the end."
  - "`self.counts.get_mut(i)` lends one element. The index has to move on before the reference is returned, which `let` before the increment does."
folder: /home/learner/lab/lending
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/lending/Cargo.toml ]; then
    pkg /home/learner/lab/lending
    cat > /home/learner/lab/lending/src/lib.rs <<'RS'
  /// An iterator whose item may borrow the iterator itself.
  pub trait Lending {
      /// What one turn hands out, for the length of that turn's borrow.
      type Item<'a>
      where
          Self: 'a;

      /// The next item, or `None` when there is none left.
      fn next(&mut self) -> Option<Self::Item<'_>>;
  }

  /// A log that owns its text and lends one line at a time.
  pub struct Log {
      text: String,
      at: usize,
  }

  impl Log {
      pub fn new(text: &str) -> Log {
          Log {
              text: text.to_string(),
              at: 0,
          }
      }

      /// The text as it was, which lending a line never changes.
      pub fn text(&self) -> &str {
          &self.text
      }
  }

  impl Lending for Log {
      type Item<'a>
          = &'a str
      where
          Self: 'a;

      fn next(&mut self) -> Option<Self::Item<'_>> {
          todo!("the next line, borrowed from the text")
      }
  }

  /// Counters that lend one counter at a time, to be bumped in place.
  pub struct Counts {
      counts: Vec<u32>,
      at: usize,
  }

  impl Counts {
      pub fn new(n: usize) -> Counts {
          Counts {
              counts: vec![0; n],
              at: 0,
          }
      }

      pub fn as_slice(&self) -> &[u32] {
          &self.counts
      }
  }

  impl Lending for Counts {
      type Item<'a>
          = &'a mut u32
      where
          Self: 'a;

      fn next(&mut self) -> Option<Self::Item<'_>> {
          todo!("the next counter, lent for one turn")
      }
  }

  #[cfg(test)]
  mod tests {
      use super::*;

      #[test]
      fn the_lines_come_back_one_at_a_time() {
          let mut log = Log::new("started\nready\nstopped");
          let mut lines = Vec::new();
          while let Some(line) = log.next() {
              lines.push(line.to_string());
          }
          assert_eq!(lines, ["started", "ready", "stopped"]);
      }

      #[test]
      fn a_line_keeps_no_newline() {
          let mut log = Log::new("one\ntwo\n");
          assert_eq!(log.next(), Some("one"));
          assert_eq!(log.next(), Some("two"));
          assert_eq!(log.next(), None);
      }

      #[test]
      fn an_empty_log_lends_nothing() {
          let mut log = Log::new("");
          assert!(log.next().is_none());
      }

      #[test]
      fn the_text_is_there_after_the_lines_are() {
          let mut log = Log::new("a\nb");
          while log.next().is_some() {}
          assert_eq!(log.text(), "a\nb");
      }

      #[test]
      fn every_counter_is_lent_once() {
          let mut counts = Counts::new(3);
          let mut turns = 0;
          while let Some(count) = counts.next() {
              *count += 7;
              turns += 1;
          }
          assert_eq!(turns, 3);
          assert_eq!(counts.as_slice(), [7, 7, 7]);
      }
  }
  RS
    (cd /home/learner/lab/lending && cargo build -q --offline) >/dev/null 2>&1
  fi
checks:
  - name: the five tests pass
    run: |
      cd /home/learner/lab/lending || exit 0
      cargo test --offline > /var/tmp/lending.test 2>&1 && echo "tests pass" || echo "tests fail: $(grep -m 1 -E 'panicked|^error' /var/tmp/lending.test)"
      grep -c -E '^test result: ok\. 5 passed' /var/tmp/lending.test
    expect: |
      tests pass
      1
    timeout: 300
  - name: the items are borrowed, not copies
    run: |
      cd /home/learner/lab/lending || exit 0
      mkdir -p tests && cat > tests/probe.rs <<'RS'
      use lending::{Counts, Lending, Log};

      #[test]
      fn a_line_is_a_slice_of_the_log() {
          let mut log = Log::new("alpha\nbeta");
          let base = log.text().as_ptr() as usize;
          let first = log.next().expect("a first line");
          assert_eq!(
              first.as_ptr() as usize - base,
              0,
              "the line is not a slice of the log's own text"
          );
      }

      #[test]
      fn the_counter_is_the_one_in_the_vec() {
          let mut counts = Counts::new(2);
          let count = counts.next().expect("a first counter");
          *count = 9;
          assert_eq!(counts.as_slice()[0], 9, "the counter was a copy");
      }
      RS
      cargo test --offline --test probe > /var/tmp/lending.probe 2>&1 && echo "the items borrow" || echo "they don't: $(grep -m 1 -E 'panicked|^error' /var/tmp/lending.probe)"
      rm -f tests/probe.rs
      cargo clippy -q --offline --all-targets -- -D warnings > /var/tmp/lending.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/lending.clippy)"
    expect: |
      the items borrow
      clippy clean
    timeout: 300
solution: |
  cd /home/learner/lab/lending
  python3 - <<'PY'
  p = "src/lib.rs"
  t = open(p).read()
  t = t.replace(
      '        todo!("the next line, borrowed from the text")',
      """        if self.at >= self.text.len() {
              return None;
          }
          let rest = &self.text[self.at..];
          match rest.find('\\n') {
              Some(end) => {
                  self.at += end + 1;
                  Some(&rest[..end])
              }
              None => {
                  self.at = self.text.len();
                  Some(rest)
              }
          }""",
  )
  t = t.replace(
      '        todo!("the next counter, lent for one turn")',
      """        let i = self.at;
          self.at += 1;
          self.counts.get_mut(i)""",
  )
  open(p, "w").write(t)
  PY
  cargo test -q --offline
  cargo clippy -q --offline --all-targets -- -D warnings
```

```task
id: where-the-bound-goes
title: Where the bound goes
goal: |
  `~/lab/printable` is a binary with a lending iterator over the pairs of a slice and a `print_items` that prints every item. It doesn't build: `print_items` asks for `Debug` with a `for<'a>` bound, and the call in `main` is told that the local array doesn't live long enough and has to be borrowed for `'static`.

  Move the requirement to where the compiler can use it: the trait's own associated type. `cargo run` must print the three pairs, `print_items` must keep working for any lending iterator, and no `for<'a>` may be left in the program.
hints:
  - "The error's note says the bound implies a `'static` lifetime. Nothing you do at the call site changes that."
  - "An associated type can carry a bound where it is declared: `type Item<'a>: Debug where Self: 'a;`."
  - "With the bound in the trait, `print_items` needs nothing but `L: Lending`."
folder: /home/learner/lab/printable
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/printable/Cargo.toml ]; then
    pkg /home/learner/lab/printable
    cat > /home/learner/lab/printable/src/main.rs <<'RS'
  use std::fmt::Debug;

  /// An iterator whose item may borrow the iterator itself.
  trait Lending {
      type Item<'a>
      where
          Self: 'a;

      fn next(&mut self) -> Option<Self::Item<'_>>;
  }

  /// The overlapping pairs of a slice of readings, lent one at a time.
  struct Pairs<'s> {
      s: &'s [i32],
      i: usize,
  }

  impl<'s> Lending for Pairs<'s> {
      type Item<'a>
          = &'a [i32]
      where
          Self: 'a;

      fn next(&mut self) -> Option<Self::Item<'_>> {
          let pair = self.s.get(self.i..self.i + 2)?;
          self.i += 1;
          Some(pair)
      }
  }

  fn print_items<L>(mut l: L)
  where
      L: Lending,
      for<'a> L::Item<'a>: Debug,
  {
      while let Some(item) = l.next() {
          println!("{item:?}");
      }
  }

  fn main() {
      let xs = [10, 20, 30, 40];
      print_items(Pairs { s: &xs, i: 0 });
  }
  RS
  fi
checks:
  - name: it runs and prints the three pairs
    run: |
      cd /home/learner/lab/printable || exit 0
      cargo run -q --offline 2>/var/tmp/printable.err
      head -c 200 /var/tmp/printable.err
    expect: |
      [10, 20]
      [20, 30]
      [30, 40]
    timeout: 300
  - name: the bound moved into the trait
    run: |
      cd /home/learner/lab/printable || exit 0
      grep -c -F "for<'a>" src/main.rs
      tr -d '\n' < src/main.rs | grep -c -E "type Item<'a>[^;]*: *Debug"
      grep -c -E '^fn print_items<L: Lending>\(mut l: L\) \{$' src/main.rs
    expect: |
      0
      1
      1
    timeout: 300
  - name: clippy is clean
    run: |
      cd /home/learner/lab/printable || exit 0
      cargo clippy -q --offline -- -D warnings > /var/tmp/printable.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/printable.clippy)"
    expect: |
      clippy clean
    timeout: 300
solution: |
  cd /home/learner/lab/printable
  python3 - <<'PY'
  p = "src/main.rs"
  t = open(p).read()
  t = t.replace(
      "trait Lending {\n    type Item<'a>\n    where\n        Self: 'a;",
      "trait Lending {\n    type Item<'a>: Debug\n    where\n        Self: 'a;",
  )
  t = t.replace(
      "fn print_items<L>(mut l: L)\nwhere\n    L: Lending,\n    for<'a> L::Item<'a>: Debug,\n{",
      "fn print_items<L: Lending>(mut l: L) {",
  )
  open(p, "w").write(t)
  PY
  cargo run -q --offline
  cargo clippy -q --offline -- -D warnings
```
