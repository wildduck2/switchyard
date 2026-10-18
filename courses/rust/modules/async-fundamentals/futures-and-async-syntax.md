---
id: futures-and-async-syntax
title: "Futures and async syntax"
summary: "A future is a value that will be ready later, and `async` and `await` are how Rust code makes and waits for them. This lesson adds tokio, the runtime that runs futures, writes an async function that reads a file, and runs it with `block_on`. It reads the errors for an async `main` and for `await` outside async code, shows that a future does nothing until it's awaited, looks at the type an async function returns, and writes async blocks, `?` inside them, and async closures."
minutes: 40
objectives:
  - "Explain what a future is, and why async code needs a runtime such as tokio to run it"
  - "Write an async function, await futures inside it, and run it with `Runtime::block_on`"
  - "Read E0752 for an async `main` and E0728 for `await` outside async code"
  - "Show that futures are lazy: nothing runs until the future is awaited"
  - "Say what an `async fn` returns, and write the same function as a plain `fn` returning `impl Future`"
  - "Write async blocks, with and without `move`, use `?` inside them, and write async closures"
sources:
  - title: "The Rust Programming Language, 17. Fundamentals of Asynchronous Programming"
    url: https://doc.rust-lang.org/book/ch17-00-async-await.html
  - title: "The Rust Programming Language, 17.1 Futures and the Async Syntax"
    url: https://doc.rust-lang.org/book/ch17-01-futures-and-syntax.html
  - title: "The Rust Reference, Await expressions"
    url: https://doc.rust-lang.org/reference/expressions/await-expr.html
  - title: "The Rust Reference, Async blocks"
    url: https://doc.rust-lang.org/reference/expressions/block-expr.html#async-blocks
  - title: "The Rust Reference, Async closures"
    url: https://doc.rust-lang.org/reference/expressions/closure-expr.html#async-closures
  - title: "std, Trait std::future::Future"
    url: https://doc.rust-lang.org/std/future/trait.Future.html
resources:
  - title: "tokio, Struct tokio::runtime::Runtime"
    url: https://docs.rs/tokio/latest/tokio/runtime/struct.Runtime.html
    kind: reference
    note: "The runtime this module uses: `new`, `block_on`, and the `Builder` for other configurations."
  - title: "Asynchronous Programming in Rust, Async and await"
    url: https://rust-lang.github.io/async-book/part-guide/async-await.html
    kind: article
    note: "The Async Book's own introduction to async functions, `await`, and the runtime."
  - title: "The trpl crate"
    url: https://docs.rs/trpl
    kind: reference
    note: "The Book's helper crate. It re-exports the tokio and futures items this module uses under shorter names, such as `trpl::block_on`."
---

## Async and runtimes

Some work takes a while because it waits: for a file, for the network, for a timer. "It would be nice if we could do something else while we're waiting for those long-running processes to complete." Threads are one answer. Async is the other: "Any point where you await a future within an async block or function is a potential spot for that block or function to pause and resume."

"A future is a value that may not be ready now but will become ready at some point in the future." A future does nothing by itself. Something has to keep asking it whether it's ready, and run the code after each `await`: that's a runtime. Rust's standard library defines `Future`, but has no runtime, so programs take one from a crate. This module uses tokio, "the most widely used async runtime in Rust today", with the futures crate's helpers.

The Book uses `trpl`, a crate that "re-exports all the types, traits, and functions you'll need, primarily from the futures and tokio crates." This module uses those two crates directly, so the names here are the ones real programs use. Where the Book writes `trpl::block_on`, this module writes `Runtime::block_on`, which is what `trpl::block_on` calls.

```console runnable
$ cargo new hello_async
    Creating binary (application) `hello_async` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cargo add tokio -F rt-multi-thread,time,fs
    Updating crates.io index
      Adding tokio v1.53.3 to dependencies
             Features:
             + fs
             + rt
             + rt-multi-thread
             + time
             - bytes
             - full
             - io-std
             - io-uring
             - io-util
             - libc
             - macros
             - mio
             - net
             - parking_lot
             - process
             - schedule-latency
             - signal
             - signal-hook-registry
             - socket2
             - sync
             - taskdump
             - test-util
             - tokio-macros
             - tracing
             - windows-sys
    Updating crates.io index
     Locking 2 packages to highest Rust 1.99.0 compatible versions
$ sed -n '/^\[dependencies\]/,$p' Cargo.toml
[dependencies]
tokio = { version = "1.53.3", features = ["rt-multi-thread", "time", "fs"] }
```

