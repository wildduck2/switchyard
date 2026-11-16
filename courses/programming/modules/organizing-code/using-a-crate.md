---
id: using-a-crate
title: Using a crate
summary: "A crate someone else published on crates.io can do work you should not write yourself, such as date arithmetic. List it in `Cargo.toml` under `[dependencies]` with a version, and Cargo downloads it, builds it and records the exact versions in `Cargo.lock`; then `use` it like the standard library."
minutes: 35
objectives:
  - "Add a dependency to `Cargo.toml` by hand or with `cargo add`, and say what its version requirement allows"
  - "Say what `Cargo.lock` records and why it is kept"
  - "Use a crate's types and functions from its documentation, here chrono's dates"
  - "Read the errors for a crate that is not listed, is misspelled or has no such version"
sources:
  - title: The Rust Programming Language, Using a Crate to Get More Functionality
    url: https://doc.rust-lang.org/book/ch02-00-guessing-game-tutorial.html
  - title: The Cargo Book, Specifying Dependencies
    url: https://doc.rust-lang.org/cargo/reference/specifying-dependencies.html
  - title: The Cargo Book, Cargo.toml vs Cargo.lock
    url: https://doc.rust-lang.org/cargo/guide/cargo-toml-vs-cargo-lock.html
  - title: chrono 0.4.45 on docs.rs
    url: https://docs.rs/chrono/0.4.45/chrono/
resources:
  - title: chrono's NaiveDate
    url: https://docs.rs/chrono/0.4.45/chrono/naive/struct.NaiveDate.html
    kind: reference
    note: "Every way to make, change, compare and format a date, the page this lesson's tasks are built from."
  - title: The Cargo Book, cargo add
    url: https://doc.rust-lang.org/cargo/commands/cargo-add.html
    kind: reference
    note: "The command that writes the dependency line for you, with its options for versions and features."
  - title: The Cargo Book, SemVer Compatibility
    url: https://doc.rust-lang.org/cargo/reference/semver.html
    kind: reference
    note: "What a crate's authors may and may not change without moving to a new major version."
---

## Work you should not do yourself

The town library lends a book for 21 days. A book borrowed on 16 November is due on 7 December; one borrowed on
20 February 2028 is due on 12 March, because 2028 has a 29 February. Writing that yourself means knowing the length
of every month and every rule for leap years, and testing all of it. People have already written that code,
tested it for years and shared it. Using it is part of programming, as much as writing your own.

## The idea: other people's crates

A crate is the code the compiler builds in one go, and the standard library is one you have used all along.
**crates.io** is the public **registry** of Rust crates: a website where anyone can publish a library crate for
anyone else to use, for free. A crate your package uses is a **dependency** of the package.

You tell Cargo about a dependency in `Cargo.toml`, the package's settings file, under the heading
`[dependencies]` that `cargo new` left empty:

```text
[dependencies]
chrono = "0.4"
     |      |
     |      version requirement: any 0.4.x, the newest Cargo can find
     the crate's name on crates.io
```

A crate's **version** is three numbers, such as `0.4.45`. Rust crates follow **semantic versioning**: a crate may
change the last number for bug fixes and the middle one for new features, but code that worked must keep working.
Only a new first number, or for crates still at `0.`, a new second number, may break it. So the **version
requirement** `"0.4"` means "0.4.0 or any later 0.4", and Cargo picks the newest. Your code keeps building when a
fix comes out, and never jumps to a `0.5` that might break it.

The crate here is **chrono**, a widely used library for dates and times.

## Adding chrono

Make a new package with `cargo new due_date` in `~/lab/organizing-code`, and write the line under `[dependencies]`
in its `Cargo.toml`:

```console
$ cat Cargo.toml
[package]
name = "due_date"
version = "0.1.0"
edition = "2024"

[dependencies]
chrono = "0.4"
```

and this in `src/main.rs`:

```rust
use chrono::{Days, NaiveDate};

fn main() {
    let borrowed = NaiveDate::from_ymd_opt(2026, 11, 16).expect("a real date");
    let due = borrowed + Days::new(21);
    println!("borrowed {borrowed}, due back {due}");
    println!("that is a {}", due.format("%A"));
}
```

```console
$ cargo run
    Updating crates.io index
     Locking 36 packages to highest Rust 1.99.0 compatible versions
   Compiling autocfg v1.5.1
   Compiling iana-time-zone v0.1.65
   Compiling num-traits v0.2.19
   Compiling chrono v0.4.45
   Compiling due_date v0.1.0 (/home/learner/lab/organizing-code/due_date)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 1.60s
     Running `target/debug/due_date`
borrowed 2026-11-16, due back 2026-12-07
that is a Monday
```

