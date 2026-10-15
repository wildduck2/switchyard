---
id: shared-state
title: "Shared state"
summary: "Threads can share one value instead of passing values around, if only one of them changes it at a time. A `Mutex<T>` holds a value, and `lock` hands out a guard to one thread at a time. `Arc<T>` lets several threads own the mutex. This lesson builds the Book's shared counter, through the two compiler errors on the way to `Arc<Mutex<T>>`, and shares a mutex from scoped threads without `Arc`. It deadlocks a thread on its own lock and two threads on each other's, and fixes both. It poisons a mutex with a panic and recovers the data, and reads and writes through an `RwLock`."
minutes: 45
objectives:
  - "Lock a `Mutex<T>`, change the value through its `MutexGuard`, and say when the lock is released"
  - "Share a mutex between spawned threads with `Arc`, and read the errors for a moved mutex and an `Rc`"
  - "Share a mutex from scoped threads by reference, and take the value out with `into_inner`"
  - "Spot a guard held too long, and two locks taken in opposite orders, and fix both"
  - "Explain lock poisoning, and recover the data with `PoisonError::into_inner` and `clear_poison`"
  - "Use `RwLock` for many readers or one writer"
sources:
  - title: "The Rust Programming Language, Shared-State Concurrency"
    url: https://doc.rust-lang.org/book/ch16-03-shared-state.html
  - title: "The Rust standard library, Struct std::sync::Mutex"
    url: https://doc.rust-lang.org/std/sync/struct.Mutex.html
  - title: "The Rust standard library, Struct std::sync::RwLock"
    url: https://doc.rust-lang.org/std/sync/struct.RwLock.html
resources:
  - title: "The Rust standard library, Struct std::sync::Arc"
    url: https://doc.rust-lang.org/std/sync/struct.Arc.html
    kind: reference
    note: "The atomically reference-counted pointer: `clone`, `strong_count`, `try_unwrap` and `into_inner`, and why `Arc<T>` is `Send` only when `T` is `Send + Sync`."
  - title: "The Rust standard library, Struct std::sync::PoisonError"
    url: https://doc.rust-lang.org/std/sync/struct.PoisonError.html
    kind: reference
    note: "The error a poisoned lock returns, and `into_inner`, `get_ref` and `get_mut`, which reach the data anyway."
  - title: "parking_lot"
    url: https://docs.rs/parking_lot
    kind: reference
    note: "A crate of smaller, faster locks with the same shape as std's, without poisoning, and with fairness and timeouts std's don't have."
---

## A mutex

"Mutex is an abbreviation for mutual exclusion, as in a mutex allows only one thread to access some data at any given time." In Rust the data is inside the mutex: `Mutex<T>` holds a `T`, and the only way to it is `lock`. This is the Book's first example, on one thread:

```console runnable
$ cat src/main.rs
use std::sync::Mutex;

fn main() {
    let m = Mutex::new(5);

    {
        let mut num = m.lock().unwrap();
        *num = 6;
        println!("inside: {m:?}");
    }

    println!("after: {m:?}");
}
$ cargo run -q
inside: Mutex { data: "<locked>", poisoned: false, .. }
after: Mutex { data: 6, poisoned: false, .. }
```

- `Mutex::new(5)` made a `Mutex<i32>`. `m` isn't `mut`, and the program changed the `i32` anyway: like `RefCell`, a mutex gives "interior mutability", through a shared reference.
- `m.lock()` "will block the local thread until it is available to acquire the mutex." It returned a `LockResult<MutexGuard<i32>>`, and `unwrap` took the guard. The poisoning section below is about the `Err`.
- "The MutexGuard type implements Deref to point at our inner data", and `DerefMut` too, so `*num = 6` changed the value inside.
- Inside the block, `{m:?}` printed `Mutex { data: "<locked>", poisoned: false, .. }`: `Debug` for a mutex tries the lock, and while `num` held it, it couldn't show the data, and showed a placeholder string in its place.
- At the end of the block `num` was dropped, and the guard's `Drop` "releases the lock automatically". After it, `{m:?}` showed `data: 6`.

## Sharing it with threads

The Book's next step starts ten threads that each add 1 to a counter in a mutex. With `move`, the first thread takes the mutex, and the second has nothing to take:

```console runnable
$ cat src/main.rs
use std::sync::Mutex;
use std::thread;

fn main() {
    let counter = Mutex::new(0);
    let mut handles = vec![];

    for _ in 0..10 {
        let handle = thread::spawn(move || {
            let mut num = counter.lock().unwrap();
            *num += 1;
        });
        handles.push(handle);
    }

    for handle in handles {
        handle.join().unwrap();
    }

    println!("Result: {}", *counter.lock().unwrap());
}
$ cargo build -q
error[E0382]: borrow of moved value: `counter`
  --> src/main.rs:20:29
   |
 5 |     let counter = Mutex::new(0);
   |         ------- move occurs because `counter` has type `std::sync::Mutex<i32>`, which does not implement the `Copy` trait
...
 8 |     for _ in 0..10 {
   |     -------------- inside of this loop
 9 |         let handle = thread::spawn(move || {
   |                                    ------- value moved into closure here, in previous iteration of loop
...
20 |     println!("Result: {}", *counter.lock().unwrap());
   |                             ^^^^^^^ value borrowed here after move

For more information about this error, try `rustc --explain E0382`.
error: could not compile `shared` (bin "shared") due to 1 previous error
```

