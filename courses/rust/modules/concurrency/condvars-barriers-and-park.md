---
id: condvars-barriers-and-park
title: "Condvars, barriers and park"
summary: "A mutex keeps threads from changing data at the same time. It doesn't let a thread wait for the data to change. A `Condvar` does: a thread waits on it with the lock released, and another thread notifies it after changing the data. This lesson waits on a flag with a condvar, and builds a work queue that three workers sleep on with `wait_while` until there's a job or the queue closes. It gives up on a wait with a timeout. It holds threads at a `Barrier` until all of them arrive, and parks and unparks a thread by hand. It ends with `OnceLock` and `LazyLock`, which run an initialisation once however many threads ask."
minutes: 40
objectives:
  - "Wait for a condition with a `Condvar` and a `Mutex`, and notify with `notify_one` and `notify_all`"
  - "Explain spurious wakeups and lost notifications, and check the condition in a loop or with `wait_while`"
  - "Give up waiting with `wait_timeout_while`, and read `timed_out`"
  - "Hold threads at a `Barrier` until all have arrived, and pick one with `is_leader`"
  - "Block and wake a thread with `thread::park` and `unpark`, and explain the token"
  - "Initialise a value once, from any thread, with `OnceLock` and `LazyLock`"
sources:
  - title: "The Rust standard library, Struct std::sync::Condvar"
    url: https://doc.rust-lang.org/std/sync/struct.Condvar.html
  - title: "The Rust standard library, Struct std::sync::Barrier"
    url: https://doc.rust-lang.org/std/sync/struct.Barrier.html
  - title: "The Rust standard library, Function std::thread::park"
    url: https://doc.rust-lang.org/std/thread/fn.park.html
resources:
  - title: "The Rust standard library, Struct std::sync::OnceLock"
    url: https://doc.rust-lang.org/std/sync/struct.OnceLock.html
    kind: reference
    note: "A cell written once, from any thread: `get`, `set` and `get_or_init`, and when to choose `LazyLock` instead."
  - title: "The Rust standard library, Struct std::sync::LazyLock"
    url: https://doc.rust-lang.org/std/sync/struct.LazyLock.html
    kind: reference
    note: "A value computed on first use, by a function given when the `static` is declared."
  - title: "Rust Atomics and Locks, chapter 1: Waiting: Parking and Condition Variables"
    url: https://marabos.nl/atomics/basics.html
    kind: book
    note: "Parking and condition variables, with the lost-wakeup and spurious-wakeup cases worked through."
---

## A condition variable

"Condition variables represent the ability to block a thread such that it consumes no CPU time while waiting for an event to occur. Condition variables are typically associated with a boolean predicate (a condition) and a mutex." The std docs' example puts a `bool` in a mutex next to a condvar, and `main` waits for a worker to set it:

```console runnable
$ cat src/main.rs
use std::sync::{Arc, Condvar, Mutex};
use std::thread;
use std::time::Duration;

fn main() {
    let pair = Arc::new((Mutex::new(false), Condvar::new()));
    let pair2 = Arc::clone(&pair);

    thread::spawn(move || {
        thread::sleep(Duration::from_millis(100));
        let (lock, cvar) = &*pair2;
        *lock.lock().unwrap() = true;
        println!("worker: ready, notifying");
        cvar.notify_one();
    });

    let (lock, cvar) = &*pair;
    let mut ready = lock.lock().unwrap();
    while !*ready {
        println!("main: not ready, waiting");
        ready = cvar.wait(ready).unwrap();
    }
    println!("main: woke up, ready = {}", *ready);
}
$ cargo run -q
main: not ready, waiting
worker: ready, notifying
main: woke up, ready = true
```

