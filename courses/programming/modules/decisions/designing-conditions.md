---
id: designing-conditions
title: Designing conditions
summary: "A condition built from several parts is easy to get subtly wrong. A truth table lists every combination of inputs, so you can check a condition against the rule it is meant to follow, and De Morgan's laws let you turn a condition around and simplify it without changing what it means."
minutes: 30
objectives:
  - Turn a rule written in words into a condition with `&&`, `||` and `!`
  - Check a condition by writing out its truth table
  - Use parentheses where `&&` and `||` are mixed, and say which runs first without them
  - Simplify a condition with De Morgan's laws, and confirm the result with a truth table
sources:
  - title: The Rust Reference, Lazy boolean operators
    url: https://doc.rust-lang.org/reference/expressions/operator-expr.html#lazy-boolean-operators
  - title: The Rust Reference, Expression precedence
    url: https://doc.rust-lang.org/reference/expressions.html#expression-precedence
  - title: Primitive type bool
    url: https://doc.rust-lang.org/std/primitive.bool.html
resources:
  - title: Truth table
    url: https://en.wikipedia.org/wiki/Truth_table
    kind: article
    note: "Truth tables for `and`, `or` and `not`, and for conditions built from them."
  - title: De Morgan's laws
    url: https://en.wikipedia.org/wiki/De_Morgan%27s_laws
    kind: article
    note: The two laws this lesson uses, with pictures of why they hold.
---

## Rules in words, conditions in code

A web shop's rule says: "Free delivery on orders of 50 or more, and always for members." Another shop
says: "Free delivery on orders of 50 or more, or for members, but never for bulky items." Rules like these
are full of little words, "and", "or", "not", "but never", that people read loosely and programs read
exactly. Get one of them slightly wrong and the program still builds and runs: it just gives away free
delivery it should not, or refuses it to someone who should have it. This lesson is about designing a
condition so that it is right on every input, and checking that it is.

## The idea: a truth table

A condition made of several `bool` parts has only a few possible situations: each part is either `true`
or `false`. A **truth table**, which you met in [[expressions-and-operators]] for `&&` and `||` on their
own, lists every one of those combinations in a row, with what the whole condition gives for it. Here
is the first shop's rule, with "the order is 50 or more" as one part and "the customer is a member" as
the other:

| `total >= 50` | `is_member` | `total >= 50 \|\| is_member` | The rule in words says |
| --- | --- | --- | --- |
| `false` | `false` | `false` | pay for delivery |
| `false` | `true` | `true` | free: members always get it |
| `true` | `false` | `true` | free: a big order |
| `true` | `true` | `true` | free |

The column the code gives matches the column the rule says, row by row, so the condition is right. That
is the whole method: list every combination, work out the condition for each, and compare it with what
the rule means. Notice that the rule says "and always for members" but means "or": either reason is
enough on its own. Writing `&&` because the sentence said "and" would charge members for small orders,
and the second row of the table is where you would catch it.

Two parts give four rows. Each part you add doubles them, because every row so far comes once with the
new part `false` and once with it `true`: three parts give eight rows, four give sixteen. That is also
a hint: a condition with more than three or four parts is hard for anyone to check, and is better split
into named pieces.

## From words to code

Make this lesson's project and put the first shop's rule in it:

```console runnable
$ cd ~/lab/decisions
$ cargo new conditions
    Creating binary (application) `conditions` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd conditions
```

```rust
fn main() {
    let total = 35;
    let is_member = true;

    if total >= 50 || is_member {
        println!("Free delivery.");
    } else {
        println!("Delivery costs 5.");
    }
}
```

```console runnable
$ cargo run
   Compiling conditions v0.1.0 (/home/learner/lab/decisions/conditions)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/conditions`
Free delivery.
```

35 is less than 50, but `is_member` is `true`, and `||` needs only one side to be true. That is the
second row of the truth table.

When a part of a condition has a meaning of its own, give it a name. A `bool` is a value like any other,
so it can go in a variable. Replace `src/main.rs` with this:

```rust
fn main() {
    let age = 15;
    let is_weekend = true;

    let is_teenager = age >= 13 && age <= 19;

    if is_teenager && is_weekend {
        println!("Teen ticket: half price at weekends.");
    } else {
        println!("Normal ticket.");
    }
}
```

```console runnable
$ cargo run
   Compiling conditions v0.1.0 (/home/learner/lab/decisions/conditions)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/conditions`
Teen ticket: half price at weekends.
```

