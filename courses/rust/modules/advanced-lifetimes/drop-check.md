---
id: drop-check
title: "Drop check"
summary: "A value can borrow from another part of itself, until its type gets a destructor: then the drop checker makes everything it borrows strictly outlive it, whatever the destructor reads and however its fields are ordered. This lesson sees E0597 come from a destructor, fixes it by declaring the borrowed data first, watches the drop order of variables, fields, tuples and arrays, sees why a `Vec<&str>` is exempt while a `Vec` of values with destructors isn't, and moves a destructor to a part of a type that borrows nothing."
minutes: 40
objectives:
  - "Explain why a type that implements `Drop` must have everything it borrows strictly outlive it"
  - "Read the E0597 that a destructor causes, and fix it by declaring the borrowed data first"
  - "Predict the drop order of variables, struct and tuple fields, and array elements"
  - "Explain the standard library's `#[may_dangle]` exception for `Vec`, and move a destructor to a part of a type that borrows nothing"
sources:
  - title: "The Rustonomicon, Drop Check"
    url: https://doc.rust-lang.org/nomicon/dropck.html
  - title: "The Rust Reference, Destructors"
    url: https://doc.rust-lang.org/reference/destructors.html
resources:
  - title: "The Rustonomicon, PhantomData"
    url: https://doc.rust-lang.org/nomicon/phantom-data.html
    kind: book
    note: "Its section on the standard library's `#[may_dangle]` shows the `Vec<&str>` that a plain `Drop` impl would reject, and why `Vec` still needs a `PhantomData<T>` so that its elements' own destructors are checked."
---

## A destructor changes the rules

A value can hold a borrow of another part of the same value. The Rustonomicon's example is a `World` whose `inspector` borrows its `days`. `~/lab/dropck` is a binary for trying it:

```console runnable
$ cargo new dropck
    Creating binary (application) `dropck` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
struct Inspector<'a>(&'a u8);

struct World<'a> {
    inspector: Option<Inspector<'a>>,
    days: Box<u8>,
}

fn main() {
    let mut world = World {
        inspector: None,
        days: Box::new(1),
    };
    world.inspector = Some(Inspector(&world.days));
    if let Some(inspector) = &world.inspector {
        println!("inspecting {} days", inspector.0);
    }
}
$ cargo run -q
inspecting 1 days
```

- `world.inspector = Some(Inspector(&world.days))`: one field of `world` borrows another. `world` is dropped at the end of `main`, both fields with it.
- It compiles, and prints `inspecting 1 days`. The Rustonomicon: "The fact that days does not strictly outlive inspector doesn’t matter. As long as the inspector is alive, so is days."

Giving `Inspector` a destructor that reads what it borrows breaks it:

```console runnable
$ cat src/main.rs
struct Inspector<'a>(&'a u8);

impl<'a> Drop for Inspector<'a> {
    fn drop(&mut self) {
        println!("I was only {} days from retirement!", self.0);
    }
}

struct World<'a> {
    inspector: Option<Inspector<'a>>,
    days: Box<u8>,
}

fn main() {
    let mut world = World {
        inspector: None,
        days: Box::new(1),
    };
    world.inspector = Some(Inspector(&world.days));
}
$ cargo build -q
error[E0597]: `world.days` does not live long enough
  --> src/main.rs:19:38
   |
15 |     let mut world = World {
   |         --------- binding `world` declared here
...
19 |     world.inspector = Some(Inspector(&world.days));
   |                                      ^^^^^^^^^^^ borrowed value does not live long enough
20 | }
   | -
   | |
   | `world.days` dropped here while still borrowed
   | borrow might be used here, when `world` is dropped and runs the destructor for type `World<'_>`

For more information about this error, try `rustc --explain E0597`.
error: could not compile `dropck` (bin "dropck") due to 1 previous error
```

- E0597: "`world.days` does not live long enough", and "`world.days` dropped here while still borrowed" at the closing brace of `main`.
- The last label says what would use the borrow: "borrow might be used here, when `world` is dropped and runs the destructor for type `World<'_>`". `World` has no `Drop` impl, but its destructor drops its fields, and dropping `inspector` runs `Inspector::drop`, which reads `self.0`.
- The Rustonomicon on why: "Implementing Drop lets the Inspector execute some arbitrary code during its death. This means it can potentially observe that types that are supposed to live as long as it does actually were destroyed first."

