---
id: phantom-data
title: "PhantomData"
summary: "Every parameter of a struct must appear in a field, or it has no variance and the compiler rejects it. `PhantomData<T>` is a zero-sized field that makes a type act as if it held a `T`. This lesson uses it for ids typed by what they identify, writes the impls that `#[derive]` would wrongly bound, gives a raw-pointer slice the lifetime of the data it points into, and picks a marker for the variance and auto traits a type should have."
minutes: 45
objectives:
  - "Fix E0392 for an unused type or lifetime parameter with a `PhantomData` field"
  - "Use a phantom type parameter to keep ids of different kinds apart, and implement `Clone`, `Copy`, `PartialEq` and `Debug` by hand to avoid the bounds `#[derive]` adds"
  - "Give a type built on raw pointers the lifetime of the data it points into, with `PhantomData<&'a T>`"
  - "Choose a marker for the variance and the `Send` and `Sync` a type should have"
sources:
  - title: "Struct std::marker::PhantomData"
    url: https://doc.rust-lang.org/std/marker/struct.PhantomData.html
  - title: "The Rustonomicon, PhantomData"
    url: https://doc.rust-lang.org/nomicon/phantom-data.html
resources:
  - title: "The Rust Reference, Subtyping and Variance"
    url: https://doc.rust-lang.org/reference/subtyping.html
    kind: reference
    note: "The variance table that a `PhantomData` marker is chosen from: a marker of type `F` gives its struct the variance `F` has, and a struct's variance comes from all of its fields."
---

## A parameter no field uses

Every type and lifetime parameter of a struct has to appear in one of its fields. `~/lab/phantom` is a binary for seeing what happens when one doesn't. This `Id<T>` is meant to say what an id identifies, but holds only a number:

```console runnable
$ cargo new phantom
    Creating binary (application) `phantom` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
struct Id<T> {
    raw: u32,
}

fn main() {
    let id: Id<String> = Id { raw: 7 };
    println!("{}", id.raw);
}
$ cargo build -q
error[E0392]: type parameter `T` is never used
 --> src/main.rs:1:11
  |
1 | struct Id<T> {
  |           ^ unused type parameter
  |
  = help: consider removing `T`, referring to it in a field, or using a marker such as `PhantomData`
  = help: if you intended `T` to be a const parameter, use `const T: /* Type */` instead

error[E0282]: type annotations needed
 --> src/main.rs:6:26
  |
6 |     let id: Id<String> = Id { raw: 7 };
  |                          ^^^^^^^^^^^^^ cannot infer type of the type parameter `T` declared on the struct `Id`
  |
help: consider specifying a concrete type for the type parameter `T`
  |
6 |     let id: Id<String> = Id::</* Type */> { raw: 7 };
  |                            ++++++++++++++

Some errors have detailed explanations: E0282, E0392.
For more information about an error, try `rustc --explain E0282`.
error: could not compile `phantom` (bin "phantom") due to 2 previous errors
```

- E0392, "type parameter `T` is never used". Rust works out a struct's variance from its fields, as lesson 1 showed, and a parameter in no field has none.
- The help names the ways out: "consider removing `T`, referring to it in a field, or using a marker such as `PhantomData`".
- E0282 follows from the first: `Id { raw: 7 }` says nothing about `T`, so the compiler can't infer it.

`PhantomData<T>`, from `std::marker`, is that marker. Its documentation: "Zero-sized type used to mark things that “act like” they own a T." "Adding a PhantomData<T> field to your type tells the compiler that your type acts as though it stores a value of type T, even though it doesn't really." Its one value is also written `PhantomData`.

## Ids that know what they name

A type parameter that's only there to tell types apart is a **phantom type**. The std docs: "A phantom type parameter is simply a type parameter which is never used." With a `PhantomData<T>` field, `Id<User>` and `Id<Order>` are different types, though both hold a `u32`:

