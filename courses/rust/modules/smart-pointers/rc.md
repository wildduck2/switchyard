---
id: rc
title: "Rc<T>"
summary: "A `Box` has one owner. `Rc` lets several parts of a program own one value, and frees it when the last of them is done with it. This lesson shares one list between two others, watches the count rise with each `Rc::clone` and fall with each drop, and reads in the standard library's source what `Rc::new` allocates. It tells a clone of the pointer from a clone of the value, passes an `Rc` to functions that read it and to functions that keep it, and uses `get_mut`, `make_mut` and `try_unwrap` to change a shared value or take it back. It ends with the E0277 for an `Rc` sent to another thread, and `Arc`, which can go."
minutes: 45
objectives:
  - "Share one value between owners with `Rc::new` and `Rc::clone`, and fix E0382 on a moved `Rc`"
  - "Read `Rc::strong_count`, and say what raises and lowers it"
  - "Say what `Rc::new` allocates, from the standard library's source"
  - "Tell a clone of the pointer from a clone of the value, and pass an `Rc` to a function that reads it and to one that keeps it"
  - "Change a shared value with `get_mut` and `make_mut`, and take it back with `try_unwrap`, `into_inner` and `unwrap_or_clone`"
  - "Read the E0277 for an `Rc` moved into a thread, and say why `Rc` isn't `Send`"
sources:
  - title: The Rust Programming Language, Rc<T>, the Reference Counted Smart Pointer
    url: https://doc.rust-lang.org/book/ch15-04-rc.html
  - title: The standard library, module std::rc
    url: https://doc.rust-lang.org/std/rc/index.html
  - title: The standard library, Rc
    url: https://doc.rust-lang.org/std/rc/struct.Rc.html
  - title: The standard library, Send
    url: https://doc.rust-lang.org/std/marker/trait.Send.html
  - title: The Rust Programming Language, Extensible Concurrency with Send and Sync
    url: https://doc.rust-lang.org/book/ch16-04-extensible-concurrency-sync-and-send.html
  - title: Rust API Guidelines, Flexibility
    url: https://rust-lang.github.io/api-guidelines/flexibility.html
  - title: Clippy lints
    url: https://rust-lang.github.io/rust-clippy/stable/index.html
resources:
  - title: Rust by Example, Rc
    url: https://doc.rust-lang.org/rust-by-example/std/rc.html
    kind: guide
    note: "An `Rc<String>` cloned in an inner scope, with the count printed as it rises and falls, and `==` comparing two `Rc`s by their values."
  - title: The standard library, Arc
    url: https://doc.rust-lang.org/std/sync/struct.Arc.html
    kind: reference
    note: "`Rc`'s thread-safe twin: the same associated functions, `strong_count`, `get_mut`, `make_mut`, `try_unwrap`, with counts changed by atomic operations."
  - title: Learning Rust With Entirely Too Many Linked Lists, A Persistent Singly-Linked Stack
    url: https://rust-unofficial.github.io/too-many-lists/third.html
    kind: guide
    note: "An immutable list whose versions share their nodes through `Rc`: `prepend`, `tail` and `head`, an iterator, and a `Drop` that stops at the first node another list still holds."
---

## Two lists, one tail

Every value so far had one owner, the rule from [[ownership]]. The Book: "In the majority of cases, ownership is clear: You know exactly which variable owns a given value. However, there are cases when a single value might have multiple owners." Its example is a graph, where "multiple edges might point to the same node, and that node is conceptually owned by all of the edges that point to it."

The `List` from the `Box` lesson can't do that. The Book tries two lists, `b` and `c`, that both continue with a third, `a`, in a package named `shared-list`:

```console runnable
$ cargo new shared-list
    Creating binary (application) `shared-list` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
enum List {
    Cons(i32, Box<List>),
    Nil,
}

use crate::List::{Cons, Nil};

fn main() {
    let a = Cons(5, Box::new(Cons(10, Box::new(Nil))));
    let b = Cons(3, Box::new(a));
    let c = Cons(4, Box::new(a));
}
$ cargo run
   Compiling shared-list v0.1.0 (/home/learner/lab/shared-list)
error[E0382]: use of moved value: `a`
  --> src/main.rs:11:30
   |
 9 |     let a = Cons(5, Box::new(Cons(10, Box::new(Nil))));
   |         - move occurs because `a` has type `List`, which does not implement the `Copy` trait
10 |     let b = Cons(3, Box::new(a));
   |                              - value moved here
11 |     let c = Cons(4, Box::new(a));
   |                              ^ value used here after move
   |
note: if `List` implemented `Clone`, you could clone the value
  --> src/main.rs:1:1
   |
 1 | enum List {
   | ^^^^^^^^^ consider implementing `Clone` for this type
...
10 |     let b = Cons(3, Box::new(a));
   |                              - you could clone this value

warning: unused variable: `b`
  --> src/main.rs:10:9
   |
10 |     let b = Cons(3, Box::new(a));
   |         ^ help: if this is intentional, prefix it with an underscore: `_b`
   |
   = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: unused variable: `c`
  --> src/main.rs:11:9
   |
11 |     let c = Cons(4, Box::new(a));
   |         ^ help: if this is intentional, prefix it with an underscore: `_c`

For more information about this error, try `rustc --explain E0382`.
warning: `shared-list` (bin "shared-list") generated 2 warnings
error: could not compile `shared-list` (bin "shared-list") due to 1 previous error; 2 warnings emitted
```

- E0382, as in [[ownership]]: `Box::new(a)` moves `a` into `b`'s box, and nothing is left for `c`'s.
- The note offers `Clone`. That compiles, and gives `c` a copy of `a`, two lists holding 5 and 10, not one list shared.
- The Book: "We could change the definition of Cons to hold references instead, but then we would have to specify lifetime parameters." References work only while something else owns `a` and outlives both lists.

The Book: "You have to enable multiple ownership explicitly by using the Rust type Rc<T>, which is an abbreviation for reference counting." `Rc` lives in `std::rc` and isn't in the prelude. The same two lines with an `Rc<List>` in `Cons`, and `a` passed as it is:

```console runnable
$ cat src/main.rs
enum List {
    Cons(i32, Rc<List>),
    Nil,
}

use crate::List::{Cons, Nil};
use std::rc::Rc;

fn main() {
    let a = Rc::new(Cons(5, Rc::new(Cons(10, Rc::new(Nil)))));
    let b = Cons(3, a);
    let c = Cons(4, a);
}
$ cargo build
   Compiling shared-list v0.1.0 (/home/learner/lab/shared-list)
error[E0382]: the type `Rc` does not implement `Copy`
  --> src/main.rs:12:21
   |
10 |     let a = Rc::new(Cons(5, Rc::new(Cons(10, Rc::new(Nil)))));
   |         - this move could be avoided by cloning the original `Rc`, which is inexpensive
11 |     let b = Cons(3, a);
   |                     - value moved here
12 |     let c = Cons(4, a);
   |                     ^ value used here after move
   |
   = note: consider using `Rc::clone`
help: clone the value to increment its reference count
   |
11 |     let b = Cons(3, a.clone());
   |                      ++++++++

warning: unused variable: `b`
  --> src/main.rs:11:9
   |
11 |     let b = Cons(3, a);
   |         ^ help: if this is intentional, prefix it with an underscore: `_b`
   |
   = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: unused variable: `c`
  --> src/main.rs:12:9
   |
12 |     let c = Cons(4, a);
   |         ^ help: if this is intentional, prefix it with an underscore: `_c`

For more information about this error, try `rustc --explain E0382`.
warning: `shared-list` (bin "shared-list") generated 2 warnings
error: could not compile `shared-list` (bin "shared-list") due to 1 previous error; 2 warnings emitted
```

