---
id: dangling-references
title: Dangling references
summary: "A reference must never outlive the value it points to. Try to return a reference to a local, store a reference to a value that ends first, and borrow from a temporary, and read the three refusals: E0106 and E0515, E0597, and E0716. Each one is fixed the same way, by giving the value an owner that lives long enough."
minutes: 30
objectives:
  - Explain what a dangling reference is, and why rustc refuses every one at compile time
  - Read E0106 and E0515, and return an owned value instead of a reference to a local
  - Read E0597, and make the value outlive its reference or store the value itself
  - Read E0716, and keep a temporary alive with a `let`
sources:
  - title: The Rust Programming Language, References and Borrowing, Dangling References
    url: https://doc.rust-lang.org/book/ch04-02-references-and-borrowing.html#dangling-references
  - title: The Rust Programming Language, Validating References with Lifetimes
    url: https://doc.rust-lang.org/book/ch10-03-lifetime-syntax.html
  - title: Error code E0515
    url: https://doc.rust-lang.org/error_codes/E0515.html
  - title: Error code E0597
    url: https://doc.rust-lang.org/error_codes/E0597.html
  - title: Error code E0716
    url: https://doc.rust-lang.org/error_codes/E0716.html
resources:
  - title: The Rust Reference, Temporary lifetime extension
    url: https://doc.rust-lang.org/reference/destructors.html#temporary-lifetime-extension
    kind: reference
    note: When a temporary borrowed in a `let` lives to the end of the block instead of the end of the statement.
  - title: Error code E0106
    url: https://doc.rust-lang.org/error_codes/E0106.html
    kind: reference
    note: A reference in a signature with nothing to borrow from, and how lifetime parameters name one.
---

## A reference to nothing

The Book: "In languages with pointers, it’s easy to erroneously create a *dangling pointer*—a pointer that references a location in memory that may have been given to someone else—by freeing some memory while preserving a pointer to that memory." The program may read the freed memory, or the memory may already hold something else, or the allocator's own bookkeeping. Rust promises the opposite: "If you have a reference to some data, the compiler will ensure that the data will not go out of scope before the reference to the data does."

This lesson tries three ways to break that promise. Each is refused, with its own error code, and each has the same kind of fix.

## Returning a reference to a local

The Book's `dangle` makes a `String` and returns a reference to it:

```console runnable
$ cat src/main.rs
fn main() {
    let reference_to_nothing = dangle();
}

fn dangle() -> &String {
    let s = String::from("hello");

    &s
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0106]: missing lifetime specifier
 --> src/main.rs:5:16
  |
5 | fn dangle() -> &String {
  |                ^ expected named lifetime parameter
  |
  = help: this function's return type contains a borrowed value, but there is no value for it to be borrowed from
help: consider using the `'static` lifetime, but this is uncommon unless you're returning a borrowed value from a `const` or a `static`
  |
5 | fn dangle() -> &'static String {
  |                 +++++++
help: instead, you are more likely to want to return an owned value
  |
