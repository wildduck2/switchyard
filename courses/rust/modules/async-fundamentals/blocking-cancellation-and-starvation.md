---
id: blocking-cancellation-and-starvation
title: "Blocking, cancellation and starvation"
summary: "A task runs until it reaches an `.await` that's pending, and nothing else runs on its thread until then. This lesson stalls a ticker task by blocking its thread and by computing, and keeps it going with `spawn_blocking` and `yield_now`. Then the other side: a future can be dropped at any `.await` and never resumed, by a timeout, a dropped `select!` branch or `abort`. What it had read into its locals is lost with it, unless it keeps its state where it survives: that's cancellation safety."
minutes: 55
objectives:
  - "Explain why a blocking call or a long computation in a task stalls the other tasks on its thread"
  - "Move blocking work to tokio's blocking threads with `spawn_blocking`"
  - "Hand control back to the runtime with `yield_now` during long computations"
  - "Say what happens to a future that's dropped before, and while, it waits, and how dropping a `JoinHandle` differs from `abort`"
  - "Tell cancel-safe operations from ones that aren't, and keep a future's state outside it so a dropped call loses nothing"
sources:
  - title: "The Rust Programming Language, 17.3 Working With Any Number of Futures"
    url: https://doc.rust-lang.org/book/ch17-03-more-futures.html
  - title: "Asynchronous Programming in Rust, More async/await topics"
    url: https://rust-lang.github.io/async-book/part-guide/more-async-await.html
  - title: "tokio, Module tokio::task"
    url: https://docs.rs/tokio/latest/tokio/task/index.html
  - title: "tokio, Function tokio::task::spawn_blocking"
    url: https://docs.rs/tokio/latest/tokio/task/fn.spawn_blocking.html
  - title: "tokio, Function tokio::task::yield_now"
    url: https://docs.rs/tokio/latest/tokio/task/fn.yield_now.html
  - title: "tokio, Macro tokio::select"
    url: https://docs.rs/tokio/latest/tokio/macro.select.html
  - title: "tokio, Struct tokio::task::JoinHandle"
    url: https://docs.rs/tokio/latest/tokio/task/struct.JoinHandle.html
resources:
  - title: "tokio, Function tokio::time::timeout"
    url: https://docs.rs/tokio/latest/tokio/time/fn.timeout.html
    kind: reference
    note: "The timeout used here: the future is dropped when time runs out."
  - title: "tokio, Struct tokio::sync::mpsc::Receiver"
    url: https://docs.rs/tokio/latest/tokio/sync/mpsc/struct.Receiver.html
    kind: reference
    note: "Each method's \"Cancel safety\" section says what a dropped call loses."
  - title: "tokio, Trait tokio::io::AsyncReadExt"
    url: https://docs.rs/tokio/latest/tokio/io/trait.AsyncReadExt.html
    kind: reference
    note: "`read` is cancel safe and `read_exact` isn't: the difference this lesson's line reader is about."
---

## Between the .await points

A task gives its thread back to the runtime only when it returns `Pending`, at an `.await`. The Book: "Rust only pauses async blocks and hands control back to a runtime at an await point. Everything between await points is synchronous." Whatever runs between two `.await`s, a blocking call or a long loop, holds the thread, and every other task on it waits.

This lesson's package uses three of tokio's features: `rt` for the runtime and its blocking threads, `time` for timers, and `sync` for channels. No `rt-multi-thread`: every example runs on the current-thread runtime, where all tasks share one thread, so a stalled thread shows at once. `cargo tree -e features -i tokio` lists the features turned on and who asked for each:

```console runnable
$ cargo new stall
    Creating binary (application) `stall` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cargo add tokio -F rt,time,sync
    Updating crates.io index
      Adding tokio v1.53.3 to dependencies
             Features:
             + rt
             + sync
             + time
             - bytes
             - fs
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
             - rt-multi-thread
             - schedule-latency
             - signal
             - signal-hook-registry
             - socket2
             - taskdump
             - test-util
             - tokio-macros
             - tracing
             - windows-sys
    Updating crates.io index
     Locking 2 packages to highest Rust 1.99.0 compatible versions
$ cargo tree -e features -i tokio
tokio v1.53.3
├── tokio feature "default"
│   └── stall v0.1.0 (/home/learner/lab/stall)
│       └── stall feature "default" (command-line)
├── tokio feature "rt"
│   └── stall v0.1.0 (/home/learner/lab/stall) (*)
├── tokio feature "sync"
│   └── stall v0.1.0 (/home/learner/lab/stall) (*)
└── tokio feature "time"
    └── stall v0.1.0 (/home/learner/lab/stall) (*)
```

- `+ rt`, `+ sync`, `+ time` are on; every feature with a `-` is off. `default` is on too, and tokio's `default` has nothing in it.
- `-e features` shows features as nodes of the tree, `-i tokio` turns the tree upside down to show what depends on tokio. Each feature is there because `stall` asked for it.

## A blocked thread

A ticker task prints every 100ms. The main future, on the same thread, sleeps 250ms, then calls `std::thread::sleep` for 500ms. `ms()` gives the milliseconds since the start, rounded down to a multiple of 10:

```console runnable
$ cat src/main.rs
use std::thread;
use std::time::{Duration, Instant};
use tokio::runtime::Builder;
use tokio::time::sleep;

fn main() {
    // a runtime that runs every task on this one thread
    let runtime = Builder::new_current_thread().enable_time().build().unwrap();
    runtime.block_on(async {
        let start = Instant::now();
        // milliseconds since the start, rounded down to a multiple of 10
        let ms = move || start.elapsed().as_millis() / 10 * 10;
        let ticker = tokio::spawn(async move {
            for _ in 0..6 {
                sleep(Duration::from_millis(100)).await;
                println!("{:>4}ms tick", ms());
            }
        });
        sleep(Duration::from_millis(250)).await;
        println!("{:>4}ms blocking for 500ms", ms());
        thread::sleep(Duration::from_millis(500));
        println!("{:>4}ms done blocking", ms());
        ticker.await.unwrap();
    });
}
$ cargo run -q
 100ms tick
 200ms tick
 250ms blocking for 500ms
 750ms done blocking
 750ms tick
 850ms tick
 960ms tick
1070ms tick
```