- Still E0382, in other words. `a` is an `Rc<List>`, and passing it to `Cons` moves it, like any value that isn't `Copy`.
- The title, "the type `Rc` does not implement `Copy`", the label under `a`, "this move could be avoided by cloning the original `Rc`, which is inexpensive", and the note, "consider using `Rc::clone`", are written on `Rc` itself in the standard library, as the next section shows. "inexpensive" is the point: cloning an `Rc` copies a pointer.
- The help clones with `a.clone()`, and the note says `Rc::clone`. Both are the same call, and a later section is about which to write.

The Book's version, with the count printed as it changes:

```console runnable
$ cat src/main.rs
enum List {
    Cons(i32, Rc<List>),
    Nil,
}

use crate::List::{Cons, Nil};
use std::rc::Rc;

fn main() {
    let a = Rc::new(Cons(5, Rc::new(Cons(10, Rc::new(Nil)))));
    println!("count after creating a = {}", Rc::strong_count(&a));
    let b = Cons(3, Rc::clone(&a));
    println!("count after creating b = {}", Rc::strong_count(&a));
    {
        let c = Cons(4, Rc::clone(&a));
        println!("count after creating c = {}", Rc::strong_count(&a));
    }
    println!("count after c goes out of scope = {}", Rc::strong_count(&a));
}
$ cargo run
   Compiling shared-list v0.1.0 (/home/learner/lab/shared-list)
warning: unused variable: `b`
  --> src/main.rs:12:9
   |
12 |     let b = Cons(3, Rc::clone(&a));
   |         ^ help: if this is intentional, prefix it with an underscore: `_b`
   |
   = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: unused variable: `c`
  --> src/main.rs:15:13
   |
15 |         let c = Cons(4, Rc::clone(&a));
   |             ^ help: if this is intentional, prefix it with an underscore: `_c`

warning: fields `0` and `1` are never read
 --> src/main.rs:2:10
  |
2 |     Cons(i32, Rc<List>),
  |     ---- ^^^  ^^^^^^^^
  |     |
  |     fields in this variant
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default
help: consider changing the fields to be of unit type to suppress this warning while preserving the field numbering, or remove the fields
  |
2 -     Cons(i32, Rc<List>),
2 +     Cons((), ()),
  |

warning: `shared-list` (bin "shared-list") generated 3 warnings (run `cargo fix --bin "shared-list" -p shared-list` to apply 2 suggestions)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.12s
     Running `target/debug/shared-list`
count after creating a = 1
count after creating b = 2
count after creating c = 3
count after c goes out of scope = 2
```

- `Rc::new(Cons(5, …))` puts the list on the heap with a count of 1, and `a` points to it.
- `Rc::clone(&a)` makes a second pointer to the same list and adds 1 to the count: 2 after `b`, 3 after `c`. Nothing in the list is copied.
- `Rc::strong_count(&a)` reads the count. It's named for strong pointers because there are weak ones too: the "Reference cycles" lesson's `Weak`.
- `c` goes out of scope at the inner `}`, and its `Rc` is dropped, which takes 1 away: 2. The Book: "We don't have to call a function to decrease the reference count like we have to call Rc::clone to increase the reference count: The implementation of the Drop trait decreases the reference count automatically when an Rc<T> value goes out of scope."
- The warnings are about what this program never reads: `b`, `c`, and the two fields of `Cons`. Only the counts matter here.

The Book: "What we can't see in this example is that when b and then a go out of scope at the end of main, the count is 0, and the Rc<List> is cleaned up completely."

```diagram rc-counts
Listing 15-19 while `c` exists: `a`, `b` and `c` all point to one allocation, whose strong count is 3.
```

When to reach for it: "We use the Rc<T> type when we want to allocate some data on the heap for multiple parts of our program to read and we can't determine at compile time which part will finish using the data last." When one part is known to finish last, it should own the value and lend references to the rest.

## What `Rc::new` allocates

The toolchain in the sandbox carries the standard library's source, which [[generics-and-traits]] searched with `grep`. `RC` keeps the path to `Rc`'s file for the commands after it:

```console runnable
$ RC=$(rustc --print sysroot)/lib/rustlib/src/rust/library/alloc/src/rc.rs
$ grep -n -B 6 -A 4 '^struct RcInner' "$RC"
279-// This is repr(C) to future-proof against possible field-reordering, which
280-// would interfere with otherwise safe [into|from]_raw() of transmutable
281-// inner types.
282-// repr(align(2)) (forcing alignment to at least 2) is required because usize
283-// has 1-byte alignment on AVR.
284-#[repr(C, align(2))]
285:struct RcInner<T: ?Sized> {
286-    strong: Cell<usize>,
287-    weak: Cell<usize>,
288-    value: T,
289-}
$ grep -n -A 11 'pub fn new(value: T) -> Rc<T>' "$RC"
423:    pub fn new(value: T) -> Rc<T> {
424-        // There is an implicit weak pointer owned by all the strong
425-        // pointers, which ensures that the weak destructor never frees
426-        // the allocation while the strong destructor is running, even
427-        // if the weak pointer is stored inside the strong one.
428-        unsafe {
429-            Self::from_inner(
430-                Box::leak(Box::new(RcInner { strong: Cell::new(1), weak: Cell::new(1), value }))
431-                    .into(),
432-            )
433-        }
434-    }
$ grep -n -A 1 'pub fn weak_count(this: &Self)' "$RC"
1796:    pub fn weak_count(this: &Self) -> usize {
1797-        this.inner().weak() - 1
$ grep -n -A 4 'diagnostic::on_move' "$RC"
318:#[diagnostic::on_move(
319-    message = "the type `{Self}` does not implement `Copy`",
320-    label = "this move could be avoided by cloning the original `{Self}`, which is inexpensive",
321-    note = "consider using `Rc::clone`"
322-)]
```

- `RcInner` is what `Rc::new` allocates: the strong count, the weak count, then the value. `#[repr(C)]` lays the fields out in the order they are written, so the counts always come first: the comment calls it "future-proof against possible field-reordering". `align(2)` is for AVR, a family of 8-bit microcontrollers, and changes nothing on this machine.
- The counts are `Cell<usize>`: numbers that can change through a shared reference, which is all an `Rc` has. `Cell` is the next lesson's.
- `Rc::new` builds an `RcInner` with both counts at 1, puts it in a `Box`, and keeps the pointer: `Box::leak` gives up the box's ownership, so the box never frees it. The `Rc` frees it itself, in its `Drop`, once the counts allow.
- Why `weak` starts at 1 with no `Weak` pointer anywhere: "There is an implicit weak pointer owned by all the strong pointers". `weak_count` takes it away again, `this.inner().weak() - 1`, and reports the real `Weak` pointers only.
- `diagnostic::on_move` is the attribute behind the last section's E0382. `{Self}` became `Rc` in the message.

The sizes, with a struct that has `RcInner`'s fields in its order, since `RcInner` itself is private:

```console runnable
$ cat src/main.rs
use std::cell::Cell;
use std::mem::size_of;
use std::rc::Rc;

// the fields of the standard library's RcInner<i32>, which is private, in the same order
#[allow(dead_code)]
#[repr(C)]
struct LikeRcInner {
    strong: Cell<usize>,
    weak: Cell<usize>,
    value: i32,
}

fn main() {
    println!("Rc<i32>:         {}", size_of::<Rc<i32>>());
    println!("Option<Rc<i32>>: {}", size_of::<Option<Rc<i32>>>());
    println!("Rc<str>:         {}", size_of::<Rc<str>>());
    println!("Rc<[i32]>:       {}", size_of::<Rc<[i32]>>());
    println!("LikeRcInner:     {}", size_of::<LikeRcInner>());
    let five = Rc::new(5);
    println!(
        "strong_count {}, weak_count {}",
        Rc::strong_count(&five),
        Rc::weak_count(&five)
    );
}
$ cargo run -q
Rc<i32>:         8
Option<Rc<i32>>: 8
Rc<str>:         16
Rc<[i32]>:       16
LikeRcInner:     24
strong_count 1, weak_count 0
```

