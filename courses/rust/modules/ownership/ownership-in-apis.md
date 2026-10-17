---
id: ownership-in-apis
title: Ownership in APIs
summary: "A signature says what a call does to your value: `&T` reads it, `&mut T` changes it, `T` takes it. Methods say the same with `&self`, `&mut self` and `self`, and their names follow `as_`, `to_` and `into_`. Choose parameter types so callers never pay for a copy they did not need, and read the Clippy lints that catch the wrong choice."
minutes: 35
objectives:
  - Pass a value as `T`, `&T` or `&mut T`, and say what each leaves the caller
  - Read a method's receiver, `self`, `&self` or `&mut self`, from its signature, and call it in both forms
  - Tell `as_`, `to_` and `into_` methods apart by what they cost and what they consume
  - Choose between borrowing, moving and cloning in a signature, and let the caller decide where to clone
sources:
  - title: The Rust Programming Language, Method Syntax
    url: https://doc.rust-lang.org/book/ch05-03-method-syntax.html
  - title: Rust API Guidelines, Naming (C-CONV)
    url: https://rust-lang.github.io/api-guidelines/naming.html#ad-hoc-conversions-follow-as_-to_-into_-conventions-c-conv
  - title: Rust API Guidelines, Flexibility (C-CALLER-CONTROL)
    url: https://rust-lang.github.io/api-guidelines/flexibility.html#caller-decides-where-to-copy-and-place-data-c-caller-control
  - title: Struct std::string::String
    url: https://doc.rust-lang.org/std/string/struct.String.html
resources:
  - title: Clippy lints
    url: https://rust-lang.github.io/rust-clippy/master/index.html
    kind: reference
    note: "Search for needless_pass_by_value, trivially_copy_pass_by_ref and redundant_clone: the three lints in this lesson that are off by default."
---

## What a signature promises

Every parameter's type says what the call may do to the caller's value. The last four lessons gave the three choices; this one is about choosing among them, for functions and for methods.

| Parameter | The caller writes | The function may | After the call, the caller |
| --- | --- | --- | --- |
| `s: &String`, better `&str` | `f(&s)` | read it | still has it, unchanged |
| `s: &mut String` | `f(&mut s)` | read and change it | still has it, maybe changed |
| `s: String` | `f(s)` | do anything, keep it, drop it | no longer has it |

All three in one program:

```console runnable
$ cat src/main.rs
fn show(s: &str) {
    println!("show:  {s}");
}

fn excite(s: &mut String) {
    s.push('!');
}

fn finish(s: String) -> Vec<u8> {
    s.into_bytes()
}

fn main() {
    let mut s = String::from("hi");
    show(&s);
    excite(&mut s);
    show(&s);
    let bytes = finish(s);
    println!("bytes: {bytes:?}");
}
$ cargo run -q
show:  hi
show:  hi!
bytes: [104, 105, 33]
```

`show` reads, `excite` changes, and `finish` takes `s` and turns it into its bytes. After `finish(s)`, `main` has `bytes` and no `s`.

## Taking a value it only reads

A function that takes `String` when it only reads it costs its callers their value:

```console runnable
$ cat src/main.rs
fn shout(s: String) -> String {
    s.to_uppercase()
}

fn main() {
    let name = String::from("ada");
    println!("{}", shout(name));
    println!("{name}");
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0382]: borrow of moved value: `name`
 --> src/main.rs:8:16
  |
6 |     let name = String::from("ada");
  |         ---- move occurs because `name` has type `String`, which does not implement the `Copy` trait
7 |     println!("{}", shout(name));
  |                          ---- value moved here
8 |     println!("{name}");
  |                ^^^^ value borrowed here after move
  |
note: consider changing this parameter type in function `shout` to borrow instead if owning the value isn't necessary
 --> src/main.rs:1:13
  |
1 | fn shout(s: String) -> String {
  |    -----    ^^^^^^ this parameter takes ownership of the value
  |    |
  |    in this function
help: consider cloning the value if the performance cost is acceptable
  |
7 |     println!("{}", shout(name.clone()));
  |                              ++++++++

For more information about this error, try `rustc --explain E0382`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

rustc offers two fixes, and the order matters. The note fixes the signature: `shout` only reads `s`, so it should borrow. The help fixes the call with a `clone`, which works, and makes every caller copy the string forever. The API Guidelines: "If a function does not require ownership of an argument, it should take a shared or exclusive borrow of the argument rather than taking ownership and dropping the argument."

Clippy has a lint for this, `needless_pass_by_value`. It is in the `pedantic` group, which is off by default; `-W` after `--` turns one lint on as a warning:

```console runnable
$ cat src/main.rs
fn shout(s: String) -> String {
    s.to_uppercase()
}