```console runnable
$ cat src/main.rs
use std::marker::PhantomData;

struct Id<T> {
    raw: u32,
    _marker: PhantomData<T>,
}

impl<T> Id<T> {
    fn new(raw: u32) -> Id<T> {
        Id {
            raw,
            _marker: PhantomData,
        }
    }
}

struct User {
    id: Id<User>,
    name: String,
}

struct Order {
    id: Id<Order>,
    user: Id<User>,
}

fn find(users: &[User], id: Id<User>) -> Option<&User> {
    users.iter().find(|u| u.id.raw == id.raw)
}

fn main() {
    let users = vec![User {
        id: Id::new(1),
        name: "ferris".to_string(),
    }];
    let order = Order {
        id: Id::new(1),
        user: Id::new(1),
    };
    if let Some(user) = find(&users, order.user) {
        println!("order for {}", user.name);
    }
    if let Some(user) = find(&users, order.id) {
        println!("wrong id, found {}", user.name);
    }
}
$ cargo build -q
error[E0308]: mismatched types
  --> src/main.rs:43:38
   |
43 |     if let Some(user) = find(&users, order.id) {
   |                         ----         ^^^^^^^^ expected `Id<User>`, found `Id<Order>`
   |                         |
   |                         arguments to this function are incorrect
   |
   = note: expected struct `Id<User>`
              found struct `Id<Order>`
note: function defined here
  --> src/main.rs:27:4
   |
27 | fn find(users: &[User], id: Id<User>) -> Option<&User> {
   |    ^^^^                 ------------

For more information about this error, try `rustc --explain E0308`.
error: could not compile `phantom` (bin "phantom") due to 1 previous error
```

- `Order` holds its own `Id<Order>` and its user's `Id<User>`. `find` takes an `Id<User>`.
- `find(&users, order.user)` is right. `find(&users, order.id)` passes an order's id where a user's is wanted, a mistake an untyped `u32` would let through: E0308, "expected `Id<User>`, found `Id<Order>`".
- The compiler stopped at the type error, so nothing ran.

The first task of this lesson is a library whose untyped ids hide this mistake.

## Derive adds bounds

`#[derive]` on a generic struct puts a bound on every type parameter. That's wrong for a phantom type: an `Id<User>` holds no `User`, so it can be copied whether or not `User` can.

```console runnable
$ cat src/main.rs
use std::marker::PhantomData;

#[derive(Clone, Copy, Debug, PartialEq)]
struct Id<T> {
    raw: u32,
    _marker: PhantomData<T>,
}

struct User;

fn main() {
    let a: Id<User> = Id {
        raw: 1,
        _marker: PhantomData,
    };
    let b = a;
    println!("{} {}", a.raw, b.raw);
}
$ cargo build -q
error[E0382]: borrow of moved value: `a`
  --> src/main.rs:17:23
   |
12 |     let a: Id<User> = Id {
   |         - move occurs because `a` has type `Id<User>`, which does not implement the `Copy` trait
...
16 |     let b = a;
   |             - value moved here
17 |     println!("{} {}", a.raw, b.raw);
   |                       ^^^^^ value borrowed here after move
   |
note: if all bounds were met, you could clone the value
  --> src/main.rs:4:1
   |
 3 | #[derive(Clone, Copy, Debug, PartialEq)]
   |          ----- derived `Clone` adds implicit bounds on type parameters
 4 | struct Id<T> {
   | ^^^^^^^^^^-^
   |           |
   |           introduces an implicit `T: Clone` bound
...
16 |     let b = a;
   |             - you could clone this value
   = help: consider manually implementing `Clone` to avoid undesired bounds

For more information about this error, try `rustc --explain E0382`.
error: could not compile `phantom` (bin "phantom") due to 1 previous error
```

- `#[derive(Clone, Copy, Debug, PartialEq)]` implements `Copy` for `Id<T>` only where `T: Copy`, and `User` isn't. So `let b = a` moves `a`, and reading `a.raw` afterwards is E0382, "borrow of moved value: `a`".
- The note says why: "derived `Clone` adds implicit bounds on type parameters", and points at the `T` that "introduces an implicit `T: Clone` bound".
- The help: "consider manually implementing `Clone` to avoid undesired bounds".

Written by hand, the impls have no bound on `T`:

```console runnable
$ cat src/main.rs
use std::fmt;
use std::marker::PhantomData;

struct Id<T> {
    raw: u32,
    _marker: PhantomData<T>,
}

impl<T> Clone for Id<T> {
    fn clone(&self) -> Self {
        *self
    }
}

impl<T> Copy for Id<T> {}

impl<T> PartialEq for Id<T> {
    fn eq(&self, other: &Self) -> bool {
        self.raw == other.raw
    }
}

impl<T> fmt::Debug for Id<T> {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "Id({})", self.raw)
    }
}

struct User;

fn main() {
    let a: Id<User> = Id {
        raw: 1,
        _marker: PhantomData,
    };
    let b = a;
    println!("{:?} {:?} {}", a, b, a == b);
    println!("{} bytes", size_of::<Id<User>>());
}
$ cargo run -q
Id(1) Id(1) true
4 bytes
```

- `impl<T> Clone for Id<T>` returns `*self`, which works because `impl<T> Copy for Id<T> {}` comes with it. `Copy` has no methods.
- `PartialEq` compares `raw`, and `Debug` writes `Id(1)`. Neither looks at `T`.
- `a` and `b` are both usable after `let b = a`, and are equal: `Id(1) Id(1) true`.
- `Id<User>` is 4 bytes, the size of its `u32`: the `PhantomData` adds nothing. Its documentation guarantees "size_of::<PhantomData<T>>() == 0" for every `T`.

