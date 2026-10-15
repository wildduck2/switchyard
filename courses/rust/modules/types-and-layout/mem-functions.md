---
id: mem-functions
title: "The mem functions"
summary: "`std::mem` holds the functions for moving values around in memory, and this lesson uses each where it's needed: `swap`, `replace` and `take`, which move a value out from behind a `&mut` by putting another in its place, the way to move a field out of a struct or a state out of an enum. Then `forget` and `ManuallyDrop`, which stop a destructor from running, `discriminant`, which compares an enum's variants and not their fields, and `needs_drop`."
minutes: 40
objectives:
  - "Exchange two values behind `&mut` with `mem::swap`"
  - "Move a value out from behind `&mut` with `mem::replace` and `mem::take`, and say why a plain move isn't allowed"
  - "Move an enum from one variant to the next without copying its fields"
  - "Stop a destructor from running with `mem::forget` or `ManuallyDrop`, and say why that's safe"
  - "Compare variants with `mem::discriminant`, and ask whether a type has drop glue with `mem::needs_drop`"
sources:
  - title: "std::mem"
    url: https://doc.rust-lang.org/std/mem/index.html
  - title: "std::mem::replace"
    url: https://doc.rust-lang.org/std/mem/fn.replace.html
  - title: "std::mem::take"
    url: https://doc.rust-lang.org/std/mem/fn.take.html
  - title: "std::mem::forget"
    url: https://doc.rust-lang.org/std/mem/fn.forget.html
  - title: "std::mem::ManuallyDrop"
    url: https://doc.rust-lang.org/std/mem/struct.ManuallyDrop.html
  - title: "std::mem::discriminant"
    url: https://doc.rust-lang.org/std/mem/fn.discriminant.html
resources:
  - title: "Rust Design Patterns, mem::take and mem::replace"
    url: https://rust-unofficial.github.io/patterns/idioms/mem-replace.html
    kind: article
    note: "The idiom of keeping owned values when an enum changes variant, with the clone it saves and the borrow checker error it avoids."
---

## Moving values behind a reference

`std::mem` is the module of functions about values in memory: their size, which lessons 1 to 4 used, and how they move. This lesson is about the second kind. `~/lab/memfns` is a binary for trying them.

## swap

`mem::swap` "Swaps the values at two mutable locations, without deinitializing either one":

```console runnable
$ cargo new memfns
    Creating binary (application) `memfns` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::mem;

fn main() {
    let mut a = String::from("left");
    let mut b = String::from("right");
    mem::swap(&mut a, &mut b);
    println!("a = {a}, b = {b}");

    let mut pair = (1, 2);
    mem::swap(&mut pair.0, &mut pair.1);
    println!("pair = {pair:?}");

    let mut items = [10, 20, 30];
    items.swap(0, 2);
    println!("items = {items:?}");
}
$ cargo run -q
a = right, b = left
pair = (2, 1)
items = [30, 20, 10]
```

- `a` and `b` are `String`s, and they trade places: each `String`'s pointer, capacity and length move, and the text on the heap stays where it was.
- `pair.0` and `pair.1` are two fields of one tuple. Borrowing both mutably is allowed: the compiler can see they're different fields.
- `items.swap(0, 2)` is a slice method, for two elements of one slice.

The slice method exists because `mem::swap` can't do that:

```console runnable
$ cat src/main.rs
use std::mem;

fn main() {
    let mut items = [10, 20, 30];
    mem::swap(&mut items[0], &mut items[2]);
    println!("{items:?}");
}
$ cargo build -q
error[E0499]: cannot borrow `items[_]` as mutable more than once at a time
 --> src/main.rs:5:30
  |
5 |     mem::swap(&mut items[0], &mut items[2]);
  |     --------- -------------  ^^^^^^^^^^^^^ second mutable borrow occurs here
  |     |         |
  |     |         first mutable borrow occurs here
  |     first borrow later used by call
  |
help: use `.swap()` to swap elements at the specified indices instead
  |
5 -     mem::swap(&mut items[0], &mut items[2]);
5 +     items.swap(2, 0);
  |

For more information about this error, try `rustc --explain E0499`.
error: could not compile `memfns` (bin "memfns") due to 1 previous error
```

- E0499: `&mut items[0]` and `&mut items[2]` are two mutable borrows of `items`. The compiler doesn't check that the indices differ: they're values known when the program runs.
- The help names the method that swaps within a slice, and writes the call: `items.swap(2, 0)`. The order of the two indices doesn't matter to a swap.

## Moving out of a &mut

A struct with a `String` it's filling, and a `flush` that moves the `String` into a list:

