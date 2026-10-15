---
id: temporaries-and-scopes
title: "Temporaries and scopes"
summary: "A value an expression makes and nothing names is a temporary, and Rust drops it at the end of its scope: most often the statement. This lesson watches where temporaries are dropped, fixes a borrow of one that's dropped too soon, sees which `let`s extend a temporary to the end of the block, holds a lock longer than meant in a `match`, and runs the same programs in the 2021 and 2024 editions, which drop the temporaries of `if let` and of a block's tail at different points."
minutes: 45
objectives:
  - "Say where a temporary is dropped: at the end of its statement, or of a smaller scope such as an `if` condition or an operand of `||`"
  - "Fix a borrow of a temporary that's dropped while still in use, E0716, and know which `let`s extend a temporary's life"
  - "Predict how long a lock taken in a `match` scrutinee or an `if let` is held"
  - "Explain the 2024 edition's scopes for `if let` and tail expressions, and migrate code with `cargo fix --edition`"
sources:
  - title: "The Rust Reference, Destructors"
    url: https://doc.rust-lang.org/reference/destructors.html
  - title: "The Rust Edition Guide, Tail expression temporary scope"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/temporary-tail-expr-scope.html
  - title: "The Rust Edition Guide, if let temporary scope"
    url: https://doc.rust-lang.org/edition-guide/rust-2024/temporary-if-let-scope.html
resources:
  - title: "RFC 3606: Shorter temporary lifetimes in tail expressions"
    url: https://rust-lang.github.io/rfcs/3606-temporary-lifetimes-in-tail-expressions.html
    kind: spec
    note: "The RFC behind the 2024 change to tail expressions: its motivation, what it breaks, and how the edition migration handles that."
---

## Temporaries

An expression that makes a value and doesn't store it in a variable makes a **temporary**: a value with no name, which the compiler drops for you. When it's dropped matters as soon as it has a destructor, holds a lock, or is borrowed. The Reference: "Apart from lifetime extension, the temporary scope of an expression is the smallest scope that contains the expression and is one of the following", and the first on its list are "The entire function." and "A statement."

`~/lab/temps` is a binary for watching them. `Noisy` prints its name when it's dropped, as the Reference's own examples do:

```console runnable
$ cargo new temps
    Creating binary (application) `temps` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
struct Noisy(&'static str);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop({})", self.0);
    }
}

fn main() {
    let len = Noisy("statement").0.len();
    println!("after the statement: {len}");
    let kept = Noisy("local");
    println!("{} is still here", kept.0);
}
$ cargo run -q
drop(statement)
after the statement: 9
local is still here
drop(local)
```

- `Noisy("statement")` is a temporary. `.0` reads its field, and `.len()` gives a `usize`, 9, which `len` keeps. Nothing keeps the `Noisy`.
- It's dropped at the end of the `let` statement, its temporary scope: "drop(statement)" comes before "after the statement: 9".
- `kept` is a variable, so it lives to the end of `main`, and "drop(local)" is the last line.

## Smaller scopes

Some parts of a statement are temporary scopes of their own. Among them, "The non-pattern matching condition expression of an if or while expression", and "Each operand of a lazy boolean expression", `&&` and `||`:

```console runnable
$ cat src/main.rs
struct Noisy(&'static str);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop({})", self.0);
    }
}

fn main() {
    if Noisy("condition").0.len() > 3 {
        println!("in the body");
    }
    let found = Noisy("first").0.is_empty() || Noisy("second").0.len() == 6;
    println!("found: {found}");
}
$ cargo run -q
drop(condition)
in the body
drop(first)
drop(second)
found: true
```

- The `if`'s condition is its own scope, so `Noisy("condition")` is dropped once it's evaluated, before the body runs: "drop(condition)", then "in the body".
- Each operand of `||` is one too. `Noisy("first")` is dropped before the second operand starts, and `Noisy("second")` once the second has been evaluated: "second" is 6 bytes, so `found` is true.

## Borrowing a temporary

A temporary can be borrowed, and the borrow must end before it's dropped:

```console runnable
$ cat src/main.rs
fn main() {
    let name = String::from("  Ada  ").trim();
    println!("[{name}]");
}
$ cargo build -q
error[E0716]: temporary value dropped while borrowed
 --> src/main.rs:2:16
  |
2 |     let name = String::from("  Ada  ").trim();
  |                ^^^^^^^^^^^^^^^^^^^^^^^       - temporary value is freed at the end of this statement
  |                |
  |                creates a temporary value which is freed while still in use
3 |     println!("[{name}]");
  |                 ---- borrow later used here
  |
help: consider using a `let` binding to create a longer lived value
  |
2 ~     let binding = String::from("  Ada  ");
3 ~     let name = binding.trim();
  |

For more information about this error, try `rustc --explain E0716`.
error: could not compile `temps` (bin "temps") due to 1 previous error
```

- `String::from("  Ada  ")` is a temporary, and `.trim()` returns a `&str` that borrows it. The `String` is dropped at the end of the statement, and `name` is used on the next line: E0716, "temporary value dropped while borrowed".
- The labels show both ends: "creates a temporary value which is freed while still in use", and "temporary value is freed at the end of this statement".
- The help writes the fix: "consider using a `let` binding to create a longer lived value". A variable lives to the end of its block.

```console runnable
$ cat src/main.rs
fn main() {
    let padded = String::from("  Ada  ");
    let name = padded.trim();
    println!("[{name}]");
}
$ cargo run -q
[Ada]
```

- `padded` owns the `String`, and `name` borrows it: `[Ada]`.

The first task of this lesson is this error in a function that counts tags.

## Lifetime extension

Some temporaries in a `let` live as long as a variable would. The Reference: "The temporary scopes for expressions in let statements are sometimes extended to the scope of the block containing the let statement. This is done when the usual temporary scope would be too small, based on certain syntactic rules."

```console runnable
$ cat src/main.rs
struct Noisy(&'static str);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop({})", self.0);
    }
}

fn main() {
    let a = &Noisy("borrowed");
    let b = Some(&Noisy("in Some"));
    let c = (&Noisy("in a tuple"), 1);
    let d = { &Noisy("block tail") };
    println!("still here: {}, {}, {}, {}", a.0, b.unwrap().0, c.0.0, d.0);
}
$ cargo run -q
still here: borrowed, in Some, in a tuple, block tail
drop(block tail)
drop(in a tuple)
drop(in Some)
drop(borrowed)
```

- `&Noisy("borrowed")` is the whole initializer, and it's a borrow, so the `Noisy` it borrows is extended: "The operand of an extending borrow expression".
- The rule goes through a few kinds of expression that hold a borrow as they are: "The arguments to an extending tuple struct or tuple enum variant constructor expression", such as `Some(...)`, "The operand(s) of an extending array, cast, braced struct, or tuple expression", and "The final expression of an extending block expression".
- All four are alive at the `println!`, and they're dropped at the end of `main` the way variables are, last made first dropped: "block tail", "in a tuple", "in Some", "borrowed".

The rules are about the syntax of the `let`, not about what the code does with the borrow:

```console runnable
$ cat src/main.rs
struct Noisy(&'static str);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop({})", self.0);
    }
}

fn main() {
    let a = std::convert::identity(&Noisy("argument"));
    let b = match &Noisy("scrutinee") {
        n => n,
    };
    println!("{} {}", a.0, b.0);
}
$ cargo build -q
error[E0716]: temporary value dropped while borrowed
  --> src/main.rs:10:37
   |
10 |     let a = std::convert::identity(&Noisy("argument"));
   |                                     ^^^^^^^^^^^^^^^^^ - temporary value is freed at the end of this statement
   |                                     |
   |                                     creates a temporary value which is freed while still in use
...
14 |     println!("{} {}", a.0, b.0);
   |                       --- borrow later used here
   |
help: consider using a `let` binding to create a longer lived value
   |
10 ~     let binding = Noisy("argument");
11 ~     let a = std::convert::identity(&binding);
   |

error[E0716]: temporary value dropped while borrowed
  --> src/main.rs:11:20
   |
11 |     let b = match &Noisy("scrutinee") {
   |                    ^^^^^^^^^^^^^^^^^^ creates a temporary value which is freed while still in use
12 |         n => n,
13 |     };
   |      - temporary value is freed at the end of this statement
14 |     println!("{} {}", a.0, b.0);
   |                            --- borrow later used here
   |
help: consider using a `let` binding to create a longer lived value
   |
11 ~     let binding = Noisy("scrutinee");
12 ~     let b = match &binding {
   |

For more information about this error, try `rustc --explain E0716`.
error: could not compile `temps` (bin "temps") due to 2 previous errors
```