## A lifetime for a raw pointer

The std docs call an unused lifetime "Perhaps the most common use case for PhantomData". Their example is a `Slice<'a, T>` of two raw pointers into an array. Raw pointers have no lifetime, so nothing uses `'a`:

```console runnable
$ cat src/main.rs
struct Slice<'a, T> {
    start: *const T,
    end: *const T,
}

fn main() {
    let v = [1u64, 2, 3];
    let s: Slice<'_, u64> = Slice {
        start: v.as_ptr(),
        end: v.as_ptr().wrapping_add(v.len()),
    };
    println!("{:?} {:?}", s.start, s.end);
}
$ cargo build -q
error[E0392]: lifetime parameter `'a` is never used
 --> src/main.rs:1:14
  |
1 | struct Slice<'a, T> {
  |              ^^ unused lifetime parameter
  |
  = help: consider removing `'a`, referring to it in a field, or using a marker such as `PhantomData`

For more information about this error, try `rustc --explain E0392`.
error: could not compile `phantom` (bin "phantom") due to 1 previous error
```

- E0392 again, for a lifetime: "lifetime parameter `'a` is never used".
- Without `'a`, the type says nothing about how long the array must live. "The intention is that the underlying data is only valid for the lifetime 'a, so Slice should not outlive 'a. However, this intent is not expressed in the code".

The fix is to make `Slice` act as if it held a `&'a T`:

```console runnable
$ cat src/main.rs
use std::marker::PhantomData;

struct Slice<'a, T> {
    start: *const T,
    end: *const T,
    phantom: PhantomData<&'a T>,
}

impl<T> Slice<'_, T> {
    fn len(&self) -> usize {
        (self.end as usize - self.start as usize) / size_of::<T>()
    }
}

fn borrow_vec<T>(vec: &Vec<T>) -> Slice<'_, T> {
    let ptr = vec.as_ptr();
    Slice {
        start: ptr,
        end: ptr.wrapping_add(vec.len()),
        phantom: PhantomData,
    }
}

fn main() {
    let v: Vec<u64> = vec![10, 20, 30];
    let s = borrow_vec(&v);
    println!("{} elements", s.len());
    println!("Slice: {} bytes", size_of::<Slice<'_, u64>>());
    println!("PhantomData: {} bytes", size_of::<PhantomData<&u64>>());
}
$ cargo run -q
3 elements
Slice: 16 bytes
PhantomData: 0 bytes
```

- `phantom: PhantomData<&'a T>`. "This also in turn infers the lifetime bound T: 'a, indicating that any references in T are valid over the lifetime 'a."
- `borrow_vec` is the std docs' function, with `wrapping_add` in place of their `unsafe` `add`: working out an address one past the last element doesn't need `unsafe` when nothing reads it. It returns a `Slice<'_, T>`, so the slice borrows `vec`.
- `len` divides the distance between the pointers by the size of a `T`: `3 elements`. A `Slice` is two 8-byte pointers, `16 bytes`, and its `PhantomData` is `0 bytes`.

Now the borrow checker treats a `Slice` like the reference it stands for:

```console runnable
$ cat src/main.rs
use std::marker::PhantomData;

struct Slice<'a, T> {
    start: *const T,
    end: *const T,
    phantom: PhantomData<&'a T>,
}

impl<T> Slice<'_, T> {
    fn len(&self) -> usize {
        (self.end as usize - self.start as usize) / size_of::<T>()
    }
}

fn borrow_vec<T>(vec: &Vec<T>) -> Slice<'_, T> {
    let ptr = vec.as_ptr();
    Slice {
        start: ptr,
        end: ptr.wrapping_add(vec.len()),
        phantom: PhantomData,
    }
}

fn main() {
    let s;
    {
        let v: Vec<u64> = vec![10, 20, 30];
        s = borrow_vec(&v);
    }
    println!("{} elements", s.len());
}
$ cargo build -q
error[E0597]: `v` does not live long enough
  --> src/main.rs:28:24
   |
27 |         let v: Vec<u64> = vec![10, 20, 30];
   |             - binding `v` declared here
28 |         s = borrow_vec(&v);
   |                        ^^ borrowed value does not live long enough
29 |     }
   |     - `v` dropped here while still borrowed
30 |     println!("{} elements", s.len());
   |                             - borrow later used here

For more information about this error, try `rustc --explain E0597`.
error: could not compile `phantom` (bin "phantom") due to 1 previous error
```

