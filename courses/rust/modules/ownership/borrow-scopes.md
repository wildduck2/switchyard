---
id: borrow-scopes
title: Borrow scopes
summary: "A borrow lasts from where it is made to where it is last used, not to the end of its block. Trace borrows line by line and path by path, see why `v.push(v.len())` compiles while `Vec::push(&mut v, v.len())` does not, and fix rejected code by reordering, copying out, using indices and splitting a statement in two."
minutes: 35
objectives:
  - Predict where a borrow ends under non-lexical lifetimes, along each path through the code
  - Explain why a loop over `&v` cannot change `v`, and rewrite it with indices or a second vector
  - Use two-phase borrows such as `v.push(v.len())`, and say which borrows are never two-phase
  - Restructure code the borrow checker rejects without reaching for `clone`
sources:
  - title: The Rust Programming Language, References and Borrowing
    url: https://doc.rust-lang.org/book/ch04-02-references-and-borrowing.html
  - title: RFC 2094, Non-lexical lifetimes
    url: https://rust-lang.github.io/rfcs/2094-nll.html
  - title: Rust Compiler Development Guide, Two-phase borrows
    url: https://rustc-dev-guide.rust-lang.org/borrow-check/two-phase-borrows.html
resources:
  - title: Rust Compiler Development Guide, The borrow checker
    url: https://rustc-dev-guide.rust-lang.org/borrow-check.html
    kind: reference
    note: How rustc checks borrows on its MIR, the control-flow graph each function is lowered to.
  - title: Announcing Rust 1.31 and Rust 2018, Non-lexical lifetimes
    url: https://blog.rust-lang.org/2018/12/06/Rust-1.31-and-rust-2018.html#non-lexical-lifetimes
    kind: reference
    note: The release that made a borrow end at its last use, with the code it newly accepted.
---

## A borrow ends at its last use

The last lesson's E0502 had three labels: where a borrow starts, the conflicting action, and where the borrow is *used later*. Take away the later use, and the conflict goes with it. The Book's example:

```console runnable
$ cat src/main.rs
fn main() {
    let mut s = String::from("hello");

    let r1 = &s; // no problem
    let r2 = &s; // no problem
    println!("{r1} and {r2}");
    // Variables r1 and r2 will not be used after this point.

    let r3 = &mut s; // no problem
    println!("{r3}");
}
$ cargo run -q
hello and hello
hello
```

`r1` and `r2` are variables of `main` until its closing `}`, but their borrows are over after the first `println!`. The Book: "a reference’s scope starts from where it is introduced and continues through the last time that reference is used." So `r3` is the only reference to `s` when it is made.

```diagram borrow-timeline
Each bar is how long a borrow lasts. `r1` and `r2` end at their last use on line 4, so the mutable borrow `r3` on line 5 overlaps nothing. `s`, the owner, lasts to the closing brace.
```

The rule has a name: **non-lexical lifetimes** (NLL), in Rust since the 2018 edition. Before it, a borrow lasted to the end of the block it was written in, its *lexical* scope, and this program was rejected. RFC 2094 describes the change as lifetimes "based on the control-flow graph, rather than lexical scopes", and explains the idea with one word from compilers: "We say that a variable is *live* if the current value that it holds may be used later." A borrow lasts while the reference is live.

Swap two lines, so that `r1` is used after the mutable borrow, and the borrows overlap again:

```console runnable
$ cat src/main.rs
fn main() {
    let mut s = String::from("hello");

    let r1 = &s;
    let r3 = &mut s;
    r3.push('!');
    println!("{r1}");
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0502]: cannot borrow `s` as mutable because it is also borrowed as immutable
 --> src/main.rs:5:14
  |
4 |     let r1 = &s;
  |              -- immutable borrow occurs here
5 |     let r3 = &mut s;
  |              ^^^^^^ mutable borrow occurs here
6 |     r3.push('!');
7 |     println!("{r1}");
  |                -- immutable borrow later used here

For more information about this error, try `rustc --explain E0502`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

The two programs differ only in where `r1` is last used. That is what to look for in every borrow error: the "later used here" label, and whether that use can come earlier.

## Copies of a reference keep the borrow going

A reference copied into another variable, a tuple or a struct is the same borrow under a new name. The borrow lasts until the last use of *any* copy:

```console runnable
$ cat src/main.rs
fn main() {
    let mut scores = vec![70, 85];
    let best = &scores[1];
    let report = (best, "points");
    scores.push(90);
    println!("{} {}", report.0, report.1);
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0502]: cannot borrow `scores` as mutable because it is also borrowed as immutable
 --> src/main.rs:5:5
  |