- `Builder::new_current_thread()` makes a runtime that runs every task on the thread that calls `block_on`. `enable_time()` turns on its timers, which `sleep` needs.
- Ticks at 100 and 200ms, then the main future blocked the thread at 250ms. The tick due at 300ms came at 750ms, when `thread::sleep` returned: 450ms late. Every later tick moved with it.
- The ticker's timer fired at 300ms, but the ticker couldn't be polled: the one thread was inside `thread::sleep`, and the runtime only gets the thread back when a future returns.

tokio's task docs: "A blocking operation performed in a task running on a thread that is also running other tasks would block the entire thread, preventing other tasks from running." On the multi-thread runtime, the same call blocks one worker thread and the tasks on it, and there's a worker for each CPU core by default, so a few such calls stall everything.

Blocking calls are easy to make without seeing them. The Async Book: "It is very important to only use non-blocking I/O from an async task, never blocking I/O", and std's files, sockets, `Mutex::lock` and `thread::sleep` are all blocking. So is anything that calls them, as tokio's docs say: "This includes destructors of objects destroyed in async code."

## spawn_blocking

`spawn_blocking` "Runs the provided closure on a thread where blocking is acceptable." The 500ms sleep moves into it:

```console runnable
$ sed -n '/blocking for/,/done blocking/p' src/main.rs
        println!("{:>4}ms blocking for 500ms", ms());
        tokio::task::spawn_blocking(|| thread::sleep(Duration::from_millis(500)))
            .await
            .unwrap();
        println!("{:>4}ms done blocking", ms());
$ cargo run -q
 100ms tick
 200ms tick
 250ms blocking for 500ms
 310ms tick
 410ms tick
 510ms tick
 620ms tick
 760ms done blocking
```

- The ticker kept ticking every 100ms while the sleep ran: 310, 410, 510, 620ms. Then its 6 ticks were done, and the sleep ended at 760ms.
- `spawn_blocking` returns a `JoinHandle`, like `spawn`. `.await` on it gives the closure's return value, here `()`, inside a `Result`, so `unwrap()`.
- The closure ran on a thread of tokio's blocking pool, not the runtime's thread: "Note that if you are using the single threaded runtime, this function will still spawn additional threads for blocking operations."
- The closure has to be `Send + 'static`, like a thread's: it moves to another thread.

It's for blocking work that ends: "spawn_blocking is intended for bounded blocking work that eventually finishes." For a loop that runs as long as the program, the docs say to use a thread of its own with `thread::spawn`. And `tokio::task::block_in_place` is another way, for the multi-thread runtime only: it turns the current worker into a blocking thread and moves its other tasks off it.

## Starving with computation

Computation blocks the thread the same way. `spin(ms)` keeps a core busy for `ms` milliseconds, standing in for real work. The main future computes for 500ms, in ten 50ms parts:

```console runnable
$ cat src/main.rs
use std::time::{Duration, Instant};
use tokio::runtime::Builder;
use tokio::time::sleep;

// keeps the CPU busy for `ms` milliseconds: a stand-in for real computation
fn spin(ms: u64) {
    let until = Instant::now() + Duration::from_millis(ms);
    while Instant::now() < until {}
}

fn main() {
    let runtime = Builder::new_current_thread().enable_time().build().unwrap();
    runtime.block_on(async {
        let start = Instant::now();
        let ms = move || start.elapsed().as_millis() / 10 * 10;
        let ticker = tokio::spawn(async move {
            for _ in 0..6 {
                sleep(Duration::from_millis(100)).await;
                println!("{:>4}ms tick", ms());
            }
        });
        sleep(Duration::from_millis(250)).await;
        println!("{:>4}ms computing for 500ms", ms());
        for _ in 0..10 {
            spin(50);
        }
        println!("{:>4}ms done computing", ms());
        ticker.await.unwrap();
    });
}
$ cargo run -q
 110ms tick
 210ms tick
 260ms computing for 500ms
 760ms done computing
 760ms tick
 870ms tick
 970ms tick
1070ms tick
```

- The same stall as `thread::sleep`: no ticks from 260ms to 760ms, then the late tick.
- There's no `.await` in the loop, so the main future never returned `Pending` while it ran. The Book calls this "one future starving other futures", and puts it this way: "This is a form of cooperative multitasking, where each future has the power to determine when it hands over control via await points. Each future therefore also has the responsibility to avoid blocking for too long."

## yield_now

`tokio::task::yield_now().await` returns `Pending` once, with the task already woken: "The current task will be re-added as a pending task at the back of the pending queue. Any other pending tasks will be scheduled." The loop yields after each 50ms part:

```console runnable
$ sed -n '/computing for/,/done computing/p' src/main.rs
        println!("{:>4}ms computing for 500ms", ms());
        for _ in 0..10 {
            spin(50);
            tokio::task::yield_now().await;
        }
        println!("{:>4}ms done computing", ms());
$ cargo run -q
 110ms tick
 210ms tick
 260ms computing for 500ms
 410ms tick
 610ms tick
 760ms done computing
 760ms tick
 870ms tick
```

- The ticker ran during the computation now, at 410 and 610ms, where before it didn't run at all.
- But its ticks came 100ms late, not every 100ms. The ticker's timer had fired, yet the runtime polled the computing task again first, more than once. `yield_now`'s docs warn of exactly this: "the runtime will not drive the IO driver between every poll of a task, and this could result in the runtime polling the current task again immediately even if there is another task that could make progress".
- So `yield_now` hands control back; it doesn't decide who runs next. Yielding at every step isn't free either, as the Book says: "In many cases, trying to break up a compute-bound task might make it significantly slower".