## The drop checker's rule

The check that rejected it is the **drop checker**, dropck. Its rule, from the Rustonomicon: "For a generic type to soundly implement drop, its generics arguments must strictly outlive it." `Inspector<'a>` implements `Drop`, so what `'a` borrows must outlive the `Inspector`, not just live as long as it. "Interestingly, only generic types need to worry about this. If they aren’t generic, then the only lifetimes they can harbor are 'static, which will truly live forever."

`inspector` comes first in `World`, and the Reference says "The fields of a struct are dropped in declaration order", so `days` would still be there when `Inspector::drop` read it. The checker doesn't use that order. The Rustonomicon asks it of a tuple's two fields, "does it mean the right one strictly outlives it in the eyes of the borrow checker? The answer to this question is no." With the fields the other way round, `days` would really be freed first, and the error is the same:

```console runnable
$ cat src/main.rs
struct Inspector<'a>(&'a u8);

impl<'a> Drop for Inspector<'a> {
    fn drop(&mut self) {
        println!("I was only {} days from retirement!", self.0);
    }
}

struct World<'a> {
    days: Box<u8>,
    inspector: Option<Inspector<'a>>,
}

fn main() {
    let mut world = World {
        days: Box::new(1),
        inspector: None,
    };
    world.inspector = Some(Inspector(&world.days));
}
$ cargo build -q
error[E0597]: `world.days` does not live long enough
  --> src/main.rs:19:38
   |
15 |     let mut world = World {
   |         --------- binding `world` declared here
...
19 |     world.inspector = Some(Inspector(&world.days));
   |                                      ^^^^^^^^^^^ borrowed value does not live long enough
20 | }
   | -
   | |
   | `world.days` dropped here while still borrowed
   | borrow might be used here, when `world` is dropped and runs the destructor for type `World<'_>`

For more information about this error, try `rustc --explain E0597`.
error: could not compile `dropck` (bin "dropck") due to 1 previous error
```

The checker doesn't look inside `drop` either. This `Inspector` is the Rustonomicon's one that "knows when *not* to inspect": its destructor prints only its `&'static str`, never `self.0`:

```console runnable
$ cat src/main.rs
struct Inspector<'a>(&'a u8, &'static str);

impl<'a> Drop for Inspector<'a> {
    fn drop(&mut self) {
        println!("Inspector(_, {}) knows when *not* to inspect.", self.1);
    }
}

struct World<'a> {
    inspector: Option<Inspector<'a>>,
    days: Box<u8>,
}

fn main() {
    let mut world = World {
        inspector: None,
        days: Box::new(1),
    };
    world.inspector = Some(Inspector(&world.days, "gadget"));
    if let Some(inspector) = &world.inspector {
        println!("inspecting {} days", inspector.0);
    }
}
$ cargo build -q
error[E0597]: `world.days` does not live long enough
  --> src/main.rs:19:38
   |
15 |     let mut world = World {
   |         --------- binding `world` declared here
...
19 |     world.inspector = Some(Inspector(&world.days, "gadget"));
   |                                      ^^^^^^^^^^^ borrowed value does not live long enough
...
23 | }
   | -
   | |
   | `world.days` dropped here while still borrowed
   | borrow might be used here, when `world` is dropped and runs the destructor for type `World<'_>`

For more information about this error, try `rustc --explain E0597`.
error: could not compile `dropck` (bin "dropck") due to 1 previous error
```

- The same E0597, though the destructor couldn't read freed memory.
- "The reason is that the borrow checking analysis of main does not know about the internals of each Inspector’s Drop implementation. As far as the borrow checker knows while it is analyzing main, the body of an inspector’s destructor might access that borrowed data."
- "Therefore, the drop checker forces all borrowed data in a value to strictly outlive that value."

## Declare the borrowed data first

Variables, unlike fields, do strictly outlive each other. The Reference: "When control flow leaves a drop scope all variables associated to that scope are dropped in reverse order of declaration". So `days` moves out of `World` into a variable declared before `world`:

```console runnable
$ cat src/main.rs
struct Inspector<'a>(&'a u8);

