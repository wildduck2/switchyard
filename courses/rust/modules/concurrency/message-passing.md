---
id: message-passing
title: "Message passing"
summary: "A channel carries values from one thread to another: `send` on the sending half moves a value in, and `recv` on the receiving half takes it out. This lesson sends values over `std::sync::mpsc` channels, from one thread and then from several, each with its own clone of the sender. It iterates the receiver until the channel closes, and sees a program wait forever because one sender was never dropped. Then it reads every error a channel returns, from `recv`, `try_recv`, `recv_timeout` and `send`, and bounds a channel with `sync_channel`."
minutes: 40
objectives:
  - "Create a channel with `mpsc::channel`, send values with `send`, and receive them with `recv`"
  - "Explain why `send` moves its value, and read the error for a value used after it"
  - "Iterate a receiver, and explain when the iteration ends"
  - "Send from several threads with cloned senders, and drop the original so the receiver can finish"
  - "Handle the errors from `recv`, `try_recv`, `recv_timeout` and `send`"
  - "Bound a channel with `sync_channel`, and use `try_send` on a full one"
sources:
  - title: "The Rust Programming Language, Transfer Data Between Threads with Message Passing"
    url: https://doc.rust-lang.org/book/ch16-02-message-passing.html
  - title: "The Rust standard library, Module std::sync::mpsc"
    url: https://doc.rust-lang.org/std/sync/mpsc/index.html
  - title: "The Rust standard library, Struct std::sync::mpsc::Receiver"
    url: https://doc.rust-lang.org/std/sync/mpsc/struct.Receiver.html
resources:
  - title: "The Rust standard library, Function std::sync::mpsc::sync_channel"
    url: https://doc.rust-lang.org/std/sync/mpsc/fn.sync_channel.html
    kind: reference
    note: "The bounded channel: a buffer of fixed size, sends that block when it's full, and the bound of 0 that hands each message straight to a receiver."
  - title: "The Rust standard library, Struct std::sync::mpsc::Sender"
    url: https://doc.rust-lang.org/std/sync/mpsc/struct.Sender.html
    kind: reference
    note: "`send`, which never blocks on an unbounded channel, and `Clone`, which makes another producer for the same channel."
  - title: "crossbeam-channel"
    url: https://docs.rs/crossbeam-channel
    kind: reference
    note: "A crate with multi-producer, multi-consumer channels and a `select!` over several of them, for what `mpsc`'s single receiver doesn't do."
---

## A channel

A channel is the Book's other way for threads to work together, besides sharing memory: "Rust’s standard library provides an implementation of channels. A channel is a general programming concept by which data is sent from one thread to another." It "has two halves: a transmitter and a receiver."

`mpsc::channel()` makes both. `mpsc` stands for multiple producer, single consumer: "Both senders are clone-able (multi-producer) such that many threads can send simultaneously to one receiver (single-consumer)." This is the Book's first example, a thread that sends one `String` to `main`:

```console runnable
$ cat src/main.rs
use std::sync::mpsc;
use std::thread;

fn main() {
    let (tx, rx) = mpsc::channel();

    thread::spawn(move || {
        let val = String::from("hi");
        tx.send(val).unwrap();
    });

    let received = rx.recv().unwrap();
    println!("got: {received}");
}
$ cargo run
   Compiling channels v0.1.0 (/home/learner/lab/channels)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.21s
     Running `target/debug/channels`
got: hi
```

- `let (tx, rx) = mpsc::channel();` gave a `Sender<String>` and a `Receiver<String>`. The element type came from the `send` call: the compiler inferred it from `val`.
- The `move` closure took `tx` into the spawned thread. `main` kept `rx`.
- `tx.send(val)` put the string into the channel. It returns a `Result`, `Err` when the receiver is gone, and the `unwrap` would panic on that.
- `rx.recv()` blocked `main` until a value arrived, then returned `Ok` with it: `got: hi`. `main` didn't join the thread: `recv` waited for what it needed.

## Sending moves

`send` takes its value by value, so the value leaves the sending thread. Using it after the `send` doesn't compile:

```console runnable
$ cat src/main.rs
use std::sync::mpsc;
use std::thread;

fn main() {
    let (tx, rx) = mpsc::channel();

    thread::spawn(move || {
        let val = String::from("hi");
        tx.send(val).unwrap();
        println!("val is {val}");
    });

    let received = rx.recv().unwrap();
    println!("got: {received}");
}
$ cargo build -q
error[E0382]: borrow of moved value: `val`
  --> src/main.rs:10:27
   |
 8 |         let val = String::from("hi");
   |             --- move occurs because `val` has type `String`, which does not implement the `Copy` trait
 9 |         tx.send(val).unwrap();
   |                 --- value moved here
10 |         println!("val is {val}");
   |                           ^^^ value borrowed here after move

For more information about this error, try `rustc --explain E0382`.
error: could not compile `channels` (bin "channels") due to 1 previous error
```

- `error[E0382]: borrow of moved value: `val``: `value moved here`, under `tx.send(val)`, and `value borrowed here after move`, under the `println!`.
- "The send function takes ownership of its parameter, and when the value is moved the receiver takes ownership of it. This stops us from accidentally using the value again after sending it". Once sent, the string may already be in `main`, which could change or drop it.

## Iterating the receiver

A `Receiver` is an iterator: each step calls `recv`, and "When the channel is closed, iteration will end." A channel "is said to be closed if either the transmitter or receiver half is dropped." This thread sends four words, 200 ms apart, and `main` loops over `rx`:

```console runnable
$ cat src/main.rs
use std::sync::mpsc;
use std::thread;
use std::time::Duration;

fn main() {
    let (tx, rx) = mpsc::channel();

    thread::spawn(move || {
        for word in ["hi", "from", "the", "thread"] {
            tx.send(word.to_string()).unwrap();
            thread::sleep(Duration::from_millis(200));
        }
        println!("the sender is done, and tx is dropped");
    });

    for received in rx {
        println!("got: {received}");
    }
    println!("the channel is closed");
}
$ cargo run -q
got: hi
got: from
got: the
got: thread
the sender is done, and tx is dropped
the channel is closed
```

- The words came one at a time, as the thread sent them. `main` has no sleep in its loop, so the gaps are `recv` waiting.
- After the last word the thread printed its line and its closure ended, dropping `tx`, the only sender. The `for` loop's next `recv` returned an error, the iterator ended, and `main` printed `the channel is closed`.

## Several producers

To send from several threads, each gets a clone of the sender: "Both senders are clone-able". Three threads send two messages each:

```console runnable
$ cat src/main.rs
use std::sync::mpsc;
use std::thread;

fn main() {
    let (tx, rx) = mpsc::channel();

    for id in 1..=3 {
        let tx = tx.clone();
        thread::spawn(move || {
            for n in 1..=2 {
                tx.send(format!("producer {id}, message {n}")).unwrap();
            }
        });
    }
    drop(tx);

    for received in rx {
        println!("{received}");
    }
}
$ cargo run -q
producer 2, message 1
producer 2, message 2
producer 3, message 1
producer 3, message 2
producer 1, message 1
producer 1, message 2
$ cargo run -q
producer 2, message 1
producer 2, message 2
producer 3, message 1
producer 3, message 2
producer 1, message 1
producer 1, message 2
```

- `let tx = tx.clone();` in the loop made a new `Sender` for each thread, shadowing the original inside the loop's body. The `move` closure took the clone.
- `drop(tx)` after the loop dropped the original. The channel closes when every sender is gone, and the original was one of them.
- The six messages came producer 2 first, then 3, then 1, in both runs here, and in the next example's run they came 1, 2, 3. Nothing in the program sets that order: the producers run as the scheduler starts them. What does hold is that each producer's two messages arrive in the order it sent them.

Here's what that `drop(tx)` was for. The `sed` deletes it, and `timeout 3` stops the program after 3 seconds:

```console runnable
$ sed -i '/^    drop(tx);$/d' src/main.rs && grep -c 'drop(tx)' src/main.rs
0
$ timeout 3 cargo run -q; echo "exit status $?"
producer 1, message 1
producer 1, message 2
producer 2, message 1
producer 2, message 2
producer 3, message 1
producer 3, message 2
exit status 124
```

- The six messages printed, and then nothing, until `timeout` killed the program: `exit status 124`, `timeout`'s status for a command it had to stop.
- The three threads had ended and dropped their clones, but `main` still held the original `tx`. `recv` "will always block the current thread if there is no data available and it’s possible for more data to be sent (at least one sender still exists)." The only sender was in `main`, which was waiting in `recv`, so the loop could never end.

A program that receives until the channel closes has to drop its own sender, or move it into the last producer.

## When a channel is closed

"The send and receive operations on channels will all return a Result indicating whether the operation succeeded or not. An unsuccessful operation is normally indicative of the other half of a channel having “hung up” by being dropped". `recv` has two kinds that don't block, and they say why they failed:

```console runnable
$ cat src/main.rs
use std::sync::mpsc::{self, RecvTimeoutError, TryRecvError};
use std::thread;
use std::time::Duration;

fn main() {
    let (tx, rx) = mpsc::channel::<u32>();

    // nothing sent yet, and tx is still there
    match rx.try_recv() {
        Err(TryRecvError::Empty) => println!("try_recv: empty"),
        other => println!("try_recv: {other:?}"),
    }
    match rx.recv_timeout(Duration::from_millis(100)) {
        Err(RecvTimeoutError::Timeout) => println!("recv_timeout: timed out"),
        other => println!("recv_timeout: {other:?}"),
    }

    let worker = thread::spawn(move || tx.send(7).unwrap());
    worker.join().unwrap();

    // the worker sent 7, then ended, and dropped tx
    println!("recv: {:?}", rx.recv());
    println!("recv: {:?}", rx.recv());
    println!("try_recv: {:?}", rx.try_recv());
}
$ cargo run -q
try_recv: empty
recv_timeout: timed out
recv: Ok(7)
recv: Err(RecvError)
try_recv: Err(Disconnected)
```

- `try_recv` "will never block the caller in order to wait for data to become available." With nothing sent and the sender still around it returned `Err(TryRecvError::Empty)`.
- `recv_timeout` waited 100 ms, then returned `Err(RecvTimeoutError::Timeout)`.
- The worker sent `7` and ended, dropping `tx`. The first `recv` still returned `Ok(7)`: messages sent before the sender went away stay in the channel.
- The second `recv` returned `Err(RecvError)`: the channel was empty and no sender was left, so nothing could ever arrive.
- `try_recv` then said `Err(Disconnected)`, not `Empty`. Its two errors are the difference between "nothing yet" and "nothing ever".

`send` fails the other way round, when the receiver is gone. "A send operation can only fail if the receiving end of a channel is disconnected, implying that the data could never be received. The error contains the data being sent as a payload so it can be recovered.":

```console runnable
$ cat src/main.rs
use std::sync::mpsc;

fn main() {
    let (tx, rx) = mpsc::channel();
    tx.send(String::from("first")).unwrap();
    drop(rx);

    match tx.send(String::from("second")) {
        Ok(()) => println!("sent"),
        Err(err) => println!("{err}: got back {:?}", err.0),
    }
}
$ cargo run -q
sending on a closed channel: got back "second"
```

- The first `send` succeeded: `rx` was still there, though nothing ever received `first`.
- After `drop(rx)`, the second `send` returned `Err(SendError(...))`. Its `Display` is `sending on a closed channel`, and `err.0` is the `String` that didn't go, `"second"`, back with the sender.

## A bounded channel

`mpsc::channel` never makes a sender wait: "The channel conceptually has an infinite buffer." A sender faster than its receiver fills memory. `sync_channel(bound)` gives the channel a buffer of `bound` messages, and "When the internal buffer becomes full, future sends will block waiting for the buffer to open up." `try_send` doesn't block, and says why it failed instead:

```console runnable
$ cat src/main.rs
use std::sync::mpsc::{self, TrySendError};

fn main() {
    // room for two messages
    let (tx, rx) = mpsc::sync_channel(2);

    for n in 1..=3 {
        match tx.try_send(n) {
            Ok(()) => println!("try_send {n}: ok"),
            Err(TrySendError::Full(n)) => println!("try_send {n}: full"),
            Err(TrySendError::Disconnected(n)) => println!("try_send {n}: disconnected"),
        }
    }

    println!("recv: {}", rx.recv().unwrap());
    println!("try_send 3 again: {:?}", tx.try_send(3));
    drop(tx);
    println!("left in the channel: {:?}", rx.iter().collect::<Vec<_>>());
}
$ cargo run -q
try_send 1: ok
try_send 2: ok
try_send 3: full
recv: 1
try_send 3 again: Ok(())
left in the channel: [2, 3]
```

- `sync_channel(2)` returned a `SyncSender` and a `Receiver`. Two `try_send`s went into the buffer. The third returned `Err(TrySendError::Full(3))`, with the value back in it. A plain `send` would have blocked there until a `recv` made room, and with no other thread to receive, forever.
- `recv` took `1`, the oldest, and made room: the retried `try_send(3)` returned `Ok(())`.
- After `drop(tx)`, `rx.iter()` took what was left, `2` and `3`, and ended: the buffered messages outlive the sender.

"Note that a buffer size of 0 is valid, in which case this becomes “rendezvous channel” where each send will not return until a recv is paired with it."

## Fanning work in

The pattern the last examples build up to: a thread for each piece of work, each with a sender, and `main` collecting the results from the receiver:

```console runnable
$ cat src/main.rs
use std::sync::mpsc;
use std::thread;

fn main() {
    let words = ["apple", "banana", "cherry", "date", "elderberry", "fig"];
    let (tx, rx) = mpsc::channel();

    // a thread for each word; each sends back the word and its length
    for word in words {
        let tx = tx.clone();
        thread::spawn(move || tx.send((word, word.len())).unwrap());
    }
    drop(tx);

    let mut lengths: Vec<(&str, usize)> = rx.iter().collect();
    lengths.sort();
    println!("{lengths:?}");
}
$ cargo run -q
[("apple", 5), ("banana", 6), ("cherry", 6), ("date", 4), ("elderberry", 10), ("fig", 3)]
```

- Each thread sent a tuple, the word and its length. A channel carries any type that's `Send`, and `(&'static str, usize)` is.
- `drop(tx)` let `rx.iter().collect()` end after the sixth result. The results arrived in whatever order the threads finished, so `main` sorted them.

## Check yourself

```quiz
id: mpsc-name
question: "What do the letters in `mpsc` say about its channels?"
options:
  - text: "Multiple producer, single consumer: senders can be cloned, and there's one receiver"
    correct: true
  - text: "Message passing, single channel: each program can make one"
    why: "A program can make as many channels as it likes. The letters are about how many ends each one has."
  - text: "Multiple producer, shared consumer: several threads can receive"
    why: "`Receiver` isn't `Clone`, so one thread receives. Several threads can still share it behind a lock, which the exam does."
explain: "\"Both senders are clone-able (multi-producer) such that many threads can send simultaneously to one receiver (single-consumer).\""
```

```quiz
id: send-moves
question: "A thread calls `tx.send(val)`, where `val` is a `String`, and then `println!(\"{val}\")`. What happens?"
options:
  - text: "It doesn't compile: E0382, borrow of moved value, since `send` took `val`"
    correct: true
  - text: "It prints `val`, because `send` copies the string into the channel"
    why: "`send` takes its parameter by value. A `String` isn't `Copy`, so it moved."
  - text: "It compiles, and panics at run time if the receiver already has the string"
    why: "The compiler stops it first. Ownership is checked at compile time."
