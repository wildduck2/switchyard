---
id: async-traits-and-send
title: "Async traits and Send"
summary: "A trait method can return `impl Trait`, and so it can be an `async fn`, which is a method returning `impl Future`. This lesson writes both, then meets `Send`: `tokio::spawn` needs a future it can move to another thread, and a future isn't `Send` if it holds an `Rc` or a `MutexGuard` across an `.await`, or awaits a trait method whose future isn't known to be `Send`. The fixes: scopes that end before the `.await`, and `+ Send` on the trait's futures. Last, why such a trait can't be `dyn`, and boxed futures that can."
minutes: 55
objectives:
  - "Write trait methods that return `impl Trait`, and `async fn` in traits"
  - "Read a \"future cannot be sent between threads safely\" error, and find the value or future that makes it"
  - "Keep `!Send` values out of a future by ending their scope before the `.await`"
  - "Require `Send` futures from a trait with `-> impl Future<Output = T> + Send`, and implement it with `async fn`"
  - "Explain why traits with `async fn` aren't dyn compatible, and box the futures to make one that is"
sources:
  - title: "Rust Blog, Announcing async fn and return-position impl Trait in traits"
    url: https://blog.rust-lang.org/2023/12/21/async-fn-rpit-in-traits/
  - title: "Asynchronous Programming in Rust, Send Approximation"
    url: https://rust-lang.github.io/async-book/07_workarounds/03_send_approximation.html
  - title: "tokio, Function tokio::task::spawn"
    url: https://docs.rs/tokio/latest/tokio/task/fn.spawn.html
  - title: "std, Trait std::marker::Send"
    url: https://doc.rust-lang.org/std/marker/trait.Send.html
  - title: "The Rust Reference, Traits: Dyn compatibility"
    url: https://doc.rust-lang.org/reference/items/traits.html#dyn-compatibility
resources:
  - title: "trait-variant"
    url: https://docs.rs/trait-variant/latest/trait_variant/
    kind: reference
    note: "The rust-lang crate that writes the `Send` version of an async trait for you."
  - title: "async-trait"
    url: https://docs.rs/async-trait/latest/async_trait/
    kind: reference
    note: "The crate that rewrites `async fn` in traits into boxed futures, the way the last example does by hand."
  - title: "Asynchronous Programming in Rust, async in Traits"
    url: https://rust-lang.github.io/async-book/07_workarounds/05_async_in_traits.html
    kind: article
    note: "Why boxed futures cost a heap allocation per call."
---

## impl Trait in a trait

A function can return `impl Trait`: some type that implements the trait, chosen by the function. Since Rust 1.75 a trait method can too: "Starting in Rust 1.75, you can use return-position impl Trait in trait (RPITIT) definitions and in trait impls." Each impl returns its own type:

```console runnable
$ cargo new stores
    Creating binary (application) `stores` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cargo add -q tokio -F rt-multi-thread,time
$ sed -n '/dependencies/,$p' Cargo.toml
[dependencies]
tokio = { version = "1.53.3", features = ["rt-multi-thread", "time"] }
```

The package has tokio with the multi-thread runtime, which `tokio::spawn` uses to run tasks on several threads, and timers.

```console runnable
$ cat src/main.rs
// something that holds numbers, and lists them
trait Numbers {
    fn numbers(&self) -> impl Iterator<Item = u32>;
}

// numbers kept in a Vec
struct Stored(Vec<u32>);

// the even numbers up to a limit
struct Evens(u32);

impl Numbers for Stored {
    fn numbers(&self) -> impl Iterator<Item = u32> {
        self.0.iter().copied()
    }
}

impl Numbers for Evens {
    fn numbers(&self) -> impl Iterator<Item = u32> {
        (0..=self.0).step_by(2)
    }
}

fn total(source: &impl Numbers) -> u32 {
    source.numbers().sum()
}

fn main() {
    println!("stored: {}", total(&Stored(vec![3, 4, 5])));
    println!("evens up to 10: {}", total(&Evens(10)));
}
$ cargo run -q
stored: 12
evens up to 10: 30
```

- `Numbers::numbers` returns `impl Iterator<Item = u32>`. `Stored` returns a `Copied<slice::Iter<u32>>`, `Evens` a `StepBy<RangeInclusive<u32>>`; callers see only an iterator of `u32`.
- `total` is generic over any `Numbers`, and each call is compiled for one type, so it knows the real iterator type. Nothing is boxed.
- The iterator `Stored` returns borrows `self`. A trait method's `impl Trait` may borrow from any of the method's arguments.

## async fn in a trait

An `async fn` is a function that returns `impl Future`, so a trait can have one: "Since async fn desugars to -> impl Future, the same limitations apply." A `Store` looks values up by key; `Memory` has them in a `HashMap`, and `Remote` takes 100ms to answer:

```console runnable
$ cat src/main.rs
use std::collections::HashMap;
use std::time::Duration;
use tokio::runtime::Runtime;
use tokio::time::sleep;

// a place to look values up by key
trait Store {
    async fn get(&self, key: &str) -> Option<String>;
}

// values in memory
struct Memory(HashMap<String, String>);

// values from far away: each lookup takes 100ms, and gives the key in capitals
struct Remote;

impl Store for Memory {
    async fn get(&self, key: &str) -> Option<String> {
        self.0.get(key).cloned()
    }
}

impl Store for Remote {
    async fn get(&self, key: &str) -> Option<String> {
        sleep(Duration::from_millis(100)).await;
        Some(key.to_uppercase())
    }
}

// the value of each key, or "-"
async fn lookup_all(store: &impl Store, keys: &[&str]) -> Vec<String> {
    let mut values = Vec::new();
    for key in keys {
        values.push(store.get(key).await.unwrap_or_else(|| String::from("-")));
    }
    values
}

fn main() {
    let memory = Memory(HashMap::from([(String::from("a"), String::from("apple"))]));
    let runtime = Runtime::new().unwrap();
    runtime.block_on(async {
        println!("memory: {:?}", lookup_all(&memory, &["a", "b"]).await);
        println!("remote: {:?}", lookup_all(&Remote, &["a", "b"]).await);
    });
}
$ cargo run -q
memory: ["apple", "-"]
remote: ["A", "B"]
```

- `async fn get(&self, key: &str) -> Option<String>` in the trait means `fn get(&self, key: &str) -> impl Future<Output = Option<String>>`, and each impl's `async fn` is that future.
- `lookup_all` is an `async fn` generic over `impl Store`, and awaits `store.get(key)` like any other future.
- `Memory`'s future is ready on its first poll; `Remote`'s waits 100ms. Each impl's future is a different type, which is why the trait can only say `impl Future`.