- `s` is used after the block where `v` is dropped: E0597, "`v` does not live long enough", and "borrow later used here" at `s.len()`.
- Without `'a`, this program would compile, and `s` would hold pointers into freed memory.

The second task of this lesson is a type with this missing lifetime.

## Choosing the marker

The type inside `PhantomData` decides the struct's variance, as a real field of that type would. The Rustonomicon has a table of them. `PhantomData<T>` and `PhantomData<&'a T>` are covariant in `T`. `PhantomData<fn(T)>` is contravariant, and `PhantomData<fn(T) -> T>` and `PhantomData<*mut T>` are invariant.

```console runnable
$ cat src/main.rs
use std::marker::PhantomData;

struct Covariant<T>(PhantomData<T>);

struct Invariant<T>(PhantomData<fn(T) -> T>);

fn shorten_co<'a>(x: Covariant<&'static str>) -> Covariant<&'a str> {
    x
}

fn shorten_in<'a>(x: Invariant<&'static str>) -> Invariant<&'a str> {
    x
}

fn main() {
    let _ = shorten_co(Covariant(PhantomData));
    let _ = shorten_in(Invariant(PhantomData));
}
$ cargo build -q
error: lifetime may not live long enough
  --> src/main.rs:12:5
   |
11 | fn shorten_in<'a>(x: Invariant<&'static str>) -> Invariant<&'a str> {
   |               -- lifetime `'a` defined here
12 |     x
   |     ^ returning this value requires that `'a` must outlive `'static`
   |
   = note: requirement occurs because of the type `Invariant<&str>`, which makes the generic argument `&str` invariant
   = note: the struct `Invariant<T>` is invariant over the parameter `T`
   = help: see <https://doc.rust-lang.org/nomicon/subtyping.html> for more information about variance

error: could not compile `phantom` (bin "phantom") due to 1 previous error
```

- `Covariant<T>` holds a `PhantomData<T>`, so a `Covariant<&'static str>` can be returned as a `Covariant<&'a str>`. `shorten_co` compiles.
- `Invariant<T>` holds a `PhantomData<fn(T) -> T>`, and `shorten_in` gets lesson 1's error: "the struct `Invariant<T>` is invariant over the parameter `T`".
- Getting this wrong goes one of two ways. A marker that's invariant when it needn't be rejects code that's fine. A marker that's covariant when the type can write a `T` lets lesson 1's dangling assignment through, without `unsafe` in the caller.

The marker also decides the auto traits, `Send` and `Sync`, which a struct gets from its fields. A raw pointer is neither, so a `PhantomData<*const ()>` is a common way to stop a type from leaving its thread:

```console runnable
$ cat src/main.rs
use std::marker::PhantomData;

struct Local {
    slot: u32,
    _not_send: PhantomData<*const ()>,
}

fn main() {
    let local = Local {
        slot: 3,
        _not_send: PhantomData,
    };
    println!("slot {} is {} bytes", local.slot, size_of::<Local>());
    std::thread::spawn(move || println!("{}", size_of_val(&local)));
}
$ cargo build -q
error[E0277]: `*const ()` cannot be sent between threads safely
   --> src/main.rs:14:24
    |
 14 |     std::thread::spawn(move || println!("{}", size_of_val(&local)));
    |     ------------------ -------^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
    |     |                  |
    |     |                  `*const ()` cannot be sent between threads safely
    |     |                  within this `{closure@src/main.rs:14:24: 14:31}`
    |     required by a bound introduced by this call
    |
    = help: within `{closure@src/main.rs:14:24: 14:31}`, the trait `Send` is not implemented for `*const ()`
note: required because it appears within the type `PhantomData<*const ()>`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/marker.rs:811:12
    |
811 | pub struct PhantomData<T: PointeeSized>;
    |            ^^^^^^^^^^^
