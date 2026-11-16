---
id: reusing-a-name
title: Reusing a name
summary: "A second `let` with a name that already exists makes a new variable that hides the old one. This is called shadowing. It is not the same as changing a `mut` variable: shadowing can change the type, and a shadow made inside a block ends at the block's closing bracket."
minutes: 30
objectives:
  - Shadow a variable with a second `let`, and say what happens to the first one
  - Tell shadowing from changing a mutable variable, and pick the one that fits
  - Say where a variable made inside a block can be used
sources:
  - title: The Rust Programming Language, Shadowing
    url: https://doc.rust-lang.org/book/ch03-01-variables-and-mutability.html#shadowing
  - title: Rust by Example, Scope and Shadowing
    url: https://doc.rust-lang.org/rust-by-example/variable_bindings/scope.html
  - title: Rust by Example, Freezing
    url: https://doc.rust-lang.org/rust-by-example/variable_bindings/freeze.html
resources:
  - title: The Rust Reference, Scopes
    url: https://doc.rust-lang.org/reference/names/scopes.html
    kind: reference
    note: The exact rules for where a name can be used, including what shadowing does, for when you want the whole story.
  - title: The let keyword
    url: https://doc.rust-lang.org/std/keyword.let.html
    kind: reference
    note: The standard library's page on `let`, with a short example of shadowing.
---

A shop's price for a lamp starts at 80. Delivery adds 15, and a discount takes off 10. At every step it is still
"the price", but a different number each time, and once you know the next one you never need the one before. Rust
lets you give each step the same name, without making the variable mutable.

## A new variable with an old name

When you write `let` with a name that already exists, Rust makes a brand new variable with that name. The old one
is still there, but it is hidden behind the new one: every later use of the name finds the new box. This is called
**shadowing**: the new variable stands in front of the old one and puts it in its shadow.

```text
let price = 80;          let price = price + 15;

 price                    price (hidden)          price
+-------+                +-------+               +-------+
|  80   |                |  80   |  --- + 15 --> |  95   |
+-------+                +-------+               +-------+
```

On the right of `=`, the name still means the old box, since the new one does not exist until the line is done. So
`let price = price + 15;` reads the 80, adds 15, and puts 95 in a new box that takes the name from then on.

Make a project for this lesson's examples:

```sh runnable
mkdir -p ~/lab/variables-and-state
cd ~/lab/variables-and-state
cargo new shadowing
cd shadowing
```

The lamp's price, step by step:

```rust
fn main() {
    let price = 80;
    println!("Shelf price: {price}");
    let price = price + 15;
    println!("With delivery: {price}");
    let price = price - 10;
    println!("With the discount: {price}");
}
```

```console
$ cargo run
   Compiling shadowing v0.1.0 (/home/learner/lab/variables-and-state/shadowing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/shadowing`
