---
id: logging-and-tracing
title: "Logging and tracing"
summary: "`eprintln!` is always on, and says nothing about where it came from. This lesson instruments a small program twice. First with the `log` facade, whose macros give every message a level and a target, and `env_logger`, which prints them and filters them with `RUST_LOG`. Then with `tracing`: events with typed fields, spans that give every event the context it happened in, `#[instrument]` on a function, and `tracing-subscriber`'s fmt output, its `EnvFilter` and its JSON."
minutes: 45
objectives:
  - "Explain what a logging facade is, why a library depends only on `log` or `tracing`, and why nothing is printed until the binary installs a logger or a subscriber"
  - "Log with the five level macros and a custom target, install `env_logger`, and filter its output with `RUST_LOG`: by level, by target, by prefix and by a regex on the message"
  - "Record `tracing` events with fields, using `?` for `Debug` and `%` for `Display`, and give them context with spans: `info_span!` with `.entered()`, and `#[instrument]` with `skip`, `fields`, `ret` and `err`"
  - "Configure `tracing-subscriber`'s fmt output: an `EnvFilter` with a default level and span directives, the writer, span close events and JSON"
  - "Keep logs on stderr and the program's output on stdout, and keep a span's guard across an `.await` from producing wrong traces"
sources:
  - title: "Crate log"
    url: https://docs.rs/log/latest/log/
  - title: "Crate env_logger"
    url: https://docs.rs/env_logger/latest/env_logger/
  - title: "Crate tracing"
    url: https://docs.rs/tracing/latest/tracing/
  - title: "tracing: Attribute macro instrument"
    url: https://docs.rs/tracing/latest/tracing/attr.instrument.html
  - title: "Crate tracing_subscriber"
    url: https://docs.rs/tracing-subscriber/latest/tracing_subscriber/
  - title: "tracing_subscriber: Module fmt"
    url: https://docs.rs/tracing-subscriber/latest/tracing_subscriber/fmt/index.html
  - title: "tracing_subscriber: Struct EnvFilter"
    url: https://docs.rs/tracing-subscriber/latest/tracing_subscriber/filter/struct.EnvFilter.html
  - title: "Rust Cookbook: Log Messages"
    url: https://rust-lang-nursery.github.io/rust-cookbook/development_tools/debugging/log.html
resources:
  - title: "tracing examples"
    url: https://github.com/tokio-rs/tracing/tree/v0.1.x/examples
    kind: reference
    note: "Small programs for each part of tracing, on the branch of the 0.1 releases this lesson uses: the fmt formatters, filters, spans across async tasks, and subscribers built from layers."
  - title: "Crate tracing_log"
    url: https://docs.rs/tracing-log/latest/tracing_log/
    kind: reference
    note: "`LogTracer`, the bridge that turns `log` records into `tracing` events. `tracing-subscriber`'s `init()` installs it for you, through its `tracing-log` feature, which is on by default."
---

## A program with something to say

A debugger shows a program's state at one stop. A log shows what it did over a whole run, and it's still there after the program exits, on a server where nobody could have stopped it. The simplest log is `eprintln!`. It has two problems: it's always on, so a line that helps once is noise every other time, and it says nothing about itself. You can't ask for only the warnings, or only one module's lines, without editing the code.

Rust's answer comes in two crates. The code says what happened, with a macro that gives each message a level. A separate crate, chosen once by the program, decides what gets printed, where, and how. The `log` crate is the first half: "The log crate provides a single logging API that abstracts over the actual logging implementation."

The lesson's program is `~/lab/depot`. It reads six order lines and takes each order from a stock of rice and tea:

```console runnable
$ cargo new depot
    Creating binary (application) `depot` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cargo add log
    Updating crates.io index
      Adding log v0.4.34 to dependencies
             Features:
             - alloc
             - kv
             - kv_serde
             - kv_std
             - kv_sval
             - kv_unstable
             - kv_unstable_serde
             - kv_unstable_std
             - kv_unstable_sval
             - max_level_debug
             - max_level_error
             - max_level_info
             - max_level_off
             - max_level_trace
             - max_level_warn
             - release_max_level_debug
             - release_max_level_error
             - release_max_level_info
             - release_max_level_off
             - release_max_level_trace
             - release_max_level_warn
             - serde
             - serde_core
             - std
             - sval
             - sval_ref
             - value-bag
    Updating crates.io index
     Locking 1 package to highest Rust 1.99.0 compatible version
$ cat src/lib.rs
//! A depot: orders read from text, and taken from a stock.

pub mod orders;
pub mod stock;
$ cat src/orders.rs
use log::{debug, warn};

#[derive(Debug, Clone)]
pub struct Order {
    pub id: u32,
    pub item: String,
    pub quantity: u32,
}

/// Reads `id, item, quantity`. A line it can't read is logged and skipped.
pub fn parse(line: &str) -> Option<Order> {
    let parts: Vec<&str> = line.split(',').map(str::trim).collect();
    let [id, item, quantity] = parts[..] else {
        warn!("skipping {line:?}: {} fields, not 3", parts.len());
        return None;
    };
    let (Ok(id), Ok(quantity)) = (id.parse(), quantity.parse()) else {
        warn!("skipping {line:?}: not a number");
        return None;
    };
    debug!("parsed order {id}: {quantity} {item}");
    Some(Order { id, item: item.to_string(), quantity })
}
$ cat src/stock.rs
use std::collections::HashMap;

use log::{error, info, trace};

use crate::orders::Order;

/// Takes an order from the stock, and returns what's left of the item.
pub fn take(stock: &mut HashMap<String, u32>, order: &Order) -> Result<u32, String> {
    trace!("stock before order {}: {stock:?}", order.id);
    let Some(left) = stock.get_mut(&order.item) else {
        error!("order {}: no {} in stock", order.id, order.item);
        return Err(format!("no {} in stock", order.item));
    };
    if *left < order.quantity {
        error!("order {}: wants {} {}, {} left", order.id, order.quantity, order.item, left);
        return Err(format!("{} wanted, {} left", order.quantity, left));
    }
    *left -= order.quantity;
    info!("order {}: took {} {}, {} left", order.id, order.quantity, order.item, left);
    Ok(*left)
}
$ cat src/main.rs
use std::collections::HashMap;

use depot::{orders, stock};

fn main() {
    let mut stock = HashMap::from([("rice".to_string(), 10), ("tea".to_string(), 4)]);
    let lines = ["1, rice, 3", "2, tea, 1", "3, salt, 2", "4, tea, 5", "5, rice", "6, rice, 2"];
    let mut served = 0;
    for line in lines {
        if let Some(order) = orders::parse(line)
            && stock::take(&mut stock, &order).is_ok()
        {
            served += 1;
        }
    }
    println!("served {served} of {} orders", lines.len());
}
$ cargo run -q
served 3 of 6 orders
```

- `cargo new depot` makes a binary package. `cargo add log` adds `log` 0.4.34. Its features all have `-` in front, which means off: `kv` and the other `kv_*` add structured values to a record, `std` and `serde` add support for those crates, and the `max_level_*` and `release_max_level_*` features set a level at compile time, which the end of this section comes back to. `Locking 1 package`: `log` has no dependencies of its own.
- `src/lib.rs` makes the package a library as well as a binary, as in [[modules-and-crates]]. The library is the crate `depot`, with two modules, and `main.rs` uses it as `depot::orders` and `depot::stock`.
- `orders.rs` imports two macros from `log`, `debug!` and `warn!`. `parse` splits a line at the commas and trims each part.
  - `let [id, item, quantity] = parts[..] else { ... }`: a slice pattern in a `let`-`else`. It matches a slice of exactly three parts. Any other count runs the `else` block, which logs a warning and returns `None`.
  - `warn!` takes the same arguments as `format!`. `{line:?}` prints the line with `Debug`, inside quotes, so the warning shows exactly what it skipped.
  - `debug!` at the end reports each order it read.
- `stock.rs` uses three more: `trace!` with the whole stock before each order, `error!` for an item that isn't there and for an order that wants more than is left, and `info!` for an order taken.
- `main` loops over the lines. `if let Some(order) = ... && stock::take(...).is_ok()` is a let chain, from edition 2024: the second condition runs only if the first pattern matched, and it can use `order`. `served` counts the orders that got through.
- `cargo run -q`: `served 3 of 6 orders`, and nothing else. The log macros ran 16 times, and none printed a line.