- An `Rc<i32>` is 8 bytes, one pointer, like a `Box<i32>`. `Option<Rc<i32>>` is 8 too: an `Rc`'s pointer is never null, so `None` is stored as null, as `Option<Box<ListNode>>` was in the `Box` lesson.
- `Rc<str>` and `Rc<[i32]>` are 16: a pointer and a length, as for `Box<str>`.
- `LikeRcInner` is 24 bytes for an `i32`: 8 for each count, 4 for the value, and 4 of padding, so that the size is a multiple of 8. `Rc::new(5)` allocates 24 bytes where `Box::new(5)` allocates 4.
- `strong_count 1, weak_count 0`: the 1 in `weak` isn't counted.

## The last owner

The std docs' example: gadgets that all point to the person who owns them. Here with `Drop` on `Owner`, to see when it goes, and the count printed:

```console runnable
$ cat src/main.rs
use std::rc::Rc;

struct Owner {
    name: String,
}

impl Drop for Owner {
    fn drop(&mut self) {
        println!("drop owner {}", self.name);
    }
}

struct Gadget {
    id: i32,
    owner: Rc<Owner>,
}

fn main() {
    let gadget_owner = Rc::new(Owner {
        name: "Gadget Man".to_string(),
    });
    let gadget1 = Gadget {
        id: 1,
        owner: Rc::clone(&gadget_owner),
    };
    let gadget2 = Gadget {
        id: 2,
        owner: Rc::clone(&gadget_owner),
    };
    println!("owners: {}", Rc::strong_count(&gadget_owner));
    drop(gadget_owner);
    println!("owners: {}", Rc::strong_count(&gadget1.owner));
    println!("Gadget {} owned by {}", gadget1.id, gadget1.owner.name);
    println!("Gadget {} owned by {}", gadget2.id, gadget2.owner.name);
    drop(gadget1);
    println!("owners: {}", Rc::strong_count(&gadget2.owner));
    println!("end of main");
}
$ cargo run -q
owners: 3
owners: 2
Gadget 1 owned by Gadget Man
Gadget 2 owned by Gadget Man
owners: 1
end of main
drop owner Gadget Man
```

- Three owners: `gadget_owner` and the two gadgets' `owner` fields.
- `drop(gadget_owner)` drops one `Rc<Owner>`, and the count goes from 3 to 2. The gadgets still read `owner.name`. The docs: "This is because we've only dropped a single Rc<Owner>, not the Owner it points to."
- `gadget1.owner.name` reads through the `Rc`: "The field projection gadget1.owner.name works because Rc<Owner> automatically dereferences to Owner."
- `drop(gadget1)` drops a gadget, and its drop glue drops its `owner` field: 1.
- `gadget2` is dropped when `main` ends, the count reaches 0, and the `Owner` goes with it: `drop owner Gadget Man` comes after `end of main`. `Rc`'s `drop`: "This will decrement the strong reference count. If the strong reference count reaches zero then the only other references (if any) are Weak, so we drop the inner value."

Which `Rc` frees the `Owner` is decided while the program runs: whichever is dropped last. That is what the borrow checker can't know, and why the count exists.

## `Rc::clone`, not `.clone()`

The Book: "We could have called a.clone() rather than Rc::clone(&a), but Rust's convention is to use Rc::clone in this case. The implementation of Rc::clone doesn't make a deep copy of all the data like most types' implementations of clone do."

```console runnable
$ cat src/main.rs
use std::rc::Rc;

fn main() {
    let a = Rc::new(String::from("shared"));
    let b = a.clone();
    let c = Rc::clone(&a);
    let copy: String = (*a).clone();
    println!("count {}, copy {copy}", Rc::strong_count(&a));
    println!("{b} {c}");
}
$ cargo run -q
count 3, copy shared
shared shared
$ cargo clippy -q -- -W clippy::clone_on_ref_ptr
warning: using `.clone()` on a ref-counted pointer
 --> src/main.rs:5:13
  |
5 |     let b = a.clone();
  |             ^^^^^^^^^ help: try: `std::rc::Rc::<std::string::String>::clone(&a)`
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#clone_on_ref_ptr
  = note: requested on the command line with `-W clippy::clone-on-ref-ptr`
```

- `a.clone()` and `Rc::clone(&a)` are the same call. A method call looks for the method on the type it's called on, `Rc<String>`, before following `Deref`, and `Rc` implements `Clone`. So `b` and `c` are two more pointers: count 3.
- `(*a).clone()` follows the pointer first, so it clones the `String`: `copy` is a string of its own, and the count doesn't move.
- Clippy's `clone_on_ref_ptr` flags `a.clone()` and writes out the fix with full paths. Its reason: "Calling .clone() on an Rc, Arc, or Weak can obscure the fact that only the pointer is being cloned, not the underlying data." The lint is in the `restriction` group, off unless asked for: `-W clippy::clone_on_ref_ptr` asks for it once, as here, and `#![warn(clippy::clone_on_ref_ptr)]` at the top of `main.rs` or `lib.rs` for every Clippy run on the crate.

The std docs: "The Rc::clone(&from) syntax is the most idiomatic because it conveys more explicitly the meaning of the code." The Book adds why it pays: "When looking for performance problems in the code, we only need to consider the deep-copy clones and can disregard calls to Rc::clone."

## Reading through an `Rc`

`Rc<T>` implements `Deref` with `Target = T`, so the last lesson's deref coercion and method lookup work through it, and an `Rc` can hold a type without a known size, as a `Box` can:

```console runnable
$ cat src/main.rs
use std::rc::Rc;

fn shout(text: &str) -> String {
    text.to_uppercase()
}

fn main() {
    let a: Rc<str> = Rc::from("statue");
    let b = Rc::clone(&a);
    let c: Rc<str> = Rc::from(String::from("statue"));
    println!("{a}: {} bytes, {}", a.len(), shout(&a));
    println!("a == b: {}, ptr_eq: {}", a == b, Rc::ptr_eq(&a, &b));
    println!("a == c: {}, ptr_eq: {}", a == c, Rc::ptr_eq(&a, &c));
}
$ cargo run -q
statue: 6 bytes, STATUE
a == b: true, ptr_eq: true
a == c: true, ptr_eq: false
```

- `Rc::from("statue")` "Allocates a reference-counted string slice and copies v into it." The `String` version does the same: the bytes are copied into a new allocation, behind the counts. An `Rc<str>` can't grow, and shared text never needs to.
- `a.len()` is `str`'s `len`, found through `Deref`. `shout(&a)` passes a `&Rc<str>` where a `&str` is wanted, and deref coercion turns one into the other.
- `{a}` prints the text: `Rc`'s `Display` shows the value's.
- `==` compares the values: "Two Rcs are equal if their inner values are equal, even if they are stored in different allocation." So `a == c`, though `c` was copied separately.
- `Rc::ptr_eq` compares allocations: it "Returns true if the two Rcs point to the same allocation in a vein similar to ptr::eq." `b` is a clone of `a`, so true; `c` isn't.

`Rc::ptr_eq(&a, &b)`, not `a.ptr_eq(&b)`, because "The inherent methods of Rc are all associated functions, which means that you have to call them as e.g., Rc::get_mut(&mut value) instead of value.get_mut(). This avoids conflicts with methods of the inner type T." Every method call on an `Rc`, like `a.len()`, is the value's; everything about the `Rc` is `Rc::something(&a)`.

## An `Rc` in a signature

The API guidelines, on what a function should take: "If a function requires ownership of an argument, it should take ownership of the argument rather than borrowing and cloning the argument." And "If a function does not require ownership of an argument, it should take a shared or exclusive borrow of the argument rather than taking ownership and dropping the argument." With an `Rc`:

```console runnable
$ cat src/main.rs
use std::rc::Rc;

struct Gadget {
    id: i32,
    owner: Rc<String>,
}

impl Gadget {
    fn new(id: i32, owner: Rc<String>) -> Gadget {
        Gadget { id, owner }
    }
}

fn label(owner: &str) -> String {
    format!("[{owner}]")
}

fn main() {
    let owner = Rc::new(String::from("Gadget Man"));
    println!("{}, count {}", label(&owner), Rc::strong_count(&owner));
    let first = Gadget::new(1, Rc::clone(&owner));
    println!(
        "after new(1, Rc::clone(&owner)): count {}",
        Rc::strong_count(&owner)
    );
    let second = Gadget::new(2, owner);
    println!(
        "after new(2, owner): count {}",
        Rc::strong_count(&second.owner)
    );
    println!(
        "{} and {} share {}",
        first.id,
        second.id,
        label(&first.owner)
    );
}
$ cargo run -q
[Gadget Man], count 1
after new(1, Rc::clone(&owner)): count 2
after new(2, owner): count 2
1 and 2 share [Gadget Man]
```

- `label` only reads, so it takes `&str`. `label(&owner)` passes a `&Rc<String>`, and deref coercion goes two steps, `Rc<String>` to `String` to `str`. No `Rc` was made, and the count is 1.
- `Gadget::new` keeps a share, so it takes an `Rc<String>`, and its caller decides where that comes from. `Rc::clone(&owner)` makes a new owner for `first`: 2.
- `Gadget::new(2, owner)` hands over `main`'s own `Rc` instead, since `main` is done with it. One owner left `main` and one joined `second`, and the count is still 2.
- Had `new` taken `&Rc<String>` and cloned it inside, the second call would have raised the count to 3, and `owner` would have sat in `main` unused until the end. The caller can't hand over what it has if the function only borrows.

## Changing what an `Rc` holds

The std docs: "Shared references in Rust disallow mutation by default, and Rc is no exception: you cannot generally obtain a mutable reference to something inside an Rc."

```console runnable
$ cat src/main.rs
use std::rc::Rc;

fn main() {
    let mut notes = Rc::new(String::from("buy milk"));
    notes.push_str(", eggs");
    println!("{notes}");
}
$ cargo build
   Compiling shared-list v0.1.0 (/home/learner/lab/shared-list)
warning: variable does not need to be mutable
 --> src/main.rs:4:9
  |
4 |     let mut notes = Rc::new(String::from("buy milk"));
  |         ----^^^^^
  |         |
  |         help: remove this `mut`
  |
  = note: `#[warn(unused_mut)]` (part of `#[warn(unused)]`) on by default

error[E0596]: cannot borrow data in an `Rc` as mutable
 --> src/main.rs:5:5
  |
5 |     notes.push_str(", eggs");
  |     ^^^^^ cannot borrow as mutable
  |
  = help: trait `DerefMut` is required to modify through a dereference, but it is not implemented for `Rc<String>`

For more information about this error, try `rustc --explain E0596`.
warning: `shared-list` (bin "shared-list") generated 1 warning
error: could not compile `shared-list` (bin "shared-list") due to 1 previous error; 1 warning emitted
```

- E0596, "cannot borrow data in an `Rc` as mutable". `push_str` needs a `&mut String`, and an `Rc` lends only `&String`: it implements `Deref` and not `DerefMut`. The help says it: "trait `DerefMut` is required to modify through a dereference, but it is not implemented for `Rc<String>`", the same help the last lesson's `MyBox` got before it implemented `DerefMut`.
- `mut` on the variable doesn't help, and the warning says so. It lets `notes` be given another `Rc`; it can't give `notes` the right to change a `String` that other `Rc`s may be reading.
- The Book: "If Rc<T> allowed you to have multiple mutable references too, you might violate one of the borrowing rules discussed in Chapter 4: Multiple mutable borrows to the same place can cause data races and inconsistencies."

Two associated functions lend a `&mut` when that is safe:

```console runnable
$ cat src/main.rs
use std::rc::Rc;

fn main() {
    let mut notes = Rc::new(String::from("buy milk"));
    match Rc::get_mut(&mut notes) {
        Some(text) => text.push_str(", eggs"),
        None => println!("shared, can't change it"),
    }
    println!("alone: {notes}");

    let snapshot = Rc::clone(&notes);
    println!("get_mut while shared: {:?}", Rc::get_mut(&mut notes));

    Rc::make_mut(&mut notes).push_str(", bread");
    println!("notes:    {notes}, count {}", Rc::strong_count(&notes));
    println!(
        "snapshot: {snapshot}, count {}",
        Rc::strong_count(&snapshot)
    );
    println!("same allocation: {}", Rc::ptr_eq(&notes, &snapshot));

    let before = Rc::as_ptr(&notes);
    Rc::make_mut(&mut notes).push_str(", jam");
    println!(
        "{notes}, moved: {}",
        !std::ptr::eq(before, Rc::as_ptr(&notes))
    );
}
$ cargo run -q
alone: buy milk, eggs
get_mut while shared: None
notes:    buy milk, eggs, bread, count 1
snapshot: buy milk, eggs, count 1
same allocation: false
buy milk, eggs, bread, jam, moved: false
```

- `Rc::get_mut` "Returns a mutable reference into the given Rc, if there are no other Rc or Weak pointers to the same allocation." `notes` was alone, so `Some`, and `push_str` added `, eggs`. It takes `&mut notes`: changing the value needs the `Rc` itself borrowed mutably.
- With `snapshot` sharing the string, `get_mut` "Returns None otherwise, because it is not safe to mutate a shared value."
- `Rc::make_mut` always returns a `&mut`: "If there are other Rc pointers to the same allocation, then make_mut will clone the inner value to a new allocation to ensure unique ownership. This is also referred to as clone-on-write." `notes` got a copy of its own with `, bread` added, `snapshot` kept the old text, and the two counts are 1 each.
- The last `make_mut` finds `notes` alone, so it clones nothing and changes the string where it is. `Rc::as_ptr` gives the address of the value, and it's the same before and after: `moved: false`.

`make_mut` makes the copy that `get_mut` refuses to, so its value has to be one that can be cloned. That makes an `Rc` a cheap snapshot: copy the pointer now, and pay for a copy of the value only if one side changes it while the other still holds it.

## Taking the value back

```console runnable
$ cat src/main.rs
use std::rc::Rc;

fn main() {
    let alone = Rc::new(String::from("one owner"));
    println!("try_unwrap: {:?}", Rc::try_unwrap(alone));

    let first = Rc::new(String::from("two owners"));
    let second = Rc::clone(&first);
    let back = Rc::try_unwrap(first);
    println!("try_unwrap: {back:?}");
    println!(
        "into_inner of the Err: {:?}",
        Rc::into_inner(back.unwrap_err())
    );
    println!("into_inner of the last: {:?}", Rc::into_inner(second));

    let original = Rc::new(String::from("kept"));
    let other = Rc::clone(&original);
    let mut owned = Rc::unwrap_or_clone(original);
    owned.push_str(" and changed");
    println!("{owned}; {other}, count {}", Rc::strong_count(&other));
}
$ cargo run -q
try_unwrap: Ok("one owner")
try_unwrap: Err("two owners")
into_inner of the Err: None
into_inner of the last: Some("two owners")
kept and changed; kept, count 1
```

- `Rc::try_unwrap` "Returns the inner value, if the Rc has exactly one strong reference." `alone` is the only one: `Ok("one owner")`, the `String` moved out, and the allocation is freed.
- With two owners: "Otherwise, an Err is returned with the same Rc that was passed in." `{back:?}` shows `Err("two owners")`, the `Rc` printed as its value.
- `Rc::into_inner` returns an `Option`, and drops the `Rc` when it can't: "Otherwise, None is returned and the Rc is dropped." The `Err`'s `Rc` gives `None` and is dropped, which leaves `second` alone, so `into_inner(second)` returns the string. The docs: "If Rc::into_inner is called on every clone of this Rc, it is guaranteed that exactly one of the calls returns the inner value."
- `Rc::unwrap_or_clone` always returns a value: "If we have the only reference to T then unwrap it. Otherwise, clone T and return the clone." `other` still shares `original`, so it cloned: `owned` changed, and `other` still says `kept`, now its only owner.

## `vec!` and `Rc`

`vec![value; n]` from [[collections]] clones its value to fill the vector. Cloning an `Rc` makes another pointer:

```console runnable
$ cat src/main.rs
use std::rc::Rc;