For long CPU-bound work, `spawn_blocking` (or a thread pool such as rayon's) keeps the runtime free entirely. `yield_now` suits work that has to stay in the task, done in parts. It also works inside one task: `join!` polls each of its futures in turn, so when one yields, the others get their polls. The third practice task below uses that.

## Dropping a future

The other side of `.await`: a future that's pending can be dropped instead of polled again. The Async Book: "If a future is dropped (remember, a future is just a plain old Rust object), then it can never make any more progress and is canceled." `work` prints three steps with 100ms sleeps between them, and holds a `Guard` that prints when it's dropped. `timeout` runs a future for at most a given time, and "Otherwise, an error is returned and the future is canceled.":

```console runnable
$ cat src/main.rs
use std::time::Duration;
use tokio::runtime::Builder;
use tokio::time::{sleep, timeout};

// prints when it's dropped
struct Guard(&'static str);

impl Drop for Guard {
    fn drop(&mut self) {
        println!("{} dropped", self.0);
    }
}

async fn work() -> &'static str {
    let _guard = Guard("work's guard");
    println!("work: step 1");
    sleep(Duration::from_millis(100)).await;
    println!("work: step 2");
    sleep(Duration::from_millis(100)).await;
    println!("work: step 3");
    "finished"
}

fn main() {
    let runtime = Builder::new_current_thread().enable_time().build().unwrap();
    runtime.block_on(async {
        println!("-- never polled");
        let future = work();
        drop(future);
        println!("-- a 150ms timeout");
        match timeout(Duration::from_millis(150), work()).await {
            Ok(result) => println!("work returned {result}"),
            Err(elapsed) => println!("timeout: {elapsed}"),
        }
        println!("-- a 500ms timeout");
        match timeout(Duration::from_millis(500), work()).await {
            Ok(result) => println!("work returned {result}"),
            Err(elapsed) => println!("timeout: {elapsed}"),
        }
    });
}
$ cargo run -q
-- never polled
-- a 150ms timeout
work: step 1
work: step 2
work's guard dropped
timeout: deadline has elapsed
-- a 500ms timeout
work: step 1
work: step 2
work: step 3
work's guard dropped
work returned finished
```

- Never polled: `work()` made a future, `drop` dropped it, and nothing printed. Not even the guard: the body hadn't started, so `_guard` didn't exist yet.
- A 150ms timeout: `work` ran step 1, waited 100ms, ran step 2, and was waiting at its second `.await` when the time ran out. `timeout` dropped it there. Step 3 never ran, and `work's guard dropped` printed: the future's locals were dropped with it, so their destructors ran.
- A 500ms timeout: `work` finished, and its guard was dropped at the end of its body as usual.

A future can stop at any `.await` it's waiting at, and never at any other place: "the code might stop executing at any await (including hidden ones in macros) and never start again." And it isn't told: "the canceled future will get no notification of cancellation and no opportunity to clean up (besides its destructor)."

Futures get dropped this way by `timeout`, by `select!` (each branch that doesn't finish first is dropped), by dropping a value that holds a future, and by `abort` on a task.

## Tasks: dropping the handle, and abort

A spawned task belongs to the runtime, not to its `JoinHandle`:

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let runtime = Builder::new_current_thread().enable_time().build().unwrap();
    runtime.block_on(async {
        println!("-- a task whose handle is dropped");
        let handle = tokio::spawn(work());
        drop(handle);
        sleep(Duration::from_millis(300)).await;
        println!("-- a task aborted after 150ms");
        let handle = tokio::spawn(work());
        sleep(Duration::from_millis(150)).await;
        handle.abort();
        match handle.await {
            Ok(result) => println!("work returned {result}"),
            Err(error) => println!("{error}; is_cancelled: {}", error.is_cancelled()),
        }
    });
}
$ cargo run -q
-- a task whose handle is dropped
work: step 1
work: step 2
work: step 3
work's guard dropped
-- a task aborted after 150ms
work: step 1
work: step 2
work's guard dropped
task 2 was cancelled; is_cancelled: true
```

- The first task's handle was dropped at once, and the task ran to the end anyway: "A JoinHandle detaches the associated task when it is dropped, which means that there is no longer any handle to the task, and no way to join on it."
- The second was aborted at 150ms, while it waited between steps 2 and 3. The runtime dropped its future there, so the guard printed, and `.await` on the handle gave a `JoinError`: `task 2 was cancelled`, and `is_cancelled()` is `true`.
- A task can't be aborted while it's running, only at an `.await`. And a `spawn_blocking` closure can't be aborted at all: "Be aware that tasks spawned using spawn_blocking cannot be aborted because they are not async."

## Cancellation safety

Dropping a future drops its locals, and whatever they held. `next_pair` reads two numbers from a tokio channel. Only one is there when it's called with a 100ms timeout:

```console runnable
$ cat src/main.rs
use std::time::Duration;
use tokio::runtime::Builder;
use tokio::sync::mpsc::{self, Receiver};
use tokio::time::timeout;

// the next two numbers on the channel
async fn next_pair(rx: &mut Receiver<u32>) -> Option<(u32, u32)> {
    let first = rx.recv().await?;
    let second = rx.recv().await?;
    Some((first, second))
}

fn main() {
    let runtime = Builder::new_current_thread().enable_time().build().unwrap();
    runtime.block_on(async {
        let (tx, mut rx) = mpsc::channel(8);
        tx.send(1).await.unwrap();
        // one number is there: the timeout drops next_pair while it waits for the second
        let first_try = timeout(Duration::from_millis(100), next_pair(&mut rx)).await;
        println!("first try: {first_try:?}");
        tx.send(2).await.unwrap();
        tx.send(3).await.unwrap();
        let second_try = timeout(Duration::from_millis(100), next_pair(&mut rx)).await;
        println!("second try: {second_try:?}");
    });
}
$ cargo run -q
first try: Err(Elapsed(()))
second try: Ok(Some((2, 3)))
```

- The first try read `1` into `first`, then waited for the second number. The timeout dropped it there, and `first` with it.
- The second try got `(2, 3)`. The `1` is gone: it left the channel, and was dropped with a future.
- Each `recv` here is cancel safe: "If recv is used as a branch in tokio::select! and another branch completes first, it is guaranteed that no messages were received on this channel." `next_pair` isn't, because it holds a received number across an `.await`.

tokio's docs define it: "Cancellation safety can be defined in the following way: If you have a future that has not yet completed, then it must be a no-op to drop that future and recreate it." It matters most for a `select!` or `timeout` in a loop, which drops the call and makes a new one each time round.

The fix: keep the state somewhere that outlives the future. `held` belongs to the caller, and `next_pair` puts the first number there before it awaits the second:

```console runnable
$ cat src/main.rs
use std::time::Duration;
use tokio::runtime::Builder;
use tokio::sync::mpsc::{self, Receiver};
use tokio::time::timeout;

// the next two numbers on the channel; the first waits in `held` until the second comes
async fn next_pair(rx: &mut Receiver<u32>, held: &mut Option<u32>) -> Option<(u32, u32)> {
    if held.is_none() {
        *held = Some(rx.recv().await?);
    }
    let second = rx.recv().await?;
    Some((held.take().unwrap(), second))
}

fn main() {
    let runtime = Builder::new_current_thread().enable_time().build().unwrap();
    runtime.block_on(async {
        let (tx, mut rx) = mpsc::channel(8);
        let mut held = None;
        tx.send(1).await.unwrap();
        let first_try = timeout(Duration::from_millis(100), next_pair(&mut rx, &mut held)).await;
        println!("first try: {first_try:?}, held: {held:?}");
        tx.send(2).await.unwrap();
        tx.send(3).await.unwrap();
        let second_try = timeout(Duration::from_millis(100), next_pair(&mut rx, &mut held)).await;
        println!("second try: {second_try:?}, held: {held:?}");
        let third_try = timeout(Duration::from_millis(100), next_pair(&mut rx, &mut held)).await;
        println!("third try: {third_try:?}, held: {held:?}");
    });
}
$ cargo run -q
first try: Err(Elapsed(())), held: Some(1)
second try: Ok(Some((1, 2))), held: None
third try: Err(Elapsed(())), held: Some(3)
```

- The first try timed out again, but `1` was in `held`. The second try used it: `(1, 2)`. The third read `3` into `held` and timed out; `3` is waiting there for the next call.
- Now every `.await` in `next_pair` is a `recv`, which loses nothing when dropped, and everything read is stored outside the future before the next `.await`. That's how to check a function, in tokio's words: "To determine whether your own methods are cancellation safe, look for the location of uses of .await."

tokio's docs list which of its methods are cancel safe, and each method's docs have a "Cancel safety" section. `mpsc::Receiver::recv`, `AsyncReadExt::read` and `Interval::tick` are. `AsyncReadExt::read_exact` isn't: "If the method is used as a branch in tokio::select! and another branch completes first, then some data may already have been read into buf." Neither is `tokio::sync::Mutex::lock`, for another reason: it waits in a queue, and a dropped call loses its place.

It's not always a bug: "Be aware that cancelling something that is not cancellation safe is not necessarily wrong. For example, if you are cancelling a task because the application is shutting down, then you probably don't care that partially read data is lost."

## Check yourself

```quiz
id: blocked-ticker
question: "On the current-thread runtime, the main future called `std::thread::sleep(500ms)` at 250ms. Why was the ticker's tick due at 300ms printed at 750ms?"
options:
  - text: "The one thread was inside `thread::sleep`, and the runtime couldn't poll the ticker until the main future returned"
    correct: true
  - text: "`thread::sleep` paused tokio's timers"
    why: "The ticker's timer fired on time. Nothing could poll the ticker while the thread was blocked."
  - text: "The ticker task was cancelled and restarted"
    why: "It wasn't dropped: it went on ticking from 750ms."
explain: "\"Everything between await points is synchronous.\" A call that blocks between them holds the thread."
```

```quiz
id: spawn-blocking-thread
question: "With `spawn_blocking`, the ticker kept ticking on the same current-thread runtime. Where did the 500ms sleep run?"
options:
  - text: "On a thread of tokio's blocking pool, which the current-thread runtime also starts"
    correct: true
  - text: "On the runtime's thread, between the ticks"
    why: "Then the ticks would have stopped, as they did with `thread::sleep` in the task."
  - text: "In a task that tokio pauses every 100ms"
    why: "tokio can't pause a closure: blocking code runs until it returns. It runs on another thread."
explain: "\"Note that if you are using the single threaded runtime, this function will still spawn additional threads for blocking operations.\""
```

```quiz
id: yield-now-does
question: "What does `tokio::task::yield_now().await` do?"
options:
  - text: "Returns `Pending` once with the task already woken, so the runtime can run other tasks before polling it again"
    correct: true
  - text: "Sleeps for one tick of tokio's timer"
    why: "No timer is involved. The task is queued again at once."
  - text: "Guarantees every other ready task runs before this one continues"
    why: "Its docs say the runtime may poll the task again first, as the late ticks showed."
explain: "\"The current task will be re-added as a pending task at the back of the pending queue.\""
```

```quiz
id: dropped-at-await
question: "`timeout` dropped `work` after 150ms, while it waited at its second `.await`. What ran after that?"
options:
  - text: "Only the destructors of its locals: the guard printed, step 3 never ran"
    correct: true
  - text: "The rest of `work`, without the sleep"
    why: "A dropped future is never polled again: step 3 didn't print."
  - text: "Nothing, not even the guard's `Drop`"
    why: "Dropping a future drops its locals; `work's guard dropped` printed."
explain: "\"the canceled future will get no notification of cancellation and no opportunity to clean up (besides its destructor).\""
```

```quiz
id: drop-joinhandle
question: "What happened to the task whose `JoinHandle` was dropped right after `spawn`?"
options:
  - text: "It ran to the end: dropping the handle detaches the task"
    correct: true
  - text: "It was cancelled, like a dropped future"
    why: "The task belongs to the runtime. It printed all three steps."
  - text: "It never started"
    why: "It printed `work: step 1` at once."
explain: "To cancel a task, call `abort()` on its handle: it's dropped at the `.await` it's waiting at."
```

```quiz
id: cancel-safe-meaning
question: "What does it mean for an async method to be cancel safe, in tokio's sense?"
options:
  - text: "Dropping a call before it completes and calling it again loses nothing"
    correct: true
  - text: "It can't be dropped before it completes"
    why: "Any future can be dropped. Cancel safety is about what a dropped call leaves behind."
  - text: "It never panics when cancelled"
    why: "It's about lost data or progress, not panics: `next_pair` didn't panic, it lost a number."
explain: "\"If you have a future that has not yet completed, then it must be a no-op to drop that future and recreate it.\""
```

```quiz
id: which-cancel-safe
question: "A `select!` in a loop has a branch on each of these. Which is cancel safe, per tokio's docs?"
options:
  - text: "`mpsc::Receiver::recv`"
    correct: true
  - text: "`AsyncReadExt::read_exact`"
    why: "\"some data may already have been read into buf\" when it's dropped."
  - text: "`tokio::sync::Mutex::lock`"
    why: "It waits in a queue for fairness; a dropped call loses its place."
explain: "When `recv` is dropped, \"it is guaranteed that no messages were received on this channel.\""
```

```quiz
id: abort-blocking
question: "You call `abort()` on the handle of a `spawn_blocking` closure that's already running. What happens?"
options:
  - text: "Nothing: the closure runs to the end"
    correct: true
  - text: "The closure stops at its next statement"
    why: "Only async code can be stopped, and only at an `.await`. A closure has none."
  - text: "Its thread is killed"
    why: "Rust has no way to kill a thread from outside."
explain: "\"Be aware that tasks spawned using spawn_blocking cannot be aborted because they are not async.\""
```

```command
id: add-tokio-rt-time-sync
question: "Add tokio to the package with Cargo, with only the `rt`, `time` and `sync` features."
accept: ["cargo add tokio -F rt,time,sync", "cargo add tokio --features rt,time,sync"]
pattern: '^cargo add tokio (-F|--features) (rt,time,sync|rt,sync,time|time,rt,sync|time,sync,rt|sync,rt,time|sync,time,rt)$'
placeholder: cargo add tokio …
```

```command
id: tree-features-tokio
question: "Show which of tokio's features are on in this package, and what turned each one on, with `cargo tree`."
accept: ["cargo tree -e features -i tokio", "cargo tree -i tokio -e features"]
pattern: '^cargo tree (-e features -i tokio|-i tokio -e features)$'
placeholder: cargo tree …
```

## Practice

```task
id: digest-off-the-runtime
title: Digests off the runtime
goal: |
  In `~/lab/digests`, `slow_digest` in `src/lib.rs` blocks its thread for 300ms, standing in for heavy computation. `digest_all` calls it for each chunk, in turn, on the runtime's thread, so nothing else on the runtime runs until all are done.

  Rewrite `digest_all` so it blocks no runtime thread: it digests the chunks at the same time, each on one of tokio's blocking threads, and returns the digests in the order of the chunks. Don't change `slow_digest`.

  `cargo run` digests four chunks while a task on the same current-thread runtime counts 10ms ticks, and prints:

  ```
  f74a62a458befdbf
  b4d3b6b1c372c890
  52d2f6df6bced8f8
  1b4015bee2f7d96f
  under a second: true
  the ticker ticked: true
  ```
hints:
  - "`tokio::task::spawn_blocking(move || slow_digest(&chunk))` runs one digest on a blocking thread and returns a `JoinHandle<u64>`."
  - "Spawn every chunk's digest first, collecting the handles, then await the handles in order. Awaiting each handle before spawning the next digests one at a time."
folder: /home/learner/lab/digests
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/digests/Cargo.toml ]; then
    pkg /home/learner/lab/digests
    cat > /home/learner/lab/digests/src/lib.rs <<'RS'
  use std::thread;
  use std::time::Duration;

  /// FNV-1a over `data`. It blocks the thread for 300ms first: a stand-in for heavy computation.
  pub fn slow_digest(data: &[u8]) -> u64 {
      thread::sleep(Duration::from_millis(300));
      let mut hash: u64 = 0xcbf29ce484222325;
      for &byte in data {
          hash ^= u64::from(byte);
          hash = hash.wrapping_mul(0x100000001b3);
      }
      hash
  }

  /// The digest of each chunk, in the order of the chunks.
  pub async fn digest_all(chunks: Vec<Vec<u8>>) -> Vec<u64> {
      chunks.iter().map(|chunk| slow_digest(chunk)).collect()
  }
  RS
    cat > /home/learner/lab/digests/src/main.rs <<'RS'
  use digests::digest_all;
  use std::sync::Arc;
  use std::sync::atomic::{AtomicU32, Ordering};
  use std::time::{Duration, Instant};
  use tokio::runtime::Builder;
  use tokio::time::sleep;

  fn main() {
      let runtime = Builder::new_current_thread().enable_time().build().unwrap();
      runtime.block_on(async {
          // counts 10ms ticks while the digests run
          let ticks = Arc::new(AtomicU32::new(0));
          let counter = ticks.clone();
          let ticker = tokio::spawn(async move {
              loop {
                  sleep(Duration::from_millis(10)).await;
                  counter.fetch_add(1, Ordering::SeqCst);
              }
          });
          let chunks = ["apple", "banana", "cherry", "damson"].map(|s| s.as_bytes().to_vec());
          let started = Instant::now();
          let digests = digest_all(chunks.to_vec()).await;
          let took = started.elapsed();
          ticker.abort();
          for digest in digests {
              println!("{digest:016x}");
          }
          println!("under a second: {}", took < Duration::from_millis(1000));
          println!("the ticker ticked: {}", ticks.load(Ordering::SeqCst) >= 10);
      });
  }
  RS
  fi
