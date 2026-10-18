---
id: shared-state
title: "Shared state"
summary: "The server of the last lesson keeps a `HashMap` per connection. This lesson shares one between every connection, behind an `Arc<Mutex<_>>`, with the values as `Bytes`, which clone without copying. Then the trouble a lock can cause in async code: a `MutexGuard` held across an `.await`, the `Send` error it gives, why `drop` doesn't fix it, and the deadlock you get when nothing stops you. Then the fixes: a scope, locking only in methods that aren't `async`, Tokio's own `Mutex`, and a map split into shards."
minutes: 50
objectives:
  - "Share one `HashMap` between every connection's task with an `Arc<Mutex<_>>`, a clone of the `Arc` per task"
  - "Explain what cloning a `Bytes` copies, and why mini-redis uses it for values"
  - "Choose between `std::sync::Mutex` and `tokio::sync::Mutex`, by whether the lock is held across an `.await`"
  - "Fix the `Send` error of a `MutexGuard` held across an `.await` with a scope, or a method that isn't `async`"
  - "Explain how a lock held across an `.await` deadlocks a thread, and when sharding a lock helps"
sources:
  - title: "Tokio tutorial, Shared state"
    url: https://tokio.rs/tokio/tutorial/shared-state
  - title: "tokio, Struct tokio::sync::Mutex"
    url: https://docs.rs/tokio/latest/tokio/sync/struct.Mutex.html
  - title: "bytes, Struct bytes::Bytes"
    url: https://docs.rs/bytes/latest/bytes/struct.Bytes.html
  - title: "std, Struct std::sync::MutexGuard"
    url: https://doc.rust-lang.org/std/sync/struct.MutexGuard.html
resources:
  - title: "Shared mutable state in Rust"
    url: https://draft.ryhl.io/blog/shared-mutable-state/
    kind: article
    note: "Alice Ryhl's longer take on the struct-with-non-async-methods pattern, with a full example. The tutorial points to it."
  - title: "mini-redis, src/db.rs"
    url: https://github.com/tokio-rs/mini-redis/blob/master/src/db.rs
    kind: reference
    note: "mini-redis's own shared store: an `Arc<Shared>` with a `std::sync::Mutex`, locked only inside methods that aren't `async`."
  - title: "dashmap"
    url: https://docs.rs/dashmap
    kind: reference
    note: "A sharded concurrent `HashMap`, the tutorial's pick when you need more than a fixed set of shards."
---

## Two ways to share

The last lesson's server forgot every value when its connection closed. "We will fix that in this article." The tutorial names two ways to share state between tasks:

- "Guard the shared state with a Mutex."
- "Spawn a task to manage the state and use message passing to operate on it."

The store here is a `HashMap`, and `insert` and `get` aren't `async`: "Neither of these operations is asynchronous, so we will use a `Mutex`." The second way is the next lesson's.

## Bytes

mini-redis keeps values as `Bytes`, from the `bytes` crate, rather than `Vec<u8>`. "The biggest feature it adds over `Vec<u8>` is shallow cloning." Add it to `~/lab/my-redis`:

```console runnable
$ cargo add bytes@1.12.1
    Updating crates.io index
      Adding bytes v1.12.1 to dependencies
             Features:
             + std
             - extra-platforms
             - serde
```

- `cargo add` wrote `bytes = "1.12.1"` under `[dependencies]` in `Cargo.toml`. With no version, it picks the newest; the lessons pin one.
- `+ std` is the one feature on by default.

Shallow cloning, in `~/lab/tasks`, the last lesson's scratch package, after `cargo add bytes@1.12.1` there too:

```console runnable
$ cat src/main.rs
use bytes::Bytes;

fn main() {
    let v: Vec<u8> = b"hello, tokio".to_vec();
    let v2 = v.clone();
    println!(
        "Vec clone, same bytes in memory: {}",
        v.as_ptr() == v2.as_ptr()
    );

    let b = Bytes::from(v);
    let b2 = b.clone();
    println!(
        "Bytes clone, same bytes in memory: {}",
        b.as_ptr() == b2.as_ptr()
    );

    let tail = b.slice(7..);
    let offset = tail.as_ptr() as usize - b.as_ptr() as usize;
    println!("slice {:?}, {offset} bytes into the same memory", tail);
    println!("{} bytes, {:?}", b2.len(), b2);
}
$ cargo run -q
Vec clone, same bytes in memory: false
Bytes clone, same bytes in memory: true
slice b"tokio", 7 bytes into the same memory
12 bytes, b"hello, tokio"
```

- `v.clone()` copied the 12 bytes to new memory: the two `Vec`s point to different places.
- `b.clone()` didn't: both `Bytes` point to the same memory. In the tutorial's words, "a `Bytes` instance is a reference-counted handle to some underlying data." Cloning one adds to the count, like `Arc::clone`.
- `b.slice(7..)` is a third handle to the same memory, starting 7 bytes in. A `Bytes` is a view: a pointer, a length, and the shared memory behind them.
- The values a server stores get cloned for every `GET` that reads them; with `Bytes`, that's a count going up, whatever their size.

## One map for every connection

The `HashMap` moves out of `process` into `main`, wrapped in `Arc<Mutex<_>>`: "The `HashMap` will be shared across many tasks and potentially many threads." Each task gets a clone of the `Arc`. In `~/lab/my-redis`:

```console runnable
$ cat src/main.rs
use bytes::Bytes;
use mini_redis::{Connection, Frame};
use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use tokio::net::{TcpListener, TcpStream};

type Db = Arc<Mutex<HashMap<String, Bytes>>>;

#[tokio::main]
async fn main() {
    let listener = TcpListener::bind("127.0.0.1:8080").await.unwrap();

    println!("Listening");

    let db = Arc::new(Mutex::new(HashMap::new()));

    loop {
        let (socket, _) = listener.accept().await.unwrap();
        // Clone the handle to the hash map.
        let db = db.clone();

        println!("Accepted");
        tokio::spawn(async move {
            process(socket, db).await;
        });
    }
}

async fn process(socket: TcpStream, db: Db) {
    use mini_redis::Command::{self, Get, Set};

    // Connection, provided by `mini-redis`, handles parsing frames from
    // the socket
    let mut connection = Connection::new(socket);

    while let Some(frame) = connection.read_frame().await.unwrap() {
        let response = match Command::from_frame(frame).unwrap() {
            Set(cmd) => {
                let mut db = db.lock().unwrap();
                db.insert(cmd.key().to_string(), cmd.value().clone());
                Frame::Simple("OK".to_string())
            }
            Get(cmd) => {
                let db = db.lock().unwrap();
                if let Some(value) = db.get(cmd.key()) {
                    Frame::Bulk(value.clone())
                } else {
                    Frame::Null
                }
            }
            cmd => panic!("unimplemented {:?}", cmd),
        };

        // Write the response to the client
        connection.write_frame(&response).await.unwrap();
    }
}
$ cargo build -q
$ mini-redis-cli --port 8080 set lang rust
OK
$ mini-redis-cli --port 8080 get lang
"rust"
$ mini-redis-cli --port 8080 get nothing-here
(nil)
$ cargo run -q --example hello-redis
got value from the server; result=Some(b"world")
$ mini-redis-cli --port 8080 get hello
"world"
```

- `type Db = Arc<Mutex<HashMap<String, Bytes>>>` names the shared store's type once. `process` takes a `Db`.
- `let db = db.clone();` in the loop: a new `Arc` for the task, to the same map. The tutorial calls it a handle, Tokio's word for "a value that provides access to some shared state."
- `db.lock().unwrap()` locks the map for the rest of its block, and gives a `MutexGuard` to use it through. The guard is dropped at the end of the match arm, before `write_frame(...).await`.
- `cmd.value()` is a `&Bytes` now, and `.clone()` of it, and of `value` for the answer, copies no bytes.
- Every `mini-redis-cli` command is a connection of its own. `set lang rust` on one, `get lang` on the next: `"rust"`. The example's `set` then `get hello` from the command line: `"world"`. A missing key is still `(nil)`.

The server's terminal printed a line for each connection:

```console runnable
$ cargo run -q
Listening
Accepted
Accepted
Accepted
Accepted
Accepted
```

- Five connections: three `mini-redis-cli` commands, the example's one connection, and the last `get`.

## std's Mutex or Tokio's

The `Mutex` here is `std::sync::Mutex`, in async code. "A common error is to unconditionally use `tokio::sync::Mutex` from within async code."

- A std `Mutex` that's already locked blocks the thread that asks for it, and with it every other task waiting for that worker. For a lock held as long as an `insert`, that's short.
- Tokio's `Mutex` makes the task wait instead, at an `.await`, and the worker goes on with other tasks. It costs more: "the asynchronous mutex uses a synchronous mutex internally."
- The rule of thumb: "using a synchronous mutex from within asynchronous code is fine as long as contention remains low and the lock is not held across calls to `.await`."

Tokio's own documentation agrees: "Contrary to popular belief, it is ok and often preferred to use the ordinary Mutex from the standard library in asynchronous code."

## A MutexGuard across an .await

The tutorial's next example locks, counts, and then does some async work while the guard is still alive. In `~/lab/tasks`, spawned from `main`:

```console runnable
$ cat src/main.rs
use std::sync::{Arc, Mutex, MutexGuard};

async fn do_something_async() {
    tokio::task::yield_now().await;
}

async fn increment_and_do_stuff(mutex: &Mutex<i32>) {
    let mut lock: MutexGuard<i32> = mutex.lock().unwrap();
    *lock += 1;

    do_something_async().await;
} // lock goes out of scope here

#[tokio::main]
async fn main() {
    let mutex = Arc::new(Mutex::new(0));
    let task_mutex = mutex.clone();
    tokio::spawn(async move {
        increment_and_do_stuff(&task_mutex).await;
    })
    .await
    .unwrap();
    println!("count: {}", mutex.lock().unwrap());
}
$ cargo build -q
error: future cannot be sent between threads safely
   --> src/main.rs:18:5
    |
 18 | /     tokio::spawn(async move {
 19 | |         increment_and_do_stuff(&task_mutex).await;
 20 | |     })
    | |______^ future created by async block is not `Send`
    |
    = help: within `{async block@src/main.rs:18:18: 18:28}`, the trait `Send` is not implemented for `std::sync::MutexGuard<'_, i32>`
