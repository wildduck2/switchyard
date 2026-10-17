---
id: pattern-places-and-refutability
title: Pattern places and refutability
summary: "Patterns are not only for `match`. Every `let` binds through one, and so do function and closure parameters and `for` loops, which can take tuples and structs apart as they bind. Some places need a pattern that fits every value, an irrefutable one, and reject the rest with E0005; others are built for patterns that can fail, and warn when one cannot. Learn the eight places, the two kinds, and how to read each error and warning."
minutes: 30
objectives:
  - Find the pattern in `let`, function and closure parameters, `for` loops, `match` arms, `if let`, `while let` and `let...else`
  - Destructure tuples and structs in `let`, parameters and `for` loops, and read E0308 when the shapes differ
  - Tell a refutable pattern from an irrefutable one, and say which places accept which
  - Read E0005 for a refutable pattern where an irrefutable one is needed, and the warnings for the opposite
sources:
  - title: The Rust Programming Language, 19.1 All the Places Patterns Can Be Used
    url: https://doc.rust-lang.org/book/ch19-01-all-the-places-for-patterns.html
  - title: The Rust Programming Language, 19.2 Refutability
    url: https://doc.rust-lang.org/book/ch19-02-refutability.html
  - title: The Rust Reference, Patterns
    url: https://doc.rust-lang.org/reference/patterns.html
resources:
  - title: The Rust Reference, Patterns, Refutability
    url: https://doc.rust-lang.org/reference/patterns.html#refutability
    kind: reference
    note: "The formal definition, with which kinds of pattern are always refutable or always irrefutable."
  - title: Rust by Example, Destructuring
    url: https://doc.rust-lang.org/rust-by-example/flow_control/match/destructuring.html
    kind: reference
    note: "Destructuring tuples, arrays, enums, pointers and structs, one short example each."
---

## let binds through a pattern

The Book points out that patterns "pop up in a number of places in Rust, and you've been using them a lot without realizing it". The first is `let`. In `let x = 5;`, `x` is a pattern, the simplest one there is: "bind what matches here to the variable `x`". A pattern with more shape takes a value apart as it binds, which is called **destructuring**. The examples run in `~/lab/enums`.

```console runnable
$ cat src/main.rs
fn main() {
    let x = 5;
    let (a, b, c) = (1, 2, 3);
    let (name, (age, city)) = ("Ada", (36, "London"));
    println!("{x} {a} {b} {c}");
    println!("{name} {age} {city}");
}
$ cargo run -q
5 1 2 3
Ada 36 London
```

- `let (a, b, c) = (1, 2, 3);` fits a three-element tuple and binds each element to its own variable: `a` is 1, `b` 2, `c` 3.
- Patterns nest. `(name, (age, city))` fits a pair whose second element is itself a pair, and binds all three.

The pattern must have the shape of the value. Two names for three elements:

```console runnable
$ cat src/main.rs
fn main() {
    let (x, y) = (1, 2, 3);
    println!("{x} {y}");
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0308]: mismatched types
 --> src/main.rs:2:9
  |
2 |     let (x, y) = (1, 2, 3);
  |         ^^^^^^   --------- this expression has type `({integer}, {integer}, {integer})`
  |         |
  |         expected a tuple with 3 elements, found one with 2 elements
  |
  = note: expected tuple `({integer}, {integer}, {integer})`
             found tuple `(_, _)`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

[E0308](https://doc.rust-lang.org/error_codes/E0308.html), "expected a tuple with 3 elements, found one with 2 elements". The pattern `(x, y)` describes a type, a two-element tuple, and that type is not the value's. Leaving an element out takes `_` or `..`, which the pattern syntax lesson covers.

Struct patterns work in `let` too:

```console runnable
$ cat src/main.rs
struct Point {
    x: i32,
    y: i32,
}

fn main() {
    let p = Point { x: 0, y: 7 };
    let Point { x, y } = p;
    let Point { x: left, y: up } = Point { x: -3, y: 4 };
    println!("{x} {y} {left} {up}");
}
$ cargo run -q
0 7 -3 4
```

- `let Point { x, y } = p;` takes `p` apart into two variables named after its fields.
- `let Point { x: left, y: up } = …;` binds the fields to other names. The name after the `:` is the variable; the name before it is the field.

## Parameters are patterns

A function's parameters are patterns too, so a function can take its argument apart in its signature:

```console runnable
$ cat src/main.rs
struct Point {
    x: i32,
    y: i32,
}

