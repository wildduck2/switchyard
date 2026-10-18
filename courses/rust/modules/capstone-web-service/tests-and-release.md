---
id: tests-and-release
title: "Tests and the release build"
summary: "The service gets the two kinds of test it has been waiting for: integration tests in tests/ that start the whole thing on a port the operating system picks and drive it over a socket, and clippy over everything with warnings turned into errors. Then the build it would ship with — what --release costs in time and gives back in size, and what three lines in a profile change on top of that."
minutes: 60
objectives:
  - "Start the real router inside a test, on a port of the operating system's choosing"
  - "Give each test a database of its own, and say why an in-memory pool is limited to one connection"
  - "Read a request and its answer back as JSON values rather than the service's own types"
  - "Tell a unit test from an integration test by what each one can see"
  - "Run clippy over tests as well as code, with warnings as errors"
  - "Say what a release build costs and what a release profile changes on top of it"
sources:
  - title: "The Cargo Book, Tests"
    url: https://doc.rust-lang.org/cargo/guide/tests.html
  - title: "The Cargo Book, Profiles"
    url: https://doc.rust-lang.org/cargo/reference/profiles.html
  - title: "tokio, Attribute macro tokio::test"
    url: https://docs.rs/tokio/1.53.3/tokio/attr.test.html
  - title: "SQLite, In-Memory Databases"
    url: https://www.sqlite.org/inmemorydb.html
  - title: "reqwest, Struct reqwest::Client"
    url: https://docs.rs/reqwest/0.12.28/reqwest/struct.Client.html
resources:
  - title: "The Cargo Book, Development dependencies"
    url: https://doc.rust-lang.org/cargo/reference/specifying-dependencies.html#development-dependencies
    kind: reference
    note: "Why reqwest is in the crate's tests and not in the program it ships."
  - title: "Clippy, the lint list"
    url: https://rust-lang.github.io/rust-clippy/master/
    kind: reference
    note: "What `-D warnings` is turning into errors, lint by lint."
---

## Two kinds of test, and one crate shaped for both

A test of this service can go in two places, and the difference is what it can see.

A unit test lives next to the code, inside the module it is about, and can use anything that module has — including the things nobody outside the crate can reach. An integration test lives in `tests/`, is compiled as a crate of its own, and can only use what `eventd` makes public. It is the outside view, which makes it the right place for a test about what the service answers.

The split the first lesson made is what allows the second kind at all. Everything is in the library; `main.rs` is a match over the command line. A test can call `http::router` and start the whole service in-process, which no test of a binary can do.

```console runnable
$ tail -4 Cargo.toml
tracing-subscriber = { version = "0.3.23", features = ["env-filter"] }

[dev-dependencies]
reqwest = { version = "0.12.28", default-features = false, features = ["json"] }
```

One dependency, and it is a development one — compiled for tests and benchmarks, never part of the program that ships. `default-features = false` with `json` turns off the TLS stack and everything else a client usually brings, because this one talks to a service on the loopback address and reads a body back.

## The test file