- `std::convert::identity` returns its argument, the same reference, but a function's argument isn't one of the extending expressions. The compiler doesn't look inside the function: the `Noisy` is dropped at the end of the statement, E0716.
- In a `match`, the arm is extending, "An arm expression of an extending match expression", and the scrutinee isn't. `&Noisy("scrutinee")` is dropped at the end of the statement, and `b` borrows it: E0716 again.
- The Reference sums it up: "So the borrow expressions in `&mut 0`, `(&1, &mut 2)`, and `Some(&mut 3)` are all extending expressions. The borrows in `&0 + &1` and `f(&mut 0)` are not." And it warns that "The exact rules for temporary lifetime extension are subject to change."

When the rule doesn't apply, a `let` for the value is the fix, as the help says each time.

## A lock in a match

A temporary that holds a lock keeps it locked until it's dropped. The scrutinee of a `match` is a place where that's easy to miss. The Reference: "The scrutinee of a match expression is not a temporary scope, so temporaries in the scrutinee can be dropped after the match expression."

```console runnable
$ cat src/main.rs
use std::sync::Mutex;

fn main() {
    let queue = Mutex::new(vec![1, 2, 3]);
    match queue.lock().unwrap().pop() {
        Some(n) => println!("got {n}, still locked: {}", queue.try_lock().is_err()),
        None => println!("empty"),
    }
    let next = queue.lock().unwrap().pop();
    match next {
        Some(n) => println!("got {n}, still locked: {}", queue.try_lock().is_err()),
        None => println!("empty"),
    }
}
$ cargo run -q
got 3, still locked: true
got 2, still locked: false
```

- `queue.lock().unwrap()` is a `MutexGuard`, a temporary in the scrutinee. `pop()` returns an `Option<i32>`, a value that borrows nothing, but the guard still lives to the end of the `match` statement.
- So in the arm, the mutex is still locked: `queue.try_lock().is_err()` is true. A `queue.lock()` in the arm would wait for a lock its own thread holds, and never return.
- `let next = queue.lock().unwrap().pop();` drops the guard at the end of the `let`. The second `match` runs with the mutex unlocked: "still locked: false".

## if let in 2024

An `if let` has a scrutinee too, and the editions treat it differently. The 2024 edition, which `cargo new` uses, drops its temporaries before the `else`. The Edition Guide's example reads a value under a read lock, and fills it under a write lock if it's empty. This version uses `try_write`, which returns an error instead of waiting when the lock is taken:

```console runnable
$ cat src/main.rs
use std::sync::RwLock;

fn fill(value: &RwLock<Option<bool>>) {
    if let Some(x) = *value.read().unwrap() {
        println!("value is {x}");
    } else {
        match value.try_write() {
            Ok(mut v) => {
                *v = Some(true);
                println!("filled it");
            }
            Err(e) => println!("can't write: {e}"),
        }
    }
}

fn main() {
    let value = RwLock::new(None);
    fill(&value);
    fill(&value);
}
$ cargo run -q
filled it
value is true
```

- The first call finds `None`, and goes to the `else`. The read guard from `value.read()` was dropped before it, so `try_write` gets the lock: "filled it".
- The second call finds `Some(true)`: "value is true".

The same program in the 2021 edition, set in `Cargo.toml`:

```console runnable
$ sed -i 's/^edition = .*/edition = "2021"/' Cargo.toml
$ cargo run -q
can't write: try_lock failed because the operation would block
can't write: try_lock failed because the operation would block
```

