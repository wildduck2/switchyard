---
id: persistence
title: "Persistence"
summary: "A store that forgets everything when the process ends is a cache. This lesson makes `kvd` a server: an append-only log of the changes, each one written and synced to the disk before its answer goes out, replayed into the store on start. A `tokio::sync::Mutex` around the file — the lock this capstone has not needed until now — a `Replay` that counts what it applied and what it skipped, a service that writes ahead of its own memory, and a restart over netcat that finds the keys where it left them."
minutes: 60
objectives:
  - "Write ahead: a change on disk before the answer that promised it"
  - "Replay a log into a store on start, and report what could not be replayed"
  - "Use `tokio::sync::Mutex` where the guard really is held across an `await`"
  - "Write and sync a `tokio::fs::File`, and know what each of the two promises"
  - "Keep a log readable by making its lines the protocol's own"
sources:
  - title: "tokio::fs::File"
    url: https://docs.rs/tokio/latest/tokio/fs/struct.File.html
  - title: "tokio::sync::Mutex"
    url: https://docs.rs/tokio/latest/tokio/sync/struct.Mutex.html
  - title: "tokio::io::AsyncBufReadExt::lines"
    url: https://docs.rs/tokio/latest/tokio/io/trait.AsyncBufReadExt.html#method.lines
  - title: "std::fs::OpenOptions"
    url: https://doc.rust-lang.org/std/fs/struct.OpenOptions.html
  - title: "File::sync_data"
    url: https://doc.rust-lang.org/std/fs/struct.File.html#method.sync_data
  - title: "Write-ahead logging"
    url: https://en.wikipedia.org/wiki/Write-ahead_logging
---
## The promise in the spec

One sentence of the spec is this whole lesson: a change the server answered `OK` is on disk before the answer goes out, so a restart loses nothing it promised.

That is write-ahead logging, and it is the oldest trick in storage: before the state in memory changes, the change that is about to happen is appended to a file, and the file is the truth. The store is then only a fast copy of what the log says, rebuilt by reading the log from the start.

What makes it cheap enough to do on every `SET` is that the write is an append. No seeking, no rewriting a data structure, no index to keep in step — the operating system is handed a few bytes and told to put them at the end of a file. What makes it correct is the sync: a change the kernel has in a buffer is not on disk, and a promise made before that buffer reached the platter is a promise the power cord can break.

And the log's format is already written: lesson 1's `Display` is the wire format, so `SET greeting hello world` is both what the client sent and what the log keeps. A log you can read with `cat` and replay with a client is a log you can debug at three in the morning.

Four things change in the project, and two files appear:

- `src/log.rs` is the log: `Log::open`, `Log::append`, `Log::replay`, and a `Replay` that counts what came back.
- `src/service.rs` is the store and the log together, and the one place that orders them: log first, memory second.
- `Request::is_change` says which requests belong in the log, and `src/server.rs` holds a `Service` where it held a `Store`.
- `src/main.rs` gains `--log PATH` and tells you what it replayed.

## One more feature

```console runnable
$ cargo add tokio -F fs
    Updating crates.io index
      Adding tokio v1.53.3 to dependencies
             Features:
             + bytes
             + fs
             + io-util
             + libc
             + macros
             + net
             + rt
             + rt-multi-thread
             + socket2
             + tokio-macros
             - full
             - io-std
             - io-uring
             - mio
             - parking_lot
             - process
             - schedule-latency
             - signal
             - signal-hook-registry
             - sync
             - taskdump
             - test-util
             - time
             - tracing
             - windows-sys
    Updating crates.io index
     Locking 41 packages to highest Rust 1.99.0 compatible versions
$ cat Cargo.toml
[package]
name = "kvd"
version = "0.1.0"
edition = "2024"

[dependencies]
bytes = "1.12.1"
clap = { version = "4.6.7", features = ["derive"] }
futures = "0.3.34"
tokio = { version = "1.53.3", features = ["rt-multi-thread", "macros", "net", "io-util", "fs"] }
tokio-util = { version = "0.7.20", features = ["codec"] }
```

- No new dependency, one new feature. `cargo add tokio -F fs` rewrites the `tokio` line in the manifest with `fs` added to the four that were there, and `+ fs` appears in the list of what is on.
- `fs` is the asynchronous file API: `tokio::fs::File`, `OpenOptions`, and the rest. They are the blocking standard-library calls moved onto a thread pool, because a disk read has no interface the event loop can wait on the way a socket does — which is also why a file is not a socket for the purposes of this runtime, and why reading a file in a task is not free.
- The 41 packages locked are every dependency this manifest has, re-resolved: adding a feature to a dependency re-runs the resolver.
- `signal`, `time` and `tracing` are still off, and still waiting for the two lessons after this one.

## Which requests belong in the log

```console runnable
$ cargo fmt && sed -n '/^impl Request {/,/^$/p' src/proto.rs
impl Request {
    /// Whether this request changes the store, and so belongs in the log
    pub fn is_change(&self) -> bool {
        matches!(self, Request::Set(..) | Request::Del(..))
    }

$ sed -n '/fn only_set_and_del_change_the_store/,/^    }$/p' src/proto.rs
    fn only_set_and_del_change_the_store() {
        assert!(Request::parse("SET a 1").unwrap().is_change());
        assert!(Request::parse("DEL a").unwrap().is_change());
        assert!(!Request::parse("GET a").unwrap().is_change());
        assert!(!Request::parse("PING").unwrap().is_change());
        assert!(!Request::parse("COUNT").unwrap().is_change());
    }
$ cargo test -q --offline --lib proto:: 2>&1 | tail -n 5

running 8 tests
........
test result: ok. 8 passed; 0 failed; 0 ignored; 0 measured; 17 filtered out; finished in 0.00s
```

- `is_change` is three lines in `src/proto.rs`, and it is a protocol question, not a storage one: of the six commands, two change the store. `PING`, `GET`, `COUNT` and `QUIT` cannot, so they have no business in a log of changes.
- `matches!` is the macro for a boolean match, and `Request::Set(..)` with two dots is the pattern for a variant with fields you don't care about — `(..)` for any number of them, which is what keeps this line from caring that `Set` holds two strings and `Del` one.
- The test is the whole table again: both changes are changes, and three of the four that aren't say so. It belongs with `parse` because it is a fact about the protocol, and a reader looking for which commands write will look here first.
- Eight tests in `proto::` now, seventeen filtered out: the count is how the lesson keeps score.

## The log

