---
id: and-or-not
title: And, or, not
summary: Join yes-or-no answers with `&&` (and), `||` (or) and `!` (not), read them with a truth table, and use the way Rust skips the second half of `&&` and `||` to keep a program from dividing by zero.
minutes: 30
objectives:
  - Combine `bool` values with `&&`, `||` and `!`, and read the result from a truth table
  - Predict the order of `!`, comparisons, `&&` and `||` in one expression, and add parentheses to make it plain
  - Say when the second half of `&&` or `||` is skipped, and use that to guard a division
sources:
  - title: The Rust Reference, Lazy boolean operators
    url: https://doc.rust-lang.org/reference/expressions/operator-expr.html#lazy-boolean-operators
  - title: The Rust Reference, Negation operators
    url: https://doc.rust-lang.org/reference/expressions/operator-expr.html#negation-operators
  - title: The Rust Reference, Expression precedence
    url: https://doc.rust-lang.org/reference/expressions.html#expression-precedence
resources:
  - title: Truth table
    url: https://en.wikipedia.org/wiki/Truth_table
    kind: article
    note: Truth tables for every way of joining two true-or-false values, with the names logicians give them.
  - title: Primitive type bool
    url: https://doc.rust-lang.org/std/primitive.bool.html
    kind: reference
    note: The type `&&`, `||` and `!` work on, with examples of each.
---

You will go on a picnic if it is warm and it is not raining. A cinema gives the lower price to children or to people aged 65 and over. A single comparison answers one question, but real rules ask two or three at once and join the answers with "and", "or" and "not".

## Three logical operators

A **logical operator** works on `bool` values and gives a `bool`. Rust has three:

- `a && b` is "a **and** b": `true` only when both are `true`.
- `a || b` is "a **or** b": `true` when at least one of them is `true`, and also when both are.
- `!a` is "**not** a": it turns `true` into `false` and `false` into `true`.

A **truth table** lists every combination of inputs and the answer for each. Two `bool` values can only be combined in four ways, so the table for `&&` and `||` has four rows. Make a project for this lesson's examples and let Rust print the table:

```console runnable
$ cd ~/lab/expressions-and-operators
$ cargo new logic
    Creating binary (application) `logic` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd logic
```

```rust
fn main() {
    println!("a      b      a && b  a || b");
    println!("true   true   {:<7} {}", true && true, true || true);
    println!("true   false  {:<7} {}", true && false, true || false);
    println!("false  true   {:<7} {}", false && true, false || true);
    println!("false  false  {:<7} {}", false && false, false || false);
}
```

```console runnable
$ cargo run
   Compiling logic v0.1.0 (/home/learner/lab/expressions-and-operators/logic)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/logic`
