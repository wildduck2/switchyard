# pages DIR: writes the Book's two pages into DIR: hello.html, Listing 21-4, and 404.html, Listing 21-8
pages() {
  cat > "$1/hello.html" <<'HTML'
<!DOCTYPE html>
<html lang="en">
  <head>
    <meta charset="utf-8">
    <title>Hello!</title>
  </head>
  <body>
    <h1>Hello!</h1>
    <p>Hi from Rust</p>
  </body>
</html>
HTML
  cat > "$1/404.html" <<'HTML'
<!DOCTYPE html>
<html lang="en">
  <head>
    <meta charset="utf-8">
    <title>Hello!</title>
  </head>
  <body>
    <h1>Oops!</h1>
    <p>Sorry, I don't know what you're asking for.</p>
  </body>
</html>
HTML
}

# hello N [DIR]: makes DIR, /home/learner/lab/hello by default, as step N of the project leaves it,
# unless a package is already there. 0 is cargo new; 1 is Listing 21-9, with its two pages; 2 adds
# /sleep, Listing 21-10; 3 serves with the ThreadPool of Listing 21-20, in src/lib.rs; 4 shuts the
# pool down after two requests, Listings 21-24 and 21-25.
hello() {
  dir=${2:-/home/learner/lab/hello}
  [ -e "$dir/Cargo.toml" ] && return 0
  mkdir -p "${dir%/*}" && (cd "${dir%/*}" && cargo new -q "${dir##*/}") || return 1
  [ "$1" -ge 1 ] && pages "$dir"
  case $1 in
  1) cat > "$dir/src/main.rs" <<'RS'
use std::{
    fs,
    io::{BufReader, prelude::*},
    net::{TcpListener, TcpStream},
};

fn main() {
    let listener = TcpListener::bind("127.0.0.1:8080").unwrap();

    for stream in listener.incoming() {
        let stream = stream.unwrap();

        handle_connection(stream);
    }
}

fn handle_connection(mut stream: TcpStream) {
    let buf_reader = BufReader::new(&stream);
    let request_line = buf_reader.lines().next().unwrap().unwrap();

    let (status_line, filename) = if request_line == "GET / HTTP/1.1" {
        ("HTTP/1.1 200 OK", "hello.html")
    } else {
        ("HTTP/1.1 404 NOT FOUND", "404.html")
    };

    let contents = fs::read_to_string(filename).unwrap();
    let length = contents.len();

    let response = format!("{status_line}\r\nContent-Length: {length}\r\n\r\n{contents}");

    stream.write_all(response.as_bytes()).unwrap();
}
RS
  ;;
  2|3|4) cat > "$dir/src/main.rs" <<'RS'
use std::{
    fs,
    io::{BufReader, prelude::*},
    net::{TcpListener, TcpStream},
    thread,
    time::Duration,
};

fn main() {
    let listener = TcpListener::bind("127.0.0.1:8080").unwrap();

    for stream in listener.incoming() {
        let stream = stream.unwrap();

        handle_connection(stream);
    }
}

fn handle_connection(mut stream: TcpStream) {
    let buf_reader = BufReader::new(&stream);
    let request_line = buf_reader.lines().next().unwrap().unwrap();

    let (status_line, filename) = match &request_line[..] {
        "GET / HTTP/1.1" => ("HTTP/1.1 200 OK", "hello.html"),
        "GET /sleep HTTP/1.1" => {
            thread::sleep(Duration::from_secs(5));
            ("HTTP/1.1 200 OK", "hello.html")
        }
        _ => ("HTTP/1.1 404 NOT FOUND", "404.html"),
    };

    let contents = fs::read_to_string(filename).unwrap();
    let length = contents.len();

    let response = format!("{status_line}\r\nContent-Length: {length}\r\n\r\n{contents}");

    stream.write_all(response.as_bytes()).unwrap();
}
RS
  ;;
  esac
  [ "$1" -ge 3 ] || return 0
  # the crate's name: the folder's, with - as _
  crate=$(printf '%s' "${dir##*/}" | tr - _)
  sed -i -e "1i use $crate::ThreadPool;" \
    -e 's/^    let listener = TcpListener::bind("127.0.0.1:8080").unwrap();$/&\n    let pool = ThreadPool::new(4);/' \
    -e 's/^        handle_connection(stream);$/        pool.execute(|| {\n            handle_connection(stream);\n        });/' \
    "$dir/src/main.rs"
  cat > "$dir/src/lib.rs" <<'RS'
