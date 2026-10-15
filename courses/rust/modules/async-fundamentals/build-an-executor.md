---
id: build-an-executor
title: "Build an executor"
summary: "Something has to call `poll`. This lesson writes that something, twice, with std alone. First a `block_on` that runs one future: polling it in a loop burns a CPU core, while parking the thread until the future's waker is called costs nothing. Then an executor with a task queue: `spawn` boxes a future into a task, `Wake` puts a woken task back on the queue, and `run` polls tasks off it until none can be woken again. Last, a tokio future on this executor, and why it panics."
minutes: 50
objectives:
  - "Write a `block_on` that parks the thread while its future is pending, and explain why polling in a loop is wrong"
  - "Implement `std::task::Wake` and build a `Waker` from an `Arc`"
  - "Write a single-threaded executor with a task queue, where waking a task queues it to be polled"
  - "Explain when the executor stops, and why a task can be woken after it's done"
  - "Explain why a runtime's own futures, such as tokio's timers, need that runtime"
sources:
  - title: "Asynchronous Programming in Rust, Applied: Build an Executor"
    url: https://rust-lang.github.io/async-book/02_execution/04_executor.html
  - title: "The Rust Programming Language, 17.5 A Closer Look at the Traits for Async"
    url: https://doc.rust-lang.org/book/ch17-05-traits-for-async.html
  - title: "std, Trait std::task::Wake"
    url: https://doc.rust-lang.org/std/task/trait.Wake.html
  - title: "std, Struct std::task::Waker"
    url: https://doc.rust-lang.org/std/task/struct.Waker.html
  - title: "tokio, Function tokio::time::sleep"
    url: https://docs.rs/tokio/latest/tokio/time/fn.sleep.html
resources:
  - title: "std, Function std::thread::park"
    url: https://doc.rust-lang.org/std/thread/fn.park.html
    kind: reference
    note: "How `park` and `unpark` work: the token, and why `park` can return early."
  - title: "std, Module std::sync::mpsc"
    url: https://doc.rust-lang.org/std/sync/mpsc/index.html
    kind: reference
    note: "The channel the executor uses as its queue."
  - title: "Asynchronous Programming in Rust, Executing Futures and Tasks"
    url: https://rust-lang.github.io/async-book/02_execution/01_chapter.html
    kind: article
    note: "The chapter this lesson follows: the trait, wakeups, the executor, and how I/O fits in."
---

## Who calls poll

Futures do nothing until they're polled, and `.await` only polls from inside another future. At the top, something else has to: "Future executors take a set of top-level Futures and run them to completion by calling poll whenever the Future can make progress." tokio's `block_on` and `spawn` have been that executor so far. This lesson writes one with std alone.

The futures to run need something to wait for. `src/timer.rs` is the `Delay` from the Future trait lesson, made `pub`: ready `duration` after its first poll, woken by a thread of its own:

```console runnable
$ cargo new exec
    Creating binary (application) `exec` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/timer.rs
use std::pin::Pin;
use std::sync::{Arc, Mutex};
use std::task::{Context, Poll, Waker};
use std::thread;
use std::time::Duration;

// what the timer thread and the future share
struct Shared {
    done: bool,
    waker: Option<Waker>,
}

/// A future that's ready `duration` after it's first polled, woken by a thread of its own.
pub struct Delay {
    duration: Duration,
    shared: Arc<Mutex<Shared>>,
    started: bool,
}

impl Delay {
    pub fn new(duration: Duration) -> Delay {
        let shared = Arc::new(Mutex::new(Shared { done: false, waker: None }));
        Delay { duration, shared, started: false }
    }
}

impl Future for Delay {
    type Output = ();

    fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<()> {
        let mut shared = self.shared.lock().unwrap();
        if shared.done {
            return Poll::Ready(());
        }
        shared.waker = Some(cx.waker().clone());
        drop(shared);
        if !self.started {
            self.started = true;
            let shared = self.shared.clone();
            let duration = self.duration;
            thread::spawn(move || {
                thread::sleep(duration);
                let mut shared = shared.lock().unwrap();
                shared.done = true;
                if let Some(waker) = shared.waker.take() {
                    waker.wake();
                }
            });
        }
        Poll::Pending
    }
}
```

## Polling in a loop

The simplest `block_on` polls the future until it's ready, with the no-op waker from the Future trait lesson. `main` runs it on a 500ms `Delay`, and `time` reports how long the program ran and how much CPU it used:

```console runnable
$ cat src/main.rs
mod timer;

use std::pin::pin;
use std::task::{Context, Poll, Waker};
use std::time::Duration;
use timer::Delay;

// runs a future to completion by polling it again and again
fn block_on<F: Future>(future: F) -> F::Output {
    let mut cx = Context::from_waker(Waker::noop());
    let mut future = pin!(future);
    let mut polls: u64 = 0;
    loop {
        polls += 1;
        if let Poll::Ready(output) = future.as_mut().poll(&mut cx) {
            println!("(ready after {polls} polls)");
            return output;
        }
    }
}

fn main() {
    let answer = block_on(async {
        Delay::new(Duration::from_millis(500)).await;
        42
    });
    println!("the answer is {answer}");
}
$ cargo build -q && bash -c 'time ./target/debug/exec'
(ready after 16328027 polls)
the answer is 42

real	0m0.505s
user	0m0.504s
sys	0m0.001s
```

- It worked: `the answer is 42` after `real` 0.505s, the 500ms delay.
- `Delay` was polled 16328027 times. Every poll but the last returned `Pending`, and `block_on` polled again at once. The count differs on each run.
- `user` 0.504s is CPU time spent in the program: one core was busy for the whole half second, doing nothing useful.
- The timer thread did call `wake()`, on the no-op waker. Nothing listened, and nothing needed to, since `block_on` never stopped polling.