## Send, and tokio::spawn

`tokio::spawn` runs a task on whichever of the runtime's threads is free, and can move it between threads at each `.await`. So it needs a future that can go to another thread:

```rust
pub fn spawn<F>(future: F) -> JoinHandle<F::Output>
where
    F: Future + Send + 'static,
    F::Output: Send + 'static,
```

`Send` is the marker for "Types that can be transferred across thread boundaries." A future is `Send` if everything it holds at its `.await`s is, and an `Rc` isn't: "An example of a non-Send type is the reference-counting pointer rc::Rc." A task that holds one across an `.await`:

```console runnable
$ cat src/main.rs
use std::rc::Rc;
use std::time::Duration;
use tokio::runtime::Runtime;
use tokio::time::sleep;

fn main() {
    let runtime = Runtime::new().unwrap();
    runtime.block_on(async {
        let handle = tokio::spawn(async {
            let name = Rc::new(String::from("a task"));
            sleep(Duration::from_millis(100)).await;
            println!("hello from {name}");
        });
        handle.await.unwrap();
    });
}
$ cargo build -q
error: future cannot be sent between threads safely
   --> src/main.rs:9:22
    |
  9 |           let handle = tokio::spawn(async {
    |  ______________________^
 10 | |             let name = Rc::new(String::from("a task"));
 11 | |             sleep(Duration::from_millis(100)).await;
 12 | |             println!("hello from {name}");
 13 | |         });
    | |__________^ future created by async block is not `Send`
    |
    = help: within `{async block@src/main.rs:9:35: 9:40}`, the trait `Send` is not implemented for `Rc<String>`
note: future is not `Send` as this value is used across an await
   --> src/main.rs:11:47
    |
 10 |             let name = Rc::new(String::from("a task"));
    |                 ---- has type `Rc<String>` which is not `Send`
 11 |             sleep(Duration::from_millis(100)).await;
    |                                               ^^^^^ await occurs here, with `name` maybe used later
note: required by a bound in `tokio::spawn`
   --> /home/learner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/tokio-1.53.3/src/task/spawn.rs:176:21
    |
174 |     pub fn spawn<F>(future: F) -> JoinHandle<F::Output>
    |            ----- required by a bound in this function
175 |     where
176 |         F: Future + Send + 'static,
    |                     ^^^^ required by this bound in `spawn`
```

- ``future cannot be sent between threads safely``, at the `tokio::spawn` call: the async block's future isn't `Send`.
- The `help` names the type that isn't `Send`: `Rc<String>`, inside `{async block@src/main.rs:9:35: 9:40}`, the future's type.
- The first `note` says where: `name` has type `Rc<String>`, and the `.await` on line 11 happens while `name` is alive, ``with `name` maybe used later``. The future stores `name` while it waits there, so the future holds an `Rc`.
- The last `note` points into tokio's source at the bound that asks for `Send`: `F: Future + Send + 'static`.

The Async Book puts the rule this way: "Whether or not an async fn Future is Send is determined by whether a non-Send type is held across an .await point." Dropping `name` before the `.await` looks like it should do it:

```console runnable
$ sed -n '/tokio::spawn/,/});/p' src/main.rs
        let handle = tokio::spawn(async {
            let name = Rc::new(String::from("a task"));
            println!("hello from {name}");
            drop(name);
            sleep(Duration::from_millis(100)).await;
            println!("done");
        });
$ cargo build -q
error: future cannot be sent between threads safely
   --> src/main.rs:9:22
    |
  9 |           let handle = tokio::spawn(async {
    |  ______________________^
 10 | |             let name = Rc::new(String::from("a task"));
 11 | |             println!("hello from {name}");
 12 | |             drop(name);
 13 | |             sleep(Duration::from_millis(100)).await;
 14 | |             println!("done");
 15 | |         });
    | |__________^ future created by async block is not `Send`
    |
    = help: within `{async block@src/main.rs:9:35: 9:40}`, the trait `Send` is not implemented for `Rc<String>`
note: future is not `Send` as this value is used across an await
   --> src/main.rs:13:47
    |
 10 |             let name = Rc::new(String::from("a task"));
    |                 ---- has type `Rc<String>` which is not `Send`
...
 13 |             sleep(Duration::from_millis(100)).await;
    |                                               ^^^^^ await occurs here, with `name` maybe used later
note: required by a bound in `tokio::spawn`
   --> /home/learner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/tokio-1.53.3/src/task/spawn.rs:176:21
    |
174 |     pub fn spawn<F>(future: F) -> JoinHandle<F::Output>
    |            ----- required by a bound in this function
175 |     where
176 |         F: Future + Send + 'static,
    |                     ^^^^ required by this bound in `spawn`
```

- The same error: ``await occurs here, with `name` maybe used later``, though `drop(name)` ended it on line 12.
- The compiler decides what a future holds at each `.await` from the scopes of its variables, and `name`'s scope runs to the end of the block. "The compiler does its best to approximate when values may be held across an .await point, but this analysis is too conservative in a number of places today."

A block ends the scope before the `.await`, as tokio's docs suggest: "it is possible to use !Send values from the task as long as they only exist between calls to .await."

```console runnable
$ sed -n '/tokio::spawn/,/});/p' src/main.rs
        let handle = tokio::spawn(async {
            {
                let name = Rc::new(String::from("a task"));
                println!("hello from {name}");
            }
            sleep(Duration::from_millis(100)).await;
            println!("done");
        });
$ cargo run -q
hello from a task
done
```

- It compiled and ran: the `Rc` exists only inside the block, which ends before the `.await`, so the future never holds it.
- A temporary is gone even sooner, at the end of its statement. That's the other way out, and the one used below.
- Or use the `Send` type: `Arc` for `Rc`.

## A trait's futures and Send

`spawn_get` looks a key up in a task of its own, for any `Store` that can be shared between threads:

```console runnable
$ cat src/main.rs
use std::collections::HashMap;
use std::sync::Arc;
use std::time::Duration;
use tokio::runtime::Runtime;
use tokio::task::JoinHandle;
use tokio::time::sleep;

// a place to look values up by key
trait Store {
    async fn get(&self, key: &str) -> Option<String>;
}

// values in memory
struct Memory(HashMap<String, String>);

// values from far away: each lookup takes 100ms, and gives the key in capitals
struct Remote;

impl Store for Memory {
    async fn get(&self, key: &str) -> Option<String> {
        self.0.get(key).cloned()
    }
}

impl Store for Remote {
    async fn get(&self, key: &str) -> Option<String> {
        sleep(Duration::from_millis(100)).await;
        Some(key.to_uppercase())
    }
}