fn print_coordinates(&(x, y): &(i32, i32)) {
    println!("Current location: ({x}, {y})");
}

fn manhattan(Point { x, y }: Point) -> i32 {
    x.abs() + y.abs()
}

fn main() {
    let point = (3, 5);
    print_coordinates(&point);
    println!("{}", manhattan(Point { x: -3, y: 4 }));
}
$ cargo run -q
Current location: (3, 5)
7
```

- `&(x, y): &(i32, i32)` is the Book's example. The type is a reference to a pair, and the pattern `&(x, y)` fits it: `&` matches the reference, `(x, y)` the pair inside, so `x` and `y` are plain `i32` values, 3 and 5.
- `Point { x, y }: Point` takes a `Point` apart; the body uses `x` and `y` without `p.x`. `-3` and `4` give 3 + 4, which is 7.

Closures take patterns in their parameters the same way:

```console runnable
$ cat src/main.rs
fn main() {
    let swap = |(a, b): (i32, i32)| (b, a);
    println!("{:?}", swap((1, 2)));

    let label = |(name, score): (&str, u32)| format!("{name} scored {score}");
    for entry in [("ada", 92), ("grace", 87)] {
        println!("{}", label(entry));
    }
}
$ cargo run -q
(2, 1)
ada scored 92
grace scored 87
```

- `|(a, b): (i32, i32)| (b, a)` takes a pair apart and returns it swapped, `(2, 1)`.
- `|(name, score): (&str, u32)|` names the two parts of each entry, so the `format!` reads like the data.

## for loops bind through a pattern

The variable after `for` is a pattern, and each element the loop produces is matched against it:

```console runnable
$ cat src/main.rs
fn main() {
    let v = vec!['a', 'b', 'c'];
    for (index, value) in v.iter().enumerate() {
        println!("{value} is at index {index}");
    }
    let scores = [("ada", 92), ("grace", 87)];
    for (name, score) in scores {
        println!("{name}: {score}");
    }
}
$ cargo run -q
a is at index 0
b is at index 1
c is at index 2
ada: 92
grace: 87
```

- `v.iter().enumerate()` produces pairs, the index and a reference to the element: `(0, &'a')`, `(1, &'b')`, `(2, &'c')`. The pattern `(index, value)` takes each pair apart. This is the Book's example.
- `for (name, score) in scores` takes the tuples of an array apart as it walks it.

## Eight places

That makes eight places a pattern appears. The Reference lists them as `let` declarations, function and closure parameters, `match` expressions, `if let` expressions, `while let` expressions and `for` expressions; `let...else` is a `let` with an `else`. They fall into two groups, by what happens when a value does not fit:

```diagram pattern-places
```

## Refutable and irrefutable

The Book defines the two kinds: "Patterns that will match for any possible value passed are irrefutable", such as `x` in `let x = 5;`, and "Patterns that can fail to match for some possible value are refutable", such as `Some(x)`, which a `None` does not fit.

`let`, parameters, closures and `for` loops can take irrefutable patterns only, because there is no other branch for a value that does not fit. A refutable pattern in a `let`:

```console runnable
$ cat src/main.rs
fn main() {
    let some_option_value: Option<i32> = None;
    let Some(x) = some_option_value;
    println!("{x}");
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0005]: refutable pattern in local binding
 --> src/main.rs:3:9
  |
3 |     let Some(x) = some_option_value;
  |         ^^^^^^^ pattern `None` not covered
  |
  = note: `let` bindings require an "irrefutable pattern", like a `struct` or an `enum` with only one variant
  = note: for more information, visit https://doc.rust-lang.org/book/ch19-02-refutability.html
  = note: the matched value is of type `Option<i32>`
help: you might want to use `let...else` to handle the variant that isn't matched
  |
3 |     let Some(x) = some_option_value else { todo!() };
  |                                     ++++++++++++++++

For more information about this error, try `rustc --explain E0005`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

