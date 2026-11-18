---
id: comparing-values
title: Comparing values
summary: Ask a program questions with `==`, `!=`, `<`, `>`, `<=` and `>=`, and get a `true` or `false` answer you can store and print. Know where the boundary falls, and why decimals and mixed types need care.
minutes: 30
objectives:
  - Compare two values with `==`, `!=`, `<`, `>`, `<=` and `>=`, and store the answer as a `bool`
  - Choose between `<` and `<=` by what must happen exactly at the limit
  - Compare characters and text, and say why `0.1 + 0.2 == 0.3` is `false`
sources:
  - title: The Rust Reference, Comparison operators
    url: https://doc.rust-lang.org/reference/expressions/operator-expr.html#comparison-operators
  - title: The Rust Programming Language, The Boolean Type
    url: https://doc.rust-lang.org/book/ch03-02-data-types.html#the-boolean-type
  - title: Primitive type str, ordering
    url: https://doc.rust-lang.org/std/primitive.str.html#impl-Ord-for-str
resources:
  - title: Primitive type bool
    url: https://doc.rust-lang.org/std/primitive.bool.html
    kind: reference
    note: The type every comparison gives you, and the few things you can do with it.
  - title: Primitive type f64, method abs
    url: https://doc.rust-lang.org/std/primitive.f64.html#method.abs
    kind: reference
    note: The distance of a number from zero, used to check that two decimals are close enough.
---

A library lends books for 14 days. Is a book that has been out for 17 days overdue? A thermometer reads -2.5 degrees. Is it freezing? A program answers questions like these by comparing two values, and the answer is always one of two: `true` or `false`.

## Six questions you can ask

You met comparisons in [[values-and-types]]. This lesson uses them on variables, mixes them with arithmetic, and looks at where they go wrong. A **comparison operator** takes two operands and asks a question about them. The answer is a `bool`, the type with only two values, `true` and `false`. Rust has six:

| Operator | Asks | `17` and `14` | `14` and `14` |
| --- | --- | --- | --- |
| `==` | are they equal? | `false` | `true` |
| `!=` | are they different? | `true` | `false` |
| `<` | is the left one less? | `false` | `false` |
| `>` | is the left one greater? | `true` | `false` |
| `<=` | is the left one less, or equal? | `false` | `true` |
| `>=` | is the left one greater, or equal? | `true` | `true` |

Equal is two equals signs, `==`. A single `=` is not a question: it gives a variable a value, as in `let total = 5;`. `!=` is how a keyboard writes ≠, and `<=` and `>=` write ≤ and ≥.

Make a project for this lesson's examples:

```console runnable
$ cd ~/lab/expressions-and-operators
$ cargo new comparing
    Creating binary (application) `comparing` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd comparing
```

Put the library's question into its `src/main.rs`, all six ways:

```rust
fn main() {
    let days_borrowed = 17;
    let loan_days = 14;

    println!("equal: {}", days_borrowed == loan_days);
    println!("not equal: {}", days_borrowed != loan_days);
    println!("less: {}", days_borrowed < loan_days);
    println!("greater: {}", days_borrowed > loan_days);
    println!("less or equal: {}", days_borrowed <= loan_days);
    println!("greater or equal: {}", days_borrowed >= loan_days);
}
```

```console runnable
$ cargo run
   Compiling comparing v0.1.0 (/home/learner/lab/expressions-and-operators/comparing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/comparing`
