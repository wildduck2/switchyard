---
id: reading-compiler-errors
title: Reading compiler errors
summary: "rustc stops many mistakes before a program ever runs, and it reports each one in the same layout. Read an error part by part, from its level, code and message to the code it points at, its labels, and the notes and help after it. Then read five common errors, a build with warnings and errors that come in stages, look a code up with `rustc --explain`, and fix five small programs from their messages alone."
minutes: 35
objectives:
  - Name the parts of a diagnostic, from its level, code and message to its spans, labels, notes and help
  - Tell an error from a warning, and say which one stops the build
  - Look an error code up with `rustc --explain`
  - Fix mismatched types, an immutable variable, a moved value, a missing `Display` and a misspelled name from the message alone
sources:
  - title: rustc dev guide, Errors and lints
    url: https://rustc-dev-guide.rust-lang.org/diagnostics.html
  - title: The rustc book, Lint Levels
    url: https://doc.rust-lang.org/rustc/lints/levels.html
  - title: The Rust Programming Language, Variables and Mutability
    url: https://doc.rust-lang.org/book/ch03-01-variables-and-mutability.html
  - title: Rust error codes index
    url: https://doc.rust-lang.org/error_codes/error-index.html
resources:
  - title: E0382
    url: https://doc.rust-lang.org/error_codes/E0382.html
    kind: reference
    note: One code's page in the index, with the same explanation `rustc --explain E0382` prints.
  - title: Lint listing
    url: https://doc.rust-lang.org/rustc/lints/listing/index.html
    kind: reference
    note: Every lint rustc has, grouped by its default level.
  - title: cargo build
    url: https://doc.rust-lang.org/cargo/commands/cargo-build.html
    kind: reference
    note: All of its options, `--message-format` among them.
---

## Errors are the compiler helping

Rust checks more of a program before it runs than most languages do, so you meet its errors often. The Book is clear about what they mean: "Compiler errors can be frustrating, but really they only mean your program isn’t safely doing what you want it to do yet; they do not mean that you’re not a good programmer! Experienced Rustaceans still get compiler errors." The errors are made to be read, too: "A lot of effort has been put into making `rustc` have great error messages", says the guide for the compiler's own developers. This lesson reads them part by part.

The programs below are in `~/lab/errs`, one package each. Every practice task at the end of the lesson has a **Prepare the sandbox for this task** button, which makes all of them, so press one before you read on and build each program as you read about it.

## The parts of an error

```console runnable
$ cd /home/learner/lab/errs/mismatch
$ cat src/main.rs
fn main() {
    let count: i32 = "3";
    println!("{}", count * 2);
}
$ cargo build
   Compiling mismatch v0.1.0 (/home/learner/lab/errs/mismatch)
error[E0308]: mismatched types
 --> src/main.rs:2:22
  |
2 |     let count: i32 = "3";
  |                ---   ^^^ expected `i32`, found `&str`
  |                |
  |                expected due to this

For more information about this error, try `rustc --explain E0308`.
error: could not compile `mismatch` (bin "mismatch") due to 1 previous error
```

Cargo's `Compiling` line comes first, then rustc's error. Top to bottom:

- `error` is the **level**. An error stops the build; a `warning`, further down, does not.
- `[E0308]` is the **code**. The guide says it "helps users get more information about the current error through an extended description of the problem in the error code index", which `rustc --explain` prints, below. Not every diagnostic has one.
- `mismatched types` is the **message**, what is wrong, in general terms.
- `--> src/main.rs:2:22` is where: the file, line 2, column 22.
- The code follows, with its line numbers left of the `|`. `^^^` marks the **primary span**, the code the error is about: `"3"`. `---` marks a **secondary span**, code that explains the error: `i32`.
- Each span has a **label**. The primary span's says what is wrong there: expected `i32`, found `&str`. A label that does not fit beside its span hangs below it on a `|`: the secondary span's says the `i32` is why an `i32` was expected.
- The last two lines say where to read more, and that Cargo could not compile the package's program, `(bin "mismatch")`, because of one error. Cargo then exits with status 101.

`i32` is a 32-bit integer and `&str` a string slice, the type of text in double quotes; [[common-concepts]] and [[ownership]] cover both. The labels give the fix: an `i32` was expected, so write the number, `3`, not the text `"3"`.

## Help: a fix, shown

