---
id: graceful-shutdown
title: "Graceful shutdown"
summary: "Stop a program on Ctrl-C without cutting its work off in the middle: `tokio::signal::ctrl_c` to know when, a `CancellationToken` to tell every task, and a `JoinSet` or a `TaskTracker` to wait for them to finish. Then my-redis's server, drained: it stops accepting, tells its open connections to finish, waits for them with a deadline, and exits with status 0."
minutes: 50
objectives:
  - "Catch Ctrl-C with `tokio::signal::ctrl_c`, and know what a second Ctrl-C does then"
  - "Tell many tasks to shut down with a `CancellationToken`, its clones and its child tokens"
  - "Wait for tasks with a `JoinSet` or a `TaskTracker`, and know which one aborts its tasks when dropped"
  - "Drain a server: stop accepting, cancel its connections, and wait for them with a deadline"
sources:
  - title: "Tokio, Graceful Shutdown"
    url: https://tokio.rs/tokio/topics/shutdown
  - title: "tokio, Function tokio::signal::ctrl_c"
    url: https://docs.rs/tokio/latest/tokio/signal/fn.ctrl_c.html
  - title: "tokio-util, Struct tokio_util::sync::CancellationToken"
    url: https://docs.rs/tokio-util/latest/tokio_util/sync/struct.CancellationToken.html
  - title: "tokio, Struct tokio::task::JoinSet"
    url: https://docs.rs/tokio/latest/tokio/task/struct.JoinSet.html
  - title: "tokio-util, Struct tokio_util::task::TaskTracker"
    url: https://docs.rs/tokio-util/latest/tokio_util/task/struct.TaskTracker.html
resources:
  - title: "mini-redis, src/server.rs"
    url: https://github.com/tokio-rs/mini-redis/blob/master/src/server.rs
    kind: reference
    note: "mini-redis's own server, which shuts down on ctrl-c with channels where this lesson uses a token and a tracker."
  - title: "signal(7)"
    url: https://man7.org/linux/man-pages/man7/signal.7.html
    kind: reference
    note: "Linux's signals, their numbers, and what each does by default."
---

## Three parts

A program that just stops can stop anywhere: halfway through a job, a write, a reply. A graceful shutdown lets the work in progress finish first. "There are usually three parts to implementing graceful shutdown":

- Figuring out when to shut down.
- Telling every part of the program to shut down.
- Waiting for other parts of the program to shut down.

## When: Ctrl-C

Ctrl-C in a terminal sends the program the signal SIGINT. A program that doesn't handle it is killed. In `~/lab/tasks`, a program that works for five seconds; `timeout -s INT 2.5` sends it SIGINT after 2.5 seconds, as a Ctrl-C would, and `--preserve-status` makes `timeout` exit with the program's own status:

```console runnable
$ cat src/main.rs
use std::time::Duration;
use tokio::time::sleep;

#[tokio::main]
async fn main() {
    for i in 1..=5 {
        println!("working: {i}");
        sleep(Duration::from_secs(1)).await;
    }
    println!("done");
}
$ cargo build -q
$ timeout --preserve-status -s INT 2.5 ./target/debug/tasks; echo "exit status: $?"
working: 1
working: 2
working: 3
exit status: 130
```

- `done` never printed: SIGINT killed the program in the middle of its third second.
- Exit status 130 is 128 + 2: killed by signal number 2, SIGINT. A shell reports a Ctrl-C'd program the same way.

`tokio::signal::ctrl_c()` is a future that completes when SIGINT arrives. "Once the returned future is polled, a listener is registered. The future will complete on the first received ctrl-c after the initial call to either Future::poll or .await." A `select!` between the work and `ctrl_c()`:

```console runnable
$ cat src/main.rs
use std::time::Duration;
use tokio::signal;
use tokio::time::sleep;

async fn work() {
    for i in 1..=5 {
        println!("working: {i}");
        sleep(Duration::from_secs(1)).await;
    }
    println!("done");
}

#[tokio::main]
async fn main() {
    tokio::select! {
        _ = work() => {}
        res = signal::ctrl_c() => match res {
            Ok(()) => println!("ctrl-c: shutting down"),
            Err(err) => eprintln!("Unable to listen for shutdown signal: {err}"),
        },
    }
    println!("main returns");
}
$ cargo build -q
$ timeout --preserve-status -s INT 2.5 ./target/debug/tasks; echo "exit status: $?"
working: 1
working: 2
working: 3
ctrl-c: shutting down
main returns
exit status: 0
```

- The SIGINT completed `ctrl_c()`, and the `select!` dropped `work()`, as lesson 7 showed. Main printed its last line and returned: exit status 0.
- `ctrl_c()` gives a `Result`: an `Err` if the listener couldn't be registered. The topic's advice: shut down then too.

### A second Ctrl-C

Once a program has listened for Ctrl-C, Ctrl-C no longer kills it. Here, a program that cleans up for three seconds after the first, and a script that sends it two SIGINTs, a second apart:

```console runnable
$ cat src/main.rs
use std::time::Duration;
use tokio::signal;
use tokio::time::sleep;

#[tokio::main]
async fn main() {
    println!("waiting for ctrl-c");
    signal::ctrl_c().await.unwrap();
    println!("ctrl-c: cleaning up, for 3 seconds");
    sleep(Duration::from_secs(3)).await;
    println!("clean");
}
$ cargo build -q
$ cat ../sigint-twice.sh
# runs the program, and sends it SIGINT twice, a second apart, as two Ctrl-Cs would
./target/debug/tasks & pid=$!
sleep 1
kill -INT $pid
echo "sent SIGINT"
sleep 1
kill -INT $pid
echo "sent SIGINT again"
wait $pid
echo "exit status: $?"
$ bash ../sigint-twice.sh
waiting for ctrl-c
sent SIGINT
ctrl-c: cleaning up, for 3 seconds
sent SIGINT again
clean
exit status: 0
```