explain: "\"This stops us from accidentally using the value again after sending it\": the receiving thread may already own and change it."
```

```quiz
id: loop-ends
question: "`main` runs `for received in rx { ... }`. When does the loop end?"
options:
  - text: "When the channel is empty and every sender has been dropped"
    correct: true
  - text: "When the channel is empty"
    why: "An empty channel with a sender still around makes `recv` wait. The iterating example waited 200 ms between words without ending."
  - text: "After a fixed number of messages, set when the channel is made"
    why: "`mpsc::channel()` takes no count. The loop runs until `recv` returns an error."
explain: "That's why the producers example dropped its own `tx`: without the `drop(tx)` the loop never ended."
```

```quiz
id: forgot-drop
question: "`main` clones `tx` into three threads, doesn't drop `tx`, and loops over `rx`. All three threads finish. What does the program do?"
options:
  - text: "It prints every message, then waits forever, because `main` still holds a sender"
    correct: true
  - text: "It prints every message, and ends"
    why: "The receiver can't know `main` won't send. With the `drop(tx)` deleted, `timeout` had to kill the program."
  - text: "It panics, because the threads' clones were dropped"
    why: "Dropping some senders is fine. The channel stays open while any sender exists."
explain: "`main`'s own `tx` counts as a sender, and `main` is the thread waiting in `recv`, so nothing will ever drop it."
```

```quiz
id: try-recv-errors
question: "What's the difference between `try_recv` returning `Err(TryRecvError::Empty)` and `Err(TryRecvError::Disconnected)`?"
options:
  - text: "`Empty`: nothing yet, a sender could still send. `Disconnected`: nothing, and every sender is gone"
    correct: true
  - text: "`Empty` means the channel was never used, `Disconnected` that a message was lost"
    why: "No message is lost: `recv` still returned the `7` sent before the sender went away."
  - text: "They mean the same, and differ only in which thread called"
    why: "The `errors` example got `Empty` while `tx` existed, and `Disconnected` after the worker dropped it."
explain: "`recv`, which blocks, needs only one error, `RecvError`, for the second case: in the first it waits."
```

```quiz
id: send-error-value
question: "`tx.send(s)` returns `Err(err)` because the receiver was dropped. Where is `s`?"
options:
  - text: "In the error: `err.0` is the value that couldn't be sent"
    correct: true
  - text: "Dropped, with the receiver"
    why: "\"The error contains the data being sent as a payload so it can be recovered.\" The example printed it back."
  - text: "Still in the channel, for the next receiver"
    why: "A channel has one receiver, and it's gone. Nothing can receive from it again."
explain: "`SendError<T>` is a tuple struct around the `T`, so a sender can log the value, or send it somewhere else."
```

```quiz
id: sync-full
question: "`let (tx, rx) = mpsc::sync_channel(2);`, then three `tx.send(n)` calls on one thread, and no `recv` yet. What happens on the third?"
options:
  - text: "It blocks, until another thread's `recv` makes room"
    correct: true
  - text: "It returns `Err(Full)`"
    why: "That's `try_send`. `send` on a full `sync_channel` waits: \"future sends will block waiting for the buffer to open up.\""
  - text: "It succeeds, and the buffer grows"
    why: "That's `mpsc::channel`, whose buffer is unbounded. `sync_channel`'s buffer is the size it's given."
explain: "On one thread with no receiver running, that block is forever. The bound is what keeps a fast sender from filling memory."
```

```quiz
id: rendezvous
question: "What does `mpsc::sync_channel(0)` make?"
options:
  - text: "A rendezvous channel: each `send` waits until a `recv` takes its value"
    correct: true
  - text: "A channel that rejects every `send`"
    why: "\"a bound of 0 is allowed\". There's no buffer, so each value goes straight from sender to receiver."
  - text: "An unbounded channel, like `mpsc::channel()`"
    why: "0 is a buffer of no messages, not no limit."