- `cargo add tokio -F rt-multi-thread,time,fs` added tokio and turned on three of its features. Tokio has no default features: a program asks for what it uses.
- `+ rt` came with `rt-multi-thread`, which needs it. `rt` is the runtime, `rt-multi-thread` its scheduler with several worker threads, `time` the timers such as `sleep`, and `fs` the file functions.
- The `-` features are off. `full` would turn on all of them; the tokio module uses it.

## An async function

A function marked `async` can `await` other futures. This one reads a file with tokio's `read_to_string` and returns its first heading:

```console runnable
$ head -n 1 notes/*.md
==> notes/plain.md <==
Just a line, and no heading.

==> notes/rust.md <==
# Rust
$ cat src/main.rs
use std::io;

// the text of the first line that starts with "# "
async fn first_heading(path: &str) -> io::Result<Option<String>> {
    let text = tokio::fs::read_to_string(path).await?;
    Ok(text.lines().find_map(|line| line.strip_prefix("# ")).map(String::from))
}

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        for path in ["notes/rust.md", "notes/plain.md", "notes/missing.md"] {
            match first_heading(path).await {
                Ok(Some(heading)) => println!("{path}: {heading}"),
                Ok(None) => println!("{path}: no heading"),
                Err(e) => println!("{path}: {e}"),
            }
        }
    });
}
$ cargo run -q
notes/rust.md: Rust
notes/plain.md: no heading
notes/missing.md: No such file or directory (os error 2)
```

- `first_heading` is an `async fn`. Calling it doesn't read anything yet: it returns a future, and `.await` runs it to the end and gives its output, an `io::Result<Option<String>>`.
- `tokio::fs::read_to_string(path).await` is the async version of `std::fs::read_to_string`. The `?` after the `.await` works as it does anywhere: the error returns from `first_heading`.
- "Notice that Rust's await keyword goes after the expression you're awaiting, not before it." So `read_to_string(path).await?` reads left to right: call, wait, then check the error.
- `main` isn't async. It makes a runtime with `Runtime::new()`, which "results in the multi threaded scheduler, I/O driver, and time driver being initialized", and hands it a future with `block_on`, which "Runs a future to completion on the Tokio runtime. This is the runtime's entry point."
- The future given to `block_on` is an `async { … }` block, so the loop inside can `await` each call in turn. The three lines came out in the loop's order: each call finished before the next started.
- `notes/missing.md` doesn't exist. The error came back through the `?` inside `first_heading`, as `Err`, and `main` printed it.

tokio's `read_to_string` "is implemented by running the equivalent blocking operation on a separate thread pool using spawn_blocking." Files on Linux have no truly non-blocking reads, so tokio reads them on other threads, and the future waits for the result without blocking the runtime.

## main can't be async

`main` is where the program starts, so nothing could run the future an async `main` would return:

```console runnable
$ cat src/main.rs
async fn main() {
    println!("hello");
}
$ cargo build -q
error[E0752]: `main` function is not allowed to be `async`
 --> src/main.rs:1:1
  |
1 | async fn main() {
  | ^^^^^^^^^^^^^^^ `main` function is not allowed to be `async`

For more information about this error, try `rustc --explain E0752`.
error: could not compile `hello_async` (bin "hello_async") due to 1 previous error
```

