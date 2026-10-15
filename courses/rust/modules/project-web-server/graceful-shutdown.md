---
id: graceful-shutdown
title: "Graceful shutdown"
summary: "The pool of the last lesson never stops: its workers loop forever, and Ctrl-C cuts a request off mid-answer. This lesson gives `ThreadPool` a `Drop` that joins every worker, the way the Book does, through each error on the way: `E0507` for `join` on a borrowed handle, `drain(..)` to move the workers out, a `drop` that waits forever, and workers that panic on a closed channel. Then the server serves two requests and ends, and a request still running gets its answer first. Last, the order things are dropped in: the listener outlives the pool, and a connection that comes during the shutdown waits and is reset."
minutes: 45
objectives:
  - "Explain what Ctrl-C does to the requests a server is answering"
  - "Implement `Drop` for `ThreadPool` that joins every worker, moving each out with `Vec::drain`"
  - "Close the channel by dropping the `Sender` through `Option::take`, and end each worker's loop on `recv`'s `Err`"
  - "Read why a `drop` that joins threads hangs or panics, from the server's output"
  - "Explain the order local variables are dropped in, and what it does to a connection during the shutdown"
sources:
  - title: "The Rust Programming Language, Graceful Shutdown and Cleanup"
    url: https://doc.rust-lang.org/book/ch21-03-graceful-shutdown-and-cleanup.html
  - title: "std, Trait std::ops::Drop"
    url: https://doc.rust-lang.org/std/ops/trait.Drop.html
  - title: "std, Struct std::thread::JoinHandle"
    url: https://doc.rust-lang.org/std/thread/struct.JoinHandle.html
  - title: "std, Struct std::sync::mpsc::Receiver"
    url: https://doc.rust-lang.org/std/sync/mpsc/struct.Receiver.html
  - title: "std, Enum std::option::Option"
    url: https://doc.rust-lang.org/std/option/enum.Option.html
resources:
  - title: "std, Vec::drain"
    url: https://doc.rust-lang.org/std/vec/struct.Vec.html#method.drain
    kind: reference
    note: "Removes a range of elements and gives them back by value, as an iterator; `..` is every element."
  - title: "The Rust Reference, Destructors"
    url: https://doc.rust-lang.org/reference/destructors.html
    kind: reference
    note: "When each value is dropped: locals in reverse order of declaration, a struct's fields in declaration order."
  - title: "signal(7)"
    url: https://man7.org/linux/man-pages/man7/signal.7.html
    kind: reference
    note: "SIGINT, the signal Ctrl-C sends, and its default action: terminate the process."
---

## Ctrl-C

The pool of the last lesson runs until something stops it, and so far that's Ctrl-C. The terminal sends the process `SIGINT`, whose default action ends it at once, every thread with it. The Book: "When we use the less elegant ctrl-C method to halt the main thread, all other threads are stopped immediately as well, even if they're in the middle of serving a request."

`kill -INT` sends the same signal. Here it goes to the server a second into a `/sleep`; `pgrep -x hello` gives the server's pid:

```console runnable
$ curl -sS -o /dev/null -w '/sleep: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/sleep & sleep 1; kill -INT $(pgrep -x hello); wait
curl: (52) Empty reply from server
/sleep: 000 after 1.004423s
$ pgrep -c -x hello
0
```

- `(52) Empty reply from server`, after 1 second: the worker was in its `thread::sleep` when the process ended, and the connection closed with no answer. `%{http_code}` is `000`: no status line came.
- `pgrep -c -x hello` counts the processes named `hello`: 0, the server is gone.