Shelf price: 80
With delivery: 95
With the discount: 85
```

There is no `mut` anywhere, and no error: none of the three variables ever changes. Each `let` makes a new one, and
each `println!` prints whichever `price` is newest at that line.

## Shadowing is not changing

The two ways can print the same numbers, but they do different things:

| | Changing a `mut` variable | Shadowing |
| --- | --- | --- |
| How it looks | `let mut fare = 40;` then `fare = fare + 12;` | `let fare = 40;` then `let fare = fare + 12;` |
| What happens | one box, whose value is replaced | a new box each time, with the same label |
| The type | must stay the same | can be different |
| Afterwards | the variable can go on changing | the new variable is immutable, unless you write `let mut` |

The `let` is what tells them apart. With `let`, a line makes a new variable; without it, a line changes one that
exists, and that one must be `mut`.

## Changing the type

Because shadowing makes a new variable, the new one can have a different type. Say a program is given an indent as
the spaces themselves, and needs it as a number:

```rust
fn main() {
    let indent = "    ";
    let indent = indent.len();
    println!("The indent is {indent} spaces");
}
```

```console
$ cargo run
   Compiling shadowing v0.1.0 (/home/learner/lab/variables-and-state/shadowing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/shadowing`
The indent is 4 spaces
```

- The first `indent` is text: four spaces between quotes.
- `indent.len()` uses **`.len()`**, which asks that text for its length, the number of characters in it. It is a
  method, like `.is_uppercase()` in [[values-and-types]]: a dot after a value, then a name and round brackets, asks
  the value a question. You will meet many more for text in [[text]], along with a catch about letters that are not
  plain English ones.
- The answer, 4, is a **`usize`**, a whole-number type Rust uses for sizes and counts. It goes into a new `indent`.

Both variables are the same idea, "the indent", in two forms. Shadowing lets the program keep one good name instead
of inventing `indent_text` and `indent_count`. Try the same thing with `mut` and the compiler stops you:

```rust
fn main() {
    let mut indent = "    ";
    indent = indent.len();
    println!("The indent is {indent} spaces");
}
```

```console
$ cargo run
   Compiling shadowing v0.1.0 (/home/learner/lab/variables-and-state/shadowing)
error[E0308]: mismatched types
 --> src/main.rs:3:14
  |
2 |     let mut indent = "    ";
  |                      ------ expected due to this value
3 |     indent = indent.len();
  |              ^^^^^^^^^^^^ expected `&str`, found `usize`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `shadowing` (bin "shadowing") due to 1 previous error
```

**`&str`** is Rust's name for the type of text written in quotes. A `mut` variable keeps its type, so the box that holds
text cannot be given a number. The fix is the `let` version above.

## Shadowing inside a block

A pair of curly brackets around some lines makes a **block**. You have used one all along: the body of `main` is a
block. You can also put a block inside `main`, and a variable made in it exists only until the block's closing
bracket. That stretch, from the `let` to the `}`, is the variable's **scope**.

A shadow made in a block ends with the block, and the name means the outer variable again:

```rust
fn main() {
    let temperature = 21;
    println!("In the kitchen: {temperature}");
    {
        let temperature = 4;
        println!("In the fridge: {temperature}");
    }
    println!("Back in the kitchen: {temperature}");
}
```

```console
$ cargo run
   Compiling shadowing v0.1.0 (/home/learner/lab/variables-and-state/shadowing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/shadowing`
In the kitchen: 21
In the fridge: 4
Back in the kitchen: 21
```

```text
 main's block
 +-------------------------------------------+
 |  temperature: 21                          |
 |                                           |
 |    inner block                            |
 |   +-----------------------------------+   |
 |   |  temperature: 4                   |   |
 |   |  (hides the 21 until this })      |   |
 |   +-----------------------------------+   |
 |                                           |
 |  temperature: 21 again                    |
 +-------------------------------------------+
```

The 4 never replaced the 21: it was a second variable, and the first was waiting behind it. A name made only in the
inner block is gone after its `}`:

```rust
fn main() {
    {
        let fridge = 4;
        println!("In the fridge: {fridge}");
    }
    println!("Still {fridge}");
}
```

```console
$ cargo run
   Compiling shadowing v0.1.0 (/home/learner/lab/variables-and-state/shadowing)
error[E0425]: cannot find value `fridge` in this scope
 --> src/main.rs:6:22
  |
6 |     println!("Still {fridge}");
  |                      ^^^^^^
  |
help: the binding `fridge` is available in a different scope in the same function
 --> src/main.rs:3:13
  |
3 |         let fridge = 4;
  |             ^^^^^^

For more information about this error, try `rustc --explain E0425`.
error: could not compile `shadowing` (bin "shadowing") due to 1 previous error
```

The help says it well: `fridge` exists, but in a different scope, the inner block, and line 6 is outside it.
Scope comes back in [[functions]], where every function has its own.

## Freezing a value

Shadowing has one more use. A value is sometimes built up with a few changes, and should never change after that.
Shadow it with itself, without `mut`:

```rust
fn main() {
    let mut total = 0;
    total += 12;
    total += 30;
    let total = total;
    println!("Total: {total}");
}
```

```console
$ cargo run
   Compiling shadowing v0.1.0 (/home/learner/lab/variables-and-state/shadowing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/shadowing`
Total: 42
```

`let total = total;` makes a new, immutable `total` holding 42. From that line on the total is **frozen**: any line
that tries to change it is an error.

```rust
fn main() {
    let mut total = 0;
    total += 12;
    total += 30;
    let total = total;
    println!("Total: {total}");
    total += 1;
    println!("Total: {total}");
}
```

```console
$ cargo run
   Compiling shadowing v0.1.0 (/home/learner/lab/variables-and-state/shadowing)
error[E0384]: cannot assign twice to immutable variable `total`
 --> src/main.rs:7:5
  |
5 |     let total = total;
  |         ----- first assignment to `total`
6 |     println!("Total: {total}");
7 |     total += 1;
  |     ^^^^^^^^^^ cannot assign twice to immutable variable
  |
help: consider making this binding mutable
  |
5 |     let mut total = total;
  |         +++

For more information about this error, try `rustc --explain E0384`.
error: could not compile `shadowing` (bin "shadowing") due to 1 previous error
```

The error points at line 5, the frozen copy, not line 2. Here the help is not what you want: the whole point of
line 5 was to stop changes. Take out line 7 instead.

## Which one to use

- Use `mut` for one thing that changes over time and that you keep watching: a balance, a counter, the free seats.
- Use shadowing when a value goes through steps and only the last one matters, when it changes form (text to a
  number), or to freeze a value once it is ready.
- When the new value means something different, give it a new name. `let name = name.len();` would be a bad
  shadow: a length is not a name, so call it `name_length`.

## A value nobody used

If you shadow a variable before any line reads it, the first one was useless, and the compiler says so:

```rust
fn main() {
    let price = 80;
    let price = 95;
    println!("Price: {price}");
}
```

```console
$ cargo run
   Compiling shadowing v0.1.0 (/home/learner/lab/variables-and-state/shadowing)
warning: unused variable: `price`
 --> src/main.rs:2:9
  |
2 |     let price = 80;
  |         ^^^^^ help: if this is intentional, prefix it with an underscore: `_price`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: `shadowing` (bin "shadowing") generated 1 warning (run `cargo fix --bin "shadowing" -p shadowing` to apply 1 suggestion)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/shadowing`
Price: 95
```

The warning points at line 2: that `price` is a separate variable, and nothing ever read it.

## Check yourself

Trace each program by hand. Every `let` makes a new box; a block's boxes disappear at its `}`.

```rust
fn main() {
    let guests = 5;
    let guests = guests + 1;
    {
        let guests = guests * 2;
        println!("{guests}");
    }
    println!("{guests}");
}
```

```quiz
id: predict-book-shadow
question: What does the program above print?
options:
  - text: "`12`, then `6` on the next line"
    correct: true
  - text: "`12`, then `12` on the next line"
    why: "The `guests` that is 12 was made inside the block, and it is gone after the `}`. The outer `guests` is still 6."
  - text: "`10`, then `5` on the next line"
    why: "Line 3 makes a new `guests` of 5 + 1, which is 6, before the block doubles it."
  - text: It does not build, because `guests` is made three times
    why: Making a new variable with a name that exists is allowed; that is shadowing.