// looks a key up in a task of its own, which may run on another thread
fn spawn_get<S>(store: Arc<S>, key: &'static str) -> JoinHandle<Option<String>>
where
    S: Store + Send + Sync + 'static,
{
    tokio::spawn(async move { store.get(key).await })
}

fn main() {
    let memory = Arc::new(Memory(HashMap::from([(String::from("a"), String::from("apple"))])));
    let runtime = Runtime::new().unwrap();
    runtime.block_on(async {
        let from_memory = spawn_get(memory, "a");
        let from_remote = spawn_get(Arc::new(Remote), "b");
        println!("memory: {:?}", from_memory.await.unwrap());
        println!("remote: {:?}", from_remote.await.unwrap());
    });
}
$ cargo build -q 2>&1 | sed -n '/^error/,/^$/p' | sed -n '1,/^$/p'
error: future cannot be sent between threads safely
   --> src/main.rs:37:5
    |
 37 |     tokio::spawn(async move { store.get(key).await })
    |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ future created by async block is not `Send`
    |
    = help: within `{async block@src/main.rs:37:18: 37:28}`, the trait `Send` is not implemented for `impl Future<Output = Option<String>>`
note: future is not `Send` as it awaits another future which is not `Send`
   --> src/main.rs:37:31
    |
 37 |     tokio::spawn(async move { store.get(key).await })
    |                               ^^^^^^^^^^^^^^ await occurs here on type `impl Future<Output = Option<String>>`, which is not `Send`
note: required by a bound in `tokio::spawn`
   --> /home/learner/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/tokio-1.53.3/src/task/spawn.rs:176:21
    |
174 |     pub fn spawn<F>(future: F) -> JoinHandle<F::Output>
    |            ----- required by a bound in this function
175 |     where
176 |         F: Future + Send + 'static,
    |                     ^^^^ required by this bound in `spawn`
help: `Send` can be made part of the associated future's guarantees for all implementations of `Store::get`
    |
 10 -     async fn get(&self, key: &str) -> Option<String>;
 10 +     fn get(&self, key: &str) -> impl std::future::Future<Output = Option<String>> + Send;
    |
```

- The same error, but nothing in the async block holds an `Rc`. The `note` says ``future is not `Send` as it awaits another future which is not `Send` ``: the future of `store.get(key)`, of type `impl Future<Output = Option<String>>`.
- `S: Send + Sync` makes `store` `Send`, but says nothing about the future `get` returns. The trait says only `impl Future`, and some impl's future could hold an `Rc`, so a generic caller can't assume `Send`.
- The `help` has the fix: put `Send` in the trait, as part of what every impl promises.

The blog post that announced async fn in traits puts the choice to the trait's author: "Do you want your trait to work with multithreaded, work-stealing executors?" Here the answer is yes:

```console runnable
$ sed -n '/^trait Store/,/^}/p' src/main.rs
trait Store {
    fn get(&self, key: &str) -> impl Future<Output = Option<String>> + Send;
}
$ cargo run -q
memory: Some("apple")
remote: Some("B")
```

- The trait now says `fn get(&self, key: &str) -> impl Future<Output = Option<String>> + Send;`, and the impls didn't change: still `async fn`. "Yes, you can freely move between the async fn and -> impl Future spelling in your traits and impls. This is true even when one form has a Send bound."
- `spawn_get` compiles, and both lookups ran in tasks.

## An impl whose future isn't Send

With `Send` in the trait, every impl must keep it. `Cached` keeps what it has looked up in a `std::sync::Mutex<HashMap>`, and holds the lock while it asks `Remote`:

```console runnable
$ sed -n '/^struct Cached/,/^}/p;/^impl Store for Cached/,/^}/p' src/main.rs
struct Cached(Mutex<HashMap<String, String>>);

impl Store for Cached {
impl Store for Cached {
    async fn get(&self, key: &str) -> Option<String> {
    async fn get(&self, key: &str) -> Option<String> {
        let mut cache = self.0.lock().unwrap();
        let mut cache = self.0.lock().unwrap();
        if let Some(value) = cache.get(key) {
        if let Some(value) = cache.get(key) {
            return Some(value.clone());
            return Some(value.clone());
        }
        }
        let value = Remote.get(key).await?;
        let value = Remote.get(key).await?;
        cache.insert(key.to_string(), value.clone());
        cache.insert(key.to_string(), value.clone());
        Some(value)
        Some(value)
    }
    }
}
}
$ cargo build -q
error: future cannot be sent between threads safely
  --> src/main.rs:36:39
   |
36 |     async fn get(&self, key: &str) -> Option<String> {
   |                                       ^^^^^^^^^^^^^^ future returned by `get` is not `Send`
   |
   = help: within `impl Future<Output = Option<String>>`, the trait `Send` is not implemented for `std::sync::MutexGuard<'_, HashMap<String, String>>`
note: future is not `Send` as this value is used across an await
  --> src/main.rs:41:37
   |
37 |         let mut cache = self.0.lock().unwrap();
   |             --------- has type `std::sync::MutexGuard<'_, HashMap<String, String>>` which is not `Send`
...
41 |         let value = Remote.get(key).await?;
   |                                     ^^^^^ await occurs here, with `mut cache` maybe used later
note: required by a bound in `Store::get::{anon_assoc#0}`
  --> src/main.rs:10:72
   |
10 |     fn get(&self, key: &str) -> impl Future<Output = Option<String>> + Send;
   |                                                                        ^^^^ required by this bound in `Store::get::{anon_assoc#0}`
```

- The error is in the impl now: ``future returned by `get` is not `Send` ``. The trait's `+ Send` (line 10) is the bound it doesn't meet.
- What it holds: `cache`, a `std::sync::MutexGuard`, across the `.await` on line 41. A `MutexGuard` isn't `Send`: the lock must be released by the thread that took it.
- Without `Send` in the trait, this impl would compile, and the error would appear in whoever spawned its future, far from the cause.

Holding a std lock across an `.await` is wrong anyway: the lock stays taken for as long as the task waits. Take it for a statement at a time, as temporaries:

```console runnable
$ sed -n '/^impl Store for Cached/,/^}/p' src/main.rs
impl Store for Cached {
    async fn get(&self, key: &str) -> Option<String> {
        // the guard is a temporary, dropped at the end of the statement
        let cached = self.0.lock().unwrap().get(key).cloned();
        if cached.is_some() {
            return cached;
        }
        let value = Remote.get(key).await?;
        self.0.lock().unwrap().insert(key.to_string(), value.clone());
        Some(value)
    }
}
$ cargo run -q
memory: Some("apple")
remote: Some("B")
cached: Some("C")
cached again: Some("C")
```

- `self.0.lock().unwrap()` is a temporary in each statement, dropped at its end, so no guard exists at the `.await`.
- Two lookups of `c`: the first asked `Remote`, the second found it in the map. Two tasks could both miss and both ask `Remote`; for a cache, that's usually fine.
- `tokio::sync::Mutex` has a guard that is `Send` and can be held across an `.await`. That makes this compile, but every other `get` then waits for the slow call, the cached ones too.

## The lint on public traits

In a library, `async fn` in a `pub` trait gets a warning:

```console runnable
$ cat src/lib.rs
/// A place to look values up by key.
pub trait Store {
    async fn get(&self, key: &str) -> Option<String>;
}
$ cargo build 2>&1 | sed -n '/^warning/,/^$/p' | sed -n '1,/^$/p'
warning: use of `async fn` in public traits is discouraged as auto trait bounds cannot be specified
 --> src/lib.rs:3:5
  |
3 |     async fn get(&self, key: &str) -> Option<String>;
  |     ^^^^^
  |
  = note: you can suppress this lint if you plan to use the trait only in your own code, or do not care about auto traits like `Send` on the `Future`
  = note: `#[warn(async_fn_in_trait)]` on by default
help: you can alternatively desugar to a normal `fn` that returns `impl Future` and add any desired bounds such as `Send`, but these cannot be relaxed without a breaking API change
  |
3 -     async fn get(&self, key: &str) -> Option<String>;
3 +     fn get(&self, key: &str) -> impl std::future::Future<Output = Option<String>> + Send;
  |
```

- ``use of `async fn` in public traits is discouraged as auto trait bounds cannot be specified``. Auto traits, such as `Send` and `Sync`, are the ones the compiler implements for types on its own.
- Users of the trait can't add `Send` to its futures later; only the trait can. So a public trait has to choose, and the `help` gives the `+ Send` spelling. "Note that you won't see a warning if your trait is not public, because if you run into this problem you can always add the Send bounds yourself later."
- To offer both versions, the blog post recommends the `trait-variant` crate: `#[trait_variant::make(Store: Send)]` on a `LocalStore` trait writes the `Send` copy.

## dyn and async traits

`Box<dyn Store>` needs one vtable entry for `get`, with one return type. With `impl Future`, each impl returns its own type, so there's none:

```console runnable
$ sed -n '/let stores/,/stores.len/p' src/main.rs
        let stores: Vec<Box<dyn Store>> = vec![Box::new(Remote)];
        println!("{} store", stores.len());
$ cargo build -q
error[E0038]: the trait `Store` is not dyn compatible
  --> src/main.rs:67:33
   |
67 |         let stores: Vec<Box<dyn Store>> = vec![Box::new(Remote)];
   |                                 ^^^^^ `Store` is not dyn compatible
   |
note: for a trait to be dyn compatible it needs to allow building a vtable
      for more information, visit <https://doc.rust-lang.org/reference/items/traits.html#dyn-compatibility>
  --> src/main.rs:10:33
   |
 9 | trait Store {
   |       ----- this trait is not dyn compatible...
10 |     fn get(&self, key: &str) -> impl Future<Output = Option<String>> + Send;
   |                                 ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ ...because method `get` references an `impl Trait` type in its return type
   = help: consider moving `get` to another trait
   = help: the following types implement `Store`:
             Memory
             Remote
             Cached
           consider defining an enum where each variant holds one of these types,
           implementing `Store` for this new enum and using it instead
```

- ``the trait `Store` is not dyn compatible``, ``because method `get` references an `impl Trait` type in its return type``. The Reference's list of what a dyn compatible trait's methods must not be has: "Not be an async fn (which has a hidden Future type)." and "Not have a return position impl Trait type".
- The second `help` lists the impls and suggests an enum of them, which works when they're all known.

For `dyn`, the methods have to return one type for every impl: a boxed future, `Pin<Box<dyn Future<Output = T> + Send + 'a>>`. Each impl puts its async block in a `Box::pin`:

```console runnable
$ cat src/main.rs
use std::collections::HashMap;
use std::pin::Pin;
use std::time::Duration;
use tokio::runtime::Runtime;
use tokio::time::sleep;

// a future on the heap, borrowing for 'a
type BoxFuture<'a, T> = Pin<Box<dyn Future<Output = T> + Send + 'a>>;

// a place to look values up by key, usable as dyn Store
trait Store {
    fn get<'a>(&'a self, key: &'a str) -> BoxFuture<'a, Option<String>>;
}

struct Memory(HashMap<String, String>);
struct Remote;

impl Store for Memory {
    fn get<'a>(&'a self, key: &'a str) -> BoxFuture<'a, Option<String>> {
        Box::pin(async move { self.0.get(key).cloned() })
    }
}

impl Store for Remote {
    fn get<'a>(&'a self, key: &'a str) -> BoxFuture<'a, Option<String>> {
        Box::pin(async move {
            sleep(Duration::from_millis(100)).await;
            Some(key.to_uppercase())
        })
    }
}

// the value from the first store that has the key
async fn first_hit(stores: &[Box<dyn Store + Send + Sync>], key: &str) -> Option<String> {
    for store in stores {
        if let Some(value) = store.get(key).await {
            return Some(value);
        }
    }
    None
}

fn main() {
    let memory = Memory(HashMap::from([(String::from("a"), String::from("apple"))]));
    let stores: Vec<Box<dyn Store + Send + Sync>> = vec![Box::new(memory), Box::new(Remote)];
    let runtime = Runtime::new().unwrap();
    runtime.block_on(async {
        println!("a: {:?}", first_hit(&stores, "a").await);
        println!("b: {:?}", first_hit(&stores, "b").await);
    });
}
$ cargo run -q
a: Some("apple")
b: Some("B")
```

- `BoxFuture<'a, T>` names the type. `+ Send` keeps it spawnable, and `'a` lets the future borrow `self` and `key`, which both live for `'a`.
- `Vec<Box<dyn Store + Send + Sync>>` holds a `Memory` and a `Remote`. `first_hit` asks each in turn: `a` came from `Memory`, `b` from `Remote`.
- Each call allocates its future on the heap. The `async-trait` crate writes exactly this from `async fn` methods. The Async Book: "Note that using these trait methods will result in a heap allocation per-function-call. This is not a significant cost for the vast majority of applications".

## Check yourself

```quiz
id: async-fn-desugar
question: "What does `async fn get(&self, key: &str) -> Option<String>;` in a trait mean?"
options:
  - text: "A method that returns `impl Future<Output = Option<String>>`, a future type of each impl's own"
    correct: true
  - text: "A method that returns `Pin<Box<dyn Future<Output = Option<String>>>>`"
    why: "Nothing is boxed. That's what the `async-trait` crate writes, or the last example by hand."
  - text: "A method that blocks until it has an `Option<String>`"
    why: "It returns a future at once; `.await` on it gives the `Option<String>`."
explain: "\"Since async fn desugars to -> impl Future, the same limitations apply.\""
```

```quiz
id: rc-across-await
question: "Why did the spawned block with `let name = Rc::new(...)` and a `sleep(...).await` after it fail to compile?"
options:
  - text: "The future holds `name`, an `Rc`, at the `.await`, so it isn't `Send`, and `tokio::spawn` needs `Send`"
    correct: true
  - text: "`Rc` can't be used inside an async block"
    why: "It can, as long as it's gone before the `.await`, as the block version showed."
  - text: "`sleep` needs its caller to be `Send`"
    why: "The bound is on `tokio::spawn`: `F: Future + Send + 'static`."
explain: "\"Whether or not an async fn Future is Send is determined by whether a non-Send type is held across an .await point.\""
```

```quiz
id: drop-not-enough
question: "`drop(name)` before the `.await` didn't fix the error, but a block around `name` did. Why?"
options:
  - text: "The compiler judges what's held at an `.await` from variables' scopes, and `name`'s scope ran past it"
    correct: true
  - text: "`drop` doesn't drop an `Rc`"
    why: "It does. The value was gone at run time; the compiler's analysis doesn't follow `drop` calls."
  - text: "Blocks make their contents `Send`"
    why: "Nothing became `Send`. The block ended `name`'s scope before the `.await`."
explain: "\"this analysis is too conservative in a number of places today.\""
```

```quiz
id: generic-not-send
question: "In `spawn_get<S: Store + Send + Sync + 'static>`, why wasn't the async block `Send`, though `store` was?"
options:
  - text: "It awaits `store.get(key)`, and the trait didn't promise that future is `Send`"
    correct: true
  - text: "`Arc<S>` isn't `Send`"
    why: "`Arc<S>` is `Send` when `S: Send + Sync`, which the bounds say."
  - text: "`key` is a `&'static str`"
    why: "`&'static str` is `Send`. The note named `impl Future<Output = Option<String>>`."
explain: "The fix was in the trait: `fn get(&self, key: &str) -> impl Future<Output = Option<String>> + Send;`."
```

```quiz
id: impl-with-send-bound
question: "The trait says `-> impl Future<Output = Option<String>> + Send`. How can an impl write the method?"
options:
  - text: "As `async fn get(&self, key: &str) -> Option<String>`, as long as its future is `Send`"
    correct: true
  - text: "Only as `fn get(...) -> impl Future<Output = Option<String>> + Send`, with an async block inside"
    why: "That works too, but `async fn` is allowed: the two spellings mix freely."
  - text: "Only with `#[async_trait]`"
    why: "No crate is needed: `Memory` and `Remote` kept their `async fn`s."
explain: "`Cached` showed the other side: an `async fn` whose future isn't `Send` is an error in the impl."
```

```quiz
id: guard-across-await
question: "`Cached::get` held a `std::sync::MutexGuard` across `.await`. Besides the `Send` error, what's wrong with that?"
options:
  - text: "The lock stays taken while the task waits, so every other `get` waits too"
    correct: true
  - text: "The guard is dropped at the `.await`"
    why: "The future holds it, and it's dropped only when `cache` goes out of scope."
  - text: "Nothing, once the `Mutex` is `tokio::sync::Mutex`"
    why: "That compiles, but the lock is still held across the slow call: the other `get`s wait."
explain: "Take the lock for a statement at a time, with temporaries, and none is held at the `.await`."
```

```quiz
id: dyn-compatible
question: "Why is a trait with `async fn get` not dyn compatible?"
options:
  - text: "`get` returns a different hidden future type in each impl, and a vtable needs one return type"
    correct: true
  - text: "Trait objects can't be awaited"
    why: "`store.get(key).await` worked on `Box<dyn Store + Send + Sync>`, once `get` returned a boxed future."
  - text: "Async methods can't take `&self`"
    why: "They can: every `get` here takes `&self`."
explain: "The Reference: \"Not be an async fn (which has a hidden Future type).\""
```

```command
id: add-tokio-multi-thread
question: "Add tokio to the package without Cargo's progress output, with the `rt-multi-thread` and `time` features."
accept: ["cargo add -q tokio -F rt-multi-thread,time", "cargo add --quiet tokio -F rt-multi-thread,time", "cargo add -q tokio --features rt-multi-thread,time", "cargo add --quiet tokio --features rt-multi-thread,time"]
pattern: '^cargo add (-q|--quiet) tokio (-F|--features) (rt-multi-thread,time|time,rt-multi-thread)$'
placeholder: cargo add …
```

## Practice

```task
id: send-cache
title: A cache tasks can share
goal: |
  In `~/lab/cache`, `Cache::get_or_load` in `src/lib.rs` returns the value kept for a key, or loads it with the `load` function it's given and keeps it. `src/main.rs` calls it from tasks spawned with `tokio::spawn`, and doesn't compile: `get_or_load`'s future isn't `Send`.

  Fix `get_or_load` so its future is `Send`, and so loads of different keys run at the same time. Keep the `std::sync::Mutex`. Each key is loaded once when its lookups don't overlap.

  `cargo run` looks up `a`, `b` and `c` in three tasks, twice, and prints:

  ```
  a: A
  b: B
  c: C
  loaded at the same time: true
  a: A
  b: B
  c: C
  loads: 3
  ```
hints:
  - "The compiler's error names the value held across the `.await`: the `MutexGuard` in `values`. `drop(values)` before the `.await` isn't enough."
  - "Take the lock in a statement that ends before the `.await`: `let kept = self.values.lock().unwrap().get(key).cloned();`, then lock again after `load` to insert."
folder: /home/learner/lab/cache
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/cache/Cargo.toml ]; then
    pkg /home/learner/lab/cache
    cat > /home/learner/lab/cache/src/lib.rs <<'RS'
  use std::collections::HashMap;
  use std::sync::Mutex;

  /// Values loaded once per key, then kept.
  pub struct Cache {
      values: Mutex<HashMap<String, String>>,
  }

  impl Cache {
      pub fn new() -> Cache {
          Cache { values: Mutex::new(HashMap::new()) }
      }

      /// The value kept for `key`, or else the one `load` gives for it, which is then kept.
      pub async fn get_or_load<F, Fut>(&self, key: &str, load: F) -> String
      where
          F: FnOnce(String) -> Fut,
          Fut: Future<Output = String>,
      {
          let mut values = self.values.lock().unwrap();
          if let Some(value) = values.get(key) {
              return value.clone();
          }
          let value = load(key.to_string()).await;
          values.insert(key.to_string(), value.clone());
          value
      }
  }
  RS
    cat > /home/learner/lab/cache/src/main.rs <<'RS'
  use cache::Cache;
  use std::sync::Arc;
  use std::sync::atomic::{AtomicU32, Ordering};
  use std::time::{Duration, Instant};
  use tokio::runtime::Runtime;
  use tokio::time::sleep;

  // looks up a, b and c, each in a task of its own, and prints what each got
  async fn round(cache: &Arc<Cache>, loads: &Arc<AtomicU32>) {
      let handles = ["a", "b", "c"].map(|key| {
          let cache = cache.clone();
          let loads = loads.clone();
          tokio::spawn(async move {
              let value = cache
                  .get_or_load(key, move |key| async move {
                      // a slow load: 300ms
                      loads.fetch_add(1, Ordering::SeqCst);
                      sleep(Duration::from_millis(300)).await;
                      key.to_uppercase()
                  })
                  .await;
              format!("{key}: {value}")
          })
      });
      for handle in handles {
          println!("{}", handle.await.unwrap());
      }
  }

  fn main() {
      let runtime = Runtime::new().unwrap();
      runtime.block_on(async {
          let cache = Arc::new(Cache::new());
          let loads = Arc::new(AtomicU32::new(0));
          let started = Instant::now();
          round(&cache, &loads).await;
          println!("loaded at the same time: {}", started.elapsed() < Duration::from_millis(600));
          round(&cache, &loads).await;
          println!("loads: {}", loads.load(Ordering::SeqCst));
      });
  }
  RS
  fi
checks:
  - name: cargo run loads in parallel tasks, once per key
    run: |
      cd /home/learner/lab/cache || exit 1
      cargo build -q 2>/var/cache/sy-grade/cache.err || { grep -m 1 -E '^error' /var/cache/sy-grade/cache.err; exit 0; }
      timeout 20 ./target/debug/cache 2>/var/cache/sy-grade/cache.run || grep -m 1 panicked /var/cache/sy-grade/cache.run
    expect: |
      a: A
      b: B
      c: C
      loaded at the same time: true
      a: A
      b: B
      c: C
      loads: 3
    timeout: 300
  - name: get_or_load's future is Send, loads in parallel, and keeps what it loads
    run: |
      # a test of the learner's library
      d=/var/cache/sy-grade/cache
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/cache/src /home/learner/lab/cache/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/shared.rs <<'RS'
      use cache::Cache;
      use std::sync::Arc;
      use std::sync::atomic::{AtomicU32, Ordering};
      use std::time::{Duration, Instant};
      use tokio::runtime::Runtime;
      use tokio::time::sleep;

      fn must_be_send<T: Send>(value: T) -> T {
          value
      }

      #[test]
      fn four_keys_at_once_then_kept() {
          let runtime = Runtime::new().unwrap();
          runtime.block_on(async {
              let cache = Arc::new(Cache::new());
              let loads = Arc::new(AtomicU32::new(0));
              let started = Instant::now();
              let handles: Vec<_> = ["w", "x", "y", "z"]
                  .into_iter()
                  .map(|key| {
                      let cache = cache.clone();
                      let loads = loads.clone();
                      tokio::spawn(async move {
                          cache
                              .get_or_load(key, move |key| async move {
                                  loads.fetch_add(1, Ordering::SeqCst);
                                  sleep(Duration::from_millis(300)).await;
                                  format!("{key}{key}")
                              })
                              .await
                      })
                  })
                  .collect();
              let mut values = Vec::new();
              for handle in handles {
                  values.push(handle.await.unwrap());
              }
              let took = started.elapsed();
              assert_eq!(values, ["ww", "xx", "yy", "zz"]);
              assert!(took < Duration::from_millis(900), "four 300ms loads took {took:?}");
              // kept: the loader isn't called again
              let again = must_be_send(cache.get_or_load("x", |_| async { String::from("not kept") })).await;
              assert_eq!(again, "xx");
              assert_eq!(loads.load(Ordering::SeqCst), 4);
          });
      }
      RS
      if timeout 100 cargo test -q --test shared >/dev/null 2>&1; then echo "Send, parallel, kept"; else echo "the test fails"; fi
    expect: "Send, parallel, kept"
    timeout: 300
solution: |
  cd /home/learner/lab/cache
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("""        let mut values = self.values.lock().unwrap();
          if let Some(value) = values.get(key) {
              return value.clone();
          }
          let value = load(key.to_string()).await;
          values.insert(key.to_string(), value.clone());
          value""", """        // each guard is a temporary, gone at the end of its statement, so none is held at the .await
          let kept = self.values.lock().unwrap().get(key).cloned();
          if let Some(value) = kept {
              return value;
          }
          let value = load(key.to_string()).await;
          self.values.lock().unwrap().insert(key.to_string(), value.clone());
          value""")
  open(p, "w").write(t)
  PY
  cargo run
```

```task
id: logged-store
title: A logging store
goal: |
  In `~/lab/logged`, `src/lib.rs` has a `Store` trait whose futures are `Send`, and `Memory`, a store that implements it. `Logged<S>` wraps another store and keeps a log of the calls made to it.

  Implement `Store` for `Logged<S>`, for any store `S` that can be used from several threads: each method adds `get KEY` or `put KEY` to the log, then calls the same method of the store inside and returns what it returns. Then write `spawn_copy`: in a task of its own, it copies the value of key `from` to key `to`, and its task's output is whether there was a value to copy.

  `cargo run` prints:

  ```
  copied a to b: true
  copied x to y: false
  b: Some("apple")
  put a
  get a
  put b
  get x
  get b
  ```
hints:
  - "Write the impl methods as `async fn`. Holding `&self` across an `.await` needs `Logged<S>: Sync`, so the impl needs `S: Store + Sync`."
  - "Push to the log in a statement of its own, so its `MutexGuard` is gone before the `.await`. `spawn_copy` needs `S: Store + Send + Sync + 'static` to move the `Arc<S>` into `tokio::spawn`."
folder: /home/learner/lab/logged
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/logged/Cargo.toml ]; then
    pkg /home/learner/lab/logged
    cat > /home/learner/lab/logged/src/lib.rs <<'RS'
  use std::collections::HashMap;
  use std::sync::{Arc, Mutex};
  use tokio::task::JoinHandle;

  /// A place to look values up by key, and to put them. Its futures can be spawned.
  pub trait Store {
      fn get(&self, key: &str) -> impl Future<Output = Option<String>> + Send;
      fn put(&self, key: &str, value: String) -> impl Future<Output = ()> + Send;
  }

  /// Values in memory.
  pub struct Memory(Mutex<HashMap<String, String>>);

  impl Memory {
      pub fn new() -> Memory {
          Memory(Mutex::new(HashMap::new()))
      }
  }

  impl Store for Memory {
      async fn get(&self, key: &str) -> Option<String> {
          self.0.lock().unwrap().get(key).cloned()
      }

      async fn put(&self, key: &str, value: String) {
          self.0.lock().unwrap().insert(key.to_string(), value);
      }
  }

  /// A store that logs each call, then passes it on to the store inside.
  pub struct Logged<S> {
      inner: S,
      log: Mutex<Vec<String>>,
  }

  impl<S> Logged<S> {
      pub fn new(inner: S) -> Logged<S> {
          Logged { inner, log: Mutex::new(Vec::new()) }
      }

      /// The calls so far, in order: "get KEY" and "put KEY".
      pub fn log(&self) -> Vec<String> {
          self.log.lock().unwrap().clone()
      }
  }

  // impl Store for Logged<S> here

  /// Copies the value of `from` to `to` in a task of its own. The task's output is whether
  /// `from` had a value.
  pub fn spawn_copy<S>(store: Arc<S>, from: &'static str, to: &'static str) -> JoinHandle<bool>
  where
      S: Store,
  {
      todo!()
  }
  RS
    cat > /home/learner/lab/logged/src/main.rs <<'RS'
  use logged::{Logged, Memory, Store, spawn_copy};
  use std::sync::Arc;
  use tokio::runtime::Runtime;

  fn main() {
      let runtime = Runtime::new().unwrap();
      runtime.block_on(async {
          let store = Arc::new(Logged::new(Memory::new()));
          store.put("a", String::from("apple")).await;
          println!("copied a to b: {}", spawn_copy(store.clone(), "a", "b").await.unwrap());
          println!("copied x to y: {}", spawn_copy(store.clone(), "x", "y").await.unwrap());
          println!("b: {:?}", store.get("b").await);
          for call in store.log() {
              println!("{call}");
          }
      });
  }
  RS
  fi