a      b      a && b  a || b
true   true   true    true
true   false  false   true
false  true   false   true
false  false  false   false
```

`{:<7}` pads the value to 7 characters, lined up on the left, so that the columns stay straight. Read the `&&` column: only the first row is `true`. Read the `||` column: only the last row is `false`. That is all there is to remember.

`&&` is two ampersands and is read "and". `||` is two vertical bars and is read "or". `!` is an exclamation mark and is read "not".

## Rules with more than one part

Here is the picnic, with the "not raining" written as `!raining`:

```rust
fn main() {
    let temperature = 24;
    let raining = false;

    let warm = temperature >= 20;
    let picnic = warm && !raining;

    println!("warm: {warm}");
    println!("not raining: {}", !raining);
    println!("picnic: {picnic}");
}
```

```console runnable
$ cargo run -q
warm: true
not raining: true
picnic: true
```

`warm` is a comparison stored in a variable, as in the last lesson. `!raining` is `true`, because `raining` is `false`. Both halves of the `&&` are `true`, so `picnic` is `true`. Change `raining` to `true` and run it again: `picnic` turns `false`.

Two patterns come up again and again. A value **between** two limits needs `&&`, one comparison for each limit. A value that may be **one of** several needs `||`:

```rust
fn main() {
    let hour = 14;
    let day = 6;

    let open = hour >= 9 && hour < 17;
    let weekend = day == 6 || day == 7;

    println!("the shop is open: {open}");
    println!("it is the weekend: {weekend}");
}
```

```console runnable
$ cargo run -q
the shop is open: true
it is the weekend: true
```

The shop opens at 9 and closes at 17, so the hour must be at least 9 **and** below 17. With the days of the week numbered 1 to 7 from Monday, a day is the weekend when it is day 6 **or** day 7. In the last lesson, `1 <= day <= 7` did not build; `1 <= day && day <= 7` is how to write it.

## Which goes first

When one expression mixes these operators, they run in this order, from first to last:

1. `!`, and the minus in front of a number
2. arithmetic: `*`, `/`, `%`, then `+`, `-`
3. comparisons: `==`, `!=`, `<`, `>`, `<=`, `>=`
4. `&&`
5. `||`

So comparisons are always worked out before they are joined, which is what you want. The surprise is that `&&` goes before `||`. A museum is free for children under 12, and for members aged 65 or over. A child of 8 who is not a member:

```rust
fn main() {
    let age = 8;
    let member = false;

    println!("{}", age < 12 || age >= 65 && member);
    println!("{}", (age < 12 || age >= 65) && member);
}
```

```console runnable
$ cargo run -q
true
false
```

The two lines differ only in their parentheses, and they give different answers:

```text
age < 12 || age >= 65 && member          (age < 12 || age >= 65) && member
age < 12 || (age >= 65 && member)        (true || false) && false
true || (false && false)                 true && false
true || false                            false
true
```

The first line groups the `&&` first, so it means "a child, or an older member", which is the museum's rule. The second line means "a child or older, and also a member", a different rule that turns the child away. When `&&` and `||` are in one expression, add parentheses even where they change nothing, so that a reader does not have to remember which goes first.

## When the second half is skipped

Rust works out the left side of `&&` and `||` first, and sometimes the answer is already known:

- In `a && b`, if `a` is `false`, the whole thing is `false`, whatever `b` is. So Rust does not work out `b` at all.
- In `a || b`, if `a` is `true`, the whole thing is `true`. Again `b` is skipped.

This is called **short-circuit evaluation**: the evaluation takes a short cut and leaves the right side out. It is not only faster. It lets the left side protect the right side. A sensor sent no readings today, so the count is 0, and the average is `total / count`:

```rust
fn main() {
    let total = 270;
    let count = 0;

    let good_average = count > 0 && total / count >= 50;
    println!("good average: {good_average}");
}
```

```console runnable
$ cargo run
   Compiling logic v0.1.0 (/home/learner/lab/expressions-and-operators/logic)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/logic`
good average: false
```

`count > 0` is `false`, so `&&` stops there, and the division never happens. A check on the left of `&&` that keeps the right side from running when it would go wrong is called a **guard**. Now swap the two halves:

```rust
fn main() {
    let total = 270;
    let count = 0;

    let good_average = total / count >= 50 && count > 0;
    println!("good average: {good_average}");
}
```

```console runnable
$ cargo run
   Compiling logic v0.1.0 (/home/learner/lab/expressions-and-operators/logic)
error: this operation will panic at runtime
 --> src/main.rs:5:24
  |
5 |     let good_average = total / count >= 50 && count > 0;
  |                        ^^^^^^^^^^^^^ attempt to divide `270_i32` by zero
  |
  = note: `#[deny(unconditional_panic)]` on by default

error: could not compile `logic` (bin "logic") due to 1 previous error
```

The same two questions, in the other order, and the program does not build. The division now runs first, before anything has checked the count, and rustc can see it will divide by zero, the error from the lesson on division. In the first version rustc knew the division would be skipped, and said nothing. The order of the two sides of `&&` matters: put the guard first.

`||` guards the same way, the other way round. Its right side runs only when the left is `false`:

```rust
fn main() {
    let total = 270;
    let count = 0;

    let nothing_to_show = count == 0 || total / count < 10;
    println!("nothing to show: {nothing_to_show}");
}
```

```console runnable
$ cargo run -q
nothing to show: true
```

`count == 0` is `true`, so the answer is `true` and the division is skipped.

## `!` in front of a number

`!` belongs in front of a `bool`. Put it in front of a number by mistake and the program still builds, because `!` on a whole number flips its binary digits, which [[how-computers-store-data]] explains. Because `!` goes before `>`, this happens:

```rust
fn main() {
    let temperature = 25;
    println!("{}", !temperature > 30);
    println!("{}", !(temperature > 30));
}
```

```console runnable
$ cargo run
   Compiling logic v0.1.0 (/home/learner/lab/expressions-and-operators/logic)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/logic`
false
true
```