- `error[E0382]: borrow of moved value: `counter``. The note says `value moved into closure here, in previous iteration of loop`: the first time round the loop, the closure took `counter`.
- A `Mutex` has one owner, like any other value. Ten threads need ten owners of the same mutex.

`Rc` gives several owners, so the Book tries it next. The `sed` wraps the mutex in an `Rc`, and clones it for each thread:

```console runnable
$ sed -i 's|^use std::sync::Mutex;$|use std::rc::Rc;\nuse std::sync::Mutex;|; s|let counter = Mutex::new(0);|let counter = Rc::new(Mutex::new(0));|; s|^        let handle = thread::spawn|        let counter = Rc::clone(\&counter);\n        let handle = thread::spawn|' src/main.rs && sed -n '1,14p' src/main.rs
use std::rc::Rc;
use std::sync::Mutex;
use std::thread;

fn main() {
    let counter = Rc::new(Mutex::new(0));
    let mut handles = vec![];

    for _ in 0..10 {
        let counter = Rc::clone(&counter);
        let handle = thread::spawn(move || {
            let mut num = counter.lock().unwrap();
            *num += 1;
        });
$ cargo build -q 2>&1 | grep -E '^(error|  *= help|  *= note|note|help)|within|cannot be sent'
error[E0277]: `Rc<std::sync::Mutex<i32>>` cannot be sent between threads safely
    |  ______________________|_____________within this `{closure@src/main.rs:11:36: 11:43}`
    | |_________^ `Rc<std::sync::Mutex<i32>>` cannot be sent between threads safely
    = help: within `{closure@src/main.rs:11:36: 11:43}`, the trait `Send` is not implemented for `Rc<std::sync::Mutex<i32>>`
note: required because it's used within this closure
note: required by a bound in `spawn`
error: could not compile `shared` (bin "shared") due to 1 previous error
```

- `error[E0277]: `Rc<std::sync::Mutex<i32>>` cannot be sent between threads safely`. `spawn` requires the closure to be `Send`, and a closure that holds an `Rc` isn't.
- `within ... the trait `Send` is not implemented for `Rc<std::sync::Mutex<i32>>``, and the note points into the closure: the `Rc` is what makes it not `Send`.
- "Rc<T> is not safe to share across threads. When Rc<T> manages the reference count, it adds to the count for each call to clone and subtracts from the count when each clone is dropped. But it doesn’t use any concurrency primitives to make sure that changes to the count can’t be interrupted by another thread." Two threads cloning at once could lose an update to the count. The send-and-sync lesson comes back to this error.

`Arc` is the thread-safe `Rc`: "The a stands for atomic, meaning it’s an atomically reference-counted type.":

```console runnable
$ cat src/main.rs
use std::sync::{Arc, Mutex};
use std::thread;

fn main() {
    let counter = Arc::new(Mutex::new(0));
    let mut handles = vec![];

    for _ in 0..10 {
        let counter = Arc::clone(&counter);
        let handle = thread::spawn(move || {
            let mut num = counter.lock().unwrap();
            *num += 1;
        });
        handles.push(handle);
    }

    for handle in handles {
        handle.join().unwrap();
    }

    println!("Result: {}", *counter.lock().unwrap());
    println!("owners now: {}", Arc::strong_count(&counter));
}
$ cargo run -q
Result: 10
owners now: 1
```

- `Arc::clone(&counter)` in the loop made a new `Arc` for each thread, all pointing to the one mutex. Each closure took its own clone with `move`.
- Each thread locked the mutex, added 1, and dropped the guard as the closure ended. `Result: 10`.
- `owners now: 1`: each thread's `Arc` was dropped when its closure ended, so the one in `main` is left.
- Why not make everything `Arc`? "thread safety comes with a performance penalty that you only want to pay when you really need to." An atomic add costs more than a plain one, so single-threaded code keeps `Rc`.

```diagram arc-mutex
Four Arcs to one allocation, and the lock held by one thread at a time.
```

The diagram is the same program with three threads instead of ten, caught mid-run. Every `Arc` points to the same allocation, which holds the two counts and the `Mutex`, so the strong count is 4: `main`'s `Arc` and one per thread. Thread 3 holds the guard, threads 1 and 2 wait in `lock`, and `main` waits in `join`.

Ten adds can't show a lost update. Eight threads that add a hundred thousand times each can, if anything goes wrong:

```console runnable
$ cat src/main.rs
use std::sync::{Arc, Mutex};
use std::thread;

fn main() {
    // eight threads, each adding 1 a hundred thousand times
    let counter = Arc::new(Mutex::new(0u64));
    let handles: Vec<_> = (0..8)
        .map(|_| {
            let counter = Arc::clone(&counter);
            thread::spawn(move || {
                for _ in 0..100_000 {
                    *counter.lock().unwrap() += 1;
                }
            })
        })
        .collect();
    for handle in handles {
        handle.join().unwrap();
    }

    // the threads are gone, so this is the only Arc: take the Mutex out, then the number
    let total = Arc::try_unwrap(counter).unwrap().into_inner().unwrap();
    println!("total: {total}");
}
$ cargo run -q
total: 800000
```