Cargo did four new things before the usual build:

- `Updating crates.io index`: it read the list of crates and their versions from crates.io.
- `Locking 36 packages`: it chose an exact version of chrono, `0.4.45`, and of every crate chrono depends on, and
  wrote them all into a new file, `Cargo.lock`. Some of the 36 are only for other systems, such as Windows or
  phones, and are never built here.
- `Compiling chrono v0.4.45` and the three lines before it: it downloaded and built chrono and the crates chrono
  needs on Linux. They are built once; the next `cargo run` builds only your code.
- Then your package, which can now `use chrono::...` the way it uses `std::...`.

In the code:

- `use chrono::{Days, NaiveDate};` brings in two types from the crate. A `NaiveDate` is a calendar date with no
  time zone; "naive" is chrono's word for "without a time zone".
- `NaiveDate::from_ymd_opt(2026, 11, 16)` makes a date from a year, a month and a day. It returns an `Option`,
  because not every three numbers are a date, and `expect` from [[errors-as-values]] takes the date out.
- `borrowed + Days::new(21)` adds 21 days, across month ends and leap years.
- A `NaiveDate` prints with `{}` as year-month-day, and `due.format("%A")` writes it another way: `%A` is the full
  name of the day of the week. The docs list every letter you can use.

## Cargo.lock: the exact versions

`Cargo.lock` is Cargo's record of the exact version of every crate the build used:

```console
$ ls
Cargo.lock
Cargo.toml
src
target
$ head -20 Cargo.lock
# This file is automatically @generated by Cargo.
# It is not intended for manual editing.
version = 4

[[package]]
name = "android_system_properties"
version = "0.1.6"
source = "registry+https://github.com/rust-lang/crates.io-index"
checksum = "ae221649c9976a6f6c56ae1facf410f3ddb33cc661c4b7b61020a912d4237fbc"
dependencies = [
 "libc",
]

[[package]]
name = "autocfg"
version = "1.5.1"
source = "registry+https://github.com/rust-lang/crates.io-index"
checksum = "f2032f911046de80f0a198e0901378627c33f59ea0ac00e363d481118bd70a53"

[[package]]
```

`Cargo.toml` says what you are willing to accept, `0.4`; `Cargo.lock` says what you got, `0.4.45`. As long as the
lock file is there, every build, on your machine or anyone else's, uses exactly those versions, even after chrono
0.4.46 comes out. Its `checksum`, a long number worked out from the crate's bytes, lets Cargo check that the
download is the very crate that was locked. You never edit it by hand; `cargo update` moves it to the newest
versions your requirements allow, when you choose to.

## `cargo add` writes the line for you

Typing the line works, and `cargo add` does the same with the newest version, in a new package:

```console
$ cargo add chrono
    Updating crates.io index
      Adding chrono v0.4.45 to dependencies
             Features:
             + alloc
             + clock
             + iana-time-zone
             + js-sys
             + now
             + oldtime
             + std
             + wasm-bindgen
             + wasmbind
             + winapi
             + windows-link
             - __internal_bench
             - arbitrary
             - core-error
             - defmt
             - libc
             - pure-rust-locales
             - rkyv
             - rkyv-16
             - rkyv-32
             - rkyv-64
             - rkyv-validation
             - serde
             - unstable-locales
    Updating crates.io index
     Locking 36 packages to highest Rust 1.99.0 compatible versions
$ tail -3 Cargo.toml

[dependencies]
chrono = "0.4.45"
```

The list is chrono's features. A **feature** is an optional part of a crate that you can turn on or off. A `+` is
on and a `-` is off. You need none of the extras, so leave them as they are. The line it wrote, `"0.4.45"`, means
"0.4.45 or any later 0.4".

The sandbox keeps a copy of the crates this course uses, chrono among them. If your sandbox cannot reach the
internet, add `--offline` to `cargo add` and `cargo build`, and Cargo uses that copy instead of crates.io.

## More from chrono's documentation

Every crate on crates.io has its documentation on docs.rs, built by `cargo doc` from its doc comments, as in the
last lesson. The public types and functions those pages describe are the crate's **API**, the word from
[[maps-and-sets]]: everything your code may use, and the only part of the crate it can reach. You learn a crate from
its API pages, not from its code. chrono's page for `NaiveDate` lists what a date can do. Two more things from it:

```rust
use chrono::NaiveDate;

fn main() {
    let due = NaiveDate::from_ymd_opt(2026, 12, 7).expect("a real date");
    let returned = NaiveDate::from_ymd_opt(2027, 1, 2).expect("a real date");
    let late = (returned - due).num_days();
    println!("{late} days late");
    println!("{:?}", NaiveDate::from_ymd_opt(2026, 2, 29));
    println!("{:?}", NaiveDate::from_ymd_opt(2028, 2, 29));
}
```

```console
$ cargo run
   Compiling due_date v0.1.0 (/home/learner/lab/organizing-code/due_date)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/due_date`
26 days late
None
Some(2028-02-29)
```

- One date minus another is the time between them, and `num_days()` says how many whole days that is: from
  7 December to 2 January is 26 days.
- 2026 is not a leap year, so there is no 29 February 2026, and `from_ymd_opt` returns `None` instead of a wrong
  date. 2028 is a leap year.
- Only `Compiling due_date` this time: chrono was already built.

## When Cargo cannot find the crate

Use chrono in a package whose `Cargo.toml` does not list it:

```console
$ cargo build
   Compiling no_dep v0.1.0 (/home/learner/lab/organizing-code/no_dep)
error[E0432]: unresolved import `chrono`
 --> src/main.rs:1:5
  |
1 | use chrono::{Days, NaiveDate};
  |     ^^^^^^ use of unresolved module or unlinked crate `chrono`
  |
  = help: if you wanted to use a crate named `chrono`, use `cargo add chrono` to add it to your `Cargo.toml`

For more information about this error, try `rustc --explain E0432`.
error: could not compile `no_dep` (bin "no_dep") due to 1 previous error
```

The "unlinked crate" from the lesson on module files: the compiler has no crate of that name, and the help says how
to add it. Each package lists its own dependencies; chrono in `due_date` does not help `no_dep`.

Misspell the name in `Cargo.toml`, `crono = "0.4"`, and Cargo stops before the compiler starts:

```console
$ cargo build
    Updating crates.io index
error: no matching package named `crono` found
location searched: crates.io index
required by package `no_dep v0.1.0 (/home/learner/lab/organizing-code/no_dep)`
```

And ask for a version that does not exist, `chrono = "5"`:

```console
$ cargo build
    Updating crates.io index
error: failed to select a version for the requirement `chrono = "^5"`
candidate versions found which didn't match: 0.4.45, 0.4.44, 0.4.43, ...
location searched: crates.io index
required by package `no_dep v0.1.0 (/home/learner/lab/organizing-code/no_dep)`
help: if you are looking for the prerelease package it needs to be specified explicitly
    chrono = { version = "0.4.20-rc.1" }
```

`^5` is how Cargo writes the requirement `"5"`: version 5 or a later 5.x. The newest chrono is 0.4.45, so nothing
matches. Ignore the help about a "prerelease", a test version published before a real one; the fix is the version
that exists, `"0.4"`.

## Check yourself

What does this program print?

```rust
use chrono::{Days, NaiveDate};

fn main() {
    let borrowed = NaiveDate::from_ymd_opt(2026, 1, 25).expect("a real date");
    let due = borrowed + Days::new(14);
    println!("{due}");
}
```

```quiz
id: predict-add-days
question: What does the program above print?
options:
  - text: "`2026-02-08`"
    correct: true
  - text: "`2026-01-39`"
    why: "chrono moves into the next month: January has 31 days, so 25 + 14 is 8 February."
  - text: "`2026-02-09`"
    why: "Count from 25 January: 6 days to the end of January, then 8 more is 8 February."
explain: "Adding `Days` handles month ends, which is the reason to use the crate."
```

What does this program print?

```rust
use chrono::NaiveDate;

fn main() {
    let due = NaiveDate::from_ymd_opt(2026, 12, 7).expect("a real date");
    let returned = NaiveDate::from_ymd_opt(2026, 12, 1).expect("a real date");
    println!("{}", (returned - due).num_days());
    println!("{:?}", NaiveDate::from_ymd_opt(2027, 2, 29));
}
```

```quiz
id: predict-date-difference
question: What does the program above print?
options:
  - text: "`-6`, then `None`"
    correct: true
  - text: "`6`, then `None`"
    why: "The book came back before it was due, so `returned - due` is negative."
  - text: "`-6`, then `Some(2027-03-01)`"
    why: "2027 is not a leap year, and `from_ymd_opt` returns `None` for a date that does not exist instead of guessing."