- `pair` is an `Arc` of a tuple, `(Mutex<bool>, Condvar)`. `&*pair2` borrows the tuple through the `Arc`, and `let (lock, cvar) = ...` takes a reference to each half.
- `main` locked the mutex and found `false`, so it called `cvar.wait(ready)`. `wait` takes the guard by value: it "will atomically unlock the mutex specified (represented by guard) and block the current thread." While `main` waited, the lock was free.
- The worker slept 100 ms, locked the mutex, set `true`, and called `notify_one`, which "Wakes up one blocked thread on this condvar."
- "When this function call returns, the lock specified will have been re-acquired": `wait` gave `main` a guard again, and the loop checked the `bool` once more. `main: woke up, ready = true`.

The `while` loop is there for two reasons:

- Spurious wakeups: "Note that this function is susceptible to spurious wakeups. Condition variables normally have a boolean predicate associated with them, and the predicate must always be checked each time this function returns". `wait` can return with nobody having notified.
- Lost notifications: "Calls to notify_one are not buffered in any way." If the worker had notified before `main` started waiting, the notification would be gone, and a plain `wait` would wait forever. The loop checks the `bool` first, so a change that happened before the wait is seen without one.

The condvar never carries the news. The data in the mutex does, and the condvar only says "look again".

## A work queue

`wait_while(guard, condition)` is that loop, written once: it "Blocks the current thread until the provided condition becomes false. condition is checked immediately; if not met (returns true), this will wait for the next notification then check again." Three workers take jobs from a queue, and sleep while it's empty:

```console runnable
$ cat src/main.rs
use std::collections::VecDeque;
use std::sync::{Condvar, Mutex};
use std::thread;

struct Queue {
    jobs: VecDeque<u32>,
    closed: bool,
}

fn main() {
    let queue = Mutex::new(Queue { jobs: VecDeque::new(), closed: false });
    let changed = Condvar::new();

    let done = thread::scope(|s| {
        let workers: Vec<_> = (1..=3)
            .map(|id| {
                let (queue, changed) = (&queue, &changed);
                s.spawn(move || {
                    let mut done = Vec::new();
                    loop {
                        // sleeps until there's a job or the queue is closed
                        let mut q = changed
                            .wait_while(queue.lock().unwrap(), |q| q.jobs.is_empty() && !q.closed)
                            .unwrap();
                        match q.jobs.pop_front() {
                            Some(job) => done.push((job, id)),
                            None => return done,
                        }
                    }
                })
            })
            .collect();

        for job in 1..=8 {
            queue.lock().unwrap().jobs.push_back(job);
            changed.notify_one();
        }
        queue.lock().unwrap().closed = true;
        changed.notify_all();

        let mut done: Vec<_> = workers.into_iter().flat_map(|w| w.join().unwrap()).collect();
        done.sort();
        done
    });

    println!("{} jobs done: {:?}", done.len(), done.iter().map(|(job, _)| job).collect::<Vec<_>>());
}
$ cargo run -q
8 jobs done: [1, 2, 3, 4, 5, 6, 7, 8]
```

- `Queue` holds the jobs and a `closed` flag, together in one mutex. A worker waits while there are no jobs and the queue isn't closed.
- `main` pushed each job and called `notify_one`: one job, one worker woken. A worker that wakes and finds the job already taken by another goes back to waiting, inside `wait_while`.
- To finish, `main` set `closed` and called `notify_all`, which "will ensure that any current waiters on the condition variable are awoken." Every worker had to see `closed`, so one wakeup wasn't enough.
- A worker that found the queue empty and closed got `None` from `pop_front`, and returned its list. All 8 jobs were done, each once. Which worker did which changes from run to run, so the program printed only the jobs.

## Waiting with a time limit

`wait_timeout_while` gives up after a duration. Nothing ever sets this flag:

```console runnable
$ cat src/main.rs
use std::sync::{Condvar, Mutex};
use std::time::{Duration, Instant};

fn main() {
    let lock = Mutex::new(false);
    let cvar = Condvar::new();

    let start = Instant::now();
    let (ready, result) = cvar
        .wait_timeout_while(lock.lock().unwrap(), Duration::from_millis(200), |ready| !*ready)
        .unwrap();
    println!("timed_out: {}, ready: {}", result.timed_out(), *ready);
    println!("waited at least 200ms: {}", start.elapsed() >= Duration::from_millis(200));
}
$ cargo run -q
timed_out: true, ready: false
waited at least 200ms: true
```