- `&` runs the program in the background, `$!` is its process id, `kill -INT` sends it SIGINT, and `wait` waits for it to exit and gives its exit status.
- The second SIGINT came during the cleanup, and did nothing: no listener was waiting for it, and the default, being killed, was gone. "On Unix platforms, the first time that a Signal instance is registered for a particular signal kind, an OS signal-handler is installed which replaces the default platform behavior when that signal is received, for the duration of the entire process."
- So a program stuck in its cleanup ignores Ctrl-C. `kill -KILL` with its id, from another terminal, still stops it: SIGKILL can't be caught.
- A script's background jobs start with SIGINT ignored. tokio's handler replaces that too, so the program got both signals; a program without a listener, started this way, would ignore `kill -INT`.

## Telling: CancellationToken

A `CancellationToken` tells tasks to shut down: "These tokens allow you to notify tasks that they should terminate themselves in response to a cancellation request, making it easy to implement graceful shutdowns." It is in `tokio-util`, a crate of utilities that tokio's own crate leaves out. Its `TaskTracker`, further on, needs its `rt` feature:

```console runnable
$ cargo add tokio-util@0.7.20 -F rt
    Updating crates.io index
      Adding tokio-util v0.7.20 to dependencies
             Features:
             + futures-util
             + rt
             - __docs_rs
             - codec
             - compat
             - full
             - futures-io
             - hashbrown
             - io
             - io-util
             - join-map
             - libc
             - net
             - slab
             - time
             - tracing
    Updating crates.io index
     Locking 6 packages to highest Rust 1.99.0 compatible versions
      Adding futures-macro v0.3.34
      Adding futures-sink v0.3.34
      Adding futures-task v0.3.34
      Adding futures-util v0.3.34
      Adding slab v0.4.12
      Adding tokio-util v0.7.20
```

- `rt` is on, and with it `futures-util`, which `rt` needs; the rest are off. Cargo locked six packages: `tokio-util`, and five it needs.

"When cloning a token, you get another token that's indistinguishable from the original; if one is cancelled, then the other is also cancelled." Three workers, each with a clone, each doing jobs until its token is cancelled, then saving:

```console runnable
$ cat src/main.rs
use std::time::Duration;
use tokio::time::sleep;
use tokio_util::sync::CancellationToken;

async fn worker(id: u64, token: CancellationToken) {
    let mut jobs = 0;
    loop {
        tokio::select! {
            _ = token.cancelled() => break,
            // a job: 300ms for worker 1, 600ms for worker 2, 900ms for worker 3
            _ = sleep(Duration::from_millis(300 * id)) => jobs += 1,
        }
    }
    // the shutdown procedure: saving, say
    println!("worker {id}: cancelled after {jobs} jobs, saving");
    sleep(Duration::from_millis(200)).await;
    println!("worker {id}: saved");
}

#[tokio::main]
async fn main() {
    let token = CancellationToken::new();

    let mut handles = Vec::new();
    for id in 1..=3 {
        handles.push(tokio::spawn(worker(id, token.clone())));
    }

    sleep(Duration::from_millis(1000)).await;
    println!("main: cancel");
    token.cancel();

    for handle in handles {
        handle.await.unwrap();
    }
    println!("main: every worker has stopped");
}
$ cargo build -q
$ ./target/debug/tasks
main: cancel
worker 2: cancelled after 1 jobs, saving
worker 3: cancelled after 1 jobs, saving
worker 1: cancelled after 3 jobs, saving
worker 1: saved
worker 2: saved
worker 3: saved
main: every worker has stopped
```

- Each worker's `select!` waits for its next job and for `token.cancelled()`, a future that "gets fulfilled when cancellation is requested." It's cancel safe, so the loop can create it each time round.
- At 1 second, main cancelled. Worker 1 had done 3 jobs (300, 600, 900ms), worker 2 one (600ms), worker 3 one (900ms).
- The token doesn't stop a task: each worker stopped itself, and saved first. "With Cancellation Tokens, you don't have to shut down a task immediately when the token is cancelled." The three ran in parallel, on the runtime's threads, so the order of their lines can change from run to run.
- Main awaited each `JoinHandle`: its last line came after every worker's.

### Child tokens

`child_token()` makes a token that follows its parent one way only. "Unlike a cloned CancellationToken, cancelling a child token does not cancel the parent token."

```console runnable
$ cat src/main.rs
use tokio_util::sync::CancellationToken;

fn main() {
    let parent = CancellationToken::new();
    let child = parent.child_token();
    child.cancel();
    println!(
        "child.cancel(): parent {}, child {}",
        parent.is_cancelled(),
        child.is_cancelled()
    );

    let child = parent.child_token();
    parent.cancel();
    println!(
        "parent.cancel(): parent {}, child {}",
        parent.is_cancelled(),
        child.is_cancelled()
    );

    let token = CancellationToken::new();
    let clone = token.clone();
    clone.cancel();
    println!(
        "clone.cancel(): token {}, clone {}",
        token.is_cancelled(),
        clone.is_cancelled()
    );
}
$ cargo run -q
child.cancel(): parent false, child true
parent.cancel(): parent true, child true
clone.cancel(): token true, clone true
```