checks:
  - name: cargo run digests in parallel while the ticker ticks
    run: |
      cd /home/learner/lab/digests || exit 1
      cargo build -q 2>/var/cache/sy-grade/digests.err || { grep -m 1 -E '^error' /var/cache/sy-grade/digests.err; exit 0; }
      timeout 20 ./target/debug/digests 2>/var/cache/sy-grade/digests.run || grep -m 1 panicked /var/cache/sy-grade/digests.run
    expect: |
      f74a62a458befdbf
      b4d3b6b1c372c890
      52d2f6df6bced8f8
      1b4015bee2f7d96f
      under a second: true
      the ticker ticked: true
    timeout: 300
  - name: digest_all runs off the runtime, in parallel, in order
    run: |
      # a test of the learner's library
      d=/var/cache/sy-grade/digests
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/digests/src /home/learner/lab/digests/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/parallel.rs <<'RS'
      use digests::digest_all;
      use std::sync::Arc;
      use std::sync::atomic::{AtomicU32, Ordering};
      use std::time::{Duration, Instant};
      use tokio::runtime::Builder;
      use tokio::time::sleep;

      fn fnv(data: &[u8]) -> u64 {
          let mut hash: u64 = 0xcbf29ce484222325;
          for &byte in data {
              hash ^= u64::from(byte);
              hash = hash.wrapping_mul(0x100000001b3);
          }
          hash
      }

      #[test]
      fn six_chunks_in_parallel_in_order() {
          let runtime = Builder::new_current_thread().enable_time().build().unwrap();
          runtime.block_on(async {
              let ticks = Arc::new(AtomicU32::new(0));
              let counter = ticks.clone();
              let ticker = tokio::spawn(async move {
                  loop {
                      sleep(Duration::from_millis(10)).await;
                      counter.fetch_add(1, Ordering::SeqCst);
                  }
              });
              let chunks: Vec<Vec<u8>> = (0..6u8).map(|i| vec![i; 100 * usize::from(i)]).collect();
              let started = Instant::now();
              let digests = digest_all(chunks.clone()).await;
              let took = started.elapsed();
              ticker.abort();
              let expected: Vec<u64> = chunks.iter().map(|chunk| fnv(chunk)).collect();
              assert_eq!(digests, expected);
              assert!(took < Duration::from_millis(1200), "six digests took {took:?}");
              let ticks = ticks.load(Ordering::SeqCst);
              assert!(ticks >= 10, "the ticker ticked {ticks} times in {took:?}");
          });
      }

      #[test]
      fn no_chunks() {
          let runtime = Builder::new_current_thread().enable_time().build().unwrap();
          assert_eq!(runtime.block_on(digest_all(Vec::new())), Vec::<u64>::new());
      }
      RS
      if timeout 100 cargo test -q --test parallel >/dev/null 2>&1; then echo "parallel, off the runtime, in order"; else echo "the test fails"; fi
    expect: "parallel, off the runtime, in order"
    timeout: 300