`is_teenager` holds `true` or `false`, worked out once from `age`, and the `if` now reads almost like the
rule in words. Names that start with `is_` or `has_` tell the reader the value is a `bool`.

Look at how "between 13 and 19" is written: two comparisons joined by `&&`, `age >= 13 && age <= 19`.
In school maths you might write `13 <= age <= 19`, but Rust will not take that. Try it:

```rust
fn main() {
    let age = 15;

    if 13 <= age <= 19 {
        println!("Teen ticket.");
    }
}
```

```console runnable
$ cargo run
   Compiling conditions v0.1.0 (/home/learner/lab/decisions/conditions)
error: comparison operators cannot be chained
 --> src/main.rs:4:11
  |
4 |     if 13 <= age <= 19 {
  |           ^^     ^^
  |
help: split the comparison into two
  |
4 |     if 13 <= age && age <= 19 {
  |                  ++++++

error[E0308]: mismatched types
 --> src/main.rs:4:21
  |
4 |     if 13 <= age <= 19 {
  |        ---------    ^^ expected `bool`, found integer
  |        |
  |        expected because this is `bool`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `conditions` (bin "conditions") due to 2 previous errors
```

Rust reads it as `(13 <= age) <= 19`: the first comparison gives a `bool`, and a `bool` cannot be
compared with the number 19. The first error says so in words and shows the fix; the second is the type
mismatch behind it.

The same thing happens with "the day is 6 or 7". In speech the "day is" carries over to the 7; in code it
does not:

```rust
fn main() {
    let day = 6;

    if day == 6 || 7 {
        println!("Weekend.");
    }
}
```

```console runnable
$ cargo run
   Compiling conditions v0.1.0 (/home/learner/lab/decisions/conditions)
error[E0308]: mismatched types
 --> src/main.rs:4:20
  |
4 |     if day == 6 || 7 {
  |        --------    ^ expected `bool`, found integer
  |        |
  |        expected because this is `bool`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `conditions` (bin "conditions") due to 1 previous error
```

Each side of `||` must be a whole question: `day == 6 || day == 7`.

## `&&` comes before `||`

A museum's rule: "Entry is free for children under 12 and for students, but not at weekends." Here are
two tries at writing it, for an 8-year-old on a Saturday. Put them in `src/main.rs` and run it:

```rust
fn main() {
    let age = 8;
    let is_student = false;
    let is_weekend = true;

    if age < 12 || is_student && !is_weekend {
        println!("first try: free entry");
    } else {
        println!("first try: pay at the desk");
    }

    if (age < 12 || is_student) && !is_weekend {
        println!("second try: free entry");
    } else {
        println!("second try: pay at the desk");
    }
}
```

```console runnable
$ cargo run
   Compiling conditions v0.1.0 (/home/learner/lab/decisions/conditions)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/conditions`
first try: free entry
second try: pay at the desk
```

The only difference is the parentheses, and the answers disagree. **Precedence**, the order in which
operators are worked out, is the reason. As you saw in [[expressions-and-operators]], `&&` is worked out
before `||`, the way `*` comes before `+`. So the first try means
`age < 12 || (is_student && !is_weekend)`: "free for any child, any day, or for a student on a weekday".
The weekend rule only reaches the students. The second try puts its parentheses around the "or", so "but
not at weekends" covers everyone.

A truth table with three parts, "child" for `age < 12`, shows exactly where the two disagree:

| child | `is_student` | `is_weekend` | first try | second try |
| --- | --- | --- | --- | --- |
| `false` | `false` | `false` | `false` | `false` |
| `false` | `false` | `true` | `false` | `false` |
| `false` | `true` | `false` | `true` | `true` |
| `false` | `true` | `true` | `false` | `false` |
| `true` | `false` | `false` | `true` | `true` |
| `true` | `false` | `true` | **`true`** | `false` |
| `true` | `true` | `false` | `true` | `true` |
| `true` | `true` | `true` | **`true`** | `false` |

Six rows agree, so a test that happened to use one of those would never find the bug. Only the two rows
with a child at the weekend show it. The rule for you: **whenever `&&` and `||` are in the same
condition, write the parentheses**, even where precedence would happen to do the right thing. Then nobody
has to remember the order to read it.

## Turning a condition around: De Morgan's laws

Sometimes you have a condition and need its opposite. A shop is closed on Sundays and on holidays, so it
is closed when `is_sunday || is_holiday`. When is it open? When that is not true:
`!(is_sunday || is_holiday)`. In words, "open when it is not Sunday and not a holiday",
`!is_sunday && !is_holiday`. Both say the same thing, and a program can prove it by printing both for
every row. Put it in `src/main.rs` and run it:

```rust
fn main() {
    println!("sunday | holiday | !(sunday || holiday) | !sunday && !holiday");

    let sunday = false;
    let holiday = false;
    println!("{:6} | {:7} | {:20} | {}", sunday, holiday, !(sunday || holiday), !sunday && !holiday);

    let holiday = true;
    println!("{:6} | {:7} | {:20} | {}", sunday, holiday, !(sunday || holiday), !sunday && !holiday);

    let sunday = true;
    let holiday = false;
    println!("{:6} | {:7} | {:20} | {}", sunday, holiday, !(sunday || holiday), !sunday && !holiday);

    let holiday = true;
    println!("{:6} | {:7} | {:20} | {}", sunday, holiday, !(sunday || holiday), !sunday && !holiday);
}
```

```console runnable
$ cargo run
   Compiling conditions v0.1.0 (/home/learner/lab/decisions/conditions)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/conditions`
sunday | holiday | !(sunday || holiday) | !sunday && !holiday
false  | false   | true                 | true
false  | true    | false                | false
true   | false   | false                | false
true   | true    | false                | false
```