```console runnable
$ cat tests/api.rs
//! The service, started for real on a port of its own and driven over a socket.
use eventd::http;
use sqlx::sqlite::SqlitePoolOptions;

/// A service of its own, on a port the operating system picks, over a database that is only in
/// memory. Gives back the address to send requests to.
async fn start() -> String {
    let pool = SqlitePoolOptions::new()
        .max_connections(1)
        .connect("sqlite::memory:")
        .await
        .unwrap();
    sqlx::migrate!().run(&pool).await.unwrap();
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = listener.local_addr().unwrap();
    tokio::spawn(async move { axum::serve(listener, http::router(pool)).await.unwrap() });
    format!("http://{address}")
}

/// One event, as a sender would write it.
fn an_event(level: &str, message: &str, bytes: i64) -> serde_json::Value {
    serde_json::json!({
        "at": "2026-10-17T06:03:40Z",
        "level": level,
        "service": "api",
        "message": message,
        "bytes": bytes,
    })
}

#[tokio::test]
async fn health_says_ok() {
    let at = start().await;
    let answer = reqwest::get(format!("{at}/health")).await.unwrap();
    assert_eq!(answer.status(), 200);
    assert_eq!(answer.text().await.unwrap(), r#"{"status":"ok"}"#);
}

#[tokio::test]
async fn an_event_goes_in_and_comes_back() {
    let at = start().await;
    let client = reqwest::Client::new();
    let made = client
        .post(format!("{at}/events"))
        .json(&an_event("error", "the disk is full", 900))
        .send()
        .await
        .unwrap();
    assert_eq!(made.status(), 201);
    let id = made.json::<serde_json::Value>().await.unwrap()["id"]
        .as_i64()
        .unwrap();

    let got: serde_json::Value = reqwest::get(format!("{at}/events/{id}"))
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(got["id"], id);
    assert_eq!(got["level"], "error");
    assert_eq!(got["message"], "the disk is full");
    assert_eq!(got["at"], "2026-10-17T06:03:40Z");
}

#[tokio::test]
async fn a_filter_picks_out_its_own() {
    let at = start().await;
    let client = reqwest::Client::new();
    for (level, message, bytes) in [
        ("error", "the disk is full", 900),
        ("warn", "slow answer", 120),
        ("error", "connection lost", 640),
    ] {
        client
            .post(format!("{at}/events"))
            .json(&an_event(level, message, bytes))
            .send()
            .await
            .unwrap();
    }

    let picked: Vec<serde_json::Value> = client
        .get(format!("{at}/events"))
        .query(&[("where", "level = error and bytes > 700")])
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(picked.len(), 1);
    assert_eq!(picked[0]["message"], "the disk is full");
}

#[tokio::test]
async fn a_filter_that_is_not_one() {
    let at = start().await;
    let answer = reqwest::Client::new()
        .get(format!("{at}/events"))
        .query(&[("where", "levle = error")])
        .send()
        .await
        .unwrap();
    assert_eq!(answer.status(), 400);
    let body: serde_json::Value = answer.json().await.unwrap();
    assert_eq!(body["error"], "no such field: levle");
    assert!(body["detail"].as_str().unwrap().contains('^'));
}
$ cargo build 2>&1 | tail -2
   Compiling eventd v0.1.0 (/home/learner/lab/eventd)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 6m 56s
```

`start` is the whole trick, and it is nine lines.

The pool is `sqlite::memory:`, a database that exists only inside the connection that opened it — which is exactly why `max_connections(1)` is there. A second connection to the same URL is a second, empty database, and the migration that ran on the first would be nowhere to be seen from the second. One connection, one database, one test.

The migration runs the same way it runs in the service, from the same embedded folder, so the schema under the test is the schema in production rather than a copy that drifts.

The listener binds `127.0.0.1:0`. Port 0 means the operating system picks a free one, and `local_addr` says which, so the test builds its URLs from what it got. Tests run in parallel by default, and four of them sharing a fixed port would fight; four of them each asking for a free one never do.

Then `tokio::spawn` puts `axum::serve` on the runtime in the background and the function returns the address. Nothing is cleaned up at the end of a test, and nothing needs to be: the runtime is dropped when the test ends, taking the task and the in-memory database with it.

The four tests are the service's own promises, one each. Health answers. An event goes in with a 201 and comes back by id with what was sent. A filter picks out one of three. A filter that is not one is a 400 whose body has an error naming the field and a detail with carets in it.

Every body is read as a `serde_json::Value`. The temptation is to read it back as `store::Event`, and refusing that is deliberate: a test that deserializes into the service's own types passes whenever the service is self-consistent, even when both sides are wrong together. Reading JSON as JSON is how a test notices that a field was renamed.

## Running them