```console runnable
$ cargo run
…
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/hello`
Worker 1 got a job; executing.
```

- The server's last words are the job's start. Nothing ran after the signal: no message, no cleanup.

The plan, in the Book's words: "we'll implement the Drop trait to call join on each of the threads in the pool so that they can finish the requests they're working on before closing. Then, we'll implement a way to tell the threads they should stop accepting new requests and shut down."

## `Drop` for `ThreadPool`

When the pool is dropped, it should wait for its threads: `join` each `JoinHandle`. Listing 21-22:

```console runnable
$ sed -n '/^impl Drop/,/^}/p' src/lib.rs
impl Drop for ThreadPool {
    fn drop(&mut self) {
        for worker in &mut self.workers {
            println!("Shutting down worker {}", worker.id);

            worker.thread.join().unwrap();
        }
    }
}
$ cargo check
error[E0507]: cannot move out of `worker.thread` which is behind a mutable reference
   --> src/lib.rs:52:13
    |
 52 |             worker.thread.join().unwrap();
    |             ^^^^^^^^^^^^^ ------ `worker.thread` moved due to this method call
    |             |
    |             move occurs because `worker.thread` has type `JoinHandle<()>`, which does not implement the `Copy` trait
    |
note: `std::thread::JoinHandle::<T>::join` takes ownership of the receiver `self`, which moves `worker.thread`
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/thread/join_handle.rs:149:17
    |