- `total: 800000`, eight times a hundred thousand: no add was lost, because each `+= 1` happened while its thread held the lock.
- `*counter.lock().unwrap() += 1` locks, adds, and drops the guard at the end of the statement, so the threads take turns for each add.
- After the joins `main` holds the only `Arc`. `Arc::try_unwrap` "Returns the inner value, if the Arc has exactly one strong reference", here the `Mutex`, and `Mutex::into_inner` consumes the mutex and returns the `u64`. Neither locks anything: both take ownership, so no other thread can be using it.

## Scoped threads share by reference

`Arc` is there because `spawn` needs `'static`. Scoped threads can borrow, so a `&Mutex` is enough:

```console runnable
$ cat src/main.rs
use std::sync::Mutex;
use std::thread;

fn main() {
    let words = ["red", "green", "blue", "cyan", "magenta", "yellow"];
    let long = Mutex::new(Vec::new());

    // scoped threads borrow long: no Arc
    thread::scope(|s| {
        let long = &long;
        for chunk in words.chunks(2) {
            s.spawn(move || {
                for word in chunk {
                    if word.len() > 4 {
                        long.lock().unwrap().push(*word);
                    }
                }
            });
        }
    });

    let mut long = long.into_inner().unwrap();
    long.sort();
    println!("{long:?}");
}
$ cargo run -q
["green", "magenta", "yellow"]
```

- `long` is a plain `Mutex<Vec<&str>>` on `main`'s stack, and each of the three threads borrowed it. `words.chunks(2)` gave each thread two words.
- The closures are `move` anyway. `chunk` belongs to one pass of the loop, and a scoped thread can outlive that pass, so borrowing it is E0373 again: the closure has to take `chunk`, a `&[&str]`, by value. `let long = &long;` first made `long` a reference, so `move` copied the reference into each closure, not the mutex.
- A `&Mutex<T>` can go to several threads at once, because `Mutex<T>` is `Sync`: the send-and-sync lesson explains what that means.
- After the scope, `into_inner` took the `Vec` out of the mutex. Which thread pushed first varies, so the program sorted before printing.

## Holding a guard too long

A guard holds the lock until it's dropped. A thread that locks again while its own guard is alive waits for itself:

```console runnable
$ cat src/main.rs
use std::sync::Mutex;

fn main() {
    let names = Mutex::new(vec!["ada"]);

    let first = names.lock().unwrap();
    println!("first: {first:?}");
    names.lock().unwrap().push("grace");
    println!("pushed");
}
$ timeout 3 cargo run -q; echo "exit status $?"
first: ["ada"]
exit status 124
```

- `first` still held the guard when the next line called `names.lock()`. That `lock` waited for the lock to be released, which only `first` could do, on the same thread.
- `pushed` never printed, and `timeout` stopped the program: `exit status 124`.
- The std docs: "The exact behavior on locking a mutex in the thread which already holds the lock is left unspecified. However, this function will not return on the second call (it might panic or deadlock, for example)." Here it waited forever.

The same deadlock hides in a `match`, where it's harder to see:

```console runnable
$ cat src/main.rs
use std::sync::Mutex;

fn main() {
    let queue = Mutex::new(vec![1, 2, 3]);

    match queue.lock().unwrap().pop() {
        Some(n) => {
            println!("popped {n}");
            queue.lock().unwrap().push(n * 10);
        }
        None => println!("empty"),
    }
    println!("{:?}", queue.lock().unwrap());
}
$ timeout 3 cargo run -q; echo "exit status $?"
popped 3
exit status 124
$ sed -i 's|^    match queue.lock().unwrap().pop() {$|    let next = queue.lock().unwrap().pop();\n    match next {|' src/main.rs && sed -n '6,7p' src/main.rs
    let next = queue.lock().unwrap().pop();
    match next {
$ timeout 3 cargo run -q; echo "exit status $?"
popped 3
[1, 2, 30]
exit status 0
```

- `queue.lock().unwrap()` in the `match`'s scrutinee made a temporary guard. A temporary in a `match` scrutinee lives until the end of the whole `match`, so the arm's `queue.lock()` waited for a guard that the `match` still held. `popped 3`, then nothing, and `exit status 124`.
- The `sed` moved the `pop` into a `let` of its own. The guard was a temporary of that statement, and was dropped at its `;`. The arm's lock got the mutex: `popped 3`, then `[1, 2, 30]`.

A lock is held from `lock` until the guard is dropped, and a guard that's a temporary is dropped at the end of its statement. Taking what's needed into a variable, and letting the guard go, is the usual fix.

## Two locks, two threads

"These occur when an operation needs to lock two resources and two threads have each acquired one of the locks, causing them to wait for each other forever." Thread one locks `a` then `b`, thread two `b` then `a`, and each sleeps between its two locks:

```console runnable
$ cat src/main.rs
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Duration;

fn main() {
    let a = Arc::new(Mutex::new("account a"));
    let b = Arc::new(Mutex::new("account b"));

    let (a1, b1) = (Arc::clone(&a), Arc::clone(&b));
    let one = thread::spawn(move || {
        let _a = a1.lock().unwrap();
        thread::sleep(Duration::from_millis(100));
        let _b = b1.lock().unwrap();
        println!("thread one has both");
    });

    let (a2, b2) = (Arc::clone(&a), Arc::clone(&b));
    let two = thread::spawn(move || {
        let _b = b2.lock().unwrap();
        thread::sleep(Duration::from_millis(100));
        let _a = a2.lock().unwrap();
        println!("thread two has both");
    });

    one.join().unwrap();
    two.join().unwrap();
}
$ timeout 3 cargo run -q; echo "exit status $?"
exit status 124
$ sed -i '19s/.*/        let _a = a2.lock().unwrap();/; 21s/.*/        let _b = b2.lock().unwrap();/' src/main.rs && sed -n '18,23p' src/main.rs
    let two = thread::spawn(move || {
        let _a = a2.lock().unwrap();
        thread::sleep(Duration::from_millis(100));
        let _b = b2.lock().unwrap();
        println!("thread two has both");
    });
$ timeout 3 cargo run -q; echo "exit status $?"
thread one has both
thread two has both
exit status 0
```

- Thread one got `a` and thread two got `b`, during their sleeps. Then each waited for the lock the other held. Neither line printed, and `timeout` stopped the program: `exit status 124`.
- The `sed` made thread two lock in the same order as thread one, `a` then `b`. Now whichever thread gets `a` first gets `b` too, and the other waits for `a`. Both lines printed: one thread finished, released both, and the other went.

Taking locks in one agreed order, everywhere in a program, is the standard fix. The practice task orders two accounts' locks by their ids.

## Poisoning

A thread that panics while holding a guard may have left the data half changed. The mutex remembers: "a mutex becomes poisoned if it recognizes that the thread holding it has panicked. Once a mutex is poisoned, all other threads are unable to access the data by default as it is likely tainted (some invariant is not being upheld)":

```console runnable
$ cat src/main.rs
use std::sync::{Arc, Mutex};
use std::thread;

fn main() {
    let scores = Arc::new(Mutex::new(vec![10, 20]));

    let s = Arc::clone(&scores);
    let result = thread::spawn(move || {
        let mut guard = s.lock().unwrap();
        guard.push(30);
        panic!("failed while holding the lock");
    })
    .join();
    println!("the thread: {}", if result.is_err() { "panicked" } else { "finished" });

    println!("is_poisoned: {}", scores.is_poisoned());
    match scores.lock() {
        Ok(guard) => println!("lock: {guard:?}"),
        Err(poisoned) => {
            println!("lock: {poisoned}");
            let guard = poisoned.into_inner();
            println!("the data anyway: {guard:?}");
        }
    }

    scores.clear_poison();
    println!("after clear_poison: {:?}", scores.lock());
}
$ cargo run -q

thread '<unnamed>' (18552) panicked at src/main.rs:11:9:
failed while holding the lock
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
the thread: panicked
is_poisoned: true
lock: poisoned lock: another task failed inside
the data anyway: [10, 20, 30]
after clear_poison: Ok([10, 20, 30])
$ cargo run -q 2>/dev/null
the thread: panicked
is_poisoned: true
lock: poisoned lock: another task failed inside
the data anyway: [10, 20, 30]
after clear_poison: Ok([10, 20, 30])
```

- The thread pushed `30`, then panicked with its guard alive. Its panic message is the first line, on stderr. The guard was dropped as the thread unwound, and that drop saw the panic and poisoned the mutex.
- `is_poisoned: true`. `scores.lock()` returned `Err`, a `PoisonError`, whose `Display` is `poisoned lock: another task failed inside`.
- The data is still there: "An acquired lock guard will be contained in the returned error." `into_inner()` on the error gave that guard, and the data was `[10, 20, 30]`, with the push the thread made before it panicked.
- `clear_poison` "allows recovering from a poisoned state and marking that it has recovered". After it, `lock` returned `Ok` again.
- The second run sent stderr to `/dev/null`, so only `main`'s lines are left.

Most code doesn't recover: "Most usage of a mutex will simply unwrap() these results, propagating panics among threads to ensure that a possibly invalid invariant is not witnessed." The `sed` adds a `lock().unwrap()` on the poisoned mutex:

```console runnable
$ sed -i 's|^    match scores.lock() {$|    println!("{:?}", scores.lock().unwrap());\n    match scores.lock() {|' src/main.rs && cargo run -q 2>&1 | grep -v '^note'

thread '<unnamed>' (18625) panicked at src/main.rs:11:9:
failed while holding the lock
the thread: panicked
is_poisoned: true

thread 'main' (18562) panicked at src/main.rs:17:36:
called `Result::unwrap()` on an `Err` value: PoisonError { .. }
```

- `called `Result::unwrap()` on an `Err` value: PoisonError { .. }`: the main thread panicked too, on the first lock after the thread's panic. One thread's panic spread to the next thread that touched the data.

## RwLock

A `Mutex` gives one thread at a time, even when they only read. "An RwLock will allow multiple readers to acquire the lock as long as a writer is not holding the lock.":