## Sleeping until woken

A real executor polls a future only when its waker says it may get further. With std's `Wake` trait, a waker is any type in an `Arc` that knows what waking means: "This trait can be used to create a Waker. An executor can define an implementation of this trait, and use that to construct a Waker to pass to the tasks that are executed on that executor."

Here waking means unparking the thread that runs `block_on`, which parks itself whenever the future is pending. It's the example in `Wake`'s docs, counting its polls:

```console runnable
$ cat src/main.rs
mod timer;

use std::pin::pin;
use std::sync::Arc;
use std::task::{Context, Poll, Wake, Waker};
use std::thread::{self, Thread};
use std::time::Duration;
use timer::Delay;

// a waker that unparks the thread that's running block_on
struct ThreadWaker(Thread);

impl Wake for ThreadWaker {
    fn wake(self: Arc<Self>) {
        self.0.unpark();
    }
}

// runs a future to completion, parking the thread while it's pending
fn block_on<F: Future>(future: F) -> F::Output {
    let waker = Waker::from(Arc::new(ThreadWaker(thread::current())));
    let mut cx = Context::from_waker(&waker);
    let mut future = pin!(future);
    let mut polls: u64 = 0;
    loop {
        polls += 1;
        match future.as_mut().poll(&mut cx) {
            Poll::Ready(output) => {
                println!("(ready after {polls} polls)");
                return output;
            }
            Poll::Pending => thread::park(),
        }
    }
}

fn main() {
    let answer = block_on(async {
        Delay::new(Duration::from_millis(500)).await;
        42
    });
    println!("the answer is {answer}");
}
$ cargo build -q && bash -c 'time ./target/debug/exec'
(ready after 2 polls)
the answer is 42

real	0m0.509s
user	0m0.000s
sys	0m0.001s
```

- `impl Wake for ThreadWaker` has one method, `wake(self: Arc<Self>)`. `Waker::from(Arc::new(ThreadWaker(thread::current())))` makes it a `Waker`, the type `Context::from_waker` takes.
- Poll 1 started the timer thread, which stored a clone of the waker, and returned `Pending`. `thread::park()` put the thread to sleep.
- 500ms later the timer thread called `wake()`, `ThreadWaker::wake` called `unpark()`, and the thread woke and polled again: `Ready`. 2 polls, and `user` 0.000s: no CPU while it waited.
- If `wake()` comes before `park()`, `park` returns at once: an `unpark` leaves a token that the next `park` uses up. So a wake can't be lost between the poll and the `park`.
- `park` can also return with no `unpark` at all, which is why it's in a loop that polls again: a poll too many is harmless.

The docs warn that this is a sketch: "In order to prevent deadlocks, production-grade implementations will also need to handle intermediate calls to thread::unpark as well as nested invocations." Code inside the future that parks and unparks the same thread could use up the token meant for `block_on`.

## A task queue

`block_on` runs one future and blocks the thread for it. An executor runs many, as tasks. The design from the Async Book: "The executor will pull events off of the channel and run them. When a task is ready to do more work (is awoken), it can schedule itself to be polled again by putting itself back onto the channel." Here it is with std's `Wake` in place of the futures crate's `ArcWake`:

```console runnable
$ cat src/main.rs
mod timer;

use std::pin::Pin;
use std::sync::mpsc::{self, Receiver, Sender};
use std::sync::{Arc, Mutex};
use std::task::{Context, Wake, Waker};
use std::time::Duration;
use timer::Delay;

type BoxFuture = Pin<Box<dyn Future<Output = ()> + Send>>;

// a spawned future, and the way back onto the queue
struct Task {
    name: &'static str,
    future: Mutex<Option<BoxFuture>>,
    queue: Sender<Arc<Task>>,
}

impl Wake for Task {
    fn wake(self: Arc<Self>) {
        // waking a task puts it back on the queue; a send fails only once the executor is gone
        let queue = self.queue.clone();
        let _ = queue.send(self);
    }
}

// runs its tasks on one thread, each when it's woken
struct Executor {
    queue: Receiver<Arc<Task>>,
    sender: Sender<Arc<Task>>,
}

impl Executor {
    fn new() -> Executor {
        let (sender, queue) = mpsc::channel();
        Executor { queue, sender }
    }

    fn spawn(&self, name: &'static str, future: impl Future<Output = ()> + Send + 'static) {
        let future: BoxFuture = Box::pin(future);
        let task = Task { name, future: Mutex::new(Some(future)), queue: self.sender.clone() };
        self.sender.send(Arc::new(task)).unwrap();
    }

    // polls tasks off the queue until no task can be woken again
    fn run(self) {
        // from here on only the tasks hold senders
        drop(self.sender);
        while let Ok(task) = self.queue.recv() {
            let mut slot = task.future.lock().unwrap();
            let Some(mut future) = slot.take() else {
                println!("[{} is done already]", task.name);
                continue;
            };
            println!("[polling {}]", task.name);
            let waker = Waker::from(task.clone());
            let mut cx = Context::from_waker(&waker);
            if future.as_mut().poll(&mut cx).is_pending() {
                *slot = Some(future);
            }
        }
    }
}

fn main() {
    let executor = Executor::new();
    executor.spawn("slow", async {
        println!("slow: start");
        Delay::new(Duration::from_millis(300)).await;
        println!("slow: done");
    });
    executor.spawn("fast", async {
        println!("fast: start");
        Delay::new(Duration::from_millis(100)).await;
        println!("fast: done");
    });
    executor.spawn("at once", async {
        println!("at once: done");
    });
    executor.run();
    println!("every task is done");
}
$ cargo run -q
[polling slow]
slow: start
[polling fast]
fast: start
[polling at once]
at once: done
[polling fast]
fast: done
[polling slow]
slow: done
every task is done
```

