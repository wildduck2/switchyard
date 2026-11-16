---
id: ownership-and-moves
title: Ownership and moves
summary: "Every value in Rust has one owner, and the value is dropped when its owner goes out of scope. Giving a `String` or a `Vec` to another variable, a function, a list or a `for` loop moves it, and the old name can no longer be used."
minutes: 30
objectives:
  - State the three ownership rules and say when a value is dropped
  - Predict when a value moves, and read E0382 to find where it moved
  - "Fix a use after a move by using the value before it moves, or through its new owner"
sources:
  - title: The Rust Programming Language, What Is Ownership?
    url: https://doc.rust-lang.org/book/ch04-01-what-is-ownership.html
  - title: E0382 in the rustc error index
    url: https://doc.rust-lang.org/error_codes/E0382.html
  - title: E0507 in the rustc error index
    url: https://doc.rust-lang.org/error_codes/E0507.html
resources:
  - title: Rust by Example, Ownership and moves
    url: https://doc.rust-lang.org/rust-by-example/scope/move.html
    kind: guide
    note: Short programs that move values between variables and into functions, with the errors left in as comments.
  - title: Rustlings, move semantics
    url: https://github.com/rust-lang/rustlings/tree/main/exercises/06_move_semantics
    kind: lab
    note: Six small programs that do not build until you fix how a value moves.
---

## One owner at a time

A library book is on one reader's card at a time. If two readers both thought they had to bring it back, it would be returned twice; if neither did, it would be lost. A heap block has the same problem: something has to free it exactly once, and only after nobody needs it. Rust solves it the way the library does, by writing down who is responsible.

The Rust Book gives the rules in three lines:

> - Each value in Rust has an owner.
> - There can only be one owner at a time.
> - When the owner goes out of scope, the value will be dropped.

- The **owner** of a value is the variable that holds it and is responsible for it.
- A name's **scope**, as in [[functions]], is the part of the program where it can be used: from its `let` to the `}` that closes the block it was made in.
- To **drop** a value is Rust's word for cleaning it up when its owner's scope ends. For a `String` or a `Vec`, dropping frees the heap block. For a number there is nothing to free.

Together these rules are called **ownership**. Here they are in a small program:

```rust
fn main() {
    let title = String::from("Dune");
    {
        let author = String::from("Frank Herbert");
        println!("{title} by {author}");
    } // author's scope ends here: its text is dropped
    println!("{title}");
} // title's scope ends here: its text is dropped
```

```console
$ cargo run
   Compiling moves v0.1.0 (/home/learner/lab/memory-and-ownership/moves)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/moves`
Dune by Frank Herbert
Dune
```

You never wrote a line that frees anything. Rust put the freeing in for you, at the two closing brackets, because it can see in the code where each owner's scope ends.

## A move

What happens when one `String` variable is given to another?

```rust
fn main() {
    let book = String::from("Dune");
    let on_loan = book;
    println!("{on_loan}");
    println!("{book}");
}
```

```console
$ cargo run
   Compiling moves v0.1.0 (/home/learner/lab/memory-and-ownership/moves)
error[E0382]: borrow of moved value: `book`
 --> src/main.rs:5:16
  |
2 |     let book = String::from("Dune");
  |         ---- move occurs because `book` has type `String`, which does not implement the `Copy` trait
3 |     let on_loan = book;
  |                   ---- value moved here
4 |     println!("{on_loan}");
5 |     println!("{book}");
  |                ^^^^ value borrowed here after move
  |
help: consider cloning the value if the performance cost is acceptable
  |
3 |     let on_loan = book.clone();
  |                       ++++++++