explain: "Each `send` and its `recv` meet: the sender knows, once `send` returns, that the value was received."
```

```command
id: run-with-timeout
question: "Run `cargo run -q`, and stop it if it hasn't ended after 3 seconds."
accept: ["timeout 3 cargo run -q"]
pattern: '^timeout 3s? cargo run -q$'
placeholder: … cargo run -q
```

```command
id: doc-mpsc
question: "Open the local standard library docs for `std::sync::mpsc` in a browser, with rustup."
accept: ["rustup doc std::sync::mpsc"]
pattern: '^rustup doc (--std )?std::sync::mpsc$'
placeholder: rustup doc …
```

## Practice

```task
id: squares-fan-in
title: A channel that never closes
goal: |
  `~/lab/squares` has four producer threads, each sending the squares of its share of 1 to 20 down one channel. `main` collects them, and should then print how many there are and their sum. It never gets there: the program doesn't end. `src/squares.rs` has `square`, which says on stderr which thread it runs on. Don't change it.

  Change `src/main.rs` so that the program ends, and prints:

  ```
  20 squares, sum 2870
  first five: [1, 4, 9, 16, 25]
  ```

  The squares are still made by the four producer threads.
hints:
  - "`for value in rx` ends when every `Sender` of the channel is gone. Each producer has a clone. Which one is left?"
folder: /home/learner/lab/squares
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/squares/Cargo.toml ]; then
    pkg /home/learner/lab/squares
    cat > /home/learner/lab/squares/src/squares.rs <<'RS'
  /// `n` times `n`. Says on stderr which thread did it.
  pub fn square(n: u64) -> u64 {
      eprintln!("squared on {:?}", std::thread::current().id());
      n * n
  }
  RS
    cat > /home/learner/lab/squares/src/main.rs <<'RS'
  mod squares;

  use std::sync::mpsc;
  use std::thread;

  fn main() {
      let (tx, rx) = mpsc::channel();

      for part in 0..4u64 {
          let tx = tx.clone();
          thread::spawn(move || {
              for n in part * 5 + 1..=part * 5 + 5 {
                  tx.send(squares::square(n)).unwrap();
              }
          });
      }

      let mut all: Vec<u64> = rx.iter().collect();
      all.sort();
      println!("{} squares, sum {}", all.len(), all.iter().sum::<u64>());
      println!("first five: {:?}", &all[..5]);
  }
  RS
  fi
checks:
  - name: The program ends, and prints the count and the sum
    run: |
      cd /home/learner/lab/squares || exit 1
      cargo build -q 2>/var/cache/sy-grade/squares.err || { grep -m 1 -E '^error' /var/cache/sy-grade/squares.err; exit 0; }
      timeout 10 ./target/debug/squares 2>/dev/null
      [ $? -eq 124 ] && echo "it didn't end in 10 seconds"
      true
    expect: |
      20 squares, sum 2870
      first five: [1, 4, 9, 16, 25]
    timeout: 60
  - name: Four producer threads square the numbers, and main doesn't
    run: |
      cd /home/learner/lab/squares || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      ids=$(timeout 10 ./target/debug/squares 2>&1 >/dev/null | grep '^squared on')
      echo "square calls: $(printf '%s\n' "$ids" | grep -c .)"
      echo "threads: $(printf '%s\n' "$ids" | sort -u | grep -c .)"
      if printf '%s\n' "$ids" | grep -q 'ThreadId(1)$'; then echo "main squared"; else echo "main didn't square"; fi
    expect: |
      square calls: 20
      threads: 4
      main didn't square
    timeout: 60
solution: |
  cd /home/learner/lab/squares
  sed -i 's|^    let mut all: Vec<u64> = rx.iter().collect();$|    drop(tx);\n\n&|' src/main.rs
  cargo run
```

```task
id: logger-thread
title: A logger thread
goal: |
  In `~/lab/logger`, three worker threads each have three steps to report. Add a logger thread that owns the receiving end of a channel, and that:

  - writes each message it receives to `log.txt` as a numbered line, `1: worker 2: step 1` and so on, in the order it receives them;
  - when the channel closes, prints `logger: 9 lines`, and ends.

  Each worker sends its three messages, `worker N: step S`, through its own clone of the sender. `main` waits for the logger before it returns, so that every line is in `log.txt` when the program ends. A worker's three lines appear in `log.txt` in the order the worker sent them; the workers' lines can mix in any order.