5 - fn dangle() -> &String {
5 + fn dangle() -> String {
  |

For more information about this error, try `rustc --explain E0106`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

[E0106](https://doc.rust-lang.org/error_codes/E0106.html) is about the signature alone; rustc has not looked at the body yet. A returned reference must borrow from something that exists before the call, and `dangle` takes no parameters, so "there is no value for it to be borrowed from". The "lifetime" words in the message belong to [[lifetimes]]; the first help line is the part to read now.

The first suggestion, `'static`, means a reference that is valid for the whole run of the program. Take it, and the body is checked, and fails:

```console runnable
$ cat src/main.rs
fn main() {
    let reference_to_nothing = dangle();
    println!("{reference_to_nothing}");
}

fn dangle() -> &'static String {
    let s = String::from("hello");

    &s
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0515]: cannot return reference to local variable `s`
 --> src/main.rs:9:5
  |
9 |     &s
  |     ^^ returns a reference to data owned by the current function

For more information about this error, try `rustc --explain E0515`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

[E0515](https://doc.rust-lang.org/error_codes/E0515.html) is the dangling reference itself. The Book: "Because `s` is created inside `dangle`, when the code of `dangle` is finished, `s` will be deallocated. But we tried to return a reference to it. That means this reference would be pointing to an invalid `String`." `s` is dropped as `dangle` returns, its buffer is given back, and `main` would hold the address of a `String` in a stack frame that no longer exists.

The second suggestion is the fix: return the `String` itself.

```console runnable
$ cat src/main.rs
fn main() {
    let s = no_dangle();
    println!("{s}");
}

fn no_dangle() -> String {
    let s = String::from("hello");

    s
}
$ cargo run -q
hello
```

"Ownership is moved out, and nothing is deallocated." Returning a `String` copies its 24 bytes to the caller; the text on the heap stays where it is, with a new owner.

E0515 also catches a reference that is hidden inside a returned value. `as_str()` gives a `&str`, a reference to a `String`'s text (the next lesson covers `&str`), and `format!` works like `println!` but returns the text as a new `String`:

```console runnable
$ cat src/main.rs
fn main() {
    println!("{}", label(42));
}

fn label(id: u32) -> &'static str {
    let text = format!("item-{id}");
    text.as_str()
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0515]: cannot return value referencing local variable `text`
 --> src/main.rs:7:5
  |
7 |     text.as_str()
  |     ----^^^^^^^^^
  |     |
  |     returns a value referencing data owned by the current function
  |     `text` is borrowed here

For more information about this error, try `rustc --explain E0515`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

Same fix: return `String`, and return `text`.

Two kinds of returned reference are fine, because what they point to outlives the call. A reference into something the caller lent:

```console runnable
$ cat src/main.rs
fn main() {
    let names = vec![String::from("Ada"), String::from("Grace")];
    let first = first_name(&names);
    println!("first is {first}");
}

fn first_name(names: &Vec<String>) -> &String {
    &names[0]
}
$ cargo run -q
first is Ada
```

`names` belongs to `main`, so the returned reference into it is valid as long as `main` keeps `names`, which the borrow checker tracks as in the last lesson. And a reference to a string literal:

```console runnable
$ cat src/main.rs
fn main() {
    let n = default_name();
    println!("{n} at {:p}", n.as_ptr());
}

fn default_name() -> &'static str {
    "nobody"
}
$ cargo run -q
nobody at 0xaaaac9e596a0
```

A literal's bytes are in the program file, as the first lesson of this module showed, and they stay there for the whole run. The Book: "All string literals have the `'static` lifetime." That is what `'static` is for. A `String` made while the program runs never qualifies.

## A value that ends too soon

The second way: a reference stored somewhere that outlives the value. The Book's example puts a reference to an inner block's variable into an outer one:

```console runnable
$ cat src/main.rs
fn main() {
    let r;

    {
        let x = 5;
        r = &x;
    }

    println!("r: {r}");
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0597]: `x` does not live long enough
 --> src/main.rs:6:13
  |
5 |         let x = 5;
  |             - binding `x` declared here
6 |         r = &x;
  |             ^^ borrowed value does not live long enough
7 |     }
  |     - `x` dropped here while still borrowed
8 |
9 |     println!("r: {r}");
  |                   - borrow later used here

For more information about this error, try `rustc --explain E0597`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

`let r;` declares `r` without a value; Rust will not let it be read before one is assigned. [E0597](https://doc.rust-lang.org/error_codes/E0597.html) has four labels this time: where `x` is declared, where it is borrowed, where it is **dropped** (the inner block's `}`), and where the borrow is used after that. The Book: "If Rust allowed this code to work, `r` would be referencing memory that was deallocated when `x` went out of scope."

The same mistake with a collection is more common: references to values made inside a loop or a block, pushed onto a `Vec` that outlives them:

```console runnable
$ cat src/main.rs
fn main() {
    let mut names: Vec<&String> = Vec::new();
    {
        let n = String::from("Ada");
        names.push(&n);
    }
    println!("{names:?}");
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0597]: `n` does not live long enough
 --> src/main.rs:5:20
  |
2 |     let mut names: Vec<&String> = Vec::new();
  |         --------- variable `names` declared here
3 |     {
4 |         let n = String::from("Ada");
  |             - binding `n` declared here
5 |         names.push(&n);
  |                    ^^ borrowed value does not live long enough
6 |     }
  |     - `n` dropped here while still borrowed
7 |     println!("{names:?}");
  |                ----- borrow later used here
  |
  = note: `names` is a collection that stores borrowed references, but `n` does not live long enough to be stored in it
  = help: buffer reuse with borrowed references requires unsafe code or restructuring

For more information about this error, try `rustc --explain E0597`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

The note says it: `Vec<&String>` stores borrowed references, and `n` ends at line 6. Two fixes: declare `n` before `names`, in the outer block, so it lives longer; or, when the vector should keep the names, let it own them. A `Vec<String>` takes each `String` by move, and the value lives as long as the vector:

```console runnable
$ cat src/main.rs
fn main() {
    let mut names: Vec<String> = Vec::new();
    {
        let n = String::from("Ada");
        names.push(n);
    }
    println!("{names:?}");
}
$ cargo run -q
["Ada"]
```

`names.push(n)` moved `n` into the vector. At the inner `}` there is nothing left in `n` to drop.

## Borrowing from a temporary

The third way is the hardest to see, because no variable is involved. A value that is made in an expression and never given a name is a **temporary**, and it is dropped at the end of the statement:

```console runnable
$ cat src/main.rs
fn main() {
    let id = 42;
    let label = format!("item-{id}").as_str();
    println!("{label}");
}
$ cargo build
   Compiling ownership v0.1.0 (/home/learner/lab/ownership)
error[E0716]: temporary value dropped while borrowed
 --> src/main.rs:3:17
  |
3 |     let label = format!("item-{id}").as_str();
  |                 ^^^^^^^^^^^^^^^^^^^^         - temporary value is freed at the end of this statement
  |                 |
  |                 creates a temporary value which is freed while still in use
4 |     println!("{label}");
  |                ----- borrow later used here
  |
  = note: consider using a `let` binding to create a longer lived value

For more information about this error, try `rustc --explain E0716`.
error: could not compile `ownership` (bin "ownership") due to 1 previous error
```

`format!` makes a `String`, `as_str()` borrows its text, and `label` keeps the borrow. But the `String` itself has no owner: it is freed at the `;`, and `label` would point into freed memory. [E0716](https://doc.rust-lang.org/error_codes/E0716.html)'s note is the fix: a `let` that owns the `String` (`let label = format!("item-{id}");`), so it lives to the end of the block.

There is one case where Rust keeps a temporary alive for you: `let x = &temporary;` with the `&` directly on the temporary.

```console runnable
$ cat src/main.rs
fn main() {
    let id = 42;
    let label = &format!("item-{id}");
    println!("{label}");
}
$ cargo run -q
item-42
```

The Reference calls this *temporary lifetime extension*: "The temporary scopes for expressions in `let` statements are sometimes extended to the scope of the block containing the `let` statement." A method call such as `.as_str()` on the temporary does not qualify, which is why the first version failed. When in doubt, give the value its own `let`.

## One fix for all three

| Error | What would dangle | Fix |
| --- | --- | --- |
| E0106, E0515 | A reference to a function's local, returned from it | Return the owned value |
| E0597 | A reference stored past the end of its value's scope | Make the value live longer, or store the value itself |
| E0716 | A reference into a temporary | Give the temporary an owner with `let` |

Every fix gives the value an owner that lives at least as long as anything that refers to it. That is the second rule of references from the last lesson, "References must always be valid", and the borrow checker proves it before the program runs.

## Check yourself

```quiz
id: what-dangles
question: "What is a dangling reference?"
options:
  - text: "A reference to memory that has been freed, or given to something else, while the reference is still in use"
    correct: true
  - text: "A reference that is never used"
    why: "That is only an unused variable, a warning. A dangling reference is one that would be used after its value is gone."
  - text: "A `&mut` reference alive at the same time as a `&` reference"
    why: "That is E0502, a conflict between two valid borrows. A dangling reference points to a value that no longer exists."
explain: "Rust refuses every program in which a reference could outlive its value: E0515, E0597 and E0716 are three ways of trying."
```

```quiz
id: e0106-meaning
question: "`fn make() -> &String { … }` fails with E0106 before rustc looks at the body. Why?"
options:
  - text: "The function has no reference parameters, so the returned reference has nothing to borrow from"
    correct: true
  - text: "Functions cannot return references"
    why: "`fn first_name(names: &Vec<String>) -> &String` returns a reference into its argument, and compiles."
  - text: "`&String` should be written `&str`"
    why: "`-> &str` has the same problem: with no parameter to borrow from, only `'static` data could be returned."
explain: "A returned reference must point into something that outlives the call: an argument, or `'static` data such as a literal. Otherwise return an owned value."
```

```quiz
id: vec-of-refs
question: "In a loop, `let entry = name.to_uppercase(); list.push(&entry);` fails with E0597. `list` is used after the loop. What is the usual fix?"
options:
  - text: "Make `list` a `Vec<String>` and push `entry` itself"
    correct: true
  - text: "Declare `entry` with `let mut`"
    why: "Mutability is not the problem. `entry` is dropped at the end of each pass, while `list` still holds a reference to it."
  - text: "Push `&entry.clone()`"
    why: "That is a reference to a temporary clone, which is dropped at the end of the statement: still a dangling reference (E0716)."
explain: "A collection that outlives the values should own them. Each `String` moves into the `Vec` and lives as long as it."
```

```quiz
id: temp-extension
question: "Which of these compiles and prints `item-42`, with `let id = 42;` before it and `println!(\"{label}\");` after?"
options:
  - text: "`let label = &format!(\"item-{id}\");`"
    correct: true
  - text: "`let label = format!(\"item-{id}\").as_str();`"
    why: "The `String` is a temporary dropped at the `;`, and `as_str()` borrows from it: E0716."
  - text: "Both"
    why: "Temporary lifetime extension applies to `&` on the temporary in a `let`, not to a method call on it."
explain: "`let label = format!(\"item-{id}\");` is simpler still: then `label` owns the `String`."
```

```quiz
id: static-literal
question: "Why may `fn default_name() -> &'static str { \"nobody\" }` return a reference when `dangle` may not?"
options:
  - text: "A string literal's bytes are part of the program file and stay valid for the whole run"
    correct: true
  - text: "`&str` references are always `'static`"
    why: "A `&str` can point into a `String`, which ends when its owner does. `as_str()` on a local `String` was E0515."
  - text: "Small strings are copied to the caller"
    why: "A reference is returned: an address and a length. What it points to is in the program's own data."
explain: "`'static` means valid until the program ends. Literals are; values made at run time are not."
```

```quiz
id: temporary-lifetime-extension
question: "`let label = format!(\"item-{id}\").as_str();` is E0716, and `let label = &format!(\"item-{id}\");` compiles. Why?"
options:
  - text: "A `&` directly on a temporary in a `let` extends it to the end of the block — temporary lifetime extension — and a method call on the temporary does not qualify"
    correct: true
  - text: "`as_str` returns a reference and `&` returns a value, so nothing is borrowed in the second form"
    correct: false
  - text: "The second form copies the text into `label`"
    correct: false
  - text: "`format!` returns a `&'static str` when its result is borrowed directly"
    correct: false
explain: "The extension is narrow and easy to be wrong about. When in doubt, give the value its own `let` and let the block own it."
```

```command
id: explain-e0597
question: Print rustc's full explanation of E0597, a borrowed value that does not live long enough.
accept: [rustc --explain E0597]
pattern: '^rustc --explain E0597$'
placeholder: rustc …
```

## Practice

```task
id: return-the-greeting
title: Return the greeting
goal: |
  `~/lab/own/greet` builds a greeting inside `greeting` and returns a reference to it, and fails with E0515. Change `greeting` so that the program prints `Hello, Ada!`.
hints:
  - "`text` belongs to `greeting` and is dropped when it returns. The caller would hold a reference to a dropped `String`."
  - "Return the `String` itself: change the return type, and return `text` without `&`."
folder: /home/learner/lab/own/greet
setup: |
  @include shared/dangle.sh
checks:
  - name: cargo run prints Hello, Ada!
    run: sy-run /home/learner/lab/own/greet
    expect: Hello, Ada!
  - name: greeting returns an owned String
    run: grep -c -E 'fn greeting\(name. &str\) -> String' /home/learner/lab/own/greet/src/main.rs
    match: '^[1-9]'
solution: |
  cd /home/learner/lab/own/greet
  sed -i 's/-> &String {/-> String {/; s/^    &text$/    text/' src/main.rs
  cargo run
```

```task
id: own-the-roster
title: Own the roster
goal: |
  `~/lab/own/roster` collects names in capitals into `roster`, and fails with E0597: each `entry` is dropped at the end of its pass, while `roster` keeps a reference to it. Make the roster own its names, without `clone`, so that it prints `["ADA", "GRACE", "BARBARA"]`.
hints:
  - "`Vec<&String>` holds references. Which type holds the `String`s themselves?"
  - "Then push `entry`, not `&entry`: the `String` moves into the vector."
folder: /home/learner/lab/own/roster
setup: |
  @include shared/dangle.sh
checks:
  - name: cargo run prints the three names in capitals
    run: sy-run /home/learner/lab/own/roster
    expect: '["ADA", "GRACE", "BARBARA"]'
  - name: roster is a Vec<String>
    run: grep -c -F 'Vec<String>' /home/learner/lab/own/roster/src/main.rs
    match: '^[1-9]'
  - name: Nothing is cloned
    run: grep -c clone /home/learner/lab/own/roster/src/main.rs
    expect: "0"
solution: |
  cd /home/learner/lab/own/roster
  sed -i 's/Vec<&String>/Vec<String>/; s/roster.push(&entry);/roster.push(entry);/' src/main.rs
  cargo run
```

```task
id: keep-the-label
title: Keep the label
goal: |
  `~/lab/own/label` formats a label and borrows its text in one statement, and fails with E0716. Make it print `label item-42, 7 bytes`.
hints:
  - "`format!(…)` makes a `String` that no variable owns, so it is dropped at the end of the `let`, and `as_str()` borrowed from it."
  - "Let a variable own the `String`. `println!` and `.len()` work on a `String` as they do on a `&str`."
folder: /home/learner/lab/own/label
setup: |
  @include shared/dangle.sh
checks:
  - name: cargo run prints label item-42, 7 bytes
    run: sy-run /home/learner/lab/own/label
    expect: label item-42, 7 bytes
solution: |
  cd /home/learner/lab/own/label
  sed -i 's/let label = format!("item-{id}").as_str();/let label = format!("item-{id}");/' src/main.rs
  cargo run
```