- [E0752](https://doc.rust-lang.org/error_codes/E0752.html): "fn main() or the specified start function is not allowed to be async. Not having a correct async runtime library setup may cause this error."
- "Some runtimes provide macros so you can write an async main function. Those macros rewrite async fn main() { ... } to be a normal fn main". Tokio's is `#[tokio::main]`, which needs its `macros` feature. The tokio module uses it; here `main` makes the runtime itself.

## await only in async code

"Await expressions are legal only within an async context, like an async fn, async closure, or async block." `main` isn't one:

```console runnable
$ cat src/main.rs
async fn answer() -> u32 {
    42
}

fn main() {
    let n = answer().await;
    println!("{n}");
}
$ cargo build -q
error[E0728]: `await` is only allowed inside `async` functions and blocks
 --> src/main.rs:6:22
  |
5 | fn main() {
  | --------- this is not `async`
6 |     let n = answer().await;
  |                      ^^^^^ only allowed inside `async` functions and blocks

For more information about this error, try `rustc --explain E0728`.
error: could not compile `hello_async` (bin "hello_async") due to 1 previous error
```

- [E0728](https://doc.rust-lang.org/error_codes/E0728.html): `await` is only allowed inside `async` functions and blocks. The second label, ``this is not `async` ``, points at `main`, the function that would have to be async for the `await` to be allowed.
- The fix is the one in the first program: await inside an `async` block, and give the block to `block_on`.

## Futures are lazy

"futures in Rust are lazy: they don't do anything until you ask them to with the await keyword." This program makes two futures and awaits one:

```console runnable
$ cat src/main.rs
async fn greet(name: &str) {
    println!("hello, {name}");
}

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    runtime.block_on(async {
        greet("never"); // made, and dropped without an await
        let later = greet("later"); // made now, run at its await
        println!("before the await");
        later.await;
        println!("after the await");
    });
}
$ cargo run -q
warning: unused implementer of `Future` that must be used
 --> src/main.rs:8:9
  |
8 |         greet("never"); // made, and dropped without an await
  |         ^^^^^^^^^^^^^^
  |
  = note: futures do nothing unless you `.await` or poll them
  = note: `#[warn(unused_must_use)]` (part of `#[warn(unused)]`) on by default

before the await
hello, later
after the await
```

- `greet("never")` made a future and dropped it at the `;`. The compiler warned, ``unused implementer of `Future` that must be used``, with the note ``futures do nothing unless you `.await` or poll them``. `hello, never` was never printed.
- `let later = greet("later")` made a future and kept it. Nothing printed yet: `before the await` came first.
- `later.await` ran it: `hello, later`, then `after the await`.
- This is like iterators: "Iterators do nothing unless you call their next method". A thread starts as soon as it's spawned. A future starts when it's awaited.

## What an async fn returns

"In Rust, futures are types that implement the Future trait." An `async fn` returns one, and so can a plain `fn`:

```console runnable
$ cat src/main.rs
async fn double(n: u32) -> u32 {
    n * 2
}

// what `async fn double` means: a plain fn that returns a future
fn double_too(n: u32) -> impl Future<Output = u32> {
    async move { n * 2 }
}

fn main() {
    let a = double(4);
    let b = double_too(5);
    println!("a: {}, {} bytes", std::any::type_name_of_val(&a), size_of_val(&a));
    println!("b: {}, {} bytes", std::any::type_name_of_val(&b), size_of_val(&b));

    let runtime = tokio::runtime::Runtime::new().unwrap();
    let (x, y) = runtime.block_on(async { (a.await, b.await) });
    println!("{x} {y}");
}
$ cargo run -q
a: hello_async::double::{{closure}}, 8 bytes
b: hello_async::double_too::{{closure}}, 8 bytes
8 10
```

- `double_too` is a plain function that returns `impl Future<Output = u32>`, the type of its `async move` block. Calling `double(4)` and calling `double_too(5)` both give a future, and both futures were awaited the same way.
- `Future` needs no `use`: the 2024 edition's prelude has it.
- The type names end in `{{closure}}`: the compiler made an anonymous type for each, as it does for closures. An async block "is a variant of a block expression which evaluates to a future", and "its immediate effect is to produce and return an anonymous type."
- Each future is 8 bytes: `n`, a `u32`, and room to record where it is. "The future type that rustc generates is roughly equivalent to an enum with one variant per await point". The Future trait lesson builds one of those by hand.
- `Output = u32` is the future's result type, the type of `.await`. `double(4).await` gave 8 and `double_too(5).await` gave 10.

## Async blocks

"Async blocks capture variables from their environment using the same capture modes as closures." Without `move`, they borrow what they can; with `move`, they take ownership:

```console runnable
$ cat src/main.rs
fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    let name = String::from("Ferris");
    let greeting = String::from("hello");

    let borrowing = async { name.len() }; // borrows name
    let owning = async move { format!("{greeting}, world") }; // takes greeting

    let (len, text) = runtime.block_on(async { (borrowing.await, owning.await) });
    println!("{len} {text}");
    println!("name is still here: {name}");
}
$ cargo run -q
6 hello, world
name is still here: Ferris
```

- `borrowing` only reads `name`, so it borrows it. After the futures ran, `main` printed `name` again.
- `owning` is `async move`, so `greeting` moved into the future. Using `greeting` in `main` afterwards would be E0382, as with a `move` closure.
- Neither block ran until the outer block awaited them. Their results came back as a tuple, `6` and `hello, world`.

## ? in an async block

"Async blocks act like a function boundary, much like closures." So `?` inside one returns from the block, and the error becomes the future's output. But the block has no return type to say which error:

```console runnable
$ cat src/main.rs
fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    let parsed = async {
        let n: u32 = "21".parse()?;
        Ok(n * 2)
    };
    println!("{:?}", runtime.block_on(parsed));
}
$ cargo build -q
error[E0282]: type annotations needed
 --> src/main.rs:5:9
  |