fn main() {
    let names = vec![Rc::new(String::from("unnamed")); 3];
    println!("count {}", Rc::strong_count(&names[0]));
    println!("one allocation: {}", Rc::ptr_eq(&names[0], &names[2]));
}
$ cargo run -q
count 3
one allocation: true
$ cargo clippy -q
warning: initializing a reference-counted pointer in `vec![elem; len]`
 --> src/main.rs:4:17
  |
4 |     let names = vec![Rc::new(String::from("unnamed")); 3];
  |                 ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |
  = note: each element will point to the same `Rc` instance
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#rc_clone_in_vec_init
  = note: `#[warn(clippy::rc_clone_in_vec_init)]` on by default
help: consider initializing each `Rc` element individually
  |
4 ~     let names = {
5 +         let mut v = Vec::with_capacity(3);
6 +         (0..3).for_each(|_| v.push(Rc::new(..)));
7 +         v
8 ~     };
  |
help: or if this is intentional, consider extracting the `Rc` initialization to a variable
  |
4 ~     let names = {
5 +         let data = Rc::new(..);
6 +         vec![data; 3]
7 ~     };
  |
```

- Three elements, one `String`: count 3, and the first and last element share one allocation.
- Clippy's `rc_clone_in_vec_init` is on by default: "each element will point to the same `Rc` instance". Its first help gives each element an `Rc::new` of its own. The second is for when sharing is what you want: make the `Rc` first and put the variable in `vec!`, which reads as sharing.
- With nothing that can change, sharing one `"unnamed"` costs nothing. It surprises once an `Rc` holds a value that can change, which is the next lesson's.

## One thread only

The std docs: "Rc uses non-atomic reference counting. This means that overhead is very low, but an Rc cannot be sent between threads, and consequently Rc does not implement Send." [[error-handling]] met `thread::spawn` and `Send` when a `Box<dyn Error>` had to cross threads. An `Rc` moved into a thread:

```console runnable
$ cat src/main.rs
use std::rc::Rc;
use std::thread;

fn main() {
    let name = Rc::new(String::from("shared"));
    let for_thread = Rc::clone(&name);
    let handle = thread::spawn(move || {
        println!("in the thread: {for_thread}");
    });
    handle.join().unwrap();
    println!("in main: {name}");
}
$ cargo build
   Compiling shared-list v0.1.0 (/home/learner/lab/shared-list)
error[E0277]: `Rc<String>` cannot be sent between threads safely
   --> src/main.rs:7:32
    |
  7 |       let handle = thread::spawn(move || {
    |                    ------------- ^------
    |                    |             |
    |  __________________|_____________within this `{closure@src/main.rs:7:32: 7:39}`
    | |                  |
    | |                  required by a bound introduced by this call
  8 | |         println!("in the thread: {for_thread}");
  9 | |     });
    | |_____^ `Rc<String>` cannot be sent between threads safely
    |
    = help: within `{closure@src/main.rs:7:32: 7:39}`, the trait `Send` is not implemented for `Rc<String>`