solution: |
  cd /home/learner/lab/digests
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("""pub async fn digest_all(chunks: Vec<Vec<u8>>) -> Vec<u64> {
      chunks.iter().map(|chunk| slow_digest(chunk)).collect()
  }""", """pub async fn digest_all(chunks: Vec<Vec<u8>>) -> Vec<u64> {
      // every digest starts on a blocking thread before any is awaited
      let handles: Vec<_> = chunks
          .into_iter()
          .map(|chunk| tokio::task::spawn_blocking(move || slow_digest(&chunk)))
          .collect();
      let mut digests = Vec::new();
      for handle in handles {
          digests.push(handle.await.unwrap());
      }
      digests
  }""")
  open(p, "w").write(t)
  PY
  cargo run
```

```task
id: cancel-safe-lines
title: A cancel-safe line reader
goal: |
  In `~/lab/lines`, `Lines` in `src/lib.rs` reads lines of text from chunks of bytes that arrive on a channel, the way bytes arrive from a socket. `next_line` works when it's awaited to the end, but it isn't cancel safe: a call dropped while it waits for more bytes loses the part of a line it has read.

  `cargo run` reads lines with a 100ms timeout around each `next_line`, while the chunks arrive 150ms apart, and prints what it gets: parts of lines are missing. Make `next_line` cancel safe, so that dropping a call before it's ready loses nothing, and keep what it returns the same.

  Then `cargo run` prints:

  ```
  line: hello
  line: world
  line: bye
  the sender is done
  ```