5 |         Ok(n * 2)
  |         ^^ cannot infer type of the type parameter `E` declared on the enum `Result`
  |
help: consider specifying the generic arguments
  |
5 |         Ok::<u32, E>(n * 2)
  |           ++++++++++

For more information about this error, try `rustc --explain E0282`.
error: could not compile `hello_async` (bin "hello_async") due to 1 previous error
$ cat src/main.rs
use std::num::ParseIntError;

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    let parsed = async {
        let n: u32 = "21".parse()?;
        Ok::<u32, ParseIntError>(n * 2)
    };
    println!("{:?}", runtime.block_on(parsed));
}
$ cargo run -q
Ok(42)
```

- [E0282](https://doc.rust-lang.org/error_codes/E0282.html): type annotations needed. `?` converts the error with `From` into whatever error type the block returns, and nothing says what that is.
- The `help` suggests `Ok::<u32, E>(n * 2)`. With `E` as `ParseIntError`, the error type of `"21".parse::<u32>()`, the block compiles, and printed `Ok(42)`.
- In an `async fn`, the signature gives the type, and `?` needs nothing more, as in `first_heading`.

## Async closures

An async closure is written `async |args| body`. "Calling the async closure does not perform any work, but instead evaluates to a value that implements Future". Functions take them with the `AsyncFn` traits, "An async-aware version of the Fn trait":

```console runnable
$ cat src/main.rs
use std::time::Duration;

// calls an async closure twice, feeding the first result to the second call
async fn twice(f: impl AsyncFn(u32) -> u32, n: u32) -> u32 {
    let once = f(n).await;
    f(once).await
}

fn main() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    let step = 10;
    let add_step = async |n: u32| -> u32 {
        tokio::time::sleep(Duration::from_millis(10)).await;
        n + step
    };
    runtime.block_on(async {
        println!("once: {}", add_step(1).await);
        println!("twice: {}", twice(&add_step, 1).await);
    });
}
$ cargo run -q
once: 11
twice: 21
```

- `add_step` borrows `step` and sleeps 10 milliseconds with `tokio::time::sleep`, which "Waits until duration has elapsed". `add_step(1).await` gave 11.
- `twice` takes `impl AsyncFn(u32) -> u32` and calls it twice, awaiting each call. `twice(&add_step, 1)` gave 1 + 10 + 10 = 21.
- `&add_step` passed a reference, so `add_step` could still be used afterwards. A reference to an `AsyncFn` closure is an `AsyncFn` too.
- `AsyncFnMut` is for closures that change what they capture, and `AsyncFnOnce` for closures that can be called once, as with `FnMut` and `FnOnce`. The retry task below uses `AsyncFnMut`.

## Check yourself

```quiz
id: why-runtime
question: "Why does an async program need a crate such as tokio?"
options:
  - text: "The standard library defines `Future` but not a runtime, and something has to poll the futures"
    correct: true
  - text: "`async` and `await` are defined by tokio, not by the language"
    why: "They are keywords of the language, and `Future` is in std. Only the runtime comes from a crate."
  - text: "Futures can only run on tokio's threads, never on `main`'s"
    why: "`block_on` ran the futures on the thread that called it, `main`'s. A runtime can also use other threads."