- Cancelling the child left the parent alone. Cancelling the parent cancelled its child. Cancelling a clone cancelled the token it was cloned from.
- A server can give each connection a child of its own token: cancelling the server's token stops every connection, and cancelling one connection's stops just that one.

## Waiting: JoinSet

A `JoinSet` is "A collection of tasks spawned on a Tokio runtime." `set.spawn(...)` spawns a task into it, and `join_next()` waits for the next one to finish. "The set is not ordered, and the tasks will be returned in the order they complete."

```console runnable
$ cat src/main.rs
use std::time::Duration;
use tokio::task::JoinSet;
use tokio::time::sleep;

#[tokio::main]
async fn main() {
    let mut set = JoinSet::new();
    for (name, ms) in [("slow", 300), ("fast", 100), ("middle", 200)] {
        set.spawn(async move {
            sleep(Duration::from_millis(ms)).await;
            name
        });
    }
    println!("{} tasks in the set", set.len());

    while let Some(res) = set.join_next().await {
        println!("finished: {}", res.unwrap());
    }
    println!("{} tasks in the set", set.len());
}
$ cargo run -q
3 tasks in the set
finished: fast
finished: middle
finished: slow
0 tasks in the set
```

- Spawned slow, fast, middle; finished fast, middle, slow.
- `join_next()` gives `Some(Ok(value))` for each task, `Some(Err(...))` for one that panicked or was aborted, and `None` once the set is empty. `len()` counts the tasks still in the set.

A `JoinHandle` dropped leaves its task running, as lesson 2 showed. A `JoinSet` dropped doesn't: "When the JoinSet is dropped, all tasks in the JoinSet are immediately aborted."

```console runnable
$ cat src/main.rs
use std::time::Duration;
use tokio::task::JoinSet;
use tokio::time::sleep;

#[tokio::main]
async fn main() {
    let handle = tokio::spawn(async {
        sleep(Duration::from_millis(100)).await;
        println!("spawned task: finished");
    });

    let mut set = JoinSet::new();
    set.spawn(async {
        sleep(Duration::from_millis(100)).await;
        println!("JoinSet task: finished");
    });

    drop(handle);
    drop(set);
    sleep(Duration::from_millis(300)).await;
    println!("main: 300ms later");
}
$ cargo run -q
spawned task: finished
main: 300ms later
```

- The spawned task finished, after its handle was dropped. The `JoinSet`'s task never printed: it was aborted when the set was dropped, in the middle of its sleep.
- `set.shutdown().await` does that on purpose: it "Aborts all tasks and waits for them to finish shutting down." `set.join_all().await` waits for every task, and gives their values in the order they finished.

## Waiting: TaskTracker

`tokio-util`'s `TaskTracker` is "A task tracker used for waiting until tasks exit." It has a `spawn` too, but no `join_next`: it keeps no values. `wait()` "Waits until this TaskTracker is both closed and empty." The topic's example, with four tasks:

```console runnable
$ cat src/main.rs
use std::time::Duration;
use tokio::time::sleep;
use tokio_util::task::TaskTracker;

#[tokio::main]
async fn main() {
    let tracker = TaskTracker::new();

    for i in 0..4 {
        tracker.spawn(some_operation(i));
    }

    // Once we spawned everything, we close the tracker.
    tracker.close();

    // Wait for everything to finish.
    tracker.wait().await;

    println!("This is printed after all of the tasks.");
}

async fn some_operation(i: u64) {
    sleep(Duration::from_millis(100 * i)).await;
    println!("Task {} shutting down.", i);
}
$ cargo run -q
Task 0 shutting down.
Task 1 shutting down.
Task 2 shutting down.
Task 3 shutting down.
This is printed after all of the tasks.
```

- Task `i` slept `100 * i` ms, so they finished in order. `wait()` returned after the last.
- `close()` "allows wait futures to complete. It does not prevent you from spawning new tasks." It means: no more tasks are coming, so empty means done.

Without `close()`:

```console runnable
$ grep -n 'close' src/main.rs
13:    // Once we spawned everything, we close the tracker.
14:    // tracker.close();
$ timeout 3 cargo run -q; echo "exit status: $?"
Task 0 shutting down.
Task 1 shutting down.
Task 2 shutting down.
Task 3 shutting down.
exit status: 124
```

- All four tasks finished, and `wait()` still didn't return: the tracker was empty but open, and an open tracker may yet get more tasks. `timeout` stopped it: exit status 124.

Which to use? "The JoinSet type has a lot more features than TaskTracker, so TaskTracker should only be used when one of its unique features is required." Two of them matter for a server, whose connections come and go for days:

- "A JoinSet keeps track of the return value of every inserted task." A tracker forgets a task once it exits, so a server that never calls `join_next` doesn't pile up the results of its finished connections.
- "Note that unlike JoinSet, dropping a TaskTracker does not abort the tasks."

## Draining a server

my-redis's server, with all three parts. In `~/lab/my-redis`, `tokio-util` first:

```console runnable
$ cargo add tokio-util@0.7.20 -F rt
    Updating crates.io index
      Adding tokio-util v0.7.20 to dependencies
             Features:
             + futures-util
             + rt
             - __docs_rs
             - codec
             - compat
             - full
             - futures-io
             - hashbrown
             - io
             - io-util
             - join-map
             - libc
             - net
             - slab
             - time
             - tracing
    Updating crates.io index
     Locking 3 packages to highest Rust 1.99.0 compatible versions
      Adding futures-macro v0.3.34
      Adding futures-sink v0.3.34
      Adding tokio-util v0.7.20
```