hints:
  - "The logger's loop is `for message in rx`, which ends when every sender is gone, including `main`'s."
  - "`std::fs::File::create` and `writeln!` write the file; the logger can return the number of lines through its `JoinHandle`."
folder: /home/learner/lab/logger
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/logger/Cargo.toml ]; then
    pkg /home/learner/lab/logger
    cat > /home/learner/lab/logger/src/main.rs <<'RS'
  use std::sync::mpsc;
  use std::thread;

  fn main() {
      let (tx, rx) = mpsc::channel::<String>();

      // the logger thread goes here: it owns rx, writes log.txt, and prints the line count

      let workers: Vec<_> = (1..=3)
          .map(|id| {
              let tx = tx.clone();
              thread::spawn(move || {
                  for step in 1..=3 {
                      tx.send(format!("worker {id}: step {step}")).unwrap();
                  }
              })
          })
          .collect();
      for worker in workers {
          worker.join().unwrap();
      }
  }
  RS
  fi
checks:
  - name: The program ends, and the logger prints the count
    run: |
      cd /home/learner/lab/logger || exit 1
      rm -f log.txt
      cargo build -q 2>/var/cache/sy-grade/logger.err || { grep -m 1 -E '^error' /var/cache/sy-grade/logger.err; exit 0; }
      timeout 10 ./target/debug/logger 2>/dev/null
      [ $? -eq 124 ] && echo "it didn't end in 10 seconds"
      true
    expect: "logger: 9 lines"
    timeout: 60
  - name: log.txt has nine numbered lines, each worker's in order
    run: |
      cd /home/learner/lab/logger || exit 1
      cargo build -q 2>/dev/null || { echo "it doesn't build"; exit 0; }
      for run in 1 2 3 4 5; do
        rm -f log.txt
        timeout 10 ./target/debug/logger >/dev/null 2>&1
        python3 -c '
      import re
      try:
          lines = open("log.txt").read().splitlines()
      except OSError:
          lines = []
      ok = len(lines) == 9 and all(l.startswith(f"{i}: ") for i, l in enumerate(lines, 1))
      steps = {}
      for l in lines:
          m = re.fullmatch(r"\d+: worker (\d): step (\d)", l)
          if not m:
              ok = False
              continue
          steps.setdefault(m[1], []).append(m[2])
      ok = ok and steps == {w: ["1", "2", "3"] for w in "123"}
      print("ok" if ok else "wrong: " + repr(lines[:3]))'
      done | sort | uniq -c | sed 's/^ *//'
    expect: "5 ok"
    timeout: 120
solution: |
  cd /home/learner/lab/logger
  python3 - <<'PY'
  p = "src/main.rs"; t = open(p).read()
  t = t.replace("use std::sync::mpsc;\n", "use std::fs::File;\nuse std::io::Write;\nuse std::sync::mpsc;\n")
  t = t.replace("    // the logger thread goes here: it owns rx, writes log.txt, and prints the line count\n", """    let logger = thread::spawn(move || {
          let mut file = File::create("log.txt").unwrap();
          let mut lines = 0;
          for message in rx {
              lines += 1;
              writeln!(file, "{lines}: {message}").unwrap();
          }
          lines
      });
  """)
  t = t.replace("""    for worker in workers {
          worker.join().unwrap();
      }
  }""", """    for worker in workers {
          worker.join().unwrap();
      }
      drop(tx);
      println!("logger: {} lines", logger.join().unwrap());
  }""")
  open(p, "w").write(t)
  PY
  cargo run
  cat log.txt
```

```task
id: sensor-buffer
title: A full buffer
goal: |
  `~/lab/sensor` reads a sensor into a `sync_channel` with room for three readings. `src/lib.rs` has `offer(tx, reading)`, which should put the reading in the channel without ever blocking, and say what happened:

  - `Offer::Kept` when the reading went in;
  - `Offer::Dropped` when the channel was full, so the reading was thrown away;
  - `Offer::Closed` when the receiver is gone.

  Write `offer`. `cargo run` offers five readings before anything reads them, then prints:

  ```
  [Kept, Kept, Kept, Dropped, Dropped]
  received: [10, 11, 12]
  after the receiver is gone: Closed
  ```