explain: "A date subtraction keeps its sign, and a date that is not in the calendar is `None`."
```

```quiz
id: version-requirement
question: "`Cargo.toml` says `chrono = \"0.4\"`. Which versions may Cargo use?"
options:
  - text: "0.4.0 or any later 0.4, such as 0.4.45, but not 0.5"
    correct: true
  - text: Exactly 0.4.0
    why: "A plain version is a lower limit within the same compatible series. `\"=0.4.0\"` would mean exactly that."
  - text: Any version, the newest
    why: "A crate at 0.x may break code at each new second number, so Cargo stays within 0.4."
explain: "Semantic versioning lets Cargo take fixes and new features, never a version that may break your code."
```

```quiz
id: what-lock-records
question: What does `Cargo.lock` hold?
options:
  - text: The exact version of every crate the build uses, with a checksum of each
    correct: true
  - text: The versions you are willing to accept
    why: "That is `Cargo.toml`. `Cargo.lock` holds what Cargo chose."
  - text: A copy of each crate's code
    why: "The code is kept elsewhere, under `~/.cargo`. The lock file only names versions and checksums."
explain: "With the lock file, every build uses the same versions until you run `cargo update`."
```

```command
id: add-chrono
question: Type the command that adds the newest chrono to the package's dependencies.
accept: [cargo add chrono]
pattern: '^cargo add chrono( --offline)?$'
placeholder: cargo …
```

## Practice

**Prepare the sandbox for this task** makes `due_dates` and `weekdays` in `~/lab/organizing-code`, if they are not
there yet.

```task
id: due-dates-with-chrono
title: Due dates with chrono
goal: |
  `~/lab/organizing-code/due_dates` is a library for a lending desk. Its `src/lib.rs` already says `use chrono::{Days, NaiveDate};`, but the package does not list chrono, so it does not build. Do two things:

  1. Add chrono to the package's dependencies.
  2. Replace each `todo!()`: `due_date(borrowed)` returns the date `LOAN_DAYS` days after `borrowed`, and `days_late(due, returned)` returns how many days after `due` the book came back, or 0 when it came back on time or early.

  The checks call both functions with dates of their own, across a new year and a 29 February, and the build must have no warnings.
hints:
  - "`cargo add chrono` writes the line (with `--offline` if the sandbox has no internet), or type `chrono = \"0.4\"` under `[dependencies]` in `Cargo.toml`."
  - "`borrowed + Days::new(LOAN_DAYS)` is the due date."
  - "`(returned - due).num_days()` is negative when the book came back early; return 0 then."
folder: /home/learner/lab/organizing-code/due_dates
setup: |
  @include shared/crate.sh