note: future is not `Send` as this value is used across an await
   --> src/main.rs:11:26
    |
  8 |     let mut lock: MutexGuard<i32> = mutex.lock().unwrap();
    |         -------- has type `std::sync::MutexGuard<'_, i32>` which is not `Send`
...
 11 |     do_something_async().await;
    |                          ^^^^^ await occurs here, with `mut lock` maybe used later
note: required by a bound in `tokio::spawn`
   --> /home/learner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/tokio-1.53.3/src/task/spawn.rs:176:21
    |
174 |     pub fn spawn<F>(future: F) -> JoinHandle<F::Output>
    |            ----- required by a bound in this function
175 |     where
176 |         F: Future + Send + 'static,
    |                     ^^^^ required by this bound in `spawn`
```

- ``future cannot be sent between threads safely``: the task `tokio::spawn` got isn't `Send`.
- The note says why: ``has type `std::sync::MutexGuard<'_, i32>` which is not `Send` ``, and ``await occurs here, with `mut lock` maybe used later``. The guard is alive at the `.await`, so it's part of the future's state there.
- The error happens "because the Tokio runtime can move a task between threads at every `.await`." A std `MutexGuard` must be dropped on the thread that locked it, so it can't be `Send`, and a future holding one isn't either.

Dropping the guard by hand before the `.await` looks like the fix:

```console runnable
$ sed -n '7,13p' src/main.rs
async fn increment_and_do_stuff(mutex: &Mutex<i32>) {
    let mut lock: MutexGuard<i32> = mutex.lock().unwrap();
    *lock += 1;
    drop(lock);

    do_something_async().await;
}
$ cargo build -q
error: future cannot be sent between threads safely
   --> src/main.rs:19:5
    |
 19 | /     tokio::spawn(async move {
 20 | |         increment_and_do_stuff(&task_mutex).await;
 21 | |     })
    | |______^ future created by async block is not `Send`
    |
    = help: within `{async block@src/main.rs:19:18: 19:28}`, the trait `Send` is not implemented for `std::sync::MutexGuard<'_, i32>`
note: future is not `Send` as this value is used across an await
   --> src/main.rs:12:26
    |
  8 |     let mut lock: MutexGuard<i32> = mutex.lock().unwrap();
    |         -------- has type `std::sync::MutexGuard<'_, i32>` which is not `Send`
...
 12 |     do_something_async().await;
    |                          ^^^^^ await occurs here, with `mut lock` maybe used later
note: required by a bound in `tokio::spawn`
   --> /home/learner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/tokio-1.53.3/src/task/spawn.rs:176:21
    |
174 |     pub fn spawn<F>(future: F) -> JoinHandle<F::Output>
    |            ----- required by a bound in this function
175 |     where
176 |         F: Future + Send + 'static,
    |                     ^^^^ required by this bound in `spawn`
```

- The same error. "This is because the compiler currently calculates whether a future is `Send` based on scope information only." `lock`'s scope is the whole function body, which includes the `.await`, `drop` or not.

A block of its own ends the guard's scope before the `.await`:

```console runnable
$ sed -n '7,14p' src/main.rs
async fn increment_and_do_stuff(mutex: &Mutex<i32>) {
    {
        let mut lock: MutexGuard<i32> = mutex.lock().unwrap();
        *lock += 1;
    } // lock goes out of scope here

    do_something_async().await;
}
$ cargo run -q
count: 1
```

- The guard is dropped at the block's `}`, before `do_something_async().await`. The future holds no guard at the `.await`, so it's `Send`, and the task ran: `count: 1`.

## When it compiles, and hangs

`tokio::spawn` asks for `Send`; running futures on the current task, with `join!` on a current-thread runtime, doesn't. The same mistake then compiles. "You should not try to circumvent this issue by spawning the task in a way that does not require it to be `Send`." Two futures that each hold the lock across a 100ms sleep:

```console runnable
$ cat src/main.rs
use std::sync::Mutex;
use std::time::Duration;

async fn increment_slowly(mutex: &Mutex<i32>, name: &str) {
    println!("{name}: locking");
    let mut lock = mutex.lock().unwrap();
    println!("{name}: locked");
    *lock += 1;
    tokio::time::sleep(Duration::from_millis(100)).await;
    println!("{name}: done");
}

#[tokio::main(flavor = "current_thread")]
async fn main() {
    let mutex = Mutex::new(0);
    tokio::join!(increment_slowly(&mutex, "a"), increment_slowly(&mutex, "b"));
    println!("count: {}", mutex.lock().unwrap());
}
$ timeout 5 cargo run -q; echo "exit status: $?"
a: locking
a: locked
b: locking
exit status: 124
```

- `a` locked, and went to sleep with the lock held. Its `.await` handed the thread back to `join!`, which polled `b`.
- `b` called `lock()`, and the std `Mutex` blocked the thread: the only thread, the one `a` needs to finish its sleep and drop its guard. Neither moves again. `timeout 5` ended it, with status 124.
- "The code compiles, but it deadlocks!" The tutorial says it of mutex crates whose guards are `Send`, which `tokio::spawn` takes: the compiler can't stop those either.

## Lock only where you can't await

The safest shape, in the tutorial's words: "wrap it in a struct, and lock the mutex only inside non-async methods on that struct." A method that isn't `async` can't `.await`, so its guard can't be held across one. A hundred tasks:

```console runnable
$ cat src/main.rs
use std::sync::{Arc, Mutex};

