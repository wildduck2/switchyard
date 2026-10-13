---
id: pattern-syntax
title: Pattern syntax
summary: "Everything a pattern can say. Literals and constants compare, names bind, `|` offers alternatives and ranges cover spans of numbers and characters. Struct, enum, tuple and slice patterns take values apart; `_` and `..` skip what you don't need; guards add a condition and `@` keeps a value while testing it. And when the value is behind a reference, the default binding modes decide whether a name copies, moves or borrows."
minutes: 45
objectives:
  - Match literals, named constants, alternatives with `|`, and inclusive, exclusive and open-ended ranges
  - Destructure structs, nested enums, tuples, arrays and slices, and skip parts with `_`, `_name` and `..`
  - Add conditions with match guards, and bind a tested value with `@`
  - Explain what a name binds when the value is behind a reference, and when `&`, `ref` and `ref mut` are needed
sources:
  - title: The Rust Programming Language, 19.3 Pattern Syntax
    url: https://doc.rust-lang.org/book/ch19-03-pattern-syntax.html
  - title: The Rust Reference, Patterns
    url: https://doc.rust-lang.org/reference/patterns.html
  - title: The Rust Reference, Patterns, Binding modes
    url: https://doc.rust-lang.org/reference/patterns.html#binding-modes
resources:
  - title: Rust by Example, Guards
    url: https://doc.rust-lang.org/rust-by-example/flow_control/match/guard.html
    kind: reference
    note: "Short match guard examples, with the note that guards are not checked for exhaustiveness."
  - title: Rust by Example, Binding
    url: https://doc.rust-lang.org/rust-by-example/flow_control/match/binding.html
    kind: reference
    note: "`@` bindings on numbers and inside `Some`."
  - title: The Rust Edition Guide, Rust 2024, Match ergonomics reservations
    url: https://doc.rust-lang.org/edition-guide/rust-2024/match-ergonomics.html
    kind: reference
    note: "Why edition 2024 rejects `ref`, `mut` and `&` inside a pattern that is already borrowing, and how `cargo fix` rewrites old code."
---

## Literals and constants

The Book's chapter on pattern syntax gathers "all the syntax that is valid in patterns". The simplest is a literal: the arm runs when the value equals it. The examples run in `~/lab/enums`.

```console runnable
$ cat src/main.rs
const LIMIT: u32 = 3;

fn main() {
    for x in [1, 3, 7] {
        match x {
            1 => println!("{x}: one"),
            LIMIT => println!("{x}: the limit"),
            _ => println!("{x}: anything"),
        }
    }
}
$ cargo run -q
1: one
3: the limit
7: anything
```

- `1 =>` is a literal pattern. It fits only the value 1.
- `LIMIT =>` looks like a name, but `LIMIT` is a constant, so the pattern compares against its value, 3. The Reference's rule is that "Path patterns take precedence over identifier patterns": a name that refers to a constant, or to a unit variant such as `None`, is matched, not bound.
- `_` fits anything, so the `match` is exhaustive.

## A name binds a new variable

Any other name in a pattern is a new variable that fits any value. Inside a `match`, it shadows a variable of the same name outside. This is the Book's example:

```console runnable
$ cat src/main.rs
fn main() {
    let x = Some(5);
    let y = 10;

    match x {
        Some(50) => println!("Got 50"),
        Some(y) => println!("Matched, y = {y}"),
        _ => println!("Default case, x = {x:?}"),
    }

    println!("at the end: x = {x:?}, y = {y}");
}
$ cargo run -q
Matched, y = 5
at the end: x = Some(5), y = 10
```

- `Some(50)` does not fit `Some(5)`.
- `Some(y)` fits: this `y` is a new variable, bound to the 5 inside, and it shadows the outer `y` only inside that arm. So the arm prints `Matched, y = 5`.
- After the `match`, `y` is the outer one again, `10`.

The same rule makes a common bug. Matching against a variable's value with a plain name does not compare at all:

```console runnable
$ cat src/main.rs
fn main() {
    let expected = 3;
    for x in [1, 3] {
        match x {
            expected => println!("{x} matched {expected}"),
            _ => println!("{x} did not match"),
        }
    }
}
$ cargo run -q
warning: unreachable pattern
 --> src/main.rs:6:13
  |
5 |             expected => println!("{x} matched {expected}"),
  |             -------- matches any value
6 |             _ => println!("{x} did not match"),
  |             ^ no value can reach this
  |
note: there is a binding of the same name; if you meant to pattern match against the value of that binding, that is a feature of constants that is not available for `let` bindings
 --> src/main.rs:2:9
  |
2 |     let expected = 3;
  |         ^^^^^^^^
  = note: `#[warn(unreachable_patterns)]` (part of `#[warn(unused)]`) on by default

warning: unused variable: `expected`
 --> src/main.rs:2:9
  |
2 |     let expected = 3;
  |         ^^^^^^^^ help: if this is intentional, prefix it with an underscore: `_expected`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