equal: false
not equal: true
less: false
greater: true
less or equal: false
greater or equal: true
```

Each line asks a question about the same two numbers, and `println!` prints the `bool` it got back. 17 is not equal to 14, it is greater, so `!=`, `>` and `>=` say `true` and the other three say `false`.

## Answers you can keep

A comparison is an expression, so its value can go into a variable, like any other value. A variable that holds a `bool` reads best when its name is the question it answers:

```rust
fn main() {
    let days_borrowed = 17;
    let loan_days = 14;

    let overdue = days_borrowed > loan_days;
    let days_late = days_borrowed - loan_days;
    let fine_due = days_borrowed - loan_days >= 7;

    println!("overdue: {overdue}");
    println!("days late: {days_late}");
    println!("a fine is due: {fine_due}");
}
```

```console runnable
$ cargo run -q
overdue: true
days late: 3
a fine is due: false
```

Look at `fine_due`. It has a subtraction and a comparison on one line, and no parentheses. Arithmetic has higher precedence than comparison, so the subtraction runs first: 17 - 14 is 3, then `3 >= 7` is `false`. That is the order you almost always want, and it is why `number % 2 == 0` works as "is `number` even?": the remainder is worked out first, then compared with 0.

## Where the boundary falls

Most bugs in comparisons are at one exact value: the limit itself. A cinema shows a film to people aged 18 or older. Someone is 18 today:

```rust
fn main() {
    let age = 18;
    println!("older than 18: {}", age > 18);
    println!("18 or older: {}", age >= 18);
}
```

```console runnable
$ cargo run -q
older than 18: false
18 or older: true
```

Both lines look right at a glance, but only the second lets the 18-year-old in. When you write a comparison, read the rule out loud and listen for "or more", "at least", "or older", "up to" or "no more than". Those mean the limit is included, `>=` or `<=`. "More than", "older than", "under" and "below" mean it is not, `>` or `<`. Then try the limit itself, one below it and one above it. Three values catch nearly every boundary mistake.

## Comparing characters and text

Characters and text can be compared too. Equal means exactly equal, character for character. Less and greater follow an order like a dictionary's:

```rust
fn main() {
    println!("{}", 'a' < 'b');
    println!("{}", "apple" == "apple");
    println!("{}", "Apple" == "apple");
    println!("{}", "apple" < "banana");
    println!("{}", "apple" < "apricot");
    println!("{}", "Zebra" < "apple");
    println!("{}", 10 < 9);
    println!("{}", "10" < "9");
}
```

```console runnable
$ cargo run -q
true
true
false
true
true
true
false
true
```

- `"Apple" == "apple"` is `false`: an uppercase A and a lowercase a are different characters.
- `"apple" < "apricot"`: the first two letters match, so the third decides, and `p` comes before `r`.
- `"Zebra" < "apple"` is `true`. Every uppercase letter comes before every lowercase one in the order computers use, because each character is stored as a number and the uppercase letters have the smaller numbers. [[how-computers-store-data]] shows those numbers.
- `10 < 9` is `false`, but `"10" < "9"` is `true`. Text is compared one character at a time, and the character `1` comes before `9`, whatever follows it. Numbers kept as text do not compare as numbers.

## Compare like with like

Both sides of a comparison must have the same type. A speed camera measured 87.5 km/h on a road whose limit is 100:

```rust
fn main() {
    let limit = 100;
    let speed = 87.5;
    println!("too fast: {}", speed > limit);
}
```

```console runnable
$ cargo run
   Compiling comparing v0.1.0 (/home/learner/lab/expressions-and-operators/comparing)
error[E0277]: can't compare `{float}` with `{integer}`
 --> src/main.rs:4:36
  |
4 |     println!("too fast: {}", speed > limit);
  |                                    ^ no implementation for `{float} < {integer}` and `{float} > {integer}`
  |
  = help: the trait `PartialOrd<{integer}>` is not implemented for `{float}`
  = help: the following other types implement trait `PartialOrd<Rhs>`:
            f128
            f16
            f32
            f64
            i128
            i16
            i32
            i64
          and 8 others

error[E0308]: mismatched types
 --> src/main.rs:4:38
  |
4 |     println!("too fast: {}", speed > limit);
  |                                      ^^^^^ expected floating-point number, found integer

Some errors have detailed explanations: E0277, E0308.
For more information about an error, try `rustc --explain E0277`.
error: could not compile `comparing` (bin "comparing") due to 2 previous errors
```

Two errors about one mistake. The first, E0277, says a decimal (`{float}`) cannot be compared with a whole number (`{integer}`), with the arrow at the `>`. The second, E0308, "mismatched types", points at `limit` and says what rustc expected there: a floating-point number, because the left side is one. The fix is the same as in arithmetic: make both decimals, `let limit = 100.0;`.

## Decimals are rarely exactly equal

An `f64` cannot hold most decimal fractions exactly, so a sum can land a tiny bit off:

```rust
fn main() {
    let sum: f64 = 0.1 + 0.2;
    println!("{sum}");
    println!("{}", sum == 0.3);
    println!("{}", (sum - 0.3).abs() < 0.000001);
}
```

```console runnable
$ cargo run -q
0.30000000000000004
false
true
```

0.1 + 0.2 is 0.30000000000000004, so `== 0.3` is `false`. [[how-computers-store-data]] explains where the extra digits come from. For decimals, ask "are they close enough?" instead of "are they equal?": subtract one from the other, take the **absolute value** (the distance from zero, with any minus sign dropped) with the method `abs`, and check that it is tiny. The `: f64` on `sum` is there because `abs` needs to know the exact type of its number.

## Predict the output

```rust
fn main() {
    let points = 7;
    let target = 7;
    println!("{} {} {}", points == target, points < target, points <= target);
}
```

```quiz
id: predict-equal-and-less
question: What does this program print?
options:
  - text: "true false true"
    correct: true
  - text: "true true true"
    why: "7 is not less than 7, so `points < target` is `false`. Only `<=` includes the case where they are equal."
  - text: "true false false"
    why: "`<=` is true when the left is less or equal, and 7 equals 7."