- A `Task` is a spawned future, boxed and pinned as the pinning lesson's `Vec` of futures was, plus a `Sender` for the queue. Each task prints its name when polled.
- `impl Wake for Task` sends the task's own `Arc` back on the channel. That's all waking is: the task joins the queue.
- `spawn` boxes the future into a task and queues it, so every task is polled once to start it.
- `run` takes tasks off the queue and polls each with a `Waker` made from the task itself. A task that's still pending goes back in its slot; nothing polls it again until its waker sends it to the queue.
- `slow` and `fast` were polled once each to start their timers, and `at once` finished on its first poll. Then nothing was polled until a timer thread woke a task: `fast` after 100ms, `slow` after 300ms. Two polls each, the fewest possible.

Two details make it work:

- `run` stops when `recv()` fails, which happens when every `Sender` is gone. `run` drops the executor's own, so the senders left are in tasks, and a task is dropped once it's done and no waker for it is left. When the last task finished, the channel closed and `run` returned. Until then, any task could still be woken.
- The future is in a `Mutex`, though only one thread polls. `Waker::from` takes an `Arc<W>` only for a `W: Wake + Send + Sync`, since a waker can be sent to any thread, as the timer threads show. The Async Book's executor has the same `Mutex`, and its comment says why: it isn't needed for correctness, only to prove to Rust that the future is used safely, and a production executor would use `UnsafeCell` instead.

## Woken twice

The future in the slot is an `Option`, taken out while it's polled. Here's why. `WakeTwice` wakes its task twice before returning `Pending`:

```console runnable
$ sed -n '/^\/\/ pending the first time/,$p' src/main.rs
// pending the first time it's polled, and wakes its task twice; ready the second time
struct WakeTwice(bool);

impl Future for WakeTwice {
    type Output = ();

    fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<()> {
        if self.0 {
            return Poll::Ready(());
        }
        self.0 = true;
        cx.waker().wake_by_ref();
        cx.waker().wake_by_ref();
        Poll::Pending
    }
}

fn main() {
    let executor = Executor::new();
    executor.spawn("twice", async {
        WakeTwice(false).await;
        println!("twice: done");
    });
    executor.spawn("timer", async {
        Delay::new(Duration::from_millis(100)).await;
        println!("timer: done");
    });
    executor.run();
}
$ cargo run -q
[polling twice]
[polling timer]
[polling twice]
twice: done
[twice is done already]
[polling timer]
timer: done
```

- The first poll of `twice` queued it twice. The next time it came off the queue, it was polled and finished. When it came off the queue again, the slot was `None`: `[twice is done already]`, skipped.
- Without the `Option`, the executor would poll a finished future, and the Book warns: "Many futures will panic if polled again after becoming ready."
- A wake guarantees a poll, not exactly one: "it is guaranteed that each invocation of wake() (or wake_by_ref()) will be followed by at least one poll() of the task". Executors are allowed to merge them, "multiple wake-ups may be coalesced into a single poll() invocation by the executor." This one doesn't; a flag in the task, set when it's queued and cleared when it's polled, would.

## Futures that need their runtime

`Delay` works on any executor: it only needs a waker. tokio's `sleep` is not like that:

```console runnable
$ cargo add tokio -F time
    Updating crates.io index
      Adding tokio v1.53.3 to dependencies
             Features:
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
             - rt
             - rt-multi-thread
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
      Adding pin-project-lite v0.2.17
      Adding tokio v1.53.3
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let executor = Executor::new();
    executor.spawn("timer", async {
        Delay::new(Duration::from_millis(100)).await;
        println!("timer: done");
    });
    executor.spawn("tokio", async {
        println!("tokio: start");
        tokio::time::sleep(Duration::from_millis(100)).await;
        println!("tokio: done");
    });
    executor.run();
}
$ cargo run -q
[polling timer]
[polling tokio]
tokio: start

thread 'main' (120739) panicked at src/main.rs:73:9:
there is no reactor running, must be called from the context of a Tokio 1.x runtime
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `timer` started its `Delay` as before. `tokio` printed `tokio: start`, and `sleep` panicked: ``there is no reactor running, must be called from the context of a Tokio 1.x runtime``.
- tokio's timers don't start a thread each. They're kept by tokio's runtime, which wakes them, so a `sleep` has to find a tokio runtime on the thread that polls it, and there was none. Its docs: "It can also panic whenever a timer is created outside of a Tokio runtime."
- tokio's sockets and channels that wait on the OS work the same way, through the runtime's I/O reactor. A future written against one runtime's timers or I/O needs that runtime; one that only uses its waker, like `Delay`, runs anywhere.

What tokio adds to this lesson's executor: a reactor that waits on many timers and sockets at once, from one thread, instead of a thread per timer; worker threads that each run tasks, moving tasks between them; and `JoinHandle`s that give a task's output back. The practice below builds the last one.

## Check yourself

```quiz
id: spin-cpu
question: "The `block_on` that polled in a loop finished in about 0.5s, as the parking one did. What was wrong with it?"
options:
  - text: "It kept a CPU core busy the whole time, polling about 16 million times; `user` time was the same as `real`"
    correct: true
  - text: "It returned before the future was ready"
    why: "It returned `42` after the 500ms delay, as the parking one did."
  - text: "The timer thread couldn't wake it"
    why: "The timer thread called `wake()` on the no-op waker. Nothing needed waking: it never stopped polling."
explain: "The parking `block_on` used no CPU while it waited: `user` 0.000s, 2 polls."
```

```quiz
id: wake-means
question: "In the executor, what does `Task`'s `wake` do?"
options:
  - text: "Sends the task's `Arc` back on the channel, so `run` polls it again"
    correct: true
  - text: "Polls the task's future straight away"
    why: "`wake` may be called from any thread, such as a timer thread. It only queues the task; `run` polls it on its own thread."
  - text: "Unparks the thread that runs `run`"
    why: "That was `block_on`'s waker. Here the thread sleeps in `recv()`, and sending on the channel is what wakes it."