explain: "5, then 6, then 12 inside the block. After the block, the 6 is the newest `guests` again."
```

```rust
fn main() {
    let level = 2;
    let level = level * 10;
    let mut level = level + 1;
    level += 4;
    println!("{level}");
}
```

```quiz
id: predict-shadow-then-mut
question: What does the program above print?
options:
  - text: "`25`"
    correct: true
  - text: "`21`"
    why: "The third `level` is `let mut`, so `level += 4` is allowed and changes it to 25."
  - text: "`6`"
    why: "Each `let` uses the newest `level`: 2, then 20, then 21."
  - text: "It does not build: `level` is immutable"
    why: "The newest `level` was made with `let mut`, so it can change."
explain: "A shadow can be `let mut`. 2 times 10 is 20, plus 1 is 21, plus 4 is 25."
```

```rust
fn main() {
    let mut cups = 1;
    {
        cups += 2;
        let cups = 10;
        println!("{cups}");
    }
    println!("{cups}");
}
```

```quiz
id: predict-block-change-vs-shadow
question: What does the program above print?
options:
  - text: "`10`, then `3` on the next line"
    correct: true
  - text: "`10`, then `1` on the next line"
    why: "`cups += 2;` has no `let`: it changes the outer `cups`, from 1 to 3, and that change stays."
  - text: "`10`, then `10` on the next line"
    why: "`let cups = 10;` makes a new variable inside the block, and it is gone after the `}`."
  - text: "`3`, then `3` on the next line"
    why: "By the first `println!`, the inner `cups`, 10, hides the outer one."
explain: "Inside the block, line 4 changes the outer variable and line 5 makes an inner one. Only the change survives the `}`."
```

```quiz
id: shadow-can-change-type
question: What can shadowing do that changing a `mut` variable cannot?
options:
  - text: Give the name a value of another type
    correct: true
  - text: Change a variable that was made without `mut`
    why: Shadowing never changes the old variable. It makes a new one, and the old one keeps its value behind it.
  - text: Keep the new value after the end of the block it was made in
    why: The opposite. A shadow made in a block ends at its `}`.
explain: "`let indent = indent.len();` turns text into a number under the same name. With `mut`, that is error E0308."
```

```quiz
id: let-or-not
question: "`fare` was made with `let fare = 40;`. Which line builds, and makes `fare` 52 for the lines after it?"
options:
  - text: "`let fare = fare + 12;`"
    correct: true
  - text: "`fare = fare + 12;`"
    why: "Without `let`, this changes the existing `fare`, which is immutable: error E0384."
  - text: "`fare += 12;`"
    why: "`+=` changes the existing variable too, so it needs `let mut fare`."