149 |     pub fn join(self) -> Result<T> {
    |                 ^^^^

For more information about this error, try `rustc --explain E0507`.
error: could not compile `hello` (lib) due to 1 previous error
```

- `E0507`, ``cannot move out of `worker.thread` which is behind a mutable reference``. `drop` gets `&mut self`, so the loop over `&mut self.workers` gives `&mut Worker`s: borrows.
- The note shows why: `pub fn join(self) -> Result<T>`. `join` takes the `JoinHandle` by value, and a value can't be moved out of something only borrowed: the `Worker` would be left without its `thread`.

The Book weighs two ways out. A `Worker` could hold `Option<thread::JoinHandle<()>>`, and `take()` would move the handle out and leave `None`; but then every use of `worker.thread` would have to deal with an `Option` that's only ever `None` while dropping. "In this case, a better alternative exists: the Vec::drain method. It accepts a range parameter to specify which items to remove from the vector and returns an iterator of those items. Passing the .. range syntax will remove every value from the vector."

```console runnable
$ sed -n '/^impl Drop/,/^}/p' src/lib.rs
impl Drop for ThreadPool {
    fn drop(&mut self) {
        for worker in self.workers.drain(..) {
            println!("Shutting down worker {}", worker.id);

            worker.thread.join().unwrap();
        }
    }
}
$ cargo check
    Checking hello v0.1.0 (/home/learner/lab/hello)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
```

- `self.workers.drain(..)` takes each `Worker` out of the vector by value, so `worker.thread.join()` can consume its handle. The vector is left empty.
- No warnings at all now: `drop` reads `workers`, `id` and `thread`, the fields nothing read before.
- `join().unwrap()` panics if the thread panicked. The Book: "because drop can be called when panicking, the unwrap could also panic and cause a double panic, which immediately crashes the program and ends any cleanup in progress." Practice handles it.

## Two requests, then the end

A server that runs until Ctrl-C never reaches the end of `main`, where `pool` would be dropped. To see the shutdown, Listing 21-25 serves two connections and returns:

```console runnable
$ sed -n '/^fn main/,/^}/p' src/main.rs
fn main() {
    let listener = TcpListener::bind("127.0.0.1:8080").unwrap();
    let pool = ThreadPool::new(4);

    for stream in listener.incoming().take(2) {
        let stream = stream.unwrap();

        pool.execute(|| {
            handle_connection(stream);
        });
    }

    println!("Shutting down.");
}
$ cargo build -q
```

- `take(2)`: "The take method is defined in the Iterator trait and limits the iteration to the first two items at most." After the second connection the `for` loop ends.
- "The ThreadPool will go out of scope at the end of main, and the drop implementation will run."

Two requests, then a look 3 seconds later. `ls /proc/<pid>/task | wc -l` counts the server's threads:

```console runnable
$ for i in 1 2; do curl -sS -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080/; done
200
200
$ sleep 3; pgrep -c -x hello; ls /proc/$(pgrep -x hello)/task | wc -l
1
5
```

- The two pages came, and 3 seconds later the server is still there, with all 5 threads.

```console runnable
$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/hello`
Worker 0 got a job; executing.
Shutting down.
Shutting down worker 0
Worker 3 got a job; executing.
```

- `Shutting down.`: the loop ended. `Shutting down worker 0`: `drop` began to join worker 0, and never got further.
- `Worker 3 got a job`: the second request's job, sent before the loop ended, ran after.

"At the moment, we call join, but that won't shut down the threads, because they loop forever looking for jobs. If we try to drop our ThreadPool with our current implementation of drop, the main thread will block forever, waiting for the first thread to finish." Worker 0 waits in `recv` for a job that never comes, and `recv` keeps waiting while a `Sender` exists: the pool's own, in the pool being dropped.

## Closing the channel

The workers need to learn that no more jobs will come. `recv`'s documentation: "If the corresponding Sender has disconnected, or it disconnects while this call is blocking, this call will wake up and return Err to indicate that no more messages can ever be received on this channel. However, since channels are buffered, messages sent before the disconnect will still be properly received."

So `drop` must drop the `Sender` before it joins. A field can't be moved out of `&mut self` either, and this time the Book uses the `Option`: "Unlike with the thread, here we do need to use an Option to be able to move sender out of ThreadPool with Option::take." Listing 21-23:

```console runnable
$ sed -n '/^pub struct ThreadPool/,/^}/p; /^        ThreadPool {/,/^        }/p; /pub fn execute/,/^    }/p; /^impl Drop/,/^}/p' src/lib.rs
pub struct ThreadPool {
    workers: Vec<Worker>,
    sender: Option<mpsc::Sender<Job>>,
}
        ThreadPool {
            workers,
            sender: Some(sender),
        }
    pub fn execute<F>(&self, f: F)
    where
        F: FnOnce() + Send + 'static,
    {
        let job = Box::new(f);

        self.sender.as_ref().unwrap().send(job).unwrap();
    }
impl Drop for ThreadPool {
    fn drop(&mut self) {
        drop(self.sender.take());

        for worker in self.workers.drain(..) {
            println!("Shutting down worker {}", worker.id);

            worker.thread.join().unwrap();
        }
    }
}
$ cargo build -q
```

- `sender: Option<mpsc::Sender<Job>>`, set to `Some(sender)` in `new`.
- `execute` borrows it: `as_ref()` turns `&Option<Sender>` into `Option<&Sender>`, and `unwrap()` gives the `&Sender`. It's `None` only inside `drop`.
- `drop(self.sender.take())`: `take()` moves the `Sender` out and leaves `None`; `drop` drops it. It's the only `Sender`, so the channel is closed.

The Book changes the worker's loop in the same step. Run it first with the loop as it is, `recv().unwrap()`:

```console runnable
$ for i in 1 2; do curl -sS -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080/; done
200
200
$ pgrep -c -x hello
0
```

- The server ended by itself this time: `pgrep` counts 0.

```console runnable
$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/hello`
Worker 0 got a job; executing.
Shutting down.
Shutting down worker 0
Worker 1 got a job; executing.

thread '<unnamed>' (501732) panicked at src/lib.rs:71:59:
called `Result::unwrap()` on an `Err` value: RecvError
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace

thread '<unnamed>' (501733) panicked at src/lib.rs:71:43:
called `Result::unwrap()` on an `Err` value: PoisonError { .. }

thread '<unnamed>' (501730) panicked at src/lib.rs:71:43:
called `Result::unwrap()` on an `Err` value: PoisonError { .. }

thread '<unnamed>' (501731) panicked at src/lib.rs:71:43:
called `Result::unwrap()` on an `Err` value: PoisonError { .. }

thread 'main' (501721) panicked at src/lib.rs:57:34:
called `Result::unwrap()` on an `Err` value: Any { .. }
```

- `RecvError`, at `src/lib.rs:71:59`: the closed channel woke one worker, and `recv().unwrap()` panicked on the `Err`.
- `PoisonError`, three times, at `71:43`: the other three panicked in `lock().unwrap()`. The first worker panicked while it held the lock: the guard is a temporary of the `let` statement, still alive when `recv()`'s `unwrap()` runs. And "a mutex becomes poisoned if it recognizes that the thread holding it has panicked": every `lock()` after that returns `Err`.
- `thread 'main' panicked at src/lib.rs:57:34`, `Any { .. }`: `drop`'s `join().unwrap()`. "If the associated thread panics, Err is returned with the parameter given to panic!": what a thread panicked with, a `Box<dyn Any + Send>`, which `Debug` prints as `Any { .. }`. A panic on the main thread ends the program, with exit status 101, as the last lesson's `assert!` did.

## Ending the loop on `Err`

"Dropping sender closes the channel, which indicates no more messages will be sent. When that happens, all the calls to recv that the Worker instances do in the infinite loop will return an error." Listing 21-24 makes that the end of the loop:

```console runnable
$ sed -n '/^impl Worker/,$p' src/lib.rs
impl Worker {
    fn new(id: usize, receiver: Arc<Mutex<mpsc::Receiver<Job>>>) -> Worker {
        let thread = thread::spawn(move || {
            loop {
                let message = receiver.lock().unwrap().recv();

                match message {
                    Ok(job) => {
                        println!("Worker {id} got a job; executing.");

                        job();
                    }
                    Err(_) => {
                        println!("Worker {id} disconnected; shutting down.");
                        break;
                    }
                }
            }
        });

        Worker { id, thread }
    }
}
$ cargo build
   Compiling hello v0.1.0 (/home/learner/lab/hello)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.15s
```

- `let message = …recv();` keeps the `Result`, and the guard is dropped at the end of the statement, as before.
- `Ok(job)`: run it. `Err(_)`: the channel is closed; print and `break`, which ends the closure and the thread.
- No warnings.

Three requests, half a second apart:

```console runnable
$ for i in 1 2 3; do curl -sS -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080/; sleep 0.5; done
200
200
curl: (7) Failed to connect to 127.0.0.1 port 8080 after 0 ms: Could not connect to server
000
$ pgrep -c -x hello
0
```

- Two pages, and the third: `(7) Failed to connect`. The server served two and ended: nothing listens on 8080.

```console runnable
$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/hello`
Worker 0 got a job; executing.
Shutting down.
Shutting down worker 0
Worker 0 got a job; executing.
Worker 2 disconnected; shutting down.
Worker 1 disconnected; shutting down.
Worker 0 disconnected; shutting down.
Shutting down worker 1
Shutting down worker 2
Shutting down worker 3
Worker 3 disconnected; shutting down.
```

- `Shutting down.`, then `Shutting down worker 0`: `drop` dropped the `Sender` and began to join worker 0.
- Worker 0 got the second job after that, and ran it: "messages sent before the disconnect will still be properly received". Then every worker found the channel closed, printed, and ended, and the joins came back one by one.
- The order changes from run to run. Here `Worker 3 disconnected` came after `Shutting down worker 3`: `drop` prints that line before it calls `join`, and worker 3 printed its own while `join` waited.

## A request still running

Ctrl-C cut a `/sleep` off after one second. Now `/sleep`, `/` a second later, which is the second connection and ends the loop, and right after it a third request, with a look at the listening socket half a second later:

```console runnable
$ curl -sS -o /dev/null -w '/sleep: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/sleep & sleep 1; curl -sS -o /dev/null -w '/: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/; curl -sS -o /dev/null -w 'third: %{http_code} after %{time_total}s\n' http://127.0.0.1:8080/ & sleep 0.5; ss -ltn 'sport = :8080'; wait
/: 200 after 0.000419s
State  Recv-Q Send-Q Local Address:Port Peer Address:Port
LISTEN 1      128        127.0.0.1:8080      0.0.0.0:*   
curl: (56) Recv failure: Connection reset by peer
/sleep: 200 after 5.007773s
third: 000 after 3.991700s
```

- `/sleep: 200 after 5.007773s`: the request that was running got its answer. `drop` waited for its worker: that's the graceful part.
- The third request was reset, after 3.99 seconds: `(56) Recv failure: Connection reset by peer`.
- `ss -ltn` lists the listening TCP sockets, numerically. 8080 was still `LISTEN` during the shutdown, with a `Recv-Q` of 1. For a listening socket, `Recv-Q` counts the connections the kernel has completed that wait for `accept`, and `Send-Q` is how many can wait. The third request connected, sent its request, and waited, but nothing would ever call `accept` again.

```console runnable
$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/hello`
Worker 0 got a job; executing.
Shutting down.
Shutting down worker 0
Worker 1 got a job; executing.
Worker 2 disconnected; shutting down.
Worker 3 disconnected; shutting down.
Worker 1 disconnected; shutting down.
Worker 0 disconnected; shutting down.
Shutting down worker 1
Shutting down worker 2
Shutting down worker 3
```

The socket stayed open because of the order `main`'s variables are dropped in. "Unlike for structs, local variables are dropped in reverse order": `listener` was declared first and `pool` second, so `pool` is dropped first, and its `drop` waits for the workers, 4 seconds here. Only then is `listener` dropped, and the socket closed, with a connection still in it: the kernel resets it.

The server serves no more requests after the second, but for those 4 seconds new clients can't tell. Practice makes it stop listening first.

## Check yourself

```quiz
id: ctrl-c-mid-request
question: "The pool server is a second into a `/sleep` when it gets `SIGINT`, from Ctrl-C. What does the client get?"
options:
  - text: "No answer: the process ends at once, and the connection closes"
    correct: true
  - text: "The page, 4 seconds later: the worker finishes first"
    why: "`SIGINT`'s default action ends the process, every thread with it. curl got `(52) Empty reply from server` after 1 second."
  - text: "A 500 error"
    why: "Nothing in the server runs after the signal; nothing writes a status line. `%{http_code}` was `000`."
explain: "That's why the Book wants a `Drop` that joins the workers: requests that are running finish first."
```

```quiz
id: e0507-join
question: "Why does `for worker in &mut self.workers { worker.thread.join().unwrap(); }` fail with `E0507`?"
options:
  - text: "`join` takes the `JoinHandle` by value, and the loop only borrows each `Worker`"
    correct: true
  - text: "`drop` can't call methods that might panic"
    why: "It can; the Book warns that it may cause a double panic, but that compiles."
  - text: "`JoinHandle` isn't `Send`"
    why: "The error is a move out of a borrow: ``cannot move out of `worker.thread` which is behind a mutable reference``."
explain: "`self.workers.drain(..)` gives each `Worker` by value, so `join` can consume its handle."
```

```quiz
id: drop-hangs
question: "`drop` joins every worker, and the workers loop on `recv().unwrap()`. After two requests, `main` ends. What happens?"
options:
  - text: "It hangs: `join` waits for worker 0, which waits in `recv` while the pool's `Sender` exists"
    correct: true
  - text: "The program ends: dropping the pool drops the `Sender` first"
    why: "A struct's fields are dropped after its `drop` method returns, and this `drop` never returns."
  - text: "The workers panic"
    why: "Only once the channel is closed. Before Listing 21-23, the `Sender` lives as long as the pool."
explain: "3 seconds later the server still had its 5 threads, and the log stopped at `Shutting down worker 0`."
```

```quiz
id: sender-take
question: "What does `drop(self.sender.take());` do?"
options:
  - text: "Moves the `Sender` out of its `Option`, leaving `None`, and drops it, which closes the channel"
    correct: true
  - text: "Takes one job out of the channel"
    why: "`take` is `Option::take`: it empties the `Option`. The channel isn't touched until the `Sender` is dropped."
  - text: "Nothing: a field is dropped only with its struct"
    why: "`take()` moves the value out of the field; `drop` then drops it at once."
explain: "A field can't be moved out of `&mut self`; `Option::take` swaps `None` in for it."
```

```quiz
id: buffered-after-close
question: "The `Sender` is dropped while one job is still in the channel. What does a worker's `recv` return next?"
options:
  - text: "`Ok` with that job, then `Err` on the call after"
    correct: true
  - text: "`Err` at once: the channel is closed"
    why: "\"messages sent before the disconnect will still be properly received.\""
  - text: "It blocks until another job is sent"
    why: "No `Sender` is left, so no job can come: `recv` returns `Err` once the channel is empty."
explain: "In the run above, worker 0 got the second job after `drop` had dropped the `Sender`."
```

```quiz
id: poisoned
question: "One worker panicked in `receiver.lock().unwrap().recv().unwrap()` on the closed channel. Why did the other three panic with `PoisonError`?"
options:
  - text: "The guard was still alive when `recv`'s `unwrap` panicked, so the `Mutex` was poisoned"
    correct: true
  - text: "A closed channel poisons its `Receiver`"
    why: "Poisoning is the `Mutex`'s: \"a mutex becomes poisoned if it recognizes that the thread holding it has panicked\"."
  - text: "Their own `recv` returned `Err`"
    why: "They panicked at `71:43`, `lock().unwrap()`, before reaching `recv`."
explain: "The guard is a temporary of the `let` statement: it lives until the statement ends, `unwrap` included."
```

```quiz
id: reverse-drop
question: "`main` makes `listener`, then `pool`. While the pool's `drop` waits for a `/sleep`, a new client connects. What happens to it?"
options:
  - text: "It connects and waits, then is reset when `listener` is dropped after the pool"
    correct: true
  - text: "It's refused at once"
    why: "The socket still listens: `ss` showed `LISTEN` with a `Recv-Q` of 1. Locals are dropped in reverse order, so `listener` goes last."
  - text: "It's served by the worker that finishes first"
    why: "The loop ended after two connections; nothing calls `accept` again."
explain: "The third request was reset after 3.99 seconds: `(56) Recv failure: Connection reset by peer`."
```

```command
id: sigint
question: "Send the process named `hello` the signal Ctrl-C sends."
accept: ["kill -INT $(pgrep -x hello)"]
pattern: '^kill -(INT|SIGINT|2|s INT|s SIGINT) \$\(pgrep -x hello\)$'
placeholder: kill …
```

```command
id: listening
question: "List the listening TCP sockets on port 8080, with numeric addresses and ports."
accept: ["ss -ltn 'sport = :8080'"]
pattern: '^ss -(ltn|lnt|tln|tnl|nlt|ntl) (''sport = :8080''|"sport = :8080")$'
placeholder: ss …
```

## Practice

```task
id: graceful-hello
title: Shut the pool down
goal: |
  `~/lab/hello` serves with the thread pool of the last lesson, and never stops. Give it the Book's graceful shutdown:

  - `Drop` for `ThreadPool` drops the `Sender` first, then joins every worker, printing `Shutting down worker {id}` before each `join`.
  - A worker's loop ends when `recv` returns `Err`, printing `Worker {id} disconnected; shutting down.`
  - `main` serves two connections, `listener.incoming().take(2)`, then prints `Shutting down.` and returns.

  The checks start the server themselves: stop yours first. After two requests it must end by itself with exit status 0, and a request that's still running must get its answer first.
hints:
  - "`sender: Option<mpsc::Sender<Job>>`, so that `drop` can take it: `drop(self.sender.take());`. `execute` sends with `self.sender.as_ref().unwrap()`."
  - "`for worker in self.workers.drain(..)` moves each `Worker` out of the vector, so `worker.thread.join()` can take the handle."
  - "In the worker: `let message = receiver.lock().unwrap().recv();`, then `match message { Ok(job) => …, Err(_) => break }`."
folder: /home/learner/lab/hello
setup: |
  @include shared/hello.sh
  hello 3
checks:
  - name: "the server ends by itself after two requests, with exit status 0"
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello.err; exit 0; }
      start_bin ./target/debug/hello 8080 || exit 0
      for i in 1 2; do curl -sS --max-time 10 -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080/ 2>&1; done
      ended_bin
    expect: |
      200
      200
      exit status: 0
    timeout: 300
  - name: "a request that's still running is answered before the end, and every worker says so"
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello.err; exit 0; }
      start_bin ./target/debug/hello 8080 || exit 0
      # the server runs in the background too: wait for the curl by pid
      ( curl -sS --max-time 20 -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/sleep > /var/cache/sy-grade/hello.slept 2>&1 ) &
      slept=$!
      sleep 1
      echo "/: $(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/ 2>&1)"
      wait $slept
      echo "/sleep: $(cat /var/cache/sy-grade/hello.slept)"
      ended_bin
      echo "Shutting down worker: $(grep -c '^Shutting down worker [0-3]$' /var/cache/sy-grade/server-8080.log) lines"
      echo "disconnected: $(grep -c '^Worker [0-3] disconnected; shutting down\.$' /var/cache/sy-grade/server-8080.log) lines"
    expect: |
      /: 200
      /sleep: 200
      exit status: 0
      Shutting down worker: 4 lines
      disconnected: 4 lines
    timeout: 300