note: required because it appears within the type `Local`
   --> src/main.rs:3:8
    |
  3 | struct Local {
    |        ^^^^^
note: required because it's used within this closure
   --> src/main.rs:14:24
    |
 14 |     std::thread::spawn(move || println!("{}", size_of_val(&local)));
    |                        ^^^^^^^
note: required by a bound in `spawn`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/thread/functions.rs:128:8
    |
125 | pub fn spawn<F, T>(f: F) -> JoinHandle<T>
    |        ----- required by a bound in this function
...
128 |     F: Send + 'static,
    |        ^^^^ required by this bound in `spawn`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `phantom` (bin "phantom") due to 1 previous error
```

- `Local` holds a `u32` and a `PhantomData<*const ()>`. `thread::spawn` needs a closure that's `Send`, and this one owns a `Local`: E0277, "`*const ()` cannot be sent between threads safely".
- The notes trace it from the inside out: "required because it appears within the type `PhantomData<*const ()>`", then within `Local`, then the closure, then the bound in `spawn`: `F: Send + 'static`.
- The table lists every marker's auto traits. `PhantomData<T>` has `T`'s, and `PhantomData<fn() -> T>` is `Send` and `Sync` whatever `T` is, which suits an id that never holds a `T`.

## Owning a T, for drop check

`PhantomData<T>` once had a third job: telling the drop checker of lesson 3 that a type owns `T`s and may drop them. The Rustonomicon says it's no longer needed for that when the type has a `Drop` impl: "When a type already has a Drop impl, adding an extra _owns_T: PhantomData<T> field is thus superfluous and accomplishes nothing, dropck-wise (it still affects variance and auto-traits)."

It still matters inside the standard library, where `Vec<T>` uses `#[may_dangle]` and needs its `PhantomData<T>` so that its elements' own destructors are checked: lesson 3's `Vec<Inspector<'a>>`. The std docs put it in one line: "Currently, adding a field of type PhantomData<T> indicates that your type owns data of type T in very rare circumstances."

## Check yourself

```quiz
id: e0392
question: "Why is `struct Id<T> { raw: u32 }` an error?"
options:
  - text: "`T` appears in no field, so nothing says how the struct varies in it: E0392"
    correct: true
  - text: "A struct can't have a type parameter with no bound"
    why: "`Id<T>` with a `PhantomData<T>` field compiled with no bound on `T`."
  - text: "`u32` can't be stored in a generic struct"
    why: "The error was \"type parameter `T` is never used\"."
explain: "The help: \"consider removing `T`, referring to it in a field, or using a marker such as `PhantomData`\"."
```

```quiz
id: size
question: "How much does a `PhantomData<T>` field add to a struct's size?"
options:
  - text: "Nothing: it's zero-sized for every `T`"
    correct: true
  - text: "The size of a `T`"
    why: "`Id<User>` was 4 bytes, the size of its `u32`."
  - text: "The size of a pointer"
    why: "`Slice` was two pointers, 16 bytes, and its `PhantomData<&'a T>` added nothing."
explain: "\"size_of::<PhantomData<T>>() == 0\"."
```

```quiz
id: typed
question: "With `struct Id<T> { raw: u32, _marker: PhantomData<T> }`, what does passing an `Id<Order>` to `fn find(users: &[User], id: Id<User>)` do?"
options:
  - text: "E0308: `Id<Order>` and `Id<User>` are different types"
    correct: true
  - text: "It compiles: both hold a `u32`"
    why: "What they hold doesn't matter: \"expected `Id<User>`, found `Id<Order>`\"."
  - text: "It compiles, and `find` finds nothing"
    why: "It doesn't get as far as running."
explain: "A phantom type parameter tells values of the same layout apart at compile time."
```

```quiz
id: derive
question: "Why isn't an `Id<User>` `Copy` with `#[derive(Clone, Copy)]` on `Id<T>`, when `User` isn't `Copy`?"
options:
  - text: "The derive writes `impl<T: Copy> Copy for Id<T>`, a bound on `T` though no `T` is stored"
    correct: true
  - text: "`PhantomData<T>` is never `Copy`"
    why: "It's `Copy` for every `T`, and the hand-written `impl<T> Copy for Id<T>` compiled."
  - text: "A struct with a type parameter can't be `Copy`"
    why: "With hand-written impls, `let b = a` copied `a`."
explain: "\"derived `Clone` adds implicit bounds on type parameters\"."
```

```quiz
id: slice
question: "`struct Slice<'a, T> { start: *const T, end: *const T, phantom: PhantomData<&'a T> }`. What does the `PhantomData` do?"
options:
  - text: "Makes `Slice` act as if it held a `&'a T`, so it can't outlive the data it points into"
    correct: true
  - text: "Keeps the data alive as long as the `Slice` is"
    why: "It holds nothing. A `Slice` used after its `Vec` was dropped was E0597."
  - text: "Makes reading through `start` safe"
    why: "Reading through a raw pointer still needs `unsafe`. The marker only affects what the compiler checks."
explain: "\"The intention is that the underlying data is only valid for the lifetime 'a, so Slice should not outlive 'a.\""
```

```quiz
id: marker-variance
question: "Which marker makes `Wrapper<T>` invariant in `T`?"
options:
  - text: "`PhantomData<fn(T) -> T>`"
    correct: true
  - text: "`PhantomData<T>`"
    why: "That's covariant: `shorten_co` compiled."
  - text: "`PhantomData<fn(T)>`"
    why: "A function pointer is contravariant in what it takes, and that's all this one has."
explain: "`T` both taken and returned: covariant one way, contravariant the other, and so invariant."
```

```quiz
id: not-send
question: "What does a `PhantomData<*const ()>` field do to a struct?"
options:
  - text: "Makes it neither `Send` nor `Sync`, as a raw pointer is"
    correct: true
  - text: "Makes it 8 bytes bigger"
    why: "`PhantomData` of anything is zero-sized."
  - text: "Makes it invariant"
    why: "`*const T` is covariant. Its effect here is on the auto traits."
explain: "`thread::spawn` rejected a closure that owned one: \"`*const ()` cannot be sent between threads safely\"."
```

```quiz
id: dropck
question: "A type has `impl<T> Drop`. What does adding a `PhantomData<T>` field change for drop check?"
options:
  - text: "Nothing: the `Drop` impl already makes the checker treat it as owning `T`s"
    correct: true
  - text: "It lets the `T`s dangle while it's dropped"
    why: "That's what the unstable `#[may_dangle]` does, and only in the standard library."
  - text: "It makes the type's destructor run first"
    why: "Drop order comes from declaration order, not from fields' types."
explain: "\"adding an extra _owns_T: PhantomData<T> field is thus superfluous and accomplishes nothing, dropck-wise (it still affects variance and auto-traits)\"."
```

```command
id: explain
question: "Read the compiler's explanation of the error for a parameter no field uses."
accept: [rustc --explain E0392]
pattern: '^rustc --explain[ =]E0392$'
placeholder: rustc …
```

## Practice

```task
id: ids
title: Ids that know what they name
goal: |
  `~/lab/ids` is a library of users and orders, each known by an `Id`. An order has its own id and its user's. `totals` adds up the cents of each user's orders, by the user's id, and `name_of` finds a user's name.

  Every `Id` has the same type, so one kind can be passed for another, and `totals` does just that. Make `Id` generic over what it identifies, `Id<T>`, with a `PhantomData`, so that a user's id is an `Id<User>` and an order's an `Id<Order>`, and mixing them is a type error. Then fix what the compiler finds.

  Keep `Id::new` and `raw`. Every `Id<T>` must be `Copy`, comparable with `==`, usable as a `HashMap` key, and shown by `{:?}` as `Id(7)`, though `User` and `Order` implement none of those traits.
hints:
  - "`struct Id<T> { raw: u32, _marker: PhantomData<T> }`, and `PhantomData` as the field's value in `new`."
  - "`#[derive(Clone)]` on `Id<T>` writes `impl<T: Clone> Clone for Id<T>`, so an `Id<User>` isn't `Clone` unless `User` is. Write each impl yourself, `impl<T> Clone for Id<T>`, comparing and hashing only `raw`."
  - "`Hash` needs one method: `fn hash<H: Hasher>(&self, state: &mut H) { self.raw.hash(state) }`."
folder: /home/learner/lab/ids
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/ids/Cargo.toml ]; then
    pkg /home/learner/lab/ids
    cat > /home/learner/lab/ids/src/lib.rs <<'RS'
  use std::collections::HashMap;

  /// The number a record is known by.
  #[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
  pub struct Id {
      raw: u32,
  }

  impl Id {
      pub fn new(raw: u32) -> Id {
          Id { raw }
      }

      pub fn raw(self) -> u32 {
          self.raw
      }
  }

  pub struct User {
      pub id: Id,
      pub name: String,
  }

  pub struct Order {
      pub id: Id,
      pub user: Id,
      pub cents: u64,
  }

  /// The total of each user's orders, by the user's id.
  pub fn totals(orders: &[Order]) -> HashMap<Id, u64> {
      let mut totals = HashMap::new();
      for order in orders {
          *totals.entry(order.id).or_insert(0) += order.cents;
      }
      totals
  }

  /// The name of the user with this id.
  pub fn name_of(users: &[User], id: Id) -> Option<&str> {
      users
          .iter()
          .find(|user| user.id == id)
          .map(|user| user.name.as_str())
  }
  RS
  fi