For more information about this error, try `rustc --explain E0382`.
error: could not compile `moves` (bin "moves") due to 1 previous error
```

Read it as in [[errors-and-debugging]], one label at a time:

- **`value moved here`**, under line 3: `let on_loan = book;` did not copy the text. It made `on_loan` the new owner, and `book` stopped being one. This is a **move**.
- **`value borrowed here after move`**, under line 5: `println!` needs to look at `book`, and there is nothing there to look at any more. Looking at a value without owning it is called borrowing, the next lesson's subject.
- **`which does not implement the Copy trait`**, under line 2: a **trait** is a promise a type makes about what it can do, and `Copy` is the promise "a value of this type can be copied just by copying its bytes". `String` does not make it. The lesson on clone and copy covers which types do.
- **`help: consider cloning`**: `clone` makes a full second copy of the text. It would build, but here the program only needs one book; the fix is to print `on_loan`, the new owner.

A picture of line 3:

```text
before  let on_loan = book;            after

 book     | pointer -----> "Dune"       book     | (moved: cannot be used)
          | length   4                  on_loan  | pointer -----> "Dune"
          | capacity 4                           | length   4
                                                 | capacity 4
```

Why does Rust not let both names own the text? At the end of `main`, both scopes would end, and both would free the same heap block: a **double free**, one of the classic ways C programs crash or get broken into. Why not copy the text for each name? It could be megabytes, and Rust never makes a costly copy you did not ask for. Moving is cheap: only the 24 bytes in the stack frame change hands, and the text stays exactly where it was:

```rust
fn main() {
    let book = String::from("Dune");
    println!("book's text is at    {:p}", book.as_ptr());
    let on_loan = book;
    println!("on_loan's text is at {:p}", on_loan.as_ptr());
}
```

```console
$ cargo run
   Compiling moves v0.1.0 (/home/learner/lab/memory-and-ownership/moves)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/moves`
book's text is at    0x55f8c76f6d50
on_loan's text is at 0x55f8c76f6d50
```

Same address: the text never moved, only who owns it.

### Numbers do not move

A number has no heap block to protect, so giving it to another variable copies it, and both names stay usable:

```rust
fn main() {
    let pages = 412;
    let also_pages = pages;
    println!("{pages} {also_pages}");
}
```

```console
$ cargo run
   Compiling moves v0.1.0 (/home/learner/lab/memory-and-ownership/moves)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/moves`
412 412
```

Whole numbers, decimals, `bool` and `char` all copy this way. A `String` and a `Vec` move.

## Where values move

A `let` is only one of the places a value can move. It also moves when you give it to a function, put it in a list, or hand a list to a `for` loop.

### Into a function

```rust
fn shelve(title: String) {
    println!("shelved {title}");
}

fn main() {
    let title = String::from("Dune");
    shelve(title);
    println!("{title}");
}
```

```console
$ cargo run
   Compiling moves v0.1.0 (/home/learner/lab/memory-and-ownership/moves)
error[E0382]: borrow of moved value: `title`
 --> src/main.rs:8:16
  |
6 |     let title = String::from("Dune");
  |         ----- move occurs because `title` has type `String`, which does not implement the `Copy` trait
7 |     shelve(title);
  |            ----- value moved here
8 |     println!("{title}");
  |                ^^^^^ value borrowed here after move
  |
note: consider changing this parameter type in function `shelve` to borrow instead if owning the value isn't necessary
 --> src/main.rs:1:18
  |