```console runnable
$ cat src/main.rs
use std::sync::RwLock;

fn main() {
    let config = RwLock::new(String::from("theme=light"));

    {
        // any number of readers at once
        let r1 = config.read().unwrap();
        let r2 = config.read().unwrap();
        println!("two readers: {r1}, {r2}");
        println!("try_write while they read: {:?}", config.try_write().map(|_| ()));
    }

    {
        let mut w = config.write().unwrap();
        w.replace_range(6.., "dark");
        println!("try_read while it writes: {:?}", config.try_read().map(|_| ()));
    }

    println!("after: {}", config.read().unwrap());
}
$ cargo run -q
two readers: theme=light, theme=light
try_write while they read: Err("WouldBlock")
try_read while it writes: Err("WouldBlock")
after: theme=dark
```

- `config.read()` returned a read guard, and a second `read()` got one too, while the first was alive: `two readers: theme=light, theme=light`.
- `try_write` while they read returned `Err("WouldBlock")`: a writer needs no readers. The `map(|_| ())` threw the guard away so the `Ok` side would print, and `TryLockError`'s `Debug` prints its `WouldBlock` variant as a string, in quotes. `try_read` and `try_write` don't block, and `WouldBlock` is their answer for "not now".
- `config.write()` returned a write guard that derefs to `&mut String`, and `replace_range` changed the text. `try_read` while it wrote was `Err("WouldBlock")` too.
- `after: theme=dark`: each guard released its lock when its block ended.

Readers on several threads at once, through an `Arc`:

```console runnable
$ cat src/main.rs
use std::sync::{Arc, RwLock};
use std::thread;

fn main() {
    let prices = Arc::new(RwLock::new(vec![("tea", 3), ("coffee", 4)]));

    let readers: Vec<_> = (1..=3)
        .map(|id| {
            let prices = Arc::clone(&prices);
            thread::spawn(move || {
                let total: u32 = prices.read().unwrap().iter().map(|(_, p)| p).sum();
                format!("reader {id} sees a total of {total}")
            })
        })
        .collect();
    for reader in readers {
        println!("{}", reader.join().unwrap());
    }

    prices.write().unwrap().push(("cocoa", 5));
    println!("{:?}", prices.read().unwrap());
}
$ cargo run -q
reader 1 sees a total of 7
reader 2 sees a total of 7
reader 3 sees a total of 7
[("tea", 3), ("coffee", 4), ("cocoa", 5)]
```

- Three readers added up the prices with read guards, at the same time if the scheduler ran them so. Each saw `7`.
- `prices.write()` pushed a new price once the readers were done.

An `RwLock` isn't a faster `Mutex`. Its bookkeeping costs more, and "The priority policy of the lock is dependent on the underlying operating system’s implementation": a writer can wait behind a stream of readers. It's worth it when reads are many, long, and writes rare.

## Check yourself

```quiz
id: guard-drop
question: "When is a `Mutex`'s lock released?"
options:
  - text: "When the `MutexGuard` that `lock` returned is dropped"
    correct: true
  - text: "When the thread calls `unlock` on the mutex"
    why: "`Mutex` has no `unlock` method. The guard's `Drop` releases the lock."
  - text: "When the thread that locked it ends"
    why: "It's released sooner, when the guard goes out of scope: the first example's lock was free again after its inner block."
explain: "A guard in a variable lives to the end of its block. A guard that's a temporary, as in `*counter.lock().unwrap() += 1`, lives to the end of its statement."
```

```quiz
id: rc-not-send
question: "Ten threads each get an `Rc::clone` of an `Rc<Mutex<i32>>`. Why doesn't it compile?"
options:
  - text: "`Rc` isn't `Send`: its count isn't updated atomically, so two threads could corrupt it"
    correct: true
  - text: "A `Mutex` can't be put in an `Rc`"
    why: "It can, on one thread. The error is about sending the `Rc` to another thread: `cannot be sent between threads safely`."
  - text: "`Rc::clone` moves the value, so only one thread gets it"
    why: "`Rc::clone` makes another pointer to the same value. That's what `Arc::clone` does too, atomically."
explain: "`Arc` is the same idea with an atomic count, so it's `Send` and `Sync` when the value inside is."
```

```quiz
id: arc-alone
question: "Threads share an `Arc<Vec<i32>>`, and one of them calls `push` on it. Does it compile?"
options:
  - text: "No: an `Arc` gives shared access only, so changing the `Vec` needs a `Mutex` or `RwLock` inside"
    correct: true
  - text: "Yes: `Arc` makes the `Vec` safe to change from any thread"
    why: "`Arc` shares ownership. It derefs to `&Vec<i32>`, and `push` needs `&mut`."
  - text: "Yes, as long as the threads are joined"
    why: "Joins don't give anyone `&mut`. The borrow checker sees an `&`, wherever it is."
explain: "That's why the counter is `Arc<Mutex<i32>>`: the `Arc` for owners on several threads, and the `Mutex` for one change at a time."
```

```quiz
id: scoped-no-arc
question: "Three scoped threads, spawned with `s.spawn` inside `thread::scope`, push into one `Mutex<Vec<&str>>` on `main`'s stack. What do they need around it?"
options:
  - text: "Nothing: they borrow the mutex, since the scope joins them before it ends"
    correct: true
  - text: "An `Arc`, as spawned threads do"
    why: "`Arc` gives owners to threads that may outlive the data. Scoped threads can't, so a `&Mutex` is enough."
  - text: "A `RefCell` inside the mutex"
    why: "The mutex already gives `&mut` through its guard, one thread at a time."
explain: "After the scope, `into_inner` took the `Vec` out of the mutex: nothing else could still be using it."
```