solution: |
  @include shared/hello.sh
  rm -rf /home/learner/lab/hello
  hello 4
  cd /home/learner/lab/hello
  cargo build
```

```task
id: stop-listening
title: Stop listening first
goal: |
  `~/lab/hello-stop` has the Book's graceful shutdown: after two requests, `main` ends, the pool's `Drop` waits for the workers, and only then is the listener dropped. In between, the port still takes connections that nothing will accept: a client that connects then waits until the jobs finish, and is reset.

  Make the server stop listening as soon as the loop ends, before it waits for the workers. A connection that comes while a `/sleep` finishes must be refused at once, and the `/sleep` must still get its answer.
hints:
  - "Local variables are dropped in the reverse order of their `let`s: `pool` first, then `listener`."
  - "`drop(listener);` after the loop closes the socket there. Or make the pool before the listener."
folder: /home/learner/lab/hello-stop
setup: |
  @include shared/hello.sh
  hello 4 /home/learner/lab/hello-stop
checks:
  - name: "a connection during the shutdown is refused at once, and `/sleep` is still answered"
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello-stop || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello-stop.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello-stop.err; exit 0; }
      start_bin ./target/debug/hello-stop 8080 || exit 0
      # the server runs in the background too: wait for the curl by pid
      ( curl -sS --max-time 20 -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/sleep > /var/cache/sy-grade/hello-stop.slept 2>&1 ) &
      slept=$!
      sleep 1
      echo "/: $(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/ 2>&1)"
      sleep 0.5
      curl -sS --max-time 10 -o /dev/null http://127.0.0.1:8080/ 2>/dev/null
      echo "a third request: curl exit status $?"
      wait $slept
      echo "/sleep: $(cat /var/cache/sy-grade/hello-stop.slept)"
      ended_bin
    expect: |
      /: 200
      a third request: curl exit status 7
      /sleep: 200
      exit status: 0
    timeout: 300
  - name: "the pool still shuts every worker down"
    run: |
      @include shared/hello.sh
      cd /home/learner/lab/hello-stop || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello-stop.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello-stop.err; exit 0; }
      start_bin ./target/debug/hello-stop 8080 || exit 0
      for i in 1 2; do curl -sS --max-time 10 -o /dev/null http://127.0.0.1:8080/ 2>&1; done
      ended_bin
      echo "Shutting down worker: $(grep -c '^Shutting down worker [0-3]$' /var/cache/sy-grade/server-8080.log) lines"
    expect: |
      exit status: 0
      Shutting down worker: 4 lines
    timeout: 300