The first line flips the digits of 25, which gives -26, and asks whether -26 is greater than 30. The second, with parentheses, asks the question you meant: "is it not over 30?". Simpler still is to say it without `!`: `temperature <= 30`.

## Predict the output

```rust
fn main() {
    let warm = true;
    let raining = true;
    println!("{}", warm && !raining);
}
```

```quiz
id: predict-picnic
question: What does this program print?
options:
  - text: "false"
    correct: true
  - text: "true"
    why: "`!raining` is `false` when `raining` is `true`, and `&&` needs both sides `true`."
explain: "`warm && !raining` is `true && false`, which is `false`. No picnic."
```

```rust
fn main() {
    let hour = 18;
    println!("{}", hour >= 9 && hour < 17 || hour == 18);
}
```

```quiz
id: predict-and-before-or
question: What does this program print?
options:
  - text: "true"
    correct: true
  - text: "false"
    why: "`&&` goes first, so this is `(hour >= 9 && hour < 17) || hour == 18`, and `hour == 18` is true."
explain: "The `&&` part is `true && false`, which is `false`. Then `false || true` is `true`."
```

```rust
fn main() {
    println!("{}", !(3 > 2) || 7 % 2 == 1);
}
```

```quiz
id: predict-not-or
question: What does this program print?
options:
  - text: "true"
    correct: true
  - text: "false"
    why: "`!(3 > 2)` is `false`, but `||` needs only one side, and `7 % 2 == 1` is `true`."
  - text: Nothing, it does not build
    why: "The parentheses make `!` work on the `bool` from `3 > 2`, which is fine."
explain: "`!(3 > 2)` is `!true`, which is `false`. 7 % 2 is 1, so the right side is `true`. `false || true` is `true`."
```

```rust
fn main() {
    let count = 0;
    let ok = count == 0 || 100 / count > 5;
    println!("{ok}");
}
```

```quiz
id: predict-short-circuit
question: What does this program print?
options:
  - text: "true"
    correct: true
  - text: It does not build, because it divides by zero
    why: "The division is on the right of `||`, and the left side is `true`, so the division is skipped, and rustc knows it."
  - text: It builds, then panics with attempt to divide by zero
    why: "A `||` whose left side is `true` never works out its right side."
explain: "`count == 0` is `true`, so `||` already has its answer and skips `100 / count`."
```