```console runnable
$ cat src/log.rs
//! The log: every change as the line that made it, on disk before it is answered.

use crate::{proto::Request, store::Store};
use std::{
    io::{self, SeekFrom},
    path::{Path, PathBuf},
};
use tokio::{
    fs::{File, OpenOptions},
    io::{AsyncBufReadExt, AsyncReadExt, AsyncSeekExt, AsyncWriteExt, BufReader},
    sync::Mutex,
};

/// What a replay made of a log
#[derive(Debug, Default, PartialEq, Eq)]
pub struct Replay {
    /// The lines that were a change, and were applied
    pub applied: usize,
    /// The lines that were not a change, and were skipped
    pub skipped: usize,
}

/// An append-only log of the changes to a store
#[derive(Debug)]
pub struct Log {
    path: PathBuf,
    file: Mutex<File>,
}

impl Log {
    /// Open `path` for appending, creating it if it isn't there yet. A log whose last line was
    /// cut short gets its newline, so the next change starts a line of its own.
    pub async fn open(path: impl AsRef<Path>) -> io::Result<Log> {
        let path = path.as_ref().to_path_buf();
        let mut file = OpenOptions::new()
            .create(true)
            .append(true)
            .read(true)
            .open(&path)
            .await?;
        if ends_mid_line(&mut file).await? {
            file.write_all(b"\n").await?;
            file.flush().await?;
        }
        Ok(Log {
            path,
            file: Mutex::new(file),
        })
    }

    /// The file the changes are appended to
    pub fn path(&self) -> &Path {
        &self.path
    }

    /// Append one request, and have it on disk before this returns
    pub async fn append(&self, request: &Request) -> io::Result<()> {
        let line = format!("{request}\n");
        let mut file = self.file.lock().await;
        file.write_all(line.as_bytes()).await?;
        file.sync_data().await
    }

    /// Read `path` back into `store`, a line at a time. A log that isn't there is an empty one.
    pub async fn replay(path: impl AsRef<Path>, store: &Store) -> io::Result<Replay> {
        let file = match File::open(path.as_ref()).await {
            Ok(file) => file,
            Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(Replay::default()),
            Err(e) => return Err(e),
        };
        let mut lines = BufReader::new(file).lines();
        let mut replay = Replay::default();
        while let Some(line) = lines.next_line().await? {
            match Request::parse(&line) {
                Ok(request) if request.is_change() => {
                    store.apply(&request);
                    replay.applied += 1;
                }
                _ => replay.skipped += 1,
            }
        }
        Ok(replay)
    }
}

/// Whether the file has bytes in it and the last of them isn't a newline
async fn ends_mid_line(file: &mut File) -> io::Result<bool> {
    if file.seek(SeekFrom::End(0)).await? == 0 {
        return Ok(false);
    }
    file.seek(SeekFrom::End(-1)).await?;
    let mut last = [0];
    file.read_exact(&mut last).await?;
    Ok(last[0] != b'\n')
}

#[cfg(test)]
mod tests {
    use super::{Log, Replay};
    use crate::{
        proto::{Request, Response},
        store::Store,
    };
    use std::path::PathBuf;

    /// A log file of this test's own, gone before the test starts
    fn log_path(name: &str) -> PathBuf {
        let path = std::env::temp_dir().join(format!("kvd-{}-{name}.log", std::process::id()));
        let _ = std::fs::remove_file(&path);
        path
    }

    fn set(key: &str, value: &str) -> Request {
        Request::Set(key.to_string(), value.to_string())
    }

    #[tokio::test]
    async fn the_log_is_the_request_lines() {
        let path = log_path("lines");
        let log = Log::open(&path).await.unwrap();
        log.append(&set("a", "1")).await.unwrap();
        log.append(&set("greeting", "hello world")).await.unwrap();
        log.append(&Request::Del("a".to_string())).await.unwrap();
        assert_eq!(
            std::fs::read_to_string(&path).unwrap(),
            "SET a 1\nSET greeting hello world\nDEL a\n"
        );
    }

    #[tokio::test]
    async fn a_replayed_log_is_the_store_it_came_from() {
        let path = log_path("replay");
        let log = Log::open(&path).await.unwrap();
        log.append(&set("a", "1")).await.unwrap();
        log.append(&set("greeting", "hello world")).await.unwrap();
        log.append(&Request::Del("a".to_string())).await.unwrap();
        let store = Store::new();
        let replay = Log::replay(&path, &store).await.unwrap();
        assert_eq!(
            replay,
            Replay {
                applied: 3,
                skipped: 0
            }
        );
        assert_eq!(store.apply(&Request::Count), Response::Count(1));
        assert_eq!(store.apply(&Request::Get("a".to_string())), Response::Nil);
        assert_eq!(
            store.apply(&Request::Get("greeting".to_string())),
            Response::Value("hello world".to_string())
        );
    }

    #[tokio::test]
    async fn a_line_that_isnt_a_change_is_skipped() {
        let path = log_path("skipped");
        std::fs::write(&path, "SET a 1\nPING\nSET\n").unwrap();
        let store = Store::new();
        let replay = Log::replay(&path, &store).await.unwrap();
        assert_eq!(
            replay,
            Replay {
                applied: 1,
                skipped: 2
            }
        );
        assert_eq!(store.apply(&Request::Count), Response::Count(1));
    }

    #[tokio::test]
    async fn a_log_that_was_cut_short_gets_its_newline() {
        let path = log_path("cut");
        std::fs::write(&path, "SET a 1\nDEL ").unwrap();
        let log = Log::open(&path).await.unwrap();
        log.append(&set("b", "2")).await.unwrap();
        assert_eq!(
            std::fs::read_to_string(&path).unwrap(),
            "SET a 1\nDEL \nSET b 2\n"
        );
        let store = Store::new();
        let replay = Log::replay(&path, &store).await.unwrap();
        assert_eq!(
            replay,
            Replay {
                applied: 2,
                skipped: 1
            }
        );
    }

    #[tokio::test]
    async fn a_log_that_isnt_there_is_an_empty_one() {
        let path = log_path("missing");
        let store = Store::new();
        assert_eq!(Log::replay(&path, &store).await.unwrap(), Replay::default());
        assert_eq!(store.apply(&Request::Count), Response::Count(0));
    }
}
$ cat src/lib.rs
//! kvd: a key-value server with a line protocol.
//!
//! The library is the whole service: the protocol, the store, the log that outlives the process
//! and the server that puts them together, with `src/main.rs` left to read the arguments and
//! start it. The lessons after this one add the limits and the shutdown.
#![warn(missing_docs)]

pub mod codec;
pub mod log;
pub mod proto;
pub mod server;
pub mod store;
$ cargo test -q --offline --lib log:: 2>&1 | tail -n 5

running 5 tests
.....
test result: ok. 5 passed; 0 failed; 0 ignored; 0 measured; 25 filtered out; finished in 0.05s
```