Nothing printed because the program hasn't picked a logger. The `log` docs: "If no logging implementation is selected, the facade falls back to a “noop” implementation that ignores all log messages." `log` is only the facade: the macros, and a place where one logger can be installed.

Each macro call makes a record with three parts. From the `log` docs: "A log request consists of a target, a level, and a body." The levels, most severe first:

| Macro | Level | For |
| --- | --- | --- |
| `error!` | `ERROR` | Something failed: order 3's item isn't in stock |
| `warn!` | `WARN` | Something's wrong, and the program carried on: a line it skipped |
| `info!` | `INFO` | The normal events of a run: an order taken |
| `debug!` | `DEBUG` | Detail for whoever is working on the code: each order parsed |
| `trace!` | `TRACE` | Everything: the whole stock before each order |

The target is the module path where the macro is, `depot::orders` or `depot::stock`, unless you name another one. A logger filters on both.

The facade is why a library can log at all. If a library printed its own lines, every program that used it would get them, in its format, on its terminal. From the `log` docs: "Libraries should link only to the log crate, and use the provided macros to log whatever information will be useful to downstream consumers." The program, the binary at the top, picks one logger for itself and every library in it. Here the library, `orders` and `stock`, uses `log` only, and the next step installs a logger in `main.rs`.

## env_logger

`env_logger` is a logger that prints records to the terminal and reads what to print from an environment variable, `RUST_LOG`:

```console runnable
$ cargo add env_logger 2>&1 | grep -v -E '^ +Adding [^ ]+ v[0-9.]+$'
    Updating crates.io index
      Adding env_logger v0.11.11 to dependencies
             Features:
             + auto-color
             + color
             + humantime
             + regex
             - kv
             - unstable-kv
    Updating crates.io index
     Locking 36 packages to highest Rust 1.99.0 compatible versions
$ cat src/main.rs
use std::collections::HashMap;

use depot::{orders, stock};

fn main() {
    env_logger::init();
    let mut stock = HashMap::from([("rice".to_string(), 10), ("tea".to_string(), 4)]);
    let lines = ["1, rice, 3", "2, tea, 1", "3, salt, 2", "4, tea, 5", "5, rice", "6, rice, 2"];
    let mut served = 0;
    for line in lines {
        if let Some(order) = orders::parse(line)
            && stock::take(&mut stock, &order).is_ok()
        {
            served += 1;
        }
    }
    println!("served {served} of {} orders", lines.len());
}
$ cargo build -q
$ ./target/debug/depot
[2026-10-15T15:59:51Z ERROR depot::stock] order 3: no salt in stock
[2026-10-15T15:59:51Z ERROR depot::stock] order 4: wants 5 tea, 3 left
served 3 of 6 orders
$ RUST_LOG=info ./target/debug/depot
[2026-10-15T15:59:51Z INFO  depot::stock] order 1: took 3 rice, 7 left
[2026-10-15T15:59:51Z INFO  depot::stock] order 2: took 1 tea, 3 left
[2026-10-15T15:59:51Z ERROR depot::stock] order 3: no salt in stock
[2026-10-15T15:59:51Z ERROR depot::stock] order 4: wants 5 tea, 3 left
[2026-10-15T15:59:51Z WARN  depot::orders] skipping "5, rice": 2 fields, not 3
[2026-10-15T15:59:51Z INFO  depot::stock] order 6: took 2 rice, 5 left
served 3 of 6 orders
$ RUST_LOG=debug ./target/debug/depot
[2026-10-15T15:59:51Z DEBUG depot::orders] parsed order 1: 3 rice
[2026-10-15T15:59:51Z INFO  depot::stock] order 1: took 3 rice, 7 left
[2026-10-15T15:59:51Z DEBUG depot::orders] parsed order 2: 1 tea
[2026-10-15T15:59:51Z INFO  depot::stock] order 2: took 1 tea, 3 left
[2026-10-15T15:59:51Z DEBUG depot::orders] parsed order 3: 2 salt
[2026-10-15T15:59:51Z ERROR depot::stock] order 3: no salt in stock
[2026-10-15T15:59:51Z DEBUG depot::orders] parsed order 4: 5 tea
[2026-10-15T15:59:51Z ERROR depot::stock] order 4: wants 5 tea, 3 left
[2026-10-15T15:59:51Z WARN  depot::orders] skipping "5, rice": 2 fields, not 3
[2026-10-15T15:59:51Z DEBUG depot::orders] parsed order 6: 2 rice
[2026-10-15T15:59:51Z INFO  depot::stock] order 6: took 2 rice, 5 left
served 3 of 6 orders
$ RUST_LOG=trace ./target/debug/depot 2>&1 | head -n 4
[2026-10-15T15:59:51Z DEBUG depot::orders] parsed order 1: 3 rice
[2026-10-15T15:59:51Z TRACE depot::stock] stock before order 1: {"rice": 10, "tea": 4}
[2026-10-15T15:59:51Z INFO  depot::stock] order 1: took 3 rice, 7 left
[2026-10-15T15:59:51Z DEBUG depot::orders] parsed order 2: 1 tea
```

- `cargo add env_logger`: version 0.11.11. The `+` features are on: `color` and `auto-color` colour the level, `humantime` formats the timestamp, and `regex` allows the regex filters below. `Locking 36 packages`: `env_logger` brings dependencies, and Cargo prints an `Adding` line for each one it locks. The `grep -v` leaves those lines out here.
- `env_logger::init()` is the first line of `main`. It installs the logger for the whole program. It has to come first. The `log` docs: "Any log messages generated before the implementation is initialized will be ignored."
- `./target/debug/depot` with no `RUST_LOG`: two `ERROR` lines, then the program's own line. From the `env_logger` docs: "By default all logging is disabled except for the error level".
- Each line is `[`, the time in UTC, which the `Z` marks, the level padded to five characters, the target, `]`, and the message. The time is when you ran it, so yours differs.
- `RUST_LOG=info`: `INFO` and everything more severe, so `WARN` and `ERROR` too. Order 5's line, `5, rice`, has two fields, and `parse` warns and skips it.
- `RUST_LOG=debug` adds the `DEBUG` lines from `orders`: each order parsed, just before `stock` takes it.
- `RUST_LOG=trace` adds `TRACE`, the stock before each order. `head -n 4` keeps the first four lines, and `2>&1` sends the log to `head` too: the log is on stderr, and a pipe only carries stdout. The stock is a `HashMap`, which has no fixed order, so `{"rice": 10, "tea": 4}` may print the other way round in your run.

The level names don't care about case. The `env_logger` docs: "Logging level names are case-insensitive; e.g., debug, DEBUG, and dEbuG all represent the same logging level." `off` is a level too, that turns a target off.

In your terminal, the level is coloured. These captures went to a pipe, and `env_logger` colours only a terminal.

## Filtering by target

`RUST_LOG` takes more than a level. Its directives are comma-separated, each `target=level`, `target` or `level`:

```console runnable
$ RUST_LOG=depot::stock=info ./target/debug/depot
[2026-10-15T15:59:51Z INFO  depot::stock] order 1: took 3 rice, 7 left
[2026-10-15T15:59:51Z INFO  depot::stock] order 2: took 1 tea, 3 left
[2026-10-15T15:59:51Z ERROR depot::stock] order 3: no salt in stock
[2026-10-15T15:59:51Z ERROR depot::stock] order 4: wants 5 tea, 3 left
[2026-10-15T15:59:51Z INFO  depot::stock] order 6: took 2 rice, 5 left
served 3 of 6 orders
$ RUST_LOG=error,depot::orders=debug ./target/debug/depot
[2026-10-15T15:59:51Z DEBUG depot::orders] parsed order 1: 3 rice
[2026-10-15T15:59:51Z DEBUG depot::orders] parsed order 2: 1 tea
[2026-10-15T15:59:51Z DEBUG depot::orders] parsed order 3: 2 salt
[2026-10-15T15:59:51Z ERROR depot::stock] order 3: no salt in stock
[2026-10-15T15:59:51Z DEBUG depot::orders] parsed order 4: 5 tea
[2026-10-15T15:59:51Z ERROR depot::stock] order 4: wants 5 tea, 3 left
[2026-10-15T15:59:51Z WARN  depot::orders] skipping "5, rice": 2 fields, not 3
[2026-10-15T15:59:51Z DEBUG depot::orders] parsed order 6: 2 rice
served 3 of 6 orders
$ RUST_LOG=dep ./target/debug/depot 2>&1 | head -n 3
[2026-10-15T15:59:51Z DEBUG depot::orders] parsed order 1: 3 rice
[2026-10-15T15:59:51Z TRACE depot::stock] stock before order 1: {"rice": 10, "tea": 4}
[2026-10-15T15:59:51Z INFO  depot::stock] order 1: took 3 rice, 7 left
$ RUST_LOG='info/tea' ./target/debug/depot
[2026-10-15T15:59:51Z INFO  depot::stock] order 2: took 1 tea, 3 left
[2026-10-15T15:59:51Z ERROR depot::stock] order 4: wants 5 tea, 3 left
served 3 of 6 orders
$ RUST_LOG=info ./target/debug/depot 2>/dev/null
served 3 of 6 orders
$ RUST_LOG=depot=loud ./target/debug/depot
warning: invalid logging spec 'loud', ignoring it
[2026-10-15T15:59:51Z ERROR depot::stock] order 3: no salt in stock
[2026-10-15T15:59:51Z ERROR depot::stock] order 4: wants 5 tea, 3 left
served 3 of 6 orders
```

- `RUST_LOG=depot::stock=info`: records from `depot::stock`, at `INFO` and above. The `WARN` from `depot::orders` is gone: no directive names that target, so nothing from it passes.
- `RUST_LOG=error,depot::orders=debug`: a level on its own applies to every target. A directive with a target overrides it for that target. `stock` shows its errors only, and `orders` shows everything down to `DEBUG`.
- `RUST_LOG=dep`: a target with no level. The `env_logger` docs: "If omitted, all logging for the item will be enabled." That's every level, `TRACE` included. And `dep` isn't a module of this program. The docs again: "Furthermore, the log can be filtered using prefix-search based on the specified log target." A directive matches every target that starts with its text, so `dep` matches `depot::orders` and `depot::stock`, and `depot` would too.
- `RUST_LOG='info/tea'`: after a `/`, a regex. The `env_logger` docs: "Each message is checked against the regex, and is only logged if it matches." The message, not the target: the two lines that mention tea pass, orders 2 and 4. The quotes keep the shell from reading any regex characters you put there.
- `2>/dev/null`: only `served 3 of 6 orders`. From the `env_logger` docs: "By default, env_logger writes logs to stderr, but can be configured to instead write them to stdout." Stdout stays the program's output, which a pipe or a file gets alone, and the log goes to the terminal beside it.
- `RUST_LOG=depot=loud`: `loud` isn't a level. `env_logger` prints a warning of its own, to stderr, and drops the directive. With no directive left, it uses its default, errors only.

The forms side by side:

| `RUST_LOG` | Shows |
| --- | --- |
| `info` | Every target, `INFO` and above |
| `depot::stock=debug` | Targets starting with `depot::stock`, `DEBUG` and above, nothing else |
| `warn,depot::orders=trace` | Every target at `WARN`, and `depot::orders` down to `TRACE` |
| `depot` | Targets starting with `depot`, every level |
| `info,depot::stock=off` | Every target at `INFO`, except `depot::stock`, which shows nothing |
| `info/tea` | `INFO` and above, and only messages that match the regex `tea` |

## A default, and a target of your own

`env_logger::init()` reads `RUST_LOG` and nothing else. The `Builder` it's built on takes settings:

```console runnable
$ cat src/main.rs
use std::collections::HashMap;

use depot::{orders, stock};
use env_logger::Env;
use log::info;

fn main() {
    env_logger::Builder::from_env(Env::default().default_filter_or("info"))
        .format_timestamp(None)
        .init();
    let mut stock = HashMap::from([("rice".to_string(), 10), ("tea".to_string(), 4)]);
    let lines = ["1, rice, 3", "2, tea, 1", "3, salt, 2", "4, tea, 5", "5, rice", "6, rice, 2"];
    let mut served = 0;
    for line in lines {
        if let Some(order) = orders::parse(line)
            && stock::take(&mut stock, &order).is_ok()
        {
            served += 1;
        }
    }
    info!(target: "audit", "served {served} of {} orders, stock left: {stock:?}", lines.len());
    println!("served {served} of {} orders", lines.len());
}
$ cargo build -q
$ ./target/debug/depot
[INFO  depot::stock] order 1: took 3 rice, 7 left
[INFO  depot::stock] order 2: took 1 tea, 3 left
[ERROR depot::stock] order 3: no salt in stock
[ERROR depot::stock] order 4: wants 5 tea, 3 left
[WARN  depot::orders] skipping "5, rice": 2 fields, not 3
[INFO  depot::stock] order 6: took 2 rice, 5 left
[INFO  audit] served 3 of 6 orders, stock left: {"tea": 3, "rice": 5}
served 3 of 6 orders
$ RUST_LOG=audit ./target/debug/depot
[INFO  audit] served 3 of 6 orders, stock left: {"tea": 3, "rice": 5}
served 3 of 6 orders
```

- `Env::default()` names the environment variables `env_logger` reads, `RUST_LOG` and `RUST_LOG_STYLE`. `.default_filter_or("info")` is the filter to use when `RUST_LOG` isn't set. The same program now shows `INFO` without any variable, and `RUST_LOG` still wins when you set it.
- `Builder::from_env` makes a builder from those variables. `.format_timestamp(None)` leaves out the time, and `.init()` installs it, as `env_logger::init()` did.
- `info!(target: "audit", ...)` names its own target. The `log` docs: "A target is a string which defaults to the module path of the location of the log request, though that default may be overridden."
- The run: every `INFO` line with no `RUST_LOG`, and `[INFO  audit]` at the end. `{"tea": 3, "rice": 5}` is the `HashMap` in its own order again.
- `RUST_LOG=audit`: only the audit line. A target doesn't have to be a module, and a filter selects it by name the same way. A program can send its audit trail, or its requests, to a target of their own.

A logger can be installed once. The `log` docs: "The logging system may only be initialized once." `env_logger::init()` panics if a logger is already there, and `try_init()` returns an error instead. Tests need that. The `env_logger` docs: "Records logged during cargo test will not be captured by the test harness by default." Each test that wants the log calls `let _ = env_logger::builder().is_test(true).try_init();`. The first one installs it, the others get an error and ignore it, and `is_test` sends the lines through the harness's capture, so a passing test stays quiet, as [[testing]] showed for `println!`.

Two more things from the `log` docs. The macros only work out their arguments when the record passes the filter, so: "Avoid writing expressions with side-effects in log statements. They may not be evaluated." `debug!("{}", queue.pop().unwrap())` pops only when `DEBUG` is on. And: "Log levels can be statically disabled at compile time by enabling one of these Cargo features:" `max_level_info` removes every `debug!` and `trace!` from the program, and `release_max_level_*` does it in release builds only, so they cost nothing at all. Those features are the ones `cargo add log` listed.

## tracing

`log` records a message at a moment. `tracing` records events too, and adds two things: fields, typed values attached to an event instead of formatted into its text, and spans. Its macros have the same names as `log`'s, so a module moves over by changing its `use` line:

```console runnable
$ cargo remove env_logger
    Removing env_logger from dependencies
$ cargo add tracing tracing-subscriber -F tracing-subscriber/env-filter 2>&1 | grep -v -E '^ +(- |Adding [^ ]+ v[0-9.]+$)'
    Updating crates.io index
      Adding tracing v0.1.44 to dependencies
             Features:
             + attributes
             + std
             + tracing-attributes
      Adding tracing-subscriber v0.3.23 to dependencies
             Features:
             + alloc
             + ansi
             + env-filter
             + fmt
             + matchers
             + nu-ansi-term
             + once_cell
             + registry
             + sharded-slab
             + smallvec
             + std
             + thread_local
             + tracing
             + tracing-log
    Updating crates.io index
     Locking 25 packages to highest Rust 1.99.0 compatible versions
$ cat src/stock.rs
use std::collections::HashMap;

use tracing::{error, info, trace};

use crate::orders::Order;

/// Takes an order from the stock, and returns what's left of the item.
pub fn take(stock: &mut HashMap<String, u32>, order: &Order) -> Result<u32, String> {
    trace!(?stock, "before");
    let Some(left) = stock.get_mut(&order.item) else {
        error!(order = order.id, item = %order.item, "not in stock");
        return Err(format!("no {} in stock", order.item));
    };
    if *left < order.quantity {
        error!(order = order.id, want = order.quantity, have = *left, "not enough");
        return Err(format!("{} wanted, {} left", order.quantity, left));
    }
    *left -= order.quantity;
    info!(order = order.id, took = order.quantity, left = *left, "taken");
    Ok(*left)
}
$ cat src/main.rs
use std::collections::HashMap;

use depot::{orders, stock};

fn main() {
    tracing_subscriber::fmt::init();
    let mut stock = HashMap::from([("rice".to_string(), 10), ("tea".to_string(), 4)]);
    let lines = ["1, rice, 3", "2, tea, 1", "3, salt, 2", "4, tea, 5", "5, rice", "6, rice, 2"];
    let mut served = 0;
    for line in lines {
        if let Some(order) = orders::parse(line)
            && stock::take(&mut stock, &order).is_ok()
        {
            served += 1;
        }
    }
    tracing::info!(target: "audit", served, orders = lines.len());
    println!("served {served} of {} orders", lines.len());
}
$ cargo build -q
$ ./target/debug/depot
2026-10-15T15:59:54.955069Z ERROR depot::stock: not in stock order=3 item=salt
2026-10-15T15:59:54.955094Z ERROR depot::stock: not enough order=4 want=5 have=3
served 3 of 6 orders
$ RUST_LOG=debug ./target/debug/depot
2026-10-15T15:59:54.955777Z DEBUG depot::orders: parsed order 1: 3 rice
2026-10-15T15:59:54.955788Z  INFO depot::stock: taken order=1 took=3 left=7
2026-10-15T15:59:54.955801Z DEBUG depot::orders: parsed order 2: 1 tea
2026-10-15T15:59:54.955805Z  INFO depot::stock: taken order=2 took=1 left=3
2026-10-15T15:59:54.955810Z DEBUG depot::orders: parsed order 3: 2 salt
2026-10-15T15:59:54.955814Z ERROR depot::stock: not in stock order=3 item=salt
2026-10-15T15:59:54.955819Z DEBUG depot::orders: parsed order 4: 5 tea
2026-10-15T15:59:54.955821Z ERROR depot::stock: not enough order=4 want=5 have=3
2026-10-15T15:59:54.955826Z  WARN depot::orders: skipping "5, rice": 2 fields, not 3
2026-10-15T15:59:54.955830Z DEBUG depot::orders: parsed order 6: 2 rice
2026-10-15T15:59:54.955835Z  INFO depot::stock: taken order=6 took=2 left=5
2026-10-15T15:59:54.955838Z  INFO audit: served=3 orders=6
served 3 of 6 orders
$ RUST_LOG=debug ./target/debug/depot > /dev/null
```

- `cargo remove env_logger` takes it out of `Cargo.toml`.
- `cargo add tracing tracing-subscriber -F tracing-subscriber/env-filter` adds two crates. With more than one crate on the line, a feature is named with its crate in front. The `grep -v` leaves out the dependency lines and the features that are off.
  - `tracing` 0.1.44: the macros. Its `attributes` feature brings `tracing-attributes`, the crate of `#[instrument]`, which the next section uses.
  - `tracing-subscriber` 0.3.23: the part that prints. `fmt` is the formatter, `ansi` colours it, `registry` keeps the spans, and `tracing-log` turns `log` records into events. `env-filter` is the one asked for, and it brings `matchers` and the regex code for `RUST_LOG` filters.
- `orders.rs` doesn't change. It still uses `log`.
- `stock.rs` imports `error`, `info` and `trace` from `tracing` instead of `log`.
  - `trace!(?stock, "before")`: a field named `stock`. The tracing docs: "The ? sigil is shorthand that specifies a field should be recorded using its fmt::Debug implementation". The message comes last.
  - `error!(order = order.id, item = %order.item, "not in stock")`: `name = value` fields. `%` is the other sigil: "The % sigil operates similarly, but indicates that the value should be recorded using its fmt::Display implementation". `order.id` is a `u32`, which tracing records as a number, not as text.
- `main.rs`: `tracing_subscriber::fmt::init()` installs a subscriber, tracing's word for what `log` calls a logger. With the `env-filter` feature, it reads `RUST_LOG`.
  - `tracing::info!(target: "audit", served, orders = lines.len())`: an event with fields and no message. `served` alone is a field named after the variable: "As shorthand, local variables may be used as field values without an assignment, similar to struct initializers."
- The run, with no `RUST_LOG`: errors only. From the `EnvFilter` docs: "If the environment variable is empty or not set, or if it contains only invalid directives, a default directive enabling the ERROR level is added."
- Each line is the time with microseconds, the level, right-aligned, the target and `:`, the message, and the fields as `name=value`. `item=salt` has no quotes: it was recorded with `%`, as `Display`.
- `RUST_LOG=debug`: the `DEBUG` lines from `orders` are there, in the same format. `orders` still calls `log`'s macros, and the subscriber turns those records into events. The tracing docs: "Note that if you’re using tracing-subscriber’s FmtSubscriber, you don’t need to depend on tracing-log directly." A program can move to `tracing` while its libraries still use `log`.
- `audit: served=3 orders=6`: the fields, with no message before them.
- `> /dev/null` hides everything, the log included. The fmt subscriber writes "to stdout", as its docs say, where `env_logger` wrote to stderr. The config section moves it.

`tracing-subscriber` colours the level with escape codes, and does it whether it writes to a terminal, a pipe or a file. A file of its output is full of `\x1b[` codes. It leaves them out when the environment variable `NO_COLOR` is set, as it was for every capture in this lesson. `.with_ansi(false)` on the builder below turns them off in the code.

## Spans

A span is the other half of tracing. From its docs: "Unlike a log line that represents a moment in time, a span represents a period of time with a beginning and an end." While a span is entered, every event belongs to it, and a subscriber prints the span with the event. Nested spans make a path, from the outermost in:

```console runnable
$ cat src/stock.rs
use std::collections::HashMap;

use tracing::{info, instrument, trace, warn};

use crate::orders::Order;

/// Takes an order from the stock, and returns what's left of the item.
#[instrument(skip(stock), fields(item = %order.item), ret, err)]
pub fn take(stock: &mut HashMap<String, u32>, order: &Order) -> Result<u32, String> {
    trace!(?stock, "before");
    let left = stock.get_mut(&order.item).ok_or("not in stock")?;
    if *left < order.quantity {
        warn!(want = order.quantity, have = *left, "not enough");
        return Err(format!("{} wanted, {} left", order.quantity, left));
    }
    *left -= order.quantity;
    info!(took = order.quantity, "taken");
    Ok(*left)
}
$ cat src/main.rs
use std::collections::HashMap;

use depot::{orders, stock};
use tracing::info_span;

fn main() {
    tracing_subscriber::fmt::init();
    let mut stock = HashMap::from([("rice".to_string(), 10), ("tea".to_string(), 4)]);
    let lines = ["1, rice, 3", "2, tea, 1", "3, salt, 2", "4, tea, 5", "5, rice", "6, rice, 2"];
    let mut served = 0;
    for (n, line) in lines.iter().enumerate() {
        let _line = info_span!("line", n = n + 1).entered();
        if let Some(order) = orders::parse(line)
            && stock::take(&mut stock, &order).is_ok()
        {
            served += 1;
        }
    }
    tracing::info!(target: "audit", served, orders = lines.len());
    println!("served {served} of {} orders", lines.len());
}
$ cargo build -q
$ RUST_LOG=info ./target/debug/depot | sed -E 's/^[0-9T:.-]+Z //'
 INFO line{n=1}:take{order=Order { id: 1, item: "rice", quantity: 3 } item=rice}: depot::stock: taken took=3
 INFO line{n=1}:take{order=Order { id: 1, item: "rice", quantity: 3 } item=rice}: depot::stock: return=7
 INFO line{n=2}:take{order=Order { id: 2, item: "tea", quantity: 1 } item=tea}: depot::stock: taken took=1
 INFO line{n=2}:take{order=Order { id: 2, item: "tea", quantity: 1 } item=tea}: depot::stock: return=3
ERROR line{n=3}:take{order=Order { id: 3, item: "salt", quantity: 2 } item=salt}: depot::stock: error=not in stock
 WARN line{n=4}:take{order=Order { id: 4, item: "tea", quantity: 5 } item=tea}: depot::stock: not enough want=5 have=3
ERROR line{n=4}:take{order=Order { id: 4, item: "tea", quantity: 5 } item=tea}: depot::stock: error=5 wanted, 3 left
 WARN line{n=5}: depot::orders: skipping "5, rice": 2 fields, not 3
 INFO line{n=6}:take{order=Order { id: 6, item: "rice", quantity: 2 } item=rice}: depot::stock: taken took=2
 INFO line{n=6}:take{order=Order { id: 6, item: "rice", quantity: 2 } item=rice}: depot::stock: return=5
 INFO audit: served=3 orders=6
served 3 of 6 orders
$ RUST_LOG=depot::stock=info ./target/debug/depot | sed -E 's/^[0-9T:.-]+Z //'
 INFO take{order=Order { id: 1, item: "rice", quantity: 3 } item=rice}: depot::stock: taken took=3
 INFO take{order=Order { id: 1, item: "rice", quantity: 3 } item=rice}: depot::stock: return=7
 INFO take{order=Order { id: 2, item: "tea", quantity: 1 } item=tea}: depot::stock: taken took=1
 INFO take{order=Order { id: 2, item: "tea", quantity: 1 } item=tea}: depot::stock: return=3
ERROR take{order=Order { id: 3, item: "salt", quantity: 2 } item=salt}: depot::stock: error=not in stock
 WARN take{order=Order { id: 4, item: "tea", quantity: 5 } item=tea}: depot::stock: not enough want=5 have=3
ERROR take{order=Order { id: 4, item: "tea", quantity: 5 } item=tea}: depot::stock: error=5 wanted, 3 left
 INFO take{order=Order { id: 6, item: "rice", quantity: 2 } item=rice}: depot::stock: taken took=2
 INFO take{order=Order { id: 6, item: "rice", quantity: 2 } item=rice}: depot::stock: return=5
served 3 of 6 orders
```

- `#[instrument(...)]` on `take` is an attribute macro, as in [[procedural-macros]]. Each call creates a span named after the function and enters it for the body. The `instrument` docs: "Unless overridden, a span with the INFO level will be generated."
- Every argument becomes a field of the span. "Arguments that are tracing primitive types implementing the Value trait will be recorded as fields of that type. Types which do not implement Value will be recorded using fmt::Debug." `Order` isn't a primitive, so it's recorded with its `Debug`, the whole struct.
  - `skip(stock)` leaves out the map, which would be printed on every event.
  - `fields(item = %order.item)` adds a field of your own, here the item with `Display`.
  - `ret` records the return value as an event, at the span's level. `err` records an `Err` as an event at `ERROR`. On a `Result`, the docs say, "ret will record returned values if and only if the function returns [Result::Ok]".
- The body has no `error!` for a missing item any more: `ok_or("not in stock")?` returns the `Err`, and `err` logs it. The `warn!` for not enough and the `info!` for taken stay. They carry only what the span doesn't: `want`, `have` and `took`.
- In `main`, `info_span!("line", n = n + 1)` makes a span named `line` with a field `n`, the line number. `.entered()` enters it and returns a guard. The span stays entered until the guard drops, at the end of each pass of the loop.
- The guard is named `_line`. A name that starts with `_` silences the unused-variable warning, and the value lives to the end of the block. `let _ = ...` would drop it at once, and close the span before anything happened in it.
- The `sed` takes the time off each line, everything up to the `Z` and its space, so the lines fit.
- Each line is: the level; the spans, `line{n=1}:take{...}:`, each with its fields in braces; the target; then the event's message and fields.
  - Order 1: `taken took=3`, then `return=7`, the `ret` event, at `INFO`.
  - Order 3: `error=not in stock`, the `err` event, at `ERROR`. No `return` event: `ret` records an `Ok` only.
  - Order 4: the `warn!`, then the `err` event, `error=5 wanted, 3 left`.
  - Line 5: `line{n=5}:` and the warning from `orders`. A `log` record turned into an event belongs to the span it happened in too. `take` wasn't called, so it isn't there.
  - `audit` comes after the loop, outside every span.
- `RUST_LOG=depot::stock=info`: the `line` spans are gone from the lines. A span has a target too, the module it was created in. `main.rs` is the root of the binary crate, which is also named `depot`, so `line`'s target is `depot`. No directive enables `depot` itself, so the span is off, and a span that's off isn't printed in anything's context. The `audit` event and the warning from `orders` are gone for the same reason.

Without spans, the line number would have to be in every message `take` and `parse` write, passed down as an argument to each of them. With a span, `main` says it once, and every event under it carries it.

`#[instrument]` is for your own functions. For code you can't put an attribute on, the tracing docs show `in_scope`: "the Span struct has a in_scope() method which can be used to easily wrap synchronous code in a span." `info_span!("parse").in_scope(|| orders::parse(line))` enters the span for the closure only.

One of those lines taken apart, and the spans it came out of:

```diagram span-tree
Two nested spans, the events inside them, and what a target filter takes out of the path.
```

## Configuring the subscriber

`fmt::init()` is the short form. `tracing_subscriber::fmt()` returns a builder that sets each part:

```console runnable
$ cat src/stock.rs
use std::collections::HashMap;

use tracing::{info, instrument, trace, warn};

use crate::orders::Order;

/// Takes an order from the stock, and returns what's left of the item.
#[instrument(skip_all, fields(order = order.id, item = %order.item), ret, err)]
pub fn take(stock: &mut HashMap<String, u32>, order: &Order) -> Result<u32, String> {
    trace!(?stock, "before");
    let left = stock.get_mut(&order.item).ok_or("not in stock")?;
    if *left < order.quantity {
        warn!(want = order.quantity, have = *left, "not enough");
        return Err(format!("{} wanted, {} left", order.quantity, left));
    }
    *left -= order.quantity;
    info!(took = order.quantity, "taken");
    Ok(*left)
}
$ cat src/main.rs
use std::collections::HashMap;

use depot::{orders, stock};
use tracing::info_span;
use tracing_subscriber::EnvFilter;
use tracing_subscriber::filter::LevelFilter;
use tracing_subscriber::fmt::format::FmtSpan;

fn main() {
    let filter = EnvFilter::builder()
        .with_default_directive(LevelFilter::INFO.into())
        .from_env_lossy();
    tracing_subscriber::fmt()
        .with_env_filter(filter)
        .with_writer(std::io::stderr)
        .with_span_events(FmtSpan::CLOSE)
        .init();
    let mut stock = HashMap::from([("rice".to_string(), 10), ("tea".to_string(), 4)]);
    let lines = ["1, rice, 3", "2, tea, 1", "3, salt, 2", "4, tea, 5", "5, rice", "6, rice, 2"];
    let mut served = 0;
    for (n, line) in lines.iter().enumerate() {
        let _line = info_span!("line", n = n + 1).entered();
        if let Some(order) = orders::parse(line)
            && stock::take(&mut stock, &order).is_ok()
        {
            served += 1;
        }
    }
    tracing::info!(target: "audit", served, orders = lines.len());
    println!("served {served} of {} orders", lines.len());
}
$ cargo build -q
$ ./target/debug/depot 2>&1 | sed -E 's/^[0-9T:.-]+Z //' | head -n 6
 INFO line{n=1}:take{order=1 item=rice}: depot::stock: taken took=3
 INFO line{n=1}:take{order=1 item=rice}: depot::stock: return=7
 INFO line{n=1}:take{order=1 item=rice}: depot::stock: close time.busy=25.3µs time.idle=2.21µs
 INFO line{n=1}: depot: close time.busy=46.2µs time.idle=6.46µs
 INFO line{n=2}:take{order=2 item=tea}: depot::stock: taken took=1
 INFO line{n=2}:take{order=2 item=tea}: depot::stock: return=3
$ ./target/debug/depot 2>/dev/null
served 3 of 6 orders
$ RUST_LOG='[take]=trace' ./target/debug/depot 2>&1 | sed -E 's/^[0-9T:.-]+Z //' | head -n 9
TRACE take{order=1 item=rice}: depot::stock: before stock={"rice": 10, "tea": 4}
 INFO take{order=1 item=rice}: depot::stock: taken took=3
 INFO take{order=1 item=rice}: depot::stock: return=7
 INFO take{order=1 item=rice}: depot::stock: close time.busy=31.5µs time.idle=7.62µs
TRACE take{order=2 item=tea}: depot::stock: before stock={"rice": 7, "tea": 4}
 INFO take{order=2 item=tea}: depot::stock: taken took=1
 INFO take{order=2 item=tea}: depot::stock: return=3
 INFO take{order=2 item=tea}: depot::stock: close time.busy=19.2µs time.idle=3.25µs
TRACE take{order=3 item=salt}: depot::stock: before stock={"rice": 7, "tea": 3}
```