- It returned the guard and a `WaitTimeoutResult`. `timed_out()` was `true`, and `ready` was still `false`.
- `waited at least 200ms: true`. The std docs warn the wait is rough: it "should not be used for precise timing due to anomalies such as preemption or platform differences".
- A program waiting for another thread that may have died uses a timeout like this, then decides what to do instead of hanging.

## A barrier

"A barrier enables multiple threads to synchronize the beginning of some computation." `Barrier::new(3)` holds each thread that calls `wait` until the third one does:

```console runnable
$ cat src/main.rs
use std::sync::Barrier;
use std::thread;

fn main() {
    let barrier = Barrier::new(3);

    let leaders: usize = thread::scope(|s| {
        let handles: Vec<_> = (1..=3)
            .map(|id| {
                let barrier = &barrier;
                s.spawn(move || {
                    println!("thread {id}: phase 1");
                    let result = barrier.wait();
                    println!("thread {id}: phase 2");
                    result.is_leader() as usize
                })
            })
            .collect();
        handles.into_iter().map(|h| h.join().unwrap()).sum()
    });
    println!("leaders: {leaders}");
}
$ cargo run -q
thread 1: phase 1
thread 2: phase 1
thread 3: phase 1
thread 3: phase 2
thread 1: phase 2
thread 2: phase 2
leaders: 1
$ for n in 1 2 3 4 5; do cargo run -q | sed -n '1,3p' | grep -c 'phase 1'; done
3
3
3
3
3
```

- Every thread printed `phase 1`, then `wait` held it until all three had arrived. Only then did any thread print `phase 2`.
- The five runs counted how many of the first three lines were `phase 1`: 3 each time. The order within each phase changes, but no `phase 2` comes before the last `phase 1`.
- `wait` returned a `BarrierWaitResult`. "A single (arbitrary) thread will receive a BarrierWaitResult that returns true from BarrierWaitResult::is_leader()". `leaders: 1`: the leader is the thread to do any one-time work between phases.
- "Barriers are re-usable after all threads have rendezvoused once": the same barrier can separate phase 2 from phase 3.

## park and unpark

Under condvars and channels there's a simpler tool: "park blocks the current thread, which can then be resumed from another thread by calling the unpark method on the blocked thread’s handle." Each thread has a token: "Conceptually, each Thread handle has an associated token, which is initially not present":

```console runnable
$ cat src/main.rs
use std::sync::atomic::{AtomicBool, Ordering};
use std::thread;
use std::time::Duration;

static READY: AtomicBool = AtomicBool::new(false);

fn main() {
    let worker = thread::spawn(|| {
        // park can return without an unpark, so it goes in a loop that checks
        while !READY.load(Ordering::Acquire) {
            println!("worker: parking");
            thread::park();
        }
        println!("worker: READY is set");
    });

    thread::sleep(Duration::from_millis(100));
    READY.store(true, Ordering::Release);
    worker.thread().unpark();
    worker.join().unwrap();

    // an unpark before the park leaves the token, and the park takes it at once
    thread::current().unpark();
    thread::park();
    println!("main: park returned at once, the token was there");
}
$ cargo run -q
worker: parking
worker: READY is set
main: park returned at once, the token was there
```

- The worker found `READY` false and parked. `main` slept 100 ms, stored `true` with `Release`, and called `worker.thread().unpark()`: `JoinHandle::thread` is the worker's `Thread` handle.
- `unpark` made the token available, and the worker's `park` took it and returned. The loop loaded `READY` with `Acquire`, saw `true`, and left.
- park "may also return spuriously, without consuming the token", so the worker checks `READY` in a loop, as a condvar's waiter checks its condition.
- The last part is the token: "Because the token can be held by a thread even if it is currently not parked, unpark followed by park will result in the second call returning immediately." `main` unparked itself, then parked, and `park` returned at once.