3 |     let best = &scores[1];
  |                 ------ immutable borrow occurs here
4 |     let report = (best, "points");
5 |     scores.push(90);
  |     ^^^^^^^^^^^^^^^ mutable borrow occurs here
6 |     println!("{} {}", report.0, report.1);
  |                       -------- immutable borrow later used here

For more information about this error, try `rustc --explain E0502`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

`best` is never used after line 4, but `report.0` holds a copy of it, and line 6 reads that. The "later used here" label points at `report.0`, not at `best`. The checker tracks variables, not fields: had line 6 printed only `report.1`, the error would be the same, because `report` would still be used later, and its type holds the reference.

The same happens through a function. A function that takes a reference and returns one hands back a borrow of what it was given:

```console runnable
$ cat src/main.rs
fn main() {
    let mut names = vec![String::from("Ada"), String::from("Grace")];
    let longest = longest_name(&names);
    names.push(String::from("Barbara"));
    println!("longest was {longest}");
}

fn longest_name(names: &Vec<String>) -> &String {
    let mut best = &names[0];
    for name in names {
        if name.len() > best.len() {
            best = name;
        }
    }
    best
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0502]: cannot borrow `names` as mutable because it is also borrowed as immutable
 --> src/main.rs:4:5
  |
3 |     let longest = longest_name(&names);
  |                                ------ immutable borrow occurs here
4 |     names.push(String::from("Barbara"));
  |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ mutable borrow occurs here
5 |     println!("longest was {longest}");
  |                            ------- immutable borrow later used here

For more information about this error, try `rustc --explain E0502`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

`longest` points at one of the `String`s inside `names`, so the borrow `&names` lasts as long as `longest` does. The compiler knows this from `longest_name`'s signature alone: one reference in, one out, so the result borrows from the argument. [[lifetimes]] covers how signatures say this when there is more than one reference. When `main` only needs a number from the result, take the number, and the borrow ends in the same statement:

```console runnable
$ cat src/main.rs
fn main() {
    let mut names = vec![String::from("Ada"), String::from("Grace")];
    let longest = longest_name(&names).len();
    names.push(String::from("Barbara"));
    println!("longest was {longest} letters, {} names", names.len());
}

fn longest_name(names: &Vec<String>) -> &String {
    let mut best = &names[0];
    for name in names {
        if name.len() > best.len() {
            best = name;
        }
    }
    best
}
$ cargo run -q
longest was 5 letters, 3 names
```

`longest` is now a `usize`, a copy of a length, and borrows nothing.

## Borrows along each path

The checker follows each path through the code separately. A borrow ends on each path at the last use *on that path*:

```console runnable
$ cat src/main.rs
fn main() {
    let mut v = vec![3, 1, 2];
    let first = &v[0];
    if *first > 2 {
        v.push(0);
    } else {
        println!("first is {first}");
    }
    println!("{v:?}");
}
$ cargo run -q
[3, 1, 2, 0]
```

On the `if` path, `first` is last used in the condition, so the borrow is over by the time `v.push(0)` runs. On the `else` path it is used once more, and nothing changes `v` there. Neither path has a reader and a writer at once, so the program compiles. Under the old lexical rule `first` would have lasted to the end of `main`, and the push would have been rejected.

## Changing a vector while looping over it

A `for` loop over `&v` borrows `v` for the whole loop: each pass asks the borrow for the next element. Pushing inside the loop is the push-while-reading conflict again:

```console runnable
$ cat src/main.rs
fn main() {
    let mut v = vec![1, 2, 3];
    for x in &v {
        if *x == 2 {
            v.push(20);
        }
    }
    println!("{v:?}");
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0502]: cannot borrow `v` as mutable because it is also borrowed as immutable
 --> src/main.rs:5:13
  |
3 |       for x in &v {
  |       -        --
  |       |        |
  |       |        immutable borrow occurs here
  |  _____|        immutable borrow later used here
  | |
4 | |         if *x == 2 {
5 | |             v.push(20);
  | |             ^^^^^^^^^^ mutable borrow occurs here
6 | |         }
7 | |     }
  | |_____- this for loop borrows `v` immutably, preventing mutation within its body
  |
  = help: consider using an index-based loop instead, or collecting modifications into a separate collection