```quiz
id: match-deadlock
question: "`match queue.lock().unwrap().pop() { Some(n) => { queue.lock().unwrap().push(n); } None => {} }` hangs. Why?"
options:
  - text: "The guard from the scrutinee is a temporary that lives to the end of the `match`, so the second `lock` waits for it"
    correct: true
  - text: "`pop` keeps the lock until the `Vec` is empty"
    why: "`pop` returns a value. It's the guard, not `pop`, that holds the lock."
  - text: "A thread can never lock the same mutex twice in a program"
    why: "It can, one after the other: the version with `let next = ...` locked twice and worked."
explain: "Moving the `pop` into a `let` statement drops the guard at that statement's `;`, before the `match`."
```

```quiz
id: two-lock-order
question: "Thread one locks `a` then `b`. Thread two locks `b` then `a`. Sometimes the program hangs. What's the fix?"
options:
  - text: "Make both threads lock `a` before `b`"
    correct: true
  - text: "Add a sleep between the two locks"
    why: "The capture had one, and that's what made the deadlock happen every time. A sleep changes the odds, not the problem."
  - text: "Use `try_lock` for the second lock, and give up when it fails"
    why: "That can avoid the hang, but then a transfer gives up instead of happening. One order for every thread fixes the cause."
explain: "With one order, whichever thread gets `a` gets `b` too. The other waits at `a`, holding nothing."
```

```quiz
id: poisoned
question: "A thread panics while holding a mutex's guard. What does the next `lock()` return?"
options:
  - text: "`Err(PoisonError)`, with the guard inside, so the data can still be reached"
    correct: true
  - text: "`Ok`, with the data as it was before the thread locked it"
    why: "Nothing undoes the thread's changes. `into_inner` on the error showed the `30` it pushed before panicking."
  - text: "It blocks forever, because the guard was never dropped"
    why: "The guard is dropped as the thread unwinds. That drop releases the lock, and poisons it."
explain: "`unwrap` on that `Err` spreads the panic, which is what most code wants. `into_inner` and `clear_poison` are for code that can check the data and go on."
```

```quiz
id: rwlock-many
question: "Two threads hold read guards from the same `RwLock`. A third calls `try_write`. What does it get?"
options:
  - text: "`Err(TryLockError::WouldBlock)`: a writer needs the lock with no readers"
    correct: true
  - text: "A write guard, because readers don't block writers"
    why: "\"An RwLock will allow multiple readers to acquire the lock as long as a writer is not holding the lock\", and the other way round: a writer waits for every reader."
  - text: "A read guard instead"
    why: "`try_write` asks for write access, or nothing."
explain: "Many readers or one writer, never both. `write()` instead of `try_write` would wait for the read guards to be dropped."
```

```command
id: explain-e0382
question: "Print rustc's explanation of E0382, the error for a value used after it moved, as the mutex did into the first thread's closure."
accept: ["rustc --explain E0382"]
pattern: '^rustc --explain E0382$'
placeholder: rustc …
```

```command
id: quiet-stderr
question: "Run the package with Cargo, without Cargo's status lines, and send stderr, where the panic messages go, to `/dev/null`."
accept: ["cargo run -q 2>/dev/null"]
pattern: '^cargo run (-q|--quiet) 2> ?/dev/null$'
placeholder: cargo run …
```

## Practice

```task
id: bank-total
title: One account, four threads
goal: |
  `~/lab/bank` has four threads, each making 250 deposits, of 1 to 250, into one account. It doesn't compile: the account is shared through `Rc<RefCell<Account>>`, which can't be sent to another thread. `src/ledger.rs` has `record`, which says on stderr which thread made the deposit. Don't change it.

  Change `src/main.rs` so that it compiles, the four threads still make the deposits into the one account, and `cargo run` prints:

  ```
  balance: 125500 after 1000 deposits
  ```
hints:
  - "`Arc` is the `Rc` whose count threads can share, and `Mutex` is the `RefCell` they can share: `lock()` in place of `borrow_mut()`."
folder: /home/learner/lab/bank
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/bank/Cargo.toml ]; then
    pkg /home/learner/lab/bank
    cat > /home/learner/lab/bank/src/ledger.rs <<'RS'
  /// Records a deposit of `amount`. Says on stderr which thread made it.
  pub fn record(amount: u64) -> u64 {
      eprintln!("deposited on {:?}", std::thread::current().id());
      amount
  }
  RS
    cat > /home/learner/lab/bank/src/main.rs <<'RS'
  mod ledger;

  use std::cell::RefCell;
  use std::rc::Rc;
  use std::thread;

  #[derive(Default)]
  struct Account {
      balance: u64,
      deposits: u32,
  }

  fn main() {
      let account = Rc::new(RefCell::new(Account::default()));

      let mut handles = Vec::new();
      for _ in 0..4 {
          let account = Rc::clone(&account);
          handles.push(thread::spawn(move || {
              for amount in 1..=250 {
                  let mut account = account.borrow_mut();
                  account.balance += ledger::record(amount);
                  account.deposits += 1;
              }
          }));
      }
      for handle in handles {
          handle.join().unwrap();
      }

      let account = account.borrow();
      println!("balance: {} after {} deposits", account.balance, account.deposits);
  }
  RS
  fi
checks:
  - name: cargo run prints the balance and the number of deposits
    run: |
      cd /home/learner/lab/bank || exit 1
      cargo run -q 2>/var/cache/sy-grade/bank.err || grep -m 1 -E '^error' /var/cache/sy-grade/bank.err
    expect: "balance: 125500 after 1000 deposits"
    timeout: 120
  - name: Four threads deposit, and main doesn't
    run: |
      cd /home/learner/lab/bank || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      ids=$(./target/debug/bank 2>&1 >/dev/null | grep '^deposited on')
      echo "deposits: $(printf '%s\n' "$ids" | grep -c .)"
      echo "threads: $(printf '%s\n' "$ids" | sort -u | grep -c .)"
      if printf '%s\n' "$ids" | grep -q 'ThreadId(1)$'; then echo "main deposited"; else echo "main didn't deposit"; fi
    expect: |
      deposits: 1000
      threads: 4
      main didn't deposit
    timeout: 120
  - name: ledger.rs is as it was
    run: |
      grep -c -F 'eprintln!("deposited on {:?}", std::thread::current().id());' /home/learner/lab/bank/src/ledger.rs
    expect: "1"
    timeout: 30
solution: |
  cd /home/learner/lab/bank
  sed -i 's|^use std::cell::RefCell;$|use std::sync::{Arc, Mutex};|; /^use std::rc::Rc;$/d; s|Rc::new(RefCell::new(|Arc::new(Mutex::new(|; s|Rc::clone(|Arc::clone(|; s|account.borrow_mut()|account.lock().unwrap()|; s|account.borrow()|account.lock().unwrap()|' src/main.rs
  cargo run 2>/dev/null
```