explain: "\"When a task is ready to do more work (is awoken), it can schedule itself to be polled again by putting itself back onto the channel.\""
```

```quiz
id: run-ends
question: "How does `run` know that every task is done?"
options:
  - text: "`recv()` fails once every `Sender` is dropped, and the only senders left are in tasks that could still be woken"
    correct: true
  - text: "It counts the tasks spawned and the tasks finished"
    why: "It keeps no counts; the channel closing is the signal."
  - text: "It stops when the queue is empty"
    why: "The queue is empty whenever every task is waiting, as it was while the timers ran. `recv()` waits then."
explain: "`run` drops the executor's own `Sender` first, or the channel would never close."
```

```quiz
id: done-already
question: "Why does the executor keep the future in an `Option` and skip a task whose slot is `None`?"
options:
  - text: "A task can be queued more than once, and come off the queue after it's finished"
    correct: true
  - text: "So a task can be cancelled"
    why: "Nothing here cancels a task; the `None` is a finished future that's been dropped."
  - text: "`Mutex` needs an `Option` inside"
    why: "A `Mutex` holds any type. The `Option` lets the finished future go and marks the task done."
explain: "`WakeTwice` queued its task twice; the second time, `[twice is done already]`."
```

```quiz
id: no-reactor
question: "Why did tokio's `sleep` panic on this lesson's executor, when `Delay` worked?"
options:
  - text: "tokio's timers are driven by a tokio runtime, and none was running on that thread"
    correct: true
  - text: "This executor's wakers don't work with tokio's futures"
    why: "Wakers are std's type, the same everywhere. The panic was ``there is no reactor running``."
  - text: "`sleep` can't be called inside an async block"
    why: "It can, inside a tokio runtime. The panic was about the missing runtime."
explain: "`Delay` only needs a waker; tokio's timers and I/O need tokio's runtime."
```

```quiz
id: mutex-why
question: "Only one thread polls tasks. Why is a task's future in a `Mutex`?"
options:
  - text: "`Waker::from` needs the task to be `Send + Sync`, since wakers go to other threads, and the `Mutex` makes the task `Sync`"
    correct: true
  - text: "Two tasks may poll the same future"
    why: "Each future belongs to one task, and `run` polls one task at a time."
  - text: "`Pin` needs a `Mutex`"
    why: "`Pin<Box<...>>` works without one. It's the `Sync` that's needed."
explain: "The Async Book's executor has the same `Mutex`, there only to prove thread-safety to the compiler. A production executor uses `UnsafeCell` and its own guarantees instead."
```

```command
id: time-binary
question: "Run the built program `./target/debug/exec` under the shell's `time`, to see the time it took and the CPU it used."
accept: ["time ./target/debug/exec"]
pattern: '^time \./target/debug/exec$'
placeholder: time …
```

```command
id: add-tokio-time
question: "Add tokio to the package with Cargo, with only the `time` feature."
accept: ["cargo add tokio -F time", "cargo add tokio --features time"]
pattern: '^cargo add tokio (-F|--features) time$'
placeholder: cargo add tokio …
```

## Practice

```task
id: block-on
title: block_on
goal: |
  In `~/lab/blockon`, write `block_on` in `src/lib.rs`: it runs a future to completion on the current thread and returns its output. While the future is pending, the thread must sleep until the future's waker is called, not poll it again and again. `src/timer.rs` has the `Delay` from the lesson.

  `cargo run` prints `the answer is 42`, after two delays of 300ms.
hints:
  - "A type holding `thread::current()`, with `impl Wake` that calls `unpark()` on it, makes the waker: `Waker::from(Arc::new(...))`."
  - "Pin the future with `pin!`, then loop: poll it, return the output if it's `Ready`, `thread::park()` if it's `Pending`."
folder: /home/learner/lab/blockon
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/blockon/Cargo.toml ]; then
    pkg /home/learner/lab/blockon
    cat > /home/learner/lab/blockon/src/timer.rs <<'RS'
  use std::pin::Pin;
  use std::sync::{Arc, Mutex};
  use std::task::{Context, Poll, Waker};
  use std::thread;
  use std::time::Duration;

  // what the timer thread and the future share
  struct Shared {
      done: bool,
      waker: Option<Waker>,
  }

  /// A future that's ready `duration` after it's first polled, woken by a thread of its own.
  pub struct Delay {
      duration: Duration,
      shared: Arc<Mutex<Shared>>,
      started: bool,
  }

  impl Delay {
      pub fn new(duration: Duration) -> Delay {
          let shared = Arc::new(Mutex::new(Shared { done: false, waker: None }));
          Delay { duration, shared, started: false }
      }
  }

  impl Future for Delay {
      type Output = ();

      fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<()> {
          let mut shared = self.shared.lock().unwrap();
          if shared.done {
              return Poll::Ready(());
          }
          shared.waker = Some(cx.waker().clone());
          drop(shared);
          if !self.started {
              self.started = true;
              let shared = self.shared.clone();
              let duration = self.duration;
              thread::spawn(move || {
                  thread::sleep(duration);
                  let mut shared = shared.lock().unwrap();
                  shared.done = true;
                  if let Some(waker) = shared.waker.take() {
                      waker.wake();
                  }
              });
          }
          Poll::Pending
      }
  }
  RS
    cat > /home/learner/lab/blockon/src/lib.rs <<'RS'
  pub mod timer;

  /// Runs `future` to completion on this thread, sleeping while it's pending until its waker is
  /// called, and returns its output.
  pub fn block_on<F: Future>(future: F) -> F::Output {
      todo!()
  }
  RS
    cat > /home/learner/lab/blockon/src/main.rs <<'RS'
  use blockon::block_on;
  use blockon::timer::Delay;
  use std::time::Duration;

  fn main() {
      let answer = block_on(async {
          Delay::new(Duration::from_millis(300)).await;
          Delay::new(Duration::from_millis(300)).await;
          42
      });
      println!("the answer is {answer}");
  }
  RS
  fi
