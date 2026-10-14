---
id: references-and-borrowing
title: References and borrowing
summary: "A reference lets a function use a value without taking it. Borrow with `&` to read and `&mut` to change, follow a reference with `*`, and meet the rule behind every borrow error: many readers or one writer, never both. Then read and fix E0596, E0499, E0502, E0506, E0505 and E0507."
minutes: 45
objectives:
  - Pass a value to a function by reference with `&`, and change it through `&mut`
  - Follow a reference with `*`, and know when Rust follows it for you
  - State the rule of one writer or many readers, and say what it prevents
  - Read and fix E0596, E0499, E0502, E0506, E0505 and E0507 without cloning
sources:
  - title: The Rust Programming Language, References and Borrowing
    url: https://doc.rust-lang.org/book/ch04-02-references-and-borrowing.html
  - title: The Rust Programming Language, Storing Lists of Values with Vectors
    url: https://doc.rust-lang.org/book/ch08-01-vectors.html
  - title: Error code E0499
    url: https://doc.rust-lang.org/error_codes/E0499.html
  - title: Error code E0502
    url: https://doc.rust-lang.org/error_codes/E0502.html
  - title: Error code E0506
    url: https://doc.rust-lang.org/error_codes/E0506.html
resources:
  - title: The Rust Reference, Pointer types
    url: https://doc.rust-lang.org/reference/types/pointer.html
    kind: reference
    note: Shared and mutable references as types, and what each one allows.
  - title: The Rust Reference, Borrow operators
    url: https://doc.rust-lang.org/reference/expressions/operator-expr.html#borrow-operators
    kind: reference
    note: The `&` and `&mut` expressions, and the places they can borrow.
  - title: Error code E0505
    url: https://doc.rust-lang.org/error_codes/E0505.html
    kind: reference
    note: Moving a value out while it is borrowed, with the ways to fix it.
---

## A reference

The last lesson's `calculate_length` took a `String` and had to give it back in a tuple. The Book's fix is to pass a reference instead:

```console runnable
$ cat src/main.rs
fn main() {
    let s1 = String::from("hello");

    let len = calculate_length(&s1);

    println!("The length of '{s1}' is {len}.");
}

fn calculate_length(s: &String) -> usize {
    s.len()
}
$ cargo run -q
The length of 'hello' is 5.
```

Two `&`s changed: the call passes `&s1`, and the parameter's type is `&String`, "a reference to a `String`". The Book: "These ampersands represent references, and they allow you to refer to some value without taking ownership of it." `s1` is still `main`'s, so `main` prints it after the call.

Making a reference is called **borrowing**: "As in real life, if a person owns something, you can borrow it from them. When you’re done, you have to give it back. You don’t own it." Since `s` owns nothing, nothing is dropped when `calculate_length` ends: "the value pointed to by the reference is not dropped when `s` stops being used, because `s` doesn’t have ownership."

A reference is an address. Print it beside the address of what it points to:

```console runnable
$ cat src/main.rs
fn main() {
    let s1 = String::from("hello");
    let r = &s1;
    println!("s1 is at       {:p}", &s1);
    println!("r holds        {:p}", r);
    println!("r itself is at {:p}", &r);
    println!("the text is at {:p}", s1.as_ptr());
    println!("&String is {} bytes", size_of::<&String>());
}
$ cargo run -q
s1 is at       0xffffc89dc0f8
r holds        0xffffc89dc0f8
r itself is at 0xffffc89dc110
the text is at 0xaaab08223d50
&String is 8 bytes
```

- `r` holds `s1`'s address, `0x…c0f8`, which is in `main`'s stack frame: a reference to a `String` points at the `String`'s three fields, not at its text.
- `r` is a variable of its own, 8 bytes at another address in the same frame.
- The text is on the heap (`0xaaab…`), and only `s1`'s pointer leads there.

```diagram reference-layout
`r` holds the address of `s1`. `s1` owns the heap buffer; `r` only borrows `s1`, so dropping `r` frees nothing.
```