solution: |
  cd /home/learner/lab/hello-stop
  python3 - <<'PY'
  p = "src/main.rs"; t = open(p).read()
  old = """    println!("Shutting down.");"""
  assert old in t
  t = t.replace(old, """    // stop listening now: the pool, dropped at the end of main, waits for its workers
      drop(listener);

      println!("Shutting down.");""")
  open(p, "w").write(t)
  PY
  cargo build
```

```task
id: survive-a-panic
title: A worker that panicked
goal: |
  `~/lab/hello-panic` has the Book's pool and a `main` that runs two jobs on a pool of two. The first job panics, which ends its worker's thread. When `main` drops the pool, `join` returns that panic as an `Err`, `unwrap` panics in `drop`, and the program ends with exit status 101, before it prints `the pool is down`.

  Change `drop` so that a worker whose thread panicked doesn't stop the shutdown: it prints `Worker {id} had panicked`, and the other workers are still joined. `cargo run` then ends with exit status 0, and its last line is:

  ```
  the pool is down
  ```
hints:
  - "`join` returns `Result<(), Box<dyn Any + Send>>`: `Err` holds what the thread panicked with."
  - "`if worker.thread.join().is_err() { println!(…); }` in place of `.unwrap()`."
folder: /home/learner/lab/hello-panic
setup: |
  @include shared/hello.sh
  if [ ! -e /home/learner/lab/hello-panic/Cargo.toml ]; then
    hello 4 /home/learner/lab/hello-panic || exit 1
    rm -f /home/learner/lab/hello-panic/hello.html /home/learner/lab/hello-panic/404.html
    cat > /home/learner/lab/hello-panic/src/main.rs <<'RS'
  use hello_panic::ThreadPool;

  fn main() {
      let pool = ThreadPool::new(2);

      pool.execute(|| panic!("this job failed"));
      pool.execute(|| println!("the other job ran"));

      drop(pool);
      println!("the pool is down");
  }
  RS
  fi