1 matched 1
3 matched 3
```

- `expected =>` is a new variable that fits every `x`, so both values "match", and print themselves.
- The compiler sees it. "unreachable pattern" points at the `_` arm, "no value can reach this", and the note names the cause: "if you meant to pattern match against the value of that binding, that is a feature of constants that is not available for `let` bindings".
- The fixes are a `const`, or a match guard, `x if x == expected`, which this lesson reaches below.

## Several patterns with |

`|` is the pattern or. An arm with `1 | 2` runs when the value fits either:

```console runnable
$ cat src/main.rs
fn main() {
    for x in [1, 3, 5] {
        match x {
            1 | 2 => println!("{x}: one or two"),
            3 => println!("{x}: three"),
            _ => println!("{x}: anything"),
        }
    }
    let roll = Some(6);
    if let Some(1 | 6) = roll {
        println!("an edge of the die");
    }
}
$ cargo run -q
1: one or two
3: three
5: anything
an edge of the die
```

`|` can sit inside another pattern too: `Some(1 | 6)` fits a `Some` holding 1 or 6, without writing `Some(1) | Some(6)`.

Every alternative must bind the same names, since the arm's code uses them whichever one fit:

```console runnable
$ cat src/main.rs
fn main() {
    let v: Option<i32> = Some(3);
    match v {
        Some(x) | None => println!("{x}"),
    }
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0408]: variable `x` is not bound in all patterns
 --> src/main.rs:4:19
  |
4 |         Some(x) | None => println!("{x}"),
  |              -    ^^^^ pattern doesn't bind `x`
  |              |
  |              variable not in all patterns

error[E0381]: used binding `x` is possibly-uninitialized
 --> src/main.rs:4:38
  |
4 |         Some(x) | None => println!("{x}"),
  |              -                       ^ `x` used here but it is possibly-uninitialized
  |              |
  |              binding initialized here in some conditions
  |              binding declared here but left uninitialized

Some errors have detailed explanations: E0381, E0408.
For more information about an error, try `rustc --explain E0381`.
error: could not compile `enums` (bin "enums") due to 2 previous errors
```

- [E0408](https://doc.rust-lang.org/error_codes/E0408.html), "variable `x` is not bound in all patterns": `None` has nothing to bind `x` to.
- [E0381](https://doc.rust-lang.org/error_codes/E0381.html) follows from it: when the value is `None`, `x` would be "possibly-uninitialized".

## Ranges

A range pattern fits every value between its bounds:

```console runnable
$ cat src/main.rs
fn size(n: u32) -> &'static str {
    match n {
        0 => "none",
        1..=9 => "a few",
        10..100 => "dozens",
        100.. => "lots",
    }
}

fn main() {
    for n in [0, 7, 42, 100, 5000] {
        println!("{n}: {}", size(n));
    }
    for c in ['c', 'q', '?'] {
        let kind = match c {
            'a'..='j' => "early ASCII letter",
            'k'..='z' => "late ASCII letter",
            _ => "something else",
        };
        println!("{c}: {kind}");
    }
}
$ cargo run -q
0: none
7: a few
42: dozens
100: lots
5000: lots
c: early ASCII letter
q: late ASCII letter
?: something else
```

- `1..=9` is inclusive: 1 to 9, both ends included.
- `10..100` is exclusive: 10 up to 99. The Reference: "a pattern 'm'..'p' will match only 'm', 'n' and 'o', specifically not including 'p'."
- `100..` has no upper bound: 100 and everything above. `..0` and `..=10` have no lower bound.
- `'a'..='j'` works on `char`. The Book: "ranges are only allowed with numeric or char values", the types where the compiler can tell whether a range is empty.

`size` has no `_` arm: `0`, `1..=9`, `10..100` and `100..` cover every `u32`, and the compiler checks that. Leave a gap and it names the gap:

```console runnable
$ cat src/main.rs
fn size(n: u32) -> &'static str {
    match n {
        0 => "none",
        1..=9 => "a few",
        10..90 => "dozens",
        100.. => "lots",
    }
}

fn main() {
    println!("{}", size(95));
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0004]: non-exhaustive patterns: `90_u32..=99_u32` not covered
 --> src/main.rs:2:11
  |