The program reuses the names `sunday` and `holiday` with new `let`s, shadowing them as in
[[variables-and-state]], and `{:6}` pads each value to a width so the columns line up, as in
[[values-and-types]]. The last two columns match in every row. (In [[repetition]] you will write a table
like this with a loop instead of four copies of the same line.)

This is the first of **De Morgan's laws**, named after the mathematician Augustus De Morgan. There are
two, and they are worth knowing by heart:

| This | is the same as | In words |
| --- | --- | --- |
| `!(a \|\| b)` | `!a && !b` | "not either of them" is "not this, and not that" |
| `!(a && b)` | `!a \|\| !b` | "not both" is "not this, or not that" |

To turn a condition around: put `!` on each part, and swap `&&` with `||`. For a comparison, the `!` turns
into the opposite comparison: the opposite of `<` is `>=`, of `>` is `<=`, and of `==` is `!=`. So the
opposite of "a child or a student", `age < 12 || is_student`, is `age >= 12 && !is_student`.

## Simplifying a condition

A condition can be right and still hard to read. These changes keep its meaning, row for row, and make it
shorter:

| Instead of | write | Why |
| --- | --- | --- |
| `is_open == true` | `is_open` | `is_open` is already `true` or `false` |
| `is_open == false` | `!is_open` | the same, turned around |
| `!(age >= 18)` | `age < 18` | the opposite comparison |
| `!(!is_open)` | `is_open` | two "not"s cancel out |
| `!(!is_sunday && !is_holiday)` | `is_sunday \|\| is_holiday` | De Morgan's law, then the "not"s cancel |

After you simplify, check: write the truth table of the old condition and the new one, and every row must
match. If one row differs, the two are not the same condition.

## Check yourself

````quiz
id: age-and-id
question: |
  What does this program print?

  ```rust
  fn main() {
      let age = 16;
      let has_id = false;

      if age >= 18 || has_id && age >= 16 {
          println!("You may enter.");
      } else {
          println!("Come back with an adult.");
      }
  }
  ```
options:
  - text: "`Come back with an adult.`"
    correct: true
  - text: "`You may enter.`"
    why: "`&&` comes first: `has_id && age >= 16` is `false && true`, which is `false`. And `16 >= 18` is `false` too."
explain: "It means `age >= 18 || (has_id && age >= 16)`, and both sides of the `||` are `false`."
````

````quiz
id: rain-or-cold
question: |
  What does this program print?

  ```rust
  fn main() {
      let raining = true;
      let cold = false;

      if !(raining || cold) {
          println!("Go for a walk.");
      } else {
          println!("Stay in and read.");
      }
  }
  ```
options:
  - text: "`Stay in and read.`"
    correct: true
  - text: "`Go for a walk.`"
    why: "`raining || cold` is `true`, and `!` turns it into `false`."
explain: "What is inside the parentheses is worked out first, then `!`. By De Morgan, the condition is `!raining && !cold`: not raining and not cold."
````