The token is why an `unpark` that comes before the `park` isn't lost, where a condvar's notification would be. There's one token per thread, and it doesn't count: two `unpark`s before a `park` leave one token. Code with any shared state still checks a flag.

## Once, from any thread

A value that's expensive to make, and the same for everyone, is made once. "A synchronization primitive which can nominally be written to only once. This type is a thread-safe OnceCell, and can be used in statics." `OnceLock` is that cell, and `LazyLock` is a `static` with its initialiser built in:

```console runnable
$ cat src/main.rs
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{LazyLock, OnceLock};
use std::thread;

static LOADS: AtomicUsize = AtomicUsize::new(0);
static CONFIG: OnceLock<String> = OnceLock::new();
static PRIMES: LazyLock<Vec<u32>> = LazyLock::new(|| {
    println!("computing PRIMES");
    (2..30).filter(|n| (2..*n).all(|d| n % d != 0)).collect()
});

fn config() -> &'static str {
    CONFIG.get_or_init(|| {
        LOADS.fetch_add(1, Ordering::Relaxed);
        String::from("theme=dark")
    })
}

fn main() {
    println!("before: {:?}", CONFIG.get());
    thread::scope(|s| {
        for _ in 0..8 {
            s.spawn(|| assert_eq!(config(), "theme=dark"));
        }
    });
    println!("after: {:?}, initialized {} time(s)", CONFIG.get(), LOADS.load(Ordering::Relaxed));
    println!("set again: {:?}", CONFIG.set(String::from("theme=light")));

    println!("{} primes", PRIMES.len());
    println!("{:?}", *PRIMES);
}
$ cargo run -q
before: None
after: Some("theme=dark"), initialized 1 time(s)
set again: Err("theme=light")
computing PRIMES
10 primes
[2, 3, 5, 7, 11, 13, 17, 19, 23, 29]
```

- `CONFIG.get()` before anything set it: `None`.
- Eight threads called `config()` at once, and each got `"theme=dark"`. `initialized 1 time(s)`: "Many threads may call get_or_init concurrently with different initializing functions, but it is guaranteed that only one function will be executed if the function doesn’t panic." The others waited for that one, then read its value.
- `config()` returns `&'static str`: the `String` lives in a `static`, so a reference to it lasts for the whole program.
- `set` on a full cell returned `Err` with the value it was given, `"theme=light"`, and changed nothing.
- `PRIMES` is a `LazyLock`. The closure ran on the first use, `PRIMES.len()`, and printed `computing PRIMES` once. "LazyLock<T, F> “looks like” &T because it initializes with F on deref!"

`OnceLock` is for when the value depends on something at run time, such as an argument, and `get_or_init` is called with it. `LazyLock` is for a value the `static` can compute alone.

## Check yourself

```quiz
id: wait-releases
question: "A thread calls `cvar.wait(guard)`. What happens to the mutex while it waits?"
options:
  - text: "It's unlocked, so other threads can lock it, and locked again before `wait` returns"
    correct: true
  - text: "It stays locked, so the data can't change while the thread waits"
    why: "Then no thread could change the data the waiter is waiting for. `wait` \"will atomically unlock the mutex specified\"."
  - text: "It's unlocked, and the waiter has to lock it again itself"
    why: "\"When this function call returns, the lock specified will have been re-acquired.\" `wait` returns a guard."
explain: "That's why `wait` takes the guard by value and returns one: the lock goes away and comes back inside the call."
```

```quiz
id: check-in-loop
question: "Why does a condvar's waiter check its condition in a loop, or use `wait_while`, rather than call `wait` once?"
options:
  - text: "`wait` can return with no notification, and a notification sent before the wait is lost"
    correct: true
  - text: "`wait` returns after a fixed time, so the loop keeps the thread waiting"
    why: "Without a timeout `wait` waits for a notification, or wakes spuriously. It has no fixed time."
  - text: "`notify_one` has to be called once per loop round"
    why: "One `notify_one` wakes one waiter once. The loop is for the cases where the waiter shouldn't trust the wakeup."
explain: "\"the predicate must always be checked each time this function returns to protect against spurious wakeups\", and \"Calls to notify_one are not buffered in any way.\""
```