explain: "The Book's `trpl::block_on` makes a tokio runtime and calls its `block_on`, as `main` does here."
```

```quiz
id: lazy-greet
question: "`greet(\"never\");` is a statement in an async block, and `greet` is an `async fn` that prints. What happens?"
options:
  - text: "Nothing is printed, and the compiler warns that the future is unused"
    correct: true
  - text: "It prints at once, since the function was called"
    why: "Calling an async fn only makes the future, and the warning's note says it: futures do nothing unless they're awaited or polled."
  - text: "It prints later, when the runtime gets to it"
    why: "The future was dropped at the `;`. A dropped future never runs."
explain: "A future runs when it's awaited, or when a runtime is given it, such as by `block_on` or by spawning it."
```

```quiz
id: async-main
question: "Why is `async fn main()` E0752?"
options:
  - text: "`main` is where the program starts, so nothing would be there to run the future it returns"
    correct: true
  - text: "`main` can't return a value"
    why: "`main` can return a `Result`. The problem is the future: something has to poll it."
  - text: "`async` is only allowed on methods"
    why: "`first_heading` was an async free function. Only `main` is the exception."
explain: "Macros such as `#[tokio::main]` rewrite it into a plain `main` that makes a runtime and calls `block_on`."
```

```quiz
id: async-fn-type
question: "What does `async fn double(n: u32) -> u32` return when called?"
options:
  - text: "A future whose `Output` is `u32`, an anonymous type that implements `Future<Output = u32>`"
    correct: true
  - text: "A `u32`, once the runtime has computed it"
    why: "That's what awaiting it gives. The call itself returned `hello_async::double::{{closure}}`, a future."
  - text: "A `Box<dyn Future<Output = u32>>`"
    why: "Nothing is boxed. The future was 8 bytes, on the stack."
explain: "`fn double_too(n: u32) -> impl Future<Output = u32>` with an `async move` block is the same thing written by hand."
```

```quiz
id: block-move
question: "`let owning = async move { format!(\"{greeting}, world\") };` What happens to `greeting`, a `String`?"
options:
  - text: "It moves into the future when the block is made, so `main` can't use it afterwards"
    correct: true
  - text: "It moves when the future is awaited"
    why: "The capture happens when the async block is evaluated, as for a `move` closure. The future holds `greeting` from then on."
  - text: "Nothing: async blocks always borrow"
    why: "Without `move` they borrow when they can, as `borrowing` did with `name`. `move` forces a move."
explain: "\"async move { .. } blocks however will move all referenced variables into the resulting future.\""
```

```quiz
id: question-mark-block
question: "In an `async` block, `let n: u32 = \"21\".parse()?;` followed by `Ok(n * 2)` is E0282. Why?"
options:
  - text: "`?` returns from the block, and nothing says what the block's error type is"
    correct: true
  - text: "`?` isn't allowed in async blocks"
    why: "It is. `Ok::<u32, ParseIntError>(n * 2)` made it compile, and it printed `Ok(42)`."
  - text: "`?` would return from `main`, which returns `()`"
    why: "\"the ? operator and return expressions both affect the output of the future, not the enclosing function\"."
explain: "Naming the `Result`'s types on the last expression gives the block its type. An `async fn`'s signature does that already."
```

```quiz
id: async-closure-call
question: "`let add_step = async |n: u32| n + step;` What does `add_step(1)` evaluate to?"
options:
  - text: "A future, which gives 11 when awaited"
    correct: true
  - text: "11"
    why: "\"Calling the async closure does not perform any work\". It gives a future, and `.await` gave 11."
  - text: "A closure that returns 11"
    why: "The call already happened. Its result is the future of the body."