checks:
  - name: Totals are by user, and ids copy, compare, hash and print
    run: |
      sy-test /home/learner/lab/ids <<'RS'
      use ids::{Id, Order, User, name_of, totals};
      use std::collections::HashSet;

      fn users() -> Vec<User> {
          vec![
              User {
                  id: Id::new(1),
                  name: "ana".to_string(),
              },
              User {
                  id: Id::new(2),
                  name: "bo".to_string(),
              },
          ]
      }

      fn order(id: u32, user: u32, cents: u64) -> Order {
          Order {
              id: Id::new(id),
              user: Id::new(user),
              cents,
          }
      }

      #[test]
      fn totals_by_user() {
          let orders = [order(10, 1, 250), order(11, 2, 100), order(12, 1, 50)];
          let totals = totals(&orders);
          assert_eq!(totals.len(), 2);
          assert_eq!(totals[&Id::new(1)], 300);
          assert_eq!(totals[&Id::new(2)], 100);
      }

      #[test]
      fn ids_copy_compare_hash_and_print() {
          let users = users();
          let first: Id<User> = users[0].id;
          let again = first;
          assert_eq!(first, again);
          assert_ne!(first, users[1].id);
          assert_eq!(first.raw(), 1);
          let set: HashSet<Id<User>> = users.iter().map(|user| user.id).collect();
          assert_eq!(set.len(), 2);
          assert_eq!(format!("{first:?}"), "Id(1)");
          let order_id: Id<Order> = order(7, 1, 0).id;
          assert_eq!(format!("{order_id:?}"), "Id(7)");
      }

      #[test]
      fn names() {
          let users = users();
          assert_eq!(name_of(&users, Id::new(2)), Some("bo"));
          assert_eq!(name_of(&users, Id::new(3)), None);
      }
      RS
    expect: ok
    timeout: 120
  - name: An Id<Order> can't be used as an Id<User>
    run: |
      d=/var/cache/sy-grade/ids-mix
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/ids/src /home/learner/lab/ids/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p examples && cat > examples/mix.rs <<'RS'
      use ids::{Id, Order, User};

      fn main() {
          let order: Id<Order> = Id::new(1);
          let user: Id<User> = order;
          println!("{}", user.raw());
      }
      RS
      if cargo build -q --offline --example mix 2>mix.err; then
        echo "an Id<Order> was used as an Id<User>"
      else
        grep -c -m 1 'E0308' mix.err
      fi
    expect: "1"
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/ids
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/ids
  cat > src/lib.rs <<'RS'
  use std::collections::HashMap;
  use std::fmt;
  use std::hash::{Hash, Hasher};
  use std::marker::PhantomData;

  /// The number a record of type `T` is known by.
  pub struct Id<T> {
      raw: u32,
      _marker: PhantomData<T>,
  }

  impl<T> Id<T> {
      pub fn new(raw: u32) -> Id<T> {
          Id {
              raw,
              _marker: PhantomData,
          }
      }

      pub fn raw(self) -> u32 {
          self.raw
      }
  }

  impl<T> Clone for Id<T> {
      fn clone(&self) -> Self {
          *self
      }
  }

  impl<T> Copy for Id<T> {}

  impl<T> PartialEq for Id<T> {
      fn eq(&self, other: &Self) -> bool {
          self.raw == other.raw
      }
  }

  impl<T> Eq for Id<T> {}

  impl<T> Hash for Id<T> {
      fn hash<H: Hasher>(&self, state: &mut H) {
          self.raw.hash(state);
      }
  }

  impl<T> fmt::Debug for Id<T> {
      fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
          write!(f, "Id({})", self.raw)
      }
  }

  pub struct User {
      pub id: Id<User>,
      pub name: String,
  }

  pub struct Order {
      pub id: Id<Order>,
      pub user: Id<User>,
      pub cents: u64,
  }

  /// The total of each user's orders, by the user's id.
  pub fn totals(orders: &[Order]) -> HashMap<Id<User>, u64> {
      let mut totals = HashMap::new();
      for order in orders {
          *totals.entry(order.user).or_insert(0) += order.cents;
      }
      totals
  }

  /// The name of the user with this id.
  pub fn name_of(users: &[User], id: Id<User>) -> Option<&str> {
      users
          .iter()
          .find(|user| user.id == id)
          .map(|user| user.name.as_str())
  }
  RS
  cargo build