```console runnable
$ cat src/main.rs
struct Buffer {
    current: String,
    sent: Vec<String>,
}

impl Buffer {
    fn flush(&mut self) {
        let full = self.current;
        self.sent.push(full);
    }
}

fn main() {
    let mut buffer = Buffer {
        current: String::from("hello"),
        sent: Vec::new(),
    };
    buffer.flush();
}
$ cargo build -q
error[E0507]: cannot move out of `self.current` which is behind a mutable reference
 --> src/main.rs:8:20
  |
8 |         let full = self.current;
  |                    ^^^^^^^^^^^^ move occurs because `self.current` has type `String`, which does not implement the `Copy` trait
  |
help: consider borrowing here
  |
8 |         let full = &self.current;
  |                    +
help: consider cloning the value if the performance cost is acceptable
  |
8 |         let full = self.current.clone();
  |                                ++++++++

For more information about this error, try `rustc --explain E0507`.
error: could not compile `memfns` (bin "memfns") due to 1 previous error
```

- E0507: "cannot move out of `self.current` which is behind a mutable reference". `flush` has `&mut self`: it may change the `Buffer`, but the `Buffer` must be whole when the borrow ends. Moving `current` out would leave a field with nothing in it.
- A clone would compile, and copy the text. There's a way that doesn't copy: put another value in the field in the same step.

## replace and take

`mem::replace` "Moves src into the referenced dest, returning the previous dest value. Neither value is dropped." `mem::take` "Replaces dest with the default value of T, returning the previous dest value."

```console runnable
$ cat src/main.rs
use std::mem;

#[derive(Debug)]
struct Buffer {
    current: String,
    sent: Vec<String>,
}

impl Buffer {
    /// Sends the current text, and starts a new one with `next`.
    fn send_and_start(&mut self, next: &str) {
        let full = mem::replace(&mut self.current, String::from(next));
        self.sent.push(full);
    }

    /// Sends the current text, and leaves an empty one.
    fn flush(&mut self) {
        let full = mem::take(&mut self.current);
        self.sent.push(full);
    }

    /// Hands over everything sent so far.
    fn drain_sent(&mut self) -> Vec<String> {
        mem::take(&mut self.sent)
    }
}

fn main() {
    let mut buffer = Buffer {
        current: String::from("hello"),
        sent: Vec::new(),
    };
    buffer.send_and_start("second");
    println!("{buffer:?}");
    buffer.flush();
    println!("{buffer:?}");
    let sent = buffer.drain_sent();
    println!("sent {sent:?}, left {buffer:?}");

    let mut slot = Some(3);
    let taken = slot.take();
    println!("taken {taken:?}, slot {slot:?}");
}
$ cargo run -q
Buffer { current: "second", sent: ["hello"] }
Buffer { current: "", sent: ["hello", "second"] }
sent ["hello", "second"], left Buffer { current: "", sent: [] }
taken Some(3), slot None
```

- `send_and_start` replaces `current` with a new `String` holding `next`, and pushes the old one, `"hello"`, onto `sent`. The `String` moves: its text isn't copied.
- `flush` takes `current`, which leaves `String::default()`, the empty string, in its place.
- `drain_sent` takes the whole `Vec`, and leaves an empty one. The caller owns the `Vec` it gets.
- `Option::take` is `mem::take` for an `Option`: `slot.take()` gives `Some(3)` and leaves `None`.
- `take` needs `T: Default`, for the value it leaves. `replace` works for any type, since you give the value.

Neither allocates on its own: `String::new()` and `Vec::new()` don't allocate until something is pushed. The first task of this lesson uses both, and keeps a capacity with `replace`.

## Changing an enum's variant

The same problem comes up with enums. A job that's `Waiting(name)` becomes `Running(name)`, and the `name` should move from one variant to the next. `match self` gives references to the fields, not the `String`. `mem::replace` takes the whole enum out, with a placeholder in its place:

```console runnable
$ cat src/main.rs
use std::mem;

#[derive(Debug)]
enum Job {
    Waiting(String),
    Running(String),
    Done,
}

impl Job {
    /// Moves the job on a step. The name moves from one variant to the next, not copied.
    fn advance(&mut self) {
        *self = match mem::replace(self, Job::Done) {
            Job::Waiting(name) => Job::Running(name),
            Job::Running(name) => {
                println!("finished {name}");
                Job::Done
            }
            Job::Done => Job::Done,
        };
    }
}

fn main() {
    let mut job = Job::Waiting(String::from("backup"));
    for _ in 0..3 {
        println!("{job:?}");
        job.advance();
    }
    println!("{job:?}");
}
$ cargo run -q
Waiting("backup")
Running("backup")
finished backup
Done
Done
```

