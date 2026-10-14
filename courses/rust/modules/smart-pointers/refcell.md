---
id: refcell
title: "RefCell<T> and interior mutability"
summary: "A shared reference can't change what it points to, and an `Rc` gives out only shared references. This lesson changes values through them anyway. It starts from the Book's mock object, whose trait method takes `&self`, counts page views in a `Cell`, borrows a list through a `RefCell` until it panics, and reads in the standard library's source the counter that `borrow` and `borrow_mut` check. It shows how long a borrow lasts in a `let`, a `match`, an `if let` and a `for`, the methods that return an error instead of panicking, two services that share one log through `Rc<RefCell<T>>`, and the E0277 for a `RefCell` shared between threads."
minutes: 50
objectives:
  - "Say what interior mutability is, and why the Book's mock object needs it"
  - "Change a value through `&` with `Cell`'s `get`, `set`, `update`, `replace` and `take`, and say why `get` needs `Copy`"
  - "Borrow through a `RefCell` with `borrow` and `borrow_mut`, and read the `RefCell already borrowed` panic and the `BorrowMutError` behind it"
  - "Say how a `RefCell` counts its borrows, from the standard library's source"
  - "Tell when a `Ref` or `RefMut` is dropped in a `let`, a `match`, an `if let` and a `for`, and fix a borrow that is held too long"
  - "Share a value that changes with `Rc<RefCell<T>>`, and read the E0277 for a `RefCell` shared between threads"
sources:
  - title: The Rust Programming Language, RefCell<T> and the Interior Mutability Pattern
    url: https://doc.rust-lang.org/book/ch15-05-interior-mutability.html
  - title: The standard library, module std::cell
    url: https://doc.rust-lang.org/std/cell/index.html
  - title: The standard library, Cell
    url: https://doc.rust-lang.org/std/cell/struct.Cell.html
  - title: The standard library, RefCell
    url: https://doc.rust-lang.org/std/cell/struct.RefCell.html
  - title: The standard library, Ref
    url: https://doc.rust-lang.org/std/cell/struct.Ref.html
  - title: The Rust Reference, Interior mutability
    url: https://doc.rust-lang.org/reference/interior-mutability.html
  - title: The Rust Edition Guide, if let temporary scope
    url: https://doc.rust-lang.org/edition-guide/rust-2024/temporary-if-let-scope.html
  - title: The Rust Programming Language, Extensible Concurrency with Send and Sync
    url: https://doc.rust-lang.org/book/ch16-04-extensible-concurrency-sync-and-send.html
resources:
  - title: Rust Atomics and Locks, Interior Mutability
    url: https://marabos.nl/atomics/basics.html#interior-mutability
    kind: guide
    note: "`Cell`, `RefCell`, `Mutex`, `RwLock`, the atomics and `UnsafeCell`, each in a few paragraphs, and why \"shared\" and \"exclusive\" describe `&` and `&mut` better than \"immutable\" and \"mutable\" once cells are involved."
  - title: The standard library, UnsafeCell
    url: https://doc.rust-lang.org/std/cell/struct.UnsafeCell.html
    kind: reference
    note: "The type every cell is built on: `get` returns a raw pointer and checks nothing, and the docs list the aliasing rules that code using it must keep. [[unsafe-rust]] uses it."
  - title: The standard library, RefMut
    url: https://doc.rust-lang.org/std/cell/struct.RefMut.html
    kind: reference
    note: "`RefMut::map`, which narrows a borrow to one part of the value, such as a field or an enum variant, `filter_map`, and `map_split`, which splits one borrow into two `RefMut`s over different parts."
---

## A trait that takes `&self`

The Book's example is a library that watches a value against a maximum, such as a quota of API calls, and sends a warning as the value gets close. It sends nothing itself: whoever uses it passes in a messenger, any type that implements its `Messenger` trait. A library package named `limit-tracker`, with the Book's Listing 15-21, the library and a test of it:

```console runnable
$ cargo new --lib limit-tracker
    Creating library `limit-tracker` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/lib.rs
pub trait Messenger {
    fn send(&self, msg: &str);
}

pub struct LimitTracker<'a, T: Messenger> {
    messenger: &'a T,
    value: usize,
    max: usize,
}

impl<'a, T> LimitTracker<'a, T>
where
    T: Messenger,
{
    pub fn new(messenger: &'a T, max: usize) -> LimitTracker<'a, T> {
        LimitTracker {
            messenger,
            value: 0,
            max,
        }
    }

    pub fn set_value(&mut self, value: usize) {
        self.value = value;

        let percentage_of_max = self.value as f64 / self.max as f64;

        if percentage_of_max >= 1.0 {
            self.messenger.send("Error: You are over your quota!");
        } else if percentage_of_max >= 0.9 {
            self.messenger
                .send("Urgent warning: You've used up over 90% of your quota!");
        } else if percentage_of_max >= 0.75 {
            self.messenger
                .send("Warning: You've used up over 75% of your quota!");
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    struct MockMessenger {
        sent_messages: Vec<String>,
    }

    impl MockMessenger {
        fn new() -> MockMessenger {
            MockMessenger {
                sent_messages: vec![],
            }
        }
    }

    impl Messenger for MockMessenger {
        fn send(&self, message: &str) {
            self.sent_messages.push(String::from(message));
        }
    }

    #[test]
    fn it_sends_an_over_75_percent_warning_message() {
        let mock_messenger = MockMessenger::new();
        let mut limit_tracker = LimitTracker::new(&mock_messenger, 100);

        limit_tracker.set_value(80);

        assert_eq!(mock_messenger.sent_messages.len(), 1);
    }
}
$ cargo test
   Compiling limit-tracker v0.1.0 (/home/learner/lab/limit-tracker)
error[E0596]: cannot borrow `self.sent_messages` as mutable, as it is behind a `&` reference
  --> src/lib.rs:58:13
   |
58 |             self.sent_messages.push(String::from(message));
   |             ^^^^^^^^^^^^^^^^^^ `self` is a `&` reference, so it cannot be borrowed as mutable
   |
help: consider changing this to be a mutable reference in the `impl` method and the `trait` definition
   |
 2 ~     fn send(&mut self, msg: &str);
 3 | }
...
56 |     impl Messenger for MockMessenger {
57 ~         fn send(&mut self, message: &str) {
   |

For more information about this error, try `rustc --explain E0596`.
error: could not compile `limit-tracker` (lib test) due to 1 previous error
```

- `Messenger` has one method, `send(&self, msg: &str)`. A real messenger, one that sends an email or a text message, doesn't need to change itself to send one.
- `LimitTracker<'a, T: Messenger>` holds `messenger: &'a T`, a reference to a messenger that someone else owns, with a lifetime parameter as in [[lifetimes]].
- `set_value` works out what share of `max` the value is, and sends one of three messages, at 75%, 90% and 100%. It returns nothing, so a test can't check its work through a return value.
- The test's `MockMessenger` stands in for a real messenger and keeps the messages in `sent_messages`, so that the test can count them. The Book: "Mock objects are specific types of test doubles that record what happens during a test so that you can assert that the correct actions took place."
- E0596 at `src/lib.rs:58:13`: `push` needs a `&mut Vec<String>`, and `send` has only `&self`: "`self` is a `&` reference, so it cannot be borrowed as mutable".
- The help changes `send` to `&mut self` in the trait and in the `impl`, lines 2 and 57. The Book: "We do not want to change the Messenger trait solely for the sake of testing." The trait is the library's public interface: every messenger anyone writes would change with it, and so would `LimitTracker`, which holds a `&'a T`, and can't call a `&mut self` method through it.

## A `RefCell` in the mock

The Book's fix, Listing 15-22, changes only the test module: `sent_messages` becomes a `RefCell<Vec<String>>`. The trait and the library stay as they were:

```console runnable
$ sed -n '/cfg(test)/,$p' src/lib.rs
#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::RefCell;

    struct MockMessenger {
        sent_messages: RefCell<Vec<String>>,
    }

    impl MockMessenger {
        fn new() -> MockMessenger {
            MockMessenger {
                sent_messages: RefCell::new(vec![]),
            }
        }
    }

    impl Messenger for MockMessenger {
        fn send(&self, message: &str) {
            self.sent_messages.borrow_mut().push(String::from(message));
        }
    }

    #[test]
    fn it_sends_an_over_75_percent_warning_message() {
        let mock_messenger = MockMessenger::new();
        let mut limit_tracker = LimitTracker::new(&mock_messenger, 100);

        limit_tracker.set_value(80);

        assert_eq!(mock_messenger.sent_messages.borrow().len(), 1);
    }
}
$ cargo test
   Compiling limit-tracker v0.1.0 (/home/learner/lab/limit-tracker)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.12s
     Running unittests src/lib.rs (target/debug/deps/limit_tracker-4e4c61416a10bf51)

running 1 test
test tests::it_sends_an_over_75_percent_warning_message ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

   Doc-tests limit_tracker

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `RefCell` is in `std::cell`, and isn't in the prelude: `use std::cell::RefCell;`.
- `RefCell::new(vec![])` wraps the empty vector.
- `send` still takes `&self`, as the trait says. `self.sent_messages.borrow_mut()` borrows the vector inside for changing, through that `&self`, and `push` adds to it.
- The assertion reads the vector through `borrow()`.
- `1 passed`.