```quiz
id: truth-row
question: "In the truth table of `is_member && !is_bulky`, which row is the only one that gives `true`?"
options:
  - text: "`is_member` is `true`, `is_bulky` is `false`"
    correct: true
  - text: "`is_member` is `true`, `is_bulky` is `true`"
    why: "`!is_bulky` is then `false`, and `&&` needs both sides true."
  - text: "`is_member` is `false`, `is_bulky` is `false`"
    why: "`&&` needs `is_member` to be `true`."
explain: "`&&` is true in one row of four: the one where both of its sides are true."
```

```quiz
id: opposite-of-over
question: "Which condition is the same as `!(price > 100)`?"
options:
  - text: "`price <= 100`"
    correct: true
  - text: "`price < 100`"
    why: "A price of exactly 100 is not over 100, so the opposite must include 100."
  - text: "`price > -100`"
    why: "`!` turns the comparison around; it does not change the number's sign."
explain: "The opposite of `>` is `<=`: every number is either more than 100 or at most 100, never both."
```

```quiz
id: not-both
question: "By De Morgan's laws, which condition is the same as `!(has_ticket && has_id)`?"
options:
  - text: "`!has_ticket || !has_id`"
    correct: true
  - text: "`!has_ticket && !has_id`"
    why: "That is \"neither\". Someone with a ticket but no ID is \"not both\", but not \"neither\"."
  - text: "`has_ticket || has_id`"
    why: Turning a condition around puts `!` on every part, as well as swapping the operator.
explain: "\"Not both\" means at least one is missing: put `!` on each part and swap `&&` for `||`."
```

```quiz
id: chained-comparison
question: "What happens when you build `if 0 <= level <= 10 { ... }`?"
options:
  - text: "It does not build: comparison operators cannot be chained"
    correct: true
  - text: "It works as in maths, true when `level` is from 0 to 10"
    why: "Rust reads it as `(0 <= level) <= 10`, which compares a `bool` with a number."
  - text: "It builds, but is always `true`"
    why: "It never gets that far: the compiler stops with an error, and suggests `0 <= level && level <= 10`."
explain: "Write the two comparisons separately and join them: `level >= 0 && level <= 10`."
```

````mistakes Mistakes beginners make here
- **A range written as in maths.** `13 <= age <= 19` stops the build:
  ```text
  error: comparison operators cannot be chained
  help: split the comparison into two
  4 |     if 13 <= age && age <= 19 {
  ```
- **Leaving the variable out of the second half.** `day == 6 || 7` gives
  ```text
  error[E0308]: mismatched types
  4 |     if day == 6 || 7 {
    |        --------    ^ expected `bool`, found integer
  ```
  Each side of `||` and `&&` must be a whole question: `day == 6 || day == 7`.
- **The words `and`, `or` and `not`.** Some languages use them; Rust does not:
  ```text
  error: `or` is not a logical operator
    = note: unlike in e.g., Python and PHP, `&&` and `||` are used for logical operators
  help: use `||` to perform logical disjunction
  ```
- **Mixing `&&` and `||` without parentheses.** It builds, and `&&` quietly goes first. The museum's first
  try let children in free at weekends. Write the parentheses every time.
- **Turning only half a condition around.** The opposite of `a || b` is `!a && !b`, not `!a || !b`. Put
  `!` on every part and swap the operator, then check with a truth table.
- **Testing one row.** A condition can be right in six rows of eight and wrong in the other two. Try every
  combination, or at least every row where the answer should change.
````

## Practice

The checks change the `let` lines to try every row of the truth table, so keep those lines.