1 | fn shelve(title: String) {
  |    ------        ^^^^^^ this parameter takes ownership of the value
  |    |
  |    in this function
help: consider cloning the value if the performance cost is acceptable
  |
7 |     shelve(title.clone());
  |                 ++++++++

For more information about this error, try `rustc --explain E0382`.
error: could not compile `moves` (bin "moves") due to 1 previous error
```

A parameter is a variable of the called function. `shelve(title)` moves the text into `shelve`'s parameter, which becomes its owner, and when `shelve` returns, its scope ends and the text is dropped. The note points at the cause, `this parameter takes ownership of the value`, and suggests borrowing instead, which the next lesson teaches.

### Into a list

```rust
fn main() {
    let mut shelf = Vec::new();
    let book = String::from("Emma");
    shelf.push(book);
    println!("{} on the shelf", shelf.len());
    println!("{book}");
}
```

```console
$ cargo run
   Compiling moves v0.1.0 (/home/learner/lab/memory-and-ownership/moves)
error[E0382]: borrow of moved value: `book`
 --> src/main.rs:6:16
  |
3 |     let book = String::from("Emma");
  |         ---- move occurs because `book` has type `String`, which does not implement the `Copy` trait
4 |     shelf.push(book);
  |                ---- value moved here
5 |     println!("{} on the shelf", shelf.len());
6 |     println!("{book}");
  |                ^^^^ value borrowed here after move
  |
help: consider cloning the value if the performance cost is acceptable
  |
4 |     shelf.push(book.clone());
  |                    ++++++++

For more information about this error, try `rustc --explain E0382`.
error: could not compile `moves` (bin "moves") due to 1 previous error
```

`push` moves the `String` into the list, and the list owns it from then on. It is still there, as `shelf[0]`. Putting a `String` into a field of a struct moves it the same way.

### Into a `for` loop

```rust
fn main() {
    let groceries = vec![String::from("milk"), String::from("eggs")];
    for item in groceries {
        println!("- {item}");
    }
    println!("{} items", groceries.len());
}
```

```console
$ cargo run
   Compiling moves v0.1.0 (/home/learner/lab/memory-and-ownership/moves)
error[E0382]: borrow of moved value: `groceries`
   --> src/main.rs:6:26
    |
  2 |     let groceries = vec![String::from("milk"), String::from("eggs")];
    |         --------- move occurs because `groceries` has type `Vec<String>`, which does not implement the `Copy` trait
  3 |     for item in groceries {
    |                 --------- `groceries` moved due to this implicit call to `.into_iter()`
...
  6 |     println!("{} items", groceries.len());
    |                          ^^^^^^^^^ value borrowed here after move
    |
note: the `for` loop is desugared into a call to `std::iter::IntoIterator::into_iter`, which takes ownership of the receiver `self`, which moves `groceries`
   --> /home/learner/.rustup/toolchains/1.99.0-x86_64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/iter/traits/collect.rs:312:18
    |
312 |     fn into_iter(self) -> Self::IntoIter;
    |                  ^^^^
help: consider iterating over a slice of the `Vec<String>`'s content to avoid moving into the `for` loop
    |
  3 |     for item in &groceries {
    |                 +

For more information about this error, try `rustc --explain E0382`.
error: could not compile `moves` (bin "moves") due to 1 previous error
```

The middle of this error talks about the standard library's own code; you can skip it. What matters is the line under `groceries` on line 3: `for item in groceries` hands the whole list to the loop, which gives each item to `item` in turn and drops it at the end of each turn. After the loop there is no list left. The `help` puts a `&` before `groceries` to lend the list to the loop instead; the next lesson explains that `&`. (If you wrote `for item in groceries.iter()` in [[lists]], that was lending too.)

### Out of a list, by index

```rust
fn main() {
    let groceries = vec![String::from("milk"), String::from("eggs")];
    let first = groceries[0];
    println!("{first}");
}
```

```console
$ cargo run
   Compiling moves v0.1.0 (/home/learner/lab/memory-and-ownership/moves)
error[E0507]: cannot move out of index of `Vec<String>`
 --> src/main.rs:3:17
  |
3 |     let first = groceries[0];
  |                 ^^^^^^^^^^^^ move occurs because value has type `String`, which does not implement the `Copy` trait
  |
help: consider borrowing here
  |
3 |     let first = &groceries[0];
  |                 +
help: consider cloning the value if the performance cost is acceptable
  |
3 |     let first = groceries[0].clone();
  |                             ++++++++

For more information about this error, try `rustc --explain E0507`.
error: could not compile `moves` (bin "moves") due to 1 previous error
```

E0507 is a different code for a related problem. Moving one item out would leave a hole in the middle of the list, which the list still owns and would drop again at the end. Rust refuses, and suggests borrowing the item with `&groceries[0]`.

## Check yourself

What does this program print?

```rust
fn main() {
    let a = 5;
    let b = a;
    let c = String::from("five");
    let d = c;
    println!("{a} {b} {d}");
}
```

```quiz
id: predict-copy-and-move
question: What happens when the program above is built and run?
options:
  - text: "It prints `5 5 five`"
    correct: true
  - text: "E0382: `a` was moved into `b`"
    why: "A number is copied, so `a` and `b` both hold 5."
  - text: "E0382: `c` was moved into `d`"
    why: "`c` did move, but the program never uses `c` again. Only `d` is printed."
explain: "A move only causes an error if the old name is used afterwards. This program uses `a`, `b` and `d`, which all hold a value."
```

What does this program print?

```rust
fn main() {
    let mut note = String::from("buy milk");
    let old = note;
    note = String::from("buy eggs");
    println!("{old} / {note}");
}
```

```quiz
id: predict-new-value-after-move
question: What happens when the program above is built and run?
options:
  - text: "It prints `buy milk / buy eggs`"
    correct: true
  - text: "E0382: `note` was moved"
    why: "`note` was moved, then given a new `String` of its own before it was used again."
  - text: "It prints `buy eggs / buy eggs`"
    why: "`old` owns the first text. The new value goes to `note` only."
explain: "A moved variable has no value until it gets a new one. Because `note` is `mut`, line 4 gives it one, and it can be printed again."
```

What does this program print?

```rust
fn main() {
    let first = String::from("Ada");
    let second = first;
    let third = second;
    println!("{third}");
    println!("{second}");
}
```

```quiz
id: predict-chain-of-moves
question: What happens when the program above is built?
options:
  - text: "E0382, borrow of moved value: `second`"
    correct: true
  - text: "It prints `Ada` twice"
    why: "`let third = second;` moved the text again, so `second` owns nothing when line 6 uses it."
  - text: "E0382, borrow of moved value: `first`"
    why: "`first` is never used after it moved. The error is about the name that is used after its move."
explain: "The text moves from `first` to `second` to `third`. Only `third` owns it when the `println!` lines run."
```

What does this program print?

```rust
fn main() {
    let total = 0;
    {
        let item = String::from("pear");
        println!("{item}");
    }
    println!("{item} {total}");
}
```

```quiz
id: predict-out-of-scope
question: What happens when the program above is built?
options:
  - text: "E0425, cannot find value `item` in this scope"
    correct: true
  - text: "It prints `pear`, then `pear 0`"
    why: "`item` was made inside the inner block, and its scope ended at that block's `}`."
  - text: "E0382, borrow of moved value: `item`"
    why: "Nothing moved. The name `item` simply does not exist outside its block."
explain: "When `item`'s scope ended, its text was dropped and the name went with it. rustc's help says ``the binding `item` is available in a different scope in the same function``."
```

```quiz
id: why-not-two-owners
question: "Why does `let on_loan = book;` make `book` unusable, instead of letting both names own the text?"
options:
  - text: "Both scopes would end and free the same heap block twice"
    correct: true
  - text: "Rust cannot store two pointers to the same address"
    why: "It can; the next lesson's references do exactly that. Owners are what there can only be one of."
  - text: "Copying 24 bytes is too slow"
    why: "Copying the 24 bytes is what a move does. It is the freeing that must happen only once."
explain: "One owner means one drop, so every heap block is freed exactly once, at a point the compiler can see."
```

## Practice

**Prepare the sandbox for this task** makes `library_loan` and `playlist` in `~/lab/memory-and-ownership`, if they are not there yet.

```task
id: use-before-it-moves
title: Lend out a book
goal: |
  `~/lab/memory-and-ownership/library_loan` puts a book's title into the list of loans and then prints it, but it does not build: E0382. Without using `clone`, make it print:

      lent out: The Hobbit
      1 book on loan
hints:
  - "`loans.push(title)` moves the title into the list. After that line, `title` owns nothing."
  - "Either print `title` before the line that moves it, or print it from its new owner, `loans[0]`."
folder: /home/learner/lab/memory-and-ownership/library_loan
setup: |
  @include shared/moves.sh
checks:
  - name: The program prints the loan and the count
    run: sy-run /home/learner/lab/memory-and-ownership/library_loan
    expect: |-
      lent out: The Hobbit
      1 book on loan
  - name: It builds, with no clone
    run: |
      sy-build /home/learner/lab/memory-and-ownership/library_loan
      grep -c clone /home/learner/lab/memory-and-ownership/library_loan/src/main.rs
    expect: |-
      ok
      0
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/memory-and-ownership/library_loan
    expect: no warnings
solution: |
  cd /home/learner/lab/memory-and-ownership/library_loan
  cat > src/main.rs <<'RS'
  fn main() {
      let title = String::from("The Hobbit");
      let mut loans = Vec::new();
      println!("lent out: {title}");
      loans.push(title);
      println!("{} book on loan", loans.len());
  }
  RS
  cargo run
```

```task
id: count-before-the-loop
title: Count the songs
goal: |
  `~/lab/memory-and-ownership/playlist` plays every song on a playlist and then says how many it played, but it does not build: the `for` loop takes the list. Without using `clone`, make it print:

      playing Intro
      playing Blue Moon
      playing Outro
      played 3 songs
hints:
  - "After `for song in playlist`, the list is gone: the loop owned each song and dropped it."
  - "Count the songs into a variable before the loop, while the list is still yours, or lend the list to the loop with `&playlist`, as the compiler's help suggests."
folder: /home/learner/lab/memory-and-ownership/playlist
setup: |
  @include shared/moves.sh
checks:
  - name: The program plays three songs and counts them
    run: sy-run /home/learner/lab/memory-and-ownership/playlist
    expect: |-
      playing Intro
      playing Blue Moon
      playing Outro
      played 3 songs
  - name: It builds, with no clone
    run: |
      sy-build /home/learner/lab/memory-and-ownership/playlist
      grep -c clone /home/learner/lab/memory-and-ownership/playlist/src/main.rs
    expect: |-
      ok
      0
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/memory-and-ownership/playlist
    expect: no warnings
solution: |
  cd /home/learner/lab/memory-and-ownership/playlist
  cat > src/main.rs <<'RS'
  fn main() {
      let playlist = vec![String::from("Intro"), String::from("Blue Moon"), String::from("Outro")];
      let count = playlist.len();
      for song in playlist {
          println!("playing {song}");
      }
      println!("played {count} songs");
  }
  RS
  cargo run
```

```mistakes Common mistakes
- **Using a name after giving it to another variable.** ``error[E0382]: borrow of moved value: `book` ``. Follow the `value moved here` label to the line that moved it, and use the new owner, or use the value before that line.
- **Using a value after passing it to a function.** The same E0382, with the note ``this parameter takes ownership of the value``. The function's parameter owns it now, and dropped it when the function returned. The next lesson lends it instead.
- **Using a list after a `for` loop over it.** E0382 again, with ``moved due to this implicit call to `.into_iter()` ``. Count or read what you need before the loop, or loop over `&list`.
- **Taking a `String` out of a list by index.** ``error[E0507]: cannot move out of index of `Vec<String>` ``. Borrow it with `&list[0]`.
- **Taking every `clone` the compiler offers.** The help is honest about the cost, "if the performance cost is acceptable": a clone copies all the text. First ask whether the old name needs the value at all; usually it does not.
```

## Words from this lesson

- **ownership**: Rust's rules for which variable is responsible for each value, and when the value is cleaned up.
- **owner**: the variable that holds a value and is responsible for it; there is one at a time.
- **scope**: the part of a program where a name can be used, from its `let` to the end of its block.
- **drop**: to clean up a value when its owner's scope ends; for a `String` or `Vec`, to free its heap block.
- **move**: handing a value to a new owner, after which the old name cannot be used.
- **double free**: a bug where the same heap block is freed twice; Rust's one-owner rule prevents it.
- **trait**: a promise a type makes about what it can do, such as `Copy`.