The Book: "Interior mutability is a design pattern in Rust that allows you to mutate data even when there are immutable references to that data; normally, this action is disallowed by the borrowing rules." The mock changes behind `&self`, a shared reference. The borrowing rules still hold: they're checked while the test runs, instead of by the compiler, as the rest of this lesson shows.

## Interior mutability

The std docs give both kinds a name: "We say these cell types provide ‘interior mutability’ (mutable via &T), in contrast with typical Rust types that exhibit ‘inherited mutability’ (mutable only via &mut T)." Every type in this course so far had inherited mutability, apart from the counts in an `Rc`: a field could change when the struct holding it could, and a `&` to the struct let nothing in it change.

- "Values of the Cell<T>, RefCell<T>, and OnceCell<T> types may be mutated through shared references (i.e. the common &T type), whereas most Rust types can only be mutated through unique (&mut T) references." `OnceCell` is in the last lesson of this module.
- The Reference: "A type has interior mutability if its internal state can be changed through a shared reference to it." That goes against the rule that what a `&` points to doesn't change, and "std::cell::UnsafeCell<T> type is the only allowed way to disable this requirement." `UnsafeCell` checks nothing. `Cell` and `RefCell` each wrap one, and each adds its own check, as their source shows below.
- The docs on when to use it: "inherited mutability is preferred, and interior mutability is something of a last resort." The two uses they list are the two in this lesson: "Introducing mutability ‘inside’ of something immutable", such as a value behind an `Rc`, and "Implementation details of logically-immutable methods", such as the mock's `send`, or a cache that a `&self` method fills in.

The Book compares the three pointers in this module:

- "Rc<T> enables multiple owners of the same data; Box<T> and RefCell<T> have single owners."
- "Box<T> allows immutable or mutable borrows checked at compile time; Rc<T> allows only immutable borrows checked at compile time; RefCell<T> allows immutable or mutable borrows checked at runtime."

## `Cell<T>`

The simplest cell first. A web page's view count goes up each time someone looks at the page, and looking shouldn't need a `&mut`. In a package named `cells`:

```console runnable
$ cargo new cells
    Creating binary (application) `cells` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
struct Page {
    path: String,
    views: u32,
}

fn visit(page: &Page) {
    page.views += 1;
}

fn main() {
    let home = Page {
        path: String::from("/"),
        views: 0,
    };
    visit(&home);
    println!("{} viewed {} times", home.path, home.views);
}
$ cargo build
   Compiling cells v0.1.0 (/home/learner/lab/cells)
error[E0594]: cannot assign to `page.views`, which is behind a `&` reference
 --> src/main.rs:7:5
  |
7 |     page.views += 1;
  |     ^^^^^^^^^^^^^^^ `page` is a `&` reference, so it cannot be written to
  |
help: consider changing this to be a mutable reference
  |
6 | fn visit(page: &mut Page) {
  |                 +++

For more information about this error, try `rustc --explain E0594`.
error: could not compile `cells` (bin "cells") due to 1 previous error
```

- E0594 is the error for an assignment, where E0596 was for a borrow: "`page` is a `&` reference, so it cannot be written to".
- The help, `&mut Page`, compiles, but then nothing else may hold a `&Page` while `visit` runs, and every caller needs a `mut` page to visit it.

The same page with the count in a `Cell<u32>`:

```console runnable
$ cat src/main.rs
use std::cell::Cell;

struct Page {
    path: String,
    views: Cell<u32>,
}

fn visit(page: &Page) {
    page.views.set(page.views.get() + 1);
}

fn main() {
    let home = Page {
        path: String::from("/"),
        views: Cell::new(0),
    };
    let first_tab = &home;
    let second_tab = &home;
    visit(first_tab);
    visit(second_tab);
    visit(&home);
    println!("{} viewed {} times", home.path, home.views.get());

    home.views.update(|n| n * 10);
    println!("after update: {}", home.views.get());

    let before = home.views.replace(7);
    println!("replace returned {before}, views now {}", home.views.get());

    let taken = home.views.take();
    println!("take returned {taken}, views now {}", home.views.get());
}
$ cargo run
   Compiling cells v0.1.0 (/home/learner/lab/cells)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/cells`
/ viewed 3 times
after update: 30
replace returned 30, views now 7
take returned 7, views now 0
```

- `views: Cell<u32>`, made with `Cell::new(0)`. `path` stays a plain `String`: only the field that changes goes in a cell.
- `visit` still takes `&Page`. `page.views.get()` returns a copy of the count, and `set` stores the new one, through the `&`.
- `first_tab` and `second_tab` are two `&Page`s at the same time, and both visits go through: `/ viewed 3 times`. `home` isn't `mut`.
- `update(|n| n * 10)` gets the value, passes it to the closure, and stores what the closure returns: `after update: 30`. It is `get` and `set` in one call, stable since Rust 1.88.
- `replace(7)` stores 7, and returns the 30 that was there: `replace returned 30, views now 7`.
- `take()` returns the value and leaves `Default::default()` in its place, 0 for a `u32`: `take returned 7, views now 0`.

None of these gives out a reference to the number inside. The std docs: "Cell<T> implements interior mutability by moving values in and out of the cell. That is, a &T to the inner value can never be obtained, and the value itself cannot be directly obtained without replacing it with something else." That's what makes a `Cell` safe: no reference into it exists for a `set` to invalidate.

`get` hands out a copy, so it needs a `T` that is `Copy`. A `Cell<String>`:

```console runnable
$ cat src/main.rs
use std::cell::Cell;

fn main() {
    let name = Cell::new(String::from("Ferris"));
    println!("{}", name.get());
}
$ cargo build
   Compiling cells v0.1.0 (/home/learner/lab/cells)
error[E0599]: the method `get` exists for struct `Cell<String>`, but its trait bounds were not satisfied
   --> src/main.rs:5:25
    |
  5 |     println!("{}", name.get());
    |                         ^^^
    |
   ::: /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/string.rs:353:1
    |