checks:
  - name: "the shutdown goes on past the worker that panicked"
    run: |
      cd /home/learner/lab/hello-panic || exit 1
      cargo build -q 2>/var/cache/sy-grade/hello-panic.err || { grep -m 1 -E '^error' /var/cache/sy-grade/hello-panic.err; exit 0; }
      timeout 20 ./target/debug/hello-panic > /var/cache/sy-grade/hello-panic.out 2>&1
      echo "exit status: $?"
      tail -n 1 /var/cache/sy-grade/hello-panic.out
      echo "had panicked: $(grep -c -E '^Worker [01] had panicked$' /var/cache/sy-grade/hello-panic.out) lines"
      echo "Shutting down worker: $(grep -c -E '^Shutting down worker [01]$' /var/cache/sy-grade/hello-panic.out) lines"
    expect: |
      exit status: 0
      the pool is down
      had panicked: 1 lines
      Shutting down worker: 2 lines
solution: |
  cd /home/learner/lab/hello-panic
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  old = """            worker.thread.join().unwrap();"""
  assert old in t
  t = t.replace(old, """            // Err holds what the thread panicked with
              if worker.thread.join().is_err() {
                  println!("Worker {} had panicked", worker.id);
              }""")
  open(p, "w").write(t)
  PY
  cargo build
```