For more information about this error, try `rustc --explain E0502`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

The labels say it: the borrow is made at `&v`, used later by the `for` itself on every pass, and the push is inside. If it compiled, a push that reallocated would leave the loop reading the old, freed buffer.

The help names both fixes. An index-based loop borrows `v` only for each `v[i]`:

```console runnable
$ cat src/main.rs
fn main() {
    let mut v = vec![1, 2, 3];
    for i in 0..v.len() {
        if v[i] == 2 {
            v.push(20);
        }
    }
    println!("{v:?}");
}
$ cargo run -q
[1, 2, 3, 20]
```

`0..v.len()` is worked out once, before the first pass, as `0..3`: the loop visits the three original elements and not the `20` it adds. `v[i]` with an `i32` copies the element, so no borrow is alive when `push` runs. The other fix, collecting the changes into a second `Vec` and adding them after the loop, is the first practice task.

## Two-phase borrows

This looks like the conflict from the last lesson, a `&mut v` and a read of `v` in one call, and yet it compiles:

```console runnable
$ cat src/main.rs
fn main() {
    let mut v: Vec<usize> = Vec::new();
    v.push(v.len());
    v.push(v.len());
    v.push(v.len());
    println!("{v:?}");
}
$ cargo run -q
[0, 1, 2]
```

`v.push(…)` borrows `v` mutably for `push`'s `&mut self`, and the argument `v.len()` reads `v` before the call. The compiler allows it because that mutable borrow is a **two-phase borrow**. The rustc development guide: "Such borrows first act as shared borrows in a “reservation” phase and can later be “activated” into a full mutable borrow." The borrow is *reserved* when `v.push` is evaluated, acts as a shared borrow while `v.len()` runs, and is *activated*, made a real `&mut`, only when `push` is called. By then the read is over.

Write the same call with an explicit `&mut`, and it fails:

```console runnable
$ cat src/main.rs
fn main() {
    let mut v: Vec<usize> = Vec::new();
    Vec::push(&mut v, v.len());
    println!("{v:?}");
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0502]: cannot borrow `v` as immutable because it is also borrowed as mutable
 --> src/main.rs:3:23
  |
3 |     Vec::push(&mut v, v.len());
  |     --------- ------  ^ immutable borrow occurs here
  |     |         |
  |     |         mutable borrow occurs here
  |     mutable borrow later used by call

For more information about this error, try `rustc --explain E0502`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

`Vec::push(&mut v, x)` is the same function as `v.push(x)`, called by its full name. The guide says why only one compiles: "any `&mut` or `ref mut` in the source code is never a two-phase borrow." Two-phase borrows are only the ones the compiler makes for you, chiefly the `&mut self` of a method call.

And the reservation phase allows *reading* only. An argument that needs `v` mutably still conflicts:

```console runnable
$ cat src/main.rs
fn main() {
    let mut v = vec![1, 2, 3];
    v.push(v.pop().unwrap() * 10);
    println!("{v:?}");
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0499]: cannot borrow `v` as mutable more than once at a time
 --> src/main.rs:3:12
  |
3 |     v.push(v.pop().unwrap() * 10);
  |     - ---- ^ second mutable borrow occurs here
  |     | |
  |     | first borrow later used by call
  |     first mutable borrow occurs here
  |
help: try adding a local storing this argument...
 --> src/main.rs:3:12
  |
3 |     v.push(v.pop().unwrap() * 10);
  |            ^^^^^^^
help: ...and then using that local as the argument to this call
 --> src/main.rs:3:5
  |
