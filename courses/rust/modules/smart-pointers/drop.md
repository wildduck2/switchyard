---
id: drop
title: "Drop"
summary: "[[ownership]] watched values being dropped. This lesson looks at what dropping runs: a type's own `drop`, then the drop glue that drops its fields in the order they are declared. It predicts the drops inside a function and the drops of temporaries, writes a guard that cleans up on every way out of a function, and reads E0367 on the way. It uses a destructor that does real work, `BufWriter`'s, and the lint that catches `drop` on a reference. It fixes E0509, moving a field out of a type with a destructor, with `mem::take`, then meets the destructors that never run: `process::exit` and `mem::forget`. It ends with a list of a million boxes whose drop overflows the stack, and the `Drop` that fixes it."
minutes: 45
objectives:
  - "Implement `Drop`, and say what runs before and after a type's `drop` method"
  - "Predict the drop order of fields, tuple and vector elements, parameters, shadowed variables and temporaries"
  - "Write a guard type whose destructor runs on every way out of a scope, and fix E0367"
  - "Drop a value early with `drop` when its destructor does work, and know why a destructor can't report an error"
  - "Fix E0509 with `mem::take` in a method that takes `self`"
  - "Name what skips destructors, `process::exit`, `mem::forget` and an abort, and why that is still safe"
  - "Write a `Drop` that frees a long linked structure without recursion"
sources:
  - title: The Rust Programming Language, Running Code on Cleanup with the Drop Trait
    url: https://doc.rust-lang.org/book/ch15-03-drop.html
  - title: The standard library, Drop
    url: https://doc.rust-lang.org/std/ops/trait.Drop.html
  - title: The Rust Reference, Destructors
    url: https://doc.rust-lang.org/reference/destructors.html
  - title: The Rust Reference, Patterns
    url: https://doc.rust-lang.org/reference/patterns.html
  - title: The standard library, std::mem::needs_drop
    url: https://doc.rust-lang.org/std/mem/fn.needs_drop.html
  - title: The standard library, std::mem::take
    url: https://doc.rust-lang.org/std/mem/fn.take.html
  - title: The standard library, std::mem::forget
    url: https://doc.rust-lang.org/std/mem/fn.forget.html
  - title: The standard library, std::process::exit
    url: https://doc.rust-lang.org/std/process/fn.exit.html
  - title: The standard library, BufWriter
    url: https://doc.rust-lang.org/std/io/struct.BufWriter.html
  - title: Rust error codes, E0367
    url: https://doc.rust-lang.org/error_codes/E0367.html
  - title: Rust error codes, E0509
    url: https://doc.rust-lang.org/error_codes/E0509.html
  - title: The rustc book, Warn-by-default lints
    url: https://doc.rust-lang.org/rustc/lints/listing/warn-by-default.html
  - title: Learn Rust With Entirely Too Many Linked Lists, Drop
    url: https://rust-unofficial.github.io/too-many-lists/first-drop.html
resources:
  - title: Rust by Example, Drop
    url: https://doc.rust-lang.org/rust-by-example/trait/drop.html
    kind: guide
    note: "A `Drop` that prints, and a `TempFile` whose destructor deletes the file it made, with the order of the type's `drop` and its fields' spelled out in comments."
  - title: The standard library, ManuallyDrop
    url: https://doc.rust-lang.org/std/mem/struct.ManuallyDrop.html
    kind: reference
    note: "The wrapper that turns a value's automatic drop off, for unsafe code that drops it by hand, and its advice to control drop order by ordering fields instead."
---

## A destructor of your own

[[ownership]] gave a type a `Drop` implementation that printed, to watch when values are dropped, and met the two ways to end one: `drop(value)`, and not `value.drop()`, which is E0040. This module is about types like `Box` that manage something, and for those, `Drop` is where the managing ends. The Book: `Drop` "lets you customize what happens when a value is about to go out of scope", and "that code can be used to release resources like files or network connections". Its example, in a package named `drop-example`:

```console runnable
$ cargo new drop-example
    Creating binary (application) `drop-example` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
struct CustomSmartPointer {
    data: String,
}

impl Drop for CustomSmartPointer {
    fn drop(&mut self) {
        println!("Dropping CustomSmartPointer with data `{}`!", self.data);
    }
}

fn main() {
    let c = CustomSmartPointer {
        data: String::from("my stuff"),
    };
    let d = CustomSmartPointer {
        data: String::from("other stuff"),
    };
    println!("CustomSmartPointers created");
}
$ cargo run
    Blocking waiting for file lock on package cache
   Compiling drop-example v0.1.0 (/home/learner/lab/drop-example)
warning: unused variable: `c`
  --> src/main.rs:12:9
   |
12 |     let c = CustomSmartPointer {
   |         ^ help: if this is intentional, prefix it with an underscore: `_c`
   |
   = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: unused variable: `d`
  --> src/main.rs:15:9
   |
15 |     let d = CustomSmartPointer {
   |         ^ help: if this is intentional, prefix it with an underscore: `_d`

warning: `drop-example` (bin "drop-example") generated 2 warnings (run `cargo fix --bin "drop-example" -p drop-example` to apply 2 suggestions)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.49s
     Running `target/debug/drop-example`
CustomSmartPointers created
Dropping CustomSmartPointer with data `other stuff`!
Dropping CustomSmartPointer with data `my stuff`!
```

- `impl Drop for CustomSmartPointer` has one method, `drop`, which takes `&mut self` and returns nothing. "The Drop trait is included in the prelude, so we don't need to bring it into scope."
- The warnings are the ones from [[ownership]]: `c` and `d` are never read, since only their drops matter here. Prefixing the names with `_` would silence them and change nothing else.
- Nothing calls `drop`. When `main` ends, the compiler's inserted calls run it on each value, `d` first: "Variables are dropped in the reverse order of their creation, so d was dropped before c."

`drop` gets `&mut self`, not `self`: the value is still whole while the method runs, so the method can read and change it. The std docs: "When this method has been called, self has not yet been deallocated. That only happens after the method is over." If it took `self`, `self` would go out of scope at the end of `drop`, and dropping it would call `drop` again.

## Drop glue

A value's destructor is more than its `drop` method. The std docs: "This destructor consists of two components":

- "A call to Drop::drop for that value, if this special Drop trait is implemented for its type."
- "The automatically generated “drop glue” which recursively calls the destructors of all the fields of this value."

A program with both, with `Noisy`, a struct that prints its name when dropped, as the parts:

```console runnable
$ cat src/main.rs
struct Noisy(&'static str);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

struct Engine {
    name: Noisy,
    parts: Vec<Noisy>,
    belts: (Noisy, Noisy),
}

impl Drop for Engine {
    fn drop(&mut self) {
        println!("drop Engine {}, {} parts", self.name.0, self.parts.len());
    }
}

struct Car {
    engine: Engine,
    plate: Noisy,
}

fn main() {
    let car = Car {
        plate: Noisy("plate"),
        engine: Engine {
            belts: (Noisy("belt A"), Noisy("belt B")),
            parts: vec![Noisy("part 1"), Noisy("part 2")],
            name: Noisy("V8"),
        },
    };
    println!(
        "end of main: {}, {}, {}",
        car.plate.0, car.engine.name.0, car.engine.belts.0.0
    );
}
$ cargo run -q
end of main: plate, V8, belt A
drop Engine V8, 2 parts
drop V8
drop part 1
drop part 2
drop belt A
drop belt B
drop plate
```

- `Engine`'s own `drop` runs first, and every field is still there: it reads `name` and counts 2 parts.
- Then the drop glue drops `Engine`'s fields in the order the struct declares them, `name`, `parts`, `belts`, not the order the struct literal lists them in. The Reference: "The fields of a struct are dropped in declaration order."
- The `Vec` drops its elements first to last, then frees its buffer. The tuple drops its fields in order: "The fields of a tuple are dropped in order."
- `Car` has no `Drop` implementation, and its fields are dropped anyway, `engine` then `plate`. The glue is generated for every type that owns something with a destructor. The std docs: "As Rust automatically calls the destructors of all contained fields, you don't have to implement Drop in most cases."

Fields go in declaration order, the opposite of variables. When one field must outlive another, declare it after the other; the `ManuallyDrop` docs give a `Widget` whose `context` is declared last so that it's dropped after `children`.

Whether a type has a destructor at all is a question the standard library can answer, with `std::mem::needs_drop`:

```console runnable
$ cat src/main.rs
use std::mem::needs_drop;

fn main() {
    println!("i32: {}", needs_drop::<i32>());
    println!("(i32, f64): {}", needs_drop::<(i32, f64)>());
    println!("&String: {}", needs_drop::<&String>());
    println!("String: {}", needs_drop::<String>());
    println!("(i32, String): {}", needs_drop::<(i32, String)>());
    println!("Vec<i32>: {}", needs_drop::<Vec<i32>>());
    println!("Option<Box<i32>>: {}", needs_drop::<Option<Box<i32>>>());
}
$ cargo run -q
i32: false
(i32, f64): false
&String: false
String: true
(i32, String): true
Vec<i32>: true
Option<Box<i32>>: true
```

- Integers and tuples of them drop nothing. Neither does a reference: dropping a `&String` ends a borrow, and the `String` is untouched.
- `String` and `Vec<i32>` free a buffer. `(i32, String)` has no destructor of its own, and has drop glue because one of its fields does. `Option<Box<i32>>` has drop glue because it might hold a box.
- The docs: "Returns true if dropping values of type T matters." Collections use it to skip running the destructor of each element when the element type has none.

## Drops in a function

Two details of a function's drops, a parameter and a shadowed variable:

```console runnable
$ cat src/main.rs
struct Noisy(&'static str);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

fn consume(n: Noisy) {
    let inner = Noisy("inner");
    println!("consume got {}, made {}", n.0, inner.0);
}

fn main() {
    let a = Noisy("a");
    println!("made {}", a.0);
    {
        let b = Noisy("b");
        println!("made {}, end of the block", b.0);
    }
    let c = Noisy("c");
    consume(c);
    let a = Noisy("a, shadowed");
    println!("made {}, end of main", a.0);
}
$ cargo run -q
made a
made b, end of the block
drop b
consume got c, made inner
drop inner
drop c
made a, shadowed, end of main
drop a, shadowed
drop a
```

- `b` is dropped at the `}` of its block, before `c` is made, and `c` moves into `consume`, so `consume` drops it, as in [[ownership]].
- Inside `consume`, the local `inner` is dropped before the parameter `n`, though `n` came first in the source. The Reference: "All function parameters are in the scope of the entire function body, so are dropped last when evaluating the function."
- The second `let a` shadows the first, and the first value is not dropped. It's still owned by `main`, only no longer reachable by name, and lives to the end of `main` like any variable. Then the two are dropped in reverse: `a, shadowed` first.
- The rule is the Reference's: "When control flow leaves a drop scope all variables associated to that scope are dropped in reverse order of declaration (for variables) or creation (for temporaries)." A block is a drop scope, and so is a function's body.

## Temporaries

A value that no variable owns is a **temporary**. [[ownership]] dropped one with `let _ =`, and E0716 in the same module was a reference to one that had already been dropped. Each kind in one program:

```console runnable
$ cat src/main.rs
struct Noisy(&'static str);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

impl Noisy {
    fn name(&self) -> &'static str {
        self.0
    }
}

fn main() {
    let _ = Noisy("underscore");
    println!("after let _");
    let _kept = Noisy("_kept");
    println!("after let _kept");
    let name = Noisy("temporary").name();
    println!("after the statement, name = {name}");
    let r = &Noisy("borrowed");
    println!("after let r, r.0 = {}", r.0);
    println!("end of main");
}
$ cargo run -q
drop underscore
after let _
after let _kept
drop temporary
after the statement, name = temporary
after let r, r.0 = borrowed
end of main
drop borrowed
drop _kept
```

- `let _ = Noisy("underscore");` drops the value before the next line runs. `_` isn't a variable: the Reference says the wildcard pattern "does not copy, move, or borrow the value it matches." Nothing owns the `Noisy`, so it's a temporary.
- `let _kept = …` is a variable with a name that starts with `_`, which tells rustc that it's unused on purpose. It lives to the end of `main`.
- `Noisy("temporary").name()` makes a `Noisy`, calls `name` on it, and keeps the `&'static str` that `name` returns. The `Noisy` is a temporary, dropped at the end of the `let` statement: "drop temporary" comes before the next `println!`.
- `let r = &Noisy("borrowed");` borrows a temporary, and Rust keeps it alive as long as `r`, to the end of the block, so that `r` can't dangle. This is **temporary lifetime extension**. "drop borrowed" comes at the end of `main`, before `_kept`, which was made earlier.

The Reference gives the rule: "the temporary scope of an expression is the smallest scope that contains the expression and is one of the following", and the list begins "The entire function" and "A statement". [[advanced-lifetimes]] walks the whole list, with the two scopes the 2024 edition changed: `if let` and the last expression of a block.

## Guards

A value can exist only for its destructor. A **guard** does some work when it's made, and undoes it or finishes it when it's dropped, so the cleanup happens however the scope ends. A guard that runs any closure, written the first way that comes to mind:

```console runnable
$ cat src/main.rs
struct Defer<F>(F);

impl<F: FnMut()> Drop for Defer<F> {
    fn drop(&mut self) {
        (self.0)();
    }
}

fn main() {
    let _cleanup = Defer(|| println!("cleanup"));
    println!("working");
}
$ cargo build
   Compiling drop-example v0.1.0 (/home/learner/lab/drop-example)
error[E0367]: `Drop` impl requires `F: FnMut()` but the struct it is implemented for does not
 --> src/main.rs:3:9
  |
3 | impl<F: FnMut()> Drop for Defer<F> {
  |         ^^^^^^^
  |
note: the implementor must specify the same requirement
 --> src/main.rs:1:1
  |
1 | struct Defer<F>(F);
  | ^^^^^^^^^^^^^^^

error[E0367]: `Drop` impl requires `<F as FnOnce<()>>::Output == ()` but the struct it is implemented for does not
 --> src/main.rs:3:9
  |
3 | impl<F: FnMut()> Drop for Defer<F> {
  |         ^^^^^^^
  |
note: the implementor must specify the same requirement
 --> src/main.rs:1:1
  |
1 | struct Defer<F>(F);
  | ^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0367`.
error: could not compile `drop-example` (bin "drop-example") due to 2 previous errors
```

- [E0367](https://doc.rust-lang.org/error_codes/E0367.html), "`Drop` impl requires `F: FnMut()` but the struct it is implemented for does not". A type's `Drop` has to apply to every value of the type, with the bounds the struct itself declares. The error page: "it is not possible to specialize Drop to a subset of implementations of a generic type."
- The second error is the other half of the same bound. `FnMut()` asks for two things, a closure that takes no arguments and a return type, `Output`, of `()`, and rustc reports each.
- The note says the fix: "the implementor must specify the same requirement". The struct needs the bound too.

With `struct Defer<F: FnMut()>(F);`, and a function with two ways out:

```console runnable
$ cat src/main.rs
struct Defer<F: FnMut()>(F);

impl<F: FnMut()> Drop for Defer<F> {
    fn drop(&mut self) {
        (self.0)();
    }
}

fn work(fail: bool) -> Result<u32, String> {
    let _cleanup = Defer(|| println!("cleanup"));
    println!("working");
    if fail {
        return Err(String::from("failed"));
    }
    println!("done");
    Ok(42)
}

fn main() {
    println!("{:?}", work(false));
    println!("{:?}", work(true));
}
$ cargo run -q
working
done
cleanup
Ok(42)
working
cleanup
Err("failed")
```

- `(self.0)()` calls the closure in field 0. The parentheses are needed: `self.0()` would look for a method named `0`. The bound is `FnMut` because `drop` has `&mut self`: calling an `FnMut` needs only a mutable borrow, while an `FnOnce` from [[closures-and-iterators]] has to be moved out to be called, and nothing can move out of a `&mut`.
- `work(false)` returns `Ok(42)`, and `cleanup` prints before `main` prints the result: `_cleanup` is dropped as `work` returns.
- `work(true)` leaves by the early `return`, and `cleanup` runs there too. A `?` would leave the same way, and so would a panic, since unwinding drops each value as it goes, as in [[error-handling]].
- The name `_cleanup` matters. With `let _ =`, the guard would be dropped at once, and `cleanup` would print before `working`.

The standard library's guards work the same way. A `MutexGuard`, in [[concurrency]], unlocks its lock when it's dropped, and the next lesson's `Rc` lowers a count.

## A destructor that does work

`BufWriter` wraps a writer, such as a `File`, and collects small writes in memory to write them out in one go. Its destructor writes out what's left:

```console runnable
$ cat src/main.rs
use std::fs::{self, File};
use std::io::{self, BufWriter, Write};

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(File::create("notes.txt")?);
    writeln!(out, "first line")?;
    println!("before drop: {:?}", fs::read_to_string("notes.txt")?);
    drop(out);
    println!("after drop: {:?}", fs::read_to_string("notes.txt")?);
    Ok(())
}
$ cargo run -q
before drop: ""
after drop: "first line\n"
```

- After `writeln!`, the line is in the writer's buffer, not in the file, and reading the file gives `""`.
- `drop(out)` runs the destructor, which writes the buffer out, and drops the `File` inside it, which closes it. Now the file has the line. This is what dropping early is for: the reader needs the file now, not at the end of `main`.
- `drop` returns nothing, so the destructor has nowhere to report a failed write. The `BufWriter` docs: "Though dropping will attempt to flush the contents of the buffer, any errors that happen in the process of dropping will be ignored." When the error matters, call `out.flush()?` first: it returns an `io::Result`, and leaves the destructor nothing to write.

`drop` ends a value by taking ownership of it. Passing it a reference ends only the reference:

```console runnable
$ cat src/main.rs
struct CustomSmartPointer {
    data: String,
}

impl Drop for CustomSmartPointer {
    fn drop(&mut self) {
        println!("Dropping CustomSmartPointer with data `{}`!", self.data);
    }
}

fn main() {
    let c = CustomSmartPointer {
        data: String::from("some data"),
    };
    println!("CustomSmartPointer created");
    drop(&c);
    println!("CustomSmartPointer dropped before the end of main");
}
$ cargo run -q
warning: calls to `std::mem::drop` with a reference instead of an owned value does nothing
  --> src/main.rs:16:5
   |
16 |     drop(&c);
   |     ^^^^^--^
   |          |
   |          argument has type `&CustomSmartPointer`
   |
   = note: `#[warn(dropping_references)]` on by default
help: use `let _ = ...` to ignore the expression or result
   |
16 -     drop(&c);
16 +     let _ = &c;
   |

CustomSmartPointer created
CustomSmartPointer dropped before the end of main
Dropping CustomSmartPointer with data `some data`!
```

- "calls to `std::mem::drop` with a reference instead of an owned value does nothing", rustc's `dropping_references` lint, which warns by default. `drop` got a `&CustomSmartPointer` and dropped that, a reference with no destructor.
- `c` lives on, and is dropped at the end of `main`, after "dropped before the end of main" was printed.
- The help offers `let _ = &c;`, the way to write that you ignore a value on purpose. To drop `c`, pass `c` itself. Its sibling, `dropping_copy_types`, catches `drop(n)` on an `i32`, which drops a copy and leaves `n` as it was.

## Moving out of a type with a destructor

[[ownership]] moved one field out of a tuple, and Rust dropped the other field at the end of the scope. With a `Drop` implementation, that is refused. It turns up in a method that takes `self` and returns a part of it:

```console runnable
$ cat src/main.rs
struct Upload {
    name: String,
    chunks: Vec<String>,
}

impl Drop for Upload {
    fn drop(&mut self) {
        println!(
            "upload {} dropped with {} chunks",
            self.name,
            self.chunks.len()
        );
    }
}

impl Upload {
    fn into_chunks(self) -> Vec<String> {
        self.chunks
    }
}