- In 2021, the read guard lives to the end of the whole `if let`, `else` included. `try_write` fails: "the operation would block", since a read lock is held. Nothing is filled, so the second call fails the same way.
- With `write()` in place of `try_write()`, the program would hang there. The Edition Guide: "In the case where the else block is executed, this causes a deadlock when it attempts to acquire a write lock."
- The 2024 rule: "In an `if let $pat = $expr { .. } else { .. }` expression, the temporary values generated from evaluating `$expr` will be dropped before the program enters the `else` branch instead of after."

The second task of this lesson is a cache that hangs this way, in a 2021 package.

## Migrating with cargo fix

`cargo fix --edition` moves a package to the next edition. It changes code whose meaning the new edition would change, so that it keeps the old one:

```console runnable
$ cargo fix --edition --allow-dirty -q
$ cat src/main.rs
use std::sync::RwLock;

fn fill(value: &RwLock<Option<bool>>) {
    match *value.read().unwrap() { Some(x) => {
        println!("value is {x}");
    } _ => {
        match value.try_write() {
            Ok(mut v) => {
                *v = Some(true);
                println!("filled it");
            }
            Err(e) => println!("can't write: {e}"),
        }
    }}
}

fn main() {
    let value = RwLock::new(None);
    fill(&value);
    fill(&value);
}
$ sed -i 's/^edition = .*/edition = "2024"/' Cargo.toml
```

- `cargo new` made a Git repository, and `cargo fix` won't change files that have changes not yet committed unless it's given `--allow-dirty`.
- The `if let` became a `match`, with `Some(x)` as the first arm and `_` as the second, the `else`. The Edition Guide: "It is always safe to rewrite if let with a match. The temporaries of the match scrutinee are extended past the end of the match expression (typically to the end of the statement), which is the same as the 2021 behavior of if let."
- So the migrated code still holds the read lock in the `_` arm, and `try_write` still fails. Here that's the bug: "In this particular example, that’s probably not what you want due to the aforementioned deadlock!" The guide's advice: "After the migration, it is recommended that you review all of the changes of if let to match and decide what is the behavior that you need with respect to when temporaries are dropped. If you determine that the change is unnecessary, then you can revert the change back to if let."
- The rewrite isn't formatted: `} _ => {` and `}}`. `cargo fmt` fixes that.
- `cargo fix` doesn't change `Cargo.toml`. Setting the edition there, as the `sed` does, is the last step.

## Tail expressions

The other change in 2024 is to the tail of a block, its last expression, with no `;`. Its temporaries used to outlive the block's variables:

```console runnable
$ cat src/main.rs
struct Noisy(&'static str);

impl Drop for Noisy {
    fn drop(&mut self) {
        println!("drop({})", self.0);
    }
}

fn tail() -> usize {
    let _local = Noisy("local");
    Noisy("tail temporary").0.len()
}

fn main() {
    println!("{}", tail());
}
$ cargo run -q
drop(tail temporary)
drop(local)
14
```

```console runnable
$ sed -i 's/^edition = .*/edition = "2021"/' Cargo.toml
$ cargo run -q
drop(local)
drop(tail temporary)
14
$ sed -i 's/^edition = .*/edition = "2024"/' Cargo.toml
```

- `tail()` has a variable, `_local`, and a tail expression that makes a temporary, `Noisy("tail temporary")`. The result is the length of its name, 14.
- In 2024, the temporary is dropped first, then `_local`. The Reference: "temporaries of tail expressions of blocks are dropped immediately after the tail expression is evaluated."
- In 2021 it's the other way round: `_local` is dropped when the body block ends, and the temporary after it, as the function returns. The Edition Guide: "Before 2024, temporaries from tail expressions of a block would be extended outside the block to the next temporary scope boundary. In many cases this would be the end of a statement or function body."
- A name that starts with `_` still binds the value, which lives to the end of the block. Only `_` itself drops it at once.

The 2021 order was more than a surprise. A temporary that borrows a variable of the block can't be dropped after that variable:

```console runnable
$ cat src/main.rs
use std::cell::RefCell;

fn f() -> usize {
    let c = RefCell::new("..");
    c.borrow().len()
}

fn main() {
    println!("{}", f());
}
$ cargo run -q
2
```