3 |     v.push(v.pop().unwrap() * 10);
  |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0499`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

`pop` removes the last element and returns it wrapped in an `Option`, which `unwrap` opens ([[enums-and-patterns]] covers `Option`). It changes `v`, so it needs `&mut v` while `push`'s borrow is reserved: E0499. The two helps spell out the fix, which works for every conflict inside one statement: compute the argument first, into a local, then make the call.

```console runnable
$ cat src/main.rs
fn main() {
    let mut v = vec![1, 2, 3];
    let last = v.pop().unwrap();
    v.push(last * 10);
    println!("{v:?}");
}
$ cargo run -q
[1, 2, 30]
```

## When the checker says no

The fixes in this module so far, in the order to try them:

1. **Move the last use earlier.** Find the "later used here" label and see whether that use can happen before the conflicting line.
2. **Copy out what you need.** A number, a `bool`, a length: take the `Copy` value instead of a reference to it (`let first = v[0];`, `longest_name(&names).len()`).
3. **Split the statement.** Compute an argument into a local first, then make the call that changes the value.
4. **Use indices.** Loop over `0..v.len()` and index, instead of holding a reference across the change.
5. **Collect, then change.** Gather the changes in a second collection, and apply them when the borrow is over.

`clone` makes the error go away too, by giving the reader its own copy. It is right when you need the old value *and* the new one; when you reach for it only to quiet the checker, one of the five above is usually cheaper.

## Check yourself

```quiz
id: where-borrow-ends
question: "`let r = &s; println!(\"{r}\"); s.push('!');` with `let mut s = String::new();` before it. Does it compile?"
options:
  - text: "Yes: `r`'s borrow ends at its last use, the `println!`"
    correct: true
  - text: "No: `r` is still in scope when `s.push` runs"
    why: "Before Rust 2018 that was the rule. Under non-lexical lifetimes a borrow lasts only while the reference may still be used."
  - text: "Only if `r` is dropped first with `drop(r)`"
    why: "Dropping a reference does nothing, and it is not needed: the borrow is already over."
explain: "A borrow lasts from where it is made to the last use of the reference, or of any copy of it."
```

```quiz
id: tuple-copy-borrow
question: "`let b = &v[0]; let pair = (b, 1); v.push(2); println!(\"{}\", pair.1);`. Does it compile?"
options:
  - text: "No: `pair` is used after the push, and `pair` holds the borrow, though only `pair.1` is read"
    correct: true
  - text: "Yes: `pair.0`, the copy of `b`, is never used after the push"
    why: "The checker tracks variables, not fields. `pair` is live while any part of it may be used, and its type holds the reference: E0502."
  - text: "Yes: `b` is last used when `pair` is made"
    why: "`b`'s own uses end there, but its copy lives on inside `pair`."
explain: "A borrow lasts while any variable holding the reference may still be used. Copy `pair.1` out before the push, or build `pair` after it."
```

```quiz
id: loop-borrow
question: "Why is `for x in &v { if *x > 0 { v.push(0); } }` rejected?"
options:
  - text: "The loop uses its borrow of `v` on every pass, so the borrow is alive at the push"
    correct: true
  - text: "`x` is a reference, and `*x` is not allowed in a condition"
    why: "`*x > 0` is fine. The conflict is between the loop's borrow and `push`'s `&mut self`."
  - text: "`v.push` would loop forever"
    why: "The checker does not reason about how many passes there are. A push could reallocate the buffer the loop is reading."
explain: "Loop over indices, `for i in 0..v.len()`, or collect the new elements and push them after the loop."
```

```quiz
id: two-phase-which
question: "Which of these compiles, with `let mut v: Vec<usize> = Vec::new();`?"
options:
  - text: "`v.push(v.len());`"
    correct: true
  - text: "`Vec::push(&mut v, v.len());`"
    why: "An explicit `&mut` is never two-phase: it is a full mutable borrow from the start, and `v.len()` conflicts with it, E0502."
  - text: "`v.push(v.pop().unwrap_or(0));`"
    why: "A reserved two-phase borrow allows reads only. `pop` needs `&mut v`: E0499."
explain: "Two-phase borrows are the mutable borrows the compiler makes for a method's `&mut self`. They act as shared borrows until the call itself."
```

```quiz
id: fix-order
question: "A borrow error's \"later used here\" label points at a `println!` that only reports a length. What is usually the cheapest fix?"
options:
  - text: "Take the length into a local before the conflicting line, and print the local"
    correct: true
  - text: "Clone the whole collection before the conflicting line"
    why: "That works, but copies every element to keep one number."
  - text: "Make every reference `&mut`"
    why: "A `&mut` conflicts with every other borrow, so it makes conflicts more likely, not less."
explain: "Copy out the `Copy` value you need, and the borrow ends in the same statement."
```

```quiz
id: two-phase-borrows
question: "`v.push(v.len())` compiles and `Vec::push(&mut v, v.len())` does not. What is the difference?"
options:
  - text: "The method call's `&mut self` is a two-phase borrow — reserved while the argument reads `v`, activated only when `push` is called — and an `&mut` written in the source is never two-phase"
    correct: true
  - text: "`Vec::push` takes its arguments in the other order, so the borrow starts earlier"
    correct: false
  - text: "`v.len()` is evaluated before the method call and after the function call"
    correct: false
  - text: "Nothing: the second form compiles too, with a warning"
    correct: false