fn main() {
    let upload = Upload {
        name: String::from("photo.jpg"),
        chunks: vec![String::from("part 1"), String::from("part 2")],
    };
    let chunks = upload.into_chunks();
    println!("got {chunks:?}");
}
$ cargo build
   Compiling drop-example v0.1.0 (/home/learner/lab/drop-example)
error[E0509]: cannot move out of type `Upload`, which implements the `Drop` trait
  --> src/main.rs:18:9
   |
18 |         self.chunks
   |         ^^^^^^^^^^^
   |         |
   |         cannot move out of here
   |         move occurs because `self.chunks` has type `Vec<String>`, which does not implement the `Copy` trait
   |
help: consider cloning the value if the performance cost is acceptable
   |
18 |         self.chunks.clone()
   |                    ++++++++

For more information about this error, try `rustc --explain E0509`.
error: could not compile `drop-example` (bin "drop-example") due to 1 previous error
```

- [E0509](https://doc.rust-lang.org/error_codes/E0509.html): "cannot move out of type `Upload`, which implements the `Drop` trait". `Upload`'s `drop` still has to run when `self` goes out of scope, and it reads `self.chunks`. Moving the field out would leave it nothing to read. The error page: "we must think of all values whose type implements the Drop trait as single units whose fields cannot be moved."
- Destructuring is refused the same way: `let Upload { name, chunks } = self;` is E0509 too.
- The help suggests cloning. That compiles, and copies every chunk to return them.

The fix leaves a value in the field's place, so that the struct stays whole for its destructor. `std::mem::take`, from [[collections]], leaves the type's default:

```console runnable
$ cat src/main.rs
struct Upload {
    name: String,
    chunks: Vec<String>,
}

impl Drop for Upload {
    fn drop(&mut self) {
        println!(
            "upload {} dropped with {} chunks",
            self.name,
            self.chunks.len()
        );
    }
}

impl Upload {
    fn into_chunks(mut self) -> Vec<String> {
        std::mem::take(&mut self.chunks)
    }
}