[E0005](https://doc.rust-lang.org/error_codes/E0005.html), "refutable pattern in local binding", "pattern `None` not covered".

- The first note gives the rule: `let` bindings require an "irrefutable pattern", like a `struct` or an `enum` with only one variant.
- The help offers the fix the last lesson taught, `let...else`, with `todo!()` for the code that handles a `None`.
- A `match` or an `if let` would fix it too. Which one depends on what should happen to a `None`.

The other three places give the same code, worded for each:

```console runnable
$ cat src/main.rs
fn main() {
    let values = [Some(1), None, Some(3)];
    for Some(v) in values {
        println!("{v}");
    }
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0005]: refutable pattern in `for` loop binding
 --> src/main.rs:3:9
  |
3 |     for Some(v) in values {
  |         ^^^^^^^ pattern `None` not covered
  |
  = note: the matched value is of type `Option<i32>`

For more information about this error, try `rustc --explain E0005`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

```console runnable
$ cat src/main.rs
fn double(Some(n): Option<i32>) -> i32 {
    n * 2
}

fn main() {
    println!("{}", double(Some(4)));
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0005]: refutable pattern in function argument
 --> src/main.rs:1:11
  |
1 | fn double(Some(n): Option<i32>) -> i32 {
  |           ^^^^^^^ pattern `None` not covered
  |
  = note: the matched value is of type `Option<i32>`

For more information about this error, try `rustc --explain E0005`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

```console runnable
$ cat src/main.rs
fn main() {
    let double = |Some(n): Option<i32>| n * 2;
    println!("{}", double(Some(4)));
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0005]: refutable pattern in closure argument
 --> src/main.rs:2:19
  |
2 |     let double = |Some(n): Option<i32>| n * 2;
  |                   ^^^^^^^ pattern `None` not covered
  |
  = note: the matched value is of type `Option<i32>`

For more information about this error, try `rustc --explain E0005`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

"refutable pattern in `for` loop binding", "in function argument" and "in closure argument". Each time the value is an `Option<i32>`, `None` is not covered, and there is no branch for it to go to. For the loop, `while let` or an `if let` in the body handles a `None`; for the function, a parameter of type `Option<i32>` and a `match` inside.

## Irrefutable where a refutable one is expected

`match` arms, `if let`, `while let` and `let...else` have a branch for values that do not fit, so a pattern there may fail. An irrefutable pattern there compiles, but the branch can never run, and the compiler says so:

```console runnable
$ cat src/main.rs
fn main() {
    let pair = (1, 2);
    if let (a, b) = pair {
        println!("{a} {b}");
    }
}
$ cargo run -q
warning: irrefutable `if let` pattern
 --> src/main.rs:3:8
  |
3 |     if let (a, b) = pair {
  |        ^^^^^^^^^^^^^^^^^
  |
  = note: this pattern will always match, so the `if let` is useless
  = help: consider replacing the `if let` with a `let`
  = note: `#[warn(irrefutable_let_patterns)]` on by default

1 2
```

"irrefutable `if let` pattern": `(a, b)` fits every pair, "so the `if let` is useless", and the help says to use a `let`. The program still runs.

```console runnable
$ cat src/main.rs
fn main() {
    let x = 5 else {
        return;
    };
    println!("{x}");
}
$ cargo run -q
warning: unreachable `else` clause
 --> src/main.rs:2:15
  |
2 |     let x = 5 else {
  |     --------- ^^^^
  |     |
  |     assigning to binding pattern will always succeed
  |
  = note: this pattern always matches, so the else clause is unreachable
  = note: `#[warn(irrefutable_let_patterns)]` on by default

5
```

"unreachable `else` clause": `x` fits every value, so the `else` never runs. Both warnings come from the same lint, `irrefutable_let_patterns`.

In a `match`, each arm's pattern may be refutable, as long as the arms together cover every value. A last arm that catches everything, `_` or a plain name, is irrefutable:

```console runnable
$ cat src/main.rs
fn main() {
    for value in [Some(4), None] {
        let text = match value {
            Some(0) => String::from("zero"),
            Some(n) => format!("got {n}"),
            None => String::from("nothing"),
        };
        println!("{text}");
    }
}
$ cargo run -q
got 4
nothing
```

`Some(0)` is refutable, and so is `Some(n)`: both fail on a `None`. `None` is refutable too, and together the three cover every `Option<i32>`, so the `match` is exhaustive without a catch-all. `Some(4)` fails `Some(0)`, a literal pattern, and fits `Some(n)`.

## Refutability is about the type

Whether a pattern can fail depends on the values its type can have, not on how the pattern looks. An enum with only one variant has nothing else to be, so its pattern is irrefutable, as E0005's note said:

```console runnable
$ cat src/main.rs
enum Celsius {
    Degrees(f64),
}

struct Reading {
    place: String,
    temp: Celsius,
}

fn main() {
    let r = Reading {
        place: String::from("Cairo"),
        temp: Celsius::Degrees(31.5),
    };
    let Reading {
        place,
        temp: Celsius::Degrees(t),
    } = r;
    println!("{place}: {t}");
}
$ cargo run -q
Cairo: 31.5
```

`Reading { place, temp: Celsius::Degrees(t) }` names a variant, like `Some(x)` does, but `Celsius` has no other variant, so every `Reading` fits, and a plain `let` takes it apart: the struct into `place` and `temp`, and the one-variant enum inside into `t`. Add a second variant, say `Kelvin(f64)`, and the same `let` is E0005.

The Book's advice: "you shouldn't have to worry about the distinction between refutable and irrefutable patterns; however, you do need to be familiar with the concept of refutability so that you can respond when you see it in an error message".

## Check yourself

```quiz
id: refutable-or-not
question: "Which pattern is irrefutable for a value of type `Option<i32>`?"
options:
  - text: "`maybe`"
    correct: true
  - text: "`Some(n)`"
    why: "A `None` does not fit it, so it can fail: refutable."
  - text: "`None`"
    why: "A `Some(…)` does not fit it. Each variant pattern alone is refutable when the enum has others."
explain: "A plain name fits every value of its type. Variant patterns are irrefutable only when the enum has a single variant."
```

```quiz
id: where-refutable
question: "Where may a refutable pattern such as `Some(x)` appear without an error?"
options:
  - text: "In a `while let` condition"
    correct: true
  - text: "As a function parameter, `fn f(Some(x): Option<i32>)`"
    why: "E0005, refutable pattern in function argument: there is no branch for a `None`."
  - text: "After `for`, `for Some(x) in values`"
    why: "E0005, refutable pattern in `for` loop binding. Each element must fit the pattern."
explain: "`match`, `if let`, `while let` and `let...else` accept refutable patterns; `let`, parameters, closures and `for` need irrefutable ones."
```

```quiz
id: e0005-fix
question: "`let Some(user) = find_user(id);` fails with E0005. The function should return early with an error message when there is no user. What is the shortest fix?"
options:
  - text: "`let Some(user) = find_user(id) else { return Err(…); };`"
    correct: true
  - text: "`let user = find_user(id);`"
    why: "That compiles, but `user` is then an `Option`, and nothing handles the `None`."
  - text: "`if let Some(user) = find_user(id);`"
    why: "`if let` needs a block, and `user` would exist only inside it."
explain: "`let...else` keeps the binding for the rest of the function and gives the failing case an exit."
```

```quiz
id: param-reference
question: "`fn f(&(x, y): &(i32, i32))`. What are the types of `x` and `y` inside `f`?"
options:
  - text: "`i32`: the `&` in the pattern matches the reference, and `(x, y)` binds the integers inside"
    correct: true
  - text: "`&i32`, since the argument is a reference"
    why: "That is what `(x, y): &(i32, i32)` would give, without the `&` in the pattern. With it, the pattern looks through the reference."
  - text: "`(i32, i32)`"
    why: "The tuple pattern takes the pair apart, so each name gets one element."
explain: "A `&` in a pattern fits a reference and binds what it points to; it works for `Copy` values such as `i32`."
```

```quiz
id: one-variant
question: "`enum Id { Num(u32) }`. Does `let Id::Num(n) = id;` compile?"
options:
  - text: "Yes: `Id` has one variant, so the pattern fits every `Id`"
    correct: true
  - text: "No: variant patterns are always refutable, E0005"
    why: "Refutability depends on the type. With one variant there is nothing else an `Id` can be."
  - text: "Only with `let...else`"
    why: "`let...else` with an irrefutable pattern warns that the `else` is unreachable."
explain: "E0005's note says it: `let` needs an irrefutable pattern, \"like a `struct` or an `enum` with only one variant\"."
```

```quiz
id: irrefutable-where-refutable-expected
question: "`if let (a, b) = pair { … }` — the pattern fits every pair. What happens?"
options:
  - text: "It compiles and runs, with a warning from `irrefutable_let_patterns` saying the `if let` is useless and to write a plain `let`"
    correct: true
  - text: "E0005, a refutable pattern in a local binding"
    correct: false
  - text: "An error: `if let` requires a pattern that can fail"
    correct: false
  - text: "Nothing at all: an irrefutable pattern is always welcome"
    correct: false
explain: "The same lint reports an `else` that can never run. Both are warnings rather than errors, because the code does what it says — there is simply a shorter and clearer way to say it."
```

```command
id: explain-e0005
question: Ask the compiler to explain E0005, the error for a refutable pattern in a `let`.
accept: [rustc --explain E0005]
pattern: '^rustc --explain E0005$'
placeholder: rustc …
```

## Practice

```task
id: name-the-parts
title: Name the parts
goal: |
  `~/lab/variants/bounds` returns a `(min, max)` pair and reads it as `range.0` and `range.1`, in `main` and in `span`. Destructure the pair instead: in `main` with a `let` pattern that names both ends, and in `span` with a pattern in its parameter, so that no `.0` or `.1` is left and the program prints the same two lines.
hints:
  - "`let (lo, hi) = min_max(&values);` binds both ends at once."
  - "A parameter can be a pattern with a type after it: `fn span((lo, hi): (i32, i32)) -> i32`."
  - "With `lo` and `hi` bound, `main` can call `span((lo, hi))`, building the pair again."
folder: /home/learner/lab/variants/bounds
setup: |
  @include shared/places.sh
checks:
  - name: cargo run prints the range and span
    run: sy-run /home/learner/lab/variants/bounds
    expect: |
      from -2 to 9
      span 11
  - name: no .0 or .1 is left
    run: grep -c -E '\.[01]\b' /home/learner/lab/variants/bounds/src/main.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/variants/bounds
    expect: ok
solution: |
  cd /home/learner/lab/variants/bounds
  cat > src/main.rs <<'RS'
  fn min_max(values: &[i32]) -> (i32, i32) {
      let mut lo = values[0];
      let mut hi = values[0];
      for &v in values {
          lo = lo.min(v);
          hi = hi.max(v);
      }
      (lo, hi)
  }

  fn span((lo, hi): (i32, i32)) -> i32 {
      hi - lo
  }

  fn main() {
      let values = [4, -2, 9, 3];
      let (lo, hi) = min_max(&values);
      println!("from {lo} to {hi}");
      println!("span {}", span((lo, hi)));
  }
  RS
  cargo build
```

```task
id: refutable-first-word
title: A refutable first word
goal: |
  `~/lab/variants/shout` does not build: `first_upper` binds `words.first()` with a plain `let Some(first) = …;`, and E0005 says the pattern is refutable. Make the `None` case return `(none)`, so that the program prints `ALPHA` for the list with words and `(none)` for the empty one.
hints:
  - "E0005's help shows the shape: `let Some(first) = words.first() else { … };`."
  - "The `else` must leave the function: `return String::from(\"(none)\");`."
  - "After the `let...else`, `first` is a `&&str` and `first.to_uppercase()` works as before."
folder: /home/learner/lab/variants/shout
setup: |
  @include shared/places.sh
checks:
  - name: cargo run prints both results
    run: sy-run /home/learner/lab/variants/shout
    expect: |
      ALPHA
      (none)
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/variants/shout
    expect: ok
solution: |
  cd /home/learner/lab/variants/shout
  cat > src/main.rs <<'RS'
  fn first_upper(words: &[&str]) -> String {
      let Some(first) = words.first() else {
          return String::from("(none)");
      };
      first.to_uppercase()
  }

  fn main() {
      println!("{}", first_upper(&["alpha", "beta"]));
      println!("{}", first_upper(&[]));
  }
  RS
  cargo build
```

```task
id: pattern-in-the-for
title: A pattern in the for
goal: |
  `~/lab/variants/roster` takes each entry apart with an `if let` whose pattern always fits, and the build warns that the `if let` is irrefutable. Move the pattern into the `for` loop itself, so that the loop binds `name` and `score` directly, no `if let` is left, and the program prints the same three lines without a warning.
hints:
  - "The warning's help says to use a `let`; a `for` binds through a pattern too, so the pattern can go straight after `for`."
  - "`for (name, score) in scores { … }` takes each tuple apart as the loop reaches it."
  - "The body becomes the single `println!` that was inside the `if let`."
folder: /home/learner/lab/variants/roster
setup: |
  @include shared/places.sh
checks:
  - name: cargo run prints the roster
    run: sy-run /home/learner/lab/variants/roster
    expect: |
      ada: 92
      grace: 87
      linus: 9
  - name: no if let is left
    run: grep -c 'if let' /home/learner/lab/variants/roster/src/main.rs
    expect: "0"
  - name: the for loop destructures the entry
    run: grep -c -E '^ *for \(' /home/learner/lab/variants/roster/src/main.rs
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/variants/roster
    expect: ok
solution: |
  cd /home/learner/lab/variants/roster
  cat > src/main.rs <<'RS'
  fn main() {
      let scores = [("ada", 92), ("grace", 87), ("linus", 9)];
      for (name, score) in scores {
          println!("{name}: {score}");
      }
  }
  RS
  cargo build
```