```quiz
id: notify-all
question: "Three workers wait on a queue's condvar. `main` sets `closed = true`. Which notification should it send?"
options:
  - text: "`notify_all`: every worker has to wake and see `closed`"
    correct: true
  - text: "`notify_one`: one worker will tell the others"
    why: "Nothing in the workers does that. Two of them would wait forever, and `main`'s joins with them."
  - text: "None: the workers see the flag change on their own"
    why: "A waiting thread checks the condition only when it wakes. Without a notification it sleeps on."
explain: "One new job wakes one worker with `notify_one`. A change every waiter must see takes `notify_all`."
```

```quiz
id: timed-out
question: "`wait_timeout_while(guard, Duration::from_millis(200), |ready| !*ready)` returns, and `result.timed_out()` is `true`. What does that mean?"
options:
  - text: "200 ms went by with the condition still true, so the thread gave up"
    correct: true
  - text: "The mutex was poisoned"
    why: "Poisoning shows up as the `Err` around the whole result. `timed_out` is about time."
  - text: "Another thread notified it 200 ms after it started"
    why: "A notification that made the condition false would return with `timed_out()` false."
explain: "The guard comes back either way, so the thread can look at the data and decide what to do."
```

```quiz
id: barrier-leader
question: "Four threads call `wait` on a `Barrier::new(4)`. How many of them get `is_leader()` true?"
options:
  - text: "One, chosen arbitrarily"
    correct: true
  - text: "The last one to arrive, always"
    why: "\"A single (arbitrary) thread\": which one isn't specified."
  - text: "All four: each is the leader of its own phase"
    why: "The barrier example counted `leaders: 1` across three threads."
explain: "The leader does the one-time work between phases, such as printing `all parts in` in the practice task."
```

```quiz
id: unpark-first
question: "Thread B calls `unpark` on thread A before A calls `park`. What happens when A parks?"
options:
  - text: "`park` returns at once, taking the token the `unpark` left"
    correct: true
  - text: "A parks forever, because the `unpark` came too early"
    why: "That's how a condvar's notification behaves, not `unpark`: \"unpark followed by park will result in the second call returning immediately.\""
  - text: "It panics: a thread can't be unparked while it's running"
    why: "`unpark` on a running thread is normal. It just leaves the token."
explain: "There's one token per thread, and it doesn't count up: two `unpark`s before one `park` leave one token."
```

```quiz
id: oncelock-many
question: "Eight threads call `CONFIG.get_or_init(load)` at the same moment, on an empty `OnceLock`. How many times does `load` run?"
options:
  - text: "Once: the other seven wait for it, then read its value"
    correct: true
  - text: "Eight times, and the last result is kept"
    why: "\"it is guaranteed that only one function will be executed if the function doesn't panic.\" The capture counted `initialized 1 time(s)`."
  - text: "Up to eight times, and the first result is kept"
    why: "Only one runs. That's the difference from checking `get()` and then calling `set` by hand, where several threads could both find it empty."
explain: "If `load` panics, the cell stays empty, and the next caller tries again."
```

```quiz
id: lazy-vs-once
question: "When is `OnceLock` the better choice over `LazyLock`?"
options:
  - text: "When the value needs something known only at run time, passed to `get_or_init`"
    correct: true
  - text: "When the value is shared between threads"
    why: "Both are thread-safe, and both can be `static`s."
  - text: "When the value should be computed on first use"
    why: "Both compute on first use. `LazyLock` takes its function when declared, `OnceLock` when called."
explain: "\"LazyLock doesn't allow additional inputs to its function after you call LazyLock::new(|| ...).\" `OnceLock` takes the function, and whatever it captures, at the call."
```