```console runnable
$ cargo test 2>&1 | tail -22
     Running unittests src/main.rs (target/debug/deps/eventd-2ce1a5b1454c7b44)

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

     Running tests/api.rs (target/debug/deps/api-8206ab64e2406c2f)

running 4 tests
test a_filter_that_is_not_one ... ok
test a_filter_picks_out_its_own ... ok
test an_event_goes_in_and_comes_back ... ok
test health_says_ok ... ok

test result: ok. 4 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.12s

   Doc-tests eventd

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

Three sets of tests ran, and two of them are empty. The first is the binary's own unit tests — there are none, because `main.rs` has nothing in it worth a test. The last is doc-tests, which this crate has none of either. The middle one is `tests/api.rs`, where all four live.

They finish in hundredths of a second, four services and four databases and all. That is the shape to aim for: a test that starts the real thing is only slow when it has to reach outside the process.

```console runnable
$ cargo clippy --all-targets -- -D warnings 2>&1 | tail -3
    Checking reqwest v0.12.28
    Checking eventd v0.1.0 (/home/learner/lab/eventd)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 3m 08s
```

`--all-targets` is the part people forget — without it, clippy checks the library and the binary and skips the tests, which is where sloppy code tends to accumulate. `-D warnings` turns every one of them into an error, so this command is also the one a pipeline runs: it either says `Finished` or it fails the build.

## The build it would ship

```console runnable
$ cargo build --release > /var/tmp/rel.log 2>&1; tail -1 /var/tmp/rel.log
    Finished `release` profile [optimized] target(s) in 12m 41s
$ ls -l target/debug/eventd target/release/eventd | awk '{print $5, $9}'
83204432 target/debug/eventd
7881512 target/release/eventd
```

Two numbers, and they are the whole argument for having two profiles.

The debug build is eighty megabytes and takes seconds. Nearly all of that size is debug information — the tables that let a debugger name a line of your source for a machine address — plus code the compiler did not bother to optimize.

The release build is a tenth of the size and took twelve minutes on this machine, with one compile job at a time. That is the trade: optimization passes cost time at build and give it back at run, every run, for the life of the thing. It is the build to measure, the build to ship, and the wrong build to wait for while you are writing code.

```console runnable
$ tail -5 Cargo.toml

[profile.release]
lto = "thin"
codegen-units = 1
strip = true
$ cargo build --release > /var/tmp/rel2.log 2>&1; tail -1 /var/tmp/rel2.log
    Finished `release` profile [optimized] target(s) in 19m 44s
$ ls -l target/release/eventd | awk '{print $5, $9}'
4807184 target/release/eventd
```

Three lines on top of that, each doing one thing.

`lto = "thin"` lets the optimizer work across crate boundaries — the thin kind does it in parallel and costs much less than the full kind for most of the benefit. `codegen-units = 1` tells the compiler to stop cutting the crate into pieces it can compile in parallel; fewer pieces means better optimization and a slower build. `strip = true` throws away the symbol table, which is what most of the remaining size is.

Nothing in that list changes what the service answers. A stripped binary gives a poorer backtrace when it panics, and that is the only behaviour any of them touch — which is why these belong in a profile, decided once per project, and not in the code.

```quiz
id: one-connection-for-the-test
question: "Why is the test's pool `max_connections(1)`?"
options:
  - text: "An in-memory SQLite database belongs to the connection that opened it, so a second connection would be a second, empty database without the migration"
    correct: true
  - text: "SQLite allows only one connection at a time"
    why: "A file database happily takes several. It is `:memory:` that is per-connection."
  - text: "More connections would make the test slower to start"
    why: "Startup is not the problem; correctness is."
  - text: "`sqlx::migrate!` can only run on a pool of one"
    why: "It runs on any pool. The limit is about which database the rest of the test talks to."
explain: "One connection, one database. With more, the test would see a schema that exists on some connections and not others."
```

```quiz
id: why-port-zero
question: "The listener binds port 0 before the service is spawned. What does that buy?"
options:
  - text: "The operating system picks a free port, so tests running at the same time never collide and nothing is assumed about what is already running"
    correct: true
  - text: "It keeps the service from being reachable from outside the machine"
    why: "That is what the `127.0.0.1` part does."
  - text: "It makes the service start faster"
    why: "Startup is the same either way."
  - text: "It is required by `axum::serve`, which does not bind the listener itself"
    why: "`axum::serve` does take a listener you bound — but any port would satisfy it."