hints:
  - "The bytes of the line being read live in `line`, a local of the future. A dropped future drops its locals."
  - "Keep every byte received in `self.leftover`, and take a line out of it only when the whole line is there: with `drain(..=end)`, for example. Then the only `.await` is `recv`, which is cancel safe."
folder: /home/learner/lab/lines
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/lines/Cargo.toml ]; then
    pkg /home/learner/lab/lines
    cat > /home/learner/lab/lines/src/lib.rs <<'RS'
  use tokio::sync::mpsc::Receiver;

  /// Lines of text, from chunks of bytes as they arrive on a channel.
  pub struct Lines {
      chunks: Receiver<Vec<u8>>,
      // bytes received after the last line returned
      leftover: Vec<u8>,
  }

  impl Lines {
      pub fn new(chunks: Receiver<Vec<u8>>) -> Lines {
          Lines { chunks, leftover: Vec::new() }
      }

      /// The next line, without its `\n`. Once the channel is closed, the bytes after the last
      /// `\n` are a last line, if there are any; then `None`.
      pub async fn next_line(&mut self) -> Option<String> {
          let mut line = std::mem::take(&mut self.leftover);
          loop {
              if let Some(end) = line.iter().position(|&byte| byte == b'\n') {
                  self.leftover = line.split_off(end + 1);
                  line.pop();
                  return Some(String::from_utf8_lossy(&line).into_owned());
              }
              match self.chunks.recv().await {
                  Some(chunk) => line.extend_from_slice(&chunk),
                  None if line.is_empty() => return None,
                  None => return Some(String::from_utf8_lossy(&line).into_owned()),
              }
          }
      }
  }
  RS
    cat > /home/learner/lab/lines/src/main.rs <<'RS'
  use lines::Lines;
  use std::time::Duration;
  use tokio::runtime::Builder;
  use tokio::sync::mpsc;
  use tokio::time::{sleep, timeout};

  fn main() {
      let runtime = Builder::new_current_thread().enable_time().build().unwrap();
      runtime.block_on(async {
          let (tx, rx) = mpsc::channel(8);
          // the chunks come 150ms apart, and lines are split across them
          tokio::spawn(async move {
              for chunk in ["hel", "lo\nwor", "ld\n", "bye\n"] {
                  tx.send(chunk.as_bytes().to_vec()).await.unwrap();
                  sleep(Duration::from_millis(150)).await;
              }
          });
          let mut lines = Lines::new(rx);
          // waits up to 100ms for a line, then goes round again
          loop {
              match timeout(Duration::from_millis(100), lines.next_line()).await {
                  Ok(Some(line)) => println!("line: {line}"),
                  Ok(None) => break,
                  Err(_) => continue,
              }
          }
          println!("the sender is done");
      });
  }
  RS
  fi
