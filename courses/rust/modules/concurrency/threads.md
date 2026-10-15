---
id: threads
title: "Threads"
summary: "A Rust program starts on one thread, `main`'s. `thread::spawn` starts another, running a closure, and returns a `JoinHandle` to wait for it and take what the closure returned. This lesson spawns threads and joins them, and sees what happens to a thread when `main` ends first. It moves data into a thread with a `move` closure, which E0373 asks for, and reads a thread's panic from `join`. Then it borrows from `main`'s stack with scoped threads, and names a thread with `thread::Builder`."
minutes: 40
objectives:
  - "Spawn a thread with `thread::spawn`, and wait for it with `JoinHandle::join`"
  - "Explain what happens to spawned threads when `main` returns"
  - "Take a thread's result from `join`, and its panic's message from the `Err`"
  - "Read E0373, and move values into a thread with a `move` closure"
  - "Borrow local data from threads with `thread::scope`"
  - "Name a thread with `thread::Builder`, and read its name and id with `thread::current`"
sources:
  - title: "The Rust Programming Language, Using Threads to Run Code Simultaneously"
    url: https://doc.rust-lang.org/book/ch16-01-threads.html
  - title: "The Rust standard library, Module std::thread"
    url: https://doc.rust-lang.org/std/thread/index.html
  - title: "The Rust standard library, Function std::thread::scope"
    url: https://doc.rust-lang.org/std/thread/fn.scope.html
resources:
  - title: "The Rust standard library, Function std::thread::spawn"
    url: https://doc.rust-lang.org/std/thread/fn.spawn.html
    kind: reference
    note: "Why `spawn`'s closure and its result must be `Send + 'static`, and what happens to a thread whose handle is dropped."
  - title: "Rust error codes, E0373"
    url: https://doc.rust-lang.org/error_codes/E0373.html
    kind: reference
    note: "A closure that borrows a local and may outlive it, for threads, boxed closures and async blocks, and the `move` that fixes it."
  - title: "The Rust standard library, Struct std::thread::Builder"
    url: https://doc.rust-lang.org/std/thread/struct.Builder.html
    kind: reference
    note: "A thread's name and stack size, set before it starts, and a `spawn` that returns an `io::Result` rather than panicking."
---

## Spawning a thread

"An executing Rust program consists of a collection of native OS threads, each with their own stack and local state." A program starts with one, the main thread, and `thread::spawn` starts another: "To create a new thread, we call the thread::spawn function and pass it a closure … containing the code we want to run in the new thread."

This is the Book's first example. The spawned thread counts to 9, `main` to 4, and both sleep a millisecond between lines:

```console runnable
$ cat src/main.rs
use std::thread;
use std::time::Duration;

fn main() {
    thread::spawn(|| {
        for i in 1..10 {
            println!("spawned thread: {i}");
            thread::sleep(Duration::from_millis(1));
        }
    });

    for i in 1..5 {
        println!("main thread: {i}");
        thread::sleep(Duration::from_millis(1));
    }
}
$ cargo run
   Compiling threads v0.1.0 (/home/learner/lab/threads)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.12s
     Running `target/debug/threads`
main thread: 1
spawned thread: 1
main thread: 2
spawned thread: 2
main thread: 3
spawned thread: 3
main thread: 4
spawned thread: 4
spawned thread: $ cargo run -q
main thread: 1
spawned thread: 1
main thread: 2
spawned thread: 2
main thread: 3
spawned thread: 3
main thread: 4
spawned thread: 4
$ for n in 1 2 3 4 5; do cargo run -q | grep -c spawned; done
5
4
5
5
5
```

- The lines alternate, roughly: the two threads run at the same time, and the operating system decides which one prints next. The Book: "there is no guarantee on the order in which threads run".
- The spawned thread didn't get to 9. The Book: "when the main thread of a Rust program completes, all spawned threads are shut down, whether or not they have finished running." `main` returned after its fourth line, and the process ended, the spawned thread with it.
- The first run's last line is `spawned thread: ` with no number, and the shell's next prompt landed on it. The spawned thread was part-way through printing its fifth line when the process ended.
- The loop ran the program five times and counted the spawned thread's lines each time. The counts were 5, 4, 5, 5 and 5: how far the spawned thread gets before `main` returns is up to the scheduler, not the program.

`thread::spawn` returned something here, and `main` threw it away: a `JoinHandle`. "In this example, the spawned thread is “detached,” which means that there is no way for the program to learn when the spawned thread completes or otherwise terminates."

## Waiting with join

The `JoinHandle` is how a thread waits for another. "Calling join on the handle blocks the thread currently running until the thread represented by the handle terminates." Here `main` keeps the handle, and joins it after its own loop:

```console runnable
$ cat src/main.rs
use std::thread;
use std::time::Duration;

fn main() {
    let handle = thread::spawn(|| {
        for i in 1..10 {
            println!("spawned thread: {i}");
            thread::sleep(Duration::from_millis(1));
        }
    });

    for i in 1..5 {
        println!("main thread: {i}");
        thread::sleep(Duration::from_millis(1));
    }

    handle.join().unwrap();
}
$ cargo run -q
main thread: 1
spawned thread: 1
main thread: 2
spawned thread: 2
main thread: 3
spawned thread: 3
main thread: 4
spawned thread: 4
spawned thread: 5
spawned thread: 6
spawned thread: 7
spawned thread: 8
spawned thread: 9
$ for n in 1 2 3 4 5; do cargo run -q | grep -c spawned; done
9
9
9
9
9
```

- The threads still take turns, but every run has all nine of the spawned thread's lines. `main` printed its four, then waited in `join` for the spawned thread to finish its loop.
- `join` returns a `Result`, and `unwrap` takes the `Ok`. The section on panics below shows the `Err`.

Where `join` goes matters. This version joins before `main`'s own loop:

```console runnable
$ cat src/main.rs
use std::thread;
use std::time::Duration;

fn main() {
    let handle = thread::spawn(|| {
        for i in 1..4 {
            println!("spawned thread: {i}");
            thread::sleep(Duration::from_millis(1));
        }
    });

    handle.join().unwrap();

    for i in 1..4 {
        println!("main thread: {i}");
        thread::sleep(Duration::from_millis(1));
    }
}
$ cargo run -q
spawned thread: 1
spawned thread: 2
spawned thread: 3
main thread: 1
main thread: 2
main thread: 3
```

- "The main thread will wait for the spawned thread to finish and then run its for loop, so the output won't be interleaved anymore." The two threads ran one after the other, and the program gained nothing from the second thread.

## A value back

A thread's closure can return a value, and `join` hands it back: "The join method returns a thread::Result containing Ok of the final value produced by the spawned thread". Four threads each add up a quarter of the numbers from 1 to a million:

```console runnable
$ cat src/main.rs
use std::thread;

fn main() {
    // four threads, each adding up a quarter of 1..=1_000_000
    let mut handles = Vec::new();
    for part in 0..4u64 {
        let handle = thread::spawn(move || {
            let start = part * 250_000 + 1;
            let end = start + 250_000;
            (start..end).sum::<u64>()
        });
        handles.push(handle);
    }

    let mut total = 0;
    for (part, handle) in handles.into_iter().enumerate() {
        let sum = handle.join().unwrap();
        println!("part {part}: {sum}");
        total += sum;
    }
    println!("total: {total}");
}
$ cargo run -q
part 0: 31250125000
part 1: 93750125000
part 2: 156250125000
part 3: 218750125000
total: 500000500000
```

- `thread::spawn(move || ...)` returned a `JoinHandle<u64>`: the type parameter is the type the closure returns, here the `u64` from `sum::<u64>()`.
- The loop spawned all four threads first, keeping their handles in a `Vec`, then joined them in order. Joining each one right after spawning it would have run them one at a time.
- `part 0` to `part 3` come out in order whichever thread finished first, because `main` joined them in that order. `total` is 500000500000, the sum of 1 to a million.
- Each closure is `move`, so each thread has its own `part`. The next section is about why.

## Borrowing and move

The Book's next example prints a vector of `main`'s from a spawned thread, and doesn't compile:

```console runnable
$ cat src/main.rs
use std::thread;

fn main() {
    let v = vec![1, 2, 3];

    let handle = thread::spawn(|| {
        println!("here's a vector: {v:?}");
    });

    handle.join().unwrap();
}
$ cargo build -q
error[E0373]: closure may outlive the current function, but it borrows `v`, which is owned by the current function
 --> src/main.rs:6:32
  |
6 |     let handle = thread::spawn(|| {
  |                                ^^ may outlive borrowed value `v`
7 |         println!("here's a vector: {v:?}");
  |                                     - `v` is borrowed here
  |
note: function requires argument type to outlive `'static`
 --> src/main.rs:6:18
  |
6 |       let handle = thread::spawn(|| {
  |  __________________^
7 | |         println!("here's a vector: {v:?}");
8 | |     });
  | |______^
help: to force the closure to take ownership of `v` (and any other referenced variables), use the `move` keyword
  |