explain: "Bind to 0, ask the listener what you got, build the URLs from that."
```

```quiz
id: reading-the-body-as-value
question: "The tests read every body as `serde_json::Value` rather than into `store::Event`. Why?"
options:
  - text: "A test that uses the service's own types agrees with the service by construction; reading JSON as JSON is how a renamed or missing field gets noticed"
    correct: true
  - text: "`Event` does not derive `Deserialize`, so it cannot be read back"
    why: "True in this crate, and it is a consequence of the design rather than the reason for it."
  - text: "`serde_json::Value` is faster to deserialize"
    why: "It is not, and speed is not what a test of four requests is short of."
  - text: "Integration tests cannot name types from the crate they test"
    why: "They can name any public type. This one chooses not to."
explain: "The test is supposed to be the outside view. Borrowing the inside's types gives that up."
```

```quiz
id: the-two-halves-of-the-lint-run
question: "`cargo clippy --all-targets -- -D warnings` — what does each half add?"
options:
  - text: "`--all-targets` includes the tests and benches, and `-D warnings` makes every lint an error so the command fails rather than prints"
    correct: true
  - text: "`--all-targets` builds for every platform, and `-D warnings` hides warnings from dependencies"
    why: "Targets here means the crate's own build targets — lib, bin, tests, examples, benches."
  - text: "`--all-targets` runs the tests as well as linting them"
    why: "Clippy checks; it does not run tests."
  - text: "They are the same thing written twice, for older versions of cargo"
    why: "They do different jobs, and both are usually wanted."
explain: "Without the first, test code is never linted; without the second, nothing stops a warning from being ignored forever."
```

```quiz
id: what-stripping-removes
question: "Which of these does `strip = true` change about the running program?"
options:
  - text: "Its backtraces: without a symbol table a panic cannot name the functions it came through"
    correct: true
  - text: "Its answers, because panic messages are removed"
    why: "Panic messages are strings in the binary, not symbols, and they stay."
  - text: "Its speed, because less of it has to be loaded"
    why: "Symbol tables are not loaded into memory to run the code."
  - text: "Nothing at all, under any circumstances"
    why: "Size and backtraces both change. Only the answers stay the same."
explain: "The answers are the same; what is lost is the ability to read a crash."
```

```quiz
id: integration-tests-see-the-library
question: "The integration tests live in `tests/` and start the whole service. What makes that possible, and what can they not reach?"
options:
  - text: "Everything is in the library, so a separate test crate can call `http::router` — and nothing in `main.rs` is reachable, which is why it is a match over the command line and nine lines of serving"
    correct: true
  - text: "A test crate can reach any item in the package, including the binary's, as long as it is in the same workspace"
    correct: false
  - text: "The `tests/` folder is compiled into the binary, so it sees everything the binary does"
    correct: false
  - text: "Nothing special: integration tests start the compiled binary as a subprocess"
    correct: false
explain: "The split made in the first lesson is what the last lesson spends. A binary that holds logic is a binary whose logic can only be tested by running it."
```

```task
id: a-test-for-the-fallback
title: A test for the path that is not there
goal: |
  The router answers every unknown path with a 404 and a body of its own, and nothing in `tests/api.rs` says so. Add a test that does.

  - It is an integration test like the others: start the service, ask for a path the router has no route for, and check both the status and the body.
  - The body is the service's own, not axum's: a JSON object whose `error` is `no such route`.
hints:
  - "`start()` is already there; the test is four lines after it."
  - "`reqwest::get` is enough for a request with no body, and `answer.json::<serde_json::Value>()` reads the answer."
  - "Name it for what it is about — the check looks for a test that passes, not for a particular name."
folder: /home/learner/lab/eventd
setup: |
  @include shared/lib.sh
  eventd_pkg
  eventd_base
  eventd_store
  eventd_http
  eventd_filter
  eventd_obs
  eventd_tests