fn main() {
    let upload = Upload {
        name: String::from("photo.jpg"),
        chunks: vec![String::from("part 1"), String::from("part 2")],
    };
    let chunks = upload.into_chunks();
    println!("got {chunks:?}");
}
$ cargo run -q
upload photo.jpg dropped with 0 chunks
got ["part 1", "part 2"]
```

- `std::mem::take(&mut self.chunks)` returns the `Vec` and puts an empty one in the field. The docs: "Replaces dest with the default value of T, returning the previous dest value."
- `into_chunks` takes `mut self`, so that it can borrow a field of `self` mutably.
- When `into_chunks` returns, `self` is dropped, and its `drop` runs on what is left: "dropped with 0 chunks". The chunks moved out to `main`.
- For a field whose type has no `Default`, `std::mem::replace(&mut self.field, value)` leaves a value you choose. An `Option` field has its own `take`, which leaves `None`; the box lesson's stack used it.

## Destructors that don't run

Rust runs a destructor whenever a value's scope ends, including when a panic unwinds through it. Some exits end no scopes:

```console runnable
$ cat src/main.rs
struct Noisy(&'static str);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

fn main() {
    let _guard = Noisy("guard");
    println!("exiting");
    std::process::exit(3);
}
$ cargo run -q; echo "exit status $?"
exiting
exit status 3
```

- `std::process::exit(3)` ends the process with exit status 3, and "drop guard" never prints. Its docs: "no destructors on the current stack or any other thread's stack will be run". To run them, return from `main` instead, with a `Result` or an `ExitCode`.
- An abort ends the process the same way: a panic with `panic = "abort"`, from [[error-handling]], or the stack overflow at the end of this lesson.

A value can also be dropped by nobody:

```console runnable
$ cat src/main.rs
struct Noisy(&'static str);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

fn main() {
    let a = Noisy("a");
    let b = Noisy("b");
    std::mem::forget(a);
    println!("end of main, holding {}", b.0);
}
$ cargo run -q
end of main, holding b
drop b
```

- `std::mem::forget(a)` takes ownership of `a` and doesn't run its destructor, so only "drop b" prints. Anything `a` owned would never be freed: a **leak**.
- `forget` is a safe function: "forget is not marked as unsafe, because Rust's safety guarantees do not include a guarantee that destructors will always run." A leak wastes memory, but nothing can read the leaked value afterwards, so it can't corrupt anything. Three lessons from now, two `Rc`s that point at each other leak with no `forget` in sight.
- The Reference draws the conclusion: "types may not safely rely on a destructor being run for soundness." A guard is right for cleanup, and wrong as the only thing keeping memory safe. [[unsafe-rust]] comes back to this.

## A list a million long

The box lesson's stack keeps each value in a node, and each node owns the next in a `Box`. A million values:

```console runnable
$ cat src/main.rs
struct Node {
    value: i32,
    next: Option<Box<Node>>,
}

struct Stack {
    head: Option<Box<Node>>,
}

impl Stack {
    fn new() -> Self {
        Stack { head: None }
    }

    fn push(&mut self, value: i32) {
        let next = self.head.take();
        self.head = Some(Box::new(Node { value, next }));
    }

    fn pop(&mut self) -> Option<i32> {
        let node = self.head.take()?;
        self.head = node.next;
        Some(node.value)
    }

    fn peek(&self) -> Option<&i32> {
        self.head.as_ref().map(|node| &node.value)
    }
}

fn main() {
    let mut stack = Stack::new();
    for value in 0..1_000_000 {
        stack.push(value);
    }
    println!("popped {:?}, top now {:?}", stack.pop(), stack.peek());
}
$ cargo run -q
popped Some(999999), top now Some(999998)

thread 'main' (183536) has overflowed its stack
fatal runtime error: stack overflow, aborting
Aborted
```

- `pop` and `peek` work. The program crashes when `main` ends and drops `stack`: "has overflowed its stack", and the process aborts. `Aborted` is the shell reporting how it ended.
- The drop glue is recursive. Dropping the stack drops its `head` box. The box drops the `Node` inside it, then frees its memory; the node's glue drops its `next` box, which drops the next node, and so on, one call inside another a million deep, each with a stack frame. Too Many Lists: "This is recursive code, and recursive code can blow the stack!"
- The compiler can't turn the recursion into a loop, because each box is freed only after the node in it has been dropped: every frame still has work to do when the call inside it returns. Too Many Lists: "We can't drop the contents of the Box after deallocating, so there's no way to drop in a tail-recursive manner!"

The fix is a `Drop` for `Stack` that takes the nodes out one at a time:

```console runnable
$ cat src/main.rs
struct Node {
    value: i32,
    next: Option<Box<Node>>,
}

struct Stack {
    head: Option<Box<Node>>,
}

impl Stack {
    fn new() -> Self {
        Stack { head: None }
    }

    fn push(&mut self, value: i32) {
        let next = self.head.take();
        self.head = Some(Box::new(Node { value, next }));
    }

    fn pop(&mut self) -> Option<i32> {
        let node = self.head.take()?;
        self.head = node.next;
        Some(node.value)
    }

    fn peek(&self) -> Option<&i32> {
        self.head.as_ref().map(|node| &node.value)
    }
}

impl Drop for Stack {
    fn drop(&mut self) {
        let mut link = self.head.take();
        while let Some(mut node) = link {
            link = node.next.take();
        }
    }
}

fn main() {
    let mut stack = Stack::new();
    for value in 0..1_000_000 {
        stack.push(value);
    }
    println!("popped {:?}, top now {:?}", stack.pop(), stack.peek());
    drop(stack);
    println!("dropped a million nodes");
}
$ cargo run -q
popped Some(999999), top now Some(999998)
dropped a million nodes
```

- `self.head.take()` takes the first node out of the stack and leaves `None`.
- Each pass of the loop holds one node in `node`, and moves the rest of the list out of it into `link` with `node.next.take()`. At the end of the pass `node` is dropped, and its `next` is `None` by then, so dropping it frees one node and goes no deeper.
- The million nodes are freed one after another in one stack frame, and "dropped a million nodes" prints.
- The `Drop` is on `Stack`, not on `Node`, and `Node` keeps its glue, which finds only a `None` to drop. `while self.pop().is_some() {}` would work too; Too Many Lists prefers moving boxes, since `pop` moves each value out of its node, which costs more for a large value.

Anything that nests without a limit has the same problem: a list, a tree that has degenerated into one, a reply to a reply to a reply. The first task is one of those.

## Check yourself

```quiz
id: drop-then-glue
question: "`Pair` has fields `first: Noisy` and `second: Noisy`, declared in that order, and its own `Drop` prints `pair`. What does dropping a `Pair` print?"
options:
  - text: "`pair`, then `drop first`, then `drop second`"
    correct: true
  - text: "`drop first`, `drop second`, then `pair`"
    why: "The type's own `drop` runs first, while its fields are still there to use; the drop glue comes after."
  - text: "`pair`, then `drop second`, then `drop first`"
    why: "Reverse order is for variables. Fields are dropped in the order they are declared."
explain: "A destructor is the type's `drop` method, then the drop glue, which drops the fields in declaration order."
```

```quiz
id: shadow-drop
question: "A function runs `let a = Noisy(\"a\"); let b = Noisy(\"b\"); let a = Noisy(\"c\");` and returns. In what order are the three dropped?"
options:
  - text: "c, b, a"
    correct: true
  - text: "a when it's shadowed, then c, b"
    why: "Shadowing hides a variable's name. The value is still owned, and is dropped at the end of the scope."
  - text: "a, b, c"
    why: "Variables are dropped in reverse order of declaration."
explain: "Three variables, two of them named `a`, dropped in reverse: the shadowing one first, the shadowed one last."
```

```quiz
id: guard-binding
question: "`Defer` runs a closure when it's dropped. Which line keeps it alive to the end of the block?"
options:
  - text: "`let _cleanup = Defer(|| println!(\"cleanup\"));`"
    correct: true
  - text: "`let _ = Defer(|| println!(\"cleanup\"));`"
    why: "`_` binds nothing, so the `Defer` is a temporary, dropped at the end of the statement: the cleanup runs at once."
  - text: "`Defer(|| println!(\"cleanup\"));`"
    why: "An expression statement's value is a temporary too, dropped at its `;`."
explain: "A guard has to be owned by a variable to live as long as the scope. A name that starts with `_` is still a variable."
```

```quiz
id: e0367-why
question: "`struct Defer<F>(F);` with `impl<F: FnMut()> Drop for Defer<F>` is E0367. Why?"
options:
  - text: "A `Drop` impl must cover every `Defer<F>`, so it can't add a bound the struct doesn't have"
    correct: true
  - text: "`Drop` can't be implemented for a generic struct"
    why: "It can, with the struct's own bounds: `struct Defer<F: FnMut()>(F);` compiles."
  - text: "A closure can't be called inside `drop`"
    why: "It can, as `(self.0)()` did once the bounds matched."
explain: "Every value of a type is dropped the same way, so `Drop` can't be implemented for only some of a generic type's values."
```

```quiz
id: e0509-take
question: "`Upload` implements `Drop`. Which body of `fn into_chunks(mut self) -> Vec<String>` returns the chunks without copying them?"
options:
  - text: "`std::mem::take(&mut self.chunks)`"
    correct: true
  - text: "`self.chunks`"
    why: "E0509: the field can't move out, because `Upload`'s `drop` still runs on `self` afterwards."
  - text: "`let Upload { chunks, .. } = self; chunks`"
    why: "Destructuring moves the field out too: E0509."
  - text: "`self.chunks.clone()`"
    why: "It compiles, and copies every chunk, which the question rules out."
explain: "`take` leaves an empty `Vec` in the field, so `self` is still whole when its destructor runs."
```

```quiz
id: skipped-destructor
question: "`main` holds `let _guard = Noisy(\"guard\");`. In which case does `drop guard` print?"
options:
  - text: "`main` returns an `Err` from a `?`"
    correct: true
  - text: "`main` calls `std::process::exit(1)`"
    why: "`exit` ends the process at once, with no destructors run."
  - text: "`main` passes the guard to `std::mem::forget`"
    why: "`forget` takes ownership and skips the destructor."
  - text: "The program aborts on a stack overflow"
    why: "An abort ends the process without unwinding, and nothing is dropped."
explain: "Returning, even early or with an error, ends `main`'s scope and drops its values. `exit`, `forget` and aborts skip that."
```

```quiz
id: why-overflow
question: "Why does dropping a stack of a million boxed nodes overflow the stack?"
options:
  - text: "Each box drops its node before freeing it, and the node's drop glue drops the next box: a call inside a call, a million deep"
    correct: true
  - text: "The nodes are on the stack"
    why: "They are on the heap, a box each. The overflow is in the calls that drop them."
  - text: "`Box` has no destructor, so the stack frees the nodes itself"
    why: "`Box` has a destructor, and that destructor is where the recursion is."
explain: "Drop glue follows the structure, so a structure a million deep is dropped a million calls deep. A `Drop` with a loop takes the nodes apart one at a time."
```

```command
id: explain-e0509
question: "Print rustc's explanation of E0509, the error for moving a field out of a type that implements `Drop`."
accept: [rustc --explain E0509]
pattern: '^rustc --explain E0509$'
placeholder: rustc …
```

## Practice

```task
id: deep-thread
title: A thread a hundred thousand deep
goal: |
  `~/lab/crates/comments` keeps a forum's comments: a `Comment` owns its replies in a `Vec<Comment>`. It works until a bot answers its own reply a hundred thousand times. Counting that thread, measuring it and dropping it each overflow the stack, and the forum goes down. Make the crate handle a thread of any depth:

  - `count()` returns how many comments a thread holds, the one it's called on included, and `depth()` how many levels it goes down, 1 for a comment with no replies. Neither may recurse
  - `Comment` implements `Drop`, and frees a thread of any depth without recursion
  - the answers for an ordinary thread stay as they were
hints:
  - "`count` and `depth` call themselves once per level. Give each a loop and its own list of the comments still to visit: `let mut pending = vec![self];`, then `while let Some(comment) = pending.pop()`, adding the replies with `pending.extend(&comment.replies)`."
  - "For `depth`, keep each comment's level beside it: a `Vec<(&Comment, usize)>` that starts with `(self, 1)`, its replies pushed with `level + 1`."
  - "The drop glue recurses as well: the `Vec` drops each reply, whose `Vec` drops each of its replies. In `drop`, move the replies out with `std::mem::take(&mut self.replies)`, then loop: pop a comment, move its replies onto your list with `pending.append(&mut comment.replies)`, and let it go at the end of the pass. Its own `drop` then finds no replies."
  - "The tests run each deep check in a process of its own, so an overflow there fails that one test, with the overflow's message, instead of killing the rest."
folder: /home/learner/lab/crates/comments
setup: |
  @include shared/drop.sh
checks:
  - name: comments passes the tests
    run: |
      sy-test /home/learner/lab/crates/comments <<'RS'
      use comments::Comment;
      use std::process::Command;

      fn forum() -> Comment {
          let mut why = Comment::new("Why?");
          why.reply(Comment::new("The compiler finds my bugs"));
          let mut yes = Comment::new("Yes");
          yes.reply(why);
          let mut root = Comment::new("Is Rust worth learning?");
          root.reply(Comment::new("Depends"));
          root.reply(yes);
          root.reply(Comment::new("Ask me in a year"));
          root
      }

      #[test]
      fn counts_a_thread() {
          assert_eq!(forum().count(), 6);
          assert_eq!(Comment::new("alone").count(), 1);
      }

      #[test]
      fn measures_a_thread() {
          assert_eq!(forum().depth(), 4, "the deepest branch is the middle reply's");
          assert_eq!(Comment::new("alone").depth(), 1);
      }

      #[test]
      fn keeps_the_replies_in_order() {
          let root = forum();
          let texts: Vec<&str> = root.replies.iter().map(|c| c.text.as_str()).collect();
          assert_eq!(texts, ["Depends", "Yes", "Ask me in a year"]);
      }

      const DEPTH: usize = 200_000;

      // DEPTH levels; every comment but the bottom one has two replies, the next one down and
      // a "+1"
      fn deep() -> Comment {
          let mut comment = Comment::new("the bottom");
          for level in 1..DEPTH {
              let mut parent = Comment::new(&format!("reply {level}"));
              parent.reply(comment);
              parent.reply(Comment::new("+1"));
              comment = parent;
          }
          comment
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
      #[ignore = "run alone by a_deep_thread_drops"]
      fn deep_drop() {
          drop(deep());
      }

      #[test]
      #[ignore = "run alone by a_deep_thread_counts"]
      fn deep_count() {
          let thread = deep();
          assert_eq!(thread.count(), 2 * DEPTH - 1);
          // the drop is a_deep_thread_drops's to check
          std::mem::forget(thread);
      }

      #[test]
      #[ignore = "run alone by a_deep_thread_measures"]
      fn deep_depth() {
          let thread = deep();
          assert_eq!(thread.depth(), DEPTH);
          std::mem::forget(thread);
      }

      #[test]
      fn a_deep_thread_drops() {
          if let Err(why) = alone("deep_drop") {
              panic!("dropping a thread {DEPTH} levels deep failed:\n{why}");
          }
      }

      #[test]
      fn a_deep_thread_counts() {
          if let Err(why) = alone("deep_count") {
              panic!("count() on a thread {DEPTH} levels deep failed:\n{why}");
          }
      }

      #[test]
      fn a_deep_thread_measures() {
          if let Err(why) = alone("deep_depth") {
              panic!("depth() on a thread {DEPTH} levels deep failed:\n{why}");
          }
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/comments
    expect: ok
solution: |
  cd /home/learner/lab/crates/comments
  cat > src/lib.rs <<'RS'
  //! A forum's comments: each comment owns its replies.

  /// A comment and the replies to it, which are comments too.
  pub struct Comment {
      pub text: String,
      pub replies: Vec<Comment>,
  }

  impl Comment {
      /// A comment with no replies yet.
      pub fn new(text: &str) -> Comment {
          Comment {
              text: text.to_string(),
              replies: Vec::new(),
          }
      }

      /// Adds `reply` after the replies this comment already has.
      pub fn reply(&mut self, reply: Comment) {
          self.replies.push(reply);
      }

      /// How many comments the thread holds, this one included.
      pub fn count(&self) -> usize {
          let mut pending = vec![self];
          let mut count = 0;
          while let Some(comment) = pending.pop() {
              count += 1;
              pending.extend(&comment.replies);
          }
          count
      }

      /// How many levels the thread goes down: 1 for a comment with no replies.
      pub fn depth(&self) -> usize {
          let mut pending = vec![(self, 1)];
          let mut deepest = 0;
          while let Some((comment, level)) = pending.pop() {
              deepest = deepest.max(level);
              pending.extend(comment.replies.iter().map(|reply| (reply, level + 1)));
          }
          deepest
      }
  }

  impl Drop for Comment {
      fn drop(&mut self) {
          let mut pending = std::mem::take(&mut self.replies);
          while let Some(mut comment) = pending.pop() {
              pending.append(&mut comment.replies);
          }
      }
  }
  RS
  cargo build
```

```task
id: rollback-on-drop
title: A transaction that rolls back
goal: |
  `~/lab/crates/store` holds whole numbers by name. `Store::begin` starts a `Transaction`: its changes reach the store at once, and are undone unless the transaction is committed. `transfer` is written, and counts on that: it changes both accounts before it checks the balance. Write the rest of `Transaction`, so:

  - `set(key, value)` and `remove(key)` change the store now, and push the key and the value it had before, `None` if it had none, onto `undo`
  - dropping a transaction that wasn't committed undoes its changes, newest first, so the store is as it was at `begin`. That covers leaving by a `return`, a `?` or a panic
  - `commit(self)` keeps the changes
hints:
  - "`HashMap::insert` returns the value the key had before, and `HashMap::remove` the value it removed, each an `Option<i64>`: what `undo` holds."
  - "In `drop`, `while let Some((key, old)) = self.undo.pop()` takes the newest change first. `Some(value)` puts the old value back, and `None` means the key didn't exist, so remove it. Undoing the oldest first goes wrong when a key changed twice."
  - "`commit` takes `self`, so the transaction is dropped at its end and `drop` runs. Empty `undo` first and there is nothing to undo: `pub fn commit(mut self) { self.undo.clear(); }`."
  - "`std::mem::forget(self)` would skip the rollback as well, and skip freeing `undo`'s buffer with it: a leak."
folder: /home/learner/lab/crates/store
setup: |
  @include shared/drop.sh
checks:
  - name: store passes the tests
    run: |
      sy-test /home/learner/lab/crates/store <<'RS'
      use store::{Store, TransferError, transfer};

      fn bank() -> Store {
          let mut store = Store::new();
          store.set("alice", 100);
          store.set("bob", 20);
          store
      }

      #[test]
      fn changes_show_at_once() {
          let mut store = bank();
          let mut tx = store.begin();
          tx.set("alice", 70);
          tx.set("carol", 5);
          tx.remove("bob");
          assert_eq!(tx.get("alice"), Some(70));
          assert_eq!(tx.get("carol"), Some(5));
          assert_eq!(tx.get("bob"), None);
          tx.commit();
      }

      #[test]
      fn commit_keeps_the_changes() {
          let mut store = bank();
          let mut tx = store.begin();
          tx.set("alice", 70);
          tx.set("carol", 5);
          tx.remove("bob");
          tx.commit();
          assert_eq!(store.get("alice"), Some(70));
          assert_eq!(store.get("carol"), Some(5));
          assert_eq!(store.get("bob"), None);
      }

      #[test]
      fn dropping_rolls_back() {
          let mut store = bank();
          {
              let mut tx = store.begin();
              tx.set("alice", 70);
              tx.set("carol", 5);
              tx.remove("bob");
          }
          assert_eq!(store.get("alice"), Some(100));
          assert_eq!(store.get("bob"), Some(20));
          assert_eq!(store.get("carol"), None, "carol didn't exist before the transaction");
      }

      #[test]
      fn rolls_back_newest_first() {
          let mut store = bank();
          {
              let mut tx = store.begin();
              tx.set("alice", 1);
              tx.set("alice", 2);
              tx.remove("alice");
              tx.set("alice", 3);
          }
          assert_eq!(store.get("alice"), Some(100));
      }

      #[test]
      fn an_empty_transaction_changes_nothing() {
          let mut store = bank();
          store.begin().commit();
          drop(store.begin());
          assert_eq!(store.get("alice"), Some(100));
          assert_eq!(store.get("bob"), Some(20));
      }

      #[test]
      fn a_panic_rolls_back() {
          let mut store = bank();
          let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
              let mut tx = store.begin();
              tx.set("alice", 0);
              panic!("the payment service went away");
          }));
          assert!(result.is_err());
          assert_eq!(store.get("alice"), Some(100));
      }

      #[test]
      fn transfer_moves_money() {
          let mut store = bank();
          assert_eq!(transfer(&mut store, "alice", "bob", 30), Ok(()));
          assert_eq!(store.get("alice"), Some(70));
          assert_eq!(store.get("bob"), Some(50));
      }

      #[test]
      fn a_failed_transfer_changes_nothing() {
          let mut store = bank();
          assert_eq!(
              transfer(&mut store, "bob", "alice", 50),
              Err(TransferError::Insufficient {
                  needed: 50,
                  available: 20
              })
          );
          assert_eq!(
              transfer(&mut store, "alice", "dave", 10),
              Err(TransferError::NoAccount(String::from("dave")))
          );
          assert_eq!(store.get("alice"), Some(100));
          assert_eq!(store.get("bob"), Some(20));
          assert_eq!(store.get("dave"), None);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/store
    expect: ok
solution: |
  cd /home/learner/lab/crates/store
  cat > src/lib.rs <<'RS'
  //! A key-value store whose changes can be grouped into transactions.

  use std::collections::HashMap;

  /// Whole numbers by name.
  #[derive(Debug, Default)]
  pub struct Store {
      values: HashMap<String, i64>,
  }

  impl Store {
      /// An empty store.
      pub fn new() -> Store {
          Store::default()
      }

      /// The value of `key`, if it has one.
      pub fn get(&self, key: &str) -> Option<i64> {
          self.values.get(key).copied()
      }

      /// Sets `key` to `value`, outside any transaction.
      pub fn set(&mut self, key: &str, value: i64) {
          self.values.insert(key.to_string(), value);
      }

      /// Starts a transaction. Its changes are kept only if it is committed.
      pub fn begin(&mut self) -> Transaction<'_> {
          Transaction {
              store: self,
              undo: Vec::new(),
          }
      }
  }

  /// Changes to a store, made at once and undone when the transaction is dropped without a
  /// `commit`.
  pub struct Transaction<'a> {
      store: &'a mut Store,
      /// Each change's key and the value it had before, `None` if it had none, oldest first.
      undo: Vec<(String, Option<i64>)>,
  }

  impl Transaction<'_> {
      /// The value of `key`, with this transaction's changes.
      pub fn get(&self, key: &str) -> Option<i64> {
          self.store.get(key)
      }

      /// Sets `key` to `value` in the store now, and remembers what it was.
      pub fn set(&mut self, key: &str, value: i64) {
          let old = self.store.values.insert(key.to_string(), value);
          self.undo.push((key.to_string(), old));
      }

      /// Removes `key` from the store now, and remembers what it was.
      pub fn remove(&mut self, key: &str) {
          let old = self.store.values.remove(key);
          self.undo.push((key.to_string(), old));
      }

      /// Keeps the changes.
      pub fn commit(mut self) {
          self.undo.clear();
      }
  }

  impl Drop for Transaction<'_> {
      fn drop(&mut self) {
          while let Some((key, old)) = self.undo.pop() {
              match old {
                  Some(value) => {
                      self.store.values.insert(key, value);
                  }
                  None => {
                      self.store.values.remove(&key);
                  }
              }
          }
      }
  }

  /// Why a transfer failed.
  #[derive(Debug, PartialEq)]
  pub enum TransferError {
      NoAccount(String),
      Insufficient { needed: i64, available: i64 },
  }

  /// Moves `amount` from account `from` to account `to`. On failure the store is unchanged.
  pub fn transfer(store: &mut Store, from: &str, to: &str, amount: i64) -> Result<(), TransferError> {
      let mut tx = store.begin();
      let available = tx
          .get(from)
          .ok_or_else(|| TransferError::NoAccount(from.to_string()))?;
      tx.set(from, available - amount);
      let balance = tx
          .get(to)
          .ok_or_else(|| TransferError::NoAccount(to.to_string()))?;
      tx.set(to, balance + amount);
      if available < amount {
          return Err(TransferError::Insufficient {
              needed: amount,
              available,
          });
      }
      tx.commit();
      Ok(())
  }
  RS
  cargo build