checks:
  - name: cargo run copies through the log
    run: |
      cd /home/learner/lab/logged || exit 1
      cargo build -q 2>/var/cache/sy-grade/logged.err || { grep -m 1 -E '^error' /var/cache/sy-grade/logged.err; exit 0; }
      timeout 20 ./target/debug/logged 2>/var/cache/sy-grade/logged.run || grep -m 1 panicked /var/cache/sy-grade/logged.run
    expect: |
      copied a to b: true
      copied x to y: false
      b: Some("apple")
      put a
      get a
      put b
      get x
      get b
    timeout: 300
  - name: Logged wraps any shareable store, and spawn_copy works for any of them
    run: |
      # a test of the learner's library: Logged around a slow store of the test's own, and around itself
      d=/var/cache/sy-grade/logged
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/logged/src /home/learner/lab/logged/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/wraps.rs <<'RS'
      use logged::{Logged, Memory, Store, spawn_copy};
      use std::sync::Arc;
      use std::time::Duration;
      use tokio::runtime::Runtime;
      use tokio::time::sleep;

      // a store whose calls take 50ms, and whose values are the keys doubled
      struct Slow;

      impl Store for Slow {
          async fn get(&self, key: &str) -> Option<String> {
              sleep(Duration::from_millis(50)).await;
              (!key.is_empty()).then(|| key.repeat(2))
          }

          async fn put(&self, _key: &str, _value: String) {
              sleep(Duration::from_millis(50)).await;
          }
      }

      #[test]
      fn around_a_slow_store() {
          let runtime = Runtime::new().unwrap();
          runtime.block_on(async {
              let store = Arc::new(Logged::new(Slow));
              assert!(spawn_copy(store.clone(), "ab", "cd").await.unwrap());
              assert!(!spawn_copy(store.clone(), "", "ef").await.unwrap());
              let task_store = store.clone();
              let got = tokio::spawn(async move { task_store.get("z").await }).await.unwrap();
              assert_eq!(got, Some(String::from("zz")));
              assert_eq!(store.log(), ["get ab", "put cd", "get ", "get z"]);
          });
      }

      #[test]
      fn logged_twice() {
          let runtime = Runtime::new().unwrap();
          runtime.block_on(async {
              let store = Arc::new(Logged::new(Logged::new(Memory::new())));
              store.put("k", String::from("v")).await;
              assert!(spawn_copy(store.clone(), "k", "j").await.unwrap());
              assert_eq!(store.get("j").await, Some(String::from("v")));
              assert_eq!(store.log(), ["put k", "get k", "put j", "get j"]);
          });
      }
      RS
      if timeout 100 cargo test -q --test wraps >/dev/null 2>&1; then echo "wraps any store, copies in tasks"; else echo "the test fails"; fi
    expect: "wraps any store, copies in tasks"
    timeout: 300