```command
id: run-five
question: "Run the package five times in a row, quietly, with a shell `for` loop over `1 2 3 4 5`, to see how the output varies."
accept: ["for n in 1 2 3 4 5; do cargo run -q; done"]
pattern: '^for [a-z]+ in 1 2 3 4 5; do cargo run -q; done$'
placeholder: for …
```

```command
id: doc-condvar
question: "Open the local standard library docs for `std::sync::Condvar` in a browser, with rustup."
accept: ["rustup doc std::sync::Condvar"]
pattern: '^rustup doc (--std )?std::sync::Condvar$'
placeholder: rustup doc …
```

## Practice

```task
id: ready-signal
title: A wakeup that came first
goal: |
  In `~/lab/ready`, a worker thread puts a config in a `Mutex<Option<String>>`, and notifies a `Condvar`. `main` does 100 ms of its own setup, then locks the mutex and waits on the condvar. By then the worker has notified, and nobody was waiting: the notification is lost, and `main` waits forever.

  Change `main`'s wait so that it never misses a notification that came first, and goes back to waiting after a spurious wakeup: it waits only while there's no config. `cargo run` prints:

  ```
  config: port=8080
  ```

  It has to work with the 100 ms of setup and without it, so don't change the worker or the setup.
hints:
  - "A condvar doesn't remember a notification. The `Option` does: check it before waiting, and again after each wakeup."
  - "`Condvar::wait_while(guard, |config| config.is_none())` is that loop."
folder: /home/learner/lab/ready
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/ready/Cargo.toml ]; then
    pkg /home/learner/lab/ready
    cat > /home/learner/lab/ready/src/main.rs <<'RS'
  use std::sync::{Condvar, Mutex};
  use std::thread;
  use std::time::Duration;

  fn main() {
      let config: Mutex<Option<String>> = Mutex::new(None);
      let loaded = Condvar::new();

      thread::scope(|s| {
          s.spawn(|| {
              *config.lock().unwrap() = Some(String::from("port=8080"));
              loaded.notify_one();
          });

          // main has its own setup to do first
          thread::sleep(Duration::from_millis(100));

          let guard = config.lock().unwrap();
          let guard = loaded.wait(guard).unwrap();
          println!("config: {}", guard.as_ref().unwrap());
      });
  }
  RS
  fi
checks:
  - name: Five runs, and every one ends with the config
    run: |
      cd /home/learner/lab/ready || exit 1
      cargo build -q 2>/var/cache/sy-grade/ready.err || { grep -m 1 -E '^error' /var/cache/sy-grade/ready.err; exit 0; }
      for run in 1 2 3 4 5; do
        timeout 10 ./target/debug/ready 2>/dev/null
        case $? in 0) ;; 124) echo "a run didn't end in 10 seconds" ;; *) echo "a run failed" ;; esac
      done | sort | uniq -c | sed 's/^ *//'
    expect: "5 config: port=8080"
    timeout: 120
  - name: Without main's setup, twenty runs still end with the config
    run: |
      # the same program without the 100 ms, so main often locks first and waits before the notification
      d=/var/cache/sy-grade/ready
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/ready/src /home/learner/lab/ready/Cargo.toml $d/ && cd $d || exit 1
      sed -i '/thread::sleep(Duration::from_millis(100));/d' src/main.rs
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      for run in $(seq 20); do
        timeout 10 ./target/debug/ready 2>/dev/null
        case $? in 0) ;; 124) echo "a run didn't end in 10 seconds" ;; *) echo "a run failed" ;; esac
      done | sort | uniq -c | sed 's/^ *//'
    expect: "20 config: port=8080"
    timeout: 300
solution: |
  cd /home/learner/lab/ready
  sed -i 's/let guard = loaded.wait(guard).unwrap();/let guard = loaded.wait_while(guard, |config| config.is_none()).unwrap();/' src/main.rs
  cargo run
```