The server, in `src/bin/server.rs`:

```console runnable
$ cat src/bin/server.rs
use bytes::Bytes;
use mini_redis::Frame;
use my_redis::connection::Connection;
use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::net::{TcpListener, TcpStream};
use tokio::signal;
use tokio::time::timeout;
use tokio_util::sync::CancellationToken;
use tokio_util::task::TaskTracker;

type Db = Arc<Mutex<HashMap<String, Bytes>>>;

#[tokio::main]
async fn main() {
    let listener = TcpListener::bind("127.0.0.1:8080").await.unwrap();

    println!("Listening");

    let db = Arc::new(Mutex::new(HashMap::new()));
    // tells the connections to shut down
    let token = CancellationToken::new();
    // the connections' tasks, to wait for
    let tracker = TaskTracker::new();

    // one ctrl_c future for the whole loop: created once, and pinned
    let ctrl_c = signal::ctrl_c();
    tokio::pin!(ctrl_c);

    loop {
        tokio::select! {
            res = listener.accept() => {
                let (socket, _) = res.unwrap();
                // Clone the handle to the hash map, and the token.
                let db = db.clone();
                let token = token.clone();

                println!("Accepted");
                tracker.spawn(async move {
                    process(socket, db, token).await;
                });
            }
            _ = &mut ctrl_c => {
                println!("ctrl-c: {} connection(s) open", tracker.len());
                break;
            }
        }
    }

    // no new connections; tell the open ones to finish, and wait for them, 5 seconds at most
    drop(listener);
    token.cancel();
    tracker.close();
    if timeout(Duration::from_secs(5), tracker.wait()).await.is_err() {
        println!("gave up on {} connection(s)", tracker.len());
    }
    println!("bye");
}

async fn process(socket: TcpStream, db: Db, token: CancellationToken) {
    use mini_redis::Command::{self, Get, Set};

    // our Connection, from src/connection.rs, reads and writes the frames
    let mut connection = Connection::new(socket);

    loop {
        // the next frame, or the shutdown: read_frame is cancel safe, what it has read stays in its buffer
        let frame = tokio::select! {
            res = connection.read_frame() => match res.unwrap() {
                Some(frame) => frame,
                None => return,
            },
            _ = token.cancelled() => {
                println!("connection: shutting down");
                return;
            }
        };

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
$ cargo build -q --bin server
```

- **When:** `ctrl_c()` is created once, before the loop, and pinned, and every `select!` polls the same future: lesson 7's resumed operation. A new `ctrl_c()` each time round would register a new listener each time, and a SIGINT that came between one and the next would reach no listener.
- **Telling:** each connection's task gets a clone of the token. Its `select!` waits for the next frame and for `token.cancelled()`. `read_frame` is cancel safe: dropped, it loses nothing, since what it has read stays in the `Connection`'s buffer. A request that has arrived is answered before the loop looks at the token again.
- **Waiting:** connections are spawned on a `TaskTracker`. After the loop, main drops the listener, so no new connection is accepted; cancels the token; closes the tracker; and waits for it, 5 seconds at most. A connection that hasn't finished by then is dropped when main returns, and the runtime with it.

A script that starts the server; connects with `nc` and stays connected, sending nothing, as an idle client does; sets a key with `mini-redis-cli`; then sends the server a SIGINT:

```console runnable
$ cat ../drain.sh
# the server; a client that connects and stays; one that sets a key; then a Ctrl-C to the server
./target/debug/server & server=$!
until ss -ltn 'sport = :8080' | grep -q LISTEN; do sleep 0.1; done
sleep 5 | nc 127.0.0.1 8080 & idle=$!
mini-redis-cli --port 8080 set hello world
sleep 0.5
kill -INT $server
wait $server
echo "server exit status: $?"
wait $idle
echo "idle client exit status: $?"
$ bash ../drain.sh
Listening
Accepted
Accepted
OK
ctrl-c: 1 connection(s) open
connection: shutting down
bye
server exit status: 0
idle client exit status: 0
```

- Two `Accepted`: the idle `nc`, and `mini-redis-cli`, which got its `OK` and left.
- `ctrl-c: 1 connection(s) open`: `tracker.len()` counts the tasks still running. `mini-redis-cli`'s had ended with its connection; the idle one was still waiting for a frame.
- `connection: shutting down`: the idle connection's `select!` took the token's branch, and its task returned, closing the socket. `wait()` returned, and the server printed `bye` and exited with status 0.
- The idle client's `nc` ended too, with status 0: the server closed the connection.

## Check yourself

```quiz
id: exit-130
question: "A program that doesn't listen for Ctrl-C gets SIGINT. What exit status does the shell report?"
options:
  - text: "130: 128 plus SIGINT's number, 2"
    correct: true
  - text: "0: Ctrl-C is a normal way to stop"
    why: "That's the program with a `ctrl_c()` listener, which returned from main."
  - text: "124"
    why: "That's `timeout`'s own status when it stops a program, without `--preserve-status`."
explain: "`exit status: 130`, and `done` never printed."
```