struct CanIncrement {
    mutex: Mutex<i32>,
}
impl CanIncrement {
    // This function is not marked async.
    fn increment(&self) {
        let mut lock = self.mutex.lock().unwrap();
        *lock += 1;
    }
}

async fn do_something_async() {
    tokio::task::yield_now().await;
}

async fn increment_and_do_stuff(can_incr: &CanIncrement) {
    can_incr.increment();
    do_something_async().await;
}

#[tokio::main]
async fn main() {
    let counter = Arc::new(CanIncrement {
        mutex: Mutex::new(0),
    });
    let mut handles = Vec::new();
    for _ in 0..100 {
        let counter = counter.clone();
        handles.push(tokio::spawn(async move {
            increment_and_do_stuff(&counter).await;
        }));
    }
    for handle in handles {
        handle.await.unwrap();
    }
    println!("count: {}", counter.mutex.lock().unwrap());
}
$ cargo run -q
count: 100
```

- `increment` locks, adds one, and drops the guard at its end. `increment_and_do_stuff` never sees a guard, so its future is `Send`, and `tokio::spawn` takes it.
- `count: 100`: the lock kept the hundred increments from losing any.
- mini-redis's own `Db` is built this way: `Arc<Shared>` with a std `Mutex` inside, locked only by methods that aren't `async`.

## Tokio's Mutex

When the lock really must be held across an `.await`, `tokio::sync::Mutex` can be: "the lock guard is designed to be held across .await points." The deadlocked program, with Tokio's `Mutex`:

```console runnable
$ grep -n -E 'Mutex|lock\(\)' src/main.rs
1:use tokio::sync::Mutex;
4:async fn increment_slowly(mutex: &Mutex<i32>, name: &str) {
6:    let mut lock = mutex.lock().await;
15:    let mutex = Mutex::new(0);
17:    println!("count: {}", mutex.lock().await);
$ timeout 5 cargo run -q; echo "exit status: $?"
a: locking
a: locked
b: locking
a: done
b: locked
b: done
count: 2
exit status: 0
```

- `lock()` is an `async fn` now, and `.await`ed: when the lock is taken, the task waits there and the thread goes on with others.
- `b: locking`, then `a: done`: `b` waited at its `.await`, `a`'s sleep finished, and `a` dropped its guard. Then `b` got the lock: `count: 2`.
- Waiting tasks get the lock in order: "Tokio's Mutex operates on a guaranteed FIFO basis."
- "The primary use case for the async mutex is to provide shared mutable access to IO resources such as a database connection." For a plain `HashMap`, a std `Mutex` and short locks are better.

## Contention and shards

A std `Mutex` locked by many tasks at once, on many workers, makes them wait on each other: "This will not only block the current task but it will also block all other tasks scheduled on the current thread." The tutorial's advice: "the best fix is rarely to switch to the Tokio mutex." It lists a manager task, a restructure, or sharding the mutex.

Keys in a store are independent, so the map can be split: N maps, each with its own `Mutex`, and a key's hash picks the one it lives in.

```console runnable
$ cat src/main.rs
use std::collections::HashMap;
use std::hash::{BuildHasher, BuildHasherDefault, DefaultHasher};
use std::sync::{Arc, Mutex};

type ShardedDb = Arc<Vec<Mutex<HashMap<String, Vec<u8>>>>>;

fn new_sharded_db(num_shards: usize) -> ShardedDb {
    let mut db = Vec::with_capacity(num_shards);
    for _ in 0..num_shards {
        db.push(Mutex::new(HashMap::new()));
    }
    Arc::new(db)
}

// the shard a key belongs in: its hash, modulo the number of shards
fn shard_of(db: &ShardedDb, key: &str) -> usize {
    let hash = BuildHasherDefault::<DefaultHasher>::default().hash_one(key);
    (hash % db.len() as u64) as usize
}

fn main() {
    let db = new_sharded_db(4);
    for key in [
        "apple", "banana", "cherry", "date", "elder", "fig", "grape", "hazel",
    ] {
        let shard = shard_of(&db, key);
        db[shard]
            .lock()
            .unwrap()
            .insert(key.to_string(), b"1".to_vec());
        println!("{key:>6} -> shard {shard}");
    }
    let sizes: Vec<usize> = db.iter().map(|shard| shard.lock().unwrap().len()).collect();
    println!("keys per shard: {sizes:?}");
}
$ cargo run -q
 apple -> shard 2
banana -> shard 3
cherry -> shard 1
  date -> shard 2
 elder -> shard 2
   fig -> shard 2
 grape -> shard 2
 hazel -> shard 3
keys per shard: [0, 1, 5, 2]
```

- `ShardedDb` is the tutorial's: a `Vec` of `Mutex`es, created once, in an `Arc`.
- `hash_one(key)` hashes the key; `% db.len()` turns the hash into a shard number. The same key always gets the same shard, so `GET` finds what `SET` put.
- Two tasks with keys in different shards lock different `Mutex`es, and never wait on each other.
- The number of shards is fixed when the map is made. The `dashmap` crate is a sharded map that does the rest.

## Check yourself

```quiz
id: bytes-clone
question: "A value stored as `Bytes` is cloned for a `GET`. What does the clone copy?"
options:
  - text: "A handle: a pointer to the same memory, with its reference count raised"
    correct: true
  - text: "The value's bytes, like `Vec::clone`"
    why: "`Bytes clone, same bytes in memory: true`: both point to the same memory."
  - text: "Nothing: the clone borrows the original"
    why: "A clone owns its handle, and the memory lives while any handle does, like an `Arc`."
explain: "\"In other words, calling `clone()` on a `Bytes` instance does not copy the underlying data.\""
```

```quiz
id: db-clone-per-task
question: "Why does the accept loop run `let db = db.clone();` before `tokio::spawn`?"
options:
  - text: "The task moves a handle of its own, an `Arc` to the same map, and the loop keeps `db` for the next connection"
    correct: true
  - text: "Each connection gets a copy of the map"
    why: "Cloning an `Arc` copies a pointer. `set` on one connection and `get` on the next found `\"rust\"`."
  - text: "`Mutex` requires a clone per lock"
    why: "A `Mutex` is locked through any reference to it. The clone is of the `Arc` around it."
explain: "Without it, the first task's `async move` would take `db`, and the next loop gives E0382."
```

```quiz
id: which-mutex
question: "The server's `HashMap` is locked for an `insert` or a `get`, and never across an `.await`. Which `Mutex` fits?"
options:
  - text: "`std::sync::Mutex`"
    correct: true
  - text: "`tokio::sync::Mutex`, because the code is async"
    why: "\"A common error is to unconditionally use `tokio::sync::Mutex` from within async code.\""
  - text: "Neither: a `HashMap` can't be shared between tasks"
    why: "Behind an `Arc<Mutex<_>>` it is: every connection saw the same values."
explain: "The async mutex earns its cost only when a guard must live across an `.await`."
```

```quiz
id: guard-not-send
question: "Why can't `tokio::spawn` take a task that holds a std `MutexGuard` across an `.await`?"
options:
  - text: "The guard isn't `Send`, so neither is the task, and the runtime may move a task to another thread at any `.await`"
    correct: true
  - text: "A `Mutex` can't be locked inside a task"
    why: "It can: the server locks one in every connection's task. The guard just has to be gone by the `.await`."
  - text: "The guard isn't `'static`"
    why: "The error was ``future cannot be sent between threads safely``, the `Send` bound."
explain: "A std `MutexGuard` isn't `Send`, which \"means that you can't send a mutex lock to another thread\"."
```

```quiz
id: drop-not-enough
question: "`drop(lock);` before the `.await` still gave the `Send` error. Why?"
options:
  - text: "The compiler decides what the future holds at an `.await` by scope, and `lock`'s scope runs to the end of the function"
    correct: true
  - text: "`drop` doesn't drop a `MutexGuard`"
    why: "It does, and unlocks the mutex. The compiler's `Send` check just doesn't look at it."
  - text: "The `.await` must come before the lock"
    why: "A block around the lock, ending before the `.await`, fixed it with the same order."
explain: "Until the compiler sees `drop`, \"you must explicitly use a scope.\""
```

```quiz
id: join-deadlock
question: "Two futures under `join!` on a current-thread runtime each held a std lock across a sleep. Why did the program hang?"
options:
  - text: "`b`'s `lock()` blocked the only thread, while `a`, holding the lock, needed that thread to finish its sleep"
    correct: true
  - text: "`join!` runs its futures one after another"
    why: "It polls them in turn on one task: `b: locking` printed while `a` slept."
  - text: "A std `Mutex` can't be used in async code"
    why: "The server uses one in every task. The trouble is the guard alive across the `.await`."
explain: "Nothing asked for `Send` here, so the compiler had no reason to stop it."
```

```quiz
id: tokio-mutex-when
question: "When is `tokio::sync::Mutex` the right choice?"
options:
  - text: "When the guard has to be held across an `.await`, such as a shared connection used for a whole request"
    correct: true
  - text: "Whenever the lock is used in async code"
    why: "Tokio's own docs: \"it is ok and often preferred to use the ordinary Mutex from the standard library in asynchronous code.\""
  - text: "When the lock is contended"
    why: "If contention is the trouble, \"the best fix is rarely to switch to the Tokio mutex.\" A manager task or shards help more."
explain: "It costs more than a std `Mutex`, and a manager task, next lesson, is often better still for I/O."
```

```quiz
id: sharding
question: "What does sharding the store's mutex change?"
options:
  - text: "Keys are spread over several maps, each with its own lock, so tasks using keys in different shards don't wait on each other"
    correct: true
  - text: "Each key gets a lock of its own"
    why: "Four shards, eight keys: `keys per shard: [0, 1, 5, 2]`. Keys in one shard share its lock."
  - text: "The locks become async"
    why: "Each shard is a std `Mutex<HashMap<_, _>>`, locked and dropped as before."
explain: "The shard is the key's hash modulo the number of shards, so a key always lands in the same one."
```

```command
id: add-bytes
question: "Add the `bytes` crate to the package's dependencies, with cargo."
accept: ["cargo add bytes", "cargo add bytes@1.12.1"]
pattern: '^cargo add bytes(@[0-9][0-9.]*)?$'
placeholder: cargo add …
```

```command
id: cli-set
question: "With mini-redis-cli, set the key `lang` to `rust` on the server on port 8080."
accept: ["mini-redis-cli --port 8080 set lang rust"]
pattern: '^mini-redis-cli --port( |=)8080 set lang rust$'
placeholder: mini-redis-cli …
```

## Practice

```task
id: one-store
title: One store for every connection
goal: |
  `~/lab/shared-kv` is the last lesson's server on port 8081, a task per connection, and a `HashMap` per connection: a value set on one connection is gone on the next.

  Give it one store, shared by every connection, so that:

  - `mini-redis-cli --port 8081 set color blue`, then `mini-redis-cli --port 8081 get color`, answers `"blue"`;
  - ten clients setting values at once all keep theirs;
  - a key nobody set is still `(nil)`.

  `bytes` is in its dependencies. To try it: `cargo run` in one terminal, and the `mini-redis-cli` commands in another.
hints:
  - "Make the map once in `main`, as `Arc::new(Mutex::new(HashMap::new()))`, with `std::sync::Mutex`, and pass `process` a clone of the `Arc` for each connection."
  - "In `process`, lock the map in each match arm: `let mut db = db.lock().unwrap();`. The guard is dropped at the end of the arm, before the `write_frame(...).await`."
folder: /home/learner/lab/shared-kv
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/shared-kv/Cargo.toml ]; then
    pkg /home/learner/lab/shared-kv 'bytes = "1.12.1"'
    cat > /home/learner/lab/shared-kv/src/main.rs <<'RS'
  use mini_redis::{Connection, Frame};
  use tokio::net::{TcpListener, TcpStream};

  #[tokio::main]
  async fn main() {
      let listener = TcpListener::bind("127.0.0.1:8081").await.unwrap();

      loop {
          let (socket, _) = listener.accept().await.unwrap();
          tokio::spawn(async move {
              process(socket).await;
          });
      }
  }

  async fn process(socket: TcpStream) {
      use mini_redis::Command::{self, Get, Set};
      use std::collections::HashMap;

      // values stored by this connection
      let mut db = HashMap::new();
      let mut connection = Connection::new(socket);

      while let Some(frame) = connection.read_frame().await.unwrap() {
          let response = match Command::from_frame(frame).unwrap() {
              Set(cmd) => {
                  db.insert(cmd.key().to_string(), cmd.value().to_vec());
                  Frame::Simple("OK".to_string())
              }
              Get(cmd) => {
                  if let Some(value) = db.get(cmd.key()) {
                      Frame::Bulk(value.clone().into())
                  } else {
                      Frame::Null
                  }
              }
              cmd => panic!("unimplemented {:?}", cmd),
          };
          connection.write_frame(&response).await.unwrap();
      }
  }
  RS
  fi