explain: "Only a new `let` makes a new variable. Without `let`, a line changes the old one, which must be `mut`."
```

## Practice

```task
id: fix-password-length
title: From text to a number
goal: |
  `~/lab/variables-and-state/password_length` should say how long a password is, but it does not build. Fix it with shadowing, so that the program has no `mut` left and prints, with no warnings:

  ```text
  Your password is 15 characters long
  ```
hints:
  - "The error is E0308: the `mut` variable holds text, and `.len()` gives a number."
  - "Make the second line a new variable with `let`, and take the `mut` off the first."
folder: /home/learner/lab/variables-and-state/password_length
setup: |
  @include shared/reusing.sh
checks:
  - name: The program prints the password's length
    run: sy-run /home/learner/lab/variables-and-state/password_length
    expect: Your password is 15 characters long
  - name: src/main.rs has no mut
    run: grep -c -w mut /home/learner/lab/variables-and-state/password_length/src/main.rs
    expect: "0"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/variables-and-state/password_length
    expect: no warnings
solution: |
  cd /home/learner/lab/variables-and-state/password_length
  cat > src/main.rs <<'RS'
  fn main() {
      let password = "tulip-garden-42";
      let password = password.len();
      println!("Your password is {password} characters long");
  }
  RS
  cargo run
```

```task
id: fare-without-mut
title: A fare in steps, without mut
goal: |
  `~/lab/variables-and-state/train_fare` works out a train fare with one `mut` variable. Rewrite it with shadowing: no `mut`, no `+=` or `-=`, and every new value of `fare` made by its own `let fare = ...` line, three in all. It must still print, with no warnings:

  ```text
  Base fare: 40
  With a seat reservation: 52
  With a rail card: 44
  ```
hints:
  - "`fare += 12;` becomes `let fare = fare + 12;`."
  - "Each `let fare` uses the newest `fare` on its right side, then hides it."
folder: /home/learner/lab/variables-and-state/train_fare
setup: |
  @include shared/reusing.sh
checks:
  - name: The program prints the fare at each step
    run: sy-run /home/learner/lab/variables-and-state/train_fare
    expect: |-
      Base fare: 40
      With a seat reservation: 52
      With a rail card: 44
  - name: src/main.rs has no mut, and three let fare lines
    run: |
      grep -c -w mut /home/learner/lab/variables-and-state/train_fare/src/main.rs
      grep -c -E '^[[:space:]]*let fare[[:space:]]*=' /home/learner/lab/variables-and-state/train_fare/src/main.rs
    expect: |-
      0
      3
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/variables-and-state/train_fare
    expect: no warnings
solution: |
  cd /home/learner/lab/variables-and-state/train_fare
  cat > src/main.rs <<'RS'
  fn main() {
      let fare = 40;
      println!("Base fare: {fare}");
      let fare = fare + 12;
      println!("With a seat reservation: {fare}");
      let fare = fare - 8;
      println!("With a rail card: {fare}");
  }
  RS
  cargo run
```

## Mistakes to watch for

```mistakes
- **Leaving out `let` when you meant to shadow.** `price = price + 15;` on an immutable `price` is ``error[E0384]: cannot assign twice to immutable variable `price` ``. Add `let` to make a new variable, or `mut` on the first line to change the old one; decide which you mean.
- **Using `mut` to change the type.** `indent = indent.len();` on a `let mut indent = "    ";` is `error[E0308]: mismatched types`, ``expected `&str`, found `usize` ``. A `mut` variable keeps its type; shadow it with `let` instead.
- **Expecting a block's shadow to last.** A `let` inside `{ }` ends at the `}`, and the outer value comes back. There is no error, just a different number than you expected, so trace it.
- **Using a block's variable after the block.** ``error[E0425]: cannot find value `fridge` in this scope``, with ``help: the binding `fridge` is available in a different scope in the same function``. Make the variable before the block if the lines after it need it.
- **Shadowing a value before anything reads it.** ``warning: unused variable: `price` `` on the first `let`. Delete it, or use it before the second `let`.
- **Changing a frozen value.** After `let total = total;`, `total += 1;` is E0384 again. That is the point of freezing; move the change above the freezing line if it belongs in the total.
```

## Words from this lesson

- **shadowing**: making a new variable with a name that already exists, which hides the old one from then on.
- **block**: lines between a pair of curly brackets `{ }`; the body of `main` is one.
- **scope**: where a variable can be used, from its `let` to the `}` that closes its block.
- **freezing**: shadowing a `mut` variable with itself, `let total = total;`, so it cannot change again.
- **`.len()`**: a method that asks a piece of plain English text how many characters it has, as a `usize`.
- **`usize`**: a whole-number type for sizes and counts; it cannot be negative.
- **`&str`**: the type of text written in quotes, such as `"Oslo"`.