```quiz
id: second-sigint
question: "A program's `ctrl_c()` has completed, and it's cleaning up. You press Ctrl-C again. What happens?"
options:
  - text: "Nothing: tokio's handler replaced the default for the whole process, and no listener is waiting"
    correct: true
  - text: "The program is killed, as without a listener"
    why: "The default is gone: `sent SIGINT again`, then `clean`, exit status 0."
  - text: "The cleanup's `ctrl_c()` completes again"
    why: "Nothing was waiting on a `ctrl_c()` then. A listener has to be registered before the signal comes."
explain: "tokio's handler \"replaces the default platform behavior when that signal is received, for the duration of the entire process.\""
```

```quiz
id: child-or-clone
question: "`child = parent.child_token()` and `clone = parent.clone()`. Which cancels `parent`?"
options:
  - text: "`clone.cancel()`"
    correct: true
  - text: "`child.cancel()`"
    why: "\"Unlike a cloned CancellationToken, cancelling a child token does not cancel the parent token.\""
  - text: "Both"
    why: "`child.cancel(): parent false, child true`."
explain: "A clone is the same token; a child follows its parent, one way."
```

```quiz
id: joinset-order
question: "Three tasks are spawned into a `JoinSet`: slow, fast, middle. In what order does `join_next` return them?"
options:
  - text: "fast, middle, slow: the order they finish"
    correct: true
  - text: "slow, fast, middle: the order they were spawned"
    why: "\"The set is not ordered, and the tasks will be returned in the order they complete.\""
  - text: "Any order: it's random"
    why: "It's the order they complete, which is set here by their sleeps."
explain: "`finished: fast`, `finished: middle`, `finished: slow`."
```

```quiz
id: dropped
question: "What happens to the tasks when a `JoinSet` is dropped, and when a `JoinHandle` is?"
options:
  - text: "The `JoinSet`'s tasks are aborted; the `JoinHandle`'s task keeps running"
    correct: true
  - text: "Both keep running"
    why: "The `JoinSet`'s task never printed."
  - text: "Both are aborted"
    why: "`spawned task: finished`, after its handle was dropped."
explain: "\"When the JoinSet is dropped, all tasks in the JoinSet are immediately aborted.\" A dropped `TaskTracker` doesn't abort its tasks either."
```

```quiz
id: tracker-close
question: "Every task in a `TaskTracker` has finished, and `tracker.wait().await` doesn't return. Why?"
options:
  - text: "The tracker wasn't closed: `wait` waits until it's both closed and empty"
    correct: true
  - text: "A finished task stays in the tracker until it's joined"
    why: "A tracker keeps no results: a task leaves it when it exits."
  - text: "`wait` only counts tasks spawned after it was called"
    why: "It counts every tracked task. Without `close()`, it waited with all four done, until `timeout` stopped it."
explain: "\"Waits until this TaskTracker is both closed and empty.\""
```

```quiz
id: tracker-len
question: "Two clients had connected, and the server printed `ctrl-c: 1 connection(s) open`. Why 1?"
options:
  - text: "`mini-redis-cli` had already left, and its task had ended: `len()` counts the tasks still running"
    correct: true
  - text: "The tracker counts the idle `nc` only because it sent nothing"
    why: "It counts running tasks. The idle client's was still waiting for a frame; the other had returned."
  - text: "`len()` misses the most recent connection"
    why: "Both were spawned on the tracker. One had finished."
explain: "A tracker forgets a task once it exits."
```

```quiz
id: pinned-ctrl-c
question: "Why does the server create `ctrl_c()` once, before the loop, and pin it, instead of writing `_ = signal::ctrl_c()` in the `select!`?"
options:
  - text: "One listener stays registered; a new `ctrl_c()` each time round would leave moments with none, and a SIGINT then would be missed"
    correct: true
  - text: "`ctrl_c()` can only be called once per program"
    why: "It can be called any number of times; each future registers its own listener when first polled."
  - text: "A `select!` branch can't call an `async fn`"
    why: "It can: `listener.accept()` is one."
explain: "\"The future will complete on the first received ctrl-c after the initial call to either Future::poll or .await.\""
```

```command
id: kill-int
question: "Send SIGINT, as Ctrl-C would, to the process with id 4242."
accept: ["kill -INT 4242"]
pattern: '^kill (-INT|-SIGINT|-2|-s INT|-s SIGINT|-s 2) 4242$'
placeholder: kill …
```

```command
id: add-tokio-util
question: "Add `tokio-util`, version 0.7.20, with its `rt` feature, to the package's dependencies."
accept: ["cargo add tokio-util@0.7.20 -F rt"]
pattern: '^cargo add tokio-util@0\.7\.20 (-F|--features)[ =]rt$'
placeholder: cargo add …
```

## Practice