```console runnable
$ sed -i 's/^edition = .*/edition = "2021"/' Cargo.toml
$ cargo build -q
error[E0597]: `c` does not live long enough
 --> src/main.rs:5:5
  |
4 |     let c = RefCell::new("..");
  |         - binding `c` declared here
5 |     c.borrow().len()
  |     ^---------
  |     |
  |     borrowed value does not live long enough
  |     a temporary with access to the borrow is created here ...
6 | }
  | -
  | |
  | `c` dropped here while still borrowed
  | ... and the borrow might be used here, when that temporary is dropped and runs the destructor for type `Ref<'_, &str>`
  |
  = note: the temporary is part of an expression at the end of a block;
          consider forcing this temporary to be dropped sooner, before the block's local variables are dropped
help: for example, you could save the expression's value in a new local variable `x` and then make `x` be the expression at the end of the block
  |
5 |     let x = c.borrow().len(); x
  |     +++++++                 +++

For more information about this error, try `rustc --explain E0597`.
error: could not compile `temps` (bin "temps") due to 1 previous error
$ sed -i 's/^edition = .*/edition = "2024"/' Cargo.toml
```

- In 2024, `c.borrow().len()` compiles, and returns 2. The `Ref` from `c.borrow()` is dropped before `c`.
- In 2021, it's E0597, "`c` does not live long enough". The `Ref` is a temporary of the tail, dropped after `c`, and its destructor uses the borrow: "a temporary with access to the borrow is created here ...", "... and the borrow might be used here, when that temporary is dropped and runs the destructor for type `Ref<'_, &str>`".
- The help gives the fix 2021 needed: "save the expression's value in a new local variable `x` and then make `x` be the expression at the end of the block".

## Narrowed

A temporary that's dropped sooner can break code that used it later. The Edition Guide's example:

```console runnable
$ cat src/main.rs
fn main() {
    let x = { &String::from("1234") }.len();
    println!("{x}");
}
$ cargo build -q
error[E0716]: temporary value dropped while borrowed
 --> src/main.rs:2:16
  |
2 |     let x = { &String::from("1234") }.len();
  |                ^^^^^^^^^^^^^^^^^^^-   --- borrow later used by call
  |                |                  |
  |                |                  temporary value is freed at the end of this statement
  |                creates a temporary value which is freed while still in use
  |
  = note: consider using a `let` binding to create a longer lived value

For more information about this error, try `rustc --explain E0716`.
error: could not compile `temps` (bin "temps") due to 1 previous error
```

```console runnable
$ sed -i 's/^edition = .*/edition = "2021"/' Cargo.toml
$ cargo run -q
4
$ sed -i 's/^edition = .*/edition = "2024"/' Cargo.toml
```

- In 2021, the `String` made in the block lived past it, to the end of the statement, so `.len()` after the block could use it: 4.
- In 2024, the block's tail is a temporary scope, and the `String` is dropped at the end of the block, before `.len()` runs: E0716.

The guide's fix:

```console runnable
$ cat src/main.rs
fn main() {
    let s = { &String::from("1234") };
    let x = s.len();
    println!("{x}");
}
$ cargo run -q
4
```

- The block is now the whole initializer of `let s`, so its tail is extending, and the `String` lives as long as `s`. The Edition Guide: "This particular example takes advantage of temporary lifetime extension."

`cargo fix` can't rewrite tail expressions: "Unfortunately, there are no semantics-preserving rewrites to shorten the lifetime for temporary values in tail expressions". The `tail_expr_drop_order` lint warns about a temporary with a destructor in a tail expression, but "will otherwise not automatically make any changes". RFC 3606, this lesson's resource, is the proposal behind the change: why it was made, and what it breaks.

## Check yourself