checks:
  - name: a value set on one connection is there on the next
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/shared-kv || exit 1
      cargo build -q 2>/var/cache/sy-grade/shared-kv.err || { grep -m 1 -E '^error' /var/cache/sy-grade/shared-kv.err; exit 0; }
      start_bin ./target/debug/shared-kv 8081 || exit 0
      timeout 5 mini-redis-cli --port 8081 set color blue >/dev/null 2>&1
      timeout 5 mini-redis-cli --port 8081 get color 2>&1
      stop_bin
    expect: '"blue"'
    timeout: 300
  - name: ten clients at once each keep their value, and a missing key is (nil)
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/shared-kv || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      start_bin ./target/debug/shared-kv 8081 || exit 0
      clients=
      for i in 1 2 3 4 5 6 7 8 9 10; do
        timeout 10 mini-redis-cli --port 8081 set "key$i" "value$i" >/dev/null 2>&1 &
        clients="$clients $!"
      done
      wait $clients
      for i in 1 2 3 4 5 6 7 8 9 10; do timeout 5 mini-redis-cli --port 8081 get "key$i" 2>&1; done
      timeout 5 mini-redis-cli --port 8081 get nobody-set-this 2>&1
      stop_bin
    expect: |
      "value1"
      "value2"
      "value3"
      "value4"
      "value5"
      "value6"
      "value7"
      "value8"
      "value9"
      "value10"
      (nil)
    timeout: 300