explain: "A function that takes one writes `impl AsyncFn(u32) -> u32`, as `twice` did."
```

```command
id: add-tokio
question: "Add tokio to the package with Cargo, with its `rt-multi-thread`, `time` and `fs` features."
accept: ["cargo add tokio -F rt-multi-thread,time,fs", "cargo add tokio --features rt-multi-thread,time,fs"]
pattern: '^cargo add tokio (-F|--features) ?[" ]?(rt-multi-thread|time|fs)([ ,](rt-multi-thread|time|fs)){2}"?$'
placeholder: cargo add tokio …
```

```command
id: explain-e0728
question: "Ask the compiler for the long explanation of E0728, the error for `await` outside async code."
accept: ["rustc --explain E0728"]
pattern: '^rustc --explain E0728$'
placeholder: rustc …
```

## Practice

```task
id: async-heading
title: An async heading reader
goal: |
  `~/lab/headings` prints the first heading of each file in `notes/`. `first_heading`, in `src/lib.rs`, reads the file with `std::fs::read_to_string`, which blocks the thread until the file is read.

  Make `first_heading` an `async fn` that reads the file with tokio's `read_to_string`, with the same signature otherwise. Change `main` to run the loop on a tokio runtime, awaiting each call. tokio is already a dependency. `cargo run` prints the same as before:

  ```
  notes/rust.md: Rust
  notes/async.md: Async Rust
  notes/plain.md: no heading
  notes/missing.md: No such file or directory (os error 2)
  ```
hints:
  - "`tokio::fs::read_to_string(path).await?` reads the file without blocking the runtime."
  - "`tokio::runtime::Runtime::new().unwrap().block_on(async { ... })` runs an async block, and the loop goes inside it."
folder: /home/learner/lab/headings
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/headings/Cargo.toml ]; then
    pkg /home/learner/lab/headings
    mkdir -p /home/learner/lab/headings/notes
    printf '# Rust\n\nA language empowering everyone.\n' > /home/learner/lab/headings/notes/rust.md
    printf 'Notes on futures.\n# Async Rust\n## Futures\n' > /home/learner/lab/headings/notes/async.md
    printf 'Just a line, and no heading.\n' > /home/learner/lab/headings/notes/plain.md
    cat > /home/learner/lab/headings/src/lib.rs <<'RS'
  use std::io;

  /// The text of the first line of the file that starts with "# ", without it, or None.
  pub fn first_heading(path: &str) -> io::Result<Option<String>> {
      let text = std::fs::read_to_string(path)?;
      Ok(text.lines().find_map(|line| line.strip_prefix("# ")).map(String::from))
  }
  RS
    cat > /home/learner/lab/headings/src/main.rs <<'RS'
  fn main() {
      for path in ["notes/rust.md", "notes/async.md", "notes/plain.md", "notes/missing.md"] {
          match headings::first_heading(path) {
              Ok(Some(heading)) => println!("{path}: {heading}"),
              Ok(None) => println!("{path}: no heading"),
              Err(e) => println!("{path}: {e}"),
          }
      }
  }
  RS
  fi
checks:
  - name: cargo run prints each file's heading
    run: |
      cd /home/learner/lab/headings || exit 1
      cargo run -q 2>/var/cache/sy-grade/headings.err || grep -m 1 -E '^error' /var/cache/sy-grade/headings.err
    expect: |
      notes/rust.md: Rust
      notes/async.md: Async Rust
      notes/plain.md: no heading
      notes/missing.md: No such file or directory (os error 2)
    timeout: 300
  - name: first_heading returns a future, run by a runtime
    run: |
      # a test of the learner's library: the call must be a future that block_on can run
      d=/var/cache/sy-grade/headings
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/headings/src /home/learner/lab/headings/notes /home/learner/lab/headings/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/is_async.rs <<'RS'
      #[test]
      fn first_heading_is_a_future() {
          let runtime = tokio::runtime::Runtime::new().unwrap();
          let future = headings::first_heading("notes/async.md");
          let heading: std::io::Result<Option<String>> = runtime.block_on(future);
          assert_eq!(heading.unwrap().as_deref(), Some("Async Rust"));
      }
      RS
      if cargo test -q --test is_async >/dev/null 2>&1; then echo "first_heading is async"; else echo "first_heading isn't an async fn with the same output"; fi
    expect: "first_heading is async"
    timeout: 300
  - name: lib.rs reads with tokio, not std::fs
    run: |
      f=/home/learner/lab/headings/src/lib.rs
      if grep -q 'std::fs' $f; then echo "lib.rs still uses std::fs"; elif grep -q 'tokio::fs' $f; then echo "reads with tokio::fs"; else echo "no tokio::fs in lib.rs"; fi
    expect: "reads with tokio::fs"
    timeout: 30