```quiz
id: statement
question: "`let len = Noisy(\"x\").0.len();` When is the `Noisy` dropped?"
options:
  - text: "At the end of the `let` statement"
    correct: true
  - text: "At the end of the block, like a variable"
    why: "Nothing keeps it. \"drop(statement)\" came before the next line's output."
  - text: "Never: a temporary isn't dropped"
    why: "It's dropped at the end of its temporary scope, here the statement."
explain: "A temporary is dropped at the end of the smallest temporary scope that contains it, and a statement is one."
```

```quiz
id: trim
question: "Why is `let name = String::from(\"  Ada  \").trim();` rejected once `name` is used on the next line?"
options:
  - text: "The `String` is a temporary dropped at the end of the statement, and `name` borrows it"
    correct: true
  - text: "`trim` can't be called on a `String`"
    why: "It can, through `Deref` to `str`. The borrow outlives what it borrows."
  - text: "A `&str` can't be stored in a variable"
    why: "It can, while what it borrows is alive: `let padded = ...; let name = padded.trim();` compiled."
explain: "E0716, \"temporary value dropped while borrowed\". A `let` for the `String` makes it live to the end of the block."
```

```quiz
id: extended
question: "Which `let` keeps its temporary `Noisy` alive to the end of the block?"
options:
  - text: "`let b = Some(&Noisy(\"x\"));`"
    correct: true
  - text: "`let a = std::convert::identity(&Noisy(\"x\"));`"
    why: "A function's argument isn't an extending expression, whatever the function returns: E0716."
  - text: "`let b = match &Noisy(\"x\") { n => n };`"
    why: "The arm is extending, but the scrutinee isn't: E0716."
explain: "\"The arguments to an extending tuple struct or tuple enum variant constructor expression\" are extending, and `Some` is a tuple enum variant."
```

```quiz
id: match-lock
question: "In `match queue.lock().unwrap().pop() { Some(n) => ..., None => ... }`, is the mutex locked in the arms?"
options:
  - text: "Yes: the guard is a temporary in the scrutinee, and lives to the end of the `match`"
    correct: true
  - text: "No: `pop()` returned an `Option<i32>`, which doesn't borrow the guard"
    why: "What the value borrows doesn't matter. `try_lock()` in the arm failed: \"still locked: true\"."
  - text: "Only in the `Some` arm"
    why: "The guard's scope is the whole statement, every arm included."
explain: "\"The scrutinee of a match expression is not a temporary scope\". `let next = queue.lock().unwrap().pop();` drops the guard first."
```

```quiz
id: if-let
question: "`if let Some(x) = *value.read().unwrap() { ... } else { value.write() ... }` In which edition does the `else` get the write lock?"
options:
  - text: "2024: the read guard is dropped before the `else`"
    correct: true
  - text: "2021: the read guard is dropped at the end of the `if let`"
    why: "That's after the `else`, which is why 2021 failed: \"try_lock failed because the operation would block\"."
  - text: "Both: a read lock is always dropped before a write lock is taken"
    why: "Nothing drops a guard early. With `write()`, the 2021 version deadlocks."
explain: "\"if let temporaries are dropped before the else block\" is one of the 2024 edition's two narrowing rules."
```

```quiz
id: cargo-fix
question: "What did `cargo fix --edition` make of the `if let` with a read lock?"
options:
  - text: "A `match`, which keeps the lock through the `_` arm as 2021 did"
    correct: true
  - text: "The same `if let`: the 2024 behaviour is the fix"
    why: "It keeps the old meaning. Whether the new one is better is yours to decide, after the migration."
  - text: "A `let` for the guard, before the `if let`"
    why: "That would hold the lock through the `else` too. It wrote `match *value.read().unwrap() { Some(x) => ... _ => ... }`."
explain: "\"It is always safe to rewrite if let with a match.\" The guide recommends reviewing each one, and changing it back to `if let` where the old behaviour isn't needed."
```

```quiz
id: tail
question: "`fn tail() -> usize { let _local = Noisy(\"local\"); Noisy(\"tail temporary\").0.len() }` In 2024, which is dropped first?"
options:
  - text: "The tail temporary, then `_local`"
    correct: true
  - text: "`_local`, then the tail temporary"
    why: "That's 2021's order."
  - text: "`_local` is dropped at once, since its name starts with `_`"
    why: "Only `_` itself doesn't bind. `_local` lived to the end of the block."
explain: "\"temporaries of tail expressions of blocks are dropped immediately after the tail expression is evaluated.\" That's why `c.borrow().len()` at the end of a function compiles in 2024."
```

```quiz
id: narrowed
question: "`let x = { &String::from(\"1234\") }.len();` builds in 2021. Why not in 2024?"
options:
  - text: "The `String` is now dropped at the end of the block, before `.len()` runs"
    correct: true
  - text: "A block can't return a reference in 2024"
    why: "`let s = { &String::from(\"1234\") };` compiles: the block is the initializer, so its tail is extended."
  - text: "`.len()` can't be called on a block"
    why: "It's called on the block's value, a `&String`. The `String` is gone by then."
explain: "The tail of a block is a temporary scope in 2024. Lifting the block into a `let` of its own is the guide's fix."
```

```command
id: explain
question: "Read the compiler's explanation of the error that `String::from(\"  Ada  \").trim()` gave."
accept: [rustc --explain E0716]
pattern: '^rustc --explain[ =]E0716$'
placeholder: rustc …
```

## Practice

```task
id: tags
title: A tag list
goal: |
  `~/lab/tags` is a library with `tag_counts`, which reads a comma-separated list of tags, like `"Rust, async,rust , "`, and counts each tag, ignoring case and the spaces round it: `[("async", 1), ("rust", 2)]`, sorted by tag.

  It doesn't compile: E0716, a temporary dropped while still borrowed. Make it compile, with the same behaviour. The tags must still be borrowed while they're counted, as `&str`s, not copied into `String`s of their own: only the counts it returns hold `String`s.
hints:
  - "`text.to_lowercase()` makes a new `String`, and nothing holds it: it's a temporary, dropped at the end of the `let tags = ...;` statement. The `&str`s that `split` gave out borrow it."
  - "The compiler's help says what to do: a `let` binding for the `String`, so it lives to the end of the function."
folder: /home/learner/lab/tags
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/tags/Cargo.toml ]; then
    pkg /home/learner/lab/tags
    cat > /home/learner/lab/tags/src/lib.rs <<'RS'
  use std::collections::BTreeMap;

  /// How many times each tag is in `text`, a comma-separated list, ignoring case and the spaces
  /// round each tag. Sorted by tag.
  pub fn tag_counts(text: &str) -> Vec<(String, usize)> {
      let tags: Vec<&str> = text
          .to_lowercase()
          .split(',')
          .map(str::trim)
          .filter(|tag| !tag.is_empty())
          .collect();
      let mut counts: BTreeMap<&str, usize> = BTreeMap::new();
      for tag in tags {
          *counts.entry(tag).or_default() += 1;
      }
      counts
          .into_iter()
          .map(|(tag, n)| (tag.to_string(), n))
          .collect()
  }
  RS
  fi