```console runnable
$ cd /home/learner/lab/errs/immutable
$ cat src/main.rs
fn main() {
    let total = 0;
    for n in 1..=4 {
        total += n;
    }
    println!("{total}");
}
$ cargo build
   Compiling immutable v0.1.0 (/home/learner/lab/errs/immutable)
error[E0384]: cannot assign twice to immutable variable `total`
 --> src/main.rs:4:9
  |
2 |     let total = 0;
  |         ----- first assignment to `total`
3 |     for n in 1..=4 {
4 |         total += n;
  |         ^^^^^^^^^^ cannot assign twice to immutable variable
  |
help: consider making this binding mutable
  |
2 |     let mut total = 0;
  |         +++

For more information about this error, try `rustc --explain E0384`.
error: could not compile `immutable` (bin "immutable") due to 1 previous error
```

The error is about line 4, the primary span, but the code shown starts at line 2: a secondary span there marks where `total` got its first value, and line 3 is shown because it is between the two. Variables in Rust cannot change unless they are declared `mut` ([[common-concepts]] has the details), and `total += n` changes it.

The `help:` part after it is a **sub-diagnostic**, a smaller message that belongs to the error. The guide gives the rule rustc follows: "`help` should be used to show changes the user can possibly make to fix the problem. `note` should be used for everything else". This help shows line 2 as it would be after the fix, with `+++` under the text to add: `mut `.

## Labels that tell a story

```console runnable
$ cd /home/learner/lab/errs/moved
$ cat src/main.rs
fn main() {
    let greeting = String::from("hello");
    let shout = greeting;
    println!("{greeting}, {shout}");
}
$ cargo build
   Compiling moved v0.1.0 (/home/learner/lab/errs/moved)
error[E0382]: borrow of moved value: `greeting`
 --> src/main.rs:4:16
  |
2 |     let greeting = String::from("hello");
  |         -------- move occurs because `greeting` has type `String`, which does not implement the `Copy` trait
3 |     let shout = greeting;
  |                 -------- value moved here
4 |     println!("{greeting}, {shout}");
  |                ^^^^^^^^ value borrowed here after move
  |
help: consider cloning the value if the performance cost is acceptable
  |
3 |     let shout = greeting.clone();
  |                         ++++++++

For more information about this error, try `rustc --explain E0382`.
error: could not compile `moved` (bin "moved") due to 1 previous error
```

The three labels, read in the order of the lines, say what happened. Line 2: `greeting` is a `String`, which is not `Copy`, so assigning it moves it instead of copying it. Line 3: `let shout = greeting;` moved it into `shout`. Line 4: `println!` uses `greeting` after it moved. The primary span is the last step, where the rule broke, and the secondary spans are the steps before. The help adds `.clone()`, `++++++++` long: `shout` gets a copy of the text and `greeting` keeps its own. "If the performance cost is acceptable" is because a clone copies the whole string. [[ownership]] is about exactly this.

## Notes and help without code