checks:
  - name: cargo run gets whole lines through the timeouts
    run: |
      cd /home/learner/lab/lines || exit 1
      cargo build -q 2>/var/cache/sy-grade/lines.err || { grep -m 1 -E '^error' /var/cache/sy-grade/lines.err; exit 0; }
      timeout 20 ./target/debug/lines 2>/var/cache/sy-grade/lines.run || grep -m 1 panicked /var/cache/sy-grade/lines.run
    expect: |
      line: hello
      line: world
      line: bye
      the sender is done
    timeout: 300
  - name: next_line loses nothing when it's dropped, and returns what it did
    run: |
      # a test of the learner's library: now_or_never polls a call once and drops it if it's pending
      d=/var/cache/sy-grade/lines
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/lines/src /home/learner/lab/lines/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/cancel.rs <<'RS'
      use futures::FutureExt;
      use lines::Lines;
      use tokio::runtime::Builder;
      use tokio::sync::mpsc;

      fn line(text: &str) -> Option<Option<String>> {
          Some(Some(String::from(text)))
      }

      #[test]
      fn dropped_calls_lose_nothing() {
          let runtime = Builder::new_current_thread().build().unwrap();
          runtime.block_on(async {
              let (tx, rx) = mpsc::channel(8);
              let mut lines = Lines::new(rx);
              tx.send(b"he".to_vec()).await.unwrap();
              assert_eq!(lines.next_line().now_or_never(), None);
              tx.send(b"llo\nwo".to_vec()).await.unwrap();
              assert_eq!(lines.next_line().now_or_never(), line("hello"));
              assert_eq!(lines.next_line().now_or_never(), None);
              assert_eq!(lines.next_line().now_or_never(), None);
              tx.send(b"rld\n\nla".to_vec()).await.unwrap();
              assert_eq!(lines.next_line().now_or_never(), line("world"));
              assert_eq!(lines.next_line().now_or_never(), line(""));
              assert_eq!(lines.next_line().now_or_never(), None);
              tx.send(b"st".to_vec()).await.unwrap();
              drop(tx);
              assert_eq!(lines.next_line().await, Some(String::from("last")));
              assert_eq!(lines.next_line().await, None);
          });
      }

      #[test]
      fn awaited_to_the_end() {
          let runtime = Builder::new_current_thread().build().unwrap();
          runtime.block_on(async {
              let (tx, rx) = mpsc::channel(8);
              for chunk in ["one\ntw", "o\n", "", "three\nfour\n"] {
                  tx.send(chunk.as_bytes().to_vec()).await.unwrap();
              }
              drop(tx);
              let mut lines = Lines::new(rx);
              let mut got = Vec::new();
              while let Some(line) = lines.next_line().await {
                  got.push(line);
              }
              assert_eq!(got, ["one", "two", "three", "four"]);
          });
      }
      RS
      if timeout 100 cargo test -q --test cancel >/dev/null 2>&1; then echo "cancel safe, same lines"; else echo "the test fails"; fi
    expect: "cancel safe, same lines"
    timeout: 300
solution: |
  cd /home/learner/lab/lines
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  start = t.index("    pub async fn next_line")
  end = t.index("\n    }\n}", start) + len("\n    }\n")
  t = t[:start] + """    pub async fn next_line(&mut self) -> Option<String> {
          // every byte stays in self.leftover until its line is whole, so a dropped call loses nothing
          loop {
              if let Some(end) = self.leftover.iter().position(|&byte| byte == b'\\n') {
                  let mut line: Vec<u8> = self.leftover.drain(..=end).collect();
                  line.pop();
                  return Some(String::from_utf8_lossy(&line).into_owned());
              }
              match self.chunks.recv().await {
                  Some(chunk) => self.leftover.extend_from_slice(&chunk),
                  None if self.leftover.is_empty() => return None,
                  None => {
                      let line = std::mem::take(&mut self.leftover);
                      return Some(String::from_utf8_lossy(&line).into_owned());
                  }
              }
          }
      }
  """ + t[end:]
  open(p, "w").write(t)
  PY
  cargo run