- `Replay` is what a start learned from its log: `applied`, the lines that were a change and were put into the store, and `skipped`, the lines that were not. Two counts rather than a `Vec` of errors, because what an operator wants on start is one line of summary, and what they want after that is the log itself, which is right there.
- `Log` holds the path, so it can be printed, and the file behind a `tokio::sync::Mutex`.
- This is the lock lesson 2 said to wait for. The guard is held across an `await` — two of them: the write and the sync — and that is exactly the case a blocking mutex handles badly. A `std::sync::MutexGuard` is not `Send`, so holding one across an `await` in a spawned task does not even compile; and if it did, the thread would be parked inside a worker that has other tasks to run. The async mutex yields instead: a task that wants the file while another is syncing it is suspended, and the worker thread goes off and serves someone else.
- One lock for the file means the appends are serialised, which is what an append-only log needs: two tasks writing at once could interleave their bytes. The store's own lock is separate and much shorter, and nothing in this design holds both at the same time.
- `OpenOptions::new().create(true).append(true).read(true)` is the flags in one chain: make it if it isn't there, write at the end whatever the file position says, and allow reads. `append` is not a convenience — it is the `O_APPEND` flag, and under it every write goes to the end of the file as one operation, so a second process appending to the same log cannot land inside this one's line.
- `read(true)` is there for one check, and `ends_mid_line` is it: seek to the end to learn the length, and if there is anything there, read the last byte. A log whose last line has no newline was cut short — a crash between the write and the sync, or a hand with a `printf` — and the next change would be glued onto it. One newline, appended once at open, and the broken line stays broken on its own line where the replay can skip it and an operator can see it.
- Truncating that tail instead would be tidier and is what a real database does, with a checksum per record to know where the good data ends. This keeps the bytes: a log that reports two skipped lines on every start is a log somebody will come and read.
- `append` is two lines of I/O, one of locking and one of formatting. `format!("{request}\n")` is the `Display` from lesson 1 and a newline, which is the whole file format.
- `write_all` then `sync_data` is two different promises, and the lesson is that they are not the same thing. `write_all` hands the bytes to `tokio::fs::File`, which copies them and sets a write going on the blocking pool; when it returns, the bytes are on their way and nothing has reached the disk. `sync_data` waits for that write to finish, then tells the kernel to put its cache on the device, and does not return until the device says it did. Stopping after `write_all` would survive neither a `kill` nor a crash, because the answer could go out before the write did.
- There is no `flush` between them, and the reason is tokio's: `sync_data` completes the write that is in flight before it syncs, so a `flush` first would be a call that does nothing. Against an `AsyncWrite` that isn't a file — a socket, a buffered writer — `flush` is the call that matters, and `Framed` is doing it on every answer in the lesson before this one.
- `sync_data` rather than `sync_all`: the data has to be there, and the file's metadata — its modification time, mostly — does not. On a log that appends, `sync_all` is one more round trip to the device per request for nothing. Note that the length is data, not metadata, which is why `sync_data` is enough for an append.
- Two awaits per change is also the cost of this design, and the second one is the cost that matters: a `SET` is now as slow as the disk. A server that batched a hundred changes into one `sync_data` would be far faster and would be lying to ninety-nine clients about what is on disk. Every database has a knob for this, and every knob is this trade.
- `replay` takes a path and a store rather than `&self`, because it runs before there is a `Log` to call it on: the file is read from the start, the log is then opened for appending. A missing file is `Ok(Replay::default())` and not an error — the first start of a server has nothing to replay, and `ErrorKind::NotFound` is how that is told apart from a permission problem, which really is an error.
- `BufReader::new(file).lines()` is the asynchronous line reader, and `next_line().await?` gives `Option<String>` with the newline already off. The `?` is for a read that fails in the middle of a replay, which is a reason not to start.
- `Request::parse(&line)` on every line, and the arm that applies it is `Ok(request) if request.is_change()`. Everything else — a line that didn't parse, a `PING` somebody pasted in, the half line from a crash — is counted and skipped. A replay that stopped at the first bad line would lose every good one after it; a replay that panicked would turn a corrupt log into a server that can't start.
- `store.apply(&request)` and not `service.apply`: the replay must not write what it reads back into the log. That is the one bug this design can have that nobody notices until the log doubles in size on every restart, and the shape of the code is what prevents it — `replay` is handed a `Store`, which has no log to write to.
- The tests are the five promises: the file is the request lines and nothing else; a replay of them is the store they came from, deletes included; a line that isn't a change is skipped and counted; a log cut short gets its newline and the next line lands cleanly after it; and a log that isn't there is an empty one rather than a failure.
- `log_path` gives each test a file of its own, named after the process and the test, and removes it before the test runs. Tests in the same binary share a process and a working directory, so a fixed name would make two tests that pass alone fail together — [[testing]] on why a test that depends on another test's rubbish is worse than no test.

## The service