Unlike a raw pointer in C, the Book adds, "a reference is guaranteed to point to a valid value of a particular type for the life of that reference." Most of this lesson is the compiler enforcing that guarantee.

## Following a reference

`*` follows a reference to the value it points to, the **dereference** operator:

```console runnable
$ cat src/main.rs
fn main() {
    let x = 5;
    let r = &x;
    let y = *r + 1;
    println!("x = {x}, r = {r}, y = {y}");
}
$ cargo run -q
x = 5, r = 5, y = 6
```

`*r` is the `5` in `x`, so `y` is 6. `println!` follows references for you, which is why `{r}` prints `5` and not an address, and so does a method call: `s.len()` in `calculate_length` worked on a `&String` without a `*`. Elsewhere a reference and a value are different types, and mixing them is an error:

```console runnable
$ cat src/main.rs
fn main() {
    let x = 5;
    let r = &x;
    if r == 5 {
        println!("five");
    }
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0277]: can't compare `&{integer}` with `{integer}`
 --> src/main.rs:4:10
  |
4 |     if r == 5 {
  |          ^^ no implementation for `&{integer} == {integer}`
  |
  = help: the trait `PartialEq<{integer}>` is not implemented for `&{integer}`
help: consider dereferencing here
  |
4 |     if *r == 5 {
  |        +

For more information about this error, try `rustc --explain E0277`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

`r` is a `&{integer}`, a reference to an integer whose exact type is not settled yet, and `5` is an `{integer}`. `==` is defined between two integers or two references, not between one of each, and the help adds the `*`. [E0277](https://doc.rust-lang.org/error_codes/E0277.html) means "a type does not implement a trait it needs"; here the trait is `PartialEq`, the one behind `==`.

## Borrowed values cannot change

The Book tries to change a string through a reference:

```console runnable
$ cat src/main.rs
fn main() {
    let s = String::from("hello");

    change(&s);
}

fn change(some_string: &String) {
    some_string.push_str(", world");
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0596]: cannot borrow `*some_string` as mutable, as it is behind a `&` reference
 --> src/main.rs:8:5
  |
8 |     some_string.push_str(", world");
  |     ^^^^^^^^^^^ `some_string` is a `&` reference, so it cannot be borrowed as mutable
  |
help: consider changing this to be a mutable reference
  |