```

```task
id: yielding-checksum
title: A checksum that yields
goal: |
  In `~/lab/crunch`, `checksum` in `src/lib.rs` is an `async fn` with no `.await` in it: on a large input it runs from start to end in one poll, and nothing else in its task or on its thread runs meanwhile. Make it hand control back with tokio's `yield_now` at least once every 64 KiB of input. The checksum it returns must stay the same.

  `cargo run` joins the checksum of 4 MiB with a heartbeat future that counts how many times it gets to run before the checksum is done, and prints:

  ```
  checksum of 4 MiB: c1b9ea8004d5a800
  the heartbeat ran while it worked: true
  ```
hints:
  - "`data.chunks(64 * 1024)` gives the input 64 KiB at a time. Hash a chunk, then `tokio::task::yield_now().await`."
  - "`yield_now` wakes the task and returns `Pending` once. `join!` then polls its other futures, and the heartbeat gets a turn."
folder: /home/learner/lab/crunch
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/crunch/Cargo.toml ]; then
    pkg /home/learner/lab/crunch
    cat > /home/learner/lab/crunch/src/lib.rs <<'RS'
  /// FNV-1a over `data`, which can be large.
  pub async fn checksum(data: &[u8]) -> u64 {
      let mut hash: u64 = 0xcbf29ce484222325;
      for &byte in data {
          hash ^= u64::from(byte);
          hash = hash.wrapping_mul(0x100000001b3);
      }
      hash
  }
  RS
    cat > /home/learner/lab/crunch/src/main.rs <<'RS'
  use crunch::checksum;
  use futures::join;
  use std::cell::Cell;
  use tokio::runtime::Builder;

  fn main() {
      let data: Vec<u8> = (0..4 * 1024 * 1024).map(|i| (i % 251) as u8).collect();
      let done = Cell::new(false);
      let runtime = Builder::new_current_thread().build().unwrap();
      let (sum, beats) = runtime.block_on(async {
          join!(
              async {
                  let sum = checksum(&data).await;
                  done.set(true);
                  sum
              },
              // counts how many times it runs before the checksum is done
              async {
                  let mut beats = 0;
                  while !done.get() {
                      beats += 1;
                      tokio::task::yield_now().await;
                  }
                  beats
              }
          )
      });
      println!("checksum of 4 MiB: {sum:016x}");
      println!("the heartbeat ran while it worked: {}", beats >= 63);
  }
  RS
  fi
checks:
  - name: cargo run gives the heartbeat its turns
    run: |
      cd /home/learner/lab/crunch || exit 1
      cargo build -q 2>/var/cache/sy-grade/crunch.err || { grep -m 1 -E '^error' /var/cache/sy-grade/crunch.err; exit 0; }
      timeout 60 ./target/debug/crunch 2>/var/cache/sy-grade/crunch.run || grep -m 1 panicked /var/cache/sy-grade/crunch.run
    expect: |
      checksum of 4 MiB: c1b9ea8004d5a800
      the heartbeat ran while it worked: true
    timeout: 300
  - name: checksum yields at least once every 64 KiB, and its result is unchanged
    run: |
      # a test of the learner's library: a heartbeat joined with the checksum counts its turns
      d=/var/cache/sy-grade/crunch
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/crunch/src /home/learner/lab/crunch/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/turns.rs <<'RS'
      use crunch::checksum;
      use futures::join;
      use std::cell::Cell;
      use tokio::runtime::Builder;

      fn fnv(data: &[u8]) -> u64 {
          let mut hash: u64 = 0xcbf29ce484222325;
          for &byte in data {
              hash ^= u64::from(byte);
              hash = hash.wrapping_mul(0x100000001b3);
          }
          hash
      }

      // the checksum of data, and how many turns a heartbeat joined with it got
      fn turns(data: &[u8]) -> (u64, u32) {
          let done = Cell::new(false);
          let runtime = Builder::new_current_thread().build().unwrap();
          runtime.block_on(async {
              join!(
                  async {
                      let sum = checksum(data).await;
                      done.set(true);
                      sum
                  },
                  async {
                      let mut beats = 0;
                      while !done.get() {
                          beats += 1;
                          tokio::task::yield_now().await;
                      }
                      beats
                  }
              )
          })
      }

      #[test]
      fn two_and_a_half_mib() {
          let data: Vec<u8> = (0..5 * 512 * 1024 + 7).map(|i| (i * 7 % 256) as u8).collect();
          let (sum, beats) = turns(&data);
          assert_eq!(sum, fnv(&data));
          assert!(beats >= 40, "the heartbeat ran {beats} times");
      }

      #[test]
      fn small_inputs() {
          for data in [&b""[..], b"a", b"hello, world"] {
              assert_eq!(turns(data).0, fnv(data));
          }
      }
      RS
      if timeout 100 cargo test -q --test turns >/dev/null 2>&1; then echo "same checksum, with turns"; else echo "the test fails"; fi
    expect: "same checksum, with turns"
    timeout: 300
solution: |
  cd /home/learner/lab/crunch
  cat > src/lib.rs <<'RS'
  /// FNV-1a over `data`, which can be large. It yields to the runtime after every 64 KiB.
  pub async fn checksum(data: &[u8]) -> u64 {
      let mut hash: u64 = 0xcbf29ce484222325;
      for chunk in data.chunks(64 * 1024) {
          for &byte in chunk {
              hash ^= u64::from(byte);
              hash = hash.wrapping_mul(0x100000001b3);
          }
          tokio::task::yield_now().await;
      }
      hash
  }
  RS
  cargo run
```