explain: "Equal numbers make `==`, `<=` and `>=` true, and `<` and `>` false."
```

```rust
fn main() {
    println!("{}", 10 - 3 * 2 > 4);
}
```

```quiz
id: predict-arithmetic-first
question: What does this program print?
options:
  - text: "false"
    correct: true
  - text: "true"
    why: "That needs 10 - 3 to go first, which gives 14 > 4. But `*` goes first, then `-`, and the comparison last."
  - text: Nothing, it does not build
    why: "Arithmetic and comparison mix fine: the arithmetic runs first and gives a number to compare."
explain: "3 * 2 is 6, 10 - 6 is 4, and `4 > 4` is false: 4 is not greater than itself."
```

```rust
fn main() {
    let pages = 17;
    println!("{}", pages % 5 == 2);
}
```

```quiz
id: predict-remainder-compare
question: What does this program print?
options:
  - text: "true"
    correct: true
  - text: "false"
    why: "17 % 5 is 2, the remainder after three fives, so the comparison is `2 == 2`."
  - text: "2"
    why: The comparison runs after the remainder, and its answer is a `bool`, not a number.
explain: "`%` has higher precedence than `==`, so `17 % 5` is worked out first, 2, and then compared with 2."
```

```rust
fn main() {
    println!("{}", "cat" < "car");
}
```

```quiz
id: predict-text-order
question: What does this program print?
options:
  - text: "false"
    correct: true
  - text: "true"
    why: "`c` and `a` match, so the third letter decides: `t` comes after `r`."
  - text: Nothing, text cannot be compared with `<`
    why: Text compares in dictionary order, character by character.
explain: "\"car\" comes before \"cat\" in a dictionary, so \"cat\" is not less than \"car\"."
```

```rust
fn main() {
    println!("{}", 'Z' < 'a');
}
```

```quiz
id: predict-uppercase-first
question: What does this program print?
options:
  - text: "true"
    correct: true
  - text: "false"
    why: "Z is the last letter of the alphabet, but every uppercase letter comes before every lowercase one in the computer's order."
explain: "Characters are compared by the numbers they are stored as, and uppercase letters have the smaller numbers."
```

## Practice

```task
id: ride-height
title: At least 120 cm
goal: |
  A fairground ride lets on riders who are at least 120 cm tall. `~/lab/expressions-and-operators/ride_height` checks three riders, but it turns away the one who is exactly 120 cm. Fix the comparisons so that the program prints `119 cm may ride: false`, `120 cm may ride: true` and `135 cm may ride: true`, one per line, with no warnings. Keep the answers coming from comparisons with `min_height`, and leave the `min_height` line as it is: the check makes sure `true` and `false` are not written in the code, and it runs the program again with a limit of 135 cm.
hints:
  - "\"At least 120\" includes 120 itself."
  - "`>` is greater than; greater than or equal is `>=`."
folder: /home/learner/lab/expressions-and-operators/ride_height
setup: |
  @include shared/comparing.sh
checks:
  - name: The program lets on the riders of 120 cm and 135 cm
    run: sy-run /home/learner/lab/expressions-and-operators/ride_height
    expect: |-
      119 cm may ride: false
      120 cm may ride: true
      135 cm may ride: true
  - name: With a limit of 135 cm, only the 135 cm rider may ride
    run: |
      p=/home/learner/lab/expressions-and-operators/ride_height
      [ -e $p/Cargo.toml ] || { echo "There is no Cargo.toml in $p"; exit 0; }
      d=/var/cache/sy-grade/eo-ride-height
      mkdir -p $d && rm -rf $d/src && cp -r $p/Cargo.toml $p/src $d/
      sed -i 's/let min_height = 120;/let min_height = 135;/' $d/src/main.rs
      sy-run $d
    expect: |-
      119 cm may ride: false
      120 cm may ride: false
      135 cm may ride: true
  - name: src/main.rs does not write true or false itself
    run: grep -c -w -E 'true|false' /home/learner/lab/expressions-and-operators/ride_height/src/main.rs
    expect: "0"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/expressions-and-operators/ride_height
    expect: no warnings