7 | fn change(some_string: &mut String) {
  |                         +++

For more information about this error, try `rustc --explain E0596`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

"Just as variables are immutable by default, so are references." `push_str` changes the `String`, so it needs to borrow it as mutable, and `*some_string`, the `String` behind the reference, is behind a plain `&`. [E0596](https://doc.rust-lang.org/error_codes/E0596.html) is "cannot borrow as mutable".

## Mutable references

`&mut` makes a **mutable reference**, one that may change the value it points to. Three places change, as the help suggested:

```console runnable
$ cat src/main.rs
fn main() {
    let mut s = String::from("hello");

    change(&mut s);

    println!("{s}");
}

fn change(some_string: &mut String) {
    some_string.push_str(", world");
}
$ cargo run -q
hello, world
```

- The parameter is `&mut String`.
- The call passes `&mut s`.
- `s` is declared `let mut`: only a mutable variable can be borrowed mutably. Leave the `mut` out and the same E0596 says so:

```console runnable
$ cat src/main.rs
fn main() {
    let s = String::from("hello");
    change(&mut s);
    println!("{s}");
}

fn change(some_string: &mut String) {
    some_string.push_str(", world");
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0596]: cannot borrow `s` as mutable, as it is not declared as mutable
 --> src/main.rs:3:12
  |
3 |     change(&mut s);
  |            ^^^^^^ cannot borrow as mutable
  |
help: consider changing this to be mutable
  |
2 |     let mut s = String::from("hello");
  |         +++

For more information about this error, try `rustc --explain E0596`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

The `&mut` at the call is deliberate noise: reading `change(&mut s)`, you know `s` may be different afterwards, without opening `change`.

To change a number through a reference, assign to `*n`, the integer it points to:

```console runnable
$ cat src/main.rs
fn main() {
    let mut count = 0;
    bump(&mut count);
    bump(&mut count);
    println!("count = {count}");
}

fn bump(n: &mut i32) {
    *n += 1;
}
$ cargo run -q
count = 2
```

A method call followed the reference by itself; `+=` does not:

```console runnable
$ cat src/main.rs
fn main() {
    let mut count = 0;
    bump(&mut count);
    println!("count = {count}");
}

fn bump(n: &mut i32) {
    n += 1;
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0368]: binary assignment operation `+=` cannot be applied to type `&mut i32`
 --> src/main.rs:8:5
  |
8 |     n += 1;
  |     -^^^^^
  |     |
  |     cannot use `+=` on type `&mut i32`
  |
help: `+=` can be used on `i32` if you dereference the left-hand side
  |
8 |     *n += 1;
  |     +

For more information about this error, try `rustc --explain E0368`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

`n += 1` would add 1 to the reference itself, an address, which Rust does not allow. [E0368](https://doc.rust-lang.org/error_codes/E0368.html) and its help point at the missing `*`.

## One writer

"Mutable references have one big restriction: If you have a mutable reference to a value, you can have no other references to that value." Two at once:

```console runnable
$ cat src/main.rs
fn main() {
    let mut s = String::from("hello");

    let r1 = &mut s;
    let r2 = &mut s;

    println!("{r1}, {r2}");
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0499]: cannot borrow `s` as mutable more than once at a time
 --> src/main.rs:5:14
  |
4 |     let r1 = &mut s;
  |              ------ first mutable borrow occurs here
5 |     let r2 = &mut s;
  |              ^^^^^^ second mutable borrow occurs here
6 |
7 |     println!("{r1}, {r2}");
  |                -- first borrow later used here

For more information about this error, try `rustc --explain E0499`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

[E0499](https://doc.rust-lang.org/error_codes/E0499.html) marks three places, and every borrow error in this lesson has the same three: where the first borrow starts (line 4), the conflicting action (line 5), and where the first borrow is *used later* (line 7). The last label is the key one. `r1` is still needed on line 7, so it is alive on line 5, and two mutable references to `s` would be alive at once.

Why forbid it? The Book: "The benefit of having this restriction is that Rust can prevent data races at compile time." A data race "happens when these three behaviors occur":

- Two or more pointers access the same data at the same time.
- At least one of the pointers is being used to write to the data.
- There’s no mechanism being used to synchronize access to the data.

Two mutable references to one value are the first two conditions, so the compiler refuses them, even in a program with one thread. One after the other is fine. A block ends `r1` before `r2` begins:

```console runnable
$ cat src/main.rs
fn main() {
    let mut s = String::from("hello");

    {
        let r1 = &mut s;
        r1.push('!');
    }

    let r2 = &mut s;
    r2.push('?');
    println!("{s}");
}
$ cargo run -q
hello!?
```

## Many readers, or one writer

Shared references, the plain `&` kind, can be as many as you like, and copying one makes one more:

```console runnable
$ cat src/main.rs
fn main() {
    let s = String::from("hello");
    let r1 = &s;
    let r2 = &s;
    let r3 = r1;
    println!("{r1} {r2} {r3} {s}");
}
$ cargo run -q
hello hello hello hello
```

`let r3 = r1;` did not move `r1`: shared references are `Copy`. "No one who is just reading the data has the ability to affect anyone else’s reading of the data." A mutable reference is not `Copy`; the std docs: "copying `&mut T` would create an aliased mutable reference."

Readers and a writer together is the other half of the rule:

```console runnable
$ cat src/main.rs
fn main() {
    let mut s = String::from("hello");

    let r1 = &s; // no problem
    let r2 = &s; // no problem
    let r3 = &mut s; // BIG PROBLEM

    println!("{r1}, {r2}, and {r3}");
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0502]: cannot borrow `s` as mutable because it is also borrowed as immutable
 --> src/main.rs:6:14
  |
4 |     let r1 = &s; // no problem
  |              -- immutable borrow occurs here
5 |     let r2 = &s; // no problem
6 |     let r3 = &mut s; // BIG PROBLEM
  |              ^^^^^^ mutable borrow occurs here
7 |
8 |     println!("{r1}, {r2}, and {r3}");
  |                -- immutable borrow later used here

For more information about this error, try `rustc --explain E0502`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

[E0502](https://doc.rust-lang.org/error_codes/E0502.html): "Users of an immutable reference don’t expect the value to suddenly change out from under them!" The rustc messages say *immutable borrow* for `&` and *mutable borrow* for `&mut`.

The Book's two rules of references sum up both sections:

- At any given time, you can have *either* one mutable reference *or* any number of immutable references.
- References must always be valid.

## Why a push invalidates a reference

The rule looks strict until you meet the bug it prevents. Hold a reference to a vector's first element and push onto the end:

```console runnable
$ cat src/main.rs
fn main() {
    let mut v = vec![1, 2, 3, 4, 5];

    let first = &v[0];

    v.push(6);

    println!("The first element is: {first}");
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0502]: cannot borrow `v` as mutable because it is also borrowed as immutable
 --> src/main.rs:6:5
  |
4 |     let first = &v[0];
  |                  - immutable borrow occurs here
5 |
6 |     v.push(6);
  |     ^^^^^^^^^ mutable borrow occurs here
7 |
8 |     println!("The first element is: {first}");
  |                                      ----- immutable borrow later used here

For more information about this error, try `rustc --explain E0502`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

`push` takes `&mut self`, so `v.push(6)` borrows `v` mutably while `first` still reads it. The Book on why that matters: "adding a new element onto the end of the vector might require allocating new memory and copying the old elements to the new space … In that case, the reference to the first element would be pointing to deallocated memory." Print the capacity and the first element's address around the push, with no reference held across it:

```console runnable
$ cat src/main.rs
fn main() {
    let mut v = vec![1, 2, 3, 4, 5];
    println!("len {}, capacity {}, first at {:p}", v.len(), v.capacity(), &v[0]);
    v.push(6);
    println!("len {}, capacity {}, first at {:p}", v.len(), v.capacity(), &v[0]);
}
$ cargo run -q
len 5, capacity 5, first at 0xaaab167ead50
len 6, capacity 10, first at 0xaaab167ead50
```

The `Vec` was full, so the push reallocated, from 5 to 10 elements. This time the allocator could grow the block where it was, and the address stayed; the stack-and-heap lesson showed a buffer that had to move because something was in the way. Neither the compiler nor you can tell in advance which will happen, so the compiler refuses every program where it could.

Here `first` only needs the number, and `i32` is `Copy`, so `let first = v[0];` copies it and borrows nothing.

The same conflict hides in a single call that borrows one value twice:

```console runnable
$ cat src/main.rs
fn main() {
    let mut names = vec![String::from("Ada")];
    append_copy(&mut names, &names[0]);
    println!("{names:?}");
}

fn append_copy(list: &mut Vec<String>, item: &String) {
    list.push(item.clone());
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0502]: cannot borrow `names` as immutable because it is also borrowed as mutable
 --> src/main.rs:3:30
  |
3 |     append_copy(&mut names, &names[0]);
  |     ----------- ----------   ^^^^^ immutable borrow occurs here
  |     |           |
  |     |           mutable borrow occurs here
  |     mutable borrow later used by call

For more information about this error, try `rustc --explain E0502`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

Both arguments are alive for the whole call, so `list` and `item` would be a writer and a reader of one `Vec`, and the `push` inside could move the very `String` that `item` points to.

## Assigning to a borrowed value

Assignment is a write too. A variable cannot be given a new value while a reference to it is still to be used:

```console runnable
$ cat src/main.rs
fn main() {
    let mut level = 1;
    let shown = &level;
    level = 2;
    println!("shown {shown}, level {level}");
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0506]: cannot assign to `level` because it is borrowed
 --> src/main.rs:4:5
  |
3 |     let shown = &level;
  |                 ------ `level` is borrowed here
4 |     level = 2;
  |     ^^^^^^^^^ `level` is assigned to here but it was already borrowed
5 |     println!("shown {shown}, level {level}");
  |                      ----- borrow later used here

For more information about this error, try `rustc --explain E0506`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

[E0506](https://doc.rust-lang.org/error_codes/E0506.html), with the usual three labels. `shown` promises the value it reads will not change while it is in use. With a `String` the stakes are higher: the assignment would drop the old `String`, and `shown` would point at freed memory. Fix it as before: copy the value if a copy is what you need (`let shown = level;`), or finish using `shown` before the assignment.

## Moving a borrowed value

A value cannot move while it is borrowed, since the reference would be left pointing at a value that has a new owner:

```console runnable
$ cat src/main.rs
fn main() {
    let s = String::from("hello");
    let r = &s;
    let t = s;
    println!("{r} {t}");
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0505]: cannot move out of `s` because it is borrowed
 --> src/main.rs:4:13
  |
2 |     let s = String::from("hello");
  |         - binding `s` declared here
3 |     let r = &s;
  |             -- borrow of `s` occurs here
4 |     let t = s;
  |             ^ move out of `s` occurs here
5 |     println!("{r} {t}");
  |                - borrow later used here
  |
help: consider cloning the value if the performance cost is acceptable
  |
3 |     let r = &s.clone();
  |               ++++++++

For more information about this error, try `rustc --explain E0505`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

[E0505](https://doc.rust-lang.org/error_codes/E0505.html). The help's clone would make `r` borrow a copy, which works but costs an allocation; usually the fix is to finish with `r` before the move, or to borrow from `t` after it.

The opposite direction fails too: a borrower cannot take the value out of the reference, because it does not own it to give away:

```console runnable
$ cat src/main.rs
fn main() {
    let s = String::from("hello");
    let r = &s;
    let t = *r;
    println!("{t}");
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0507]: cannot move out of `*r` which is behind a shared reference
 --> src/main.rs:4:13
  |
4 |     let t = *r;
  |             ^^ move occurs because `*r` has type `String`, which does not implement the `Copy` trait
  |
help: consider removing the dereference here
  |
4 -     let t = *r;
4 +     let t = r;
  |
help: consider cloning the value if the performance cost is acceptable
  |
4 -     let t = *r;
4 +     let t = r.clone();
  |

For more information about this error, try `rustc --explain E0507`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

[E0507](https://doc.rust-lang.org/error_codes/E0507.html). `*r` with a `Copy` type, like `*r + 1` earlier, copies and is fine. With a `String` it would be a move out of `s` through someone else's reference, and the two helps are the two honest options: keep a reference (`let t = r;`), or pay for a copy (`r.clone()`).

## Check yourself

```quiz
id: reference-size
question: "`s` is a `String` holding 1 MB of text. What does `size_of::<&String>()` print, and what does a `&String` point at?"
options:
  - text: "8: the address of the `String`'s pointer, length and capacity"
    correct: true
  - text: "8: the address of the first byte of the text"
    why: "That is the `String`'s own pointer. A `&String` points at the `String` value, wherever it is, and goes through it to reach the text."
  - text: "24: a copy of the pointer, length and capacity"
    why: "A copy of the three fields would be a second `String` sharing one buffer. A reference is a single address."
explain: "A reference to a sized value is one address, 8 bytes on a 64-bit machine. The printed addresses showed `r` holding `s1`'s address in the stack frame."
```

```quiz
id: mut-requirements
question: "`fn add_one(v: &mut Vec<i32>) { v.push(1); }`. What must the caller write?"
options:
  - text: "`let mut v = Vec::new();` and `add_one(&mut v);`"
    correct: true
  - text: "`let v = Vec::new();` and `add_one(&mut v);`"
    why: "Only a mutable variable can be borrowed mutably: E0596, \"cannot borrow `v` as mutable, as it is not declared as mutable\"."
  - text: "`let mut v = Vec::new();` and `add_one(&v);`"
    why: "A `&Vec<i32>` is not a `&mut Vec<i32>`. The call has to say `&mut`, so a reader of the call sees that `v` may change."
explain: "A change through a reference needs `mut` in three places: the variable, the borrow at the call, and the parameter's type."
```

```quiz
id: one-writer-rule
question: "Which of these, with `let mut s = String::new();`, compiles when every reference is used in a `println!` on the last line?"
options:
  - text: "`let a = &s; let b = &s;`"
    correct: true
  - text: "`let a = &mut s; let b = &mut s;`"
    why: "Two mutable references alive at once: E0499."
  - text: "`let a = &s; let b = &mut s;`"
    why: "A reader and a writer alive at once: E0502."
explain: "Any number of `&`, or exactly one `&mut`, for as long as they are used."
```

```quiz
id: push-and-first
question: "`let first = &v[0]; v.push(6); println!(\"{first}\");` is E0502. What could actually go wrong if Rust allowed it?"
options:
  - text: "The push might move the elements to a bigger buffer and free the old one, leaving `first` pointing at freed memory"
    correct: true
  - text: "`first` would see 6 instead of the first element"
    why: "The push adds 6 at the end; the first element keeps its value. What can change is *where* the elements are."
  - text: "Nothing; the rule is a style preference"
    why: "A `Vec` at full capacity reallocates on push, as the stack-and-heap lesson measured. A reference into the old buffer would dangle."
explain: "The checker cannot know the capacity, so it refuses any change to `v` while a reference into it is still to be used."
```

```quiz
id: assign-borrowed
question: "`let r = &x; x = 7; println!(\"{r}\");` with `let mut x = 3;`. Which error is it, and what is the smallest fix if `r` only needs the old number?"
options:
  - text: "E0506; write `let r = x;` so `r` holds a copy of 3"
    correct: true
  - text: "E0499; make `r` a `&mut`"
    why: "E0499 is two mutable borrows. This is an assignment to a borrowed variable, and a `&mut` would still be alive at the assignment."
  - text: "E0382; clone `x`"
    why: "Nothing moved. `x` is an integer, `Copy`, so a plain copy needs no `clone`."
explain: "E0506 is \"cannot assign to `x` because it is borrowed\". Copying the value removes the borrow."
```

```quiz
id: deref-plus
question: "`fn bump(n: &mut i32) { n += 1; }` does not compile. Why?"
options:
  - text: "`n` is a reference; `+=` must be applied to the `i32` it points to, `*n`"
    correct: true
  - text: "`n` is not declared `mut`"
    why: "The parameter does not need `mut`: it holds a mutable reference, and the change is made through it, to `*n`."
  - text: "Integers cannot be changed through references"
    why: "`*n += 1;` changes the caller's integer, as `bump` did in the lesson."
explain: "Method calls and `println!` follow references for you; operators such as `+=` and `==` do not."
```

```command
id: explain-e0502
question: Print rustc's full explanation of E0502, a mutable borrow while a shared borrow is alive.
accept: [rustc --explain E0502]
pattern: '^rustc --explain E0502$'
placeholder: rustc …
```

## Practice

```task
id: borrow-to-count
title: Count without taking
goal: |
  `~/lab/own/measure` passes `text` to `count_words` and then prints it, and fails with E0382. Change `count_words` to borrow its argument, with no `clone`, so that the program prints `'the quick brown fox' has 4 words`.
hints:
  - "`count_words(text)` moves the `String` into the function. A function that only reads its argument does not need to own it."
  - "Two places change: the parameter's type becomes a reference, and the call passes `&text`."
folder: /home/learner/lab/own/measure
setup: |
  @include shared/borrow.sh
checks:
  - name: cargo run prints the sentence and 4 words
    run: sy-run /home/learner/lab/own/measure
    expect: "'the quick brown fox' has 4 words"
  - name: count_words takes a reference
    run: 'grep -c -E "fn count_words\(text: &(String|str)\)" /home/learner/lab/own/measure/src/main.rs'
    match: '^[1-9]'
  - name: Nothing is cloned
    run: grep -c clone /home/learner/lab/own/measure/src/main.rs
    expect: "0"
solution: |
  cd /home/learner/lab/own/measure
  sed -i 's/count_words(text)/count_words(\&text)/; s/fn count_words(text: String)/fn count_words(text: \&String)/' src/main.rs
  cargo run
```

```task
id: change-through-mut
title: Change it through a reference
goal: |
  `~/lab/own/excite` calls `excite` twice to add an `!` each time, but `excite` gets a shared reference and cannot change the string (E0596). Make it print `hello!!`, still by calling `excite(…)` twice.
hints:
  - "The parameter must be a mutable reference, `&mut String`."
  - "Then the calls must pass `&mut s`, and only a variable declared `let mut` can be borrowed that way."
folder: /home/learner/lab/own/excite
setup: |
  @include shared/borrow.sh
checks:
  - name: cargo run prints hello!!
    run: sy-run /home/learner/lab/own/excite
    expect: hello!!
  - name: excite takes a &mut String
    run: "grep -c -F 'fn excite(s: &mut String)' /home/learner/lab/own/excite/src/main.rs"
    match: '^[1-9]'
  - name: main still calls excite twice
    run: grep -c 'excite(&mut s)' /home/learner/lab/own/excite/src/main.rs
    expect: "2"
solution: |
  cd /home/learner/lab/own/excite
  sed -i 's/fn excite(s: &String)/fn excite(s: \&mut String)/; s/let s = /let mut s = /; s/excite(&s)/excite(\&mut s)/' src/main.rs
  cargo run
```

```task
id: best-before-push
title: Keep the best score
goal: |
  `~/lab/own/scores` remembers the best score, pushes a new one, and prints both, but fails with E0502. Keep the `push` where it is and do not use `clone`: make it print `best before: 90, now 4 scores`.
hints:
  - "`best` is a reference into `scores`, and `push` may move every element to a new buffer while `best` still points into the old one."
  - "`best` only needs the number, and an `i32` is `Copy`."
folder: /home/learner/lab/own/scores
setup: |
  @include shared/borrow.sh
checks:
  - name: cargo run prints best before 90, now 4 scores
    run: sy-run /home/learner/lab/own/scores
    expect: "best before: 90, now 4 scores"
  - name: Nothing is cloned
    run: grep -c clone /home/learner/lab/own/scores/src/main.rs
    expect: "0"
solution: |
  cd /home/learner/lab/own/scores
  sed -i 's/let best = &scores\[2\];/let best = scores[2];/' src/main.rs
  cargo run
```

```task
id: one-writer-at-a-time
title: One writer at a time
goal: |
  `~/lab/own/tally` adds 10 through one mutable reference and 5 through another, and fails with E0499. Keep both `&mut total` borrows and both additions, and reorder the lines so that it prints `total 15`.
hints:
  - "Read the third label of the error: where is the first borrow used later?"
  - "A mutable reference is alive from where it is made to where it is last used. Finish with `first` before `second` is made."
folder: /home/learner/lab/own/tally
setup: |
  @include shared/borrow.sh
checks:
  - name: cargo run prints total 15
    run: sy-run /home/learner/lab/own/tally
    expect: total 15
  - name: Both mutable borrows are still there
    run: grep -c -F '&mut total' /home/learner/lab/own/tally/src/main.rs
    expect: "2"
solution: |
  cd /home/learner/lab/own/tally
  cat > src/main.rs <<'RS'
  fn main() {
      let mut total = 0;
      let first = &mut total;
      *first += 10;
      let second = &mut total;
      *second += 5;
      println!("total {total}");
  }
  RS
  cargo run
```