353 | pub struct String {
    | ----------------- doesn't satisfy `String: Copy`
    |
    = note: the following trait bounds were not satisfied:
            `String: Copy`

For more information about this error, try `rustc --explain E0599`.
error: could not compile `cells` (bin "cells") due to 1 previous error
$ cat src/main.rs
use std::cell::Cell;

fn main() {
    let name = Cell::new(String::from("Ferris"));
    let old = name.replace(String::from("Corro"));
    println!("replace returned {old}");
    let now = name.take();
    println!("take returned {now}, then {:?}", name.take());
    name.set(String::from("Ferris"));
    println!("into_inner returned {}", name.into_inner());
}
$ cargo run
   Compiling cells v0.1.0 (/home/learner/lab/cells)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/cells`
replace returned Ferris
take returned Corro, then ""
into_inner returned Ferris
```

- E0599: the method `get` exists, "but its trait bounds were not satisfied": `String: Copy`. The `Cell` docs list `get` and `update` in an `impl` block for `T: Copy` only.
- The second program uses the methods that move a value instead. `replace` puts in "Corro", and returns the "Ferris" it took out.
- `take` returns "Corro" and leaves `String::new()`, the default `String`, so a second `take` returns `""`.
- `set` stores "Ferris" again, and drops the empty string that was there.
- `into_inner` takes the `Cell` by value and returns the `String`. After it, `name` has been moved.

The std docs: "Cell<T> is typically used for more simple types where copying or moving values isn’t too resource intensive (e.g. numbers), and should usually be preferred over other cell types when possible."

`std::cell` is the module `cell` of `core`, the part of the standard library that needs no heap, and the source is in `core`'s `cell.rs`. `CELL` keeps the path, as `RC` did in the `Rc` lesson:

```console runnable
$ CELL=$(rustc --print sysroot)/lib/rustlib/src/rust/library/core/src/cell.rs
$ grep -n -B 4 -A 2 '^pub struct Cell<' "$CELL"
311-#[rustc_diagnostic_item = "Cell"]
312-#[stable(feature = "rust1", since = "1.0.0")]
313-#[repr(transparent)]
314-#[rustc_pub_transparent]
315:pub struct Cell<T: ?Sized> {
316-    value: UnsafeCell<T>,
317-}
$ grep -n -B 6 'impl<T: ?Sized> !Sync for Cell<T>' "$CELL"
322-// Note that this negative impl isn't strictly necessary for correctness,
323-// as `Cell` wraps `UnsafeCell`, which is itself `!Sync`.
324-// However, given how important `Cell`'s `!Sync`-ness is,
325-// having an explicit negative impl is nice for documentation purposes
326-// and results in nicer error messages.
327-#[stable(feature = "rust1", since = "1.0.0")]
328:impl<T: ?Sized> !Sync for Cell<T> {}
$ grep -n -B 4 -A 2 '^pub struct UnsafeCell<' "$CELL"
2307-#[lang = "unsafe_cell"]
2308-#[stable(feature = "rust1", since = "1.0.0")]
2309-#[repr(transparent)]
2310-#[rustc_pub_transparent]
2311:pub struct UnsafeCell<T: ?Sized> {
2312-    value: T,
2313-}
```

- `Cell<T>` has one field, `value: UnsafeCell<T>`. `#[repr(transparent)]` gives it that one field's layout. The docs: "Cell<T> has the same memory layout and caveats as UnsafeCell<T>. In particular, this means that Cell<T> has the same in-memory representation as its inner type T."
- `UnsafeCell<T>` is a `T` and nothing else. `#[lang = "unsafe_cell"]` marks it as the one type the compiler knows about: the data inside it may change behind a `&`.
- `impl<T: ?Sized> !Sync for Cell<T> {}` says that a `Cell` can't be shared between threads. The comment says the line is for the reader: `UnsafeCell` is `!Sync` already, so `Cell` would be too, but "having an explicit negative impl is nice for documentation purposes and results in nicer error messages." The last section of this lesson has one of those messages, for a `RefCell`.

## `borrow` and `borrow_mut`

A `RefCell` lends references to its value, which a `Cell` never does, and checks the borrowing rules for them as the program runs. The Book: "With references and Box<T>, the borrowing rules’ invariants are enforced at compile time. With RefCell<T>, these invariants are enforced at runtime." A list of names, in a package named `borrows`:

```console runnable
$ cargo new borrows
    Creating binary (application) `borrows` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::cell::RefCell;

fn main() {
    let names = RefCell::new(vec![String::from("Ann")]);
    names.borrow_mut().push(String::from("Bob"));

    let first = names.borrow();
    let second = names.borrow();
    println!("two readers: {} and {} names", first.len(), second.len());
    println!("while read: {names:?}");
    drop(first);
    drop(second);

    let mut writer = names.borrow_mut();
    writer.push(String::from("Cy"));
    println!("while written: {names:?}");
    drop(writer);
    println!("after: {names:?}");

    let reader = names.borrow();
    println!("reading {} names", reader.len());
    names.borrow_mut().push(String::from("Dee"));
    println!("never printed");
}
$ cargo run
   Compiling borrows v0.1.0 (/home/learner/lab/borrows)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.10s
     Running `target/debug/borrows`
two readers: 2 and 2 names
while read: RefCell { value: ["Ann", "Bob"] }
while written: RefCell { value: <borrowed> }
after: RefCell { value: ["Ann", "Bob", "Cy"] }
reading 3 names

thread 'main' (204348) panicked at src/main.rs:22:11:
RefCell already borrowed
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `names.borrow_mut()` returns a `RefMut<Vec<String>>`, a smart pointer that implements `Deref` and `DerefMut`, so `push` reaches the `Vec` through it, as through a `Box` in the `Deref` lesson. The `RefMut` is a temporary, dropped at the end of the statement, and the borrow ends with it.
- `first` and `second` are two `Ref`s from `borrow`, alive at the same time: any number of readers, as with `&`. `two readers: 2 and 2 names`.
- `{names:?}` prints the `RefCell` with `Debug`, which reads the value if it can: `RefCell { value: ["Ann", "Bob"] }`, while two readers are out.
- `drop(first)` and `drop(second)` end both borrows. The `RefCell` docs: "The borrow lasts until the returned Ref exits scope."
- `writer` is a `RefMut` that stays alive for three lines. While it does, `Debug` can't read the value, and prints `RefCell { value: <borrowed> }` instead of panicking.
- After `drop(writer)`: `RefCell { value: ["Ann", "Bob", "Cy"] }`.
- `reader` is a `Ref` that is still alive when line 22 calls `borrow_mut`. The program compiled, and panics as it runs, at `src/main.rs:22:11`, the `borrow_mut`, with the message `RefCell already borrowed`. `never printed` isn't printed.

The rules, from the docs of the two methods:

- `borrow`: "Panics if the value is currently mutably borrowed. For a non-panicking variant, use try_borrow."
- `borrow_mut`: "Panics if the value is currently borrowed. For a non-panicking variant, use try_borrow_mut."

They are the rules for `&` and `&mut` from [[ownership]], checked at another time: where the compiler would have reported E0502, the program panics. The panic names the borrow that failed, line 22, and not the one in its way, `reader`, on line 20.

The Book's Listing 15-23 does the same in the mock, with two `borrow_mut`s in `send`:

```console runnable
$ grep -n -A 8 'impl Messenger for MockMessenger' src/lib.rs
57:    impl Messenger for MockMessenger {
58-        fn send(&self, message: &str) {
59-            let mut one_borrow = self.sent_messages.borrow_mut();
60-            let mut two_borrow = self.sent_messages.borrow_mut();
61-
62-            one_borrow.push(String::from(message));
63-            two_borrow.push(String::from(message));
64-        }
65-    }
$ cargo test
   Compiling limit-tracker v0.1.0 (/home/learner/lab/limit-tracker)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.09s
     Running unittests src/lib.rs (target/debug/deps/limit_tracker-4e4c61416a10bf51)

running 1 test
test tests::it_sends_an_over_75_percent_warning_message ... FAILED

failures:

---- tests::it_sends_an_over_75_percent_warning_message stdout ----

thread 'tests::it_sends_an_over_75_percent_warning_message' (204176) panicked at src/lib.rs:60:53:
RefCell already borrowed
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::it_sends_an_over_75_percent_warning_message

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

- `one_borrow` is still alive when the second `borrow_mut` runs, at line 60, column 53, the `borrow_mut` after `self.sent_messages.`.
- The test fails with the panic, as a failed `assert!` would make it fail.
- The Book's text says "Notice that the code panicked with the message already borrowed: BorrowMutError." That's the message older versions of Rust printed. The Book's own output, just above that sentence, has `RefCell already borrowed`, as here. `BorrowMutError` is still the name of the error, and the next section finds it.

The Book on what the check costs: "your code would incur a small runtime performance penalty as a result of keeping track of the borrows at runtime rather than compile time." The larger cost is when the mistake shows up: when that line runs, "possibly not until your code was deployed to production."

## Inside a `RefCell`

`RefCell` is in the same file, with its counter and its panic:

```console runnable
$ CELL=$(rustc --print sysroot)/lib/rustlib/src/rust/library/core/src/cell.rs
$ grep -n -A 9 '^pub struct RefCell<' "$CELL"
852:pub struct RefCell<T: ?Sized> {
853-    borrow: Cell<BorrowCounter>,
854-    // Stores the location of the earliest currently active borrow.
855-    // This gets updated whenever we go from having zero borrows
856-    // to having a single borrow. When a borrow occurs, this gets included
857-    // in the generated `BorrowError`/`BorrowMutError`
858-    #[cfg(feature = "debug_refcell")]
859-    borrowed_at: Cell<Option<&'static crate::panic::Location<'static>>>,
860-    value: UnsafeCell<T>,
861-}
$ grep -n -B 13 -A 11 '^type BorrowCounter' "$CELL"
935-// Positive values represent the number of `Ref` active. Negative values
936-// represent the number of `RefMut` active. Multiple `RefMut`s can only be
937-// active at a time if they refer to distinct, nonoverlapping components of a
938-// `RefCell` (e.g., different ranges of a slice).
939-//
940-// `Ref` and `RefMut` are both two words in size, and so there will likely never
941-// be enough `Ref`s or `RefMut`s in existence to overflow half of the `usize`
942-// range. Thus, a `BorrowCounter` will probably never overflow or underflow.
943-// However, this is not a guarantee, as a pathological program could repeatedly
944-// create and then mem::forget `Ref`s or `RefMut`s. Thus, all code must
945-// explicitly check for overflow and underflow in order to avoid unsafety, or at
946-// least behave correctly in the event that overflow or underflow happens (e.g.,
947-// see BorrowRef::new).
948:type BorrowCounter = isize;
949-const UNUSED: BorrowCounter = 0;
950-
951-#[inline(always)]
952-const fn is_writing(x: BorrowCounter) -> bool {
953-    x < UNUSED
954-}
955-
956-#[inline(always)]
957-const fn is_reading(x: BorrowCounter) -> bool {
958-    x > UNUSED
959-}
$ grep -n -A 13 'fn new(borrow: &.b Cell<BorrowCounter>) -> Option<BorrowRefMut' "$CELL"
2064:    const fn new(borrow: &'b Cell<BorrowCounter>) -> Option<BorrowRefMut<'b>> {
2065-        // NOTE: Unlike BorrowRefMut::clone, new is called to create the initial
2066-        // mutable reference, and so there must currently be no existing
2067-        // references. Thus, while clone increments the mutable refcount, here
2068-        // we explicitly only allow going from UNUSED to UNUSED - 1.
2069-        match borrow.get() {
2070-            UNUSED => {
2071-                borrow.replace(UNUSED - 1);
2072-                Some(BorrowRefMut { borrow })
2073-            }
2074-            _ => None,
2075-        }
2076-    }
2077-
$ grep -n -A 8 '^const impl Drop for BorrowRef<' "$CELL"
1585:const impl Drop for BorrowRef<'_> {
1586-    #[inline]
1587-    fn drop(&mut self) {
1588-        let borrow = self.borrow.get();
1589-        debug_assert!(is_reading(borrow));
1590-        self.borrow.replace(borrow - 1);
1591-    }
1592-}
1593-
$ grep -n -B 4 -A 7 'const fn panic_already_borrowed' "$CELL"
911-// This ensures the panicking code is outlined from `borrow_mut` for `RefCell`.
912-#[cfg_attr(not(panic = "immediate-abort"), inline(never))]
913-#[track_caller]
914-#[cold]
915:const fn panic_already_borrowed(err: BorrowMutError) -> ! {
916-    const_panic!(
917-        "RefCell already borrowed",
918-        "{err}",
919-        err: BorrowMutError = err,
920-    )
921-}
922-
```

- `RefCell<T>` keeps the value in an `UnsafeCell<T>`, as `Cell` does, and has a `borrow` field, the counter. The counter is a `Cell<BorrowCounter>`, so that `borrow` and `borrow_mut` can change it through `&self`, the way an `Rc` changes its counts.
- `borrowed_at` exists only in a standard library built with the `debug_refcell` feature. The comment says what it's for: where the earliest borrow still alive was made, to go into the error. The panics above named no earlier borrow, so this toolchain's standard library is built without it.
- `BorrowCounter` is an `isize`, a signed whole number the size of a pointer, and `UNUSED`, 0, means no borrows. "Positive values represent the number of `Ref` active. Negative values represent the number of `RefMut` active." `is_writing` and `is_reading` test exactly that.
- Several `RefMut`s at once happen only when one borrow is split into "distinct, nonoverlapping components", with `RefMut::map_split`. Two calls to `borrow_mut` never make two.
- `BorrowRefMut::new` is the check behind `borrow_mut`. A counter at `UNUSED` becomes -1, and the borrow goes ahead. Any other value, readers or a writer, and `new` returns `None`.
- When a `Ref` is dropped, the `Drop` of the `BorrowRef` inside it takes 1 off the count. A borrow starts by changing the counter and ends in a destructor: the guards from the `Drop` lesson.
- `panic_already_borrowed` is where `borrow_mut` goes when the check fails. `const_panic!` takes two messages, one for a borrow that fails while the compiler evaluates a `const`, and one for a running program, `{err}`, the `BorrowMutError`. `#[track_caller]`, here and on `borrow_mut` itself, is why the panics above named the line that called `borrow_mut`, in `main` and in `send`, and not a line in `cell.rs`. `#[cold]` tells the compiler that this path is rarely taken.

What a cell adds to the size of a value:

```console runnable
$ cat src/main.rs
use std::cell::{Cell, Ref, RefCell, RefMut};
use std::mem::size_of;

fn main() {
    println!("u32: {}", size_of::<u32>());
    println!("Cell<u32>: {}", size_of::<Cell<u32>>());
    println!("RefCell<u32>: {}", size_of::<RefCell<u32>>());
    println!("String: {}", size_of::<String>());
    println!("Cell<String>: {}", size_of::<Cell<String>>());
    println!("RefCell<String>: {}", size_of::<RefCell<String>>());
    println!("Ref<u32>: {}", size_of::<Ref<'static, u32>>());
    println!("RefMut<u32>: {}", size_of::<RefMut<'static, u32>>());
}
$ cargo run
   Compiling cells v0.1.0 (/home/learner/lab/cells)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/cells`
u32: 4
Cell<u32>: 4
RefCell<u32>: 16
String: 24
Cell<String>: 24
RefCell<String>: 32
Ref<u32>: 16
RefMut<u32>: 16
```

- `Cell<u32>` is 4 bytes, and `Cell<String>` is 24, the size of a `String`. A `Cell` adds nothing in memory, and its methods are plain reads and writes.
- `RefCell<u32>` is 16: 8 bytes of counter, 4 of value and 4 of padding. `RefCell<String>` is 32, the counter and the `String`.
- `Ref` and `RefMut` are 16, "both two words in size", as the comment above says: a pointer to the value and a pointer to the counter, which the drop changes.

## How long a borrow lasts

A `RefCell` panics only when two borrows overlap, so what matters is when each `Ref` and `RefMut` is dropped. A borrow that no variable holds is a temporary, dropped when its temporary scope ends, as in the `Drop` lesson. Two of them, around a stock count in a `HashMap`:

```console runnable
$ cat src/main.rs
use std::cell::RefCell;
use std::collections::HashMap;

fn main() {
    let stock = RefCell::new(HashMap::from([("apple", 3)]));

    let apples = *stock.borrow().get("apple").unwrap();
    stock.borrow_mut().insert("apple", apples - 1);
    println!("apples: {}", stock.borrow()["apple"]);

    match stock.borrow().get("pear") {
        Some(pears) => println!("pears: {pears}"),
        None => {
            stock.borrow_mut().insert("pear", 5);
        }
    }
    println!("never printed");
}
$ cargo run
   Compiling borrows v0.1.0 (/home/learner/lab/borrows)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.12s
     Running `target/debug/borrows`
apples: 2

thread 'main' (204413) panicked at src/main.rs:14:19:
RefCell already borrowed
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `let apples = *stock.borrow().get("apple").unwrap();` borrows the map, copies the 3 out with `*`, and ends the borrow at the `;`: the `Ref` is a temporary of the statement. The `borrow_mut` on the next line finds no borrow, and `apples: 2` prints.
- `match stock.borrow().get("pear")` borrows the map in the scrutinee, the expression after `match`. A scrutinee's temporaries live until the end of the whole `match`, since the arms can hold references into them: `Some(pears)` would be a `&i32` in the map. So in the `None` arm the `Ref` is still alive, and the `borrow_mut` on line 14 panics.

The Edition Guide: "The temporaries of the match scrutinee are extended past the end of the match expression (typically to the end of the statement), which is the same as the 2021 behavior of if let." An `if let` with the same borrow, in the 2024 edition and then in 2021:

```console runnable
$ cat src/main.rs
use std::cell::RefCell;
use std::collections::HashMap;

fn main() {
    let stock = RefCell::new(HashMap::from([("apple", 3)]));

    if let Some(pears) = stock.borrow().get("pear") {
        println!("pears: {pears}");
    } else {
        stock.borrow_mut().insert("pear", 5);
    }
    println!("pears: {}", stock.borrow()["pear"]);
}
$ cargo run
   Compiling borrows v0.1.0 (/home/learner/lab/borrows)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/borrows`
pears: 5
$ grep edition Cargo.toml
edition = "2024"
$ sed -i 's/edition = "2024"/edition = "2021"/' Cargo.toml
$ cargo run
   Compiling borrows v0.1.0 (/home/learner/lab/borrows)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.11s
     Running `target/debug/borrows`

thread 'main' (204560) panicked at src/main.rs:10:15:
RefCell already borrowed
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
$ sed -i 's/edition = "2021"/edition = "2024"/' Cargo.toml
```

- In edition 2024, the package's, the `Ref` from the `if let`'s scrutinee is dropped before the `else` block runs. The `borrow_mut` there finds no borrow, and `pears: 5` prints.
- `sed` sets the package's edition to 2021, and the same code panics at line 10, the `borrow_mut` in the `else` block: in 2021 the `Ref` lived to the end of the whole `if let`, as a `match`'s does.
- The Edition Guide: "The 2024 Edition shortens the lifetime of the temporaries to the point where the then-block is completely evaluated or the program control enters the else block." The last `sed` puts 2024 back.

[[advanced-lifetimes]] has every rule for temporary scopes. One habit covers them for a `RefCell`: take what you need out of a borrow before you borrow again. `.copied()` turns the `Option<&i32>` into an `Option<i32>`, so the `match` holds nothing that points into the map:

```console runnable
$ cat src/main.rs
use std::cell::RefCell;
use std::collections::HashMap;

fn main() {
    let stock = RefCell::new(HashMap::from([("apple", 3)]));

    let pears = stock.borrow().get("pear").copied();
    match pears {
        Some(pears) => println!("pears: {pears}"),
        None => {
            stock.borrow_mut().insert("pear", 5);
        }
    }
    println!("pears: {}", stock.borrow()["pear"]);
}
$ cargo run -q
pears: 5
```

- `let pears = stock.borrow().get("pear").copied();` ends its borrow at the `;`, like the `apples` line, and `pears` holds a copy.
- The `match` borrows nothing, and the `borrow_mut` in its `None` arm goes ahead: `pears: 5`.

## `try_borrow_mut` and `get_mut`

Both methods that panic have a twin that returns a `Result` instead, and `get_mut` checks nothing at all:

```console runnable
$ cat src/main.rs
use std::cell::RefCell;

fn main() {
    let mut log = RefCell::new(vec![String::from("start")]);

    let reader = log.borrow();
    match log.try_borrow_mut() {
        Ok(mut entries) => entries.push(String::from("written")),
        Err(e) => println!("try_borrow_mut: {e:?}, {e}"),
    }
    drop(reader);

    let writer = log.borrow_mut();
    match log.try_borrow() {
        Ok(entries) => println!("{} entries", entries.len()),
        Err(e) => println!("try_borrow: {e:?}, {e}"),
    }
    drop(writer);

    log.get_mut().push(String::from("no check"));
    println!("{:?}", log.into_inner());
}
$ cargo run
   Compiling borrows v0.1.0 (/home/learner/lab/borrows)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/borrows`
try_borrow_mut: BorrowMutError, RefCell already borrowed
try_borrow: BorrowError, RefCell already mutably borrowed
["start", "no check"]
```

- `try_borrow_mut`, while `reader` is alive, returns an `Err` holding a `BorrowMutError`. `{e:?}` prints its name, `BorrowMutError`, and `{e}` its message, `RefCell already borrowed`, the message `borrow_mut` panics with.
- `try_borrow`, while `writer` is alive, returns an `Err` holding a `BorrowError`, with the message `RefCell already mutably borrowed`: only a writer turns a reader away.
- `log.get_mut()` takes `&mut self` and returns a plain `&mut Vec<String>`, with no `RefMut` and no check. The docs: "Since this method borrows RefCell mutably, it is statically guaranteed that no borrows to the underlying data exist." It's why `log` is declared `mut`: with a `&mut` to the `RefCell`, the compiler's own check is enough.
- `into_inner` takes the `RefCell` by value and returns the `Vec`: `["start", "no check"]`. The `push` of `"written"` never ran, because `try_borrow_mut` failed.

`try_borrow_mut` is for a program that can carry on without the borrow, by skipping the work or reporting it. Where a second borrow would be a bug, `borrow_mut` and its panic are the right call. The message comes from `BorrowMutError`'s `Display`, in `cell.rs`:

```console runnable
$ CELL=$(rustc --print sysroot)/lib/rustlib/src/rust/library/core/src/cell.rs
$ grep -n -A 10 'impl Display for BorrowMutError' "$CELL"
899:impl Display for BorrowMutError {
900-    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
901-        #[cfg(feature = "debug_refcell")]
902-        let res = write!(f, "RefCell already borrowed; a previous borrow was at {}", self.location);
903-
904-        #[cfg(not(feature = "debug_refcell"))]
905-        let res = Display::fmt("RefCell already borrowed", f);
906-
907-        res
908-    }
909-}
```

- Without `debug_refcell`, the message is the text `RefCell already borrowed`. With it, the message goes on to say where the earlier borrow was made, from `borrowed_at`.

## `Rc<RefCell<T>>`

The Book: "A common way to use RefCell<T> is in combination with Rc<T>. Recall that Rc<T> lets you have multiple owners of some data, but it only gives immutable access to that data. If you have an Rc<T> that holds a RefCell<T>, you can get a value that can have multiple owners and that you can mutate!" Listing 15-24, in the `shared-list` package from the `Rc` lesson:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
enum List {
    Cons(Rc<RefCell<i32>>, Rc<List>),
    Nil,
}

use crate::List::{Cons, Nil};
use std::cell::RefCell;
use std::rc::Rc;

fn main() {
    let value = Rc::new(RefCell::new(5));

    let a = Rc::new(Cons(Rc::clone(&value), Rc::new(Nil)));

    let b = Cons(Rc::new(RefCell::new(3)), Rc::clone(&a));
    let c = Cons(Rc::new(RefCell::new(4)), Rc::clone(&a));

    *value.borrow_mut() += 10;

    println!("a after = {a:?}");
    println!("b after = {b:?}");
    println!("c after = {c:?}");
}
$ cargo run
   Compiling shared-list v0.1.0 (/home/learner/lab/shared-list)
warning: fields `0` and `1` are never read
 --> src/main.rs:3:10
  |
3 |     Cons(Rc<RefCell<i32>>, Rc<List>),
  |     ---- ^^^^^^^^^^^^^^^^  ^^^^^^^^
  |     |
  |     fields in this variant
  |
  = note: `List` has a derived impl for the trait `Debug`, but this is intentionally ignored during dead code analysis
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default
help: consider changing the fields to be of unit type to suppress this warning while preserving the field numbering, or remove the fields
  |
3 -     Cons(Rc<RefCell<i32>>, Rc<List>),
3 +     Cons((), ()),
  |

warning: `shared-list` (bin "shared-list") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/shared-list`
a after = Cons(RefCell { value: 15 }, Nil)
b after = Cons(RefCell { value: 3 }, Cons(RefCell { value: 15 }, Nil))
c after = Cons(RefCell { value: 4 }, Cons(RefCell { value: 15 }, Nil))
```

- `Cons` now holds an `Rc<RefCell<i32>>` where it held an `i32`. `value` is one of the owners, so `main` can reach the 5 without walking a list.
- `Rc::clone(&value)` makes a second owner of the same `RefCell`, in `a`'s first node, and `b` and `c` share `a` as in the `Rc` lesson.
- `*value.borrow_mut() += 10;`: `value` is an `Rc`, and `borrow_mut` is a method of `RefCell`, found through the `Rc`'s `Deref`. `*` reaches the `i32` through the `RefMut`.
- All three lists print 15, and `RefCell { value: 15 }`: there's one `RefCell` between them.
- The warning is the one from [[structs-and-methods]]: a derived `Debug` doesn't count as reading the fields.

The type reads from the outside in: an `Rc`, so it has several owners, of a `RefCell`, so any of them can change it, one at a time, of an `i32`. A use closer to a real program: two services that keep one log between them, in a package named `services`:

```console runnable
$ cargo new services
    Creating binary (application) `services` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::cell::RefCell;
use std::rc::Rc;

struct Service {
    name: &'static str,
    log: Rc<RefCell<Vec<String>>>,
}

impl Service {
    fn handle(&self, request: &str) {
        self.log
            .borrow_mut()
            .push(format!("{}: {request}", self.name));
    }
}

fn main() {
    let log = Rc::new(RefCell::new(Vec::new()));
    let auth = Service {
        name: "auth",
        log: Rc::clone(&log),
    };
    let shop = Service {
        name: "shop",
        log: Rc::clone(&log),
    };

    auth.handle("login ann");
    shop.handle("add to cart");
    auth.handle("logout ann");

    println!(
        "{} owners, {} entries",
        Rc::strong_count(&log),
        log.borrow().len()
    );
    for line in log.borrow().iter() {
        println!("{line}");
    }
}
$ cargo run
   Compiling services v0.1.0 (/home/learner/lab/services)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
     Running `target/debug/services`
3 owners, 3 entries
auth: login ann
shop: add to cart
auth: logout ann
```

- `Service::handle` takes `&self` and still appends to the log, through `borrow_mut`.
- `3 owners`: `log` in `main`, and one in each service. `3 entries`, from both services, in the order they ran.
- Neither service owns the log alone, and both write to it. Without the `RefCell`, the `Rc` would give out only a `&Vec<String>`. Without the `Rc`, one of them would own the `Vec`, and the other would have to borrow it, with a lifetime.

An audit service that reads the log and writes to it, in a `for` loop over `log.borrow()`:

```console runnable
$ cat src/main.rs
use std::cell::RefCell;
use std::rc::Rc;

struct Service {
    name: &'static str,
    log: Rc<RefCell<Vec<String>>>,
}

impl Service {
    fn handle(&self, request: &str) {
        self.log
            .borrow_mut()
            .push(format!("{}: {request}", self.name));
    }
}

fn main() {
    let log = Rc::new(RefCell::new(Vec::new()));
    let auth = Service {
        name: "auth",
        log: Rc::clone(&log),
    };
    let audit = Service {
        name: "audit",
        log: Rc::clone(&log),
    };

    auth.handle("login ann");
    for line in log.borrow().iter() {
        audit.handle(&format!("read {line}"));
    }
}
$ cargo run
   Compiling services v0.1.0 (/home/learner/lab/services)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/services`

thread 'main' (204793) panicked at src/main.rs:12:14:
RefCell already borrowed
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- The panic is at line 12, column 14: the `borrow_mut` in `handle`. That's where the second borrow happened, and `handle` is correct.
- The borrow in the way is in `main`. `for line in log.borrow().iter()` keeps the `Ref` alive for the whole loop, as a `match` keeps its scrutinee's, because the loop reads through it. The first call to `audit.handle` runs inside the loop, and asks for `borrow_mut`.
- The compiler can't see this. `log` and `audit.log` are two `Rc`s, and that they point to the same `RefCell` is known only when the program runs. The example in the std docs says it in a comment: "This is the major hazard of using `RefCell`."

The fix copies the lines first and loops over the copy:

```console runnable
$ cat src/main.rs
use std::cell::RefCell;
use std::rc::Rc;

struct Service {
    name: &'static str,
    log: Rc<RefCell<Vec<String>>>,
}

impl Service {
    fn handle(&self, request: &str) {
        self.log
            .borrow_mut()
            .push(format!("{}: {request}", self.name));
    }
}

fn main() {
    let log = Rc::new(RefCell::new(Vec::new()));
    let auth = Service {
        name: "auth",
        log: Rc::clone(&log),
    };
    let audit = Service {
        name: "audit",
        log: Rc::clone(&log),
    };

    auth.handle("login ann");
    let lines = log.borrow().clone();
    for line in &lines {
        audit.handle(&format!("read {line}"));
    }
    for line in log.borrow().iter() {
        println!("{line}");
    }
}
$ cargo run -q
auth: login ann
audit: read auth: login ann
```

- `log.borrow().clone()` clones the `Vec<String>`, not the `Ref`. `Ref` has no `clone` method on purpose: the `Ref` docs say "A Clone implementation or a method would interfere with the widespread use of r.borrow().clone() to clone the contents of a RefCell." To copy a `Ref` itself, there's `Ref::clone(&r)`.
- The `Ref` is dropped at the end of the `let`, so `audit.handle` finds the log free.
- `audit: read auth: login ann`: the audit read one line and added one. The loop ran once, over the copy, while the log grew to two lines.

## One thread only

A `RefCell` can move to another thread, when what it holds can:

```console runnable
$ cat src/main.rs
use std::cell::RefCell;
use std::thread;

fn main() {
    let moved = RefCell::new(vec![1, 2]);
    let handle = thread::spawn(move || {
        moved.borrow_mut().push(3);
        moved.into_inner()
    });
    println!("from the thread: {:?}", handle.join().unwrap());
}
$ cargo run
   Compiling borrows v0.1.0 (/home/learner/lab/borrows)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.11s
     Running `target/debug/borrows`
from the thread: [1, 2, 3]
```

- The closure is `move`, so `moved` goes into the new thread, and only that thread can reach it. `borrow_mut` and `into_inner` run there, and `join` brings the `Vec` back.
- `RefCell<T>` is `Send` when `T` is: the docs list `impl<T> Send for RefCell<T>`, where `T: Send`.

Sharing one between threads is another thing. An `Arc`, the `Rc` that can cross threads, of a `RefCell<i32>`:

```console runnable
$ cat src/main.rs
use std::cell::RefCell;
use std::sync::Arc;
use std::thread;

fn main() {
    let shared = Arc::new(RefCell::new(0));
    let for_thread = Arc::clone(&shared);
    let handle = thread::spawn(move || {
        *for_thread.borrow_mut() += 1;
    });
    handle.join().unwrap();
    println!("{}", shared.borrow());
}
$ cargo build
   Compiling borrows v0.1.0 (/home/learner/lab/borrows)
error[E0277]: `RefCell<i32>` cannot be shared between threads safely
   --> src/main.rs:8:32
    |
  8 |       let handle = thread::spawn(move || {
    |  __________________-------------_^
    | |                  |
    | |                  required by a bound introduced by this call
  9 | |         *for_thread.borrow_mut() += 1;
 10 | |     });
    | |_____^ `RefCell<i32>` cannot be shared between threads safely
    |
    = help: the trait `Sync` is not implemented for `RefCell<i32>`
    = note: if you want to do aliasing and mutation between multiple threads, use `std::sync::RwLock` instead
    = note: required for `Arc<RefCell<i32>>` to implement `Send`
note: required because it's used within this closure
   --> src/main.rs:8:32
    |
  8 |     let handle = thread::spawn(move || {
    |                                ^^^^^^^
note: required by a bound in `spawn`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/thread/functions.rs:128:8
    |
125 | pub fn spawn<F, T>(f: F) -> JoinHandle<T>
    |        ----- required by a bound in this function
...
128 |     F: Send + 'static,
    |        ^^^^ required by this bound in `spawn`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `borrows` (bin "borrows") due to 1 previous error
```

- E0277: "`RefCell<i32>` cannot be shared between threads safely". The Book: "The Sync marker trait indicates that it is safe for the type implementing Sync to be referenced from multiple threads." `RefCell` isn't `Sync`.
- The reason, from the same chapter: "The implementation of borrow checking that RefCell<T> does at runtime is not thread-safe." The counter is a `Cell`, read and then written, in two steps. Two threads that both read `UNUSED` would both write -1, and both get a `RefMut`.
- "required for `Arc<RefCell<i32>>` to implement `Send`": an `Arc<T>` can go to another thread only if `T` is `Sync`, since every thread with a clone of the `Arc` reaches the same `T`.
- `F: Send + 'static` in `spawn`'s signature is the bound it all comes from, as for `Rc` in the last lesson.
- The note names the fix: "if you want to do aliasing and mutation between multiple threads, use `std::sync::RwLock` instead". The std docs: "The corresponding Sync version of RefCell<T> is RwLock<T>." The Book: "Mutex<T> is the thread-safe version of RefCell<T>". Where a `RefCell` panics, they make the thread wait for the other borrow to end. [[concurrency]] uses both.

A `RefCell` checks its borrows, but nothing checks that an `Rc`'s count ever reaches 0. The next lesson builds `Rc`s that point at each other, leaks them, and fixes the leak with `Weak`.

## Check yourself

```quiz
id: cell-string-methods
question: "`let name = Cell::new(String::from(\"Ferris\"));` Which call compiles?"
options:
  - text: "`name.take()`"
    correct: true
  - text: "`name.get()`"
    why: "`get` returns a copy, so it exists only for a `T` that is `Copy`. `String` isn't: E0599."
  - text: "`name.update(|s| s + \"!\")`"
    why: "`update` is in the same `impl` block as `get`, for `T: Copy` only."
explain: "A `Cell` never lends a reference to its value. `take`, `replace`, `set` and `into_inner` move a value in or out, and work for any `T`; `take` needs a `Default` to leave behind."
```

```quiz
id: borrow-while-read
question: "`let r = c.borrow();` and `r` is still alive. Which call panics?"
options:
  - text: "`c.borrow_mut()`"
    correct: true
  - text: "`c.borrow()`"
    why: "Any number of `Ref`s can be out at once: the counter goes from 1 to 2."
  - text: "`c.try_borrow_mut()`"
    why: "It returns `Err(BorrowMutError)` instead of panicking."
explain: "`borrow_mut` needs the counter at `UNUSED`, 0. With one `Ref` out it's 1, and `borrow_mut` panics with `RefCell already borrowed`."
```

```quiz
id: debug-while-written
question: "A `RefMut` from `names` is alive. What does `println!(\"{names:?}\")` do?"
options:
  - text: "Prints `RefCell { value: <borrowed> }`"
    correct: true
  - text: "Panics with `RefCell already mutably borrowed`"
    why: "`Debug` for a `RefCell` tries the borrow, and prints `<borrowed>` when it fails."
  - text: "Prints the value as the `RefMut` has changed it so far"
    why: "That would read the value while a `RefMut` is out, the one thing a `RefCell` exists to stop."
explain: "`Debug` uses `try_borrow`: it prints the value when it can get a `Ref`, and `<borrowed>` while a `RefMut` is out."
```

```quiz
id: match-scrutinee-borrow
question: "`match stock.borrow().get(\"pear\") { Some(n) => …, None => { stock.borrow_mut().insert(\"pear\", 5); } }` panics in the `None` arm. Why?"
options:
  - text: "The `Ref` from `borrow()` is a temporary of the scrutinee, and lives until the end of the `match`"
    correct: true
  - text: "`get` returned `None`, and the `None` keeps the map borrowed"
    why: "`None` holds no reference. The `Ref` that `borrow()` returned is what's still alive."
  - text: "`borrow_mut` can't be called inside a `match`"
    why: "It can, once no `Ref` is alive: after `let pears = stock.borrow().get(\"pear\").copied();`, the same `match` on `pears` works."
explain: "A scrutinee's temporaries live to the end of the `match`, in every edition. Take a copy out first, and match on the copy."
```

```quiz
id: if-let-edition
question: "`if let Some(n) = stock.borrow().get(\"pear\") { … } else { stock.borrow_mut().insert(\"pear\", 5); }` In which edition does the `else` block run without a panic?"
options:
  - text: "2024"
    correct: true
  - text: "2021"
    why: "In 2021, the scrutinee's temporaries live to the end of the whole `if let`, as a `match`'s do, so the `Ref` is alive in the `else` block."
  - text: "Both"
    why: "The `borrows` package panicked at that `borrow_mut` once its edition was set to 2021."
explain: "The 2024 edition drops the temporaries of an `if let`'s scrutinee before the `else` block runs."
```

```quiz
id: rc-refcell-layers
question: "In an `Rc<RefCell<Vec<String>>>`, what does each layer give?"
options:
  - text: "The `Rc` gives several owners, and the `RefCell` lets any of them change the `Vec`, one borrow at a time"
    correct: true
  - text: "The `RefCell` gives several owners, and the `Rc` lets them change the `Vec`"
    why: "A `RefCell` has one owner, as a `Box` does. The `Rc` counts owners, and lends only `&`."
  - text: "The `Rc` makes the `Vec` safe to share between threads"
    why: "`Rc` isn't `Send`, and `RefCell` isn't `Sync`: between threads it takes an `Arc` and a `Mutex` or `RwLock`."
explain: "The Book: \"If you have an Rc<T> that holds a RefCell<T>, you can get a value that can have multiple owners and that you can mutate!\""
```

```quiz
id: borrow-clone
question: "`log` is a `RefCell<Vec<String>>`. What does `log.borrow().clone()` return?"
options:
  - text: "A `Vec<String>`, a copy of the log, and the borrow ends with the statement"
    correct: true
  - text: "A second `Ref` to the same `Vec`"
    why: "`Ref` has no `clone` method, so method lookup goes through `Deref` to `Vec`'s `clone`. A second `Ref` is `Ref::clone(&r)`."
explain: "A `clone` method on `Ref` \"would interfere with the widespread use of r.borrow().clone() to clone the contents of a RefCell.\""
```

```quiz
id: refcell-not-sync
question: "Why isn't `RefCell` `Sync`?"
options:
  - text: "Its counter is read and then written, in two steps, so two threads could both find it at 0 and both get a `RefMut`"
    correct: true
  - text: "It can't be moved to another thread"
    why: "It can, when its value can: `RefCell<T>` is `Send` when `T` is. What it can't be is used from two threads at once."
  - text: "Its value is on the heap"
    why: "A `RefCell` holds its value in place, as a `Cell` does: `RefCell<u32>` is 16 bytes, with the `u32` inside."
explain: "The Book: \"The implementation of borrow checking that RefCell<T> does at runtime is not thread-safe.\" `RwLock` and `Mutex` keep the same rules between threads, and make a thread wait instead of panicking."
```

```command
id: rerun-lib-tests
question: "The mock's test failed, and the last line says to pass `--lib` to rerun it. Run only the library's own tests."
accept: [cargo test --lib]
pattern: '^cargo test( -q| --quiet)? --lib( -q| --quiet)?$'
placeholder: cargo test …
```
## Practice

```task
id: shared-budget
title: A budget every client can spend
goal: |
  `~/lab/crates/budget` counts the calls a program makes to a paid API that allows only so many an hour. Every part of the program that calls the API holds a `&Budget`, all at the same time, and the methods that change the budget take `&mut self`, so none of those parts can spend. Change `Budget` so that every method takes `&self` and does what its comment says:

  - `try_spend(cost)` spends `cost` calls if that many are left, and returns `true`. Otherwise it spends nothing, counts the request as refused, and returns `false`
  - `remaining()` and `refused()` read the budget
  - `reset()` starts a new period, with nothing used and nothing refused, and returns how many calls the old period used
hints:
  - "Put `used` and `refused` in `Cell<u32>`s, made with `Cell::new(0)`. `limit` never changes, and stays a plain `u32`."
  - "`self.used.set(self.used.get() + cost)` adds to a `Cell<u32>` through `&self`."
  - "`cost > self.remaining()` can't overflow. `self.used.get() + cost > self.limit` can, when `cost` is close to `u32::MAX`, and a test build panics on overflow."
  - "`self.used.take()` returns what was used and leaves 0 in its place."
folder: /home/learner/lab/crates/budget
setup: |
  @include shared/refcell.sh
checks:
  - name: budget passes the tests
    run: |
      sy-test /home/learner/lab/crates/budget <<'RS'
      use budget::Budget;

      struct Client<'a> {
          budget: &'a Budget,
      }

      #[test]
      fn clients_share_one_budget() {
          let budget = Budget::new(10);
          let search = Client { budget: &budget };
          let upload = Client { budget: &budget };
          assert!(search.budget.try_spend(4));
          assert!(upload.budget.try_spend(5));
          assert_eq!(budget.remaining(), 1);
          assert!(!search.budget.try_spend(2), "only 1 call is left");
          assert!(upload.budget.try_spend(1));
          assert_eq!(budget.remaining(), 0);
      }

      #[test]
      fn a_refused_request_spends_nothing() {
          let budget = Budget::new(3);
          assert!(!budget.try_spend(4));
          assert_eq!(budget.remaining(), 3);
          assert!(budget.try_spend(3));
          assert!(!budget.try_spend(1));
          assert_eq!(budget.refused(), 2);
          assert!(!budget.try_spend(u32::MAX), "a huge request is refused, not an overflow");
          assert_eq!(budget.refused(), 3);
      }

      #[test]
      fn reset_starts_a_new_period() {
          let budget = Budget::new(10);
          let client = Client { budget: &budget };
          assert!(client.budget.try_spend(7));
          assert!(!client.budget.try_spend(5));
          assert_eq!(budget.reset(), 7);
          assert_eq!(budget.remaining(), 10);
          assert_eq!(budget.refused(), 0);
          assert_eq!(budget.reset(), 0);
      }

      #[test]
      fn spending_nothing_always_works() {
          let budget = Budget::new(0);
          assert!(budget.try_spend(0));
          assert!(!budget.try_spend(1));
          assert_eq!(budget.remaining(), 0);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/budget
    expect: ok
solution: |
  cd /home/learner/lab/crates/budget
  cat > src/lib.rs <<'RS'
  //! A budget of calls to a paid API, shared by every part of a program that holds a `&Budget`.

  use std::cell::Cell;

  /// How many calls a period allows, and how many it has used and refused so far.
  pub struct Budget {
      limit: u32,
      used: Cell<u32>,
      refused: Cell<u32>,
  }

  impl Budget {
      /// A budget of `limit` calls, none used.
      pub fn new(limit: u32) -> Budget {
          Budget {
              limit,
              used: Cell::new(0),
              refused: Cell::new(0),
          }
      }

      /// Spends `cost` calls if that many are left, and says whether it did. A refused request
      /// spends nothing, and is counted.
      pub fn try_spend(&self, cost: u32) -> bool {
          if cost > self.remaining() {
              self.refused.set(self.refused.get() + 1);
              return false;
          }
          self.used.set(self.used.get() + cost);
          true
      }

      /// How many calls are left in this period.
      pub fn remaining(&self) -> u32 {
          self.limit - self.used.get()
      }

      /// How many requests this period refused.
      pub fn refused(&self) -> u32 {
          self.refused.get()
      }

      /// Starts a new period, with nothing used and nothing refused, and returns how many calls the
      /// old period used.
      pub fn reset(&self) -> u32 {
          self.refused.set(0);
          self.used.take()
      }
  }
  RS
  cargo build
```

```task
id: borrows-that-end
title: Borrows that end in time
goal: |
  `~/lab/crates/inventory` keeps a shop's stock in a `RefCell<HashMap<String, u32>>`, so that every till can change it through a `&Inventory`. It compiles, and three of its methods panic with `RefCell already borrowed` or `RefCell already mutably borrowed` the first time they run. Fix the borrows, and keep what each method does:

  - `add(item, count)` adds to the stock, and logs `added {count} {item}, now {total}`
  - `sell(item, count)` sells if there are enough, logs `sold {count} {item}, now {left}`, and returns `Ok(left)`. With too few it changes nothing, and returns `Err("only {have} {item} in stock")`
  - `restock(below, up_to)` brings every item with fewer than `below` up to `up_to`, adding them in the order of their names, and returns their names in that order
hints:
  - "`cargo test` in the folder shows each panic. Its line is the borrow that failed. The borrow in its way is still alive above it, in the same method or in the one that called it."
  - "In `add`, the `RefMut` in `stock` lives to the end of the method, and `self.count` borrows the same map. A `borrow_mut()` that isn't kept in a variable ends at the end of its statement."
  - "In `sell`, the `Ref` in the `match` scrutinee lives until the end of the `match`. Take the count out first: `let have = self.count(item);`."
  - "In `restock`, the `for` loop holds its `Ref` until the loop ends, and `self.add` borrows mutably. Collect the low items and their counts into a `Vec` first, sort it, then add."
folder: /home/learner/lab/crates/inventory
setup: |
  @include shared/refcell.sh
checks:
  - name: inventory passes the tests
    run: |
      sy-test /home/learner/lab/crates/inventory <<'RS'
      use inventory::Inventory;

      #[test]
      fn adds_and_counts() {
          let shop = Inventory::new();
          assert_eq!(shop.count("pear"), 0);
          shop.add("pear", 3);
          shop.add("pear", 2);
          assert_eq!(shop.count("pear"), 5);
          assert_eq!(shop.log(), ["added 3 pear, now 3", "added 2 pear, now 5"]);
      }

      #[test]
      fn sells_what_is_there() {
          let shop = Inventory::new();
          shop.add("apple", 4);
          assert_eq!(shop.sell("apple", 3), Ok(1));
          assert_eq!(shop.sell("apple", 2), Err(String::from("only 1 apple in stock")));
          assert_eq!(shop.sell("plum", 1), Err(String::from("only 0 plum in stock")));
          assert_eq!(shop.sell("apple", 1), Ok(0));
          assert_eq!(shop.count("apple"), 0);
          assert_eq!(
              shop.log(),
              ["added 4 apple, now 4", "sold 3 apple, now 1", "sold 1 apple, now 0"]
          );
      }

      #[test]
      fn restocks_the_low_items_by_name() {
          let shop = Inventory::new();
          let start = [
              ("pear", 1),
              ("apple", 9),
              ("fig", 0),
              ("lime", 4),
              ("date", 2),
              ("kiwi", 3),
              ("plum", 5),
          ];
          for (item, count) in start {
              shop.add(item, count);
          }
          assert_eq!(shop.restock(5, 8), ["date", "fig", "kiwi", "lime", "pear"]);
          for item in ["date", "fig", "kiwi", "lime", "pear"] {
              assert_eq!(shop.count(item), 8, "{item}");
          }
          assert_eq!(shop.count("apple"), 9);
          assert_eq!(shop.count("plum"), 5, "plum isn't below 5");
          assert_eq!(
              &shop.log()[7..],
              [
                  "added 6 date, now 8",
                  "added 8 fig, now 8",
                  "added 5 kiwi, now 8",
                  "added 4 lime, now 8",
                  "added 7 pear, now 8",
              ]
          );
          assert!(shop.restock(5, 8).is_empty());
      }

      #[test]
      fn tills_share_one_inventory() {
          struct Till<'a> {
              shop: &'a Inventory,
          }
          let shop = Inventory::new();
          let front = Till { shop: &shop };
          let back = Till { shop: &shop };
          front.shop.add("tea", 2);
          assert_eq!(back.shop.sell("tea", 2), Ok(0));
          assert_eq!(front.shop.sell("tea", 1), Err(String::from("only 0 tea in stock")));
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/inventory
    expect: ok
solution: |
  cd /home/learner/lab/crates/inventory
  cat > src/lib.rs <<'RS'
  //! Stock levels for a shop, shared by every till that holds a `&Inventory`.

  use std::cell::RefCell;
  use std::collections::HashMap;

  /// Items and how many of each are in stock, with a log of every change.
  #[derive(Default)]
  pub struct Inventory {
      stock: RefCell<HashMap<String, u32>>,
      log: RefCell<Vec<String>>,
  }

  impl Inventory {
      /// An empty inventory.
      pub fn new() -> Inventory {
          Inventory::default()
      }

      /// How many of `item` are in stock: 0 for an item never added.
      pub fn count(&self, item: &str) -> u32 {
          self.stock.borrow().get(item).copied().unwrap_or(0)
      }

      /// Adds `count` of `item`, and logs `added {count} {item}, now {total}`.
      pub fn add(&self, item: &str, count: u32) {
          *self.stock.borrow_mut().entry(item.to_string()).or_insert(0) += count;
          let now = self.count(item);
          self.log
              .borrow_mut()
              .push(format!("added {count} {item}, now {now}"));
      }

      /// Sells `count` of `item`, logs `sold {count} {item}, now {left}`, and returns how many are
      /// left. With fewer than `count` in stock it sells nothing, and returns an error.
      pub fn sell(&self, item: &str, count: u32) -> Result<u32, String> {
          let have = self.count(item);
          if have < count {
              return Err(format!("only {have} {item} in stock"));
          }
          self.stock
              .borrow_mut()
              .insert(item.to_string(), have - count);
          let now = self.count(item);
          self.log
              .borrow_mut()
              .push(format!("sold {count} {item}, now {now}"));
          Ok(now)
      }

      /// Brings every item with fewer than `below` in stock up to `up_to`, which is at least
      /// `below`, adding them in the order of their names, and returns their names in that order.
      pub fn restock(&self, below: u32, up_to: u32) -> Vec<String> {
          let mut low: Vec<(String, u32)> = self
              .stock
              .borrow()
              .iter()
              .filter(|&(_, &n)| n < below)
              .map(|(item, &n)| (item.clone(), n))
              .collect();
          low.sort();
          for (item, n) in &low {
              self.add(item, up_to - n);
          }
          low.into_iter().map(|(item, _)| item).collect()
      }

      /// The log, oldest first.
      pub fn log(&self) -> Vec<String> {
          self.log.borrow().clone()
      }
  }
  RS
  cargo build
```

```task
id: chat-rooms
title: Users in many rooms
goal: |
  `~/lab/crates/rooms` is the core of a chat program. A user can be in several rooms, so a user is a `Member`, an `Rc<RefCell<User>>`: each room holds an `Rc` of the user, and a message posted in any room goes into the user's one inbox. Write `Room`'s four methods:

  - `join(member)` adds the user, unless that user is in the room already. Two users with the same name are two members
  - `leave(member)` takes the user out, and says whether they were in the room
  - `post(from, text)` delivers `{room}: {sender}: {text}` to the inbox of every member but the sender, and returns how many got it. A post from someone who isn't a member delivers nothing, and returns 0
  - `members()` returns the members' names, in the order they joined
hints:
  - "`Rc::ptr_eq(a, b)` says whether two `Rc`s point to the same user. Comparing names would make the two users named \"ann\" in the tests one person."
  - "`join` keeps `Rc::clone(member)`: the room becomes one more owner of the user."
  - "In `post`, skip the sender before you borrow a member mutably. A `from.borrow()` that is still alive when the loop reaches the sender makes that `borrow_mut` panic with `RefCell already borrowed`. Build the message, with the sender's name in it, before the loop."
  - "`Vec::retain` keeps the elements its closure returns `true` for. Compare the length before and after."
folder: /home/learner/lab/crates/rooms
setup: |
  @include shared/refcell.sh
checks:
  - name: rooms passes the tests
    run: |
      sy-test /home/learner/lab/crates/rooms <<'RS'
      use rooms::{user, Room};
      use std::rc::Rc;

      #[test]
      fn delivers_to_everyone_but_the_sender() {
          let ann = user("ann");
          let bob = user("bob");
          let cy = user("cy");
          let mut general = Room::new("general");
          general.join(&ann);
          general.join(&bob);
          general.join(&cy);
          assert_eq!(general.post(&ann, "hi"), 2);
          assert!(ann.borrow().inbox.is_empty(), "the sender gets no copy");
          assert_eq!(bob.borrow().inbox, ["general: ann: hi"]);
          assert_eq!(cy.borrow().inbox, ["general: ann: hi"]);
      }

      #[test]
      fn one_user_in_two_rooms() {
          let ann = user("ann");
          let bob = user("bob");
          let mut general = Room::new("general");
          let mut rust = Room::new("rust");
          for room in [&mut general, &mut rust] {
              room.join(&ann);
              room.join(&bob);
          }
          general.post(&bob, "lunch?");
          rust.post(&bob, "Rc or Arc?");
          assert_eq!(ann.borrow().inbox, ["general: bob: lunch?", "rust: bob: Rc or Arc?"]);
          assert_eq!(Rc::strong_count(&ann), 3, "the test's Rc, and one in each room");
      }

      #[test]
      fn joins_once_by_user_not_by_name() {
          let ann = user("ann");
          let other_ann = user("ann");
          let mut general = Room::new("general");
          general.join(&ann);
          general.join(&ann);
          general.join(&other_ann);
          assert_eq!(general.members(), ["ann", "ann"]);
          assert_eq!(Rc::strong_count(&ann), 2);
          assert_eq!(general.post(&ann, "twins?"), 1);
          assert_eq!(other_ann.borrow().inbox, ["general: ann: twins?"]);
      }

      #[test]
      fn leaves_and_stops_posting() {
          let ann = user("ann");
          let bob = user("bob");
          let mut general = Room::new("general");
          general.join(&ann);
          general.join(&bob);
          assert!(general.leave(&ann));
          assert!(!general.leave(&ann), "ann has left already");
          assert_eq!(Rc::strong_count(&ann), 1, "the room let go of ann");
          assert_eq!(general.post(&ann, "still here?"), 0);
          assert!(bob.borrow().inbox.is_empty());
          assert_eq!(general.post(&bob, "bye"), 0);
          assert!(ann.borrow().inbox.is_empty());
          assert_eq!(general.members(), ["bob"]);
      }

      #[test]
      fn a_new_name_shows_everywhere() {
          let ann = user("ann");
          let bob = user("bob");
          let mut general = Room::new("general");
          general.join(&ann);
          general.join(&bob);
          ann.borrow_mut().name = String::from("anna");
          assert_eq!(general.members(), ["anna", "bob"]);
          general.post(&ann, "new name");
          assert_eq!(bob.borrow().inbox, ["general: anna: new name"]);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/rooms
    expect: ok
solution: |
  cd /home/learner/lab/crates/rooms
  cat > src/lib.rs <<'RS'
  //! Chat rooms whose members are users shared between rooms.

  use std::cell::RefCell;
  use std::rc::Rc;

  /// A user, shared by every room they are in.
  pub type Member = Rc<RefCell<User>>;

  /// A user's name, and the messages delivered to them.
  pub struct User {
      pub name: String,
      pub inbox: Vec<String>,
  }

  /// A new user named `name`, with an empty inbox.
  pub fn user(name: &str) -> Member {
      Rc::new(RefCell::new(User {
          name: name.to_string(),
          inbox: Vec::new(),
      }))
  }

  /// A room, and its members in the order they joined.
  pub struct Room {
      name: String,
      members: Vec<Member>,
  }

  impl Room {
      /// An empty room named `name`.
      pub fn new(name: &str) -> Room {
          Room {
              name: name.to_string(),
              members: Vec::new(),
          }
      }

      /// Adds `member` to the room, unless that user is in it already.
      pub fn join(&mut self, member: &Member) {
          if !self.has(member) {
              self.members.push(Rc::clone(member));
          }
      }

      /// Takes `member` out of the room, and says whether they were in it.
      pub fn leave(&mut self, member: &Member) -> bool {
          let before = self.members.len();
          self.members.retain(|m| !Rc::ptr_eq(m, member));
          self.members.len() < before
      }

      /// Delivers `{room}: {sender}: {text}` to every member but the sender, and returns how many
      /// got it. A post from a user who isn't a member delivers nothing.
      pub fn post(&self, from: &Member, text: &str) -> usize {
          if !self.has(from) {
              return 0;
          }
          let message = format!("{}: {}: {text}", self.name, from.borrow().name);
          let mut delivered = 0;
          for member in &self.members {
              if !Rc::ptr_eq(member, from) {
                  member.borrow_mut().inbox.push(message.clone());
                  delivered += 1;
              }
          }
          delivered
      }

      /// The members' names, in the order they joined.
      pub fn members(&self) -> Vec<String> {
          self.members
              .iter()
              .map(|m| m.borrow().name.clone())
              .collect()
      }

      fn has(&self, member: &Member) -> bool {
          self.members.iter().any(|m| Rc::ptr_eq(m, member))
      }
  }
  RS
  cargo build
```