impl<'a> Drop for Inspector<'a> {
    fn drop(&mut self) {
        println!("I was only {} days from retirement!", self.0);
    }
}

struct World<'a> {
    inspector: Option<Inspector<'a>>,
}

fn main() {
    let days = Box::new(1);
    let world = World {
        inspector: Some(Inspector(&days)),
    };
    println!("world has an inspector: {}", world.inspector.is_some());
}
$ cargo run -q
world has an inspector: true
I was only 1 days from retirement!
```

- `world` is declared after `days`, so it's dropped before it: `days` strictly outlives the `Inspector`, and the program compiles.
- `world has an inspector: true` is the last line of `main`. Then `world` is dropped and its `Inspector` reads `days`, which is still there: `I was only 1 days from retirement!`.

It's the declaration that counts, not when the variable gets its value:

```console runnable
$ cat src/main.rs
struct Inspector<'a>(&'a u8);

impl<'a> Drop for Inspector<'a> {
    fn drop(&mut self) {
        println!("I was only {} days from retirement!", self.0);
    }
}

struct World<'a> {
    inspector: Option<Inspector<'a>>,
}

fn main() {
    let world;
    let days = Box::new(1);
    world = World {
        inspector: Some(Inspector(&days)),
    };
    println!("world has an inspector: {}", world.inspector.is_some());
}
$ cargo build -q
error[E0597]: `days` does not live long enough
  --> src/main.rs:17:35
   |
15 |     let days = Box::new(1);
   |         ---- binding `days` declared here
16 |     world = World {
17 |         inspector: Some(Inspector(&days)),
   |                                   ^^^^^ borrowed value does not live long enough
...
20 | }
   | -
   | |
   | `days` dropped here while still borrowed
   | borrow might be used here, when `world` is dropped and runs the destructor for type `World<'_>`
   |
   = note: values in a scope are dropped in the opposite order they are defined

For more information about this error, try `rustc --explain E0597`.
error: could not compile `dropck` (bin "dropck") due to 1 previous error
```

- `let world;` declares `world` first and gives it a value later. It's still dropped last, after `days`, so `days` is "dropped here while still borrowed".
- The note says the rule: "values in a scope are dropped in the opposite order they are defined".

Each kind of value has an order of its own. `Noisy` prints its name when it's dropped:

```console runnable
$ cat src/main.rs
struct Noisy(&'static str);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop {}", self.0);
    }
}

// the fields are never read, only dropped
#[allow(dead_code)]
struct Pair {
    first: Noisy,
    second: Noisy,
}

fn main() {
    let _a = Noisy("a");
    let _b = Noisy("b");
    let _pair = Pair {
        first: Noisy("pair.first"),
        second: Noisy("pair.second"),
    };
    let _tuple = (Noisy("tuple.0"), Noisy("tuple.1"));
    let _array = [Noisy("array[0]"), Noisy("array[1]")];
    println!("end of main");
}
$ cargo run -q
end of main
drop array[0]
drop array[1]
drop tuple.0
drop tuple.1
drop pair.first
drop pair.second
drop b
drop a
```

- Variables go in reverse: `_array`, `_tuple`, `_pair`, `_b` and `_a`, last declared first.
- Inside each, the order is forward. The Reference: "The fields of a struct are dropped in declaration order", "The fields of a tuple are dropped in order", and "The elements of an array or owned slice are dropped from the first element to the last."
- `#[allow(dead_code)]` is on `Pair` because its fields are never read, only dropped.

The first task of this lesson is two functions that declare a value with a destructor before what it borrows.

## The standard library's exception

`Vec` has a `Drop` impl, to free its buffer, so by the rule a `Vec<&'a str>` would need what it borrows to outlive it. It doesn't:

```console runnable
$ cat src/main.rs
fn main() {
    let mut names: Vec<&str> = Vec::new();
    let owned = String::from("ferris");
    names.push(&owned);
    println!("{names:?}");
}
$ cargo run -q
["ferris"]
```

- `names` is declared before `owned`, so `owned` is dropped first, while `names` still holds `&owned`. It compiles, and prints `["ferris"]`.
- The Rustonomicon gives the reason: "the standard library uses an unstable and unsafe attribute to opt back into the old “unchecked” drop-checking behavior" for `Vec`. The attribute is `#[may_dangle]`, and the standard library writes `unsafe impl<#[may_dangle] T> Drop for Vec<T>`: a promise that dropping a `Vec` doesn't use its `T`s, other than dropping them.
- It's unstable, behind the `dropck_eyepatch` feature, so code on stable Rust can't use it. "In all of the above cases where the &'a u8 is accessed in the destructor, adding the #[may_dangle] attribute makes the type vulnerable to misuse that the borrow checker will not catch, inviting havoc."

The promise has a limit. Dropping a `Vec` drops its elements, so the elements' own destructors still count:

```console runnable
$ cat src/main.rs
struct Inspector<'a>(&'a u8);

impl<'a> Drop for Inspector<'a> {
    fn drop(&mut self) {
        println!("I was only {} days from retirement!", self.0);
    }
}

fn main() {
    let mut inspectors = Vec::new();
    let days = Box::new(1);
    inspectors.push(Inspector(&days));
    println!("{} inspectors", inspectors.len());
}
$ cargo build -q
error[E0597]: `days` does not live long enough
  --> src/main.rs:12:31
   |
11 |     let days = Box::new(1);
   |         ---- binding `days` declared here
12 |     inspectors.push(Inspector(&days));
   |                               ^^^^^ borrowed value does not live long enough
13 |     println!("{} inspectors", inspectors.len());
14 | }
   | -
   | |
   | `days` dropped here while still borrowed
   | borrow might be used here, when `inspectors` is dropped and runs the `Drop` code for type `Vec`
   |
   = note: values in a scope are dropped in the opposite order they are defined

For more information about this error, try `rustc --explain E0597`.
error: could not compile `dropck` (bin "dropck") due to 1 previous error
```

- A `Vec<Inspector<'a>>` declared before `days`: E0597, "borrow might be used here, when `inspectors` is dropped and runs the `Drop` code for type `Vec`".
- The Rustonomicon: "“T may dangle provided it not be involved in some transitive drop glue”". A `&str` has no destructor. An `Inspector` has one that reads its `&u8`.

## Keep destructors off borrowed data

A type of your own that holds a `Vec<&'a str>` and implements `Drop` gets no exception, even when `drop` only counts:

```console runnable
$ cat src/main.rs
struct Log<'a> {
    lines: Vec<&'a str>,
}

impl Drop for Log<'_> {
    fn drop(&mut self) {
        println!("{} lines", self.lines.len());
    }
}

fn main() {
    let mut log = Log { lines: Vec::new() };
    let owned = String::from("ferris");
    log.lines.push(&owned);
}
$ cargo build -q
error[E0597]: `owned` does not live long enough
  --> src/main.rs:14:20
   |
13 |     let owned = String::from("ferris");
   |         ----- binding `owned` declared here
14 |     log.lines.push(&owned);
   |                    ^^^^^^ borrowed value does not live long enough
15 | }
   | -
   | |
   | `owned` dropped here while still borrowed
   | borrow might be used here, when `log` is dropped and runs the `Drop` code for type `Log`
   |
   = note: values in a scope are dropped in the opposite order they are defined

For more information about this error, try `rustc --explain E0597`.
error: could not compile `dropck` (bin "dropck") due to 1 previous error
```

- `Log::drop` reads only `self.lines.len()`, and the error is the same: "borrow might be used here, when `log` is dropped and runs the `Drop` code for type `Log`".

When the destructor doesn't need the borrowed data, it can move to a part of the type that has none:

```console runnable
$ cat src/main.rs
struct Count(usize);

impl Drop for Count {
    fn drop(&mut self) {
        println!("{} lines", self.0);
    }
}

struct Log<'a> {
    lines: Vec<&'a str>,
    count: Count,
}

fn main() {
    let mut log = Log {
        lines: Vec::new(),
        count: Count(0),
    };
    let owned = String::from("ferris");
    log.lines.push(&owned);
    log.count.0 += 1;
    println!("{:?}", log.lines);
}
$ cargo run -q
["ferris"]
1 lines
```

- `Count` holds the number and implements `Drop`. It has no lifetime, so the checker requires nothing of it.
- `Log` has no `Drop` impl now. Dropping it drops `lines`, a `Vec<&str>` covered by the standard library's promise, and `count`, which borrows nothing. So `owned` can be dropped first.
- It prints `["ferris"]`, and then `1 lines` when `log` is dropped at the end of `main`, after `owned`.

The second task of this lesson is a type to restructure this way.

## Check yourself

```quiz
id: why-error
question: "`world.inspector` borrows `world.days`. Why does it compile until `Inspector` implements `Drop`?"
options:
  - text: "A destructor can run code that reads the borrow while the value dies, so what it borrows must strictly outlive it"
    correct: true
  - text: "A struct with a destructor can't hold references"
    why: "It can, when what they borrow outlives it: `days` in its own variable, declared first, compiled."
  - text: "`Drop` moves `world.days` out of `world`"
    why: "Nothing moves. The error's last label is about what dropping `world` runs."
explain: "\"For a generic type to soundly implement drop, its generics arguments must strictly outlive it.\""
```

```quiz
id: field-order
question: "Does putting `inspector` before `days` in `World` fix the E0597?"
options:
  - text: "No: the checker doesn't use the order of fields, so either order fails"
    correct: true
  - text: "Yes: fields are dropped in declaration order, so `days` outlives `inspector`"
    why: "They are dropped in that order, but the error was the same with `inspector` first and with `days` first."
  - text: "Only with `#[repr(C)]`"
    why: "Layout has nothing to do with drop check."
explain: "Asked whether one field strictly outlives another \"in the eyes of the borrow checker\", the Rustonomicon says \"The answer to this question is no.\""
```

```quiz
id: never-reads
question: "The `Inspector` whose destructor prints only its `&'static str` still gets E0597. Why?"
options:
  - text: "The borrow checker doesn't look inside `drop`, so it assumes the destructor might read the borrow"
    correct: true
  - text: "`println!` reads every field of `self`"
    why: "It prints only `self.1`."
  - text: "A `&'static str` field makes the whole type `'static`"
    why: "`Inspector<'a>` still has its `'a`, from the `&'a u8`."
explain: "\"the borrow checking analysis of main does not know about the internals of each Inspector’s Drop implementation\"."
```

```quiz
id: declared
question: "`let world; let days = Box::new(1); world = World { inspector: Some(Inspector(&days)) };`. What happens?"
options:
  - text: "E0597: `world` is declared first, so it's dropped after `days`"
    correct: true
  - text: "It compiles: `days` gets its value before `world` does"
    why: "Drop order follows declarations: \"values in a scope are dropped in the opposite order they are defined\"."
  - text: "E0381, `world` used before it's assigned"
    why: "`world` is assigned before it's used, so the only error was `days` not living long enough."
explain: "Declaring `days` before `world` makes it strictly outlive `world`."
```

```quiz
id: order
question: "`let a = Noisy(\"a\"); let t = (Noisy(\"t0\"), Noisy(\"t1\"));`. In what order are they dropped at the end of the scope?"
options:
  - text: "`t0`, `t1`, `a`"
    correct: true
  - text: "`t1`, `t0`, `a`"
    why: "\"The fields of a tuple are dropped in order\": `tuple.0` was dropped before `tuple.1`."
  - text: "`a`, `t0`, `t1`"
    why: "Variables go in reverse: `t` was declared last, so it's dropped first."