```console runnable
$ cat src/service.rs
//! The service: the store, and the log that makes it outlive the process.

use crate::{
    log::{Log, Replay},
    proto::{Request, Response},
    store::Store,
};
use std::{io, path::Path};

/// A store, and the log behind it if it has one
#[derive(Debug)]
pub struct Service {
    store: Store,
    log: Option<Log>,
}

impl Service {
    /// A service that keeps nothing: a store, and no log at all
    pub fn in_memory() -> Service {
        Service {
            store: Store::new(),
            log: None,
        }
    }

    /// A service whose changes go to `path`, with whatever is in it already replayed first
    pub async fn open(path: impl AsRef<Path>) -> io::Result<(Service, Replay)> {
        let store = Store::new();
        let replay = Log::replay(path.as_ref(), &store).await?;
        let log = Log::open(path).await?;
        Ok((
            Service {
                store,
                log: Some(log),
            },
            replay,
        ))
    }

    /// The log, if this service has one
    pub fn log(&self) -> Option<&Log> {
        self.log.as_ref()
    }

    /// The answer to a request, with a change on disk before the answer goes out
    pub async fn apply(&self, request: &Request) -> Response {
        if request.is_change()
            && let Some(log) = &self.log
            && let Err(e) = log.append(request).await
        {
            return Response::Err(format!("the change could not be logged: {e}"));
        }
        self.store.apply(request)
    }
}

#[cfg(test)]
mod tests {
    use super::Service;
    use crate::{
        log::Replay,
        proto::{Request, Response},
    };
    use std::path::PathBuf;

    fn log_path(name: &str) -> PathBuf {
        let path =
            std::env::temp_dir().join(format!("kvd-service-{}-{name}.log", std::process::id()));
        let _ = std::fs::remove_file(&path);
        path
    }

    fn set(key: &str, value: &str) -> Request {
        Request::Set(key.to_string(), value.to_string())
    }

    #[tokio::test]
    async fn a_change_is_on_disk_before_it_is_answered() {
        let path = log_path("ahead");
        let (service, replay) = Service::open(&path).await.unwrap();
        assert_eq!(replay, Replay::default());
        assert_eq!(
            service.apply(&set("greeting", "hello world")).await,
            Response::Ok
        );
        assert_eq!(
            std::fs::read_to_string(&path).unwrap(),
            "SET greeting hello world\n"
        );
    }

    #[tokio::test]
    async fn a_restart_reads_the_log_back() {
        let path = log_path("restart");
        let (service, _) = Service::open(&path).await.unwrap();
        service.apply(&set("a", "1")).await;
        service.apply(&set("b", "2")).await;
        service.apply(&Request::Del("a".to_string())).await;
        drop(service);
        let (service, replay) = Service::open(&path).await.unwrap();
        assert_eq!(
            replay,
            Replay {
                applied: 3,
                skipped: 0
            }
        );
        assert_eq!(service.apply(&Request::Count).await, Response::Count(1));
        assert_eq!(
            service.apply(&Request::Get("b".to_string())).await,
            Response::Value("2".to_string())
        );
    }

    #[tokio::test]
    async fn what_doesnt_change_the_store_isnt_logged() {
        let path = log_path("reads");
        let (service, _) = Service::open(&path).await.unwrap();
        service.apply(&Request::Ping).await;
        service.apply(&Request::Get("a".to_string())).await;
        service.apply(&Request::Count).await;
        service.apply(&Request::Quit).await;
        assert_eq!(std::fs::read_to_string(&path).unwrap(), "");
    }

    #[tokio::test]
    async fn a_delete_that_deleted_nothing_is_logged_all_the_same() {
        let path = log_path("del");
        let (service, _) = Service::open(&path).await.unwrap();
        assert_eq!(
            service.apply(&Request::Del("a".to_string())).await,
            Response::Nil
        );
        assert_eq!(std::fs::read_to_string(&path).unwrap(), "DEL a\n");
    }

    #[tokio::test]
    async fn a_service_with_no_log_still_answers() {
        let service = Service::in_memory();
        assert!(service.log().is_none());
        assert_eq!(service.apply(&set("a", "1")).await, Response::Ok);
        assert_eq!(service.apply(&Request::Count).await, Response::Count(1));
    }
}
$ cat src/lib.rs
//! kvd: a key-value server with a line protocol.
//!
//! The library is the whole service: the protocol, the store, the log that outlives the process
//! and the server that puts them together, with `src/main.rs` left to read the arguments and
//! start it. The lessons after this one add the limits and the shutdown.
#![warn(missing_docs)]

pub mod codec;
pub mod log;
pub mod proto;
pub mod server;
pub mod service;
pub mod store;
$ cargo test -q --offline --lib service:: 2>&1 | tail -n 5

running 5 tests
.....
test result: ok. 5 passed; 0 failed; 0 ignored; 0 measured; 30 filtered out; finished in 0.01s
```

- `Service` is the store and the log in one place, and it exists so that `connection` can call one method and not think about ordering. Twelve lines of logic, and every line is a decision the spec made.
- `log: Option<Log>` is how a service with no log is said. `Service::in_memory` is that, and it is what the four server tests from lesson 2 use: they are about framing and sessions, and a file would only make them slower and flakier. The spec does not offer a no-log mode on the command line, and nothing stops a later lesson from adding one.
- `Service::open` is replay-then-open, in that order, and it returns the `Replay` so that `main` can print it. The store is built, filled from the log, and then handed to the `Service` that will keep it.
- `apply` is the write-ahead rule as a let chain: if this request changes the store, and there is a log, and the append failed, then the answer is an error and the store is not touched. Each `&&` adds a condition that may bind a name — `log`, then `e` — which is let chains in edition 2024, and the alternative is three levels of `if let` and a reader who has lost the thread.
- The order is the promise. The log is written first, so the only way to answer `OK` is for the change to be on disk. If the append fails, the client is told `ERR` and the key is not in the store either, so the memory and the log still agree with each other: the change simply didn't happen.
- The other order — change the store, then log it — would answer `OK` for a change that is in memory only. A restart would lose it, and the client that was told `OK` would be the one to find out.
- `Response::Err` for a log that can't be written keeps the connection, which is the spec's rule for an error about one line. An operator watching the log fill its disk gets `ERR` on every write and `COUNT` still answering: a read-only service is a better failure than a dead one.
- A `DEL` of a key that isn't there is logged all the same, and there is a test for it. `is_change` is about the kind of request, not about what it did, and finding out what it did would mean taking the store's lock before the log's — the two-lock order this design is careful not to have. The cost is a line in the log that changes nothing on replay; the fix, if a log of deletes of nothing ever became a problem, is the compaction this capstone doesn't do.
- The five tests are the five sentences: a change is on disk before it is answered, a restart reads the log back, what doesn't change the store isn't logged, a delete that deleted nothing is logged all the same, and a service with no log still answers.
- `drop(service)` in the restart test is deliberate: the second `Service::open` is the restart, and dropping the first one closes its file. The test reads the log through a brand new store and asserts the count — which is the whole feature, in six lines, with no process started.

## The server holds a service

```console runnable
$ cargo fmt && sed -n '/^pub async fn serve/,/^}$/p' src/server.rs
pub async fn serve(listener: TcpListener, service: Arc<Service>) -> io::Result<()> {
    loop {
        let (socket, peer) = listener.accept().await?;
        let service = Arc::clone(&service);
        tokio::spawn(async move {
            if let Err(e) = connection(socket, service).await {
                eprintln!("kvd: {peer}: {e}");
            }
        });
    }
}
$ sed -n '/^pub async fn connection/,/^}$/p' src/server.rs
pub async fn connection(socket: TcpStream, service: Arc<Service>) -> Result<(), CodecError> {
    let mut frames = Framed::new(socket, Codec);
    while let Some(frame) = frames.next().await {
        let request = match frame? {
            Ok(request) => request,
            Err(bad) => {
                frames.send(Response::Err(bad.to_string())).await?;
                continue;
            }
        };
        let quit = request == Request::Quit;
        frames.send(service.apply(&request).await).await?;
        if quit {
            break;
        }
    }
    Ok(())
}
$ cargo test -q --offline --lib server:: 2>&1 | tail -n 5

running 4 tests
....
test result: ok. 4 passed; 0 failed; 0 ignored; 0 measured; 31 filtered out; finished in 0.00s
```