```task
id: finish-the-job
title: Finish the job, then stop
goal: |
  `~/lab/finish-the-job` runs 10 jobs, one after the other, half a second each. Press Ctrl-C during job 3, and it dies in the middle of the job, with exit status 130:

  ```
  job 1: started
  job 1: done
  job 2: started
  job 2: done
  job 3: started
  ^C
  ```

  Make Ctrl-C stop it after the job in progress: that job runs to its end, then the program prints `stopping after job N` and exits with status 0. Ctrl-C during job 3 then gives:

  ```
  job 3: started
  ^C
  job 3: done
  stopping after job 3
  ```

  The check sends SIGINT 1.2 seconds in, during job 3.
hints:
  - "The package has `tokio-util`: a task that waits for `tokio::signal::ctrl_c()` can cancel a `CancellationToken`."
  - "Don't put the job in a `select!` with the token: that drops the job in the middle. Run each job to its end, and look at `token.is_cancelled()` between jobs."
folder: /home/learner/lab/finish-the-job
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/finish-the-job/Cargo.toml ]; then
    pkg /home/learner/lab/finish-the-job 'tokio-util = "0.7.20"'
    cat > /home/learner/lab/finish-the-job/src/main.rs <<'RS'
  use std::time::Duration;
  use tokio::time::sleep;

  /// One job: half a second's work.
  async fn job(n: u32) {
      println!("job {n}: started");
      sleep(Duration::from_millis(500)).await;
      println!("job {n}: done");
  }

  #[tokio::main]
  async fn main() {
      for n in 1..=10 {
          job(n).await;
      }
      println!("all 10 jobs done");
  }
  RS
  fi
checks:
  - name: a Ctrl-C during job 3 lets it finish, then stops
    run: |
      cd /home/learner/lab/finish-the-job || exit 1
      cargo build -q 2>/var/cache/sy-grade/finish-the-job.err || { grep -m 1 -E '^error' /var/cache/sy-grade/finish-the-job.err; exit 0; }
      # SIGINT 1.2s in, as a Ctrl-C; SIGKILL 5s later if it still runs. The job numbers depend on timing:
      # what counts is that the last job started is the last done, and the last line says so
      out=$(timeout --preserve-status -s INT -k 5 1.2 ./target/debug/finish-the-job 2>&1)
      echo "exit status: $?"
      started=$(printf '%s\n' "$out" | sed -n 's/^job \([0-9]*\): started$/\1/p' | tail -n 1)
      done=$(printf '%s\n' "$out" | sed -n 's/^job \([0-9]*\): done$/\1/p' | tail -n 1)
      last=$(printf '%s\n' "$out" | tail -n 1)
      if [ -n "$done" ] && [ "$started" = "$done" ] && [ "$last" = "stopping after job $done" ] && [ "$done" -lt 10 ]; then
        echo "the job in progress finished, then it stopped"
      else
        printf '%s\n' "$out" | tail -n 2
      fi
    expect: |
      exit status: 0
      the job in progress finished, then it stopped
    timeout: 300
solution: |
  cd /home/learner/lab/finish-the-job
  python3 - <<'PY'
  p = "src/main.rs"; t = open(p).read()
  t = t.replace("""use tokio::time::sleep;
  """, """use tokio::time::sleep;
  use tokio_util::sync::CancellationToken;
  """)
  t = t.replace("""    for n in 1..=10 {
          job(n).await;
      }""", """    // cancelled on ctrl-c, by a task that waits for it
      let token = CancellationToken::new();
      let on_ctrl_c = token.clone();
      tokio::spawn(async move {
          tokio::signal::ctrl_c().await.unwrap();
          on_ctrl_c.cancel();
      });

      for n in 1..=10 {
          // the job runs to its end; the token is looked at between jobs
          job(n).await;
          if token.is_cancelled() {
              println!("stopping after job {n}");
              return;
          }
      }""")
  open(p, "w").write(t)
  PY
  cargo build
```