```quiz
id: predict-true-or
question: "What does `println!(\"{}\", true || false && false);` print?"
options:
  - text: "true"
    correct: true
  - text: "false"
    why: "That is `(true || false) && false`, working left to right. But `&&` goes before `||`."
explain: "`false && false` goes first and is `false`. Then `true || false` is `true`."
```

## Practice

```task
id: ticket-discount
title: Children or older people
goal: |
  A cinema gives the lower price to children under 12 and to people aged 65 or older. `~/lab/expressions-and-operators/ticket_discount` says the lower price for nobody. Fix its three conditions so that the program prints `age 8, lower price: true`, `age 30, lower price: false` and `age 70, lower price: true`, one per line, with no warnings. Keep the answers coming from the conditions, and leave the three age lines as they are: the check makes sure `true` and `false` are not written in the code, and it runs the program again with the ages at the limits, 12, 64 and 65.
hints:
  - "Can one age be under 12 and also 65 or older at the same time?"
  - "Either one is enough for the lower price: that is `||`."
folder: /home/learner/lab/expressions-and-operators/ticket_discount
setup: |
  @include shared/logic.sh
checks:
  - name: The program gives the lower price to ages 8 and 70
    run: sy-run /home/learner/lab/expressions-and-operators/ticket_discount
    expect: |-
      age 8, lower price: true
      age 30, lower price: false
      age 70, lower price: true
  - name: At ages 12, 64 and 65, only 65 gets the lower price
    run: |
      p=/home/learner/lab/expressions-and-operators/ticket_discount
      [ -e $p/Cargo.toml ] || { echo "There is no Cargo.toml in $p"; exit 0; }
      d=/var/cache/sy-grade/eo-ticket-discount
      mkdir -p $d && rm -rf $d/src && cp -r $p/Cargo.toml $p/src $d/
      sed -i 's/let first = 8;/let first = 12;/; s/let second = 30;/let second = 64;/; s/let third = 70;/let third = 65;/' $d/src/main.rs
      sy-run $d
    expect: |-
      age 12, lower price: false
      age 64, lower price: false
      age 65, lower price: true
  - name: src/main.rs does not write true or false itself
    run: grep -c -w -E 'true|false' /home/learner/lab/expressions-and-operators/ticket_discount/src/main.rs
    expect: "0"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/expressions-and-operators/ticket_discount
    expect: no warnings
solution: |
  cd /home/learner/lab/expressions-and-operators/ticket_discount
  cat > src/main.rs <<'RS'
  fn main() {
      // children under 12 and people aged 65 or older pay the lower price
      let first = 8;
      let second = 30;
      let third = 70;

      println!("age {first}, lower price: {}", first < 12 || first >= 65);
      println!("age {second}, lower price: {}", second < 12 || second >= 65);
      println!("age {third}, lower price: {}", third < 12 || third >= 65);
  }
  RS
  cargo run
```

```task
id: guard-the-division
title: Guard the division
goal: |
  `~/lab/expressions-and-operators/safe_average` decides whether today's average reading is high, but no readings came in, and it panics with `attempt to divide by zero` before it prints anything. Fix the line that works out `high`, without changing its two questions or the numbers, so that the program prints `0 readings, high average: false`, with no warnings. The check then gives it 4 readings that add up to 140 and expects `4 readings, high average: true`.
hints:
  - "Run it with `cargo run` and read the panic: it names the line and the column where the program stopped."
  - "`&&` skips its right side when its left side is `false`. Which question should be asked first?"
folder: /home/learner/lab/expressions-and-operators/safe_average
setup: |
  @include shared/logic.sh
checks:
  - name: The program prints 0 readings, high average false
    run: sy-run /home/learner/lab/expressions-and-operators/safe_average
    expect: "0 readings, high average: false"
  - name: With 4 readings that add up to 140, it prints high average true
    run: |
      p=/home/learner/lab/expressions-and-operators/safe_average
      [ -e $p/Cargo.toml ] || { echo "There is no Cargo.toml in $p"; exit 0; }
      d=/var/cache/sy-grade/eo-safe-average
      mkdir -p $d && rm -rf $d/src && cp -r $p/Cargo.toml $p/src $d/
      sed -i 's/let total = 0;/let total = 140;/; s/let count = 0;/let count = 4;/' $d/src/main.rs
      sy-run $d
    expect: "4 readings, high average: true"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/expressions-and-operators/safe_average
    expect: no warnings
solution: |
  cd /home/learner/lab/expressions-and-operators/safe_average
  cat > src/main.rs <<'RS'
  fn main() {
      // no readings came in today, so there is nothing to average yet
      let total = 0;
      let count = 0;

      // an average over 30 is high, and there is only an average when there are readings
      let high = count > 0 && total / count > 30;
      println!("{count} readings, high average: {high}");
  }
  RS
  cargo run
```

```mistakes Common mistakes
- **Writing `and` or `or` as words.** `warm and !raining` stops with ``error: `and` is not a logical operator``, a note that "unlike in e.g., Python and PHP, `&&` and `||` are used for logical operators", and a help with the fix, `warm && !raining`.
- **`&&` where the rule says "or".** "Children under 12 and people aged 65 or older" sounds like `&&`, but no one is both, so `age < 12 && age >= 65` is always `false`. Ask whether one person must pass both tests (`&&`) or either one (`||`).
- **Putting the guard second.** `total / count >= 50 && count > 0` divides before it checks. When rustc can see the zero, the build stops with `error: this operation will panic at runtime`; when it cannot, as in the practice task, the program panics with `attempt to divide by zero`. Put the check that protects the division on the left.
- **Forgetting that `&&` goes before `||`.** `age < 12 || age >= 65 && member` means `age < 12 || (age >= 65 && member)`. Add the parentheses you mean.
- **`!` in front of a number.** `!temperature > 30` builds and prints `false` for 25, because it flips the number's digits. Write `!(temperature > 30)`, or better, `temperature <= 30`.
```

## Words from this lesson

- **logical operator**: an operator that joins or flips `bool` values: `&&`, `||` or `!`.
- **and** (`&&`): `true` only when both sides are `true`.
- **or** (`||`): `true` when at least one side is `true`.
- **not** (`!`): turns `true` into `false`, and `false` into `true`.
- **truth table**: a table of every combination of inputs and the answer for each.
- **short-circuit evaluation**: skipping the right side of `&&` or `||` when the left side already decides the answer.
- **guard**: a check on the left of `&&` that stops the right side from running when it would go wrong.