solution: |
  cd /home/learner/lab/shared-kv
  cat > src/main.rs <<'RS'
  use bytes::Bytes;
  use mini_redis::{Connection, Frame};
  use std::collections::HashMap;
  use std::sync::{Arc, Mutex};
  use tokio::net::{TcpListener, TcpStream};

  // one store, shared by every connection's task
  type Db = Arc<Mutex<HashMap<String, Bytes>>>;

  #[tokio::main]
  async fn main() {
      let listener = TcpListener::bind("127.0.0.1:8081").await.unwrap();
      let db: Db = Arc::new(Mutex::new(HashMap::new()));

      loop {
          let (socket, _) = listener.accept().await.unwrap();
          // a handle to the same map for this connection's task
          let db = db.clone();
          tokio::spawn(async move {
              process(socket, db).await;
          });
      }
  }

  async fn process(socket: TcpStream, db: Db) {
      use mini_redis::Command::{self, Get, Set};

      let mut connection = Connection::new(socket);

      while let Some(frame) = connection.read_frame().await.unwrap() {
          let response = match Command::from_frame(frame).unwrap() {
              Set(cmd) => {
                  let mut db = db.lock().unwrap();
                  db.insert(cmd.key().to_string(), cmd.value().clone());
                  Frame::Simple("OK".to_string())
              }
              Get(cmd) => {
                  let db = db.lock().unwrap();
                  if let Some(value) = db.get(cmd.key()) {
                      Frame::Bulk(value.clone())
                  } else {
                      Frame::Null
                  }
              }
              cmd => panic!("unimplemented {:?}", cmd),
          };
          connection.write_frame(&response).await.unwrap();
      }
  }
  RS
  cargo build