solution: |
  cd /home/learner/lab/expressions-and-operators/ride_height
  cat > src/main.rs <<'RS'
  fn main() {
      // riders must be at least 120 cm tall
      let min_height = 120;

      let first = 119;
      let second = 120;
      let third = 135;

      println!("{first} cm may ride: {}", first >= min_height);
      println!("{second} cm may ride: {}", second >= min_height);
      println!("{third} cm may ride: {}", third >= min_height);
  }
  RS
  cargo run
```

```task
id: speed-limit
title: Compare like with like
goal: |
  `~/lab/expressions-and-operators/speed_limit` should say whether a car was going faster than the limit, but it does not build. Fix it so that it prints `speed 87.5, limit 100, too fast: false`, with no warnings. Keep `speed > limit` as the question: the check changes the speed and runs it again.
hints:
  - "Build it with `cargo build` and read the first error: what types are on each side of the `>`?"
  - "Write the limit as a decimal. `{}` prints `100.0` as `100`."
folder: /home/learner/lab/expressions-and-operators/speed_limit
setup: |
  @include shared/comparing.sh
checks:
  - name: The program prints too fast false for 87.5
    run: sy-run /home/learner/lab/expressions-and-operators/speed_limit
    expect: "speed 87.5, limit 100, too fast: false"
  - name: At 112.5 km/h, it prints too fast true
    run: |
      p=/home/learner/lab/expressions-and-operators/speed_limit
      [ -e $p/Cargo.toml ] || { echo "There is no Cargo.toml in $p"; exit 0; }
      d=/var/cache/sy-grade/eo-speed-limit
      mkdir -p $d && rm -rf $d/src && cp -r $p/Cargo.toml $p/src $d/
      sed -i 's/let speed = 87.5;/let speed = 112.5;/' $d/src/main.rs
      sy-run $d
    expect: "speed 112.5, limit 100, too fast: true"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/expressions-and-operators/speed_limit
    expect: no warnings
solution: |
  cd /home/learner/lab/expressions-and-operators/speed_limit
  cat > src/main.rs <<'RS'
  fn main() {
      // the limit on this road, in kilometres per hour
      let limit = 100.0;
      // the speed a camera measured
      let speed = 87.5;

      let too_fast = speed > limit;
      println!("speed {speed}, limit {limit}, too fast: {too_fast}");
  }
  RS
  cargo run
```

```mistakes Common mistakes
- **One `=` where you meant two.** `let right = guess = answer;` does not ask a question: it tries to change `guess`. It stops with ``error[E0277]: `()` doesn't implement `std::fmt::Display` `` at the `println!`, because changing a variable gives back the empty value `()`, which the lesson Expressions and statements explains. Write `guess == answer`.
- **Chaining two comparisons.** `1 <= day <= 7` is maths notation, not Rust. It stops with `error: comparison operators cannot be chained`, and the help shows the fix, `1 <= day && day <= 7`, which the next lesson teaches.
- **Comparing a decimal with a whole number.** `speed > limit` with `let limit = 100;` stops with ``error[E0277]: can't compare `{float}` with `{integer}` `` and E0308, mismatched types. Make both decimals.
- **Testing decimals for exact equality.** `0.1 + 0.2 == 0.3` is `false`. Check that the difference is tiny instead: `(sum - 0.3).abs() < 0.000001`.
- **The wrong side of the limit.** `age > 18` turns away an 18-year-old. Try the limit, one below it and one above it.
- **Comparing numbers kept as text.** `"10" < "9"` is `true`, because text is compared character by character.
```

## Words from this lesson

- **comparison operator**: an operator that asks a question about two values: `==`, `!=`, `<`, `>`, `<=` or `>=`.
- **`bool`**: the type of an answer to a yes-or-no question; its only values are `true` and `false`.
- **boundary**: the exact value at a limit, where `<` and `<=` give different answers.
- **absolute value**: a number's distance from zero, with any minus sign dropped; `abs` gives it.