- `mem::replace(self, Job::Done)` moves the current `Job` out, and puts `Done` in `*self` for the moment.
- The `match` owns the old `Job`, so `Job::Waiting(name)` moves the `String` out of it, into `Job::Running(name)`. Nothing is cloned.
- `*self = ...` stores the new state, over the placeholder. `Done` has no fields, so making it costs nothing.
- The Rust Design Patterns book, this lesson's resource, has a page on this idiom, with the clone it saves.

The lesson's second task is a connection with four states, moved on this way.

`take` needs `Default`, and many types have none:

```console runnable
$ cat src/main.rs
use std::fs::File;
use std::mem;

struct Log {
    file: File,
}

fn main() {
    let mut log = Log {
        file: File::open("/etc/hostname").unwrap(),
    };
    let file = mem::take(&mut log.file);
    drop(file);
}
$ cargo build -q
error[E0277]: the trait bound `File: Default` is not satisfied
   --> src/main.rs:12:26
    |
 12 |     let file = mem::take(&mut log.file);
    |                --------- ^^^^^^^^^^^^^ the trait `Default` is not implemented for `File`
    |                |
    |                required by a bound introduced by this call
    |
note: required by a bound in `std::mem::take`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/mem/mod.rs:894:22
    |
894 | pub const fn take<T: [const] Default>(dest: &mut T) -> T {
    |                      ^^^^^^^^^^^^^^^ required by this bound in `take`

For more information about this error, try `rustc --explain E0277`.
error: could not compile `memfns` (bin "memfns") due to 1 previous error
```

- E0277: `File` doesn't implement `Default`. There's no empty `File` to leave behind.
- `replace` with a value of your choice works for any type. So does `Option<File>`, whose default is `None`: `log.file.take()` would leave `None`, and the type would say the file may be gone.

## forget

When a value goes out of scope, its destructor runs: its `Drop`, and its fields'. `mem::forget` "Takes ownership and "forgets" about the value without running its destructor":

```console runnable
$ cat src/main.rs
use std::mem;

struct Noisy(&'static str);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

fn main() {
    let a = Noisy("a");
    let b = Noisy("b");
    let c = Noisy("c");
    drop(a);
    mem::forget(b);
    let leaked: &'static mut Noisy = Box::leak(Box::new(Noisy("d")));
    println!("leaked {}", leaked.0);
    println!("end of main, c still alive: {}", c.0);
}
$ cargo run -q
drop a
leaked d
end of main, c still alive: c
drop c
```

- `drop(a)` runs `a`'s destructor: "drop a".
- `mem::forget(b)` takes `b` and never drops it: no "drop b", ever.
- `Box::leak` gives up a `Box`'s ownership and returns a `&'static mut` to its value: `d` lives until the program ends, and its destructor never runs either.
- `c` is dropped at the end of `main`, after "end of main".

A destructor that doesn't run is a leak, of memory or of whatever the value held. It's not `unsafe`, and the documentation says why: "forget is not marked as unsafe, because Rust's safety guarantees do not include a guarantee that destructors will always run. For example, a program can create a reference cycle using Rc, or call process::exit to exit without running destructors." Safe code may leak; unsafe code must not count on a destructor running.

## ManuallyDrop

`ManuallyDrop<T>` is "A wrapper to inhibit the compiler from automatically calling T's destructor. This wrapper is 0-cost.":

```console runnable
$ cat src/main.rs
use std::mem::ManuallyDrop;