checks:
  - name: Tags are counted, whatever their case and spaces
    run: |
      sy-test /home/learner/lab/tags <<'RS'
      use tags::tag_counts;

      fn counts(pairs: &[(&str, usize)]) -> Vec<(String, usize)> {
          pairs.iter().map(|&(tag, n)| (tag.to_string(), n)).collect()
      }

      #[test]
      fn counts_tags() {
          assert_eq!(tag_counts("Rust, async,rust , "), counts(&[("async", 1), ("rust", 2)]));
          assert_eq!(tag_counts("b,A,a ,B, b"), counts(&[("a", 2), ("b", 3)]));
          assert_eq!(tag_counts(" , ,"), counts(&[]));
          assert_eq!(tag_counts(""), counts(&[]));
      }
      RS
    expect: ok
    timeout: 120
  - name: The tags are still borrowed &strs
    run: grep -c 'Vec<&str>' /home/learner/lab/tags/src/lib.rs
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/tags
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/tags
  cat > src/lib.rs <<'RS'
  use std::collections::BTreeMap;

  /// How many times each tag is in `text`, a comma-separated list, ignoring case and the spaces
  /// round each tag. Sorted by tag.
  pub fn tag_counts(text: &str) -> Vec<(String, usize)> {
      let lower = text.to_lowercase();
      let tags: Vec<&str> = lower
          .split(',')
          .map(str::trim)
          .filter(|tag| !tag.is_empty())
          .collect();
      let mut counts: BTreeMap<&str, usize> = BTreeMap::new();
      for tag in tags {
          *counts.entry(tag).or_default() += 1;
      }
      counts
          .into_iter()
          .map(|(tag, n)| (tag.to_string(), n))
          .collect()
  }
  RS
  cargo build