```task
id: lock-order
title: Two locks, one order
goal: |
  `~/lab/transfer` has two accounts, each with its balance in a `Mutex`, and two threads moving money between them: one moves 3 from account 1 to account 2, 100,000 times, and the other moves 2 back, 100,000 times. `transfer` in `src/lib.rs` locks the account the money comes from, then the one it goes to. With the threads going opposite ways, the program hangs, nearly every time.

  Change `transfer` so that it always locks the account with the lower `id` first, whichever way the money goes. `cargo run` then always ends, and prints:

  ```
  account 1: -99000
  account 2: 101000
  total: 2000
  ```
hints:
  - "Pick which account to lock first by comparing `from.id` and `to.id`; the money still comes out of `from` and goes into `to`."
  - "`let (mut a, mut b);` declares two variables to set later, in either branch of an `if`."
folder: /home/learner/lab/transfer
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/transfer/Cargo.toml ]; then
    pkg /home/learner/lab/transfer
    cat > /home/learner/lab/transfer/src/lib.rs <<'RS'
  use std::sync::Mutex;

  pub struct Account {
      pub id: u32,
      pub balance: Mutex<i64>,
  }

  impl Account {
      pub fn new(id: u32, balance: i64) -> Account {
          Account { id, balance: Mutex::new(balance) }
      }
  }

  /// Moves `amount` from one account to the other.
  pub fn transfer(from: &Account, to: &Account, amount: i64) {
      let mut from_balance = from.balance.lock().unwrap();
      let mut to_balance = to.balance.lock().unwrap();
      *from_balance -= amount;
      *to_balance += amount;
  }
  RS
    cat > /home/learner/lab/transfer/src/main.rs <<'RS'
  use std::thread;
  use transfer::{transfer, Account};

  fn main() {
      let a = Account::new(1, 1000);
      let b = Account::new(2, 1000);

      thread::scope(|s| {
          s.spawn(|| {
              for _ in 0..100_000 {
                  transfer(&a, &b, 3);
              }
          });
          s.spawn(|| {
              for _ in 0..100_000 {
                  transfer(&b, &a, 2);
              }
          });
      });

      let a = *a.balance.lock().unwrap();
      let b = *b.balance.lock().unwrap();
      println!("account 1: {a}");
      println!("account 2: {b}");
      println!("total: {}", a + b);
  }
  RS
  fi
checks:
  - name: Five runs, each ends with the same balances
    run: |
      cd /home/learner/lab/transfer || exit 1
      cargo build -q 2>/var/cache/sy-grade/transfer.err || { grep -m 1 -E '^error' /var/cache/sy-grade/transfer.err; exit 0; }
      for run in 1 2 3 4 5; do
        timeout 20 ./target/debug/transfer 2>/dev/null
        [ $? -eq 124 ] && echo "a run didn't end in 20 seconds"
      done | sort | uniq -c | sed 's/^ *//'
    expect: |
      5 account 1: -99000
      5 account 2: 101000
      5 total: 2000
    timeout: 180
  - name: transfer holds account 2 only after it has account 1
    run: |
      # a test of the learner's library: the test holds account 1's lock, and a transfer from 2
      # to 1 waits for it; account 2 has to stay free while it waits
      d=/var/cache/sy-grade/transfer
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/transfer/src /home/learner/lab/transfer/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/order.rs <<'RS'
      use std::thread;
      use std::time::{Duration, Instant};
      use transfer::{transfer, Account};

      #[test]
      fn lower_id_first() {
          let a = Account::new(1, 100);
          let b = Account::new(2, 100);
          thread::scope(|s| {
              let held = a.balance.lock().unwrap();
              let t = s.spawn(|| transfer(&b, &a, 30));
              let until = Instant::now() + Duration::from_secs(1);
              while Instant::now() < until {
                  assert!(b.balance.try_lock().is_ok(), "account 2 was locked while the transfer waited for account 1");
                  thread::sleep(Duration::from_millis(10));
              }
              drop(held);
              t.join().unwrap();
          });
          assert_eq!(*a.balance.lock().unwrap(), 130);
          assert_eq!(*b.balance.lock().unwrap(), 70);
      }
      RS
      if timeout 60 cargo test -q --test order >/dev/null 2>&1; then echo "account 1 first: yes"; else echo "account 1 first: no"; fi
    expect: "account 1 first: yes"
    timeout: 120
solution: |
  cd /home/learner/lab/transfer
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("""    let mut from_balance = from.balance.lock().unwrap();
      let mut to_balance = to.balance.lock().unwrap();
  """, """    let (mut from_balance, mut to_balance);
      if from.id < to.id {
          from_balance = from.balance.lock().unwrap();
          to_balance = to.balance.lock().unwrap();
      } else {
          to_balance = to.balance.lock().unwrap();
          from_balance = from.balance.lock().unwrap();
      }
  """)
  open(p, "w").write(t)
  PY
  cargo run
```