```task
id: bulky-delivery
title: Never free for bulky items
goal: |
  The rule in `~/lab/decisions/free_delivery` is: "Free delivery on orders of 50 or more, or for members, but never for bulky items." The program gives a bulky 80 order free delivery. Fix its condition so that it follows the rule for every total, membership and bulkiness, printing `free delivery` or `delivery costs 5`; for the values in the program that is `delivery costs 5`. Keep the three `let` lines and leave no warnings.
hints:
  - "`&&` is worked out before `||`. What does the condition mean with parentheses around the part that goes first?"
  - "\"But never for bulky items\" applies to the whole \"50 or more, or a member\" part. Put parentheses around that part."
folder: /home/learner/lab/decisions/free_delivery
setup: |
  @include shared/designing-conditions.sh
checks:
  - name: A bulky order of 80 pays for delivery
    run: sy-run /home/learner/lab/decisions/free_delivery
    expect: delivery costs 5
  - name: It follows the rule in every row
    run: |
      @include shared/cases.sh
      cases /home/learner/lab/decisions/free_delivery total=49,is_member=false,is_bulky=false total=50,is_member=false,is_bulky=false total=20,is_member=true,is_bulky=false total=80,is_member=true,is_bulky=false total=20,is_member=false,is_bulky=true total=80,is_member=false,is_bulky=true total=20,is_member=true,is_bulky=true total=80,is_member=true,is_bulky=true
    expect: |-
      when total is 49, is_member is false, is_bulky is false: delivery costs 5
      when total is 50, is_member is false, is_bulky is false: free delivery
      when total is 20, is_member is true, is_bulky is false: free delivery
      when total is 80, is_member is true, is_bulky is false: free delivery
      when total is 20, is_member is false, is_bulky is true: delivery costs 5
      when total is 80, is_member is false, is_bulky is true: delivery costs 5
      when total is 20, is_member is true, is_bulky is true: delivery costs 5
      when total is 80, is_member is true, is_bulky is true: delivery costs 5
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/decisions/free_delivery
    expect: no warnings
solution: |
  cd /home/learner/lab/decisions/free_delivery
  cat > src/main.rs <<'RS'
  fn main() {
      let total = 80;
      let is_member = false;
      let is_bulky = true;

      if (total >= 50 || is_member) && !is_bulky {
          println!("free delivery");
      } else {
          println!("delivery costs 5");
      }
  }
  RS
  cargo run
```

```task
id: simplify-shop-hours
title: Say it simply
goal: |
  `~/lab/decisions/shop_hours` is right, but its condition, `!(!is_sunday && !is_holiday) == true`, takes a while to read. The shop is closed on Sundays and on holidays. Rewrite the condition so that it has no `!` and no `== true` or `== false` in it, and still prints `closed today` or `open from 9 to 6` exactly as before for all four combinations. Keep the two `let` lines and leave no warnings.
hints:
  - "`something == true` is just `something`."
  - "By De Morgan's laws, `!(!a && !b)` is `!!a || !!b`, and two `!`s cancel out."
folder: /home/learner/lab/decisions/shop_hours
setup: |
  @include shared/designing-conditions.sh
checks:
  - name: It is closed on a Sunday
    run: sy-run /home/learner/lab/decisions/shop_hours
    expect: closed today
  - name: It gives the same answer in all four rows
    run: |
      @include shared/cases.sh
      cases /home/learner/lab/decisions/shop_hours is_sunday=false,is_holiday=false is_sunday=false,is_holiday=true is_sunday=true,is_holiday=false is_sunday=true,is_holiday=true
    expect: |-
      when is_sunday is false, is_holiday is false: open from 9 to 6
      when is_sunday is false, is_holiday is true: closed today
      when is_sunday is true, is_holiday is false: closed today
      when is_sunday is true, is_holiday is true: closed today
  - name: "Lines with a ! (not counting println!), then lines with == true or == false"
    run: |
      grep -c -E '(^|[^A-Za-z0-9_])![A-Za-z_(]' /home/learner/lab/decisions/shop_hours/src/main.rs
      grep -c -E '== *(true|false)' /home/learner/lab/decisions/shop_hours/src/main.rs
    expect: |-
      0
      0
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/decisions/shop_hours
    expect: no warnings
solution: |
  cd /home/learner/lab/decisions/shop_hours
  cat > src/main.rs <<'RS'
  fn main() {
      let is_sunday = true;
      let is_holiday = false;

      if is_sunday || is_holiday {
          println!("closed today");
      } else {
          println!("open from 9 to 6");
      }
  }
  RS
  cargo run
```

## Words from this lesson

- **truth table**: a table with one row for every combination of `true` and `false` in a condition's parts, and what the condition gives for each.
- **combination**: one way of setting every part; n parts have 2 × 2 × ... × 2 (n times) combinations.
- **precedence**: the order operators are worked out in; `!` first, then comparisons, then `&&`, then `||`.
- **De Morgan's laws**: `!(a || b)` is `!a && !b`, and `!(a && b)` is `!a || !b`.
- **opposite comparison**: the comparison that is true exactly when another is false: `<` and `>=`, `>` and `<=`, `==` and `!=`.
- **simplify**: rewrite a condition shorter without changing its answer in any row.