- In `stock.rs`, `skip_all` skips every argument, and `fields(order = order.id, item = %order.item)` records the two values that say which order it is. The span is `take{order=1 item=rice}` now, instead of the whole struct. With `skip(stock)` alone, the field named `order` would have replaced the argument: "defining a field with the same name as a (non-skipped) argument will implicitly skip the argument".
- `EnvFilter::builder()`: a builder for the filter. `.with_default_directive(LevelFilter::INFO.into())` replaces the `ERROR` default with `INFO`, for when `RUST_LOG` isn't set. `.from_env_lossy()` reads `RUST_LOG`, and skips any directive it can't parse instead of failing.
- `.with_env_filter(filter)` uses it. `.with_writer(std::io::stderr)` moves the output to stderr: the builder takes a function that returns a writer, and calls it for each event. `.with_span_events(FmtSpan::CLOSE)` adds an event each time a span closes. `.init()` installs it.
- The run, with no `RUST_LOG`: `INFO` lines, the default. `2>&1` sends stderr to the pipe, now that the log is there.
  - `close time.busy=... time.idle=...` is the close event. `time.busy` is how long the span was entered, and `time.idle` how long it existed without being entered. They're different in every run.
  - `take` closes first, with `line{n=1}` around it, then `line{n=1}` itself, with `depot`, its target.
- `2>/dev/null`: the log is gone, and stdout has the program's line only.
- `RUST_LOG='[take]=trace'`: a span directive. Its general form, from the `EnvFilter` docs, is `target[span{field=value}]=level`. `[take]` matches any event inside a span named `take`, from any target, and `=trace` shows every level of them. The `TRACE` line with the stock is back, and only for `take`.
  - The `line` span isn't printed any more. `RUST_LOG` is set, so the `INFO` default isn't added, and no directive enables `line`.
  - The quotes keep the shell from reading `[take]` as a pattern of file names.

`[take{item=tea}]=debug` would show only the calls for tea: a field in braces restricts the span to the ones with that value. And the fmt docs about the whole syntax: "The filter syntax is a superset of the env_logger syntax." `depot::stock=info`, `dep` and `info,depot::orders=debug` work as they did with `env_logger`.

## JSON

A person reads the text format. A log collector reads JSON. The `json` feature adds a formatter for it:

```console runnable
$ cargo add tracing-subscriber -F json 2>&1 | grep -E 'Adding|json'
      Adding tracing-subscriber v0.3.23 to dependencies
             + json
             + serde_json
      Adding itoa v1.0.18
      Adding serde v1.0.229
      Adding serde_core v1.0.229
      Adding serde_derive v1.0.229
      Adding serde_json v1.0.154
      Adding syn v3.0.9
      Adding tracing-serde v0.2.0
      Adding zmij v1.0.23
$ sed -i 's/^        .init();/        .json()\n        .init();/' src/main.rs && grep -n -A 1 'json' src/main.rs
17:        .json()
18-        .init();
$ cargo build -q
$ RUST_LOG=warn ./target/debug/depot 2>&1 >/dev/null
{"timestamp":"2026-10-15T15:59:57.800333Z","level":"ERROR","fields":{"error":"not in stock"},"target":"depot::stock"}
{"timestamp":"2026-10-15T15:59:57.800363Z","level":"WARN","fields":{"message":"not enough","want":5,"have":3},"target":"depot::stock"}
{"timestamp":"2026-10-15T15:59:57.800376Z","level":"ERROR","fields":{"error":"5 wanted, 3 left"},"target":"depot::stock"}
{"timestamp":"2026-10-15T15:59:57.800389Z","level":"WARN","fields":{"message":"skipping \"5, rice\": 2 fields, not 3","log.target":"depot::orders","log.module_path":"depot::orders","log.file":"src/orders.rs","log.line":14},"target":"depot::orders"}
$ ./target/debug/depot 2>&1 >/dev/null | head -n 3
{"timestamp":"2026-10-15T15:59:57.801191Z","level":"INFO","fields":{"message":"taken","took":3},"target":"depot::stock","span":{"item":"rice","order":1,"name":"take"},"spans":[{"n":1,"name":"line"},{"item":"rice","order":1,"name":"take"}]}
{"timestamp":"2026-10-15T15:59:57.801226Z","level":"INFO","fields":{"return":"7"},"target":"depot::stock","span":{"item":"rice","order":1,"name":"take"},"spans":[{"n":1,"name":"line"},{"item":"rice","order":1,"name":"take"}]}
{"timestamp":"2026-10-15T15:59:57.801253Z","level":"INFO","fields":{"message":"close","time.busy":"60.7µs","time.idle":"2.54µs"},"target":"depot::stock","span":{"item":"rice","order":1,"name":"take"},"spans":[{"n":1,"name":"line"}]}
```

- `cargo add tracing-subscriber -F json` turns a feature on for a dependency that's already there. It brings `serde`, `serde_json` and `tracing-serde`. `grep -E` keeps the lines that mention `Adding` or `json`.
- The `sed` puts `.json()` on its own line before `.init()`, and `grep -n -A 1` shows the two lines with their numbers.
- `2>&1 >/dev/null`: the shell handles redirections left to right. `2>&1` points stderr where stdout points, the terminal, and then `>/dev/null` points stdout away. The log is shown and the program's line isn't.
- `RUST_LOG=warn`: one JSON object per line. The fmt docs on the format: "Outputs newline-delimited JSON logs. This is intended for production use with systems where structured logs are consumed as JSON by analysis and viewing tools."
  - `timestamp`, `level` and `target` are the event's metadata. `fields` holds the message, under `message`, and every field, with its type: `"want":5` is a number. A collector can search for `want > 4` without parsing text.
  - No span is in these lines. `take` and `line` are `INFO` spans, and `warn` turns them off, so these events have no span around them.
  - The last line is the `log` record from `orders`. It has `log.target`, `log.module_path`, `log.file` and `log.line` as fields: what the bridge knew about the record.
- No `RUST_LOG`: the `INFO` default, and the first three lines.
  - `span` is the innermost span, with its fields and its `name`. `spans` is the whole path, outermost first.
  - `"return":"7"` is a string: `ret` records with `Debug`, as text.
  - The close event of `take` has `time.busy` and `time.idle` as fields, and its `spans` no longer has `take`, which is closing.

## log or tracing

| | `log` | `tracing` |
| --- | --- | --- |
| A message | A record, with a level, a target and text | An event, with a level, a target, a message and typed fields |
| Context | Only what each message says | Spans, entered and exited, nested |
| The program installs | A logger, such as `env_logger` | A subscriber, such as `tracing-subscriber`'s fmt |
| Filter | `RUST_LOG` with `env_logger` | `RUST_LOG` with `EnvFilter`, plus span directives |
| Each other | Its records reach a tracing subscriber through `tracing-log` | With its `log` feature, events become `log` records when no subscriber is installed |

Both say the same thing to libraries. `log` says link only to `log`, and `tracing` says the same: "Libraries should link only to the tracing crate, and use the provided macros to record whatever information will be useful to downstream consumers." And a library never installs one: "libraries should not call set_global_default()! Doing so will cause conflicts when executables that depend on the library try to set the default later." That's what `init()` calls.