explain: "Variables in reverse order of declaration, and inside each, fields and elements forwards."
```

```quiz
id: vec-refs
question: "Why does a `Vec<&str>` declared before the `String` it borrows compile, though `Vec` implements `Drop`?"
options:
  - text: "The standard library's `Drop` for `Vec` is marked `#[may_dangle]`, a promise not to use its elements except to drop them"
    correct: true
  - text: "The compiler drops `Vec`s before other variables"
    why: "`names` was declared first, so it was dropped last, after `owned`."
  - text: "A `Vec` copies the strings it's given"
    why: "A `Vec<&str>` holds references, and `names.push(&owned)` pushed one."
explain: "`#[may_dangle]` is unstable, so code on stable Rust can't make the same promise."
```

```quiz
id: vec-inspectors
question: "Why is a `Vec<Inspector<'a>>` declared before `days` rejected, when a `Vec<&str>` isn't?"
options:
  - text: "Dropping the `Vec` drops each `Inspector`, whose own destructor reads the borrow"
    correct: true
  - text: "`#[may_dangle]` only applies to `&str`"
    why: "It's written for any `T`: `unsafe impl<#[may_dangle] T> Drop for Vec<T>`."
  - text: "`Inspector` isn't `Copy`"
    why: "The error was about what dropping `inspectors` runs, the `Drop` code for `Vec`."
explain: "\"T may dangle provided it not be involved in some transitive drop glue\"."
```

```quiz
id: move-drop
question: "`Log<'a>` holds a `Vec<&'a str>`, and its `Drop` only prints a count. How can a `String` it borrows be declared after it?"
options:
  - text: "Move the count and the `Drop` impl into a field type that borrows nothing, so `Log` has no `Drop` impl"
    correct: true
  - text: "Read only `self.lines.len()` in `drop`"
    why: "That's what `Log::drop` did, and it was still E0597: the checker doesn't look inside `drop`."
  - text: "Put the `lines` field last"
    why: "Field order doesn't change what the checker requires."
explain: "Without a `Drop` impl, `Log` is checked by its fields' destructors: a `Vec<&str>`, which may dangle, and `Count`, which has no lifetime."
```

```command
id: explain
question: "Read the compiler's explanation of the error a destructor caused all through this lesson."
accept: [rustc --explain E0597]
pattern: '^rustc --explain[ =]E0597$'
placeholder: rustc …
```

## Practice

```task
id: report
title: A report dropped too late
goal: |
  `~/lab/report` is a library with `Report`, which collects borrowed lines and writes them to an output, joined with `" | "`, when it's dropped. `shout_report` writes a report of the words of a text in capitals, and `numbered_report` one of its lines, numbered from 1.

  Neither function compiles: each makes the strings its report borrows after the report itself. Fix both so that they write the same reports. `Report` must keep its `Drop` implementation and borrow its lines, and the functions must still use it.
hints:
  - "Read the E0597's last label: the borrow \"might be used here, when `report` is dropped\". Which is dropped first, `report` or the strings?"
  - "Variables are dropped in the opposite order they're declared. Declare what the report borrows before the report."
folder: /home/learner/lab/report
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/report/Cargo.toml ]; then
    pkg /home/learner/lab/report
    cat > /home/learner/lab/report/src/lib.rs <<'RS'
  use std::cell::RefCell;

  /// Collects borrowed lines, and writes them to `out` when it's dropped.
  pub struct Report<'a> {
      out: &'a RefCell<Vec<String>>,
      lines: Vec<&'a str>,
  }

  impl<'a> Report<'a> {
      pub fn new(out: &'a RefCell<Vec<String>>) -> Report<'a> {
          Report {
              out,
              lines: Vec::new(),
          }
      }

      pub fn add(&mut self, line: &'a str) {
          self.lines.push(line);
      }
  }

  impl Drop for Report<'_> {
      fn drop(&mut self) {
          self.out.borrow_mut().push(self.lines.join(" | "));
      }
  }

  /// Writes a report of each word of `text`, in capitals.
  pub fn shout_report(text: &str, out: &RefCell<Vec<String>>) {
      let mut report = Report::new(out);
      let loud = text.to_uppercase();
      for word in loud.split_whitespace() {
          report.add(word);
      }
  }

  /// Writes a report of each line of `text`, numbered from 1.
  pub fn numbered_report(text: &str, out: &RefCell<Vec<String>>) {
      let mut report = Report::new(out);
      let mut numbered = Vec::new();
      for (i, line) in text.lines().enumerate() {
          numbered.push(format!("{}. {line}", i + 1));
      }
      for line in &numbered {
          report.add(line);
      }
  }
  RS
  fi