```

```task
id: hit-counter
title: Count, then log
goal: |
  In `~/lab/hits`, `hit` in `src/lib.rs` counts a hit in a shared counter, logs it, which takes 10ms, and returns the count right after this hit: the first hit returns 1, the second 2. `main` spawns 100 of them. It doesn't compile: the counter's `MutexGuard` is held across the log's `.await`.

  Make it compile, without holding the lock while a hit is logged. Keep the 10ms log in `hit`, and `Hits` a shared counter `main` can make with `Hits::default()`. `cargo run` prints `hits: 100`.

  A test also checks that 100 hits return each count from 1 to 100 once, and take about 10ms, not 1000: the logs run at the same time.
hints:
  - "Lock, count, and read the count in a block of its own: `let count = { let mut lock = hits.lock().unwrap(); *lock += 1; *lock };`. The guard is dropped at the block's `}`."
  - "Return the `count` read in the block. Reading the counter again after the log gives the count after other hits too."
  - "Tokio's `Mutex` compiles too, but holding it across the log makes each hit wait for the one before."
folder: /home/learner/lab/hits
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/hits/Cargo.toml ]; then
    pkg /home/learner/lab/hits
    cat > /home/learner/lab/hits/src/lib.rs <<'RS'
  use std::sync::{Arc, Mutex};
  use std::time::Duration;

  /// The number of hits so far, shared by every task.
  pub type Hits = Arc<Mutex<u64>>;

  /// Counts one hit, then logs it, which takes 10ms. Returns the count right after this hit:
  /// the first hit returns 1, the second 2, and so on.
  pub async fn hit(hits: Hits) -> u64 {
      let mut count = hits.lock().unwrap();
      *count += 1;
      // logging the hit
      tokio::time::sleep(Duration::from_millis(10)).await;
      *count
  }
  RS
    cat > /home/learner/lab/hits/src/main.rs <<'RS'
  use hits::{Hits, hit};

  #[tokio::main]
  async fn main() {
      let hits = Hits::default();
      let mut handles = Vec::new();
      for _ in 0..100 {
          handles.push(tokio::spawn(hit(hits.clone())));
      }
      for handle in handles {
          handle.await.unwrap();
      }
      println!("hits: {}", hits.lock().unwrap());
  }
  RS
  fi
checks:
  - name: it builds, and cargo run counts 100 hits
    run: |
      cd /home/learner/lab/hits || exit 1
      cargo build -q 2>/var/cache/sy-grade/hits.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hits.err; exit 0; }
      timeout 20 ./target/debug/hits 2>&1 | tail -n 1
    expect: "hits: 100"
    timeout: 300
  - name: each hit gets its own count, and the logs run at the same time
    run: |
      # a test of the learner's library, on paused time: the sleeps take no real time
      d=/var/cache/sy-grade/hits
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/hits/src /home/learner/lab/hits/Cargo.toml $d/ && cd $d || exit 1
      printf '\n[dev-dependencies]\ntokio = { version = "1.53.3", features = ["full", "test-util"] }\n' >> Cargo.toml
      mkdir -p tests && cat > tests/hits.rs <<'RS'
      use hits::{Hits, hit};
      use std::time::Duration;
      use tokio::time::Instant;

      #[tokio::test(start_paused = true)]
      async fn each_count_once_with_the_logs_at_once() {
          let hits = Hits::default();
          let started = Instant::now();
          let handles: Vec<_> = (0..100).map(|_| tokio::spawn(hit(hits.clone()))).collect();
          let mut counts = Vec::new();
          for handle in handles {
              counts.push(handle.await.unwrap());
          }
          let took = started.elapsed();
          counts.sort();
          assert_eq!(counts, (1..=100).collect::<Vec<u64>>(), "each hit returns the count right after it");
          assert!(took < Duration::from_millis(100), "100 hits took {took:?}: the logs ran one at a time");
      }
      RS
      if timeout 100 cargo test -q --test hits >/dev/null 2>&1; then echo "each count once, logs at once"; else echo "the test fails"; fi
    expect: "each count once, logs at once"
    timeout: 300
solution: |
  cd /home/learner/lab/hits
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("""    let mut count = hits.lock().unwrap();
      *count += 1;
      // logging the hit
      tokio::time::sleep(Duration::from_millis(10)).await;
      *count""", """    // the guard is dropped at the block's end, before the .await
      let count = {
          let mut lock = hits.lock().unwrap();
          *lock += 1;
          *lock
      };
      // logging the hit
      tokio::time::sleep(Duration::from_millis(10)).await;
      count""")
  open(p, "w").write(t)
  PY
  cargo run