## Spans in async code

[[tokio]] runs many tasks on a few threads, and one task stops at each `.await` while another runs on the same thread. The tracing docs are about this case: "In asynchronous systems like Tokio, interpreting traditional log messages can often be quite challenging." Spans are how a task's events stay together.

A guard from `.enter()` or `.entered()` belongs to a thread, not to a task. The tracing docs: "Span::enter may produce incorrect traces if the returned drop guard is held across an await point." While the task waits, the span is still entered on the thread, and the next task that runs there gets it on its events. Two ways to do it right:

- `#[instrument]` on an `async fn`. "async fns may also be instrumented", says its page, and the span is entered each time the future is polled and exited each time it waits.
- `.instrument(span)` on a future, from the `tracing::Instrument` trait, which "Attaches spans to a std::future::Future." `tokio::spawn(handle(id).instrument(info_span!("request", id)))` gives the spawned task its own span.

In synchronous code, `.entered()` is the right tool, as in the program above.

```mistakes Common mistakes
- **No logger, no output.** `log`'s macros do nothing until the program installs a logger, and `tracing`'s nothing until it installs a subscriber. Call `env_logger::init()` or `tracing_subscriber::fmt::init()` first thing in `main`.
- **Installing a logger in a library.** Libraries use the macros only. The binary picks the logger, once.
- **Expecting `RUST_LOG` unset to show `INFO`.** Both default to errors only. Set a default in the code: `default_filter_or("info")`, or `with_default_directive(LevelFilter::INFO.into())`.
- **Logging to stdout.** `tracing-subscriber`'s fmt writes to stdout unless told otherwise, and mixes its lines into the program's output. Add `.with_writer(std::io::stderr)`.
- **`let _ = span.entered();`** drops the guard at once and closes the span. Name it, `let _span = ...`, so it lives to the end of the block.
- **Holding an entered span across `.await`.** Use `#[instrument]` on the `async fn`, or `.instrument(span)` on the future.
- **Formatting values into the message.** `info!("took {quantity}")` is text. `info!(quantity, "taken")` is a field that a filter and a JSON collector can use.
- **Side effects in a log macro.** Its arguments run only when the level is on. Do the work before the macro, and log the result.
- **Escape codes in a log file.** `tracing-subscriber` colours its output even off a terminal. Set `NO_COLOR`, or call `.with_ansi(false)`.
```

## Check yourself

```quiz
id: no-logger
question: "A program calls `log::info!` in ten places, and `RUST_LOG=info cargo run` prints none of them. `Cargo.toml` has `log` and nothing else for logging. Why?"
options:
  - text: "No logger is installed, so `log` uses its no-op logger and drops every record"
    correct: true
  - text: "`info` is below the default level"
    why: "There's no level at all without a logger. `RUST_LOG` is read by a logger such as `env_logger`, and this program has none."
  - text: "`log` writes to stderr, and `cargo run` hides stderr"
    why: "`cargo run` shows the program's stderr. `log` itself writes nowhere: printing is the logger's job."
explain: "`log` is a facade. Add a logger, such as `env_logger`, and call `env_logger::init()` at the start of `main`."
```

```quiz
id: directives
question: "With `env_logger`, which records does `RUST_LOG=warn,depot::orders=debug` show?"
options:
  - text: "`WARN` and `ERROR` from every target, and from `depot::orders` everything down to `DEBUG`"
    correct: true
  - text: "Only `depot::orders`, at `WARN` and `DEBUG`"
    why: "The bare `warn` is a directive for every target. The second directive changes the level for `depot::orders` only."
  - text: "Everything down to `DEBUG`, since the lower level wins"
    why: "Each directive applies to its own targets. Targets outside `depot::orders` stay at `WARN`."
explain: "A bare level is the default for every target, and `target=level` overrides it for the targets that start with that path."
```

```quiz
id: stdout
question: "A program installs `tracing_subscriber::fmt::init()`, and `./report > out.csv` puts log lines in the CSV. What fixes it?"
options:
  - text: "`tracing_subscriber::fmt().with_writer(std::io::stderr).init()`"
    correct: true
  - text: "`RUST_LOG=off ./report > out.csv`"
    why: "It hides the log, from the file and from you too. The log belongs on stderr, where the terminal shows it and the redirect leaves it alone."
  - text: "Switch the `info!` calls to `eprintln!`"
    why: "That moves them to stderr and loses the levels, the filter and the fields."
explain: "The fmt subscriber writes to stdout unless it's told otherwise. With stderr as its writer, stdout carries only what the program means to output."
```

```quiz
id: guard
question: "In a loop, `let _ = info_span!(\"line\", n).entered();` comes before the work, and the events inside never show `line{n=...}`. Why?"
options:
  - text: "`let _ =` drops the guard at once, which exits the span before any event happens"
    correct: true
  - text: "`info_span!` needs a message"
    why: "A span has a name and fields. Messages belong to events."
  - text: "The span must be entered with `.enter()`, not `.entered()`"
    why: "Both enter it. The difference is that `.entered()` takes the span by value, and `.enter()` borrows it. Either guard has to be kept."
explain: "`_` isn't a variable, so the value is dropped right away. `let _line = ...` keeps the guard until the end of the block, and the span stays entered until then."
```

```quiz
id: ret-err
question: "`#[instrument(ret, err)] fn take(...) -> Result<u32, String>` returns `Err(\"not in stock\".into())`. What does the subscriber get from the attribute?"
options:
  - text: "An `ERROR` event with `error=not in stock`, and no `return` event"
    correct: true
  - text: "A `return` event with the `Err` in it, then an `ERROR` event"
    why: "On a `Result`, `ret` records an `Ok` only. The `Err` is `err`'s to report."
  - text: "Nothing: `err` only adds the error to the span's fields"
    why: "It records an event, at `ERROR` unless you set another level, with the error formatted by `Display`."
explain: "`ret` records `Ok` values at the span's level. `err` records `Err` values at `ERROR`. Together they log each call's outcome once."
```

```quiz
id: unset
question: "A program uses `tracing_subscriber::fmt::init()` with the `env-filter` feature. With `RUST_LOG` unset, which events show?"
options:
  - text: "`ERROR` only"
    correct: true
  - text: "`INFO` and above"
    why: "With `env-filter`, `init()` builds its filter from `RUST_LOG`, and an unset variable gets the `ERROR` default directive, nothing below it."
  - text: "None until `RUST_LOG` is set"
    why: "A default directive is added when the variable is empty or not set."
explain: "To show `INFO` by default, build the filter with `EnvFilter::builder().with_default_directive(LevelFilter::INFO.into()).from_env_lossy()`."
```

## Practice

```task
id: ledger
title: Trace the ledger
goal: |
  `~/lab/ledger` moves money between three accounts. It reads `moves.txt`, one move per line as `from to amount`, refuses a move when the sender doesn't have enough, and prints every balance at the end. Its diagnostics are two `eprintln!` calls, on in every run.

  Replace them with `tracing`:

  - Add `tracing`, and `tracing-subscriber` with its `env-filter` feature.
  - Install a fmt subscriber, in its default text format, that writes to stderr and filters with `RUST_LOG`. With `RUST_LOG` unset, it shows `WARN` and above.
  - Give `apply` a span with `#[instrument]`. Its fields are `line`, `amount`, `from` and `to`, and not the balances. `from` and `to` are written as plain text, `from=carol`, not `from="carol"`.
  - A refused move logs a `WARN` event with the message `not enough` and two fields: `have`, and `want`, the amount.
  - A move that goes through logs a `DEBUG` event with one field, `left`: what the sender has left.

  No `eprintln!` stays in `src/main.rs`, and stdout stays the balances and nothing else.
hints:
  - "`cargo add tracing tracing-subscriber -F tracing-subscriber/env-filter`. A default for an unset `RUST_LOG` comes from `EnvFilter::builder().with_default_directive(LevelFilter::WARN.into()).from_env_lossy()`."
  - "`tracing_subscriber::fmt().with_env_filter(filter).with_writer(std::io::stderr).init()`. Without `with_writer`, the log goes to stdout, between the balances."
  - "`#[instrument(skip(balances))]` records every other argument. A `&str` is recorded with quotes. `fields(from = %from)` records it with `Display` instead, and replaces the argument of the same name."
  - "A local variable on its own is a field with its name: `warn!(have, want = amount, \"not enough\")`, `debug!(left)`."