hints:
  - "`SyncSender::send` blocks when the channel is full. `try_send` returns at once, with `TrySendError::Full` or `TrySendError::Disconnected`."
folder: /home/learner/lab/sensor
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/sensor/Cargo.toml ]; then
    pkg /home/learner/lab/sensor
    cat > /home/learner/lab/sensor/src/lib.rs <<'RS'
  use std::sync::mpsc::SyncSender;

  #[derive(Debug, PartialEq)]
  pub enum Offer {
      Kept,
      Dropped,
      Closed,
  }

  /// Puts `reading` in the channel if there's room, without blocking.
  pub fn offer(tx: &SyncSender<u32>, reading: u32) -> Offer {
      tx.send(reading).unwrap();
      Offer::Kept
  }
  RS
    cat > /home/learner/lab/sensor/src/main.rs <<'RS'
  use sensor::offer;
  use std::sync::mpsc;

  fn main() {
      let (tx, rx) = mpsc::sync_channel(3);

      let results: Vec<_> = (10..15).map(|reading| offer(&tx, reading)).collect();
      println!("{results:?}");

      let received: Vec<u32> = rx.try_iter().collect();
      println!("received: {received:?}");

      drop(rx);
      println!("after the receiver is gone: {:?}", offer(&tx, 99));
  }
  RS
  fi
checks:
  - name: cargo run prints what happened to each reading
    run: |
      cd /home/learner/lab/sensor || exit 1
      cargo build -q 2>/var/cache/sy-grade/sensor.err || { grep -m 1 -E '^error' /var/cache/sy-grade/sensor.err; exit 0; }
      timeout 10 ./target/debug/sensor 2>/dev/null
      [ $? -eq 124 ] && echo "it didn't end in 10 seconds"
      true
    expect: |
      [Kept, Kept, Kept, Dropped, Dropped]
      received: [10, 11, 12]
      after the receiver is gone: Closed
    timeout: 60
  - name: offer never blocks, with a channel of any size
    run: |
      # a test of the learner's library: a channel with no room at all, and one with room for one
      d=/var/cache/sy-grade/sensor
      rm -rf $d && mkdir -p $d && cp -r /home/learner/lab/sensor/src /home/learner/lab/sensor/Cargo.toml $d/ && cd $d || exit 1
      mkdir -p tests && cat > tests/sizes.rs <<'RS'
      use sensor::{offer, Offer};
      use std::sync::mpsc;

      #[test]
      fn sizes() {
          let (tx, _rx) = mpsc::sync_channel(0);
          assert_eq!(offer(&tx, 1), Offer::Dropped);
          let (tx, rx) = mpsc::sync_channel(1);
          assert_eq!(offer(&tx, 1), Offer::Kept);
          assert_eq!(offer(&tx, 2), Offer::Dropped);
          assert_eq!(rx.recv().unwrap(), 1);
          assert_eq!(offer(&tx, 3), Offer::Kept);
      }
      RS
      if timeout 60 cargo test -q --test sizes >/dev/null 2>&1; then echo "sizes 0 and 1: right"; else echo "a size fails or blocks"; fi
    expect: "sizes 0 and 1: right"
    timeout: 120
solution: |
  cd /home/learner/lab/sensor
  python3 - <<'PY'
  p = "src/lib.rs"; t = open(p).read()
  t = t.replace("use std::sync::mpsc::SyncSender;", "use std::sync::mpsc::{SyncSender, TrySendError};")
  t = t.replace("""    tx.send(reading).unwrap();
      Offer::Kept""", """    match tx.try_send(reading) {
          Ok(()) => Offer::Kept,
          Err(TrySendError::Full(_)) => Offer::Dropped,
          Err(TrySendError::Disconnected(_)) => Offer::Closed,
      }""")
  open(p, "w").write(t)
  PY
  cargo run
```