```task
id: save-on-cancel
title: Wait for every worker to save
goal: |
  `~/lab/save-on-cancel` has `run`, in `src/lib.rs`: it starts a worker for each period it's given, and each worker does a job every period until a `CancellationToken` is cancelled; then it saves its count, which takes 100ms. `run` should return what every worker saved. But it returns as soon as the token is cancelled, before any worker has saved. `cargo run` cancels 1.1 seconds in, and prints:

  ```
  0 saved
  ```

  Make `run` wait until every worker has stopped. `cargo run` then prints:

  ```
  3 saved
  worker 1: 5 jobs
  worker 2: 3 jobs
  worker 3: 2 jobs
  ```

  The check leaves the counts out, since they depend on timing; a test checks them, and when `run` returns, in paused time.
hints:
  - "The package has `tokio-util` with `rt`: spawn the workers on a `TaskTracker`."
  - "`tracker.wait()` returns once the tracker is closed and empty: `close()` it after spawning."
folder: /home/learner/lab/save-on-cancel
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/save-on-cancel/Cargo.toml ]; then
    pkg /home/learner/lab/save-on-cancel 'tokio-util = { version = "0.7.20", features = ["rt"] }'
    cat > /home/learner/lab/save-on-cancel/src/lib.rs <<'RS'
  use std::sync::{Arc, Mutex};
  use std::time::Duration;
  use tokio::time::sleep;
  use tokio_util::sync::CancellationToken;

  /// One worker: a job every `every`, until the token is cancelled; then it saves its count to `saved`.
  async fn worker(id: usize, every: Duration, token: CancellationToken, saved: Arc<Mutex<Vec<String>>>) {
      let mut jobs = 0;
      loop {
          tokio::select! {
              _ = token.cancelled() => break,
              _ = sleep(every) => jobs += 1,
          }
      }
      // saving takes a moment, like a write to disk
      sleep(Duration::from_millis(100)).await;
      saved.lock().unwrap().push(format!("worker {id}: {jobs} jobs"));
  }

  /// Runs a worker for each period in `periods` until `token` is cancelled, and returns what the workers
  /// saved, sorted.
  pub async fn run(periods: &[u64], token: CancellationToken) -> Vec<String> {
      let saved = Arc::new(Mutex::new(Vec::new()));
      for (i, &ms) in periods.iter().enumerate() {
          tokio::spawn(worker(i + 1, Duration::from_millis(ms), token.clone(), saved.clone()));
      }

      // returns once the token is cancelled, before the workers have saved
      token.cancelled().await;

      let mut saved = saved.lock().unwrap().clone();
      saved.sort();
      saved
  }
  RS
    cat > /home/learner/lab/save-on-cancel/src/main.rs <<'RS'
  use save_on_cancel::run;
  use std::time::Duration;
  use tokio::time::sleep;
  use tokio_util::sync::CancellationToken;

  #[tokio::main]
  async fn main() {
      let token = CancellationToken::new();

      // cancels 1.1 seconds in
      let cancel = token.clone();
      tokio::spawn(async move {
          sleep(Duration::from_millis(1100)).await;
          cancel.cancel();
      });

      let saved = run(&[200, 300, 500], token).await;
      println!("{} saved", saved.len());
      for line in saved {
          println!("{line}");
      }
  }
  RS
  fi
checks:
  - name: cargo run prints what each worker saved
    run: |
      # the counts depend on real time: the test checks them in paused time
      cd /home/learner/lab/save-on-cancel || exit 1
      cargo build -q 2>/var/cache/sy-grade/save-on-cancel.err || { grep -m 1 -E '^error' /var/cache/sy-grade/save-on-cancel.err; exit 0; }
      out=$(timeout 10 ./target/debug/save-on-cancel 2>&1)
      s=$?
      printf '%s\n' "$out" | sed -E 's/: [0-9]+ jobs$//'
      [ $s -ne 124 ] || echo "it didn't finish within 10s"
    expect: |
      3 saved
      worker 1
      worker 2
      worker 3
    timeout: 300
  - name: every worker saves before run returns, in paused time
    run: |
      d=/var/cache/sy-grade/save-on-cancel
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/save-on-cancel/src /home/learner/lab/save-on-cancel/Cargo.toml $d/ && cd $d || exit 1
      printf '\n[dev-dependencies]\ntokio = { version = "1.53.3", features = ["full", "test-util"] }\n' >> Cargo.toml
      mkdir -p tests && cat > tests/saved.rs <<'RS'
      use save_on_cancel::run;
      use std::time::Duration;
      use tokio::time::{Instant, sleep, timeout};
      use tokio_util::sync::CancellationToken;

      // runs the workers, cancels at ms: what run returned, and when
      async fn cancel_at(periods: &[u64], ms: u64) -> (Vec<String>, Duration) {
          let token = CancellationToken::new();
          let cancel = token.clone();
          tokio::spawn(async move {
              sleep(Duration::from_millis(ms)).await;
              cancel.cancel();
          });
          let start = Instant::now();
          let saved = timeout(Duration::from_secs(600), run(periods, token)).await.expect("run never returned");
          (saved, start.elapsed())
      }

      #[tokio::test(start_paused = true)]
      async fn every_worker_saves_before_run_returns() {
          let ms = Duration::from_millis;
          let saved = |lines: &[&str]| lines.iter().map(|line| line.to_string()).collect::<Vec<_>>();
          assert_eq!(
              cancel_at(&[200, 300, 500], 1100).await,
              (saved(&["worker 1: 5 jobs", "worker 2: 3 jobs", "worker 3: 2 jobs"]), ms(1200))
          );
          assert_eq!(cancel_at(&[1000], 0).await, (saved(&["worker 1: 0 jobs"]), ms(100)));
      }
      RS
      if timeout 100 cargo test -q --test saved >/dev/null 2>&1; then echo "every worker saved before run returned"; else echo "the test fails"; fi
    expect: "every worker saved before run returned"
    timeout: 300
solution: |
  cd /home/learner/lab/save-on-cancel
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("""use tokio_util::sync::CancellationToken;
  """, """use tokio_util::sync::CancellationToken;
  use tokio_util::task::TaskTracker;
  """)
  t = t.replace("""    for (i, &ms) in periods.iter().enumerate() {
          tokio::spawn(worker(i + 1, Duration::from_millis(ms), token.clone(), saved.clone()));
      }

      // returns once the token is cancelled, before the workers have saved
      token.cancelled().await;
  """, """    let tracker = TaskTracker::new();
      for (i, &ms) in periods.iter().enumerate() {
          tracker.spawn(worker(i + 1, Duration::from_millis(ms), token.clone(), saved.clone()));
      }

      // no more workers are coming; each one stops when the token is cancelled, after saving
      tracker.close();
      tracker.wait().await;
  """)
  open(p, "w").write(t)
  PY
  cargo run
```