note: required because it's used within this closure
   --> src/main.rs:7:32
    |
  7 |     let handle = thread::spawn(move || {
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
error: could not compile `shared-list` (bin "shared-list") due to 1 previous error
```

- E0277, "`Rc<String>` cannot be sent between threads safely". `move` puts `for_thread` into the closure, and `spawn` runs the closure on another thread, so it requires `F: Send + 'static`, shown in the std's source in the last note.
- "within `{closure@src/main.rs:7:32: 7:39}`, the trait `Send` is not implemented for `Rc<String>`": a closure is `Send` only when everything it captures is. The note "required because it's used within this closure" points at the closure.
- The check is on the type, not the count. Without the clone in `main`, `for_thread` would be the only `Rc`, and the program would still not compile.

The reason, in the source:

```console runnable
$ grep -n -E '!(Send|Sync) for Rc<' "$RC"
334:impl<T: ?Sized, A: Allocator> !Send for Rc<T, A> {}
342:impl<T: ?Sized, A: Allocator> !Sync for Rc<T, A> {}
$ grep -n -A 2 'fn dec_strong' "$RC"
3796:    fn dec_strong(&self) {
3797-        self.strong_ref().set(self.strong() - 1);
3798-    }
```

- `impl !Send for Rc` and `impl !Sync for Rc` are negative implementations: they say that `Rc` is neither, for any `T`. Writing one takes a nightly-only feature, which the standard library uses.
- `dec_strong` reads the count, then stores it minus 1: two steps. The `Send` docs: "If two threads attempt to clone Rcs that point to the same reference-counted value, they might try to update the reference count at the same time, which is undefined behavior because Rc doesn't use atomic operations." Two threads that both read 2 both store 1, and one drop is lost: the value is never freed. Lose a clone instead, and it is freed while an `Rc` still points at it.

The std docs: "‘Arc’ stands for ‘Atomically Reference Counted’." It is the same idea with counts changed by atomic operations, each one step that no other thread can come between. "Its cousin sync::Arc does use atomic operations (incurring some overhead) and thus is Send."

```console runnable
$ cat src/main.rs
use std::sync::Arc;
use std::thread;

fn main() {
    let name = Arc::new(String::from("shared"));
    let for_thread = Arc::clone(&name);
    let handle = thread::spawn(move || {
        println!(
            "in the thread: {for_thread}, count {}",
            Arc::strong_count(&for_thread)
        );
    });
    handle.join().unwrap();
    println!("in main: {name}, count {}", Arc::strong_count(&name));
}
$ cargo run -q
in the thread: shared, count 2
in main: shared, count 1
```

- `Arc::new`, `Arc::clone` and `Arc::strong_count` work as `Rc`'s do.
- The thread sees 2: `main`'s `name` and its own `for_thread`. The closure drops `for_thread` when it ends, `join` waits for that, and `main` sees 1.
- [[concurrency]] shares values between threads with `Arc`. On one thread, `Rc` is the cheaper of the two.

An `Rc` shares a value for reading only. The next lesson adds change: `Cell` and `RefCell`, whose borrow rules are checked as the program runs, and `Rc<RefCell<T>>`, a value with many owners that any of them can change.

## Check yourself

```quiz
id: rc-count-trace
question: "`let a = Rc::new(5); let b = Rc::clone(&a); let c = b; drop(a);` What does `Rc::strong_count(&c)` return?"
options:
  - text: "1"
    correct: true
  - text: "2"
    why: "`let c = b;` moves `b`'s pointer into `c`, and makes no new owner. Only `Rc::clone` adds one."
  - text: "0"
    why: "A count of 0 means the value is gone, and `c` still points to it."
  - text: "3"
    why: "Three names, but `Rc::new` and `Rc::clone` made two pointers, and `drop(a)` took one away."
explain: "`new` sets the count to 1, `clone` adds 1, a move changes nothing, and a drop takes 1 away."
```

```quiz
id: deep-clone
question: "`a` is an `Rc<String>`. Which expression makes a second `String`?"
options:
  - text: "`(*a).clone()`"
    correct: true
  - text: "`a.clone()`"
    why: "Method lookup finds `Clone` on `Rc<String>` first: it's `Rc::clone`, another pointer."
  - text: "`Rc::clone(&a)`"
    why: "It copies the pointer and adds 1 to the count. The `String` isn't touched."
explain: "`*a` is the `String` itself, so its `clone` copies the text. Any `clone` called on the `Rc` copies the pointer."
```

```quiz
id: rc-e0596
question: "`let mut notes = Rc::new(String::new()); notes.push_str(\"x\");` is E0596. Why?"
options:
  - text: "`Rc` implements `Deref` but not `DerefMut`, so it lends only `&String`"
    correct: true
  - text: "`notes` isn't mutable"
    why: "It is, and the compiler warns that the `mut` isn't needed. The `mut` is on the `Rc`, and the `String` behind it is shared."
  - text: "`push_str` can't be called through a pointer"
    why: "It can through a `Box`, which implements `DerefMut`."
explain: "Other `Rc`s may be reading the same `String`, so no `Rc` hands out a `&mut` to it. `get_mut` and `make_mut` do, when it's safe."
```

```quiz
id: make-mut-copy
question: "`let mut a = Rc::new(vec![1]); let b = Rc::clone(&a); Rc::make_mut(&mut a).push(2);` What do `a` and `b` hold now?"
options:
  - text: "`a` holds `[1, 2]`, `b` holds `[1]`"
    correct: true
  - text: "Both hold `[1, 2]`"
    why: "`make_mut` saw a second owner, so it cloned the vector for `a` and changed the clone."
  - text: "It panics, because the vector is shared"
    why: "That's `Rc::get_mut(&mut a).unwrap()`, which gets `None` here. `make_mut` clones instead of failing."
explain: "Clone-on-write: a shared value is copied first, so the other owner never sees the change."
```

```quiz
id: try-unwrap-shared
question: "`x` is an `Rc<String>` with a strong count of 2. What does `Rc::try_unwrap(x)` return?"
options:
  - text: "`Err(x)`: the same `Rc`, handed back"
    correct: true
  - text: "`Ok` with a clone of the string"
    why: "That is `Rc::unwrap_or_clone`, which returns a `String` either way."
  - text: "`None`, with `x` dropped"
    why: "That is `Rc::into_inner`."
explain: "`try_unwrap` moves the value out only when the `Rc` is its last owner, and otherwise gives the `Rc` back untouched."
```

```quiz
id: why-not-send
question: "Why isn't `Rc` `Send`?"
options:
  - text: "Its count is changed with a plain read and write, and two threads doing that at once can lose a change"
    correct: true
  - text: "Its value is on the heap"
    why: "A `Box`'s value is on the heap too, and `Box<String>` is `Send`."
  - text: "It has more than one owner"
    why: "`Arc` has more than one owner and is `Send`. The difference is how the count changes."
explain: "A lost update leaves a count that is wrong: the value is freed too early or never. `Arc` changes its count with atomic operations, and is `Send`."
```

```quiz
id: vec-of-rc
question: "`let v = vec![Rc::new(String::from(\"x\")); 4];` How many `String`s exist?"
options:
  - text: "1"
    correct: true
  - text: "4"
    why: "`vec!` clones the `Rc` to fill the other three places, and cloning an `Rc` copies the pointer."
explain: "Four `Rc`s, one allocation: the strong count is 4. Clippy's `rc_clone_in_vec_init` warns about this."
```

```command
id: clippy-clone-on-ref-ptr
question: "Run Clippy with the lint that flags `.clone()` on an `Rc`, `clone_on_ref_ptr`, turned on as a warning."
accept: [cargo clippy -- -W clippy::clone_on_ref_ptr]
pattern: '^cargo clippy( -q)? -- -W clippy::clone[_-]on[_-]ref[_-]ptr$'
placeholder: cargo clippy …
```

## Practice

```task
id: one-copy-per-name
title: One copy of each name
goal: |
  `~/lab/crates/interner` is for a program that reads a log of a million lines and keeps the user name from each. The names are a few hundred texts, repeated, and a `String` per line would be a million copies of them. An `Interner` keeps one `Rc<str>` per text and hands out clones of it, so every `"alice"` the program keeps is one allocation. Write its three methods:

  - `intern(text)` returns a clone of the `Rc<str>` the interner holds for `text`. The first time it sees `text`, it makes one with `Rc::from`, keeps it in `strings`, and returns a clone
  - `users(text)` returns how many `Rc`s outside the interner hold `text`'s copy, or `None` if the interner has no copy of `text`
  - `purge()` drops the strings that nothing outside the interner holds any more, and returns how many it dropped
hints:
  - "`self.strings.get(text)` takes the `&str` as it is: `Rc<str>` implements `Borrow<str>`, as `String` does, so a `HashSet<Rc<str>>` can be searched by text. It returns an `Option<&Rc<str>>`, and `Rc::clone` on what it finds makes another owner."
  - "When `get` finds nothing: `let shared: Rc<str> = Rc::from(text);`, then `self.strings.insert(Rc::clone(&shared))`, and return `shared`. `insert` of a text the set already holds keeps the old `Rc` and drops the new one, so an `intern` that skips `get` hands out a new copy every time."
  - "`Rc::strong_count` counts every `Rc` that points to the text, the one in `strings` included."
  - "`HashSet::retain` keeps the elements its closure returns `true` for: `self.strings.retain(|shared| ...)`. Take `len()` before and after."
folder: /home/learner/lab/crates/interner
setup: |
  @include shared/rc.sh
checks:
  - name: interner passes the tests
    run: |
      sy-test /home/learner/lab/crates/interner <<'RS'
      use interner::Interner;
      use std::rc::Rc;

      #[test]
      fn hands_out_one_copy_per_text() {
          let mut names = Interner::new();
          let alice = names.intern("alice");
          let again = names.intern(&format!("ali{}", "ce"));
          let bob = names.intern("bob");
          assert_eq!(&*alice, "alice");
          assert_eq!(&*bob, "bob");
          assert!(Rc::ptr_eq(&alice, &again), "both \"alice\"s should be one allocation");
          assert!(!Rc::ptr_eq(&alice, &bob));
          assert_eq!(names.len(), 2);
      }

      #[test]
      fn keeps_what_it_hands_out() {
          let mut names = Interner::new();
          assert!(names.is_empty());
          let alice = names.intern("alice");
          assert_eq!(names.len(), 1, "the interner should keep a copy of each text");
          assert_eq!(Rc::strong_count(&alice), 2, "one Rc for the caller, one in the interner");
          drop(alice);
          assert_eq!(names.len(), 1, "the interner keeps its copy until purge");
      }

      #[test]
      fn counts_users() {
          let mut names = Interner::new();
          assert_eq!(names.users("alice"), None);
          let first = names.intern("alice");
          assert_eq!(names.users("alice"), Some(1));
          let second = names.intern("alice");
          let third = Rc::clone(&second);
          assert_eq!(names.users("alice"), Some(3));
          drop((first, second, third));
          assert_eq!(names.users("alice"), Some(0), "the interner's own copy is not a user");
          assert_eq!(names.users("bob"), None);
      }

      #[test]
      fn purges_what_no_one_holds() {
          let mut names = Interner::new();
          let alice = names.intern("alice");
          names.intern("bob");
          names.intern("carol");
          assert_eq!(names.len(), 3);
          assert_eq!(names.purge(), 2, "bob and carol are held by the interner alone");
          assert_eq!(names.len(), 1);
          assert_eq!(names.users("bob"), None);
          assert!(Rc::ptr_eq(&alice, &names.intern("alice")), "purge should keep alice's copy");
          assert_eq!(names.purge(), 0);
          drop(alice);
          assert_eq!(names.purge(), 1);
          assert!(names.is_empty());
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/interner
    expect: ok
solution: |
  cd /home/learner/lab/crates/interner
  cat > src/lib.rs <<'RS'
  //! Hands out shared strings: every copy of the same text is one allocation.

  use std::collections::HashSet;
  use std::rc::Rc;

  /// The strings handed out so far, one allocation each.
  #[derive(Debug, Default)]
  pub struct Interner {
      strings: HashSet<Rc<str>>,
  }

  impl Interner {
      /// An interner with no strings yet.
      pub fn new() -> Interner {
          Interner::default()
      }

      /// The shared copy of `text`: the one handed out before, if there is one, or a new one,
      /// which the interner keeps.
      pub fn intern(&mut self, text: &str) -> Rc<str> {
          if let Some(shared) = self.strings.get(text) {
              return Rc::clone(shared);
          }
          let shared: Rc<str> = Rc::from(text);
          self.strings.insert(Rc::clone(&shared));
          shared
      }

      /// How many different strings the interner holds.
      pub fn len(&self) -> usize {
          self.strings.len()
      }

      /// Whether the interner holds no strings.
      pub fn is_empty(&self) -> bool {
          self.strings.is_empty()
      }

      /// How many `Rc`s outside the interner hold `text`'s copy, or `None` if the interner has no
      /// copy of `text`.
      pub fn users(&self, text: &str) -> Option<usize> {
          self.strings
              .get(text)
              .map(|shared| Rc::strong_count(shared) - 1)
      }

      /// Drops every string that no one outside the interner holds, and returns how many it
      /// dropped.
      pub fn purge(&mut self) -> usize {
          let before = self.strings.len();
          self.strings.retain(|shared| Rc::strong_count(shared) > 1);
          before - self.strings.len()
      }
  }
  RS
  cargo build
```

```task
id: snapshot-on-write
title: Snapshots that share
goal: |
  `~/lab/crates/snapshots` keeps a text document for an editor that takes a snapshot before every change, to undo it. `snapshot` copies every line: ten thousand lines and a hundred snapshots are a million `String`s. Make snapshots share the lines until one side changes them:

  - `snapshot()` returns a document that shares this one's lines, and copies none of them
  - `shares_with(other)` says whether two documents share their lines: one allocation, not lines that are equal
  - `push`, `set` and `remove` work whether the lines are shared or not. They copy the lines first only when another document shares them, and every other document keeps what it had
hints:
  - "`Rc::clone(&self.lines)` is a snapshot that copies nothing."
  - "After that, the first change to a document panics with `the lines are shared`: `Rc::get_mut` returns `None` while another `Rc` points to the lines. `Rc::make_mut` copies them in that case, and only in that case."
  - "`Rc::ptr_eq` compares allocations, and `==` compares values: two documents typed out the same are equal, and share nothing."
folder: /home/learner/lab/crates/snapshots
setup: |
  @include shared/rc.sh
checks:
  - name: snapshots passes the tests
    run: |
      sy-test /home/learner/lab/crates/snapshots <<'RS'
      use snapshots::Document;

      fn poem() -> Document {
          let mut doc = Document::new();
          doc.push("Roses are red");
          doc.push("Violets are blue");
          doc
      }

      #[test]
      fn edits_a_document() {
          let mut doc = poem();
          doc.push("Rust is fast");
          doc.set(1, "Violets are violet");
          assert_eq!(doc.remove(0), "Roses are red");
          assert_eq!(doc.lines(), ["Violets are violet", "Rust is fast"]);
      }

      #[test]
      fn a_snapshot_shares_the_lines() {
          let doc = poem();
          let saved = doc.snapshot();
          assert_eq!(saved.lines(), doc.lines());
          assert_eq!(saved.lines().as_ptr(), doc.lines().as_ptr(), "a snapshot should not copy the lines");
          assert!(doc.shares_with(&saved));
          assert!(saved.shares_with(&doc));
      }

      #[test]
      fn edits_leave_a_snapshot_alone() {
          let mut doc = poem();
          let saved = doc.snapshot();
          doc.push("Sugar is sweet");
          doc.set(0, "Roses are pink");
          assert_eq!(doc.lines(), ["Roses are pink", "Violets are blue", "Sugar is sweet"]);
          assert_eq!(saved.lines(), ["Roses are red", "Violets are blue"]);
          assert!(!doc.shares_with(&saved), "an edited document has lines of its own");
      }

      #[test]
      fn a_snapshot_can_change_too() {
          let doc = poem();
          let mut draft = doc.snapshot();
          assert_eq!(draft.remove(1), "Violets are blue");
          assert_eq!(draft.lines(), ["Roses are red"]);
          assert_eq!(doc.lines(), ["Roses are red", "Violets are blue"]);
      }

      #[test]
      fn snapshots_of_snapshots_share() {
          let doc = poem();
          let first = doc.snapshot();
          let second = first.snapshot();
          assert!(doc.shares_with(&second));
          let mut third = second.snapshot();
          third.push("Sugar is sweet");
          assert!(doc.shares_with(&first) && first.shares_with(&second));
          assert!(!third.shares_with(&doc));
          assert_eq!(second.lines().len(), 2);
      }

      #[test]
      fn an_unshared_document_changes_in_place() {
          let mut doc = poem();
          let before = (doc.lines().as_ptr(), doc.lines()[1].as_ptr());
          doc.set(0, "Roses are pink");
          let after = (doc.lines().as_ptr(), doc.lines()[1].as_ptr());
          assert_eq!(after, before, "with nothing sharing them, the lines should change where they are");
          drop(doc.snapshot());
          doc.set(0, "Roses are red");
          let after = (doc.lines().as_ptr(), doc.lines()[1].as_ptr());
          assert_eq!(after, before, "a snapshot that was dropped shares nothing");
      }

      #[test]
      fn equal_lines_are_not_shared_lines() {
          let a = poem();
          let b = poem();
          assert_eq!(a.lines(), b.lines());
          assert!(!a.shares_with(&b), "two documents with equal lines don't share them");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/snapshots
    expect: ok
solution: |
  cd /home/learner/lab/crates/snapshots
  cat > src/lib.rs <<'RS'
  //! A text document whose snapshots share its lines until one side changes them.

  use std::rc::Rc;

  /// Lines of text. Snapshots of a document share its lines.
  #[derive(Debug, Default)]
  pub struct Document {
      lines: Rc<Vec<String>>,
  }

  impl Document {
      /// An empty document.
      pub fn new() -> Document {
          Document::default()
      }

      /// The document's lines.
      pub fn lines(&self) -> &[String] {
          &self.lines
      }

      /// The document as it is now. Changes to either side later leave the other as it was.
      pub fn snapshot(&self) -> Document {
          Document {
              lines: Rc::clone(&self.lines),
          }
      }

      /// Whether this document and `other` share their lines: one was made from the other, and
      /// neither has changed since.
      pub fn shares_with(&self, other: &Document) -> bool {
          Rc::ptr_eq(&self.lines, &other.lines)
      }

      /// Adds `line` at the end.
      pub fn push(&mut self, line: &str) {
          let lines = Rc::make_mut(&mut self.lines);
          lines.push(line.to_string());
      }

      /// Replaces line `index` with `line`.
      ///
      /// Panics if there is no line `index`.
      pub fn set(&mut self, index: usize, line: &str) {
          let lines = Rc::make_mut(&mut self.lines);
          lines[index] = line.to_string();
      }

      /// Removes line `index` and returns it.
      ///
      /// Panics if there is no line `index`.
      pub fn remove(&mut self, index: usize) -> String {
          let lines = Rc::make_mut(&mut self.lines);
          lines.remove(index)
      }
  }
  RS
  cargo build
```

```task
id: shared-tails
title: Lists that share their tails
goal: |
  `~/lab/crates/persistent` holds the start of a list that never changes, as lists are in functional languages: a new version is a new list, which shares every node it has in common with the old one, so keeping every version of a list costs a node per version. Write:

  - `prepend(value)`: a list of `value` followed by this list's values, whose second node is this list's first node, shared
  - `tail()`: this list without its first value, starting at this list's second node. The tail of an empty list is empty
  - `Drop` for `List`, which frees a list of any length without recursion, and stops at the first node that another list still holds

  The list holds any `T`, one that can't be cloned too: sharing a node copies the pointer to it, not the value.
hints:
  - "A node is shared by cloning the `Rc` that points to it. `self.head.clone()` clones an `Option<Rc<Node<T>>>`, which clones the `Rc` inside it, if there is one, and needs no `T: Clone`."
  - "For `tail`, `self.head.as_ref()` borrows the first node, if there is one, and `.and_then(|node| node.next.clone())` clones the link after it, or gives `None` for an empty list."
  - "Dropping a long list recurses, as the stack of boxes did in the `Drop` lesson: each `Rc` drops its node, and the node's glue drops the next `Rc`. In `drop`, take `self.head`, then loop: `Rc::try_unwrap(node)` gives the node back when this list was its only owner, so take its `next` and go on. An `Err` means another list holds that node and everything after it: stop, and the `Rc` in the `Err` is dropped, which only lowers the count."
  - "The tests run each long list in a process of its own, as in the `Drop` lesson, so an overflow fails that one test, with the overflow's message."
folder: /home/learner/lab/crates/persistent
setup: |
  @include shared/rc.sh
checks:
  - name: persistent passes the tests
    run: |
      sy-test /home/learner/lab/crates/persistent <<'RS'
      use persistent::List;
      use std::process::Command;
      use std::rc::Rc;

      fn values(list: &List<i32>) -> Vec<i32> {
          list.iter().copied().collect()
      }

      #[test]
      fn prepends() {
          let empty = List::new();
          let one = empty.prepend(1);
          let two = one.prepend(2);
          assert_eq!(values(&two), [2, 1]);
          assert_eq!(values(&one), [1], "prepend leaves the old list as it was");
          assert_eq!(empty.head(), None);
          assert_eq!(two.head(), Some(&2));
      }

      #[test]
      fn takes_the_tail() {
          let list = List::new().prepend(1).prepend(2).prepend(3);
          assert_eq!(values(&list.tail()), [2, 1]);
          assert_eq!(values(&list.tail().tail()), [1]);
          assert_eq!(list.tail().tail().tail().head(), None);
          assert_eq!(list.tail().tail().tail().tail().head(), None, "the tail of an empty list is empty");
          assert_eq!(values(&list), [3, 2, 1], "tail leaves the list as it was");
      }

      #[test]
      fn versions_share_their_nodes() {
          let base = List::new().prepend(1).prepend(2);
          let left = base.prepend(3);
          let right = base.prepend(4);
          assert_eq!(values(&left), [3, 2, 1]);
          assert_eq!(values(&right), [4, 2, 1]);
          let in_left = left.iter().nth(1).unwrap();
          let in_right = right.iter().nth(1).unwrap();
          assert!(std::ptr::eq(in_left, in_right), "left and right should share base's nodes, not copies");
          assert!(std::ptr::eq(base.head().unwrap(), in_left));
          assert!(std::ptr::eq(left.tail().head().unwrap(), in_left));
      }

      #[test]
      fn drops_each_value_once() {
          let token = Rc::new(());
          let base = List::new().prepend(Rc::clone(&token)).prepend(Rc::clone(&token));
          let longer = base.prepend(Rc::clone(&token));
          let other = base.prepend(Rc::clone(&token));
          assert_eq!(Rc::strong_count(&token), 5, "four values in four nodes, and token");
          drop(longer);
          assert_eq!(Rc::strong_count(&token), 4, "dropping longer frees its own node only");
          drop(base);
          assert_eq!(Rc::strong_count(&token), 4, "other still holds base's nodes");
          drop(other);
          assert_eq!(Rc::strong_count(&token), 1, "the last list frees every node");
      }

      #[derive(Debug, PartialEq)]
      struct Ticket(u32);

      #[test]
      fn holds_values_that_cannot_be_cloned() {
          let list = List::new().prepend(Ticket(1)).prepend(Ticket(2));
          let tail = list.tail();
          assert_eq!(list.head(), Some(&Ticket(2)));
          assert_eq!(tail.head(), Some(&Ticket(1)));
      }

      const LENGTH: i32 = 200_000;

      fn long() -> List<i32> {
          let mut list = List::new();
          for value in 0..LENGTH {
              list = list.prepend(value);
          }
          list
      }

      // Runs one of the ignored tests below in a process of its own: a stack overflow aborts the
      // whole process, and this way it fails only the test that asked.
      fn alone(test: &str) -> Result<(), String> {
          let out = Command::new(std::env::current_exe().unwrap())
              .args([test, "--exact", "--ignored"])
              .output()
              .unwrap();
          if out.status.success() {
              return Ok(());
          }
          let text = String::from_utf8_lossy(&out.stderr) + String::from_utf8_lossy(&out.stdout);
          let lines: Vec<&str> = text
              .lines()
              .filter(|l| ["overflowed", "panicked", "left:", "right:"].iter().any(|w| l.contains(w)))
              .collect();
          Err(lines.join("\n"))
      }

      #[test]
      #[ignore = "run alone by a_long_list_drops"]
      fn long_drop() {
          let list = long();
          assert_eq!(list.head(), Some(&(LENGTH - 1)));
          drop(list);
      }

      #[test]
      #[ignore = "run alone by a_long_shared_list_drops"]
      fn long_shared_drop() {
          let list = long();
          let left = list.prepend(-1);
          let right = list.tail().prepend(-2);
          drop(list);
          drop(left);
          assert_eq!(right.iter().count(), LENGTH as usize);
          drop(right);
      }

      #[test]
      fn a_long_list_drops() {
          if let Err(why) = alone("long_drop") {
              panic!("dropping a list of {LENGTH} values failed:\n{why}");
          }
      }

      #[test]
      fn a_long_shared_list_drops() {
          if let Err(why) = alone("long_shared_drop") {
              panic!("dropping two lists that share {} values failed:\n{why}", LENGTH - 1);
          }
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/persistent
    expect: ok
solution: |
  cd /home/learner/lab/crates/persistent
  cat > src/lib.rs <<'RS'
  //! An immutable list whose versions share their nodes.

  use std::rc::Rc;

  /// A list that never changes. `prepend` and `tail` make new lists, which share the nodes they
  /// have in common with this one.
  pub struct List<T> {
      head: Link<T>,
  }

  type Link<T> = Option<Rc<Node<T>>>;

  struct Node<T> {
      value: T,
      next: Link<T>,
  }

  impl<T> List<T> {
      /// An empty list.
      pub fn new() -> List<T> {
          List { head: None }
      }

      /// A list of `value` followed by this list's values, sharing this list's nodes.
      pub fn prepend(&self, value: T) -> List<T> {
          List {
              head: Some(Rc::new(Node {
                  value,
                  next: self.head.clone(),
              })),
          }
      }

      /// This list without its first value, sharing the rest of its nodes. The tail of an empty
      /// list is empty.
      pub fn tail(&self) -> List<T> {
          List {
              head: self.head.as_ref().and_then(|node| node.next.clone()),
          }
      }

      /// The first value, if the list has one.
      pub fn head(&self) -> Option<&T> {
          self.head.as_ref().map(|node| &node.value)
      }

      /// The values, first to last.
      pub fn iter(&self) -> Iter<'_, T> {
          Iter {
              next: self.head.as_deref(),
          }
      }
  }

  impl<T> Default for List<T> {
      fn default() -> Self {
          List::new()
      }
  }

  impl<T> Drop for List<T> {
      fn drop(&mut self) {
          let mut head = self.head.take();
          while let Some(node) = head {
              match Rc::try_unwrap(node) {
                  Ok(mut node) => head = node.next.take(),
                  Err(_) => break,
              }
          }
      }
  }

  /// The values of a `List`, first to last.
  pub struct Iter<'a, T> {
      next: Option<&'a Node<T>>,
  }

  impl<'a, T> Iterator for Iter<'a, T> {
      type Item = &'a T;

      fn next(&mut self) -> Option<&'a T> {
          self.next.map(|node| {
              self.next = node.next.as_deref();
              &node.value
          })
      }
  }
  RS
  cargo build
```