use std::{
    sync::{Arc, Mutex, mpsc},
    thread,
};

pub struct ThreadPool {
    workers: Vec<Worker>,
    sender: mpsc::Sender<Job>,
}

type Job = Box<dyn FnOnce() + Send + 'static>;

impl ThreadPool {
    /// Create a new ThreadPool.
    ///
    /// The size is the number of threads in the pool.
    ///
    /// # Panics
    ///
    /// The `new` function will panic if the size is zero.
    pub fn new(size: usize) -> ThreadPool {
        assert!(size > 0);

        let (sender, receiver) = mpsc::channel();

        let receiver = Arc::new(Mutex::new(receiver));

        let mut workers = Vec::with_capacity(size);

        for id in 0..size {
            workers.push(Worker::new(id, Arc::clone(&receiver)));
        }

        ThreadPool { workers, sender }
    }

    pub fn execute<F>(&self, f: F)
    where
        F: FnOnce() + Send + 'static,
    {
        let job = Box::new(f);

        self.sender.send(job).unwrap();
    }
}

struct Worker {
    id: usize,
    thread: thread::JoinHandle<()>,
}

impl Worker {
    fn new(id: usize, receiver: Arc<Mutex<mpsc::Receiver<Job>>>) -> Worker {
        let thread = thread::spawn(move || {
            loop {
                let job = receiver.lock().unwrap().recv().unwrap();

                println!("Worker {id} got a job; executing.");

                job();
            }
        });

        Worker { id, thread }
    }
}
RS
  [ "$1" -ge 4 ] || return 0
  sed -i -e 's/^    for stream in listener.incoming() {$/    for stream in listener.incoming().take(2) {/' \
    -e '/^        });$/{n;s/^    }$/    }\n\n    println!("Shutting down.");/}' \
    "$dir/src/main.rs"
  cat > "$dir/src/lib.rs" <<'RS'
use std::{
    sync::{Arc, Mutex, mpsc},
    thread,
};

pub struct ThreadPool {
    workers: Vec<Worker>,
    sender: Option<mpsc::Sender<Job>>,
}

type Job = Box<dyn FnOnce() + Send + 'static>;

impl ThreadPool {
    /// Create a new ThreadPool.
    ///
    /// The size is the number of threads in the pool.
    ///
    /// # Panics
    ///
    /// The `new` function will panic if the size is zero.
    pub fn new(size: usize) -> ThreadPool {
        assert!(size > 0);

        let (sender, receiver) = mpsc::channel();

        let receiver = Arc::new(Mutex::new(receiver));

        let mut workers = Vec::with_capacity(size);

        for id in 0..size {
            workers.push(Worker::new(id, Arc::clone(&receiver)));
        }

        ThreadPool {
            workers,
            sender: Some(sender),
        }
    }

    pub fn execute<F>(&self, f: F)
    where
        F: FnOnce() + Send + 'static,
    {
        let job = Box::new(f);

        self.sender.as_ref().unwrap().send(job).unwrap();
    }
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

struct Worker {
    id: usize,
    thread: thread::JoinHandle<()>,
}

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
RS
}