solution: |
  cd /home/learner/lab/logged
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("""// impl Store for Logged<S> here
  """, """impl<S: Store + Sync> Store for Logged<S> {
      async fn get(&self, key: &str) -> Option<String> {
          self.log.lock().unwrap().push(format!("get {key}"));
          self.inner.get(key).await
      }

      async fn put(&self, key: &str, value: String) {
          self.log.lock().unwrap().push(format!("put {key}"));
          self.inner.put(key, value).await
      }
  }
  """)
  t = t.replace("""    S: Store,
  {
      todo!()
  }""", """    S: Store + Send + Sync + 'static,
  {
      tokio::spawn(async move {
          match store.get(from).await {
              Some(value) => {
                  store.put(to, value).await;
                  true
              }
              None => false,
          }
      })
  }""")
  open(p, "w").write(t)
  PY
  cargo run
```

```task
id: dyn-stores
title: Stores behind dyn
goal: |
  In `~/lab/dynstores`, the `Store` trait in `src/lib.rs` has an `async fn`-style method, so `Box<dyn Store>` isn't allowed. `DynStore` is the same method returning a boxed future, and is dyn compatible.

  Implement `DynStore` for every type that implements `Store` and is `Send + Sync`, with one generic impl, so any store can go in a `Box<dyn DynStore>`. Then write `first_hit`: it asks the stores in order and returns the first value found, without asking the stores after it.

  `cargo run` prints:

  ```
  a: Some("apple")
  b: Some("B")
  c, from a task: Some("C")
  ```