```task
id: drain-within
title: Drain with a deadline
goal: |
  `~/lab/drain-within` has `drain`, in `src/lib.rs`: it should wait up to `limit` for the tasks in a `JoinSet`, and return the names they finished with, in the order they finished, and how many were still running at the limit, which it aborts. But it waits for every task, however long that takes. `cargo run` gives it a task that finishes in 1 second, one in 2, and one that never finishes, with a limit of 3 seconds: it never returns.

  Make it stop waiting at the limit, and abort the tasks still running. `cargo run` then prints:

  ```
  finished: ["fast", "slow"]
  aborted: 1, after 3s
  ```

  A test also checks it returns as soon as every task has finished, and that the aborted ones don't run on.
hints:
  - "`join_next()` in a loop, under a `timeout(limit, ...)` or in a `select!` with a `sleep(limit)`."
  - "After the limit, `set.len()` counts the tasks still in the set, and `set.shutdown().await` aborts them and waits until they have stopped."
folder: /home/learner/lab/drain-within
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/drain-within/Cargo.toml ]; then
    pkg /home/learner/lab/drain-within
    cat > /home/learner/lab/drain-within/src/lib.rs <<'RS'
  use std::time::Duration;
  use tokio::task::JoinSet;

  /// Waits up to `limit` for the tasks in `set`, and returns the names they finished with, in the order they
  /// finished, and how many were still running at the limit, which it aborts.
  pub async fn drain(set: JoinSet<String>, limit: Duration) -> (Vec<String>, usize) {
      // waits for every task, however long that takes
      let _ = limit;
      (set.join_all().await, 0)
  }
  RS
    cat > /home/learner/lab/drain-within/src/main.rs <<'RS'
  use drain_within::drain;
  use std::time::Duration;
  use tokio::task::JoinSet;
  use tokio::time::{Instant, sleep};

  #[tokio::main]
  async fn main() {
      let mut set = JoinSet::new();
      for (name, secs) in [("slow", 2), ("fast", 1)] {
          set.spawn(async move {
              sleep(Duration::from_secs(secs)).await;
              name.to_string()
          });
      }
      // a task that never finishes
      set.spawn(std::future::pending());

      let start = Instant::now();
      let (finished, aborted) = drain(set, Duration::from_secs(3)).await;
      println!("finished: {finished:?}");
      println!("aborted: {aborted}, after {}s", start.elapsed().as_secs());
  }
  RS
  fi
checks:
  - name: cargo run gives up on the stuck task at 3s
    run: |
      cd /home/learner/lab/drain-within || exit 1
      cargo build -q 2>/var/cache/sy-grade/drain-within.err || { grep -m 1 -E '^error' /var/cache/sy-grade/drain-within.err; exit 0; }
      timeout 10 ./target/debug/drain-within 2>&1
      [ $? -ne 124 ] || echo "it didn't finish within 10s"
    expect: |
      finished: ["fast", "slow"]
      aborted: 1, after 3s
    timeout: 300
  - name: the limit, an early end, and no task left running, in paused time
    run: |
      d=/var/cache/sy-grade/drain-within
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/drain-within/src /home/learner/lab/drain-within/Cargo.toml $d/ && cd $d || exit 1
      printf '\n[dev-dependencies]\ntokio = { version = "1.53.3", features = ["full", "test-util"] }\n' >> Cargo.toml
      mkdir -p tests && cat > tests/drain.rs <<'RS'
      use drain_within::drain;
      use std::sync::Arc;
      use std::sync::atomic::{AtomicBool, Ordering};
      use std::time::Duration;
      use tokio::task::JoinSet;
      use tokio::time::{Instant, sleep, timeout};

      fn named(set: &mut JoinSet<String>, name: &'static str, secs: u64) {
          set.spawn(async move {
              sleep(Duration::from_secs(secs)).await;
              name.to_string()
          });
      }

      // drains set with a limit of limit seconds: what it returned, and when
      async fn timed(set: JoinSet<String>, limit: u64) -> (Vec<String>, usize, Duration) {
          let start = Instant::now();
          let drained = timeout(Duration::from_secs(600), drain(set, Duration::from_secs(limit)));
          let (finished, aborted) = drained.await.expect("drain never returned");
          (finished, aborted, start.elapsed())
      }

      #[tokio::test(start_paused = true)]
      async fn drains_within_the_limit() {
          let secs = Duration::from_secs;

          // one that never finishes: given up on at the limit
          let mut set = JoinSet::new();
          named(&mut set, "slow", 2);
          named(&mut set, "fast", 1);
          set.spawn(std::future::pending());
          assert_eq!(timed(set, 3).await, (vec!["fast".to_string(), "slow".to_string()], 1, secs(3)));

          // all done before the limit: it returns when the last one is
          let mut set = JoinSet::new();
          named(&mut set, "a", 1);
          named(&mut set, "b", 2);
          assert_eq!(timed(set, 10).await, (vec!["a".to_string(), "b".to_string()], 0, secs(2)));

          // the ones still running at the limit are aborted, not left to run on
          let ran_on = Arc::new(AtomicBool::new(false));
          let flag = ran_on.clone();
          let mut set = JoinSet::new();
          set.spawn(async move {
              sleep(Duration::from_secs(5)).await;
              flag.store(true, Ordering::SeqCst);
              "late".to_string()
          });
          assert_eq!(timed(set, 1).await, (vec![], 1, secs(1)));
          sleep(Duration::from_secs(10)).await;
          assert!(!ran_on.load(Ordering::SeqCst), "a task ran on after drain returned");
      }
      RS
      if timeout 100 cargo test -q --test drain >/dev/null 2>&1; then echo "drained within the limit"; else echo "the test fails"; fi
    expect: "drained within the limit"
    timeout: 300
solution: |
  cd /home/learner/lab/drain-within
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("""use tokio::task::JoinSet;
  """, """use tokio::task::JoinSet;
  use tokio::time::timeout;
  """)
  t = t.replace("""pub async fn drain(set: JoinSet<String>, limit: Duration) -> (Vec<String>, usize) {
      // waits for every task, however long that takes
      let _ = limit;
      (set.join_all().await, 0)
  }""", """pub async fn drain(mut set: JoinSet<String>, limit: Duration) -> (Vec<String>, usize) {
      let mut finished = Vec::new();
      // the tasks as they finish, until the set is empty or the limit comes
      let _ = timeout(limit, async {
          while let Some(res) = set.join_next().await {
              if let Ok(name) = res {
                  finished.push(name);
              }
          }
      })
      .await;

      // the rest are still running: abort them, and wait until they have stopped
      let aborted = set.len();
      set.shutdown().await;
      (finished, aborted)
  }""")
  open(p, "w").write(t)
  PY
  cargo run
```