```console runnable
$ cd /home/learner/lab/errs/display
$ cat src/main.rs
fn main() {
    let scores = vec![3, 1, 2];
    println!("{}", scores);
}
$ cargo build
   Compiling display v0.1.0 (/home/learner/lab/errs/display)
error[E0277]: `Vec<{integer}>` doesn't implement `std::fmt::Display`
 --> src/main.rs:3:20
  |
3 |     println!("{}", scores);
  |               --   ^^^^^^ `Vec<{integer}>` cannot be formatted with the default formatter
  |               |
  |               required by this formatting parameter
  |
  = help: the trait `std::fmt::Display` is not implemented for `Vec<{integer}>`
  = note: in format strings you may be able to use `{:?}` (or `{:#?}` for pretty-print) instead

For more information about this error, try `rustc --explain E0277`.
error: could not compile `display` (bin "display") due to 1 previous error
```

`Vec<{integer}>` is a vector, a growable list, of an integer type rustc has not settled yet, which it writes `{integer}`. `{}` in `println!` prints a value with its `Display` trait, the way meant for people to read, and a vector has none: hence the secondary span on `{}`. Lines that start with `=` are a help and a note with no code of their own. The note has the fix: `{:?}` prints with the `Debug` trait instead, which every vector of numbers has. [[collections]] covers vectors and [[generics-and-traits]] traits.

## A name rustc almost knows

```console runnable
$ cd /home/learner/lab/errs/typo
$ cat src/main.rs
fn main() {
    let message = "ready";
    println!("{}", mesage);
}
$ cargo build
   Compiling typo v0.1.0 (/home/learner/lab/errs/typo)
error[E0425]: cannot find value `mesage` in this scope
 --> src/main.rs:3:20
  |
3 |     println!("{}", mesage);
  |                    ^^^^^^
  |
help: a local variable with a similar name exists
  |
3 |     println!("{}", message);
  |                       +

For more information about this error, try `rustc --explain E0425`.
error: could not compile `typo` (bin "typo") due to 1 previous error
```

The primary span has no label: the message says it all. The help knows a name in scope that is almost the same, and shows the line with a `+` under the letter to add.

## Warnings

A **warning** is about something that compiles but looks wrong. This program has two:

```console runnable
$ cd /home/learner/lab/errs/warn
$ cat src/main.rs
fn main() {
    let width = 30;
    let mut height = 50;
    println!("area: {}", 30 * height);
}
$ cargo build
   Compiling warn v0.1.0 (/home/learner/lab/errs/warn)
warning: variable does not need to be mutable
 --> src/main.rs:3:9
  |
3 |     let mut height = 50;
  |         ----^^^^^^
  |         |
  |         help: remove this `mut`
  |
  = note: `#[warn(unused_mut)]` (part of `#[warn(unused)]`) on by default

warning: unused variable: `width`
 --> src/main.rs:2:9
  |
2 |     let width = 30;
  |         ^^^^^ help: if this is intentional, prefix it with an underscore: `_width`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: `warn` (bin "warn") generated 2 warnings (run `cargo fix --bin "warn" -p warn` to apply 2 suggestions)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.21s
```

`Finished`: the program was built, warnings and all. Each warning comes from a **lint**, a check with a name and a level, and its note names both: `#[warn(unused_mut)]` (part of `#[warn(unused)]`) on by default means the lint `unused_mut`, one of the group `unused`, is at level `warn` unless you change it. In the first warning, `----` under `mut ` marks what the help is about, and the help hangs off it; `^^^^^^` is the primary span, on `height`.

Warnings are worth reading. Here the second one found a bug: `width` is unused because the area is computed from `30` instead of `width`. Its help, prefixing the name with an underscore to say the variable is unused on purpose, would silence the warning and keep the bug. The last line offers `cargo fix`, which applies such suggestions to the files for you, both of them, `_width` included. Read the warnings first.

Cargo keeps a package's warnings and shows them every time, even when it does not compile it again, until they are fixed:

```console runnable
$ cargo run -q
warning: variable does not need to be mutable
 --> src/main.rs:3:9
  |
3 |     let mut height = 50;
  |         ----^^^^^^
  |         |
  |         help: remove this `mut`
  |
  = note: `#[warn(unused_mut)]` (part of `#[warn(unused)]`) on by default

warning: unused variable: `width`
 --> src/main.rs:2:9
  |
2 |     let width = 30;
  |         ^^^^^ help: if this is intentional, prefix it with an underscore: `_width`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

area: 1500
```

## Errors in stages

rustc reports every error it finds at once, in the order of the file:

```console runnable
$ cd /home/learner/lab/errs/two
$ cat src/main.rs
fn main() {
    let count: i32 = "3";
    let ready: bool = 1;
    println!("{count} {ready}");
}
$ cargo build
   Compiling two v0.1.0 (/home/learner/lab/errs/two)
error[E0308]: mismatched types
 --> src/main.rs:2:22
  |
2 |     let count: i32 = "3";
  |                ---   ^^^ expected `i32`, found `&str`
  |                |
  |                expected due to this

error[E0308]: mismatched types
 --> src/main.rs:3:23
  |
3 |     let ready: bool = 1;
  |                ----   ^ expected `bool`, found integer
  |                |
  |                expected due to this

For more information about this error, try `rustc --explain E0308`.
error: could not compile `two` (bin "two") due to 2 previous errors
```

`due to 2 previous errors` counts them, and one `rustc --explain` line covers both, as they share a code. Another program has two problems, the `256` in line 2 and the `push_str` in line 4, but the first build reports only one:

```console runnable
$ cd /home/learner/lab/errs/multi
$ cat src/main.rs
fn main() {
    let small: u8 = 256;
    let name = "ferris";
    name.push_str("!");
}
$ cargo build
   Compiling multi v0.1.0 (/home/learner/lab/errs/multi)
error[E0599]: no method named `push_str` found for reference `&str` in the current scope
 --> src/main.rs:4:10
  |
4 |     name.push_str("!");
  |          ^^^^^^^^ method not found in `&str`

For more information about this error, try `rustc --explain E0599`.
error: could not compile `multi` (bin "multi") due to 1 previous error
```

A string literal is a `&str`, which cannot grow; `push_str` is a method of `String`. Make `name` a `String` that can change, and build again:

```console runnable
$ cat src/main.rs
fn main() {
    let small: u8 = 256;
    let mut name = String::from("ferris");
    name.push_str("!");
}
$ cargo build
   Compiling multi v0.1.0 (/home/learner/lab/errs/multi)
warning: unused variable: `small`
 --> src/main.rs:2:9
  |
2 |     let small: u8 = 256;
  |         ^^^^^ help: if this is intentional, prefix it with an underscore: `_small`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

error: literal out of range for `u8`
 --> src/main.rs:2:21
  |
2 |     let small: u8 = 256;
  |                     ^^^
  |
  = note: the literal `256` does not fit into the type `u8` whose range is `0..=255`
  = note: `#[deny(overflowing_literals)]` on by default

warning: `multi` (bin "multi") generated 1 warning
error: could not compile `multi` (bin "multi") due to 1 previous error; 1 warning emitted
```

A new error, about line 2, that was there all along. rustc works in stages, and an error in one stage can stop it before the next: the check that catches `256` runs only once the types are right. This error comes from a lint too, one whose level is `deny`, and "A ‘deny’ lint produces an error if you violate it", as the rustc book puts it. It has no code: lints are known by their names, here `overflowing_literals`, not by codes. A `u8` holds 0 to 255, so the number does not fit. With `255`, and `small` and `name` printed, it builds:

```console runnable
$ cat src/main.rs
fn main() {
    let small: u8 = 255;
    let mut name = String::from("ferris");
    name.push_str("!");
    println!("{name} {small}");
}
$ cargo build
   Compiling multi v0.1.0 (/home/learner/lab/errs/multi)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.21s
```

So a fix that brings a new error is progress, not a step back. Fix the first error in the output first, build again, and repeat: a later error is sometimes caused by an earlier one, and goes away with it.

## Shorter output

With many errors, one line each is easier to scan. `--message-format short` prints the place, the level and code, the message and the primary span's label on one line:

```console runnable
$ cd /home/learner/lab/errs/two
$ cargo build --message-format short
   Compiling two v0.1.0 (/home/learner/lab/errs/two)
src/main.rs:2:22: error[E0308]: mismatched types: expected `i32`, found `&str`
src/main.rs:3:23: error[E0308]: mismatched types: expected `bool`, found integer
error: could not compile `two` (bin "two") due to 2 previous errors
$ cargo check --message-format short
    Checking two v0.1.0 (/home/learner/lab/errs/two)
src/main.rs:2:22: error[E0308]: mismatched types: expected `i32`, found `&str`
src/main.rs:3:23: error[E0308]: mismatched types: expected `bool`, found integer
error: could not compile `two` (bin "two") due to 2 previous errors
```

`cargo check` finds the same errors without building the program, and faster, as lesson 3 showed. Cargo prints diagnostics on standard error, so filtering them with a pipe needs `2>&1`:

```console runnable
$ cargo build 2>&1 | grep -E "^(error|warning)"
error[E0308]: mismatched types
error[E0308]: mismatched types
error: could not compile `two` (bin "two") due to 2 previous errors
```

## rustc --explain

Every code has a page of explanation, with code that causes the error and code that fixes it:

````console runnable
$ rustc --explain E0384
An immutable variable was reassigned.

Erroneous code example:

```
fn main() {
    let x = 3;
    x = 5; // error, reassignment of immutable variable
}
```

By default, variables in Rust are immutable. To fix this error, add the keyword
`mut` after the keyword `let` when declaring the variable. For example:

```
fn main() {
    let mut x = 3;
    x = 5;
}
```

Alternatively, you might consider initializing a new variable: either with a new
bound name or (by [shadowing]) with the bound name of your existing variable.
For example:

[shadowing]: https://doc.rust-lang.org/book/ch03-01-variables-and-mutability.html#shadowing

```
fn main() {
    let x = 3;
    let x = 5;
}
```
````

The text is Markdown: lines of three backticks fence the examples, and `[shadowing]` is a link whose address is on its own line. In a terminal, `rustc --explain` shows the text in `less`, a pager: `Space` and the arrow keys scroll, `/` searches and `q` quits. Piped into another program, it prints the text. The same pages are in the error codes index online. A code that does not exist gets an error:

```console runnable
$ rustc --explain E9999
error: E9999 is not a valid error code
```

```quiz
id: the-code
question: "In `error[E0308]: mismatched types`, what is `E0308`?"
options:
  - text: The error's code, which `rustc --explain E0308` explains at length
    correct: true
  - text: The line and column of the error
    why: "Those are on the `-->` line below it, as `src/main.rs:2:22`."
  - text: A number that counts the errors in the build
    why: Two errors with the same code in one build both say `E0308`; Cargo's last line counts them.
explain: Codes look the same in every build; lints have names instead.
```

```quiz
id: help-or-note
question: Which part of a diagnostic shows a change you could make to fix it?
options:
  - text: "`help`"
    correct: true
  - text: "`note`"
    why: A note gives context and facts, such as the lint behind a warning.
  - text: The secondary span's label
    why: It explains why the error happened, at another place in the code.
explain: "rustc's own rule: help shows changes, note is for everything else. A help often shows the fixed line, with `+` under what to add."
```

```quiz
id: new-error
question: A build printed one error. You fixed it, and the next build printed a different error, on a line you did not touch. What happened?
options:
  - text: rustc checks in stages, and the first error stopped it before the stage that finds the second
    correct: true
  - text: The fix caused the new error
    why: The new error is on a line the fix did not touch, and was there all along.
  - text: Cargo builds only one error at a time
    why: rustc reports every error it finds in a stage, two at once in the `two` package.
explain: A new error after a fix is progress. Fix from the top of the output, and build again.
```

```quiz
id: a-lint-has-a-name-and-a-level
question: "A warning ends with a note saying `#[warn(unused_mut)]` (part of `#[warn(unused)]`) on by default. What are the two names for?"
options:
  - text: "The lint and the group it belongs to, both at level `warn` unless you change it — so either name can be used to allow, warn or deny it"
    correct: true
  - text: "The attribute that caused the warning and the one that would silence it"
    why: "Neither is in your code: the note is telling you the default level of a check the compiler ran."
  - text: "An error code and its category"
    why: "Codes look like `E0308`. Lints have names instead, which is the difference worth keeping."
  - text: "The crate that defined the lint and the lint itself"
    why: "The group is a set of related lints, not a crate."
explain: "That is why a warning can be turned up or down by name — on one item, on a module, or for the whole crate — while an error code cannot."
```

```quiz
id: underscore-keeps-the-bug
question: "`width` is unused because the area was computed from a literal by mistake. The warning's help offers `_width`. Should you take it?"
options:
  - text: "No: prefixing the name says the variable is unused on purpose, which silences the warning and keeps the bug the warning just found"
    correct: true
  - text: "Yes: the compiler suggests it, so it is the intended fix"
    why: "A suggestion is a way to make the message go away; whether it is the right change is yours to decide."
  - text: "Yes, and then `cargo fix` will correct the arithmetic too"
    why: "`cargo fix` applies the suggestions as written — here it would write `_width` and leave the literal alone."
  - text: "No, because an underscore prefix is not allowed on a variable that is read later"
    why: "It is allowed; the prefix only changes what the lint says about it."
explain: "This is the case for reading warnings before fixing them. One of these two said something about the program, and the other was about a `mut` that is not needed."
```

```quiz
id: diagnostics-go-to-stderr
question: "`cargo build | grep -E \"^(error|warning)\"` prints nothing although the build failed. Why?"
options:
  - text: "Cargo prints diagnostics on standard error, so a pipe needs `2>&1` to see them"
    correct: true
  - text: "The messages are JSON until `--message-format short` is passed"
    why: "The short format changes the shape of each line, not which stream it goes to."
  - text: "`grep` cannot match the colour codes in the output"
    why: "Cargo drops the colours when its output is not a terminal."
  - text: "A failed build writes nothing to either stream"
    why: "It writes everything — to the stream meant for messages rather than for results."
explain: "The same split is why `cargo build --message-format short` is pleasant to read in a terminal and still needs the redirection to be filtered."
```

```command
id: explain-e0382
question: Print the compiler's own explanation of error E0382.
accept: [rustc --explain E0382]
pattern: '^rustc --explain E0382$'
placeholder: rustc …
```

```mistakes Common mistakes
- **Reading only the last line.** `error: could not compile` says that the build failed, not why. The error is above it.
- **Starting with the last error.** Fix the first one and build again: later errors are sometimes caused by earlier ones.
- **Silencing a warning without reading it.** An underscore or `cargo fix` would have hidden the `width` bug.
- **Taking every help as the fix.** A help is a suggestion: `.clone()` works, and "if the performance cost is acceptable" is part of it.
- **Expecting every error at once.** Errors come in stages; a new one after a fix is normal.
- **Piping Cargo's output without `2>&1`.** The diagnostics are on standard error, so `cargo build | grep error` finds nothing.
```

## Practice

Each task fixes one program in `~/lab/errs`. Read its error with `cargo build`, fix the code, and run it.

```task
id: fix-mismatch
title: Mismatched types
goal: |
  `~/lab/errs/mismatch` does not build: E0308, mismatched types. Fix it so that it prints `6`.
hints:
  - "The primary span's label says an `i32` was expected and a `&str` found."
  - "A number is written without quotes."
setup: |
  @include shared/errs.sh
checks:
  - name: The program builds and prints 6
    run: sy-run /home/learner/lab/errs/mismatch
    expect: "6"
solution: |
  cd /home/learner/lab/errs/mismatch
  sed -i 's/= "3"/= 3/' src/main.rs
  cargo run
```

```task
id: fix-immutable
title: An immutable variable
goal: |
  `~/lab/errs/immutable` adds 1 to 4 in a loop, but does not build: E0384. Fix it so that it prints `10`, still adding in the loop.
hints:
  - "The help shows the fixed line, with `+++` under what to add."
setup: |
  @include shared/errs.sh
checks:
  - name: The loop still adds to total
    run: grep -c 'total += n' /home/learner/lab/errs/immutable/src/main.rs
    expect: "1"
  - name: The program builds and prints 10
    run: sy-run /home/learner/lab/errs/immutable
    expect: "10"
solution: |
  cd /home/learner/lab/errs/immutable
  sed -i 's/let total/let mut total/' src/main.rs
  cargo run
```

```task
id: fix-moved
title: A moved value
goal: |
  `~/lab/errs/moved` does not build: E0382, borrow of moved value. Fix it so that it prints `hello, hello`.
hints:
  - "Read the labels in line order: where the value moved, and where it was used after."
  - "The help shows a way that keeps both variables."
setup: |
  @include shared/errs.sh
checks:
  - name: The program builds and prints hello, hello
    run: sy-run /home/learner/lab/errs/moved
    expect: hello, hello
solution: |
  cd /home/learner/lab/errs/moved
  sed -i 's/let shout = greeting;/let shout = greeting.clone();/' src/main.rs
  cargo run
```

```task
id: fix-display
title: A vector that cannot be displayed
goal: |
  `~/lab/errs/display` does not build: E0277, `Vec<{integer}>` doesn't implement `std::fmt::Display`. Fix it so that it prints `[3, 1, 2]`.
hints:
  - "The note at the end of the error has the fix."
setup: |
  @include shared/errs.sh
checks:
  - name: The program builds and prints [3, 1, 2]
    run: sy-run /home/learner/lab/errs/display
    expect: "[3, 1, 2]"
solution: |
  cd /home/learner/lab/errs/display
  sed -i 's/{}/{:?}/' src/main.rs
  cargo run
```

```task
id: fix-typo
title: A name not found
goal: |
  `~/lab/errs/typo` does not build: E0425, cannot find value. Fix it so that it prints `ready`.
hints:
  - "The help names a variable with a similar name."
setup: |
  @include shared/errs.sh
checks:
  - name: The program builds and prints ready
    run: sy-run /home/learner/lab/errs/typo
    expect: ready
solution: |
  cd /home/learner/lab/errs/typo
  sed -i 's/mesage/message/' src/main.rs
  cargo run
```