checks:
  - name: cargo run prints the answer
    run: |
      cd /home/learner/lab/blockon || exit 1
      cargo build -q 2>/var/cache/sy-grade/blockon.err || { grep -m 1 -E '^error' /var/cache/sy-grade/blockon.err; exit 0; }
      timeout 20 ./target/debug/blockon 2>/var/cache/sy-grade/blockon.run || grep -m 1 panicked /var/cache/sy-grade/blockon.run
    expect: "the answer is 42"
    timeout: 300
  - name: block_on polls only when woken, and hears every wake
    run: |
      # a test of the learner's library: polls are counted, so a loop that polls without waiting fails
      d=/var/cache/sy-grade/blockon
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/blockon/src /home/learner/lab/blockon/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/polls.rs <<'RS'
      use blockon::block_on;
      use blockon::timer::Delay;
      use std::pin::Pin;
      use std::task::{Context, Poll};
      use std::time::Duration;

      // counts the polls of the future inside it
      struct Counted<F> {
          inner: Pin<Box<F>>,
          polls: u32,
      }

      impl<F: Future> Future for Counted<F> {
          type Output = (F::Output, u32);

          fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Self::Output> {
              self.polls += 1;
              match self.inner.as_mut().poll(cx) {
                  Poll::Ready(output) => Poll::Ready((output, self.polls)),
                  Poll::Pending => Poll::Pending,
              }
          }
      }

      // pending `left` times, waking itself each time
      struct Yields(u32);

      impl Future for Yields {
          type Output = &'static str;

          fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<&'static str> {
              if self.0 == 0 {
                  return Poll::Ready("yielded");
              }
              self.0 -= 1;
              cx.waker().wake_by_ref();
              Poll::Pending
          }
      }

      #[test]
      fn a_delay_takes_a_few_polls() {
          let inner = async {
              Delay::new(Duration::from_millis(300)).await;
              7
          };
          let (output, polls) = block_on(Counted { inner: Box::pin(inner), polls: 0 });
          assert_eq!(output, 7);
          assert!(polls <= 4, "{polls} polls for one 300ms delay");
      }

      #[test]
      fn wakes_before_pending_are_heard() {
          let (output, polls) = block_on(Counted { inner: Box::pin(Yields(5)), polls: 0 });
          assert_eq!(output, "yielded");
          assert_eq!(polls, 6);
      }
      RS
      if timeout 100 cargo test -q --test polls >/dev/null 2>&1; then echo "few polls, every wake heard"; else echo "the test fails"; fi
    expect: "few polls, every wake heard"
    timeout: 300
solution: |
  cd /home/learner/lab/blockon
  cat > src/lib.rs <<'RS'
  pub mod timer;

  use std::pin::pin;
  use std::sync::Arc;
  use std::task::{Context, Poll, Wake, Waker};
  use std::thread::{self, Thread};

  // a waker that unparks the thread that's running block_on
  struct ThreadWaker(Thread);

  impl Wake for ThreadWaker {
      fn wake(self: Arc<Self>) {
          self.0.unpark();
      }
  }

  /// Runs `future` to completion on this thread, sleeping while it's pending until its waker is
  /// called, and returns its output.
  pub fn block_on<F: Future>(future: F) -> F::Output {
      let waker = Waker::from(Arc::new(ThreadWaker(thread::current())));
      let mut cx = Context::from_waker(&waker);
      let mut future = pin!(future);
      loop {
          match future.as_mut().poll(&mut cx) {
              Poll::Ready(output) => return output,
              Poll::Pending => thread::park(),
          }
      }
  }
  RS
  cargo run
```

```task
id: spawner
title: Spawning from a task
goal: |
  `~/lab/executor` has the lesson's executor in `src/lib.rs`, with `spawn` on `Executor` only, so a task can't spawn another. Write `Spawner`: `executor.spawner()` returns one, it can be cloned and sent to other tasks and threads, and `spawner.spawn(future)` queues a new task on the executor. `run` must still return once every task is done, those spawned by spawners included.

  `cargo run` prints:

  ```
  parent: start
  parent: spawned three children
  child 1: done
  child 2: done
  child 3: done
  every task is done
  ```
hints:
  - "A `Spawner` needs only a clone of the executor's `Sender<Arc<Task>>`. `Sender` is `Clone` and `Send`."
  - "`Executor::spawn` can make a `Spawner` and call its `spawn`, so the task-making code is in one place."