checks:
  - name: The package depends on chrono
    run: cd /home/learner/lab/organizing-code/due_dates && cargo metadata --offline --no-deps --format-version 1 2>/dev/null | jq -r '.packages[0].dependencies[].name'
    expect: chrono
  - name: A book is due three weeks after it is borrowed
    run: |
      sy-test /home/learner/lab/organizing-code/due_dates <<'RS'
      use chrono::NaiveDate;
      use due_dates::due_date;
      fn date(y: i32, m: u32, d: u32) -> NaiveDate {
          NaiveDate::from_ymd_opt(y, m, d).unwrap()
      }
      #[test]
      fn three_weeks() {
          assert_eq!(due_date(date(2026, 11, 16)), date(2026, 12, 7));
      }
      #[test]
      fn across_a_new_year_and_a_leap_day() {
          assert_eq!(due_date(date(2026, 12, 20)), date(2027, 1, 10));
          assert_eq!(due_date(date(2028, 2, 20)), date(2028, 3, 12));
      }
      RS
    expect: ok
  - name: Days late counts after the due date, and is 0 for on time or early
    run: |
      sy-test /home/learner/lab/organizing-code/due_dates <<'RS'
      use chrono::NaiveDate;
      use due_dates::days_late;
      fn date(y: i32, m: u32, d: u32) -> NaiveDate {
          NaiveDate::from_ymd_opt(y, m, d).unwrap()
      }
      #[test]
      fn late() {
          assert_eq!(days_late(date(2026, 12, 7), date(2026, 12, 10)), 3);
          assert_eq!(days_late(date(2026, 12, 7), date(2027, 1, 2)), 26);
      }
      #[test]
      fn on_time_or_early() {
          assert_eq!(days_late(date(2026, 12, 7), date(2026, 12, 7)), 0);
          assert_eq!(days_late(date(2026, 12, 7), date(2026, 12, 1)), 0);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/organizing-code/due_dates
    expect: no warnings
solution: |
  cd /home/learner/lab/organizing-code/due_dates
  cargo add -q --offline chrono
  cat > src/lib.rs <<'RS'
  use chrono::{Days, NaiveDate};

  /// How many days a book may be kept.
  pub const LOAN_DAYS: u64 = 21;

  /// The date a book borrowed on `borrowed` is due back: `LOAN_DAYS` days later.
  pub fn due_date(borrowed: NaiveDate) -> NaiveDate {
      borrowed + Days::new(LOAN_DAYS)
  }

  /// How many days late a book due on `due` is when it comes back on `returned`; 0 when it is on time or early.
  pub fn days_late(due: NaiveDate, returned: NaiveDate) -> i64 {
      let days = (returned - due).num_days();
      if days > 0 { days } else { 0 }
  }
  RS
  cargo build
```

```task
id: weekday-of-each-date
title: Which day of the week
goal: |
  `~/lab/organizing-code/weekdays` already lists chrono in `Cargo.toml`, and for now only prints back its arguments. Make it read each argument as a date written year-month-day and print the day of the week it falls on, or say it is not a date:

      $ cargo run -q -- 2026-12-24 2026-02-30 2027-01-01 tomorrow
      2026-12-24 is a Thursday
      2026-02-30 is not a date
      2027-01-01 is a Friday
      tomorrow is not a date

  The build must have no warnings. Finding the function that reads a date from text is part of the task: look for "parse" on chrono's `NaiveDate` page.
hints:
  - "`NaiveDate::parse_from_str(&arg, \"%Y-%m-%d\")` reads a date written year-month-day and returns a `Result`."
  - "`match` on it: `Ok(date)` prints the day with `date.format(\"%A\")`, and `Err(_)` prints that it is not a date."
folder: /home/learner/lab/organizing-code/weekdays
setup: |
  @include shared/crate.sh
checks:
  - name: The program names the day of each date, and refuses the others
    run: sy-run /home/learner/lab/organizing-code/weekdays 2026-12-24 2026-02-30 2027-01-01 tomorrow
    expect: |-
      2026-12-24 is a Thursday
      2026-02-30 is not a date
      2027-01-01 is a Friday
      tomorrow is not a date
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/organizing-code/weekdays
    expect: no warnings
solution: |
  cd /home/learner/lab/organizing-code/weekdays
  cat > src/main.rs <<'RS'
  use chrono::NaiveDate;

  fn main() {
      for arg in std::env::args().skip(1) {
          match NaiveDate::parse_from_str(&arg, "%Y-%m-%d") {
              Ok(date) => println!("{arg} is a {}", date.format("%A")),
              Err(_) => println!("{arg} is not a date"),
          }
      }
  }
  RS
  cargo run -q -- 2026-12-24 2026-02-30 2027-01-01 tomorrow
```

```mistakes Common mistakes
- **Using a crate the package does not list.** ``error[E0432]: unresolved import `chrono` `` with ``use of unresolved module or unlinked crate `chrono` `` and the help ``use `cargo add chrono` ``. Add it to this package's `Cargo.toml`.
- **A misspelled crate name.** ``error: no matching package named `crono` found``. Check the name on crates.io or docs.rs.
- **A version that does not exist.** ``error: failed to select a version for the requirement `chrono = "^5"` ``, with the versions it did find. Use one of those.
- **Treating `from_ymd_opt` as if it always gives a date.** It returns an `Option`; `from_ymd_opt(2026, 2, 29)` is `None`. Handle the `None`, or `expect` it only when the numbers are written in the code and known to be a real date.
- **Editing `Cargo.lock` by hand.** Change `Cargo.toml` and let Cargo rewrite the lock, or run `cargo update`.
```

## Words from this lesson

- **crates.io**: the public registry where Rust programmers publish crates for anyone to use.
- **registry**: a service that lists crates and their versions, and serves their code.
- **dependency**: a crate a package uses, listed under `[dependencies]` in its `Cargo.toml`.
- **version**: three numbers, such as `0.4.45`, that name one release of a crate.
- **semantic versioning**: the rule that only a new first number (or second, for `0.x`) may break code that worked.
- **version requirement**: the versions a package accepts, such as `"0.4"` for any 0.4 from 0.4.0 on.
- **`Cargo.lock`**: the file where Cargo records the exact version of every crate a build uses.
- **`cargo add`**: adds a dependency to `Cargo.toml` with the newest version.
- **feature**: an optional part of a crate that can be turned on or off.
- **API**: the public types and functions a crate offers other code, which its documentation describes.
- **chrono**: a widely used crate for dates and times; its `NaiveDate` is a calendar date with no time zone.