2 |     match n {
  |           ^ pattern `90_u32..=99_u32` not covered
  |
  = note: the matched value is of type `u32`
help: ensure that all possible cases are being handled by adding a match arm with a wildcard pattern or an explicit pattern as shown
  |
6 ~         100.. => "lots",
7 ~         90_u32..=99_u32 => todo!(),
  |

For more information about this error, try `rustc --explain E0004`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

[E0004](https://doc.rust-lang.org/error_codes/E0004.html), "`90_u32..=99_u32` not covered", the values `10..90` stopped short of. `_u32` is a type suffix on the literals, so the message reads `90..=99` of type `u32`.

## Structs and enums

A struct pattern can mix names and literals: test some fields, bind the others. The Book's example, run on four points:

```console runnable
$ cat src/main.rs
struct Point {
    x: i32,
    y: i32,
}

fn main() {
    let points = [
        Point { x: 0, y: 7 },
        Point { x: 3, y: 0 },
        Point { x: 0, y: 0 },
        Point { x: 2, y: 5 },
    ];
    for p in points {
        match p {
            Point { x, y: 0 } => println!("On the x axis at {x}"),
            Point { x: 0, y } => println!("On the y axis at {y}"),
            Point { x, y } => println!("On neither axis: ({x}, {y})"),
        }
    }
}
$ cargo run -q
On the y axis at 7
On the x axis at 3
On the x axis at 0
On neither axis: (2, 5)
```

- `Point { x, y: 0 }` fits any point whose `y` is 0, and binds `x`.
- `Point { x: 0, y }` fits any point whose `x` is 0, and binds `y`.
- `Point { x, y }` fits the rest.
- `Point { x: 0, y: 0 }` fits the first two arms; the first one wins, so it prints "On the x axis at 0". A `match` stops at the first arm that fits.

An enum pattern has the shape of the variant: nothing after a unit variant, `( … )` after a tuple variant and `{ … }` after a struct variant. Patterns nest, so one arm can name a variant inside a variant:

```console runnable
$ cat src/main.rs
enum Color {
    Rgb(i32, i32, i32),
    Hsv(i32, i32, i32),
}

enum Message {
    Quit,
    Move { x: i32, y: i32 },
    Write(String),
    ChangeColor(Color),
}

fn describe(msg: Message) -> String {
    match msg {
        Message::Quit => String::from("quit"),
        Message::Move { x, y: 0 } => format!("move sideways by {x}"),
        Message::Move { x, y } => format!("move by ({x}, {y})"),
        Message::Write(text) => format!("write {text:?}"),
        Message::ChangeColor(Color::Rgb(r, g, b)) => format!("red {r}, green {g}, blue {b}"),
        Message::ChangeColor(Color::Hsv(h, s, v)) => format!("hue {h}, saturation {s}, value {v}"),
    }
}

fn main() {
    let messages = [
        Message::Move { x: 4, y: 0 },
        Message::Move { x: 1, y: 2 },
        Message::Write(String::from("hi")),
        Message::ChangeColor(Color::Rgb(0, 160, 255)),
        Message::ChangeColor(Color::Hsv(200, 100, 50)),
        Message::Quit,
    ];
    for msg in messages {
        println!("{}", describe(msg));
    }
}
$ cargo run -q
move sideways by 4
move by (1, 2)
write "hi"
red 0, green 160, blue 255
hue 200, saturation 100, value 50
quit
```

- `Message::Move { x, y: 0 }` is a struct-variant pattern with a literal in it; `Message::Move { x, y }` takes the remaining moves.
- `Message::ChangeColor(Color::Rgb(r, g, b))` matches two enums at once: a `ChangeColor` holding an `Rgb`, and binds the three numbers inside.
- Every variant of both enums is covered, so no `_` arm is needed.

## Ignoring values: _, _name and ..

`_` fits anything and binds nothing. It works in any pattern, including a parameter and inside other patterns:

```console runnable
$ cat src/main.rs
fn foo(_: i32, y: i32) {
    println!("This code only uses the y parameter: {y}");
}

fn main() {
    foo(3, 4);

    let mut setting_value = Some(5);
    let new_setting_value = Some(10);
    match (setting_value, new_setting_value) {
        (Some(_), Some(_)) => {
            println!("Can't overwrite an existing customized value");
        }
        _ => {
            setting_value = new_setting_value;
        }
    }
    println!("setting is {setting_value:?}");

    let numbers = (2, 4, 8, 16, 32);
    let (first, _, third, _, fifth) = numbers;
    println!("Some numbers: {first}, {third}, {fifth}");
}
$ cargo run -q
This code only uses the y parameter: 4
Can't overwrite an existing customized value
setting is Some(5)
Some numbers: 2, 8, 32
```

- `fn foo(_: i32, y: i32)` takes two arguments and ignores the first. The Book suggests this when a signature is fixed, for example by a trait, but the body doesn't need a parameter.
- `(Some(_), Some(_))` tests that both are `Some` without caring what they hold. The setting already has a value, so it is not overwritten.
- `(first, _, third, _, fifth)` skips the second and fourth elements.

A name that starts with `_`, such as `_s`, is different: it is a variable, the compiler just doesn't warn when it is unused. It still binds, and binding a `String` moves it:

```console runnable
$ cat src/main.rs
fn main() {
    let s = Some(String::from("Hello!"));
    if let Some(_s) = s {
        println!("found a string");
    }
    println!("{s:?}");
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0382]: borrow of partially moved value: `s`
 --> src/main.rs:6:16
  |
3 |     if let Some(_s) = s {
  |                 -- value partially moved here
...
6 |     println!("{s:?}");
  |                ^ value borrowed here after partial move
  |
  = note: partial move occurs because value has type `String`, which does not implement the `Copy` trait
help: borrow this binding in the pattern to avoid moving the value
  |
3 |     if let Some(ref _s) = s {
  |                 +++

For more information about this error, try `rustc --explain E0382`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

- [E0382](https://doc.rust-lang.org/error_codes/E0382.html), "borrow of partially moved value: `s`": `Some(_s)` moved the `String` out of `s`.
- The help offers `ref _s`, which borrows instead; this lesson's last section covers `ref`.

With `_` instead, nothing binds and nothing moves:

```console runnable
$ cat src/main.rs
fn main() {
    let s = Some(String::from("Hello!"));
    if let Some(_) = s {
        println!("found a string");
    }
    println!("{s:?}");
}
$ cargo run -q
found a string
Some("Hello!")
```

`..` skips every part not named, however many there are:

```console runnable
$ cat src/main.rs
struct Point {
    x: i32,
    y: i32,
    z: i32,
}

fn main() {
    let p = Point { x: 1, y: 2, z: 3 };
    let Point { x, .. } = p;
    println!("x is {x}, y and z are {} and {}", p.y, p.z);

    let numbers = (2, 4, 8, 16, 32);
    let (first, .., last) = numbers;
    println!("Some numbers: {first}, {last}");
}
$ cargo run -q
x is 1, y and z are 2 and 3
Some numbers: 2, 32
```

- `Point { x, .. }` binds `x` and ignores `y` and `z`. `x` is an `i32`, which is `Copy`, so `p` is still whole and `p.y` and `p.z` work after.
- `(first, .., last)` binds the first and last elements and skips the three between.

`..` may appear only once in a tuple, since two would leave the middle ambiguous:

```console runnable
$ cat src/main.rs
fn main() {
    let numbers = (2, 4, 8, 16, 32);
    let (.., second, ..) = numbers;
    println!("Some numbers: {second}");
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error: `..` can only be used once per tuple pattern
 --> src/main.rs:3:22
  |
3 |     let (.., second, ..) = numbers;
  |          --          ^^ can only be used once per tuple pattern
  |          |
  |          previously used here

error: could not compile `enums` (bin "enums") due to 1 previous error
```

The Book explains: `second` could be 4, 8 or 16, and "The variable name second doesn't mean anything special to Rust".

## Slice patterns

A slice pattern, in square brackets, matches arrays and slices element by element:

```console runnable
$ cat src/main.rs
fn main() {
    let [r, g, b] = [255, 160, 0];
    println!("red {r}, green {g}, blue {b}");

    let lists: [&[&str]; 4] = [&[], &["a"], &["a", "b", "c"], &["x", "y", "!"]];
    for words in lists {
        match words {
            [] => println!("empty"),
            [one] => println!("single element {one}"),
            [.., "!"] => println!("ends with !"),
            [head, tail @ ..] => println!("head={head} tail={tail:?}"),
        }
    }
}
$ cargo run -q
red 255, green 160, blue 0
empty
single element a
head=a tail=["b", "c"]
ends with !
```

- `let [r, g, b] = [255, 160, 0];` is irrefutable: an array of three always has three elements.
- A slice can have any length, so a `match` on one checks lengths: `[]` fits the empty slice and `[one]` a slice of exactly one element.
- `[.., "!"]` fits a slice of at least one element whose last is `"!"`; literals work inside slice patterns.
- `[head, tail @ ..]` binds the first element to `head` and the rest, as a slice, to `tail`. `@` is covered below.
- The arms are tried in order. `["x", "y", "!"]` fits `[.., "!"]` before it reaches `[head, tail @ ..]`.

The compiler checks slice lengths for exhaustiveness too:

```console runnable
$ cat src/main.rs
fn first(numbers: &[i32]) -> i32 {
    match numbers {
        [one, ..] => *one,
    }
}

fn main() {
    println!("{}", first(&[7, 8]));
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0004]: non-exhaustive patterns: `&[]` not covered
 --> src/main.rs:2:11
  |
2 |     match numbers {
  |           ^^^^^^^ pattern `&[]` not covered
  |
  = note: the matched value is of type `&[i32]`
help: ensure that all possible cases are being handled by adding a match arm with a wildcard pattern or an explicit pattern as shown
  |
3 ~         [one, ..] => *one,
4 ~         &[] => todo!(),
  |

For more information about this error, try `rustc --explain E0004`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

"`&[]` not covered": `[one, ..]` needs at least one element. The `*one` is there because `one` is a `&i32`, which the last section explains.

## Match guards

A match guard is "an additional if condition, specified after the pattern in a match arm, that must also match for that arm to be chosen", as the Book puts it. The guard can use the names the pattern bound:

```console runnable
$ cat src/main.rs
fn main() {
    for num in [Some(4), Some(5), None] {
        match num {
            Some(x) if x % 2 == 0 => println!("The number {x} is even"),
            Some(x) => println!("The number {x} is odd"),
            None => println!("no number"),
        }
    }
}
$ cargo run -q
The number 4 is even
The number 5 is odd
no number
```

`Some(4)` fits `Some(x)` and the guard `x % 2 == 0` holds, so the first arm runs. `Some(5)` fits the pattern, fails the guard, and falls to the next arm.

A guard can also compare with a variable from outside, which fixes the shadowing bug from earlier:

```console runnable
$ cat src/main.rs
fn main() {
    let x = Some(5);
    let y = 10;

    match x {
        Some(50) => println!("Got 50"),
        Some(n) if n == y => println!("Matched, n = {n}"),
        _ => println!("Default case, x = {x:?}"),
    }

    println!("at the end: x = {x:?}, y = {y}");
}
$ cargo run -q
Default case, x = Some(5)
at the end: x = Some(5), y = 10
```

`Some(n) if n == y` binds a new `n` and compares it with the outer `y`, which is 10. 5 is not 10, so the default arm runs.

A guard after an or-pattern applies to every alternative:

```console runnable
$ cat src/main.rs
fn main() {
    let x = 4;
    let y = false;

    match x {
        4 | 5 | 6 if y => println!("yes"),
        _ => println!("no"),
    }
}
$ cargo run -q
no
```

`4 | 5 | 6 if y` means `(4 | 5 | 6) if y`, not `4 | 5 | (6 if y)`. `x` is 4, `y` is `false`, so the arm does not run and the program prints `no`.

The cost of a guard is that the compiler does not look inside it when it checks exhaustiveness:

```console runnable
$ cat src/main.rs
fn sign(n: i32) -> &'static str {
    match n {
        x if x < 0 => "negative",
        0 => "zero",
        x if x > 0 => "positive",
    }
}

fn main() {
    println!("{}", sign(-4));
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0004]: non-exhaustive patterns: `i32::MIN..=-1_i32` and `1_i32..=i32::MAX` not covered
 --> src/main.rs:2:11
  |
2 |     match n {
  |           ^ patterns `i32::MIN..=-1_i32` and `1_i32..=i32::MAX` not covered
  |
  = note: the matched value is of type `i32`
  = note: match arms with guards don't count towards exhaustivity
help: ensure that all possible cases are being handled by adding a match arm with a wildcard pattern, a match arm with multiple or-patterns as shown, or multiple match arms
  |
5 ~         x if x > 0 => "positive",
6 ~         i32::MIN..=-1_i32 | 1_i32..=i32::MAX => todo!(),
  |

For more information about this error, try `rustc --explain E0004`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

- `x if x < 0`, `0` and `x if x > 0` cover every `i32`, but the compiler only counts the `0`. The note says why: "match arms with guards don't count towards exhaustivity".
- So it reports both sides as not covered, from `i32::MIN` to -1 and from 1 to `i32::MAX`.

Where a range can say the same thing, it can be checked:

```console runnable
$ cat src/main.rs
fn sign(n: i32) -> &'static str {
    match n {
        ..0 => "negative",
        0 => "zero",
        1.. => "positive",
    }
}

fn main() {
    for n in [-4, 0, 9] {
        println!("{n}: {}", sign(n));
    }
}
$ cargo run -q
-4: negative
0: zero
9: positive
```

`..0`, `0` and `1..` cover every `i32` with no guard and no `_`.

The Book adds that guards are "only available in match expressions, not if let or while let expressions". In edition 2024 a let chain gives `if let` the same power: `if let Some(x) = num && x % 2 == 0`.

## @ bindings

`@` binds a value to a name while a pattern tests it. The Book's example, run on three ids:

```console runnable
$ cat src/main.rs
enum Message {
    Hello { id: i32 },
}

fn main() {
    for n in [5, 11, 42] {
        let msg = Message::Hello { id: n };
        match msg {
            Message::Hello { id: id @ 3..=7 } => println!("Found an id in range: {id}"),
            Message::Hello { id: 10..=12 } => println!("Found an id in another range"),
            Message::Hello { id } => println!("Found some other id: {id}"),
        }
    }
    for roll in [Some(1), Some(4), Some(6), None] {
        match roll {
            Some(n @ (1 | 6)) => println!("{n} is an edge"),
            Some(n) => println!("{n} is in the middle"),
            None => println!("no roll"),
        }
    }
}
$ cargo run -q
Found an id in range: 5
Found an id in another range
Found some other id: 42
1 is an edge
4 is in the middle
6 is an edge
no roll
```

- `id: id @ 3..=7` tests that the field is between 3 and 7 and binds it to `id`, so the arm can print 5.
- `id: 10..=12` tests the range but binds nothing; the arm knows the id is 10, 11 or 12, not which.
- `Message::Hello { id }` binds without testing, so it takes every other id.
- `Some(n @ (1 | 6))` binds `n` after testing it against an or-pattern. The parentheses are needed: `n @ 1 | 6` would read as `(n @ 1) | 6`, and `6` would not bind `n`.

With an open-ended range:

```console runnable
$ cat src/main.rs
fn main() {
    for reading in [Some(-3), Some(20), None] {
        let text = match reading {
            Some(t @ ..0) => format!("{t}: below zero"),
            Some(t @ 0..) => format!("{t}: zero or above"),
            None => String::from("no reading"),
        };
        println!("{text}");
    }
}
$ cargo run -q
-3: below zero
20: zero or above
no reading
```

`Some(t @ ..0)` fits a `Some` holding a negative number and binds the number to `t`; `Some(t @ 0..)` takes the rest. Together with `None` the three arms cover every `Option<i32>`.

## Reference patterns and binding modes

A `&` in a pattern fits a reference and binds what it points to:

```console runnable
$ cat src/main.rs
fn main() {
    let scores = vec![("ada", 92), ("grace", 87)];
    for &(name, score) in &scores {
        println!("{name}: {score}");
    }
    let total: i32 = scores.iter().map(|&(_, score)| score).sum();
    println!("total {total}");
}
$ cargo run -q
ada: 92
grace: 87
total 179
```

- `for … in &scores` yields a `&(&str, i32)` for each entry. The pattern `&(name, score)` matches the `&`, then takes the tuple apart, so `name` is a `&str` and `score` an `i32`.
- `|&(_, score)| score` does the same in a closure parameter.
- This works because both parts are `Copy`. Binding through a `&` copies the parts out, and a `String` cannot be copied out of a borrowed tuple.

What a name binds depends on the value. Matching an owned `Option<String>` with `Some(text)` moves the `String` into `text`:

```console runnable
$ cat src/main.rs
fn main() {
    let subject = Some(String::from("lunch?"));
    match subject {
        Some(text) => println!("subject: {text}"),
        None => println!("no subject"),
    }
    println!("{subject:?}");
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0382]: borrow of partially moved value: `subject`
 --> src/main.rs:7:16
  |
4 |         Some(text) => println!("subject: {text}"),
  |              ---- value partially moved here
...
7 |     println!("{subject:?}");
  |                ^^^^^^^ value borrowed here after partial move
  |
  = note: partial move occurs because value has type `String`, which does not implement the `Copy` trait
help: borrow this binding in the pattern to avoid moving the value
  |
4 |         Some(ref text) => println!("subject: {text}"),
  |              +++

For more information about this error, try `rustc --explain E0382`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

E0382 again, "borrow of partially moved value: `subject`": the `match` moved the `String` out, and the `println!` after it needs all of `subject`.

The usual fix is to match on a reference, `&subject`:

```console runnable
$ cat src/main.rs
fn main() {
    let subject = Some(String::from("lunch?"));
    match &subject {
        Some(text) => println!("subject: {text}, {} bytes", text.len()),
        None => println!("no subject"),
    }
    println!("{subject:?}");
}
$ cargo run -q
subject: lunch?, 6 bytes
Some("lunch?")
```

The pattern is unchanged, `Some(text)`, but the value is now a `&Option<String>`. The Reference calls this a binding mode: "When a reference value is matched by a non-reference pattern, it will be automatically treated as a ref or ref mut binding." The compiler steps through the `&`, matches `Some` on the `Option` behind it, and binds `text` as a reference into it, a `&String`. Nothing moves, so `subject` is whole after the `match`.

To see the type, ask the compiler with a pattern that cannot fit:

```console runnable
$ cat src/main.rs
fn main() {
    let subject = Some(String::from("lunch?"));
    match &subject {
        Some(text) => {
            let () = text;
        }
        None => {}
    }
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0308]: mismatched types
 --> src/main.rs:5:17
  |
5 |             let () = text;
  |                 ^^   ---- this expression has type `&String`
  |                 |
  |                 expected `String`, found `()`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

"this expression has type `&String`": `text` is a reference. The `()` pattern is a non-reference pattern too, so it also steps through the `&` and is compared with the `String` behind it, hence "expected `String`, found `()`". `let () = …;` is a quick way to ask for any value's type.

The Reference describes the rules: the default binding mode starts as "move"; each time a reference is matched by a non-reference pattern, it is dereferenced and the mode becomes `ref`, or `ref mut` for a `&mut` (unless it is already `ref`); every name below binds in that mode.

Without the `&`, the `ref` keyword asks for a borrow explicitly. Its "objective is exclusively to make the matched binding a reference", in the Reference's words:

```console runnable
$ cat src/main.rs
fn main() {
    let subject = Some(String::from("lunch?"));
    if let Some(ref text) = subject {
        println!("subject: {text}");
    }
    println!("{subject:?}");
}
$ cargo run -q
subject: lunch?
Some("lunch?")
```

`Some(ref text)` matches the owned `Option<String>` but binds `text` as a `&String`, so nothing moves. This is the fix both E0382 helps offered.

Edition 2024 does not allow `ref` where the binding is already a borrow:

```console runnable
$ cat src/main.rs
fn main() {
    let subject = Some(String::from("lunch?"));
    if let Some(ref text) = &subject {
        println!("subject: {text}");
    }
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error: cannot explicitly borrow within an implicitly-borrowing pattern
 --> src/main.rs:3:17
  |
3 |     if let Some(ref text) = &subject {
  |                 ^^^ explicit `ref` binding modifier not allowed when implicitly borrowing
  |
  = note: for more information, see <https://doc.rust-lang.org/reference/patterns.html#binding-modes>
note: matching on a reference type with a non-reference pattern implicitly borrows the contents
 --> src/main.rs:3:12
  |
3 |     if let Some(ref text) = &subject {
  |            ^^^^^^^^^^^^^^ this non-reference pattern matches on a reference type `&_`
help: remove the unnecessary binding modifier
  |
3 -     if let Some(ref text) = &subject {
3 +     if let Some(text) = &subject {
  |

error: could not compile `enums` (bin "enums") due to 1 previous error
```

"cannot explicitly borrow within an implicitly-borrowing pattern": matching on `&subject` already makes `text` a reference. The help removes the `ref`. Before the 2024 edition this compiled; the Reference keeps the old rule in a box labeled "2024 Edition differences", and `cargo fix --edition` rewrites such patterns.

For changes, `&mut` and `ref mut` give a mutable binding:

```console runnable
$ cat src/main.rs
fn main() {
    let mut counter = Some(0);
    if let Some(n) = &mut counter {
        *n += 1;
    }
    if let Some(ref mut n) = counter {
        *n += 10;
    }
    println!("{counter:?}");
}
$ cargo run -q
Some(11)
```

- `if let Some(n) = &mut counter` matches a `&mut Option<i32>` with a non-reference pattern, so the mode becomes `ref mut` and `n` is a `&mut i32`. `*n += 1` writes through it.
- `Some(ref mut n)` on `counter` itself does the same explicitly. 0 + 1 + 10 leaves `Some(11)`.

## Check yourself

```quiz
id: constant-or-binding
question: "`let limit = 3;` then `match x { limit => println!(\"limit\"), _ => println!(\"other\") }`. What does it print for `x = 7`?"
options:
  - text: "`limit`: the arm binds a new variable `limit` that fits every value, and the `_` arm is unreachable"
    correct: true
  - text: "`other`, since 7 is not 3"
    why: "Only a constant compares. A `let` variable's name in a pattern is a new binding that shadows it."
  - text: "It does not compile"
    why: "It compiles, with an \"unreachable pattern\" warning on the `_` arm."
explain: "Write `const LIMIT: i32 = 3;` and match `LIMIT`, or use a guard, `n if n == limit`."
```

```quiz
id: range-kinds
question: "Which values of a `u8` does the pattern `10..20` fit?"
options:
  - text: "10 to 19"
    correct: true
  - text: "10 to 20"
    why: "That is `10..=20`. `..` without `=` leaves the upper bound out."
  - text: "11 to 19"
    why: "The lower bound is always included."
explain: "`a..b` is exclusive, `a..=b` inclusive, `a..` open above and `..b` or `..=b` open below."
```

```quiz
id: underscore-vs-name
question: "`let s = Some(String::from(\"hi\"));`. After which line can `s` still be printed?"
options:
  - text: "`if let Some(_) = s {}`"
    correct: true
  - text: "`if let Some(_t) = s {}`"
    why: "`_t` is a variable: it binds the `String` and moves it out of `s`. The `_` only silences the unused-variable warning."
  - text: "`if let Some(t) = s {}`"
    why: "`t` takes the `String`, so `s` is partially moved."
explain: "`_` alone never binds, so nothing moves. Any name, with or without a leading underscore, binds."
```

```quiz
id: guard-exhaustive
question: "Why does `match n { x if x < 0 => …, 0 => …, x if x > 0 => … }` fail with E0004 on an `i32`?"
options:
  - text: "The compiler does not count arms with guards when it checks that a match covers every value"
    correct: true
  - text: "Guards are not allowed on integer matches"
    why: "Guards work on any match; the program would be fine with a final `_` arm."
  - text: "`x if x > 0` misses `i32::MAX`"
    why: "It doesn't, but the compiler never looks inside the guard to see that."
explain: "Range patterns, `..0`, `0` and `1..`, say the same thing in a form the compiler can check."
```

```quiz
id: at-binding
question: "Which arm binds the number and tests that it is between 1 and 9?"
options:
  - text: "`Some(n @ 1..=9) =>`"
    correct: true
  - text: "`Some(1..=9) =>`"
    why: "It tests the range but binds nothing, so the arm cannot use the number."
  - text: "`Some(n) | Some(1..=9) =>`"
    why: "E0408: the second alternative does not bind `n`, and the first fits every `Some`."
explain: "`name @ pattern` tests the value against the pattern and binds it to the name."
```

```quiz
id: binding-mode
question: "`let name: Option<String> = …;` then `match &name { Some(n) => …, None => … }`. What is the type of `n`?"
options:
  - text: "`&String`"
    correct: true
  - text: "`String`, moved out of `name`"
    why: "The value matched is a reference, so the binding mode is `ref` and nothing moves."
  - text: "`Option<String>`"
    why: "`Some(n)` takes the `Option` apart; `n` is what the `Some` holds."
explain: "A non-reference pattern on a reference steps through it and binds by reference: the default binding mode becomes `ref`."
```

```command
id: explain-e0408
question: Ask the compiler to explain E0408, the error for a name that only some alternatives of an or-pattern bind.
accept: [rustc --explain E0408]
pattern: '^rustc --explain E0408$'
placeholder: rustc …
```

## Practice

```task
id: slice-the-arguments
title: Slice the arguments
goal: |
  `~/lab/variants/calc` runs a tiny command line, `add A B` or `neg A`, by indexing into `args` and comparing lengths. Rewrite `run` as a single `match args` with slice patterns: one arm for no arguments, one for `add` with two numbers, one for `neg` with one, and one for any other command, binding its name. No `args[…]`, `is_empty` or `len()` may be left, and the program must print the same five lines.
hints:
  - "`[] =>` fits no arguments at all."
  - "Literals work inside slice patterns: `[\"add\", a, b] =>` fits exactly three elements whose first is `\"add\"`, and binds the other two."
  - "`[command, ..] =>` fits any non-empty slice and binds its first element; put it last, so `add` and `neg` are tried first."
folder: /home/learner/lab/variants/calc
setup: |
  @include shared/syntax.sh
checks:
  - name: cargo run prints the five results
    run: sy-run /home/learner/lab/variants/calc
    expect: |
      42
      -7
      usage: add A B | neg A
      unknown: mul
      unknown: add
  - name: no args[…] is left
    run: grep -c 'args\[' /home/learner/lab/variants/calc/src/main.rs
    expect: "0"
  - name: no is_empty or len() is left
    run: grep -c -E 'is_empty|len\(\)' /home/learner/lab/variants/calc/src/main.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/variants/calc
    expect: ok
solution: |
  cd /home/learner/lab/variants/calc
  cat > src/main.rs <<'RS'
  fn run(args: &[&str]) -> String {
      match args {
          [] => String::from("usage: add A B | neg A"),
          ["add", a, b] => {
              let a: i64 = a.parse().unwrap_or(0);
              let b: i64 = b.parse().unwrap_or(0);
              format!("{}", a + b)
          }
          ["neg", a] => {
              let a: i64 = a.parse().unwrap_or(0);
              format!("{}", -a)
          }
          [command, ..] => format!("unknown: {command}"),
      }
  }

  fn main() {
      println!("{}", run(&["add", "2", "40"]));
      println!("{}", run(&["neg", "7"]));
      println!("{}", run(&[]));
      println!("{}", run(&["mul", "2", "3"]));
      println!("{}", run(&["add", "1"]));
  }
  RS
  cargo build
```

```task
id: ranges-not-guards
title: Ranges, not guards
goal: |
  `~/lab/variants/thermo` labels temperature readings with four guarded arms, and fails with E0004, "`Some(_)` not covered": the guards cover every number, but the compiler does not count them. Replace the guards with range patterns the compiler can check, binding the temperature with `@` so each arm can still print it: below 0 freezing, 0 to 14 cold, 15 to 24 mild, 25 and up hot. No `if`, no catch-all arm and no `unwrap` may be left.
hints:
  - "`Some(t @ ..0)` fits a `Some` holding a negative number and binds it to `t`."
  - "Exclusive ranges line up without gaps: `0..15`, `15..25`, then the open-ended `25..`."
  - "Keep the `None` arm as it is; with it, the four ranges cover every `Option<i32>`."
folder: /home/learner/lab/variants/thermo
setup: |
  @include shared/syntax.sh
checks:
  - name: cargo run labels every reading
    run: sy-run /home/learner/lab/variants/thermo
    expect: |
      -5: freezing
      3: cold
      20: mild
      31: hot
      no reading
  - name: no guard is left
    run: grep -c ' if ' /home/learner/lab/variants/thermo/src/main.rs
    expect: "0"
  - name: no catch-all arm or unwrap
    run: grep -c -E '_ *=>|unwrap' /home/learner/lab/variants/thermo/src/main.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/variants/thermo
    expect: ok
solution: |
  cd /home/learner/lab/variants/thermo
  cat > src/main.rs <<'RS'
  fn label(reading: Option<i32>) -> String {
      match reading {
          Some(t @ ..0) => format!("{t}: freezing"),
          Some(t @ 0..15) => format!("{t}: cold"),
          Some(t @ 15..25) => format!("{t}: mild"),
          Some(t @ 25..) => format!("{t}: hot"),
          None => String::from("no reading"),
      }
  }

  fn main() {
      for reading in [Some(-5), Some(3), Some(20), Some(31), None] {
          println!("{}", label(reading));
      }
  }
  RS
  cargo build
```

```task
id: borrow-the-orders
title: Borrow the orders
goal: |
  `~/lab/variants/orders` loops over its orders, takes each one apart with struct patterns, then prints how many orders there are, and fails with E0382: the loop moved `orders`. Make the loop borrow the orders instead, so that the same patterns bind references, and the program prints the two order lines and `2 orders`. Don't clone anything.
hints:
  - "`for order in &orders` yields a `&Order` for each order."
  - "The patterns can stay as they are: a struct pattern on a `&Order` binds `customer` and `items` as references, the `ref` default binding mode."
  - "`paid: true` still compares the field through the reference."
folder: /home/learner/lab/variants/orders
setup: |
  @include shared/syntax.sh
checks:
  - name: cargo run prints both orders and the count
    run: sy-run /home/learner/lab/variants/orders
    expect: |
      ada: paid
      grace: 2 items unpaid
      2 orders
  - name: the loop borrows the orders
    run: grep -c -E 'in (&orders|orders\.iter\(\))' /home/learner/lab/variants/orders/src/main.rs
    expect: "1"
  - name: nothing is cloned
    run: grep -c clone /home/learner/lab/variants/orders/src/main.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/variants/orders
    expect: ok
solution: |
  cd /home/learner/lab/variants/orders
  sed -i 's/for order in orders {/for order in \&orders {/' src/main.rs
  cargo build
```