fn main() {
    let name = String::from("ada");
    println!("{}", shout(name.clone()));
    println!("{name}");
}
$ cargo clippy -q -- -W clippy::needless_pass_by_value
warning: this argument is passed by value, but not consumed in the function body
 --> src/main.rs:1:13
  |
1 | fn shout(s: String) -> String {
  |             ^^^^^^ help: consider changing the type to: `&str`
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#needless_pass_by_value
  = note: requested on the command line with `-W clippy::needless-pass-by-value`

```

"Not consumed": nothing in `shout` needs to own `s`. `to_uppercase` reads it and builds a new `String`.

## Give it back, or lend it

A function that changes a value can take it and return it, or borrow it mutably:

```console runnable
$ cat src/main.rs
fn with_bang(mut s: String) -> String {
    s.push('!');
    s
}

fn add_bang(s: &mut String) {
    s.push('!');
}

fn main() {
    let s = String::from("hi");
    let s = with_bang(s);
    println!("{s}");

    let mut t = String::from("yo");
    add_bang(&mut t);
    println!("{t}");
}
$ cargo run -q
hi!
yo!
```

`mut s: String` makes the parameter a mutable variable inside `with_bang`. The `mut` belongs to the function's own binding, like `let mut`; the caller passes a `String` either way. `with_bang` moves the `String` in and back out, which costs a copy of its 24 bytes each way and no copy of the text, and the caller has to catch the result: `let s = with_bang(s);`. `add_bang` borrows, and the caller keeps `t` all along. When the caller keeps the value, `&mut` is the usual choice. Taking and returning suits code that builds a value in steps, `with_bang(with_bang(s))`.

## Methods take `self`

A method is a function whose first parameter is `self`, the value before the dot. The standard library's `String` methods are declared like this:

```rust
pub const fn len(&self) -> usize
pub fn push_str(&mut self, string: &str)
pub const fn into_bytes(self) -> Vec<u8>
```

`&self` borrows the `String`, `&mut self` borrows it mutably, and `self` takes it. (`const` means the function may also run at compile time; it does not change the receiver.) A method can also be called as a plain function, with the receiver as its first argument:

```console runnable
$ cat src/main.rs
fn main() {
    let mut s = String::from("hello");

    let n = String::len(&s);
    String::push_str(&mut s, ", world");
    println!("{s} ({n} bytes before)");

    s.push_str("!");
    println!("{s} ({} bytes now)", s.len());
}
$ cargo run -q
hello, world (5 bytes before)
hello, world! (13 bytes now)
```

`String::len(&s)` and `s.len()` are the same call. With the dot, Rust adds the `&` or `&mut` itself, from the method's signature. The Book: "Given the receiver and name of a method, Rust can figure out definitively whether the method is reading (`&self`), mutating (`&mut self`), or consuming (`self`)." The rules still apply to the hidden borrow. `push` takes `&mut self`, so it needs a `mut` variable:

```console runnable
$ cat src/main.rs
fn main() {
    let s = String::from("hi");
    s.push('!');
    println!("{s}");
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0596]: cannot borrow `s` as mutable, as it is not declared as mutable
 --> src/main.rs:3:5
  |
3 |     s.push('!');
  |     ^ cannot borrow as mutable
  |
help: consider changing this to be mutable
  |
2 |     let mut s = String::from("hi");
  |         +++

For more information about this error, try `rustc --explain E0596`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

And a `self` method moves the value, with a note that names the method and shows its signature:

```console runnable
$ cat src/main.rs
fn main() {
    let s = String::from("hey");
    let bytes = s.into_bytes();
    println!("{s} is {bytes:?}");
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0382]: borrow of moved value: `s`
    --> src/main.rs:4:16
     |
   2 |     let s = String::from("hey");
     |         - move occurs because `s` has type `String`, which does not implement the `Copy` trait
   3 |     let bytes = s.into_bytes();
     |                   ------------ `s` moved due to this method call
   4 |     println!("{s} is {bytes:?}");
     |                ^ value borrowed here after move
     |
note: `std::string::String::into_bytes` takes ownership of the receiver `self`, which moves `s`
    --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/string.rs:1037:29
     |
1037 |     pub const fn into_bytes(self) -> Vec<u8> {
     |                             ^^^^
help: you can `clone` the value and consume it, but this might not be your desired behavior
     |
   3 |     let bytes = s.clone().into_bytes();
     |                  ++++++++

For more information about this error, try `rustc --explain E0382`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

The note points into the standard library's own source, which rustup installed with the toolchain. Here the help's `clone` is the wrong fix again: `as_bytes`, which takes `&self`, gives the same bytes without taking `s`. Writing methods for your own types is in [[structs-and-methods]].

## `as_`, `to_` and `into_`

Method names follow a convention that tells you the receiver before you look it up. The API Guidelines' table (C-CONV):

| Prefix | Cost | Ownership |
| --- | --- | --- |
| `as_` | Free | borrowed → borrowed |
| `to_` | Expensive | borrowed → borrowed, borrowed → owned (non-`Copy` types), owned → owned (`Copy` types) |
| `into_` | Variable | owned → owned (non-`Copy` types) |

The addresses show the costs:

```console runnable
$ cat src/main.rs
fn main() {
    let s = String::from("hey");
    println!("s:            {:p} {s}", s.as_ptr());

    let view = s.as_bytes();
    println!("as_bytes:     {:p} {view:?}", view.as_ptr());

    let upper = s.to_uppercase();
    println!("to_uppercase: {:p} {upper}", upper.as_ptr());

    let bytes = s.into_bytes();
    println!("into_bytes:   {:p} {bytes:?}", bytes.as_ptr());
}
$ cargo run -q
s:            0xaaaac891ed50 hey
as_bytes:     0xaaaac891ed50 [104, 101, 121]
to_uppercase: 0xaaaac891ed70 HEY
into_bytes:   0xaaaac891ed50 [104, 101, 121]
```

- `as_bytes(&self) -> &[u8]` is a view of the same bytes, at `s`'s own address. Free, and `s` stays.
- `to_uppercase(&self) -> String` builds a new string in a new buffer (`…d70`). `s` stays, and the copy is paid for.
- `into_bytes(self) -> Vec<u8>` hands the `String`'s own buffer to a `Vec<u8>`: the same address, no copy, and `s` is gone. The Guidelines: "`String::into_bytes()` extracts the underlying `Vec<u8>` of a `String`, which is free. It takes ownership of a `String` and returns an owned `Vec<u8>`."

`to_string`, `to_owned` and `to_vec` follow the rule too: each makes an owned copy from a borrow.

## Who pays for the copy

A function that must keep a value, to store it or return it, needs to own it. It can take ownership, or borrow and copy:

```console runnable
$ cat src/main.rs
fn enroll_copy(roster: &mut Vec<String>, name: &str) {
    roster.push(name.to_string());
}

fn enroll(roster: &mut Vec<String>, name: String) {
    roster.push(name);
}

fn main() {
    let mut roster = Vec::new();

    let ada = String::from("Ada");
    let before = ada.as_ptr();
    enroll_copy(&mut roster, &ada);
    println!("enroll_copy: same buffer {}", roster[0].as_ptr() == before);

    let grace = String::from("Grace");
    let before = grace.as_ptr();
    enroll(&mut roster, grace);
    println!("enroll:      same buffer {}", roster[1].as_ptr() == before);

    let barbara = String::from("Barbara");
    enroll(&mut roster, barbara.clone());
    println!("{roster:?}, still here: {ada}, {barbara}");
}
$ cargo run -q
enroll_copy: same buffer false
enroll:      same buffer true
["Ada", "Grace", "Barbara"], still here: Ada, Barbara
```

`enroll_copy` always copies, even for a caller who was finished with the string: `Ada` is in the roster twice over, once as `ada` and once as the copy. `enroll` stores the caller's own buffer, and a caller who still needs the name, like `barbara`, clones it at the call. The API Guidelines call this C-CALLER-CONTROL: "If a function requires ownership of an argument, it should take ownership of the argument rather than borrowing and cloning the argument." The caller knows whether it needs the value afterwards; the function does not.

A clone at the call is wasted when the caller drops the original right after. Clippy's `redundant_clone` lint finds that case. It is in the `nursery` group, lints still being worked on, so it too is off until asked for:

```console runnable
$ cat src/main.rs
fn keep(list: &mut Vec<String>, item: String) {
    list.push(item);
}

fn main() {
    let mut list = Vec::new();
    let item = String::from("pen");
    keep(&mut list, item.clone());
    println!("{list:?}");
}
$ cargo clippy -q -- -W clippy::redundant_clone
warning: redundant clone
 --> src/main.rs:8:25
  |
8 |     keep(&mut list, item.clone());
  |                         ^^^^^^^^ help: remove this
  |
note: this value is dropped without further use
 --> src/main.rs:8:21
  |
8 |     keep(&mut list, item.clone());
  |                     ^^^^
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#redundant_clone
  = note: requested on the command line with `-W clippy::redundant-clone`

```

Plain `cargo clippy` prints nothing for this program.

## Small `Copy` values go by value

For `Copy` types such as `i32`, `f64`, `bool` and `char`, a copy is as cheap as a reference, or cheaper, and the caller keeps its value anyway. The Guidelines, on `f64::to_radians`: "Passing a reference `&f64` is not warranted because `f64` is cheap to copy." Another pedantic lint:

```console runnable
$ cat src/main.rs
fn double(x: &i32) -> i32 {
    x * 2
}

fn main() {
    let n = 21;
    println!("{}", double(&n));
}
$ cargo clippy -q -- -W clippy::trivially_copy_pass_by_ref
warning: this argument (4 byte) is passed by reference, but would be more efficient if passed by value (limit: 8 byte)
 --> src/main.rs:1:14
  |
1 | fn double(x: &i32) -> i32 {
  |              ^^^^ help: consider passing by value instead: `i32`
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#trivially_copy_pass_by_ref
  = note: requested on the command line with `-W clippy::trivially-copy-pass-by-ref`

```

The reference is 8 bytes on this machine and the `i32` is 4, and reading through a reference is one more step.

## Choosing a signature

| The function | Takes |
| --- | --- |
| only reads a string or a list | `&str`, `&[T]` |
| only reads some other value | `&T` |
| changes the caller's value in place | `&mut T` |
| keeps the value: stores it, returns it, or turns it into something else | `T`, and the caller clones if it must |
| works on a small `Copy` value | `T` |

And for what it returns: a value it makes, owned (`String`, `Vec<T>`); a part of one of its arguments, a reference into that argument, as `first_word` does. A clone in a function body is a sign to look at the signature first.

## Check yourself

```quiz
id: receiver
question: "`String::truncate` is declared `pub fn truncate(&mut self, new_len: usize)`. What does `s.truncate(2)` need, and what does the caller have afterwards?"
options:
  - text: "`s` must be a `mut` variable, and the caller still has `s`, shortened"
    correct: true
  - text: "`s` is moved into `truncate`, and the shortened string is returned"
    why: "The receiver is `&mut self`, a borrow, and the method returns nothing. Only a `self` receiver moves the value."
  - text: "Nothing: the dot makes a copy for the method to change"
    why: "The dot adds `&mut` and borrows `s` itself. Without `let mut s`, that is E0596."
explain: "`s.truncate(2)` is `String::truncate(&mut s, 2)`."
```

```quiz
id: conv-prefix
question: "Without reading its docs, what do you expect from a method named `into_boxed_str` on `String`?"
options:
  - text: "It takes the `String` by value, and `s` cannot be used afterwards"
    correct: true
  - text: "It borrows the `String` and returns a view, free"
    why: "That is what an `as_` name promises."
  - text: "It copies the text into a new value and leaves `s` as it was"
    why: "That is what a `to_` name promises."
explain: "Its signature is `pub fn into_boxed_str(self) -> Box<str>`. `into_` means owned to owned: the value is consumed."
```

```quiz
id: store-param
question: "`fn add_tag(tags: &mut Vec<String>, tag: ___)` stores `tag` in `tags`. Following C-CALLER-CONTROL, what goes in the blank?"
options:
  - text: "`String`, so a caller that is done with its string moves it in without a copy"
    correct: true
  - text: "`&str`, with `tag.to_string()` inside"
    why: "That copies every time, even when the caller had a `String` it no longer needed."
  - text: "`&String`, with `tag.clone()` inside"
    why: "The same copy, and it also shuts out callers with a `&str` (and Clippy's `ptr_arg` flags it)."
explain: "A caller that still needs its string writes `add_tag(&mut tags, tag.clone())`: the copy happens only where it is needed."
```

```quiz
id: read-only-param
question: "`fn word_count(text: String) -> usize` only counts the words in `text`. What is wrong with it?"
options:
  - text: "It takes ownership it does not need, so callers lose their string or must clone it; it should take `&str`"
    correct: true
  - text: "Nothing: taking ownership is always faster than borrowing"
    why: "Passing a `String` moves 24 bytes; passing a `&str` passes 16. Neither copies the text, and the borrow leaves the caller its string."
  - text: "It does not compile, because a `String` parameter cannot be read"
    why: "It compiles. The cost lands on the callers, which is why rustc's E0382 note and Clippy's `needless_pass_by_value` point at the parameter."
explain: "Borrow what you read, take what you keep."
```

```quiz
id: copy-by-value
question: "Why is `fn square(x: f64) -> f64` better than `fn square(x: &f64) -> f64`?"
options:
  - text: "`f64` is `Copy` and 8 bytes: copying it costs no more than passing a reference, and the caller keeps its value either way"
    correct: true
  - text: "References to floats are not allowed"
    why: "They are allowed, just not worth it. Clippy's `trivially_copy_pass_by_ref` flags them."
  - text: "`&f64` would move the caller's value"
    why: "A reference never moves the value it points to."
explain: "Small `Copy` types go by value. The API Guidelines use `f64::to_radians` as the example."
```

```quiz
id: take-and-return-or-lend
question: "A function changes a `String`. It can take it and return it, or take `&mut String`. When is each right?"
options:
  - text: "`&mut` when the caller keeps the value and goes on using it; taking and returning when values are built in steps, so the calls can be chained"
    correct: true
  - text: "Taking and returning always, because it avoids a borrow"
    correct: false
  - text: "`&mut` always: moving a `String` in and out copies its text twice"
    correct: false
  - text: "Whichever is shorter to write, since they compile to the same thing"
    correct: false
explain: "Moving a `String` in and back out copies its three words each way and none of its text. The real difference is what the caller has to write: catching a result, or nothing at all."
```

```command
id: clippy-pass-by-value
question: Run Clippy on the current package with the pedantic lint `needless_pass_by_value` turned on as a warning.
accept: [cargo clippy -- -W clippy::needless_pass_by_value]
pattern: '^cargo clippy -- (-W|--warn) clippy::needless[_-]pass[_-]by[_-]value$'
placeholder: cargo clippy -- …
```

## Practice

```task
id: keep-the-buffer
title: Keep the buffer
goal: |
  `~/lab/own/enroll` stores names with `enroll`, which borrows each name and copies it, so each line ends in `false`. Change `enroll` and its call so the roster stores the caller's own `String`, and both lines end in `kept its buffer: true`.
hints:
  - "`enroll` keeps the name, so by C-CALLER-CONTROL it should take a `String`, not a `&str`."
  - "Then push `name` itself, and pass `name`, not `&name`. `before` is a copy of the address, so it can still be compared after the move."
folder: /home/learner/lab/own/enroll
setup: |
  @include shared/apis.sh
checks:
  - name: Both names keep their buffers
    run: sy-run /home/learner/lab/own/enroll
    expect: |
      Ada kept its buffer: true
      Grace kept its buffer: true
  - name: enroll takes a String
    run: "grep -c -F 'name: String)' /home/learner/lab/own/enroll/src/main.rs"
    match: '^[1-9]'
solution: |
  cd /home/learner/lab/own/enroll
  sed -i 's/name: &str) {/name: String) {/; s/roster.push(name.to_string());/roster.push(name);/; s/enroll(&mut roster, &name);/enroll(\&mut roster, name);/' src/main.rs
  cargo run
```

```task
id: borrow-the-bytes
title: Borrow the bytes
goal: |
  `~/lab/own/checksum` sums a word's bytes, and fails with E0382: `into_bytes` takes `word`, and `main` prints it afterwards. Make `checksum` borrow its bytes instead, so it prints `hey: 326`, with no clone or copy of the data.
hints:
  - "`checksum` only reads the bytes, so its parameter should be a slice, `&[u8]`. Which `String` method gives a `&[u8]` view without taking the string?"
  - "Looping over a `&[u8]` gives `&u8`s. rustc's E0606 help says how to cast one: dereference it first."
folder: /home/learner/lab/own/checksum
setup: |
  @include shared/apis.sh
checks:
  - name: cargo run prints hey 326
    run: sy-run /home/learner/lab/own/checksum
    expect: "hey: 326"
  - name: checksum takes a &[u8]
    run: "grep -c -F 'fn checksum(data: &[u8]) -> u32' /home/learner/lab/own/checksum/src/main.rs"
    match: '^[1-9]'
  - name: Nothing is consumed or copied
    run: grep -c -E 'into_bytes|clone|to_vec|to_owned' /home/learner/lab/own/checksum/src/main.rs
    expect: "0"
solution: |
  cd /home/learner/lab/own/checksum
  sed -i 's/fn checksum(data: Vec<u8>)/fn checksum(data: \&[u8])/; s/checksum(word.into_bytes())/checksum(word.as_bytes())/; s/sum += b as u32;/sum += *b as u32;/' src/main.rs
  cargo run
```

```task
id: lend-the-log
title: Lend the log
goal: |
  `~/lab/own/logbook` appends lines to a log with `append`, which takes the `String` by value, so the second call fails with E0382. Change `append` to borrow the log mutably, so the program prints `start` and `stop` on two lines, without a clone.
hints:
  - "`append` changes the caller's log, and the caller keeps it. That is a `&mut String` parameter."
  - "The caller then needs `let mut log` and passes `&mut log` each time."
folder: /home/learner/lab/own/logbook
setup: |
  @include shared/apis.sh
checks:
  - name: cargo run prints start and stop
    run: sy-run /home/learner/lab/own/logbook
    expect: |
      start
      stop
  - name: append borrows the log mutably
    run: "grep -c -F 'fn append(log: &mut String, line: &str)' /home/learner/lab/own/logbook/src/main.rs"
    match: '^[1-9]'
  - name: Nothing is cloned
    run: grep -c clone /home/learner/lab/own/logbook/src/main.rs
    expect: "0"
solution: |
  cd /home/learner/lab/own/logbook
  sed -i 's/fn append(mut log: String, line: &str)/fn append(log: \&mut String, line: \&str)/; s/let log = String::new();/let mut log = String::new();/; s/append(log, /append(\&mut log, /' src/main.rs
  cargo run
```