```

```task
id: lengths
title: A cache that hangs
goal: |
  `~/lab/lengths` is a library with `Lengths`, a cache of the lengths of words, in characters, for many threads to share. `get(word)` reads the cache under a read lock, and on a miss works the length out and stores it under a write lock. `cached()` is how many words it holds.

  The package is on the 2021 edition, and `get` never returns the first time it's asked for a word it hasn't seen. Make it work. A word that's in the cache must still be found under a read lock, so that many threads can read at once.
hints:
  - "Where's the read guard that `self.known.read().unwrap()` makes dropped, in edition 2021? It's a temporary in the `if let`'s scrutinee."
  - "In 2021 it lives to the end of the whole `if let`, `else` included, so `write()` in the `else` waits for a lock this thread holds. The 2024 edition drops it before the `else`, and `Cargo.toml` says which edition the package is."
  - "Or, in either edition, copy the length out in a `let` of its own, `.copied()`, so the guard is dropped at the end of that statement."
folder: /home/learner/lab/lengths
setup: |
  @include shared/lib.sh
  if [ ! -e /home/learner/lab/lengths/Cargo.toml ]; then
    pkg /home/learner/lab/lengths
    sed -i 's/^edition = .*/edition = "2021"/' /home/learner/lab/lengths/Cargo.toml
    cat > /home/learner/lab/lengths/src/lib.rs <<'RS'
  use std::collections::HashMap;
  use std::sync::RwLock;

  /// The lengths of words in characters, each worked out once and kept, for many threads to share.
  #[derive(Default)]
  pub struct Lengths {
      known: RwLock<HashMap<String, usize>>,
  }

  impl Lengths {
      /// The length of `word`, from the cache, or worked out and stored there.
      pub fn get(&self, word: &str) -> usize {
          if let Some(&n) = self.known.read().unwrap().get(word) {
              n
          } else {
              let n = word.chars().count();
              self.known.write().unwrap().insert(word.to_string(), n);
              n
          }
      }

      /// How many words are in the cache.
      pub fn cached(&self) -> usize {
          self.known.read().unwrap().len()
      }
  }
  RS
  fi
checks:
  - name: get works words out once, and finds them after
    run: |
      sy-test /home/learner/lab/lengths <<'RS'
      use lengths::Lengths;
      use std::sync::mpsc;
      use std::thread;
      use std::time::Duration;

      /// runs `f` on a thread of its own, and fails if it hasn't returned in ten seconds
      fn within<T: Send + 'static>(f: impl FnOnce() -> T + Send + 'static) -> T {
          let (tx, rx) = mpsc::channel();
          thread::spawn(move || {
              let _ = tx.send(f());
          });
          rx.recv_timeout(Duration::from_secs(10))
              .expect("it never returned: is a lock still held?")
      }

      #[test]
      fn lengths() {
          let cached = within(|| {
              let lengths = Lengths::default();
              assert_eq!(lengths.get("hello"), 5);
              assert_eq!(lengths.get("héllo"), 5);
              assert_eq!(lengths.get("hello"), 5);
              assert_eq!(lengths.get(""), 0);
              lengths.cached()
          });
          assert_eq!(cached, 3);
      }

      #[test]
      fn shared() {
          let (total, cached) = within(|| {
              let lengths = Lengths::default();
              let total: usize = thread::scope(|s| {
                  let handles: Vec<_> = (0..4)
                      .map(|_| s.spawn(|| ["a", "bb", "ccc", "bb"].map(|w| lengths.get(w)).iter().sum::<usize>()))
                      .collect();
                  handles.into_iter().map(|h| h.join().unwrap()).sum()
              });
              (total, lengths.cached())
          });
          assert_eq!((total, cached), (32, 3));
      }
      RS
    expect: ok
    timeout: 120
  - name: Cached words are still read under a read lock
    run: grep -c -E '\.(try_)?read\(\)' /home/learner/lab/lengths/src/lib.rs
    expect: "2"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/lengths
    expect: ok
    timeout: 120
solution: |
  cd /home/learner/lab/lengths
  sed -i 's/^edition = .*/edition = "2024"/' Cargo.toml
  cargo build
```