- Six lines of `src/server.rs` change and nothing moves. `Store` becomes `Service` in the two signatures, the `Arc` that is cloned per connection is a `Service`, and the tests build `Service::in_memory()`.
- `frames.send(service.apply(&request).await).await?` is the one line with something new in it: two awaits, because the answer now involves a disk. The inner one is the service writing its log; the outer one is the socket taking the line. At each of them this task is suspended and the runtime is free to serve every other connection — which is the difference between a server that does durable writes and a server that blocks on them.
- `connection` did not learn about logs, paths or files, and that is the point of the `Service`: the I/O half of this program still knows the protocol and nothing else. The four tests that were written against a store pass against a service with one word changed.

## The binary

```console runnable
$ cat src/main.rs
//! The `kvd` server: read the arguments, replay the log, bind the address, serve until it is stopped.

use clap::Parser;
use kvd::{server, service::Service};
use std::{net::SocketAddr, path::PathBuf, process::ExitCode, sync::Arc};
use tokio::net::TcpListener;

/// A key-value server with a line protocol
#[derive(Debug, Parser)]
#[command(version, about)]
struct Args {
    /// The address to listen on
    #[arg(long, value_name = "ADDR", default_value = "127.0.0.1:8080")]
    addr: SocketAddr,

    /// The log of changes to replay on start and append to
    #[arg(long, value_name = "PATH", default_value = "kvd.log")]
    log: PathBuf,
}

#[tokio::main]
async fn main() -> ExitCode {
    let args = Args::parse();
    let (service, replay) = match Service::open(&args.log).await {
        Ok(opened) => opened,
        Err(e) => {
            eprintln!("kvd: {}: {e}", args.log.display());
            return ExitCode::from(2);
        }
    };
    println!(
        "replayed {} changes from {}",
        replay.applied,
        args.log.display()
    );
    if replay.skipped > 0 {
        eprintln!(
            "kvd: {}: {} lines were not a change and were skipped",
            args.log.display(),
            replay.skipped
        );
    }
    let listener = match TcpListener::bind(args.addr).await {
        Ok(listener) => listener,
        Err(e) => {
            eprintln!("kvd: {}: {e}", args.addr);
            return ExitCode::from(2);
        }
    };
    let addr = listener.local_addr().unwrap_or(args.addr);
    println!("kvd {} listening on {addr}", env!("CARGO_PKG_VERSION"));
    if let Err(e) = server::serve(listener, Arc::new(service)).await {
        eprintln!("kvd: {e}");
        return ExitCode::from(1);
    }
    ExitCode::SUCCESS
}
$ cargo build -q --offline && echo built
built
$ ./target/debug/kvd --help
A key-value server with a line protocol

Usage: kvd [OPTIONS]

Options:
      --addr <ADDR>  The address to listen on [default: 127.0.0.1:8080]
      --log <PATH>   The log of changes to replay on start and append to [default: kvd.log]
  -h, --help         Print help
  -V, --version      Print version
```

- `--log PATH` with a default of `kvd.log`, next to `--addr`. A `PathBuf` is what clap hands back for a path, with no parsing to get wrong, and the default is a relative name: the log lands in the directory the server was started in, which is the convention a service manager expects.
- `Service::open` comes before `TcpListener::bind`, and that order is deliberate too. A log that can't be opened — a directory that isn't there, a file that isn't writable — is a reason not to start at all, and finding out before the port is taken means a second copy of the server fails on the port rather than on the log. Exit 2 for both, with the path or the address in the message.
- The replay line goes to standard output because it is part of starting normally; the skipped count goes to standard error because it is a complaint. [[cli-and-io]] drew that line, and a service is a program like any other.
- `Arc::new(service)` is the only place the service is wrapped, and the listener and the service are handed to `server::serve` together. `main` is 57 lines and still has no logic in it that isn't about starting.
- `--help` shows both options with their defaults, which is clap's doing: a default that is printed is a default a reader can trust.

## A log that fills up

```console runnable
$ ./target/debug/kvd > /var/tmp/kvd-out1.log 2>&1 &
$ cat /var/tmp/kvd-out1.log
replayed 0 changes from kvd.log
kvd 0.1.0 listening on 127.0.0.1:8080
$ wc -c kvd.log
0 kvd.log
$ printf 'SET greeting hello world\nSET port 8080\nSET tmp x\nDEL tmp\nCOUNT\nQUIT\n' | nc 127.0.0.1 8080
OK
OK
OK
OK
COUNT 2
BYE
$ cat kvd.log
SET greeting hello world
SET port 8080
SET tmp x
DEL tmp
$ wc -c kvd.log
57 kvd.log
```

- The first start replays 0 changes from a `kvd.log` that doesn't exist yet, which is the empty-log case: `wc -c` says 0 bytes after it, because `create(true)` made the file and nothing has been appended.
- Four changes over one connection: three `SET`s and a `DEL`, each answered `OK`, and `COUNT 2` because one of the keys is gone.
- `cat kvd.log` is the four request lines in the order they arrived. Not a binary format, not a snapshot of the map: the requests themselves. The value with a space in it is one line, the `DEL` is one line, and a client could replay this file by typing it at a fresh server.
- 57 bytes for four changes. The log grows with the writes and not with the data, which is the other half of the trade: a key written a thousand times is a thousand lines, and `COUNT` is still one. That is what compaction would fix, and why every log-structured store has a compactor.

## The restart

```console runnable
$ kill $kvd
$ ss -ltn 'sport = :8080'
State Recv-Q Send-Q Local Address:Port Peer Address:Port
$ ./target/debug/kvd > /var/tmp/kvd-out2.log 2>&1 &
$ cat /var/tmp/kvd-out2.log
replayed 4 changes from kvd.log
kvd 0.1.0 listening on 127.0.0.1:8080
$ printf 'GET greeting\nGET port\nGET tmp\nCOUNT\nQUIT\n' | nc 127.0.0.1 8080
VALUE hello world
VALUE 8080
NIL
COUNT 2
BYE
```