explain: "The reservation phase allows reading only. `v.push(v.pop().unwrap() * 10)` is E0499 for that reason — the argument wants `v` mutably, and two mutable borrows cannot overlap however they were written."
```

```command
id: explain-e0499
question: Print rustc's full explanation of E0499, two mutable borrows at once.
accept: [rustc --explain E0499]
pattern: '^rustc --explain E0499$'
placeholder: rustc …
```

## Practice

```task
id: collect-then-push
title: Collect, then push
goal: |
  `~/lab/own/evens` loops over `numbers` and pushes ten times each even number onto it, and fails with E0502. Make it print `[1, 2, 3, 4, 20, 40]`, without `clone`.
hints:
  - "The `for` loop borrows `numbers` for every pass, and `push` needs it mutably inside the loop."
  - "Either push the new numbers into a second `Vec` inside the loop and move them over after it, or loop over `0..numbers.len()` and read `numbers[i]`."
folder: /home/learner/lab/own/evens
setup: |
  @include shared/scopes.sh
checks:
  - name: cargo run prints [1, 2, 3, 4, 20, 40]
    run: sy-run /home/learner/lab/own/evens
    expect: "[1, 2, 3, 4, 20, 40]"
  - name: Nothing is cloned
    run: grep -c clone /home/learner/lab/own/evens/src/main.rs
    expect: "0"
solution: |
  cd /home/learner/lab/own/evens
  cat > src/main.rs <<'RS'
  fn main() {
      let mut numbers = vec![1, 2, 3, 4];
      let mut extra = Vec::new();
      for n in &numbers {
          if n % 2 == 0 {
              extra.push(n * 10);
          }
      }
      for n in extra {
          numbers.push(n);
      }
      println!("{numbers:?}");
  }
  RS
  cargo run
```

```task
id: read-before-write
title: Read before you write
goal: |
  `~/lab/own/journal` keeps a reference to the log, adds a step to the log, and then prints the reference, and fails with E0502. Keep `let before = &log;` and both `println!` lines, use no `clone`, and make it print `before: start` and then `after: start, step`.
hints:
  - "The error's third label is the `println!` that reads `before`. Where must that line be for the borrow to be over at `push_str`?"
  - "Move one line; nothing else changes."
folder: /home/learner/lab/own/journal
setup: |
  @include shared/scopes.sh
checks:
  - name: cargo run prints the log before and after
    run: sy-run /home/learner/lab/own/journal
    expect: |-
      before: start
      after: start, step
  - name: before is still a reference to log
    run: grep -c -F 'let before = &log;' /home/learner/lab/own/journal/src/main.rs
    expect: "1"
  - name: Nothing is cloned
    run: grep -c clone /home/learner/lab/own/journal/src/main.rs
    expect: "0"
solution: |
  cd /home/learner/lab/own/journal
  cat > src/main.rs <<'RS'
  fn main() {
      let mut log = String::from("start");
      let before = &log;
      println!("before: {before}");
      log.push_str(", step");
      println!("after: {log}");
  }
  RS
  cargo run
```

```task
id: stamp-with-method
title: Stamp with a method call
goal: |
  `~/lab/own/stamp` pushes each vector's length onto it four times, written as `Vec::push(&mut stamps, stamps.len())`, and fails with E0502. Keep the loop and make it print `[0, 1, 2, 3]`.
hints:
  - "An explicit `&mut` is a full mutable borrow from the start, and `stamps.len()` reads `stamps` while it is alive."
  - "The method-call form, `stamps.push(…)`, borrows `stamps` in two phases, so the read in its argument comes first. Splitting the line in two works as well."
folder: /home/learner/lab/own/stamp
setup: |
  @include shared/scopes.sh
checks:
  - name: cargo run prints [0, 1, 2, 3]
    run: sy-run /home/learner/lab/own/stamp
    expect: "[0, 1, 2, 3]"
solution: |
  cd /home/learner/lab/own/stamp
  sed -i 's/Vec::push(&mut stamps, stamps.len());/stamps.push(stamps.len());/' src/main.rs
  cargo run
```