folder: /home/learner/lab/executor
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/executor/Cargo.toml ]; then
    pkg /home/learner/lab/executor
    cat > /home/learner/lab/executor/src/timer.rs <<'RS'
  use std::pin::Pin;
  use std::sync::{Arc, Mutex};
  use std::task::{Context, Poll, Waker};
  use std::thread;
  use std::time::Duration;

  // what the timer thread and the future share
  struct Shared {
      done: bool,
      waker: Option<Waker>,
  }

  /// A future that's ready `duration` after it's first polled, woken by a thread of its own.
  pub struct Delay {
      duration: Duration,
      shared: Arc<Mutex<Shared>>,
      started: bool,
  }

  impl Delay {
      pub fn new(duration: Duration) -> Delay {
          let shared = Arc::new(Mutex::new(Shared { done: false, waker: None }));
          Delay { duration, shared, started: false }
      }
  }

  impl Future for Delay {
      type Output = ();

      fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<()> {
          let mut shared = self.shared.lock().unwrap();
          if shared.done {
              return Poll::Ready(());
          }
          shared.waker = Some(cx.waker().clone());
          drop(shared);
          if !self.started {
              self.started = true;
              let shared = self.shared.clone();
              let duration = self.duration;
              thread::spawn(move || {
                  thread::sleep(duration);
                  let mut shared = shared.lock().unwrap();
                  shared.done = true;
                  if let Some(waker) = shared.waker.take() {
                      waker.wake();
                  }
              });
          }
          Poll::Pending
      }
  }
  RS
    cat > /home/learner/lab/executor/src/lib.rs <<'RS'
  pub mod timer;

  use std::pin::Pin;
  use std::sync::mpsc::{self, Receiver, Sender};
  use std::sync::{Arc, Mutex};
  use std::task::{Context, Wake, Waker};

  type BoxFuture = Pin<Box<dyn Future<Output = ()> + Send>>;

  // a spawned future, and the way back onto the queue
  struct Task {
      future: Mutex<Option<BoxFuture>>,
      queue: Sender<Arc<Task>>,
  }

  impl Wake for Task {
      fn wake(self: Arc<Self>) {
          let queue = self.queue.clone();
          let _ = queue.send(self);
      }
  }

  /// Runs its tasks on one thread, each when it's woken.
  pub struct Executor {
      queue: Receiver<Arc<Task>>,
      sender: Sender<Arc<Task>>,
  }

  impl Executor {
      pub fn new() -> Executor {
          let (sender, queue) = mpsc::channel();
          Executor { queue, sender }
      }

      pub fn spawn(&self, future: impl Future<Output = ()> + Send + 'static) {
          let future: BoxFuture = Box::pin(future);
          let task = Task { future: Mutex::new(Some(future)), queue: self.sender.clone() };
          self.sender.send(Arc::new(task)).unwrap();
      }

      /// A handle that spawns tasks onto this executor, from its tasks or from other threads.
      pub fn spawner(&self) -> Spawner {
          todo!()
      }

      /// Polls tasks off the queue until no task can be woken again.
      pub fn run(self) {
          drop(self.sender);
          while let Ok(task) = self.queue.recv() {
              let mut slot = task.future.lock().unwrap();
              let Some(mut future) = slot.take() else {
                  continue;
              };
              let waker = Waker::from(task.clone());
              let mut cx = Context::from_waker(&waker);
              if future.as_mut().poll(&mut cx).is_pending() {
                  *slot = Some(future);
              }
          }
      }
  }

  /// Spawns tasks onto an executor; cloned and sent wherever tasks are spawned from.
  #[derive(Clone)]
  pub struct Spawner {
      // the fields it needs
  }

  impl Spawner {
      pub fn spawn(&self, future: impl Future<Output = ()> + Send + 'static) {
          todo!()
      }
  }
  RS
    cat > /home/learner/lab/executor/src/main.rs <<'RS'
  use executor::Executor;
  use executor::timer::Delay;
  use std::time::Duration;

  fn main() {
      let executor = Executor::new();
      let spawner = executor.spawner();
      executor.spawn(async move {
          println!("parent: start");
          for i in 1..=3 {
              spawner.spawn(async move {
                  Delay::new(Duration::from_millis(200 * i)).await;
                  println!("child {i}: done");
              });
          }
          println!("parent: spawned three children");
      });
      executor.run();
      println!("every task is done");
  }
  RS
  fi
checks:
  - name: cargo run runs the children and returns
    run: |
      cd /home/learner/lab/executor || exit 1
      cargo build -q 2>/var/cache/sy-grade/executor.err || { grep -m 1 -E '^error' /var/cache/sy-grade/executor.err; exit 0; }
      timeout 20 ./target/debug/executor 2>/var/cache/sy-grade/executor.run || grep -m 1 panicked /var/cache/sy-grade/executor.run
    expect: |
      parent: start
      parent: spawned three children
      child 1: done
      child 2: done
      child 3: done
      every task is done
    timeout: 300
  - name: Spawners work from tasks and threads, and run waits for their tasks
    run: |
      # a test of the learner's library
      d=/var/cache/sy-grade/executor
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/executor/src /home/learner/lab/executor/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/spawners.rs <<'RS'
      use executor::Executor;
      use executor::timer::Delay;
      use std::sync::Arc;
      use std::sync::atomic::{AtomicUsize, Ordering};
      use std::thread;
      use std::time::Duration;

      #[test]
      fn from_another_thread() {
          let executor = Executor::new();
          let spawner = executor.spawner();
          let done = Arc::new(AtomicUsize::new(0));
          let counter = done.clone();
          let thread = thread::spawn(move || {
              thread::sleep(Duration::from_millis(200));
              for _ in 0..5 {
                  let counter = counter.clone();
                  spawner.spawn(async move {
                      Delay::new(Duration::from_millis(50)).await;
                      counter.fetch_add(1, Ordering::SeqCst);
                  });
              }
          });
          executor.run();
          thread.join().unwrap();
          assert_eq!(done.load(Ordering::SeqCst), 5);
      }

      #[test]
      fn three_generations() {
          let executor = Executor::new();
          let spawner = executor.spawner();
          let done = Arc::new(AtomicUsize::new(0));
          let counter = done.clone();
          executor.spawn(async move {
              let inner = spawner.clone();
              let counter2 = counter.clone();
              spawner.spawn(async move {
                  inner.spawn(async move {
                      Delay::new(Duration::from_millis(50)).await;
                      counter2.fetch_add(1, Ordering::SeqCst);
                  });
                  counter.fetch_add(1, Ordering::SeqCst);
              });
          });
          executor.run();
          assert_eq!(done.load(Ordering::SeqCst), 2);
      }
      RS
      if timeout 100 cargo test -q --test spawners >/dev/null 2>&1; then echo "spawned from anywhere, waited for"; else echo "the test fails"; fi
    expect: "spawned from anywhere, waited for"
    timeout: 300