hints:
  - "`impl<S: Store + Send + Sync> DynStore for S { fn get<'a>(&'a self, key: &'a str) -> BoxFuture<'a, Option<String>> { ... } }`. `Box::pin` the future `Store::get` returns."
  - "Inside that impl, `self.get(key)` could mean either trait's `get`, and the compiler says so. Name the trait: `Store::get(self, key)`."
folder: /home/learner/lab/dynstores
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/dynstores/Cargo.toml ]; then
    pkg /home/learner/lab/dynstores
    cat > /home/learner/lab/dynstores/src/lib.rs <<'RS'
  use std::collections::HashMap;
  use std::pin::Pin;
  use std::time::Duration;
  use tokio::time::sleep;

  /// A place to look values up by key. Its futures can be spawned.
  pub trait Store {
      fn get(&self, key: &str) -> impl Future<Output = Option<String>> + Send;
  }

  /// Values in memory.
  pub struct Memory(pub HashMap<String, String>);

  /// Values from far away: each lookup takes 100ms, and gives the key in capitals.
  pub struct Remote;

  impl Store for Memory {
      async fn get(&self, key: &str) -> Option<String> {
          self.0.get(key).cloned()
      }
  }

  impl Store for Remote {
      async fn get(&self, key: &str) -> Option<String> {
          sleep(Duration::from_millis(100)).await;
          Some(key.to_uppercase())
      }
  }

  /// A future on the heap, borrowing for 'a.
  pub type BoxFuture<'a, T> = Pin<Box<dyn Future<Output = T> + Send + 'a>>;

  /// `Store`, in a form that `dyn` allows.
  pub trait DynStore: Send + Sync {
      fn get<'a>(&'a self, key: &'a str) -> BoxFuture<'a, Option<String>>;
  }

  // impl DynStore for every Store here

  /// The value from the first store, in order, that has `key`; the stores after it aren't asked.
  pub async fn first_hit(stores: &[Box<dyn DynStore>], key: &str) -> Option<String> {
      todo!()
  }
  RS
    cat > /home/learner/lab/dynstores/src/main.rs <<'RS'
  use dynstores::{DynStore, Memory, Remote, first_hit};
  use std::collections::HashMap;
  use std::sync::Arc;
  use tokio::runtime::Runtime;

  fn main() {
      let memory = Memory(HashMap::from([(String::from("a"), String::from("apple"))]));
      let stores: Vec<Box<dyn DynStore>> = vec![Box::new(memory), Box::new(Remote)];
      let runtime = Runtime::new().unwrap();
      runtime.block_on(async {
          println!("a: {:?}", first_hit(&stores, "a").await);
          println!("b: {:?}", first_hit(&stores, "b").await);
          let stores = Arc::new(stores);
          let handle = tokio::spawn(async move { first_hit(&stores, "c").await });
          println!("c, from a task: {:?}", handle.await.unwrap());
      });
  }
  RS
  fi