solution: |
  cd /home/learner/lab/headings
  cat > src/lib.rs <<'RS'
  use std::io;

  /// The text of the first line of the file that starts with "# ", without it, or None.
  pub async fn first_heading(path: &str) -> io::Result<Option<String>> {
      let text = tokio::fs::read_to_string(path).await?;
      Ok(text.lines().find_map(|line| line.strip_prefix("# ")).map(String::from))
  }
  RS
  cat > src/main.rs <<'RS'
  fn main() {
      let runtime = tokio::runtime::Runtime::new().unwrap();
      runtime.block_on(async {
          for path in ["notes/rust.md", "notes/async.md", "notes/plain.md", "notes/missing.md"] {
              match headings::first_heading(path).await {
                  Ok(Some(heading)) => println!("{path}: {heading}"),
                  Ok(None) => println!("{path}: no heading"),
                  Err(e) => println!("{path}: {e}"),
              }
          }
      });
  }
  RS
  cargo run
```

```task
id: await-in-order
title: Awaited in order
goal: |
  `~/lab/steps` makes three futures, one per step of making tea, and awaits only two of them, in the wrong order. `cargo build` warns that one is unused.

  Without changing or moving the three `let` lines, make `cargo run` print the steps in order:

  ```
  boil the water
  brew the tea
  pour it
  ```

  and `cargo build` print no warnings.
hints:
  - "A future runs when it's awaited, so the order of the `.await`s is the order of the output."
folder: /home/learner/lab/steps
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/steps/Cargo.toml ]; then
    pkg /home/learner/lab/steps
    cat > /home/learner/lab/steps/src/main.rs <<'RS'
  async fn step(name: &str) {
      println!("{name}");
  }

  fn main() {
      let runtime = tokio::runtime::Runtime::new().unwrap();
      runtime.block_on(async {
          let boil = step("boil the water");
          let brew = step("brew the tea");
          let pour = step("pour it");
          pour.await;
          boil.await;
      });
  }
  RS
  fi
checks:
  - name: cargo run prints the three steps in order
    run: |
      cd /home/learner/lab/steps || exit 1
      cargo run -q 2>/var/cache/sy-grade/steps.err || grep -m 1 -E '^error' /var/cache/sy-grade/steps.err
    expect: |
      boil the water
      brew the tea
      pour it
    timeout: 300
  - name: The three let lines are there, in their order
    run: |
      f=/home/learner/lab/steps/src/main.rs
      grep -n -F -e 'let boil = step("boil the water");' -e 'let brew = step("brew the tea");' -e 'let pour = step("pour it");' $f | sed 's/:.*let \([a-z]*\).*/ \1/' | sort -n | awk '{printf "%s ", $2} END {print ""}'
    expect: "boil brew pour "
    timeout: 30
  - name: cargo build prints no warnings
    run: |
      cd /home/learner/lab/steps || exit 1
      touch src/main.rs
      echo "warnings: $(cargo build 2>&1 | grep -c '^warning')"
    expect: "warnings: 0"
    timeout: 300
solution: |
  cd /home/learner/lab/steps
  cat > src/main.rs <<'RS'
  async fn step(name: &str) {
      println!("{name}");
  }

  fn main() {
      let runtime = tokio::runtime::Runtime::new().unwrap();
      runtime.block_on(async {
          let boil = step("boil the water");
          let brew = step("brew the tea");
          let pour = step("pour it");
          boil.await;
          brew.await;
          pour.await;
      });
  }
  RS
  cargo run