- `kill` with no signal is `SIGTERM`, the process is gone without a word, and `ss` shows what is listening on 8080: nothing but the header. Everything the store held is gone with it. Lesson 5 is what makes that stop being a hard stop.
- The second start replays 4 changes from the same file, and the three `GET`s are the proof: `hello world` is back, `8080` is back, and the key that was deleted is `NIL` — the `DEL` was replayed too, which is why a log of changes and not a log of writes.
- `COUNT 2` on a store that has never been written to in this process. The restart is the test suite's `a_restart_reads_the_log_back`, with a real process and a real socket this time.

## A line that was cut short

```console runnable
$ printf 'PING\nDEL ' >> kvd.log; cat kvd.log; echo
SET greeting hello world
SET port 8080
SET tmp x
DEL tmp
PING
DEL 
$ ./target/debug/kvd > /var/tmp/kvd-out3.log 2>&1 &
$ cat /var/tmp/kvd-out3.log
replayed 4 changes from kvd.log
kvd: kvd.log: 2 lines were not a change and were skipped
kvd 0.1.0 listening on 127.0.0.1:8080
$ printf 'SET after restart\nCOUNT\nQUIT\n' | nc 127.0.0.1 8080
OK
COUNT 3
BYE
$ tail -n 3 kvd.log
PING
DEL 
SET after restart
```

- Two lines appended by hand, and the second one has no newline: a `PING`, which is not a change, and `DEL ` with nothing after it, which is a `DEL` with no key and also only half of whatever was being written. That is what a crash between `write_all` and `sync_data` can leave behind, so the right way to find out what the server does about it is to write one on purpose.
- The start says what happened in two lines: 4 changes replayed, and 2 lines that were not a change and were skipped. The skipped count going to standard error is the point — a service that starts with a clean replay says one line, and one that found something says two.
- The log is opened for appending after the replay, and `ends_mid_line` finds the missing newline and adds it. `SET after restart` then lands on a line of its own: `tail` shows the half line, then the new change, with nothing glued together.
- `COUNT 3` afterwards: the two replayed keys and the new one. The corrupt line cost the log two lines of noise and the store nothing.

## And again

```console runnable
$ ./target/debug/kvd > /var/tmp/kvd-out4.log 2>&1 &
$ cat /var/tmp/kvd-out4.log
replayed 5 changes from kvd.log
kvd: kvd.log: 2 lines were not a change and were skipped
kvd 0.1.0 listening on 127.0.0.1:8080
$ printf 'COUNT\nGET after\nQUIT\n' | nc 127.0.0.1 8080
COUNT 3
VALUE restart
BYE
```

- The third start replays 5 changes — the four from the session and the one made after the half line — and skips the same 2. The change that was written after the corrupt tail is still there, `VALUE restart` is still its value, and `COUNT 3` still counts it.
- Without the newline at open, that last `SET` would have been appended onto `DEL ` to make `DEL SET after restart`, a line with a key that has spaces in it, which the replay would have skipped: a change answered `OK` and then lost, which is exactly the promise the spec made and this lesson is about.
- One byte, written once per open, and the difference is whether a corrupt tail costs two lines or everything after it.

## The tests

```console runnable
$ cargo test --offline 2>&1 | grep -E 'Running|Doc-tests|^running|^test result|^all doctests'
     Running unittests src/lib.rs (target/debug/deps/kvd-fd93b8221fa32958)
running 35 tests
test result: ok. 35 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.02s
     Running unittests src/main.rs (target/debug/deps/kvd-f77b93378a18bd0b)
running 0 tests
test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
   Doc-tests kvd
running 1 test
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
all doctests ran in 0.47s; merged doctests compilation took 0.46s
```

- 35 unit tests and the doc test: eight for the words, eight for the frames, five for the store, five for the log, five for the service, four for the server. Every one of them runs without a process, a port or a signal, and the whole suite is a hundredth of a second.
- `grep` over the output rather than the whole thing, because what matters here is the shape: one test binary for the library, one for the binary with nothing in it, and the documentation.

## Clean

```console runnable
$ cargo clippy -q --offline --all-targets -- -D warnings && echo clippy clean
clippy clean
$ cargo fmt --check && echo formatted
formatted
$ wc -l src/*.rs Cargo.toml
  181 src/codec.rs
   13 src/lib.rs
  198 src/log.rs
   57 src/main.rs
  262 src/proto.rs
  138 src/server.rs
  144 src/service.rs
  106 src/store.rs
   11 Cargo.toml
 1110 total
```

- Clippy with warnings as errors over every target, and rustfmt agreeing.
- 1111 lines, and the two new files are 199 and 144 of them. The log is the longest file in the project after the protocol, and more than half of it is tests.
- What the service still cannot do: refuse a connection when it already has too many, let go of a client that connected and said nothing, or stop on ctrl-c without dropping what was in flight. The next lesson is the first two.
## Check yourself

```quiz
id: the-other-mutex
question: "The store's map is behind a `std::sync::Mutex` and the log's file is behind a `tokio::sync::Mutex`. What makes the file the one that needs the async lock?"
options:
  - text: "The guard is held across two awaits — the write and the sync — and a blocking guard held across an await parks a worker thread, when it compiles at all"
    correct: true
  - text: "Files are slower than maps, and the async mutex is faster"
    why: "The async mutex is the slower of the two. It is chosen for what the task does while holding it, not for speed."
  - text: "`tokio::fs::File` can only be used behind a tokio lock"
    why: "It can be used behind any lock, or none. The question is what happens to the thread while the lock is held."
explain: "`std::sync::MutexGuard` isn't `Send`, so holding one across an await in a spawned task doesn't compile — the compiler is enforcing the rule from lesson 2."
```

```quiz
id: two-promises
question: "`append` calls `write_all` and then `sync_data`, with no `flush` in between. Why is the `flush` not needed?"
options:
  - text: "`sync_data` completes the write that is in flight before it syncs, so a flush first would do nothing"
    correct: true
  - text: "`tokio::fs::File` has no buffer of its own, so there is never anything to flush"
    why: "It copies the bytes and sets a write going on the blocking pool. There is something in flight; `sync_data` waits for it."
  - text: "`write_all` already flushes, because it loops until every byte is written"
    why: "It loops until every byte is handed over, which is not the same as waiting for the write to land."
explain: "Against a socket or a buffered writer, `flush` is the call that matters. Against a tokio file with a sync after it, it is a no-op."
```

