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
# unless a package is already there. 0 is cargo new; 1 is Listing 21-9, with its two pages.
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