solution: |
  cd /home/learner/lab/executor
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("""    pub fn spawn(&self, future: impl Future<Output = ()> + Send + 'static) {
          let future: BoxFuture = Box::pin(future);
          let task = Task { future: Mutex::new(Some(future)), queue: self.sender.clone() };
          self.sender.send(Arc::new(task)).unwrap();
      }

      /// A handle that spawns tasks onto this executor, from its tasks or from other threads.
      pub fn spawner(&self) -> Spawner {
          todo!()
      }""", """    pub fn spawn(&self, future: impl Future<Output = ()> + Send + 'static) {
          self.spawner().spawn(future);
      }

      /// A handle that spawns tasks onto this executor, from its tasks or from other threads.
      pub fn spawner(&self) -> Spawner {
          Spawner { sender: self.sender.clone() }
      }""")
  t = t.replace("""pub struct Spawner {
      // the fields it needs
  }

  impl Spawner {
      pub fn spawn(&self, future: impl Future<Output = ()> + Send + 'static) {
          todo!()
      }
  }""", """pub struct Spawner {
      sender: Sender<Arc<Task>>,
  }

  impl Spawner {
      pub fn spawn(&self, future: impl Future<Output = ()> + Send + 'static) {
          let future: BoxFuture = Box::pin(future);
          let task = Task { future: Mutex::new(Some(future)), queue: self.sender.clone() };
          // a send fails only once the executor is gone
          let _ = self.sender.send(Arc::new(task));
      }
  }""")
  open(p, "w").write(t)
  PY
  cargo run
```

```task
id: join-handle
title: JoinHandle
goal: |
  `~/lab/handles` has the executor with `Spawner`. Add `spawn_with_handle` to `Spawner` in `src/lib.rs`: it spawns a future of any output type and returns a `JoinHandle`, a future of that output. Awaiting the handle in another task gives the output once the spawned task has finished, whether it finished before the `.await` or after. Dropping a handle doesn't stop its task.

  `cargo run` spawns three tasks that finish in the opposite order to the one their handles are awaited in, and prints:

  ```
  square 3: done
  square 2: done
  square 1: done
  the sum of the squares is 14
  ```
hints:
  - "The task and its handle share an `Arc<Mutex<...>>` with two `Option`s: the output, once there is one, and the waker of whoever is waiting for it."
  - "Spawn an async block that awaits the future, stores its output, and wakes the stored waker if there is one. `JoinHandle::poll` takes the output if it's there, or stores `cx.waker().clone()` and returns `Pending`."