checks:
  - name: Both reports are written
    run: |
      sy-test /home/learner/lab/report <<'RS'
      use report::{Report, numbered_report, shout_report};
      use std::cell::RefCell;

      #[test]
      fn shouts() {
          let out = RefCell::new(Vec::new());
          shout_report("make  some noise", &out);
          shout_report("", &out);
          assert_eq!(out.into_inner(), ["MAKE | SOME | NOISE", ""]);
      }

      #[test]
      fn numbers() {
          let out = RefCell::new(Vec::new());
          numbered_report("first\nsecond\nthird", &out);
          assert_eq!(out.into_inner(), ["1. first | 2. second | 3. third"]);
      }

      #[test]
      fn writes_when_dropped() {
          let out = RefCell::new(Vec::new());
          let mut report = Report::new(&out);
          report.add("one");
          report.add("two");
          assert!(out.borrow().is_empty());
          drop(report);
          assert_eq!(out.into_inner(), ["one | two"]);
      }
      RS
    expect: ok
    timeout: 120
  - name: Report still borrows its lines and writes them on drop
    run: |
      cd /home/learner/lab/report
      grep -c -E "lines: Vec<&'a str>|impl Drop for Report" src/lib.rs
    expect: "2"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/report
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/report
  cat > src/lib.rs <<'RS'
  use std::cell::RefCell;

  /// Collects borrowed lines, and writes them to `out` when it's dropped.
  pub struct Report<'a> {
      out: &'a RefCell<Vec<String>>,
      lines: Vec<&'a str>,
  }

  impl<'a> Report<'a> {
      pub fn new(out: &'a RefCell<Vec<String>>) -> Report<'a> {
          Report {
              out,
              lines: Vec::new(),
          }
      }

      pub fn add(&mut self, line: &'a str) {
          self.lines.push(line);
      }
  }

  impl Drop for Report<'_> {
      fn drop(&mut self) {
          self.out.borrow_mut().push(self.lines.join(" | "));
      }
  }

  /// Writes a report of each word of `text`, in capitals.
  pub fn shout_report(text: &str, out: &RefCell<Vec<String>>) {
      let loud = text.to_uppercase();
      let mut report = Report::new(out);
      for word in loud.split_whitespace() {
          report.add(word);
      }
  }

  /// Writes a report of each line of `text`, numbered from 1.
  pub fn numbered_report(text: &str, out: &RefCell<Vec<String>>) {
      let mut numbered = Vec::new();
      for (i, line) in text.lines().enumerate() {
          numbered.push(format!("{}. {line}", i + 1));
      }
      let mut report = Report::new(out);
      for line in &numbered {
          report.add(line);
      }
  }
  RS
  cargo build