# hello_async N [DIR]: makes DIR, /home/learner/lab/hello-async by default, a package with tokio and
# the two pages, unless a package is already there. 0 is the std server of Listing 21-10; 1 is the
# same server on tokio; 2 is 1 on the current_thread runtime, with a blocking std::thread::sleep for
# /sleep; 3 is 1 with tokio-util, shutting down on Ctrl-C after the connections in progress.
hello_async() {
  dir=${2:-/home/learner/lab/hello-async}
  [ -e "$dir/Cargo.toml" ] && return 0
  hello 2 "$dir" || return 1
  echo 'tokio = { version = "1.53.3", features = ["full"] }' >> "$dir/Cargo.toml"
  [ "$1" = 3 ] && echo 'tokio-util = { version = "0.7.20", features = ["rt"] }' >> "$dir/Cargo.toml"
  [ "$1" -ge 1 ] || return 0
  cat > "$dir/src/main.rs" <<'RS'
use std::time::Duration;

use tokio::{
    fs,
    io::{AsyncBufReadExt, AsyncWriteExt, BufReader},
    net::{TcpListener, TcpStream},
    time,
};

#[tokio::main]
async fn main() {
    let listener = TcpListener::bind("127.0.0.1:8080").await.unwrap();

    loop {
        let (stream, _) = listener.accept().await.unwrap();

        tokio::spawn(handle_connection(stream));
    }
}

async fn handle_connection(mut stream: TcpStream) {
    let buf_reader = BufReader::new(&mut stream);
    let request_line = buf_reader.lines().next_line().await.unwrap().unwrap();

    let (status_line, filename) = match &request_line[..] {
        "GET / HTTP/1.1" => ("HTTP/1.1 200 OK", "hello.html"),
        "GET /sleep HTTP/1.1" => {
            time::sleep(Duration::from_secs(5)).await;
            ("HTTP/1.1 200 OK", "hello.html")
        }
        _ => ("HTTP/1.1 404 NOT FOUND", "404.html"),
    };

    let contents = fs::read_to_string(filename).await.unwrap();
    let length = contents.len();

    let response = format!("{status_line}\r\nContent-Length: {length}\r\n\r\n{contents}");

    stream.write_all(response.as_bytes()).await.unwrap();
}
RS
  case $1 in
  2) sed -i -e 's/^use std::time::Duration;$/use std::{thread, time::Duration};/' -e '/^    time,$/d' \
    -e 's/^#\[tokio::main\]$/#[tokio::main(flavor = "current_thread")]/' \
    -e 's/^            time::sleep(Duration::from_secs(5)).await;$/            thread::sleep(Duration::from_secs(5));/' \
    "$dir/src/main.rs" ;;
  3) sed -i -e 's/^    time,$/    signal, time,/' -e 's/^};$/&\nuse tokio_util::task::TaskTracker;/' \
    -e '/^    let listener = TcpListener::bind/,/^}$/d' "$dir/src/main.rs"
    sed -i '/^async fn main() {$/r /dev/stdin' "$dir/src/main.rs" <<'RS'
    let listener = TcpListener::bind("127.0.0.1:8080").await.unwrap();
    let tracker = TaskTracker::new();

    let shutdown = signal::ctrl_c();
    tokio::pin!(shutdown);

    loop {
        tokio::select! {
            accepted = listener.accept() => {
                let (stream, _) = accepted.unwrap();

                tracker.spawn(handle_connection(stream));
            }
            _ = &mut shutdown => {
                println!("Shutting down.");
                break;
            }
        }
    }

    // stop listening, then wait for the connections in progress
    drop(listener);
    tracker.close();
    tracker.wait().await;

    println!("Every connection is done.");
}
RS
    ;;
  esac
}

# start_bin PROGRAM PORT: starts PROGRAM, a server, in the background, in the current folder, with
# its output in /var/cache/sy-grade/server-PORT.log, and waits for it to listen on PORT; stop_bin
# stops it
start_bin() {
  bin=
  if ss -ltn "sport = :$2" | grep -q LISTEN; then
    echo "something already listens on port $2: stop the server you started there (Ctrl-C), then check again"
    return 1
  fi
  "$1" > "/var/cache/sy-grade/server-$2.log" 2>&1 &
  bin=$!
  tries=0
  until ss -ltn "sport = :$2" | grep -q LISTEN; do
    tries=$((tries + 1))
    if [ $tries -ge 100 ] || ! kill -0 "$bin" 2>/dev/null; then
      echo "the server didn't listen on port $2:"
      tail -n 3 "/var/cache/sy-grade/server-$2.log"
      return 1
    fi
    sleep 0.1
  done
}
stop_bin() {
  [ -n "$bin" ] || return 0
  kill "$bin" 2>/dev/null
  wait "$bin" 2>/dev/null
  bin=
}
# ended_bin: waits up to 15 seconds for the server start_bin started to end by itself, and prints its
# exit status; one still running is stopped. An ended child stays a zombie until wait, so kill -0
# can't tell: ps's state can
ended_bin() {
  tries=0
  while [ $tries -lt 150 ]; do
    case $(ps -o stat= -p "$bin" 2>/dev/null) in Z* | '') break ;; esac
    tries=$((tries + 1))
    sleep 0.1
  done
  if [ $tries -ge 150 ]; then
    echo "still running 15 seconds later"
    stop_bin
    return
  fi
  wait "$bin"
  echo "exit status: $?"
  bin=
}