folder: /home/learner/lab/handles
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/handles/Cargo.toml ]; then
    pkg /home/learner/lab/handles
    cat > /home/learner/lab/handles/src/timer.rs <<'RS'
  use std::pin::Pin;
  use std::sync::{Arc, Mutex};
  use std::task::{Context, Poll, Waker};
  use std::thread;
  use std::time::Duration;

  // what the timer thread and the future share
  struct Shared {
      done: bool,
      waker: Option<Waker>,
  }

  /// A future that's ready `duration` after it's first polled, woken by a thread of its own.
  pub struct Delay {
      duration: Duration,
      shared: Arc<Mutex<Shared>>,
      started: bool,
  }

  impl Delay {
      pub fn new(duration: Duration) -> Delay {
          let shared = Arc::new(Mutex::new(Shared { done: false, waker: None }));
          Delay { duration, shared, started: false }
      }
  }

  impl Future for Delay {
      type Output = ();

      fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<()> {
          let mut shared = self.shared.lock().unwrap();
          if shared.done {
              return Poll::Ready(());
          }
          shared.waker = Some(cx.waker().clone());
          drop(shared);
          if !self.started {
              self.started = true;
              let shared = self.shared.clone();
              let duration = self.duration;
              thread::spawn(move || {
                  thread::sleep(duration);
                  let mut shared = shared.lock().unwrap();
                  shared.done = true;
                  if let Some(waker) = shared.waker.take() {
                      waker.wake();
                  }
              });
          }
          Poll::Pending
      }
  }
  RS
    cat > /home/learner/lab/handles/src/lib.rs <<'RS'
  pub mod timer;

  use std::pin::Pin;
  use std::sync::mpsc::{self, Receiver, Sender};
  use std::sync::{Arc, Mutex};
  use std::task::{Context, Poll, Wake, Waker};

  type BoxFuture = Pin<Box<dyn Future<Output = ()> + Send>>;

  // a spawned future, and the way back onto the queue
  struct Task {
      future: Mutex<Option<BoxFuture>>,
      queue: Sender<Arc<Task>>,
  }

  impl Wake for Task {
      fn wake(self: Arc<Self>) {
          let queue = self.queue.clone();
          let _ = queue.send(self);
      }
  }

  /// Runs its tasks on one thread, each when it's woken.
  pub struct Executor {
      queue: Receiver<Arc<Task>>,
      sender: Sender<Arc<Task>>,
  }

  impl Executor {
      pub fn new() -> Executor {
          let (sender, queue) = mpsc::channel();
          Executor { queue, sender }
      }

      pub fn spawn(&self, future: impl Future<Output = ()> + Send + 'static) {
          self.spawner().spawn(future);
      }

      /// A handle that spawns tasks onto this executor, from its tasks or from other threads.
      pub fn spawner(&self) -> Spawner {
          Spawner { sender: self.sender.clone() }
      }

      /// Polls tasks off the queue until no task can be woken again.
      pub fn run(self) {
          drop(self.sender);
          while let Ok(task) = self.queue.recv() {
              let mut slot = task.future.lock().unwrap();
              let Some(mut future) = slot.take() else {
                  continue;
              };
              let waker = Waker::from(task.clone());
              let mut cx = Context::from_waker(&waker);
              if future.as_mut().poll(&mut cx).is_pending() {
                  *slot = Some(future);
              }
          }
      }
  }

  /// Spawns tasks onto an executor; cloned and sent wherever tasks are spawned from.
  #[derive(Clone)]
  pub struct Spawner {
      sender: Sender<Arc<Task>>,
  }

  impl Spawner {
      pub fn spawn(&self, future: impl Future<Output = ()> + Send + 'static) {
          let future: BoxFuture = Box::pin(future);
          let task = Task { future: Mutex::new(Some(future)), queue: self.sender.clone() };
          let _ = self.sender.send(Arc::new(task));
      }

      /// Spawns `future`, and returns a handle whose `.await` gives its output.
      pub fn spawn_with_handle<T: Send + 'static>(
          &self,
          future: impl Future<Output = T> + Send + 'static,
      ) -> JoinHandle<T> {
          todo!()
      }
  }

  /// A future of a spawned task's output.
  pub struct JoinHandle<T> {
      // the fields it needs
      _output: std::marker::PhantomData<T>,
  }

  impl<T> Future for JoinHandle<T> {
      type Output = T;

      fn poll(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<T> {
          todo!()
      }
  }
  RS
    cat > /home/learner/lab/handles/src/main.rs <<'RS'
  use handles::Executor;
  use handles::timer::Delay;
  use std::time::Duration;

  fn main() {
      let executor = Executor::new();
      let spawner = executor.spawner();
      executor.spawn(async move {
          // the first one spawned finishes last
          let handles: Vec<_> = (1..=3u64)
              .map(|i| {
                  spawner.spawn_with_handle(async move {
                      Delay::new(Duration::from_millis(200 * (4 - i))).await;
                      println!("square {i}: done");
                      i * i
                  })
              })
              .collect();
          let mut sum = 0;
          for handle in handles {
              sum += handle.await;
          }
          println!("the sum of the squares is {sum}");
      });
      executor.run();
  }
  RS
  fi
checks:
  - name: cargo run sums the squares
    run: |
      cd /home/learner/lab/handles || exit 1
      cargo build -q 2>/var/cache/sy-grade/handles.err || { grep -m 1 -E '^error' /var/cache/sy-grade/handles.err; exit 0; }
      timeout 20 ./target/debug/handles 2>/var/cache/sy-grade/handles.run || grep -m 1 panicked /var/cache/sy-grade/handles.run
    expect: |
      square 3: done
      square 2: done
      square 1: done
      the sum of the squares is 14
    timeout: 300
  - name: Handles give the output before and after the task ends, and a dropped handle's task still runs
    run: |
      # a test of the learner's library
      d=/var/cache/sy-grade/handles
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/handles/src /home/learner/lab/handles/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/handles.rs <<'RS'
      use handles::Executor;
      use handles::timer::Delay;
      use std::sync::{Arc, Mutex};
      use std::time::Duration;

      #[test]
      fn awaited_before_and_after() {
          let executor = Executor::new();
          let spawner = executor.spawner();
          let results = Arc::new(Mutex::new(Vec::new()));
          let seen = results.clone();
          executor.spawn(async move {
              let quick = spawner.spawn_with_handle(async { String::from("quick") });
              let slow = spawner.spawn_with_handle(async {
                  Delay::new(Duration::from_millis(300)).await;
                  vec![1, 2, 3]
              });
              // the quick task finishes while this one waits on the slow one
              let slow = slow.await;
              let quick = quick.await;
              seen.lock().unwrap().push(format!("{quick} {slow:?}"));
          });
          executor.run();
          assert_eq!(*results.lock().unwrap(), ["quick [1, 2, 3]"]);
      }

      #[test]
      fn a_dropped_handle_still_runs() {
          let executor = Executor::new();
          let spawner = executor.spawner();
          let ran = Arc::new(Mutex::new(false));
          let flag = ran.clone();
          drop(spawner.spawn_with_handle(async move {
              Delay::new(Duration::from_millis(50)).await;
              *flag.lock().unwrap() = true;
          }));
          drop(spawner);
          executor.run();
          assert!(*ran.lock().unwrap());
      }
      RS
      if timeout 100 cargo test -q --test handles >/dev/null 2>&1; then echo "outputs before and after, dropped handles run"; else echo "the test fails"; fi
    expect: "outputs before and after, dropped handles run"
    timeout: 300
solution: |
  cd /home/learner/lab/handles
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("""    ) -> JoinHandle<T> {
          todo!()
      }""", """    ) -> JoinHandle<T> {
          let state = Arc::new(Mutex::new(JoinState { output: None, waker: None }));
          let task_state = state.clone();
          self.spawn(async move {
              let output = future.await;
              let mut state = task_state.lock().unwrap();
              state.output = Some(output);
              if let Some(waker) = state.waker.take() {
                  waker.wake();
              }
          });
          JoinHandle { state }
      }""")
  t = t.replace("""/// A future of a spawned task's output.
  pub struct JoinHandle<T> {
      // the fields it needs
      _output: std::marker::PhantomData<T>,
  }""", """// what a task and its handle share
  struct JoinState<T> {
      output: Option<T>,
      waker: Option<Waker>,
  }

  /// A future of a spawned task's output.
  pub struct JoinHandle<T> {
      state: Arc<Mutex<JoinState<T>>>,
  }""")
  t = t.replace("""    fn poll(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<T> {
          todo!()
      }""", """    fn poll(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<T> {
          let mut state = self.state.lock().unwrap();
          match state.output.take() {
              Some(output) => Poll::Ready(output),
              None => {
                  state.waker = Some(cx.waker().clone());
                  Poll::Pending
              }
          }
      }""")
  open(p, "w").write(t)
  PY
  cargo run
```