```task
id: poisoned-scores
title: After a panic
goal: |
  In `~/lab/scores`, a thread locks a `Mutex<Vec<i32>>` of three scores and adds points to them with `curve`, from `src/grades.rs`. There are only two points, so `curve` panics on the third score, with the lock held: the first two scores are updated and the third isn't, and the mutex is poisoned. Then `main`'s `lock().unwrap()` panics too. Don't change `grades.rs`.

  Change `main` so that, after it prints the first two lines, it:

  - takes the half-updated scores out of the poisoned mutex, and prints them;
  - puts the original scores back, and prints them;
  - clears the poison, and prints `is_poisoned` again.

  `cargo run` prints this, and exits with status 0:

  ```
  curve failed: true
  poisoned: true
  half-updated: [15, 25, 30]
  restored: [10, 20, 30]
  poisoned: false
  ```
hints:
  - "`lock()` returns `Err(PoisonError)` on a poisoned mutex, and `PoisonError::into_inner` gives you the guard anyway."
  - "`Mutex::clear_poison` marks the mutex as fine again: call it once the data is right."
folder: /home/learner/lab/scores
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/scores/Cargo.toml ]; then
    pkg /home/learner/lab/scores
    cat > /home/learner/lab/scores/src/grades.rs <<'RS'
  /// Adds `points[i]` to `scores[i]`, one score at a time. Panics when `points` runs out first.
  pub fn curve(scores: &mut [i32], points: &[i32]) {
      for i in 0..scores.len() {
          scores[i] += points[i];
      }
  }
  RS
    cat > /home/learner/lab/scores/src/main.rs <<'RS'
  mod grades;

  use std::sync::{Arc, Mutex};
  use std::thread;

  fn main() {
      let original = vec![10, 20, 30];
      let scores = Arc::new(Mutex::new(original.clone()));

      let shared = Arc::clone(&scores);
      let result = thread::spawn(move || {
          let mut scores = shared.lock().unwrap();
          grades::curve(&mut scores, &[5, 5]);
      })
      .join();
      println!("curve failed: {}", result.is_err());
      println!("poisoned: {}", scores.is_poisoned());

      let scores = scores.lock().unwrap();
      println!("scores: {scores:?}");
  }
  RS
  fi
checks:
  - name: cargo run recovers the scores, and exits with status 0
    run: |
      cd /home/learner/lab/scores || exit 1
      cargo build -q 2>/var/cache/sy-grade/scores.err || { grep -m 1 -E '^error' /var/cache/sy-grade/scores.err; exit 0; }
      ./target/debug/scores 2>/dev/null
      echo "exit status $?"
    expect: |
      curve failed: true
      poisoned: true
      half-updated: [15, 25, 30]
      restored: [10, 20, 30]
      poisoned: false
      exit status 0
    timeout: 120
  - name: Only the curve thread panics
    run: |
      cd /home/learner/lab/scores || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      ./target/debug/scores 2>&1 >/dev/null | grep -A 1 "panicked" | grep -v -E "^thread|^--" || echo "nothing panicked"
    expect: "index out of bounds: the len is 2 but the index is 2"
    timeout: 120
  - name: grades.rs is as it was
    run: |
      grep -c -F 'scores[i] += points[i];' /home/learner/lab/scores/src/grades.rs
    expect: "1"
    timeout: 30
solution: |
  cd /home/learner/lab/scores
  python3 - <<'PY'
  p = "src/main.rs"; t = open(p).read()
  t = t.replace("""    let scores = scores.lock().unwrap();
      println!("scores: {scores:?}");
  """, """    let mut guard = scores.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
      println!("half-updated: {guard:?}");
      *guard = original;
      println!("restored: {guard:?}");
      drop(guard);
      scores.clear_poison();
      println!("poisoned: {}", scores.is_poisoned());
  """)
  open(p, "w").write(t)
  PY
  cargo run
```