```

```task
id: window
title: A window that can't outlive its slice
goal: |
  `~/lab/window` is a library with `Window<T>`, a view of up to `len` items of a slice from a given index, kept as a raw pointer and a length. `get(i)` reads the `i`th item of the window.

  `Window` doesn't borrow the slice, so nothing stops it from outliving it, and reading a freed `Vec`'s items. Give it a lifetime, `Window<'a, T>`, for the borrow of the slice, with a `PhantomData`, so that:

  - a `Window` can't outlive the slice it was made from;
  - an item from `get` borrows the slice, not the window, and can be kept after the window is gone;
  - a `Window<'static, T>` can be used as a `Window<'a, T>`, as a `&'static [T]` can be used as a `&'a [T]`.

  Keep the pointer and the length.
hints:
  - "The std docs' `Slice<'a, T>` has the same problem: `phantom: PhantomData<&'a T>` makes the struct act as if it held a `&'a T`."
  - "`new` takes `items: &'a [T]` and returns a `Window<'a, T>`."
  - "`get(&self, i: usize) -> Option<&'a T>`: the item lives as long as the slice. The `unsafe` block doesn't change."
folder: /home/learner/lab/window
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/window/Cargo.toml ]; then
    pkg /home/learner/lab/window
    cat > /home/learner/lab/window/src/lib.rs <<'RS'
  /// A view of up to `len` items of a slice, kept as a pointer to the first and a length.
  pub struct Window<T> {
      start: *const T,
      len: usize,
  }

  impl<T> Window<T> {
      /// The `len` items of `items` from index `from`, or as many as there are.
      pub fn new(items: &[T], from: usize, len: usize) -> Window<T> {
          let from = from.min(items.len());
          let len = len.min(items.len() - from);
          Window {
              start: items[from..].as_ptr(),
              len,
          }
      }

      pub fn len(&self) -> usize {
          self.len
      }

      pub fn is_empty(&self) -> bool {
          self.len == 0
      }

      /// The item at index `i` of the window.
      pub fn get(&self, i: usize) -> Option<&T> {
          if i < self.len {
              // SAFETY: `start` points at `len` items of the slice that `new` was given
              Some(unsafe { &*self.start.add(i) })
          } else {
              None
          }
      }
  }
  RS
  fi