checks:
  - name: cargo run finds each key in the first store that has it
    run: |
      cd /home/learner/lab/dynstores || exit 1
      cargo build -q 2>/var/cache/sy-grade/dynstores.err || { grep -m 1 -E '^error' /var/cache/sy-grade/dynstores.err; exit 0; }
      timeout 20 ./target/debug/dynstores 2>/var/cache/sy-grade/dynstores.run || grep -m 1 panicked /var/cache/sy-grade/dynstores.run
    expect: |
      a: Some("apple")
      b: Some("B")
      c, from a task: Some("C")
    timeout: 300
  - name: Any Send + Sync store is a DynStore, and first_hit stops at the first hit
    run: |
      # a test of the learner's library: stores of the test's own that count their calls
      d=/var/cache/sy-grade/dynstores
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/dynstores/src /home/learner/lab/dynstores/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/dyn.rs <<'RS'
      use dynstores::{DynStore, Store, first_hit};
      use std::sync::Arc;
      use std::sync::atomic::{AtomicU32, Ordering};
      use tokio::runtime::Runtime;

      // has one key, and counts the lookups made
      struct One {
          key: &'static str,
          calls: Arc<AtomicU32>,
      }

      impl Store for One {
          async fn get(&self, key: &str) -> Option<String> {
              self.calls.fetch_add(1, Ordering::SeqCst);
              tokio::task::yield_now().await;
              (key == self.key).then(|| format!("{key} from {}", self.key))
          }
      }

      #[test]
      fn stops_at_the_first_hit() {
          let calls: Vec<Arc<AtomicU32>> = (0..3).map(|_| Arc::new(AtomicU32::new(0))).collect();
          let stores: Vec<Box<dyn DynStore>> = ["p", "q", "q"]
              .into_iter()
              .zip(&calls)
              .map(|(key, calls)| Box::new(One { key, calls: calls.clone() }) as Box<dyn DynStore>)
              .collect();
          let runtime = Runtime::new().unwrap();
          runtime.block_on(async {
              assert_eq!(first_hit(&stores, "q").await, Some(String::from("q from q")));
              let counts: Vec<u32> = calls.iter().map(|c| c.load(Ordering::SeqCst)).collect();
              assert_eq!(counts, [1, 1, 0]);
              assert_eq!(first_hit(&stores, "r").await, None);
              assert_eq!(first_hit(&[], "q").await, None);
              let stores = Arc::new(stores);
              let found = tokio::spawn(async move { first_hit(&stores, "p").await }).await.unwrap();
              assert_eq!(found, Some(String::from("p from p")));
          });
      }
      RS
      if timeout 100 cargo test -q --test dyn >/dev/null 2>&1; then echo "any store, first hit only"; else echo "the test fails"; fi
    expect: "any store, first hit only"
    timeout: 300
solution: |
  cd /home/learner/lab/dynstores
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("""// impl DynStore for every Store here
  """, """impl<S: Store + Send + Sync> DynStore for S {
      fn get<'a>(&'a self, key: &'a str) -> BoxFuture<'a, Option<String>> {
          Box::pin(Store::get(self, key))
      }
  }
  """)
  t = t.replace("""pub async fn first_hit(stores: &[Box<dyn DynStore>], key: &str) -> Option<String> {
      todo!()
  }""", """pub async fn first_hit(stores: &[Box<dyn DynStore>], key: &str) -> Option<String> {
      for store in stores {
          if let Some(value) = store.get(key).await {
              return Some(value);
          }
      }
      None
  }""")
  open(p, "w").write(t)
  PY
  cargo run
```