```quiz
id: replay-into-what
question: "`Log::replay` takes a `&Store` rather than a `&Service`. What does that shape prevent?"
options:
  - text: "The replay writing every line it reads back into the log, which would double the log on every restart"
    correct: true
  - text: "The replay taking the file's lock while it is already held"
    why: "The replay runs before the `Log` exists, so there is no lock to take."
  - text: "The replay answering requests that aren't changes"
    why: "It skips those because of `is_change`, not because of the type it was given."
explain: "The type says what the function is allowed to touch. A `Store` has no log to append to, so the bug can't be written."
```

```quiz
id: which-order
question: "`Service::apply` appends to the log and then changes the store. What goes wrong if those two are swapped?"
options:
  - text: "A client can be answered `OK` for a change that is only in memory, and a restart loses it"
    correct: true
  - text: "The store and the log could disagree about the order two clients' changes happened in"
    why: "One lock per side and one request at a time per connection; the order is kept either way. The problem is the promise, not the order."
  - text: "Nothing: the answer goes out after both, so the client can't tell"
    why: "It can tell by restarting the server and finding its key gone."
explain: "Write-ahead means the disk learns first. The answer is only as good as what is already on disk when it goes out."
```

```quiz
id: no-log-yet
question: "`Log::replay` answers a log file that isn't there with `Ok(Replay::default())`. Why is that not an error?"
options:
  - text: "The first start of a server has nothing to replay, and `ErrorKind::NotFound` is how that is told apart from a failure that really should stop the start"
    correct: true
  - text: "Because the file is created by `Log::open` a moment later anyway, so the error would be stale"
    why: "True, and it is why the order works — but an error returned here would still have stopped the start before `open` ran."
  - text: "Because `Replay::default()` is also what an empty file gives, so the two cases are the same"
    why: "They give the same counts, but the code has to decide that a missing file is allowed. That decision is the arm."
explain: "A permission error on the same path is still an error. Only `NotFound` is the empty case."
```

```quiz
id: the-missing-newline
question: "`Log::open` appends a newline when the file doesn't end with one. What does that one byte prevent?"
options:
  - text: "The next change being glued onto the half-written line, which would make it a line the replay skips — losing a change that was answered `OK`"
    correct: true
  - text: "The replay reading the half line as a change and applying it"
    why: "`Request::parse` rejects it either way, and it is counted as skipped. The danger is what gets appended after it."
  - text: "The log growing without end when a client reconnects"
    why: "Unrelated: the log grows with changes, and only compaction would shrink it."
explain: "The corrupt tail costs two skipped lines. Without the newline it would cost every change made after it."
```

## Your turn

```task
id: the-log
title: Append it, then read it back
goal: |
  `~/lab/kvd` has the service, the server, the binary and all thirty-five tests, and `Log::append` and `Log::replay` are both `todo!`. Make them pass, without changing them.

  - `append` writes the request's own line and has it on the device before it returns, not only in a buffer on the way there.
  - `replay` reads the file a line at a time, applies the changes to the store it was given, and counts the lines that were not a change.
  - A log file that isn't there is an empty one, not a failure.
  - `cargo clippy --all-targets -- -D warnings` stays clean.
hints:
  - "`format!(\"{request}\\n\")` is the whole file format: lesson 1's `Display`, and a newline."
  - "`write_all` hands the bytes to the write that is in flight, and `sync_data` waits for that write and then for the device. Both, in that order."
  - "`File::open` on a path that isn't there gives an error whose `kind()` is `ErrorKind::NotFound`, which is the one case that isn't a failure."
  - "`BufReader::new(file).lines()` then `next_line().await?` gives each line with its newline already off, and `Request::parse` turns it into the item to match on."
folder: /home/learner/lab/kvd
setup: |
  @include shared/kv.sh
  kv_append_todo
checks:
  - name: the tests are as they were, and all thirty-five pass
    run: |
      cd /home/learner/lab/kvd || exit 0
      grep -q 'fn a_replayed_log_is_the_store_it_came_from' src/log.rs && grep -q 'fn a_log_that_was_cut_short_gets_its_newline' src/log.rs && echo "the tests are there" || echo "a test was changed"
      cargo test --offline > /var/tmp/kv5.test 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/kv5.test)"
      grep -c -E '^test result: ok\. 35 passed' /var/tmp/kv5.test
    expect: |
      the tests are there
      tests pass
      1
    timeout: 300
  - name: a restart finds the keys where it left them
    run: |
      cd /home/learner/lab/kvd || exit 0
      cargo build -q --offline > /var/tmp/kv5.err 2>&1 || { echo "the build fails: $(grep -m 1 -E '^error' /var/tmp/kv5.err)"; exit 0; }
      rm -f /var/tmp/kv5.log /var/tmp/kv5.out
      ./target/debug/kvd --addr 127.0.0.1:0 --log /var/tmp/kv5.log > /var/tmp/kv5.out 2>&1 &
      pid=$!
      i=0
      until grep -q 'listening on' /var/tmp/kv5.out; do
        i=$((i + 1))
        if [ $i -ge 4000 ]; then echo "the server never said it was listening"; cat /var/tmp/kv5.out; kill $pid; exit 0; fi
      done
      port=$(sed -n 's/.*listening on 127.0.0.1://p' /var/tmp/kv5.out)
      printf 'SET greeting hello world\nSET tmp x\nDEL tmp\nQUIT\n' | nc 127.0.0.1 "$port"
      kill $pid
      wait
      cat /var/tmp/kv5.log
      rm -f /var/tmp/kv5.out
      ./target/debug/kvd --addr 127.0.0.1:0 --log /var/tmp/kv5.log > /var/tmp/kv5.out 2>&1 &
      pid=$!
      i=0
      until grep -q 'listening on' /var/tmp/kv5.out; do
        i=$((i + 1))
        if [ $i -ge 4000 ]; then echo "the server never said it was listening"; cat /var/tmp/kv5.out; kill $pid; exit 0; fi
      done
      head -n 1 /var/tmp/kv5.out
      port=$(sed -n 's/.*listening on 127.0.0.1://p' /var/tmp/kv5.out)
      printf 'GET greeting\nGET tmp\nCOUNT\nQUIT\n' | nc 127.0.0.1 "$port"
      kill $pid
    expect: |
      OK
      OK
      OK
      BYE
      SET greeting hello world
      SET tmp x
      DEL tmp
      replayed 3 changes from /var/tmp/kv5.log
      VALUE hello world
      NIL
      COUNT 1
      BYE
    timeout: 300
  - name: clippy is clean, with warnings as errors
    run: |
      cd /home/learner/lab/kvd || exit 0
      cargo clippy -q --offline --all-targets -- -D warnings > /var/tmp/kv5.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/kv5.clippy)"
    expect: "clippy clean"
    timeout: 300