struct Noisy(&'static str);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

// The fields are only here to be dropped.
#[allow(dead_code)]
struct Plain {
    first: Noisy,
    second: Noisy,
}

// The fields are only here to be dropped.
#[allow(dead_code)]
struct Leaky {
    first: ManuallyDrop<Noisy>,
    second: Noisy,
}

fn main() {
    let kept = ManuallyDrop::new(Noisy("kept"));
    println!(
        "kept is {}, {} bytes like Noisy's {}",
        kept.0,
        size_of_val(&kept),
        size_of::<Noisy>()
    );
    let back = ManuallyDrop::into_inner(kept);
    drop(back);

    drop(Plain {
        first: Noisy("plain first"),
        second: Noisy("plain second"),
    });
    drop(Leaky {
        first: ManuallyDrop::new(Noisy("leaky first")),
        second: Noisy("leaky second"),
    });

    let mut by_hand = ManuallyDrop::new(Noisy("by hand"));
    unsafe { ManuallyDrop::drop(&mut by_hand) };
    println!("end of main");
}
$ cargo run -q
kept is kept, 16 bytes like Noisy's 16
drop kept
drop plain first
drop plain second
drop leaky second
drop by hand
end of main
```

- `kept` is a `ManuallyDrop<Noisy>`, and it's 16 bytes, like a `Noisy`, a `&'static str`. "ManuallyDrop<T> is guaranteed to have the same layout and bit validity as T".
- `kept.0` reads the inner value: `ManuallyDrop` implements `Deref`.
- `ManuallyDrop::into_inner` gives the value back, and dropping that runs the destructor: "drop kept".
- `Plain`'s two fields are dropped in order. `Leaky`'s `first` is a `ManuallyDrop`, so only "drop leaky second" appears.
- `#[allow(dead_code)]` is on `Plain` and `Leaky` because their fields are never read, only dropped, and the compiler would warn about that.
- `ManuallyDrop::drop` runs the destructor in place, and it's `unsafe`: after it, the value is still there to read, and reading it would read a dropped value. "Note that accessing the value inside a ManuallyDrop<T> is safe. This means that a ManuallyDrop<T> whose content has been dropped must not be exposed through a public safe API."

`forget` and `ManuallyDrop` are mostly for unsafe code that hands a value to something else to free: a C library, or a raw pointer that will be turned back into a `Box` later.

## discriminant

`mem::discriminant` "Returns a value uniquely identifying the enum variant in v", and two of them compare equal when the variants are the same, whatever the fields:

```console runnable
$ cat src/main.rs
use std::collections::HashMap;
use std::mem::{self, Discriminant};

// The fields are only read by Debug, which dead-code analysis ignores.
#[allow(dead_code)]
#[derive(Debug)]
enum Shape {
    Circle(f64),
    Square(f64),
    Rect { w: f64, h: f64 },
}

fn main() {
    let a = Shape::Circle(1.0);
    let b = Shape::Circle(2.5);
    let c = Shape::Square(1.0);
    println!(
        "Circle(1.0) and Circle(2.5): {}",
        mem::discriminant(&a) == mem::discriminant(&b)
    );
    println!(
        "Circle(1.0) and Square(1.0): {}",
        mem::discriminant(&a) == mem::discriminant(&c)
    );
    println!("{:?}", mem::discriminant(&a));

    let shapes = [a, b, c, Shape::Rect { w: 1.0, h: 2.0 }];
    let mut counts: HashMap<Discriminant<Shape>, usize> = HashMap::new();
    for shape in &shapes {
        *counts.entry(mem::discriminant(shape)).or_default() += 1;
    }
    for shape in &shapes[1..] {
        println!(
            "{shape:?}: {} of its kind",
            counts[&mem::discriminant(shape)]
        );
    }
}
$ cargo run -q
Circle(1.0) and Circle(2.5): true
Circle(1.0) and Square(1.0): false
Discriminant(0)
Circle(2.5): 2 of its kind
Square(1.0): 1 of its kind
Rect { w: 1.0, h: 2.0 }: 1 of its kind
```

- `Circle(1.0)` and `Circle(2.5)` have equal discriminants, and `Circle(1.0)` and `Square(1.0)` don't.
- The fields are only read by the derived `Debug`, which dead-code analysis ignores, so `#[allow(dead_code)]` keeps the compiler from warning that they're never read.
- `Discriminant<Shape>` prints as `Discriminant(0)`, but the number isn't something to use: it's the compiler's, for this build. "The discriminant of an enum variant may change if the enum definition changes."
- It implements `Eq` and `Hash`, so it can be a `HashMap` key: here, a count of shapes of each kind.
- A `match` with `matches!(a, Shape::Circle(_))` tests for one variant. `discriminant` compares two values without naming any, which is what the second task's `same_state` needs.

## needs_drop

`mem::needs_drop::<T>()` "Returns true if dropping values of type T matters":

```console runnable
$ cat src/main.rs
use std::mem;

fn main() {
    println!("u64:         {}", mem::needs_drop::<u64>());
    println!("&String:     {}", mem::needs_drop::<&String>());
    println!("String:      {}", mem::needs_drop::<String>());
    println!("[u8; 16]:    {}", mem::needs_drop::<[u8; 16]>());
    println!("Vec<u8>:     {}", mem::needs_drop::<Vec<u8>>());
    println!(
        "ManuallyDrop<String>: {}",
        mem::needs_drop::<mem::ManuallyDrop<String>>()
    );
}
$ cargo run -q
u64:         false
&String:     false
String:      true
[u8; 16]:    false
Vec<u8>:     true
ManuallyDrop<String>: false
```

- `u64`, `&String` and `[u8; 16]` have nothing to drop: no `Drop`, and no fields that have one. Dropping a reference doesn't drop what it points to.
- `String` and `Vec<u8>` do: they free their memory.
- `ManuallyDrop<String>` doesn't, which is the point of it.
- The answer may be cautious: "it may return true for types that don't actually need to be dropped". It's for collections written with unsafe code, which drop their elements themselves, and can skip the loop when it does nothing.

## Check yourself

```quiz
id: swap-same
question: "`mem::swap(&mut items[0], &mut items[2])` doesn't compile. What swaps two elements of a slice?"
options:
  - text: "`items.swap(0, 2)`"
    correct: true
  - text: "`mem::swap(&mut items, &mut items)`"
    why: "That's two mutable borrows of the same thing, the same E0499."
  - text: "`unsafe { mem::swap(&mut items[0], &mut items[2]) }`"
    why: "`unsafe` doesn't switch off the borrow checker. The slice method checks the indices and does the swap inside."
explain: "The compiler can't tell two indices apart, since they're values, so it sees two `&mut` borrows of `items`."
```

```quiz
id: move-out
question: "In `fn flush(&mut self)`, why is `let full = self.current;` an error when `current` is a `String`?"
options:
  - text: "It would leave `self.current` with no value, and the `Buffer` must be whole when the `&mut` borrow ends"
    correct: true
  - text: "A `String` can never be moved"
    why: "It can be moved out of a value you own. E0507 is about moving out from behind a reference."
  - text: "`flush` should take `&self`"
    why: "With `&self` it couldn't change the buffer at all. The fix is to leave a value behind: `mem::take`."
explain: "E0507: \"cannot move out of `self.current` which is behind a mutable reference\"."
```

```quiz
id: take-vs-replace
question: "What does `mem::take(&mut self.current)` leave in `self.current`?"
options:
  - text: "`String::default()`, an empty string, which doesn't allocate"
    correct: true
  - text: "Nothing: the field is uninitialized until it's assigned"
    why: "No field is ever left without a value. `take` puts the default there in the same step."
  - text: "A copy of the old value"
    why: "Nothing is copied. The old `String` is returned, and a new, empty one takes its place."
explain: "`mem::replace(&mut self.current, value)` leaves a value you choose, and works for types with no `Default`."
```

```quiz
id: take-default
question: "Why doesn't `mem::take(&mut log.file)` compile, where `file` is a `File`?"
options:
  - text: "`take` needs `T: Default`, and there's no default `File` to leave behind"
    correct: true
  - text: "A `File` can't be moved"
    why: "It can: `mem::replace` would move it out, given another `File` to leave in its place."
  - text: "Files must be closed before they're moved"
    why: "Moving a `File` doesn't touch the file. The error is the missing `Default`."
explain: "An `Option<File>` field could be taken: its default is `None`."
```

```quiz
id: state-machine
question: "`advance(&mut self)` turns `Job::Waiting(name)` into `Job::Running(name)`. What does `mem::replace(self, Job::Done)` do for it?"
options:
  - text: "Moves the old `Job` out, so the `match` owns it and can move `name` into the new variant without a clone"
    correct: true
  - text: "Marks the job as done"
    why: "`Done` is only a placeholder: `*self = ...` overwrites it with the new state in the same function."
  - text: "Copies the job, so the original can be matched"
    why: "Nothing is copied. Matching on `*self` directly would give references, not the `String`."
explain: "This lesson's second task, the connection, works the same way."
```

```quiz
id: forget-safe
question: "Why is `mem::forget` safe, when it stops a destructor from running?"
options:
  - text: "Rust's safety guarantees don't include destructors always running: an `Rc` cycle or `process::exit` skips them too"
    correct: true
  - text: "It isn't: it's an `unsafe fn`"
    why: "It's an ordinary `fn`. The documentation explains why it isn't `unsafe`."
  - text: "It runs the destructor later, when the program exits"
    why: "It never runs. `b` was never dropped, and neither was the leaked `d`."
explain: "A leak is a bug, but not undefined behavior."
```

```quiz
id: manually-drop
question: "`struct Leaky { first: ManuallyDrop<Noisy>, second: Noisy }` is dropped. Which destructors run?"
options:
  - text: "Only `second`'s"
    correct: true
  - text: "Both, in order"
    why: "That's `Plain`. `ManuallyDrop` keeps the compiler from dropping `first`: only \"drop leaky second\" was printed."
  - text: "Neither: one `ManuallyDrop` field stops the whole struct's drop"
    why: "It only affects its own value."
explain: "To drop `first`, `unsafe { ManuallyDrop::drop(&mut leaky.first) }`, once, and never touch it again."
```

```quiz
id: manually-drop-size
question: "How big is a `ManuallyDrop<String>`?"
options:
  - text: "24 bytes, the same as `String`"
    correct: true
  - text: "25 bytes: a `String` and a flag that says whether it's been dropped"
    why: "There's no flag. \"ManuallyDrop<T> is guaranteed to have the same layout and bit validity as T\"."
  - text: "8 bytes, a pointer to the `String`"
    why: "It holds the `String` itself, not a pointer to it: `kept` was 16 bytes, like `Noisy`."
explain: "It costs nothing; it only changes what the compiler does at the end of the value's scope."
```

```quiz
id: discriminant
question: "When are `mem::discriminant(&a) == mem::discriminant(&b)` for two `Shape`s?"
options:
  - text: "When they're the same variant, whatever their fields"
    correct: true
  - text: "When they're equal"
    why: "`Circle(1.0)` and `Circle(2.5)` had equal discriminants."
  - text: "When their fields are equal"
    why: "`Circle(1.0)` and `Square(1.0)` have the same field, and different discriminants."
explain: "`Discriminant<T>` implements `Eq` and `Hash`, so it can count variants in a `HashMap`."
```

```quiz
id: needs-drop
question: "Which is `mem::needs_drop` false for?"
options:
  - text: "`&String`"
    correct: true
  - text: "`Vec<u8>`"
    why: "A `Vec` frees its buffer when it's dropped. It printed true."
  - text: "`String`"
    why: "Same as `Vec<u8>`: it has memory to free."
explain: "Dropping a reference does nothing to what it points to."
```

## Practice

```task
id: batcher
title: Handing over a full batch
goal: |
  `~/lab/batcher` is a library with `Batcher`, which collects items into batches of `size`. `push` adds an item, and gives the batch back when it's full, leaving the batcher empty for the next one. `flush` gives the items of a batch that isn't full yet, and leaves the batcher empty too. Neither compiles: each moves `self.current` out of a `&mut self`.

  Make them compile with the functions of `std::mem`, without copying the items. A batch after a full one starts with room for `size` items, as the first one does.
hints:
  - "`mem::take(&mut self.current)` gives the `Vec` and leaves `Vec::new()`, its `Default`, in its place."
  - "`mem::replace(&mut self.current, Vec::with_capacity(self.size))` gives the `Vec` and leaves the one you pass."
folder: /home/learner/lab/batcher
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/batcher/Cargo.toml ]; then
    pkg /home/learner/lab/batcher
    cat > /home/learner/lab/batcher/src/lib.rs <<'RS'
  /// Collects items into batches of `size`.
  pub struct Batcher {
      size: usize,
      current: Vec<String>,
  }

  impl Batcher {
      /// A batcher of batches of `size` items. `size` is at least 1.
      pub fn new(size: usize) -> Batcher {
          assert!(size >= 1, "a batch holds at least one item");
          Batcher {
              size,
              current: Vec::with_capacity(size),
          }
      }

      /// The items in the batch so far.
      pub fn pending(&self) -> usize {
          self.current.len()
      }

      /// Adds `item`, and gives the batch when it's full, leaving the batcher empty.
      pub fn push(&mut self, item: String) -> Option<Vec<String>> {
          self.current.push(item);
          if self.current.len() == self.size {
              let full = self.current;
              Some(full)
          } else {
              None
          }
      }

      /// Gives the items of a batch that isn't full yet, leaving the batcher empty.
      pub fn flush(&mut self) -> Vec<String> {
          self.current
      }
  }
  RS
  fi
checks:
  - name: push gives full batches, and flush the rest
    run: |
      sy-test /home/learner/lab/batcher <<'RS'
      use batcher::Batcher;

      fn s(text: &str) -> String {
          text.to_string()
      }

      #[test]
      fn batches() {
          let mut batcher = Batcher::new(2);
          assert_eq!(batcher.push(s("a")), None);
          assert_eq!(batcher.push(s("b")), Some(vec![s("a"), s("b")]));
          assert_eq!(batcher.pending(), 0);
          assert_eq!(batcher.push(s("c")), None);
          assert_eq!(batcher.push(s("d")), Some(vec![s("c"), s("d")]));
          assert_eq!(batcher.push(s("e")), None);
          assert_eq!(batcher.pending(), 1);
          assert_eq!(batcher.flush(), vec![s("e")]);
          assert_eq!(batcher.pending(), 0);
          assert!(batcher.flush().is_empty());
      }

      #[test]
      fn size_one() {
          let mut batcher = Batcher::new(1);
          assert_eq!(batcher.push(s("x")), Some(vec![s("x")]));
          assert_eq!(batcher.push(s("y")), Some(vec![s("y")]));
      }

      #[test]
      fn the_items_move() {
          let mut batcher = Batcher::new(2);
          let first = s("first");
          let at = first.as_ptr();
          batcher.push(first);
          let batch = batcher.push(s("second")).unwrap();
          assert_eq!(batch[0].as_ptr(), at, "the item was copied, not moved");
      }

      #[test]
      fn room_for_the_next_batch() {
          let mut batcher = Batcher::new(10);
          for n in 1..10 {
              assert_eq!(batcher.push(n.to_string()), None);
          }
          let full = batcher.push(s("10")).unwrap();
          assert_eq!(full.len(), 10);
          batcher.push(s("11"));
          let rest = batcher.flush();
          assert_eq!(rest, vec![s("11")]);
          assert!(rest.capacity() >= 10, "the batch after a full one started without room for 10");
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/batcher
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/batcher
  cat > src/lib.rs <<'RS'
  use std::mem;

  /// Collects items into batches of `size`.
  pub struct Batcher {
      size: usize,
      current: Vec<String>,
  }

  impl Batcher {
      /// A batcher of batches of `size` items. `size` is at least 1.
      pub fn new(size: usize) -> Batcher {
          assert!(size >= 1, "a batch holds at least one item");
          Batcher {
              size,
              current: Vec::with_capacity(size),
          }
      }

      /// The items in the batch so far.
      pub fn pending(&self) -> usize {
          self.current.len()
      }

      /// Adds `item`, and gives the batch when it's full, leaving the batcher empty.
      pub fn push(&mut self, item: String) -> Option<Vec<String>> {
          self.current.push(item);
          if self.current.len() == self.size {
              let next = Vec::with_capacity(self.size);
              Some(mem::replace(&mut self.current, next))
          } else {
              None
          }
      }

      /// Gives the items of a batch that isn't full yet, leaving the batcher empty.
      pub fn flush(&mut self) -> Vec<String> {
          mem::take(&mut self.current)
      }
  }
  RS
  cargo build
```

```task
id: connection
title: A state machine that moves its data
goal: |
  `~/lab/connection` is a library with `Conn`, a connection's state, and `Event`, what happens to it. `handle` is to move the state on with an event, and `same_state` to say whether two states are the same variant, whatever their fields. Both are `todo!()`s.

  `handle`'s moves are these, and any other event leaves the state as it is:

  - `Idle` with `Dial(host)` is `Connecting { host, attempts: 1 }`;
  - `Connecting` with `Fail` is `Connecting` with one more attempt, or, when that was the third attempt, `Closed { reason }`, where `reason` is `gave up on HOST`;
  - `Connecting` with `Up` is `Connected { host }`;
  - `Connected` with `Hangup` is `Closed { reason }`, where `reason` is `hung up on HOST`.

  The host's `String` moves from one state to the next: it isn't copied.
hints:
  - "`mem::replace(self, Conn::Idle)` takes the state out of `&mut self` by value, so a `match` on it can move its fields. Assign the new state to `*self`."
  - "Match on the pair: `match (mem::replace(self, Conn::Idle), event)`, with `(state, _) => state` last, to put an unchanged state back."
  - "`mem::discriminant(self) == mem::discriminant(other)` compares the variants, and nothing else."
folder: /home/learner/lab/connection
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/connection/Cargo.toml ]; then
    pkg /home/learner/lab/connection
    cat > /home/learner/lab/connection/src/lib.rs <<'RS'
  /// A connection's state.
  #[derive(Debug, PartialEq)]
  pub enum Conn {
      Idle,
      Connecting { host: String, attempts: u32 },
      Connected { host: String },
      Closed { reason: String },
  }

  /// What happens to a connection.
  pub enum Event {
      Dial(String),
      Fail,
      Up,
      Hangup,
  }

  impl Conn {
      /// Moves the state on with `event`. An event a state has no move for leaves it as it is.
      pub fn handle(&mut self, event: Event) {
          let _ = event;
          todo!("handle an event in {self:?}")
      }

      /// Whether `self` and `other` are the same variant, whatever their fields.
      pub fn same_state(&self, other: &Conn) -> bool {
          todo!("compare {self:?} with {other:?}")
      }
  }
  RS
  fi
checks:
  - name: handle makes every move, and ignores the rest
    run: |
      sy-test /home/learner/lab/connection <<'RS'
      use connection::{Conn, Event};

      fn connecting(host: &str, attempts: u32) -> Conn {
          Conn::Connecting { host: host.to_string(), attempts }
      }

      #[test]
      fn up_and_hangup() {
          let mut conn = Conn::Idle;
          conn.handle(Event::Dial("db".to_string()));
          assert_eq!(conn, connecting("db", 1));
          conn.handle(Event::Up);
          assert_eq!(conn, Conn::Connected { host: "db".to_string() });
          conn.handle(Event::Hangup);
          assert_eq!(conn, Conn::Closed { reason: "hung up on db".to_string() });
      }

      #[test]
      fn three_attempts() {
          let mut conn = Conn::Idle;
          conn.handle(Event::Dial("cache".to_string()));
          conn.handle(Event::Fail);
          assert_eq!(conn, connecting("cache", 2));
          conn.handle(Event::Fail);
          assert_eq!(conn, connecting("cache", 3));
          conn.handle(Event::Fail);
          assert_eq!(conn, Conn::Closed { reason: "gave up on cache".to_string() });
      }

      #[test]
      fn other_events() {
          let mut conn = Conn::Idle;
          conn.handle(Event::Up);
          conn.handle(Event::Fail);
          assert_eq!(conn, Conn::Idle);
          conn.handle(Event::Dial("a".to_string()));
          conn.handle(Event::Dial("b".to_string()));
          conn.handle(Event::Hangup);
          assert_eq!(conn, connecting("a", 1));
          conn.handle(Event::Up);
          conn.handle(Event::Dial("c".to_string()));
          conn.handle(Event::Fail);
          assert_eq!(conn, Conn::Connected { host: "a".to_string() });
      }

      #[test]
      fn the_host_moves() {
          let host = "db".to_string();
          let at = host.as_ptr();
          let mut conn = Conn::Idle;
          conn.handle(Event::Dial(host));
          conn.handle(Event::Fail);
          conn.handle(Event::Up);
          let Conn::Connected { host } = &conn else { panic!("{conn:?}") };
          assert_eq!(host.as_ptr(), at, "the host was copied, not moved");
      }
      RS
    expect: ok
    timeout: 120
  - name: same_state compares the variants only
    run: |
      sy-test /home/learner/lab/connection <<'RS'
      use connection::Conn;

      #[test]
      fn variants() {
          let a = Conn::Connecting { host: "a".to_string(), attempts: 1 };
          let b = Conn::Connecting { host: "b".to_string(), attempts: 3 };
          let up = Conn::Connected { host: "a".to_string() };
          assert!(a.same_state(&b));
          assert!(a.same_state(&a));
          assert!(!a.same_state(&up));
          assert!(Conn::Idle.same_state(&Conn::Idle));
          assert!(!Conn::Idle.same_state(&Conn::Closed { reason: String::new() }));
      }
      RS
    expect: ok
    timeout: 120
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/connection
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/connection
  cat > src/lib.rs <<'RS'
  use std::mem;

  /// A connection's state.
  #[derive(Debug, PartialEq)]
  pub enum Conn {
      Idle,
      Connecting { host: String, attempts: u32 },
      Connected { host: String },
      Closed { reason: String },
  }

  /// What happens to a connection.
  pub enum Event {
      Dial(String),
      Fail,
      Up,
      Hangup,
  }

  impl Conn {
      /// Moves the state on with `event`. An event a state has no move for leaves it as it is.
      pub fn handle(&mut self, event: Event) {
          *self = match (mem::replace(self, Conn::Idle), event) {
              (Conn::Idle, Event::Dial(host)) => Conn::Connecting { host, attempts: 1 },
              (Conn::Connecting { host, attempts }, Event::Fail) if attempts >= 3 => Conn::Closed {
                  reason: format!("gave up on {host}"),
              },
              (Conn::Connecting { host, attempts }, Event::Fail) => Conn::Connecting {
                  host,
                  attempts: attempts + 1,
              },
              (Conn::Connecting { host, .. }, Event::Up) => Conn::Connected { host },
              (Conn::Connected { host }, Event::Hangup) => Conn::Closed {
                  reason: format!("hung up on {host}"),
              },
              (state, _) => state,
          };
      }

      /// Whether `self` and `other` are the same variant, whatever their fields.
      pub fn same_state(&self, other: &Conn) -> bool {
          mem::discriminant(self) == mem::discriminant(other)
      }
  }
  RS
  cargo build
```