checks:
  - name: the tests pass, and there are more of them than there were
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/eventd || exit 1
      if out=$(cargo test --test api --offline 2>&1); then
        printf '%s\n' "$out" | grep -c '^test .* ok$'
      else
        printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|^test result' | head -20
      fi
    expect: |
      5
    timeout: 300
  - name: a path the router does not have is the one being tested
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/eventd || exit 1
      grep -c 'no such route' tests/api.rs
      eventd_up || exit 0
      req GET /nowhere
      stop_bin
    expect: |
      1
      {"error":"no such route"}
      404
    timeout: 300
solution: |
  cd /home/learner/lab/eventd
  cat >> tests/api.rs <<'RS'

  #[tokio::test]
  async fn nothing_at_that_path() {
      let at = start().await;
      let answer = reqwest::get(format!("{at}/nowhere")).await.unwrap();
      assert_eq!(answer.status(), 404);
      let body: serde_json::Value = answer.json().await.unwrap();
      assert_eq!(body["error"], "no such route");
  }
  RS
```

```task
id: two-tests-beside-the-code
title: Two tests beside the code
goal: |
  The filter module has no tests of its own, and it is the part of the service with the most rules in it. Add a `#[cfg(test)] mod tests` at the bottom of `src/filter.rs` with exactly these two:

  - `a_clause_binds_its_values`: parsing `level = error and bytes > 700` and turning it into SQL gives the clause `(level = ? AND bytes > ?)` and two values — the text `error` and the number 700, in that order.
  - `a_mistake_points_at_the_field`: parsing `levle = error` fails with the message `no such field: levle` over the span 0 to 5.

  Both must pass with `cargo test --lib`, and the rest of the crate keeps building.
hints:
  - "`use super::*;` at the top of the module is how a test gets at the file it is in — including the parts that are not public."
  - "`to_sql` gives back a tuple; destructure it and assert on each half."
  - "A `Vec<Value>` compares equal to an array of values, so the second assertion can be written in one line."
  - "`parse(…).unwrap_err()` is the short way to the `Mistake`, and `Span` derives `PartialEq` for the comparison."
folder: /home/learner/lab/eventd
setup: |
  @include shared/lib.sh
  eventd_pkg
  eventd_base
  eventd_store
  eventd_http
  eventd_filter
  eventd_obs
checks:
  - name: both tests are there and both pass
    run: |
      @include shared/lib.sh
      cd /home/learner/lab/eventd || exit 1
      if out=$(cargo test --lib --offline 2>&1); then
        printf '%s\n' "$out" | grep -oE '(a_clause_binds_its_values|a_mistake_points_at_the_field) \.\.\. ok' | sort
      else
        printf '%s\n' "$out" | grep -E '^(error|---- )|panicked at|left:|right:|^test result' | head -20
      fi
    expect: |
      a_clause_binds_its_values ... ok
      a_mistake_points_at_the_field ... ok
    timeout: 300
  - name: the service still builds and answers
    run: |
      @include shared/lib.sh
      eventd_up || exit 0
      seed_events
      ids 'level = error and bytes > 700'
      filter /events 'levle = error'
      stop_bin
    expect: |
      1
      {"detail":"levle = error\n^^^^^","error":"no such field: levle"}
      400
    timeout: 300
solution: |
  cd /home/learner/lab/eventd
  cat >> src/filter.rs <<'RS'

  #[cfg(test)]
  mod tests {
      use super::*;

      #[test]
      fn a_clause_binds_its_values() {
          let expr = parse("level = error and bytes > 700").unwrap();
          let (sql, values) = to_sql(&expr);
          assert_eq!(sql, "(level = ? AND bytes > ?)");
          assert_eq!(values, [Value::Text("error".to_string()), Value::Num(700)]);
      }

      #[test]
      fn a_mistake_points_at_the_field() {
          let m = parse("levle = error").unwrap_err();
          assert_eq!(m.message, "no such field: levle");
          assert_eq!(m.span, Span { start: 0, end: 5 });
      }
  }
  RS
```