```

```task
id: retry
title: Retry with an async closure
goal: |
  `~/lab/retry` has a library function to write, in `src/lib.rs`:

  ```rust
  pub async fn retry<F>(times: u32, mut attempt: F) -> Result<u32, String>
  where
      F: AsyncFnMut() -> Result<u32, String>,
  ```

  It calls `attempt` and awaits it, up to `times` times, and stops at the first `Ok`. It returns that `Ok`, or the last `Err` if every attempt failed. With `times` of 0 it calls nothing, and returns `Err("no attempts")`.

  `main` passes an async closure that fails twice. `cargo run` prints:

  ```
  Ok(30) after 3 calls
  ```
hints:
  - "`attempt().await` calls the closure and awaits its future. `AsyncFnMut` lets it change `calls`, which it captures."
  - "Start with `let mut last = Err(String::from(\"no attempts\"));`, and replace it with each attempt's result."
folder: /home/learner/lab/retry
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/retry/Cargo.toml ]; then
    pkg /home/learner/lab/retry
    cat > /home/learner/lab/retry/src/lib.rs <<'RS'
  /// Calls `attempt` up to `times` times, until it returns Ok. Returns that Ok, or the last Err,
  /// or Err("no attempts") when `times` is 0.
  pub async fn retry<F>(times: u32, mut attempt: F) -> Result<u32, String>
  where
      F: AsyncFnMut() -> Result<u32, String>,
  {
      todo!()
  }
  RS
    cat > /home/learner/lab/retry/src/main.rs <<'RS'
  use std::time::Duration;

  fn main() {
      let runtime = tokio::runtime::Runtime::new().unwrap();
      let mut calls = 0;
      let result = runtime.block_on(retry::retry(5, async || {
          calls += 1;
          tokio::time::sleep(Duration::from_millis(5)).await;
          if calls < 3 { Err(format!("attempt {calls} failed")) } else { Ok(calls * 10) }
      }));
      println!("{result:?} after {calls} calls");
  }
  RS
  fi
checks:
  - name: cargo run succeeds on the third call
    run: |
      cd /home/learner/lab/retry || exit 1
      cargo run -q 2>/var/cache/sy-grade/retry.err || grep -m 1 -E '^error|panicked' /var/cache/sy-grade/retry.err
    expect: "Ok(30) after 3 calls"
    timeout: 300
  - name: retry stops at Ok, returns the last Err, and makes no call for 0
    run: |
      # a test of the learner's library, with other closures
      d=/var/cache/sy-grade/retry
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/retry/src /home/learner/lab/retry/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/cases.rs <<'RS'
      use retry::retry;

      #[test]
      fn cases() {
          let runtime = tokio::runtime::Runtime::new().unwrap();
          let mut n = 0;
          let failed = runtime.block_on(retry(3, async || { n += 1; Err(format!("no {n}")) }));
          assert_eq!((failed, n), (Err("no 3".to_string()), 3));
          let mut m = 0;
          let first = runtime.block_on(retry(4, async || { m += 1; Ok(m) }));
          assert_eq!((first, m), (Ok(1), 1));
          let mut k = 0;
          let none = runtime.block_on(retry(0, async || { k += 1; Ok(k) }));
          assert_eq!((none, k), (Err("no attempts".to_string()), 0));
      }
      RS
      if cargo test -q --test cases >/dev/null 2>&1; then echo "all three cases pass"; else echo "a case fails"; fi
    expect: "all three cases pass"
    timeout: 300
solution: |
  cd /home/learner/lab/retry
  cat > src/lib.rs <<'RS'
  /// Calls `attempt` up to `times` times, until it returns Ok. Returns that Ok, or the last Err,
  /// or Err("no attempts") when `times` is 0.
  pub async fn retry<F>(times: u32, mut attempt: F) -> Result<u32, String>
  where
      F: AsyncFnMut() -> Result<u32, String>,
  {
      let mut last = Err(String::from("no attempts"));
      for _ in 0..times {
          last = attempt().await;
          if last.is_ok() {
              break;
          }
      }
      last
  }
  RS
  cargo run
```