checks:
  - name: Items outlive the window, and a 'static window shortens
    run: |
      sy-test /home/learner/lab/window <<'RS'
      use window::Window;

      fn shorten<'a>(window: Window<'static, u8>) -> Window<'a, u8> {
          window
      }

      #[test]
      fn reads_items() {
          let v = vec![10, 20, 30, 40];
          let w = Window::new(&v, 1, 2);
          assert_eq!(w.len(), 2);
          assert_eq!(w.get(0), Some(&20));
          assert_eq!(w.get(1), Some(&30));
          assert_eq!(w.get(2), None);
          let short = Window::new(&v, 3, 10);
          assert_eq!(short.len(), 1);
          assert!(Window::new(&v, 9, 2).is_empty());
      }

      #[test]
      fn items_outlive_the_window() {
          let names = vec![String::from("ann"), String::from("bob")];
          let second = {
              let w = Window::new(&names, 1, 1);
              w.get(0).unwrap()
          };
          assert_eq!(second, "bob");
      }

      #[test]
      fn static_windows_shorten() {
          static BYTES: [u8; 3] = [1, 2, 3];
          let w = shorten(Window::new(&BYTES, 0, 3));
          assert_eq!(w.get(2), Some(&3));
      }
      RS
    expect: ok
    timeout: 120
  - name: A Window can't outlive its Vec
    run: |
      d=/var/cache/sy-grade/window-outlive
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/window/src /home/learner/lab/window/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p examples && cat > examples/outlive.rs <<'RS'
      use window::Window;

      fn main() {
          let w;
          {
              let v = vec![1, 2, 3];
              w = Window::new(&v, 0, 3);
          }
          println!("{:?}", w.get(0));
      }
      RS
      if cargo build -q --offline --example outlive 2>outlive.err; then
        echo "a Window outlived the Vec it was made from"
      else
        grep -c -m 1 'E0597' outlive.err
      fi
    expect: "1"
    timeout: 120
  - name: Window still keeps a pointer and a length
    run: |
      grep -c -E '^    (start: \*const T|len: usize),$' /home/learner/lab/window/src/lib.rs
    expect: "2"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/window
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/window
  cat > src/lib.rs <<'RS'
  use std::marker::PhantomData;

  /// A view of up to `len` items of a slice, kept as a pointer to the first and a length.
  pub struct Window<'a, T> {
      start: *const T,
      len: usize,
      items: PhantomData<&'a T>,
  }

  impl<'a, T> Window<'a, T> {
      /// The `len` items of `items` from index `from`, or as many as there are.
      pub fn new(items: &'a [T], from: usize, len: usize) -> Window<'a, T> {
          let from = from.min(items.len());
          let len = len.min(items.len() - from);
          Window {
              start: items[from..].as_ptr(),
              len,
              items: PhantomData,
          }
      }

      pub fn len(&self) -> usize {
          self.len
      }

      pub fn is_empty(&self) -> bool {
          self.len == 0
      }

      /// The item at index `i` of the window.
      pub fn get(&self, i: usize) -> Option<&'a T> {
          if i < self.len {
              // SAFETY: `start` points at `len` items of the slice that `new` was given
              Some(unsafe { &*self.start.add(i) })
          } else {
              None
          }
      }
  }
  RS
  cargo build
```