6 |     let handle = thread::spawn(move || {
  |                                ++++

For more information about this error, try `rustc --explain E0373`.
error: could not compile `threads` (bin "threads") due to 1 previous error
$ cargo build -q 2>&1 | grep -E '^(error|help|note)'
error[E0373]: closure may outlive the current function, but it borrows `v`, which is owned by the current function
note: function requires argument type to outlive `'static`
help: to force the closure to take ownership of `v` (and any other referenced variables), use the `move` keyword
error: could not compile `threads` (bin "threads") due to 1 previous error
```

- `error[E0373]: closure may outlive the current function, but it borrows `v``. The closure only reads `v`, so it captures it by reference, as closures do when that's enough.
- `note: function requires argument type to outlive 'static`: that's `spawn`'s signature, `F: FnOnce() -> T + Send + 'static`. The std docs say why: "The 'static constraint means that the closure and its return value must have a lifetime of the whole program execution. The reason for this is that threads can outlive the lifetime they have been created in."
- The `join` right after doesn't help. E0373's page says so: "Even if we call thr.join() within foo (which blocks until thr has completed, ensuring the stack frame won’t disappear), we will not succeed: the compiler cannot prove that this behavior is safe, and so won’t let us do it."
- `help: to force the closure to take ownership of `v` ... use the `move` keyword`, and the `++++` under `move` shows where it goes.

With `move`, the closure owns `v`, and the thread owns the closure:

```console runnable
$ cat src/main.rs
use std::thread;

fn main() {
    let v = vec![1, 2, 3];

    let handle = thread::spawn(move || {
        println!("here's a vector: {v:?}");
    });

    handle.join().unwrap();
}
$ cargo run -q
here's a vector: [1, 2, 3]
$ sed -n '6,11p' src/main.rs
    let handle = thread::spawn(move || {
        println!("here's a vector: {v:?}");
    });

    println!("{v:?}");
    handle.join().unwrap();
$ cargo build -q
error[E0382]: borrow of moved value: `v`
  --> src/main.rs:10:16
   |
 4 |     let v = vec![1, 2, 3];
   |         - move occurs because `v` has type `Vec<i32>`, which does not implement the `Copy` trait
 5 |
 6 |     let handle = thread::spawn(move || {
   |                                ------- value moved into closure here
 7 |         println!("here's a vector: {v:?}");
   |                                     - variable moved due to use in closure
...
10 |     println!("{v:?}");
   |                ^ value borrowed here after move
   |
help: consider cloning the value before moving it into the closure
   |
 6 ~     let value = v.clone();
 7 ~     let handle = thread::spawn(move || {
 8 ~         println!("here's a vector: {value:?}");
   |

For more information about this error, try `rustc --explain E0382`.
error: could not compile `threads` (bin "threads") due to 1 previous error
```

- The Book: with `move`, "we force the closure to take ownership of the values it’s using rather than allowing Rust to infer that it should borrow the values." The program printed the vector from the spawned thread.
- The `sed` added a line after the spawn that prints `v` in `main`. `error[E0382]: borrow of moved value: `v``: `value moved into closure here`. `v` belongs to the thread now, and `main` can't use it.
- `help: consider cloning the value before moving it into the closure`: the `~` lines are the fix it suggests, a clone called `value` that the closure moves instead.

When `main` needs the value too, the thread gets a copy:

```console runnable
$ cat src/main.rs
use std::thread;

fn main() {
    let names = vec![String::from("ada"), String::from("grace")];

    // the thread gets its own copy, and main keeps names
    let copy = names.clone();
    let handle = thread::spawn(move || copy.iter().map(|n| n.len()).sum::<usize>());

    println!("{names:?} have {} letters", handle.join().unwrap());
}
$ cargo run -q
["ada", "grace"] have 8 letters
```

- `names.clone()` made a second `Vec`, and the `move` closure took that one. `main` printed `names` after the spawn.
- The closure returned the total length, a `usize`, and `join` handed it to `main`. Values go in through `move` and come back through `join`.

## When a thread panics

A panic ends the thread it happens in, not the program: "If the panic is not caught the thread will exit, but the panic may optionally be detected from a different thread with join." This thread indexes an empty vector:

```console runnable
$ cat src/main.rs
use std::thread;

fn main() {
    let handle = thread::spawn(|| {
        let numbers: Vec<u32> = Vec::new();
        numbers[0]
    });

    match handle.join() {
        Ok(n) => println!("got {n}"),
        Err(payload) => {
            let message = payload
                .downcast_ref::<String>()
                .map(String::as_str)
                .or_else(|| payload.downcast_ref::<&str>().copied())
                .unwrap_or("not a string");
            println!("the thread panicked: {message}");
        }
    }
    println!("main goes on");
}
$ cargo run -q

thread '<unnamed>' (7583) panicked at src/main.rs:6:16:
index out of bounds: the len is 0 but the index is 0
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
the thread panicked: index out of bounds: the len is 0 but the index is 0
main goes on
$ cargo run -q; echo "exit status $?"

thread '<unnamed>' (7590) panicked at src/main.rs:6:16:
index out of bounds: the len is 0 but the index is 0
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
the thread panicked: index out of bounds: the len is 0 but the index is 0
main goes on
exit status 0
$ sed -n '8,10p' src/main.rs

    let n = handle.join().unwrap();
    println!("got {n}");
$ cargo run -q; echo "exit status $?"

thread '<unnamed>' (7654) panicked at src/main.rs:6:16:
index out of bounds: the len is 0 but the index is 0
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace

thread 'main' (7595) panicked at src/main.rs:9:27:
called `Result::unwrap()` on an `Err` value: Any { .. }
exit status 101
```

- The panic message came from the spawned thread, on stderr: `thread '<unnamed>' (7583) panicked at src/main.rs:6:16`. A thread spawned with `thread::spawn` has no name, so the message says `<unnamed>`. The number in brackets is the operating system's id for the thread, different on every run: the second run's was 7590.
- `join` returned `Err(payload)`: "If the associated thread panics, Err is returned with the parameter given to panic!". The payload is a `Box<dyn Any + Send>`, since a panic can carry any type. A panic with a formatted message carries a `String`, one with a literal message a `&str`, and `downcast_ref` tries each.
- Indexing past the end panicked with a formatted message, so the `String` matched: `the thread panicked: index out of bounds: the len is 0 but the index is 0`. Then `main goes on`, and the program exited with status 0.
- The `sed` made `main` call `join().unwrap()` instead. `unwrap` on the `Err` panicked the main thread: `called `Result::unwrap()` on an `Err` value: Any { .. }`. "If the main thread panics without the panic being caught, the application will exit with a non-zero exit code": `exit status 101`.

`.join().unwrap()` passes a thread's panic on to the thread that joined it. That's a fine choice when a thread's panic is a bug, and matching on `Err` is the one for a thread whose failure the program can live with.

## Scoped threads

A spawned thread can't borrow from `main`'s stack, because `spawn` can't know the thread ends before the stack does. `thread::scope` does know: "Unlike non-scoped threads, scoped threads can borrow non-'static data, as the scope guarantees all threads will be joined at the end of the scope."

Two scoped threads read `words`, and each fills its own half of `lengths`:

```console runnable
$ cat src/main.rs
use std::thread;

fn main() {
    let words = vec!["apple", "banana", "cherry", "date"];
    let mut lengths = vec![0; words.len()];

    thread::scope(|s| {
        // two threads borrow words; each fills its own half of lengths
        let (left, right) = lengths.split_at_mut(2);
        s.spawn(|| {
            for (slot, word) in left.iter_mut().zip(&words[..2]) {
                *slot = word.len();
            }
        });
        s.spawn(|| {
            for (slot, word) in right.iter_mut().zip(&words[2..]) {
                *slot = word.len();
            }
        });
    });

    println!("{words:?}");
    println!("{lengths:?}");
}
$ cargo run -q
["apple", "banana", "cherry", "date"]
[5, 6, 6, 4]
```

- `thread::scope` calls its closure with `s`, a `Scope`, and `s.spawn` starts a thread in it. Neither closure is `move`: both borrow `words` from `main`.
- `split_at_mut(2)` gave two `&mut` slices of `lengths` that don't overlap, so each thread could write its own half. Two `&mut` borrows of the whole `Vec` wouldn't compile, threads or not.
- Nothing calls `join`: "All threads spawned within the scope that haven’t been manually joined will be automatically joined before this function returns." After the scope, `main` printed both `Vec`s, which it owns again.

A scoped thread's handle returns a value too, and the scope returns what its closure returns:

```console runnable
$ cat src/main.rs
use std::thread;

fn main() {
    let text = String::from("the quick brown fox jumps over the lazy dog");

    let (words, letters) = thread::scope(|s| {
        let words = s.spawn(|| text.split_whitespace().count());
        let letters = s.spawn(|| text.chars().filter(|c| c.is_alphabetic()).count());
        (words.join().unwrap(), letters.join().unwrap())
    });

    println!("{words} words, {letters} letters in {text:?}");
}
$ cargo run -q
9 words, 35 letters in "the quick brown fox jumps over the lazy dog"
```

- Two threads borrowed the same `text` at once, one counting words and one letters. Shared borrows can be many, on one thread or on several.
- The closure joined both handles, and returned the pair, which became `thread::scope`'s value.

When a scoped thread panics and nobody joins it, the scope does: "If any of the automatically joined threads panicked, this function will panic." Here the third thread divides by zero:

```console runnable
$ cat src/main.rs
use std::thread;

fn main() {
    let numbers = vec![10, 20, 0];

    thread::scope(|s| {
        for &n in &numbers {
            s.spawn(move || println!("100 / {n} = {}", 100 / n));
        }
    });

    println!("all done");
}
$ cargo run -q
100 / 10 = 10

thread '<unnamed>' (7868) panicked at src/main.rs:8:56:
attempt to divide by zero
100 / 20 = 5
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace

thread 'main' (7811) panicked at src/main.rs:6:5:
a scoped thread panicked
$ cargo run -q >/dev/null 2>&1; echo "exit status $?"
exit status 101
```

- The threads print in any order: `100 / 10` and `100 / 20` came out, and the third thread panicked with `attempt to divide by zero`.
- `thread::scope` joined all three, then panicked itself: `a scoped thread panicked`. `all done` never printed, and the program exited with 101.
- "If you want to handle panics from spawned threads, join them before the end of the scope." A handle joined inside the scope gives the `Err`, as `join` did for the thread in the last section.

## Names, ids and cores

`thread::Builder` configures a thread before it starts. "The two configurations available are:" a name and a stack size. Its `spawn` returns an `io::Result`, which is `Err` when the operating system can't start the thread, where `thread::spawn` would panic:

```console runnable
$ cat src/main.rs
use std::thread;

fn main() {
    println!("main is {:?}, {:?}", thread::current().name(), thread::current().id());
    println!("cores: {}", thread::available_parallelism().unwrap());

    let handle = thread::Builder::new()
        .name("loader".to_string())
        .spawn(|| {
            let me = thread::current();
            println!("this is {:?}, {:?}", me.name(), me.id());
            let empty: Option<u32> = None;
            empty.expect("no config")
        })
        .unwrap();

    println!("joined: {}", if handle.join().is_ok() { "ok" } else { "it panicked" });
}
$ cargo run -q
main is Some("main"), ThreadId(1)
cores: 2
this is Some("loader"), ThreadId(2)

thread 'loader' (7946) panicked at src/main.rs:13:19:
no config
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
joined: it panicked
```

- `thread::current()` is the `Thread` the code is running on. The main thread is named `main`, and its `ThreadId` is `ThreadId(1)`. Ids are unique within the process, and never reused.
- `available_parallelism` is "an estimate of the default amount of parallelism a program should use", here 2. The machine under the sandbox has 4 CPUs, but the sandbox's quota is two CPUs' worth of time, and on Linux `available_parallelism` takes such a quota into account. More threads than that still run, taking turns.
- `.name("loader".to_string())` named the thread, and `current().name()` read it back inside it: `Some("loader")`, with its own id, `ThreadId(2)`.
- The thread's panic message names it: `thread 'loader' (7946) panicked at src/main.rs:13:19`. In a program with many threads, the name says which one failed. The panic went to `join` as an `Err`, and `main` printed `it panicked`.

## Check yourself

```quiz
id: main-returns
question: "`main` spawns a thread that prints a line every millisecond for a second, then prints one line of its own and returns, without joining. What happens to the spawned thread?"
options:
  - text: "It stops when `main` returns, wherever it was, because the process ends"
    correct: true
  - text: "It keeps running, and the program ends when it finishes"
    why: "Only `main` keeps the process alive: \"when the main thread of a Rust program completes, all spawned threads are shut down, whether or not they have finished running.\""
  - text: "The program doesn't compile, because the `JoinHandle` is never joined"
    why: "Dropping a `JoinHandle` detaches the thread. It compiles, and the first example did exactly that."
explain: "Five runs of the first example printed different numbers of the spawned thread's lines: however many it got through before `main` returned."
```

```quiz
id: join-placement
question: "`main` spawns a thread, calls `handle.join().unwrap()` straight away, then runs its own loop. How do the two threads' lines come out?"
options:
  - text: "All the spawned thread's lines, then all of `main`'s"
    correct: true
  - text: "Interleaved, as in the version that joins at the end"
    why: "`join` blocks `main` until the spawned thread ends, so `main`'s loop starts only after it."
  - text: "Only `main`'s lines, since `join` stops the spawned thread"
    why: "`join` waits for the thread to end. It doesn't stop it."
explain: "Joining right after spawning runs the two one after the other. To get anything from a thread, do other work between `spawn` and `join`."
```

```quiz
id: why-static
question: "A spawned thread's closure prints a local `Vec` by reference, and `main` joins it on the next line. Why does the compiler still reject it with E0373?"
options:
  - text: "`spawn` requires a `'static` closure, and the compiler doesn't use the `join` to prove the thread ends before the `Vec` does"
    correct: true
  - text: "Threads can't read data that another thread owns"
    why: "They can, through a reference that's valid long enough: scoped threads borrow `main`'s data."
  - text: "`Vec` isn't `Send`, so it can't go to another thread"
    why: "`Vec<i32>` is `Send`. With `move`, the same `Vec` went to the thread and the program ran."
explain: "E0373's page: \"Even if we call thr.join() within foo … the compiler cannot prove that this behavior is safe, and so won't let us do it.\" `move` or `thread::scope` are the ways out."
```

```quiz
id: after-move
question: "`thread::spawn(move || println!(\"{v:?}\"))` compiles. Then `main` prints `v` on the next line. What does the compiler say?"
options:
  - text: "E0382, borrow of moved value: `v` moved into the closure"
    correct: true
  - text: "Nothing: `move` copies `v` into the closure"
    why: "`move` moves. Only `Copy` types are copied, and `Vec` isn't one."
  - text: "E0373 again, since `main` now borrows `v`"
    why: "`main` owned `v`, then moved it. The error is about using it after the move."
explain: "To use a value on both threads, clone it before the spawn and move the clone, as the `names` example did, or share it, as the shared-state lesson does."
```

```quiz
id: join-err
question: "A spawned thread panics with `index out of bounds`. `main` calls `match handle.join()`. What does `main` get?"
options:
  - text: "`Err`, with the panic's payload, which holds the message as a `String`"
    correct: true
  - text: "Nothing: the panic ends the whole program first"
    why: "A panic ends the thread it happens in. The main thread went on, and printed `main goes on`."
  - text: "`Ok(0)`, the default for the closure's return type"
    why: "There's no default. `join` returns `Err` for a thread that panicked."
explain: "The payload is a `Box<dyn Any + Send>`, and `downcast_ref::<String>()` or `downcast_ref::<&str>()` gets the message out."
```

```quiz
id: scope-borrows
question: "Why can a thread spawned with `s.spawn` inside `thread::scope` borrow a local `Vec`, when one spawned with `thread::spawn` can't?"
options:
  - text: "`thread::scope` joins every thread spawned in it before it returns, so the borrow ends before the `Vec` does"
    correct: true
  - text: "Scoped threads copy the data they use"
    why: "They borrow it: the `lengths` example wrote into `main`'s own `Vec` through `&mut` slices."
  - text: "Scoped threads run one at a time, so no borrow is shared"
    why: "They run at the same time, like any other threads. Two of them read `text` at once."
explain: "The scope's guarantee is what `spawn`'s `'static` bound stands in for: \"scoped threads can borrow non-'static data, as the scope guarantees all threads will be joined at the end of the scope.\""
```

```quiz
id: scope-panic
question: "Inside `thread::scope`, one of three threads panics, and nothing joins the handles. What happens?"
options:
  - text: "The scope joins all three, then panics itself"
    correct: true
  - text: "The scope returns normally, and the panic is lost"
    why: "\"If any of the automatically joined threads panicked, this function will panic.\" `all done` never printed."
  - text: "The other two threads are stopped as soon as the third panics"
    why: "They ran to the end: `100 / 10` and `100 / 20` printed."
explain: "To handle a scoped thread's panic, join its handle inside the scope and match on the `Result`."
```

```quiz
id: builder-name
question: "A thread made with `thread::Builder::new().name(\"loader\".to_string()).spawn(...)` panics. Where does the name show up?"
options:
  - text: "In the panic message, `thread 'loader' (…) panicked at …`, and in `thread::current().name()` inside the thread"
    correct: true
  - text: "Only in `ps` and other operating system tools"
    why: "The std docs: \"Currently the name is used for identification only in panic messages\", and `name()` returns it to the thread's own code."
  - text: "Nowhere, unless the thread also sets `stack_size`"
    why: "The two settings are separate. The name alone put `loader` in the panic message."
explain: "An unnamed thread's panic says `thread '<unnamed>'`, which in a program with many threads doesn't say much."
```

```command
id: explain-e0373
question: "Show the compiler's long explanation of error E0373."
accept: ["rustc --explain E0373"]
pattern: '^rustc --explain E0373$'
placeholder: rustc …
```

```command
id: backtrace
question: "Run the package with Cargo, and have a panic print a backtrace."
accept: ["RUST_BACKTRACE=1 cargo run"]
pattern: '^RUST_BACKTRACE=(1|full) cargo run$'
placeholder: … cargo run
```

## Practice

```task
id: word-tally
title: A thread for each text
goal: |
  `~/lab/word_tally` counts the words in three texts, and doesn't compile: each thread borrows a text from `main`. `src/words.rs` has `count_words`, which says on stderr which thread it runs on. Don't change it.

  Change `src/main.rs` so that:

  - each text is counted by `count_words` in a thread of its own, made with `thread::spawn`;
  - `main` waits for the threads, and prints each count, in the texts' order, then the total.

  `cargo run` prints:

  ```
  text 1: 4 words
  text 2: 2 words
  text 3: 6 words
  total: 12 words
  ```
hints:
  - "A `move` closure owns what it uses. Looping over `texts` itself, rather than `&texts`, gives each thread a `String` of its own."
  - "Keep the `JoinHandle`s in a `Vec`, in order, and `join` them after the loop: `join` returns what the thread's closure returned."
folder: /home/learner/lab/word_tally
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/word_tally/Cargo.toml ]; then
    pkg /home/learner/lab/word_tally
    cat > /home/learner/lab/word_tally/src/words.rs <<'RS'
  /// The number of words in `text`. Says on stderr which thread counted them.
  pub fn count_words(text: &str) -> usize {
      eprintln!("counted on {:?}", std::thread::current().id());
      text.split_whitespace().count()
  }
  RS
    cat > /home/learner/lab/word_tally/src/main.rs <<'RS'
  mod words;

  use std::thread;

  fn main() {
      let texts = vec![
          String::from("the quick brown fox"),
          String::from("jumps over"),
          String::from("the lazy dog and the cat"),
      ];

      let mut handles = Vec::new();
      for text in &texts {
          handles.push(thread::spawn(|| words::count_words(text)));
      }

      let mut total = 0;
      for (i, handle) in handles.into_iter().enumerate() {
          let count = handle.join().unwrap();
          println!("text {}: {count} words", i + 1);
          total += count;
      }
      println!("total: {total} words");
  }
  RS
  fi
checks:
  - name: cargo run prints the counts and the total
    run: |
      cd /home/learner/lab/word_tally || exit 1
      cargo run -q 2>/var/cache/sy-grade/word_tally.err || grep -m 1 -E '^error' /var/cache/sy-grade/word_tally.err
    expect: |
      text 1: 4 words
      text 2: 2 words
      text 3: 6 words
      total: 12 words
    timeout: 120
  - name: Three threads count, and none of them is main
    run: |
      cd /home/learner/lab/word_tally || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      ids=$(./target/debug/word_tally 2>&1 >/dev/null | grep '^counted on')
      echo "count_words calls: $(printf '%s\n' "$ids" | grep -c .)"
      echo "threads: $(printf '%s\n' "$ids" | sort -u | grep -c .)"
      if printf '%s\n' "$ids" | grep -q 'ThreadId(1)$'; then echo "main counted"; else echo "main didn't count"; fi
    expect: |
      count_words calls: 3
      threads: 3
      main didn't count
    timeout: 120
  - name: words.rs is as it was
    run: |
      grep -c -F 'eprintln!("counted on {:?}", std::thread::current().id());' /home/learner/lab/word_tally/src/words.rs
    expect: "1"
    timeout: 30
solution: |
  cd /home/learner/lab/word_tally
  sed -i 's#^    for text in &texts {$#    for text in texts {#; s#thread::spawn(|| words::count_words(text))#thread::spawn(move || words::count_words(\&text))#' src/main.rs
  cargo run
```

```task
id: double-halves
title: Two threads, one slice
goal: |
  `~/lab/halves` has a library function, `double_in_parallel(values: &mut [u32])`, in `src/lib.rs`, which doubles every value in place, all on the calling thread. `double` does the work for one value, and says on stderr which thread it runs on. Don't change `double`.

  Change `double_in_parallel` so that the first half of `values` is doubled on one thread, and the rest on another. `values` is borrowed: the threads write into the caller's slice.

  `cargo run` prints:

  ```
  before: [1, 2, 3, 4, 5, 6, 7]
  after: [2, 4, 6, 8, 10, 12, 14]
  ```
hints:
  - "`thread::spawn` needs a closure that owns everything it uses. `thread::scope` lets its threads borrow, since it waits for them before it returns."
  - "`split_at_mut(mid)` turns one `&mut [u32]` into two that don't overlap, one for each thread."
folder: /home/learner/lab/halves
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/halves/Cargo.toml ]; then
    pkg /home/learner/lab/halves
    cat > /home/learner/lab/halves/src/lib.rs <<'RS'
  /// Two times `value`. Says on stderr which thread did it.
  pub fn double(value: u32) -> u32 {
      eprintln!("doubled on {:?}", std::thread::current().id());
      value * 2
  }

  /// Doubles each of `values` in place.
  pub fn double_in_parallel(values: &mut [u32]) {
      for value in values.iter_mut() {
          *value = double(*value);
      }
  }
  RS
    cat > /home/learner/lab/halves/src/main.rs <<'RS'
  fn main() {
      let mut values = vec![1, 2, 3, 4, 5, 6, 7];
      println!("before: {values:?}");
      halves::double_in_parallel(&mut values);
      println!("after: {values:?}");
  }
  RS
  fi
checks:
  - name: cargo run doubles the values
    run: |
      cd /home/learner/lab/halves || exit 1
      cargo run -q 2>/var/cache/sy-grade/halves.err || grep -m 1 -E '^error' /var/cache/sy-grade/halves.err
    expect: |
      before: [1, 2, 3, 4, 5, 6, 7]
      after: [2, 4, 6, 8, 10, 12, 14]
    timeout: 120
  - name: Two threads double, and neither is the caller's
    run: |
      cd /home/learner/lab/halves || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      ids=$(./target/debug/halves 2>&1 >/dev/null | grep '^doubled on')
      echo "double calls: $(printf '%s\n' "$ids" | grep -c .)"
      echo "threads: $(printf '%s\n' "$ids" | sort -u | grep -c .)"
      if printf '%s\n' "$ids" | grep -q 'ThreadId(1)$'; then echo "the caller doubled"; else echo "the caller didn't double"; fi
    expect: |
      double calls: 7
      threads: 2
      the caller didn't double
    timeout: 120
  - name: Any length works, odd, even, one and none
    run: |
      # a test of the learner's library, with slices of other lengths
      d=/var/cache/sy-grade/halves
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/halves/src /home/learner/lab/halves/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/lengths.rs <<'RS'
      #[test]
      fn lengths() {
          for n in [0u32, 1, 2, 8, 9] {
              let mut v: Vec<u32> = (1..=n).collect();
              halves::double_in_parallel(&mut v);
              let want: Vec<u32> = (1..=n).map(|x| x * 2).collect();
              assert_eq!(v, want, "{n} values");
          }
      }
      RS
      if cargo test -q --test lengths >/dev/null 2>&1; then echo "lengths 0, 1, 2, 8 and 9: doubled"; else echo "a length fails"; fi
    expect: "lengths 0, 1, 2, 8 and 9: doubled"
    timeout: 120
solution: |
  cd /home/learner/lab/halves
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("""    for value in values.iter_mut() {
          *value = double(*value);
      }
  }""", """    let (first, rest) = values.split_at_mut(values.len() / 2);
      std::thread::scope(|s| {
          s.spawn(|| first.iter_mut().for_each(|v| *v = double(*v)));
          s.spawn(|| rest.iter_mut().for_each(|v| *v = double(*v)));
      });
  }""")
  open(p, "w").write(t)
  PY
  cargo run
```

```task
id: job-runner
title: Jobs that may panic
goal: |
  `~/lab/jobs` runs five jobs. `src/jobs.rs` has `run_job(n)`, which panics for job 3, with the message `job 3 has no input`. Don't change it. `main` runs every job on the main thread, so job 3's panic ends the program.

  Change `main` so that:

  - each job runs on a thread of its own, named `job-1` to `job-5`;
  - `main` joins them in order and prints `job N: RESULT`, or, for a job that panicked, `job N failed: ` and the panic's message;
  - then it prints how many jobs finished, and exits with status 0.

  `cargo run` prints this on stdout:

  ```
  job 1: 10
  job 2: 20
  job 3 failed: job 3 has no input
  job 4: 40
  job 5: 50
  4 of 5 jobs done
  ```

  and Rust's panic message, which names the thread, on stderr.
hints:
  - "`thread::Builder::new().name(...)` names a thread, and its `spawn` returns an `io::Result<JoinHandle<T>>`."
  - "`join` returns `Err` with the panic's payload, a `Box<dyn Any + Send>`. `panic!` with a formatted message puts a `String` in it, and with a plain string literal a `&str`: `downcast_ref` tries a type."
folder: /home/learner/lab/jobs
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/jobs/Cargo.toml ]; then
    pkg /home/learner/lab/jobs
    cat > /home/learner/lab/jobs/src/jobs.rs <<'RS'
  /// Job `n`'s result. Job 3 has no input, and panics.
  pub fn run_job(n: u32) -> u32 {
      if n == 3 {
          panic!("job {n} has no input");
      }
      n * 10
  }
  RS
    cat > /home/learner/lab/jobs/src/main.rs <<'RS'
  mod jobs;

  fn main() {
      let mut done = 0;
      for n in 1..=5 {
          let result = jobs::run_job(n);
          println!("job {n}: {result}");
          done += 1;
      }
      println!("{done} of 5 jobs done");
  }
  RS
  fi
checks:
  - name: cargo run prints each job's result or failure
    run: |
      cd /home/learner/lab/jobs || exit 1
      cargo run -q 2>/var/cache/sy-grade/jobs.err
      echo "exit status $?"
    expect: |
      job 1: 10
      job 2: 20
      job 3 failed: job 3 has no input
      job 4: 40
      job 5: 50
      4 of 5 jobs done
      exit status 0
    timeout: 120
  - name: The panic message names the thread job-3
    run: |
      cd /home/learner/lab/jobs || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      ./target/debug/jobs 2>&1 >/dev/null | grep -o "^thread '[^']*'" || echo "no thread panicked"
    expect: "thread 'job-3'"
    timeout: 120
  - name: jobs.rs is as it was
    run: |
      grep -c -F 'panic!("job {n} has no input");' /home/learner/lab/jobs/src/jobs.rs
    expect: "1"
    timeout: 30
solution: |
  cd /home/learner/lab/jobs
  cat > src/main.rs <<'RS'
  mod jobs;

  use std::thread;

  fn main() {
      let mut handles = Vec::new();
      for n in 1..=5 {
          let handle = thread::Builder::new()
              .name(format!("job-{n}"))
              .spawn(move || jobs::run_job(n))
              .unwrap();
          handles.push((n, handle));
      }

      let mut done = 0;
      for (n, handle) in handles {
          match handle.join() {
              Ok(result) => {
                  println!("job {n}: {result}");
                  done += 1;
              }
              Err(payload) => {
                  let message = payload
                      .downcast_ref::<String>()
                      .map(String::as_str)
                      .or_else(|| payload.downcast_ref::<&str>().copied())
                      .unwrap_or("unknown");
                  println!("job {n} failed: {message}");
              }
          }
      }
      println!("{done} of 5 jobs done");
  }
  RS
  cargo run
```