```

```task
id: lock-file
title: A lock file
goal: |
  `~/lab/crates/lockfile` guards a folder's `log.txt` with a lock file, the way Git guards its index with `index.lock`: `Lock::acquire` creates `.lock` in the folder, and fails with `AlreadyExists` while the file is there. Three bugs keep it from working:

  - a `Lock` never removes `.lock`, so once the lock has been taken, nobody can take it again. Make dropping a `Lock` remove the file, including when a panic unwinds past it
  - `with_lock` lets go of the lock before it runs `f`
  - `compact` calls `append` while it still holds the lock, so `append` can't take it. Let the lock go before the `append`
hints:
  - "In `drop`, `fs::remove_file(&self.path)` returns an `io::Result`, and `drop` has no way to pass it on. `let _ = …` ignores it on purpose."
  - "`let _ = Lock::acquire(dir)?;` binds nothing, so the `Lock` is dropped at the end of that statement. Give it a name: `let _lock = …`."
  - "In `compact`, `drop(lock);` after the `fs::write` and before the `append`."
folder: /home/learner/lab/crates/lockfile
setup: |
  @include shared/drop.sh
checks:
  - name: lockfile passes the tests
    run: |
      sy-test /home/learner/lab/crates/lockfile <<'RS'
      use lockfile::{Lock, append, compact, with_lock};
      use std::fs;
      use std::io::ErrorKind;
      use std::path::PathBuf;

      // an empty folder of its own for each test
      fn folder(name: &str) -> PathBuf {
          let dir = std::env::temp_dir().join(format!("lockfile-{name}"));
          let _ = fs::remove_dir_all(&dir);
          fs::create_dir_all(&dir).unwrap();
          dir
      }

      #[test]
      fn the_lock_lasts_as_long_as_its_value() {
          let dir = folder("lasts");
          let lock = Lock::acquire(&dir).unwrap();
          assert!(dir.join(".lock").exists());
          let second = Lock::acquire(&dir).err().expect("a second acquire should fail while the first lock lives");
          assert_eq!(second.kind(), ErrorKind::AlreadyExists);
          drop(lock);
          assert!(!dir.join(".lock").exists(), "dropping the Lock should remove .lock");
          Lock::acquire(&dir).expect("the lock should be free again");
          fs::remove_dir_all(&dir).unwrap();
      }

      #[test]
      fn with_lock_holds_the_lock_while_f_runs() {
          let dir = folder("held");
          let held = with_lock(&dir, || dir.join(".lock").exists()).unwrap();
          assert!(held, ".lock was gone before f ran");
          assert!(!dir.join(".lock").exists(), ".lock is still there after with_lock");
          fs::remove_dir_all(&dir).unwrap();
      }

      #[test]
      fn appends_one_line_after_another() {
          let dir = folder("append");
          append(&dir, "first").unwrap();
          append(&dir, "second").unwrap();
          assert_eq!(fs::read_to_string(dir.join("log.txt")).unwrap(), "first\nsecond\n");
          assert!(!dir.join(".lock").exists());
          fs::remove_dir_all(&dir).unwrap();
      }

      #[test]
      fn compact_keeps_the_last_lines() {
          let dir = folder("compact");
          for n in 1..=5 {
              append(&dir, &format!("entry {n}")).unwrap();
          }
          compact(&dir, 2).unwrap();
          assert_eq!(
              fs::read_to_string(dir.join("log.txt")).unwrap(),
              "entry 4\nentry 5\ncompacted: removed 3 lines\n"
          );
          assert!(!dir.join(".lock").exists());
          fs::remove_dir_all(&dir).unwrap();
      }

      #[test]
      fn a_panic_releases_the_lock() {
          let dir = folder("panic");
          let result = std::panic::catch_unwind(|| {
              let _lock = Lock::acquire(&dir).unwrap();
              panic!("the disk is full");
          });
          assert!(result.is_err());
          assert!(!dir.join(".lock").exists(), "unwinding should drop the Lock and remove .lock");
          fs::remove_dir_all(&dir).unwrap();
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/lockfile
    expect: ok
solution: |
  cd /home/learner/lab/crates/lockfile
  cat > src/lib.rs <<'RS'
  //! A lock file: while a `Lock` lives, `.lock` exists in its folder, and nobody else can take the
  //! lock.

  use std::fs::{self, OpenOptions};
  use std::io::{self, Write};
  use std::path::{Path, PathBuf};

  /// The lock on a folder, held for as long as this value lives.
  pub struct Lock {
      path: PathBuf,
  }

  impl Lock {
      /// Takes the lock on `dir` by creating `dir/.lock`. Fails with `ErrorKind::AlreadyExists`
      /// while someone holds it.
      pub fn acquire(dir: &Path) -> io::Result<Lock> {
          let path = dir.join(".lock");
          OpenOptions::new()
              .write(true)
              .create_new(true)
              .open(&path)?;
          Ok(Lock { path })
      }
  }

  impl Drop for Lock {
      fn drop(&mut self) {
          // there is no one to report a failure to: at worst, the next `acquire` finds the file
          let _ = fs::remove_file(&self.path);
      }
  }

  /// Runs `f` while holding the lock on `dir`, and returns what `f` returns.
  pub fn with_lock<T>(dir: &Path, f: impl FnOnce() -> T) -> io::Result<T> {
      let _lock = Lock::acquire(dir)?;
      Ok(f())
  }

  /// Adds `line` to the end of `dir/log.txt`, under the lock.
  pub fn append(dir: &Path, line: &str) -> io::Result<()> {
      with_lock(dir, || {
          let mut log = OpenOptions::new()
              .create(true)
              .append(true)
              .open(dir.join("log.txt"))?;
          writeln!(log, "{line}")
      })?
  }

  /// Keeps only the last `keep` lines of `dir/log.txt`, under the lock, then appends a line saying
  /// how many it removed.
  pub fn compact(dir: &Path, keep: usize) -> io::Result<()> {
      let lock = Lock::acquire(dir)?;
      let path = dir.join("log.txt");
      let text = fs::read_to_string(&path)?;
      let lines: Vec<&str> = text.lines().collect();
      let removed = lines.len().saturating_sub(keep);
      let mut rest = String::new();
      for line in &lines[removed..] {
          rest.push_str(line);
          rest.push('\n');
      }
      fs::write(&path, rest)?;
      drop(lock);
      append(dir, &format!("compacted: removed {removed} lines"))
  }
  RS
  cargo build
```