```task
id: phase-barrier
title: Everyone's part first
goal: |
  In `~/lab/phases`, four workers each work out a part, in phase 1, and then add up everyone's parts, in phase 2. `part`, in `src/work.rs`, takes longer for each worker, so worker 0 adds up before the others have their parts, and sees less than the total. Don't change `work.rs`.

  Change `src/main.rs` so that no worker starts phase 2 until all four have finished phase 1, and exactly one of them, chosen by the barrier, prints `all parts in` when they have. `cargo run` prints:

  ```
  all parts in
  worker 0 saw 100
  worker 1 saw 100
  worker 2 saw 100
  worker 3 saw 100
  ```
hints:
  - "`Barrier::new(4)` holds each thread that calls `wait` until the fourth one does."
  - "`wait` returns a `BarrierWaitResult`, and `is_leader()` is true for one thread only."
folder: /home/learner/lab/phases
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/phases/Cargo.toml ]; then
    pkg /home/learner/lab/phases
    cat > /home/learner/lab/phases/src/work.rs <<'RS'
  use std::thread;
  use std::time::Duration;

  /// Worker `id`'s part: 10, 20, 30 or 40. Takes 20 ms longer for each worker.
  pub fn part(id: usize) -> u64 {
      thread::sleep(Duration::from_millis(20 * id as u64));
      (id as u64 + 1) * 10
  }
  RS
    cat > /home/learner/lab/phases/src/main.rs <<'RS'
  mod work;

  use std::sync::Mutex;
  use std::thread;

  fn main() {
      let parts: Vec<Mutex<u64>> = (0..4).map(|_| Mutex::new(0)).collect();

      let totals: Vec<u64> = thread::scope(|s| {
          let handles: Vec<_> = (0..4)
              .map(|id| {
                  let parts = &parts;
                  s.spawn(move || {
                      // phase 1: this worker's part
                      *parts[id].lock().unwrap() = work::part(id);
                      // phase 2: everyone's parts
                      parts.iter().map(|p| *p.lock().unwrap()).sum::<u64>()
                  })
              })
              .collect();
          handles.into_iter().map(|h| h.join().unwrap()).collect()
      });
      for (id, total) in totals.iter().enumerate() {
          println!("worker {id} saw {total}");
      }
  }
  RS
  fi
checks:
  - name: Three runs, and every worker sees the whole total
    run: |
      cd /home/learner/lab/phases || exit 1
      cargo build -q 2>/var/cache/sy-grade/phases.err || { grep -m 1 -E '^error' /var/cache/sy-grade/phases.err; exit 0; }
      for run in 1 2 3; do
        timeout 10 ./target/debug/phases 2>/dev/null
        [ $? -eq 124 ] && echo "a run didn't end in 10 seconds"
      done | sort | uniq -c | sed 's/^ *//'
    expect: |
      3 all parts in
      3 worker 0 saw 100
      3 worker 1 saw 100
      3 worker 2 saw 100
      3 worker 3 saw 100
    timeout: 120
  - name: all parts in comes first, and once
    run: |
      cd /home/learner/lab/phases || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      timeout 10 ./target/debug/phases 2>/dev/null | head -n 2
    expect: |
      all parts in
      worker 0 saw 100
    timeout: 60
  - name: work.rs is as it was
    run: |
      grep -c -F 'thread::sleep(Duration::from_millis(20 * id as u64));' /home/learner/lab/phases/src/work.rs
    expect: "1"
    timeout: 30
solution: |
  cd /home/learner/lab/phases
  python3 - <<'PY'
  p = "src/main.rs"; t = open(p).read()
  t = t.replace("use std::sync::Mutex;", "use std::sync::{Barrier, Mutex};")
  t = t.replace("""    let parts: Vec<Mutex<u64>> = (0..4).map(|_| Mutex::new(0)).collect();
  """, """    let parts: Vec<Mutex<u64>> = (0..4).map(|_| Mutex::new(0)).collect();
      let barrier = Barrier::new(4);
  """)
  t = t.replace("""                let parts = &parts;
  """, """                let parts = &parts;
                  let barrier = &barrier;
  """)
  t = t.replace("""                    // phase 2: everyone's parts
  """, """                    if barrier.wait().is_leader() {
                          println!("all parts in");
                      }
                      // phase 2: everyone's parts
  """)
  open(p, "w").write(t)
  PY
  cargo run
```