```

```task
id: lookups
title: A destructor that borrows nothing
goal: |
  `~/lab/lookups` is a library with `Lookups`, which learns borrowed keys and counts how many checks found a key and how many didn't. When it's dropped, it writes the counts to a shared log, as `"2 hits, 1 misses"`.

  The tests make the keys' `String` after the `Lookups`, as a caller would, and fail with E0597, though the destructor never reads a key. Restructure the library so that they compile: `Lookups` must still borrow its keys as `known: Vec<&'a str>`, and the counts must still be written to the log when it's dropped.
hints:
  - "Drop check makes everything a type with a `Drop` impl borrows outlive it, whatever `drop` reads. A type without one is checked by what its fields' destructors could reach."
  - "Move the counts and the log into a struct of their own, with no lifetime, and give that struct the `Drop` impl. `Lookups` keeps `known` and has the new struct as a field."
  - "A `Vec<&str>` field doesn't hold the keys back: the standard library's `Vec` promises its destructor won't read a `&str`."
folder: /home/learner/lab/lookups
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/lookups/Cargo.toml ]; then
    pkg /home/learner/lab/lookups
    cat > /home/learner/lab/lookups/src/lib.rs <<'RS'
  use std::cell::RefCell;
  use std::rc::Rc;

  /// Borrowed keys, and how many checks found one; writes the counts to `log` when dropped.
  pub struct Lookups<'a> {
      known: Vec<&'a str>,
      hits: usize,
      misses: usize,
      log: Rc<RefCell<Vec<String>>>,
  }

  impl<'a> Lookups<'a> {
      pub fn new(log: Rc<RefCell<Vec<String>>>) -> Lookups<'a> {
          Lookups {
              known: Vec::new(),
              hits: 0,
              misses: 0,
              log,
          }
      }

      pub fn learn(&mut self, key: &'a str) {
          self.known.push(key);
      }

      /// Whether `key` was learned, counted as a hit or a miss.
      pub fn check(&mut self, key: &str) -> bool {
          let found = self.known.contains(&key);
          if found {
              self.hits += 1;
          } else {
              self.misses += 1;
          }
          found
      }
  }

  impl Drop for Lookups<'_> {
      fn drop(&mut self) {
          let line = format!("{} hits, {} misses", self.hits, self.misses);
          self.log.borrow_mut().push(line);
      }
  }
  RS
  fi
checks:
  - name: Keys can be made after the Lookups
    run: |
      sy-test /home/learner/lab/lookups <<'RS'
      use lookups::Lookups;
      use std::cell::RefCell;
      use std::rc::Rc;

      #[test]
      fn keys_made_later() {
          let log = Rc::new(RefCell::new(Vec::new()));
          {
              let mut lookups = Lookups::new(Rc::clone(&log));
              let words = String::from("alpha beta");
              for word in words.split(' ') {
                  lookups.learn(word);
              }
              assert!(lookups.check("beta"));
              assert!(!lookups.check("gamma"));
              assert!(lookups.check("alpha"));
              assert!(log.borrow().is_empty());
          }
          assert_eq!(*log.borrow(), ["2 hits, 1 misses"]);
      }

      #[test]
      fn each_drop_writes_once() {
          let log = Rc::new(RefCell::new(Vec::new()));
          let mut first = Lookups::new(Rc::clone(&log));
          let key = String::from("k");
          first.learn(&key);
          assert!(!first.check("x"));
          let second = Lookups::new(Rc::clone(&log));
          drop(second);
          drop(first);
          assert_eq!(*log.borrow(), ["0 hits, 0 misses", "0 hits, 1 misses"]);
      }
      RS
    expect: ok
    timeout: 120
  - name: Lookups still borrows its keys
    run: |
      grep -c -E "known: Vec<&'a str>" /home/learner/lab/lookups/src/lib.rs
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/lookups
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/lookups
  cat > src/lib.rs <<'RS'
  use std::cell::RefCell;
  use std::rc::Rc;

  /// Borrowed keys, and how many checks found one; writes the counts to the log when dropped.
  pub struct Lookups<'a> {
      known: Vec<&'a str>,
      tally: Tally,
  }

  /// The counts, written to `log` when dropped. It borrows nothing.
  struct Tally {
      hits: usize,
      misses: usize,
      log: Rc<RefCell<Vec<String>>>,
  }

  impl<'a> Lookups<'a> {
      pub fn new(log: Rc<RefCell<Vec<String>>>) -> Lookups<'a> {
          Lookups {
              known: Vec::new(),
              tally: Tally {
                  hits: 0,
                  misses: 0,
                  log,
              },
          }
      }

      pub fn learn(&mut self, key: &'a str) {
          self.known.push(key);
      }

      /// Whether `key` was learned, counted as a hit or a miss.
      pub fn check(&mut self, key: &str) -> bool {
          let found = self.known.contains(&key);
          if found {
              self.tally.hits += 1;
          } else {
              self.tally.misses += 1;
          }
          found
      }
  }

  impl Drop for Tally {
      fn drop(&mut self) {
          let line = format!("{} hits, {} misses", self.hits, self.misses);
          self.log.borrow_mut().push(line);
      }
  }
  RS
  cargo build
```