```

```task
id: journal
title: Whole entries
goal: |
  In `~/lab/journal`, `write_entry` in `src/lib.rs` writes an entry of two lines, `NAME: begin` and `NAME: end`, 50ms apart, keeping the journal locked from one to the other so that no other entry lands between them. `main` writes two entries at once, with `join!` on a current-thread runtime. It compiles, and hangs: run it with `timeout 10 cargo run`.

  Make it finish, with each entry's two lines still together. Keep the 50ms pause an `.await`, and `Journal` something `Journal::default()` makes, read by `entries`. `cargo run` prints:

  ```
  a: begin
  a: end
  b: begin
  b: end
  ```

  A test also writes three entries at once, and checks the thread stays free for other tasks while they wait.
hints:
  - "Here the lock must be held across the `.await`, which is what `tokio::sync::Mutex` is for. Its `lock()` is `async`: `journal.lock().await`."
  - "Unlocking between the two lines lets the other entry's `begin` in between. Blocking the thread with `std::thread::sleep` stops the other tasks too."
folder: /home/learner/lab/journal
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/journal/Cargo.toml ]; then
    pkg /home/learner/lab/journal
    cat > /home/learner/lab/journal/src/lib.rs <<'RS'
  use std::sync::Mutex;
  use std::time::Duration;

  /// The journal: its lines, in the order they were written.
  pub type Journal = Mutex<Vec<String>>;

  /// Writes the entry NAME: two lines, "NAME: begin" and "NAME: end", 50ms apart. The journal
  /// stays locked from one line to the other, so no other entry lands between them.
  pub async fn write_entry(journal: &Journal, name: &str) {
      let mut lines = journal.lock().unwrap();
      lines.push(format!("{name}: begin"));
      tokio::time::sleep(Duration::from_millis(50)).await;
      lines.push(format!("{name}: end"));
  }

  /// The journal's lines.
  pub async fn entries(journal: &Journal) -> Vec<String> {
      journal.lock().unwrap().clone()
  }
  RS
    cat > /home/learner/lab/journal/src/main.rs <<'RS'
  use journal::{Journal, entries, write_entry};

  #[tokio::main(flavor = "current_thread")]
  async fn main() {
      let journal = Journal::default();
      tokio::join!(write_entry(&journal, "a"), write_entry(&journal, "b"));
      for line in entries(&journal).await {
          println!("{line}");
      }
  }
  RS
  fi
checks:
  - name: cargo run finishes, each entry whole
    run: |
      cd /home/learner/lab/journal || exit 1
      cargo build -q 2>/var/cache/sy-grade/journal.err || { grep -m 1 -E '^error' /var/cache/sy-grade/journal.err; exit 0; }
      timeout 10 ./target/debug/journal 2>&1 || echo "it didn't finish within 10s"
    expect: |
      a: begin
      a: end
      b: begin
      b: end
    timeout: 300
  - name: three entries at once stay whole, and the thread stays free
    run: |
      d=/var/cache/sy-grade/journal
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/journal/src /home/learner/lab/journal/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/journal.rs <<'RS'
      use journal::{Journal, entries, write_entry};
      use std::cell::Cell;
      use std::sync::mpsc;
      use std::time::Duration;

      #[test]
      fn entries_stay_whole_and_the_thread_free() {
          let (tx, rx) = mpsc::channel();
          // the runtime runs on a thread of its own, so a hang fails the test instead of stopping it
          std::thread::spawn(move || {
              let runtime = tokio::runtime::Builder::new_current_thread().enable_time().build().unwrap();
              let out = runtime.block_on(async {
                  let journal = Journal::default();
                  let done = Cell::new(false);
                  let ticks = Cell::new(0u32);
                  let writers = async {
                      tokio::join!(
                          write_entry(&journal, "a"),
                          write_entry(&journal, "b"),
                          write_entry(&journal, "c"),
                      );
                      done.set(true);
                  };
                  // other work on the same thread, which runs while the entries wait
                  let ticker = async {
                      while !done.get() {
                          tokio::time::sleep(Duration::from_millis(5)).await;
                          ticks.set(ticks.get() + 1);
                      }
                  };
                  tokio::join!(writers, ticker);
                  (entries(&journal).await, ticks.get())
              });
              let _ = tx.send(out);
          });
          let (lines, ticks) = rx.recv_timeout(Duration::from_secs(20)).expect("the entries didn't finish in 20s");
          assert_eq!(lines.len(), 6, "{lines:?}");
          for pair in lines.chunks(2) {
              let name = pair[0].trim_end_matches(": begin");
              assert_eq!(pair[1], format!("{name}: end"), "an entry was split: {lines:?}");
          }
          let mut begins: Vec<_> = lines.iter().step_by(2).cloned().collect();
          begins.sort();
          assert_eq!(begins, ["a: begin", "b: begin", "c: begin"]);
          assert!(ticks >= 3, "the other work ran {ticks} times: the thread was blocked");
      }
      RS
      if timeout 100 cargo test -q --test journal >/dev/null 2>&1; then echo "whole entries, a free thread"; else echo "the test fails"; fi
    expect: "whole entries, a free thread"
    timeout: 300
solution: |
  cd /home/learner/lab/journal
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  # Tokio's Mutex: its guard can be held across the .await
  t = t.replace("use std::sync::Mutex;", "use tokio::sync::Mutex;")
  t = t.replace("journal.lock().unwrap()", "journal.lock().await")
  open(p, "w").write(t)
  PY
  cargo run
```