```task
id: lazy-config
title: Loaded once
goal: |
  In `~/lab/lazy`, `config()` loads the settings with `settings::load`, which is slow, and says `loading config` on stderr each time. Eight threads and `main` each call `config()`, so the settings load nine times. Don't change `settings.rs`.

  Change `config()` so that the settings load once, the first time any thread asks, and every caller after that, on any thread, gets the same `Config`: `config()` returns a `&'static Config`. `cargo run` prints:

  ```
  ports: [8080, 8080, 8080, 8080, 8080, 8080, 8080, 8080]
  name: lab-server
  ```

  and `loading config` once, on stderr.
hints:
  - "A `static` holding a `OnceLock<Config>` lives as long as the program, so a reference to what's in it is `&'static`."
  - "`get_or_init` runs its closure once; a thread that calls it while another thread is running the closure waits for it."
folder: /home/learner/lab/lazy
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/lazy/Cargo.toml ]; then
    pkg /home/learner/lab/lazy
    cat > /home/learner/lab/lazy/src/settings.rs <<'RS'
  pub struct Config {
      pub name: String,
      pub port: u16,
  }

  /// Reads the settings: slow, so it should happen once. Says so on stderr.
  pub fn load() -> Config {
      eprintln!("loading config");
      std::thread::sleep(std::time::Duration::from_millis(100));
      Config { name: String::from("lab-server"), port: 8080 }
  }
  RS
    cat > /home/learner/lab/lazy/src/main.rs <<'RS'
  mod settings;

  use settings::Config;
  use std::thread;

  fn config() -> Config {
      settings::load()
  }

  fn main() {
      let ports: Vec<u16> = thread::scope(|s| {
          let handles: Vec<_> = (0..8).map(|_| s.spawn(|| config().port)).collect();
          handles.into_iter().map(|h| h.join().unwrap()).collect()
      });
      println!("ports: {ports:?}");
      println!("name: {}", config().name);
  }
  RS
  fi
checks:
  - name: cargo run prints the ports and the name
    run: |
      cd /home/learner/lab/lazy || exit 1
      cargo run -q 2>/var/cache/sy-grade/lazy.err || grep -m 1 -E '^error' /var/cache/sy-grade/lazy.err
    expect: |
      ports: [8080, 8080, 8080, 8080, 8080, 8080, 8080, 8080]
      name: lab-server
    timeout: 120
  - name: The settings load once, and config() returns a &'static Config
    run: |
      cd /home/learner/lab/lazy || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      echo "loads: $(./target/debug/lazy 2>&1 >/dev/null | grep -c '^loading config')"
      grep -q -E "fn config\(\) -> &'static Config" src/main.rs && echo "config() returns &'static Config" || echo "config() returns something else"
    expect: |
      loads: 1
      config() returns &'static Config
    timeout: 120
  - name: settings.rs is as it was
    run: |
      grep -c -F 'eprintln!("loading config");' /home/learner/lab/lazy/src/settings.rs
    expect: "1"
    timeout: 30
solution: |
  cd /home/learner/lab/lazy
  python3 - <<'PY'
  p = "src/main.rs"; t = open(p).read()
  t = t.replace("use std::thread;", "use std::sync::OnceLock;\nuse std::thread;")
  t = t.replace("""fn config() -> Config {
      settings::load()
  }""", """fn config() -> &'static Config {
      static CONFIG: OnceLock<Config> = OnceLock::new();
      CONFIG.get_or_init(settings::load)
  }""")
  open(p, "w").write(t)
  PY
  cargo run
```