solution: |
  cd /home/learner/lab/kvd
  python3 - <<'PY'
  p = "src/log.rs"
  t = open(p).read()
  t = t.replace('        todo!("append the line")', r"""        let line = format!("{request}\n");
        let mut file = self.file.lock().await;
        file.write_all(line.as_bytes()).await?;
        file.sync_data().await""", 1)
  t = t.replace('        todo!("read the log back")', r"""        let file = match File::open(path.as_ref()).await {
              Ok(file) => file,
              Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(Replay::default()),
              Err(e) => return Err(e),
          };
          let mut lines = BufReader::new(file).lines();
          let mut replay = Replay::default();
          while let Some(line) = lines.next_line().await? {
              match Request::parse(&line) {
                  Ok(request) if request.is_change() => {
                      store.apply(&request);
                      replay.applied += 1;
                  }
                  _ => replay.skipped += 1,
              }
          }
          Ok(replay)""", 1)
  open(p, "w").write(t)
  PY
  cargo fmt
  cargo test
  cargo clippy --all-targets -- -D warnings
```

```task
id: the-write-ahead
title: The disk learns first
goal: |
  `~/lab/kvd` has the log, the server, the binary and all thirty-five tests, and the body of `Service::apply` is a `todo!`. Make them pass, without changing them.

  - A request that changes the store is appended to the log, and only then applied to it.
  - A change the log refused is answered `ERR MESSAGE` and is not in the store either, so the two still agree.
  - A request that changes nothing never reaches the log, and a service with no log answers all the same.
  - `cargo clippy --all-targets -- -D warnings` stays clean.
hints:
  - "`Request::is_change` is the first condition, `self.log` being there is the second, and the append failing is the third."
  - "A let chain joins those with `&&`, and each one may bind a name for the next: `if a && let Some(log) = b && let Err(e) = c.await`."
  - "`Response::Err` takes the message as a `String`, and `format!` with the io error in it is what an operator needs to see."
  - "The last line of the body is the store's own answer, which is what makes this a wrapper and not a second copy of the table."
folder: /home/learner/lab/kvd
setup: |
  @include shared/kv.sh
  kv_apply_todo
checks:
  - name: the tests are as they were, and all thirty-five pass
    run: |
      cd /home/learner/lab/kvd || exit 0
      grep -q 'fn a_change_is_on_disk_before_it_is_answered' src/service.rs && grep -q 'fn what_doesnt_change_the_store_isnt_logged' src/service.rs && echo "the tests are there" || echo "a test was changed"
      cargo test --offline > /var/tmp/kv6.test 2>&1 && echo "tests pass" || echo "cargo test fails: $(grep -m 1 -E 'panicked|^error' /var/tmp/kv6.test)"
      grep -c -E '^test result: ok\. 35 passed' /var/tmp/kv6.test
    expect: |
      the tests are there
      tests pass
      1
    timeout: 300
  - name: only the changes reach the log, and a restart has them
    run: |
      cd /home/learner/lab/kvd || exit 0
      cargo build -q --offline > /var/tmp/kv6.err 2>&1 || { echo "the build fails: $(grep -m 1 -E '^error' /var/tmp/kv6.err)"; exit 0; }
      rm -f /var/tmp/kv6.log /var/tmp/kv6.out
      ./target/debug/kvd --addr 127.0.0.1:0 --log /var/tmp/kv6.log > /var/tmp/kv6.out 2>&1 &
      pid=$!
      i=0
      until grep -q 'listening on' /var/tmp/kv6.out; do
        i=$((i + 1))
        if [ $i -ge 4000 ]; then echo "the server never said it was listening"; cat /var/tmp/kv6.out; kill $pid; exit 0; fi
      done
      port=$(sed -n 's/.*listening on 127.0.0.1://p' /var/tmp/kv6.out)
      printf 'PING\nGET a\nCOUNT\nQUIT\n' | nc 127.0.0.1 "$port"
      wc -c < /var/tmp/kv6.log
      printf 'SET a 1\nDEL a\nSET b 2\nQUIT\n' | nc 127.0.0.1 "$port"
      cat /var/tmp/kv6.log
      kill $pid
      wait
      rm -f /var/tmp/kv6.out
      ./target/debug/kvd --addr 127.0.0.1:0 --log /var/tmp/kv6.log > /var/tmp/kv6.out 2>&1 &
      pid=$!
      i=0
      until grep -q 'listening on' /var/tmp/kv6.out; do
        i=$((i + 1))
        if [ $i -ge 4000 ]; then echo "the server never said it was listening"; cat /var/tmp/kv6.out; kill $pid; exit 0; fi
      done
      head -n 1 /var/tmp/kv6.out
      port=$(sed -n 's/.*listening on 127.0.0.1://p' /var/tmp/kv6.out)
      printf 'COUNT\nGET b\nGET a\nQUIT\n' | nc 127.0.0.1 "$port"
      kill $pid
    expect: |
      PONG
      NIL
      COUNT 0
      BYE
      0
      OK
      OK
      OK
      BYE
      SET a 1
      DEL a
      SET b 2
      replayed 3 changes from /var/tmp/kv6.log
      COUNT 1
      VALUE 2
      NIL
      BYE
    timeout: 300
  - name: clippy is clean, with warnings as errors
    run: |
      cd /home/learner/lab/kvd || exit 0
      cargo clippy -q --offline --all-targets -- -D warnings > /var/tmp/kv6.clippy 2>&1 && echo "clippy clean" || echo "clippy: $(grep -m 1 -E '^(error|warning)' /var/tmp/kv6.clippy)"
    expect: "clippy clean"
    timeout: 300
solution: |
  cd /home/learner/lab/kvd
  python3 - <<'PY'
  p = "src/service.rs"
  t = open(p).read()
  t = t.replace('        todo!("answer the request, with the change logged first")', r"""        if request.is_change()
              && let Some(log) = &self.log
              && let Err(e) = log.append(request).await
          {
              return Response::Err(format!("the change could not be logged: {e}"));
          }
          self.store.apply(request)""", 1)
  open(p, "w").write(t)
  PY
  cargo fmt
  cargo test
  cargo clippy --all-targets -- -D warnings
```