folder: /home/learner/lab/ledger
setup: |
  if [ ! -e /home/learner/lab/ledger/Cargo.toml ]; then
    mkdir -p /home/learner/lab/ledger/src
    cd /home/learner/lab/ledger
    printf '[package]\nname = "ledger"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > Cargo.toml
    printf 'alice bob 30\nbob carol 50\ncarol alice 80\ncarol alice 20\nbob alice 10\nalice carol 45\n' > moves.txt
    cat > src/main.rs <<'RS'
  use std::collections::BTreeMap;
  use std::fs;

  /// Moves `amount` from `from` to `to` if `from` has enough, and says whether it did.
  fn apply(
      balances: &mut BTreeMap<String, u32>,
      line: usize,
      from: &str,
      to: &str,
      amount: u32,
  ) -> bool {
      let have = balances.get(from).copied().unwrap_or(0);
      if have < amount {
          eprintln!("line {line}: {from} has {have}, can't send {amount} to {to}");
          return false;
      }
      let left = have - amount;
      balances.insert(from.to_string(), left);
      *balances.entry(to.to_string()).or_insert(0) += amount;
      eprintln!("line {line}: {from} sent {amount} to {to}, {left} left");
      true
  }

  fn main() {
      let mut balances = BTreeMap::from([
          ("alice".to_string(), 100),
          ("bob".to_string(), 20),
          ("carol".to_string(), 0),
      ]);
      let text = fs::read_to_string("moves.txt").expect("moves.txt");
      for (i, row) in text.lines().enumerate() {
          let parts: Vec<&str> = row.split_whitespace().collect();
          let [from, to, amount] = parts[..] else {
              continue;
          };
          let Ok(amount) = amount.parse() else {
              continue;
          };
          apply(&mut balances, i + 1, from, to, amount);
      }
      for (name, balance) in &balances {
          println!("{name} {balance}");
      }
  }
  RS
  fi
checks:
  - name: Stdout is the balances alone, and no eprintln! is left
    run: |
      rm -rf /var/tmp/ledger-probe && mkdir -p /var/tmp/ledger-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/ledger/ /var/tmp/ledger-probe/
      cd /var/tmp/ledger-probe
      cargo build --offline -q --target-dir /var/tmp/ledger-target 2>/dev/null || { echo "the program doesn't build"; exit 0; }
      out=$(RUST_LOG=trace NO_COLOR=1 /var/tmp/ledger-target/debug/ledger 2>/dev/null | paste -s -d / -)
      echo "stdout: ${out:-nothing}; eprintln!: $(grep -c 'eprintln!' src/main.rs)"
    expect: "stdout: alice 45/bob 0/carol 75; eprintln!: 0"
    timeout: 240
  - name: With RUST_LOG unset, the two warnings and nothing else
    run: |
      rm -rf /var/tmp/ledger-probe && mkdir -p /var/tmp/ledger-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/ledger/ /var/tmp/ledger-probe/
      cd /var/tmp/ledger-probe
      cargo build --offline -q --target-dir /var/tmp/ledger-target 2>/dev/null || { echo "the program doesn't build"; exit 0; }
      log=$(env -u RUST_LOG NO_COLOR=1 /var/tmp/ledger-target/debug/ledger 2>&1 >/dev/null | sed 's/\x1b\[[0-9;]*m//g')
      w=$(printf '%s\n' "$log" | grep -c ' WARN ')
      o=$(printf '%s\n' "$log" | grep -v ' WARN ' | grep -c .)
      echo "warn: $w; other: $o"
    expect: "warn: 2; other: 0"
    timeout: 240
  - name: Each refusal shows apply's span, with have and want
    run: |
      rm -rf /var/tmp/ledger-probe && mkdir -p /var/tmp/ledger-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/ledger/ /var/tmp/ledger-probe/
      cd /var/tmp/ledger-probe
      cargo build --offline -q --target-dir /var/tmp/ledger-target 2>/dev/null || { echo "the program doesn't build"; exit 0; }
      log=$(RUST_LOG=ledger=debug NO_COLOR=1 /var/tmp/ledger-target/debug/ledger 2>&1 >/dev/null | sed 's/\x1b\[[0-9;]*m//g')
      r() {
        l=$(printf '%s\n' "$log" | grep ' WARN ' | grep -E "line=$1[ }]")
        [ -n "$l" ] || { echo "no WARN line with line=$1"; return; }
        m=""
        for t in "apply{" "line=$1" "amount=$2" "from=$3" "to=$4" "not enough" "have=$5" "want=$2"; do
          printf '%s\n' "$l" | grep -q -F -- "$t" || m="$m $t"
        done
        if [ -z "$m" ]; then echo complete; else echo "missing$m"; fi
      }
      echo "line 3: $(r 3 80 carol alice 50); line 5: $(r 5 10 bob alice 0)"
    expect: "line 3: complete; line 5: complete"
    timeout: 240
  - name: Each move that goes through logs left at DEBUG, in apply's span
    run: |
      rm -rf /var/tmp/ledger-probe && mkdir -p /var/tmp/ledger-probe
      rsync -a --exclude target --exclude .git /home/learner/lab/ledger/ /var/tmp/ledger-probe/
      cd /var/tmp/ledger-probe
      cargo build --offline -q --target-dir /var/tmp/ledger-target 2>/dev/null || { echo "the program doesn't build"; exit 0; }
      d=$(RUST_LOG=ledger=debug NO_COLOR=1 /var/tmp/ledger-target/debug/ledger 2>&1 >/dev/null | sed 's/\x1b\[[0-9;]*m//g' | grep ' DEBUG ' | grep -F 'apply{' | grep -o -E 'left=[0-9]+' | cut -d= -f2 | paste -s -d ' ' -)
      i=$(RUST_LOG=ledger=info NO_COLOR=1 /var/tmp/ledger-target/debug/ledger 2>&1 >/dev/null | grep -c 'DEBUG')
      echo "at debug: ${d:-none}; at info: $i"
    expect: "at debug: 70 0 30 45; at info: 0"
    timeout: 240
solution: |
  cd /home/learner/lab/ledger
  cargo add tracing tracing-subscriber -F tracing-subscriber/env-filter
  cat > src/main.rs <<'RS'
  use std::collections::BTreeMap;
  use std::fs;

  use tracing::{debug, instrument, warn};
  use tracing_subscriber::EnvFilter;
  use tracing_subscriber::filter::LevelFilter;

  /// Moves `amount` from `from` to `to` if `from` has enough, and says whether it did.
  #[instrument(skip(balances), fields(from = %from, to = %to))]
  fn apply(
      balances: &mut BTreeMap<String, u32>,
      line: usize,
      from: &str,
      to: &str,
      amount: u32,
  ) -> bool {
      let have = balances.get(from).copied().unwrap_or(0);
      if have < amount {
          warn!(have, want = amount, "not enough");
          return false;
      }
      let left = have - amount;
      balances.insert(from.to_string(), left);
      *balances.entry(to.to_string()).or_insert(0) += amount;
      debug!(left);
      true
  }

  fn main() {
      let filter = EnvFilter::builder()
          .with_default_directive(LevelFilter::WARN.into())
          .from_env_lossy();
      tracing_subscriber::fmt()
          .with_env_filter(filter)
          .with_writer(std::io::stderr)
          .init();
      let mut balances = BTreeMap::from([
          ("alice".to_string(), 100),
          ("bob".to_string(), 20),
          ("carol".to_string(), 0),
      ]);
      let text = fs::read_to_string("moves.txt").expect("moves.txt");
      for (i, row) in text.lines().enumerate() {
          let parts: Vec<&str> = row.split_whitespace().collect();
          let [from, to, amount] = parts[..] else {
              continue;
          };
          let Ok(amount) = amount.parse() else {
              continue;
          };
          apply(&mut balances, i + 1, from, to, amount);
      }
      for (name, balance) in &balances {
          println!("{name} {balance}");
      }
  }
  RS
  cargo build
  RUST_LOG=ledger=debug ./target/debug/ledger
```
