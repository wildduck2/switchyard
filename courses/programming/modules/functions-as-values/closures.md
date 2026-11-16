---
id: closures
title: Closures
summary: "A function is a value: you can keep it in a variable and hand it to another function. A closure is a small function with no name, written right where it is needed, that can use the variables around it. With closures, one counting function can count with any test you give it."
minutes: 40
objectives:
  - Keep a function in a variable and pass it to another function as a parameter
  - Write a closure as `|parameters| body`, with or without types, and call it
  - Use a variable from around a closure inside it, and say why a function made with `fn` cannot
  - Read the errors for a closure called with the wrong type, the wrong number of parameters, or without `mut`
sources:
  - title: The Rust Programming Language, Closures
    url: https://doc.rust-lang.org/book/ch13-01-closures.html
  - title: Rust by Example, Closures
    url: https://doc.rust-lang.org/rust-by-example/fn/closures.html
  - title: Struct std::vec::Vec, method retain
    url: https://doc.rust-lang.org/std/vec/struct.Vec.html#method.retain
  - title: Error code E0434
    url: https://doc.rust-lang.org/error_codes/E0434.html
resources:
  - title: Rust by Example, Capturing
    url: https://doc.rust-lang.org/rust-by-example/fn/closures/capture.html
    kind: guide
    note: More small programs that show how a closure uses the variables around it.
  - title: Rust by Example, As input parameters
    url: https://doc.rust-lang.org/rust-by-example/fn/closures/input_parameters.html
    kind: guide
    note: "Functions that take a closure, and the three kinds of closure, `Fn`, `FnMut` and `FnOnce`, for when you want more."
---

In [[lists]] you wrote `count_below(list, limit)`, which counts the temperatures below a limit. Next, someone asks how many days were above 20, how many were between 10 and 20, and how many were an even number of degrees. Each answer is the same loop with a different test inside its `if`. Four copies of a loop that differ in one line are four places to fix the next bug. What you want is one counting function, and a way to hand it the test.

## A function is a value

Up to now a function was something you call. In Rust, as in most languages, a function is also a value, the way a number is. Used as a **function value**, its name is written without the brackets after it, and it can be kept in a variable or handed to another function.

```rust
fn is_frosty(t: i32) -> bool {
    t < 0
}

fn main() {
    let check = is_frosty;
    println!("is -3 frosty? {}", check(-3));
    println!("is 4 frosty? {}", check(4));
}
```

```console
$ cargo run
   Compiling weather v0.1.0 (/home/learner/lab/functions-as-values/weather)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/weather`
is -3 frosty? true
is 4 frosty? false
```

- `let check = is_frosty;` has no brackets after `is_frosty`, so it does not call the function. It puts the function itself into `check`.
- `check(-3)` calls whatever function `check` holds, here `is_frosty`, with `-3`. The brackets are what call it.

```tip Run the examples yourself
Each example in this module is a whole `src/main.rs`. To run one, make a project in `~/lab/functions-as-values` (`mkdir -p ~/lab/functions-as-values` first if the folder is not there) with `cargo new` and the name its `Compiling` line shows, such as `cargo new weather`. Replace `src/main.rs` with the example and type `cargo run` in the project's folder. The tasks make their own projects, under other names, so yours never get in their way.
```

### Handing a function to a function

If a function is a value, it can be a parameter. Here is the counting function, written once, with the test as its second parameter:

```rust
fn count_matching(temps: &[i32], test: impl Fn(i32) -> bool) -> usize {
    let mut count = 0;
    for t in temps {
        if test(*t) {
            count += 1;
        }
    }
    count
}

fn is_frosty(t: i32) -> bool {
    t < 0
}

fn is_warm(t: i32) -> bool {
    t > 20
}

fn main() {
    // the midday temperature of each day for two weeks, in degrees Celsius
    let temps = [4, -2, 0, 22, 25, -5, 18, 21, 7, -1, 30, 15, 9, 24];
    println!("frosty days: {}", count_matching(&temps, is_frosty));
    println!("warm days: {}", count_matching(&temps, is_warm));
}
```

```console
$ cargo run
   Compiling weather v0.1.0 (/home/learner/lab/functions-as-values/weather)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/weather`
frosty days: 3
warm days: 5
```

- `test: impl Fn(i32) -> bool` is the type of the parameter `test`. Read it as "anything that can be called like a function that takes one `i32` and gives back a `bool`". **`Fn`**, with a capital F, is Rust's name for "can be called". What the word `impl` adds is the subject of the last lesson of this module; until then, read the whole type as that sentence.
- `test(*t)` calls the test on one temperature. `*t` is the number behind the reference `t`, as in [[lists]].
- `count_matching(&temps, is_frosty)` hands over the function by its name, with no brackets. On that call, every `test(*t)` runs `is_frosty`; on the next, `is_warm`.

```text
count_matching(&temps, is_frosty)
                          |
                          v
fn count_matching(temps, test)        on this call, test is is_frosty
    for each t:   test(t)?   runs   is_frosty(t)?   which is   t < 0 ?
```

-2, -5 and -1 are below 0, so 3 days are frosty; 22, 25, 21, 30 and 24 are above 20, so 5 are warm. A function that takes another function as a parameter, like `count_matching`, is called a **higher-order function**. You are about to meet many of them.

## Closures: a function without a name

Writing a whole `fn`, with a name, for a test as small as `t > 20` that you use once is a lot of typing. A **closure** is a function with no name, written right where it is used. Its parameters go between two bars, `|` and `|`, and its body comes after them:

```text
|t|  t < 0
 ^   ^^^^^
 |   the body: what the closure gives back
 the parameters, between two bars
```

With closures, the program needs no `is_frosty` or `is_warm`, and asking a new question costs one line:

```rust
fn count_matching(temps: &[i32], test: impl Fn(i32) -> bool) -> usize {
    let mut count = 0;
    for t in temps {
        if test(*t) {
            count += 1;
        }
    }
    count
}

fn main() {
    let temps = [4, -2, 0, 22, 25, -5, 18, 21, 7, -1, 30, 15, 9, 24];
    println!("frosty days: {}", count_matching(&temps, |t| t < 0));
    println!("warm days: {}", count_matching(&temps, |t| t > 20));
    println!("mild days: {}", count_matching(&temps, |t| t >= 10 && t <= 20));
    println!("even days: {}", count_matching(&temps, |t| t % 2 == 0));
}
```

```console
$ cargo run
   Compiling weather v0.1.0 (/home/learner/lab/functions-as-values/weather)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/weather`
frosty days: 3
warm days: 5
mild days: 2
even days: 7
```

- `|t| t < 0` is a closure with one parameter, `t`, that gives back `t < 0`. It is written inside the call, where the test is needed.
- You did not write `t`'s type. `count_matching` asks for something that takes an `i32`, so Rust works out that `t` is an `i32`.
- 18 and 15 are between 10 and 20. The even days are 4, -2, 0, 22, 18, 30 and 24: 7 of them, because -2 and 0 leave a remainder of 0 too.

### Types and longer bodies

You may write the types anyway, as you would for a `fn`, and a body longer than one expression goes in curly brackets. A closure can also be kept in a variable and called by that name:

```rust
fn main() {
    let is_hot = |t: i32| -> bool { t > 28 };
    let feels_like = |t| t - 3;
    println!("is 30 hot? {}", is_hot(30));
    println!("10 feels like {}", feels_like(10));
}
```

```console
$ cargo run
   Compiling weather v0.1.0 (/home/learner/lab/functions-as-values/weather)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/weather`
is 30 hot? true
10 feels like 7
```

- `|t: i32| -> bool { t > 28 }` spells everything out: the parameter's type, the type it gives back after `->`, and a block for the body.
- `|t| t - 3` spells nothing out. Its first call, `feels_like(10)`, settles that `t` is a whole number. From then on it is fixed: calling `feels_like(2.5)` afterwards is an error, shown in the mistakes below.
- A closure with no parameters has its two bars side by side, `|| println!("ding")`.

## A closure can use the variables around it

Here is the real difference between a closure and a `fn`. A closure can use the variables of the code it is written in:

```rust
fn count_matching(temps: &[i32], test: impl Fn(i32) -> bool) -> usize {
    let mut count = 0;
    for t in temps {
        if test(*t) {
            count += 1;
        }
    }
    count
}

fn main() {
    let temps = [4, -2, 0, 22, 25, -5, 18, 21, 7, -1, 30, 15, 9, 24];
    let limit = 24;
    println!("days over {}: {}", limit, count_matching(&temps, |t| t > limit));
    let limit = 10;
    println!("days over {}: {}", limit, count_matching(&temps, |t| t > limit));
}
```

```console
$ cargo run
   Compiling weather v0.1.0 (/home/learner/lab/functions-as-values/weather)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/weather`
days over 24: 2
days over 10: 7
```

- `|t| t > limit` has one parameter, `t`, and it also uses `limit`, a variable of `main`. When a closure uses a variable from around it, it **captures** it. This one borrows `limit` to read it, the lending of [[memory-and-ownership]].
- The second `let limit = 10;` makes a new variable with the same name, the shadowing of [[variables-and-state]], and the second closure captures that one.
- `count_matching` never sees `limit`. It calls `test` with one temperature, and the closure brings its own `limit` along.

```text
main's variables                       the closure |t| t > limit
+--------+-------------------------+
| temps  | [4, -2, 0, 22, 25, ...] |
| limit  | 24                      | <---- read each time the closure runs
+--------+-------------------------+
```

A function made with `fn` cannot do this, even one written inside `main`:

```rust
fn count_matching(temps: &[i32], test: impl Fn(i32) -> bool) -> usize {
    let mut count = 0;
    for t in temps {
        if test(*t) {
            count += 1;
        }
    }
    count
}

fn main() {
    let temps = [4, -2, 0, 22, 25, -5, 18, 21, 7, -1, 30, 15, 9, 24];
    let limit = 24;
    fn over_limit(t: i32) -> bool {
        t > limit
    }
    println!("days over {}: {}", limit, count_matching(&temps, over_limit));
}
```

```console
$ cargo run
   Compiling weather v0.1.0 (/home/learner/lab/functions-as-values/weather)
error[E0434]: can't capture dynamic environment in a fn item
  --> src/main.rs:15:13
   |
15 |         t > limit
   |             ^^^^^
   |
   = help: use the `|| { ... }` closure form instead

For more information about this error, try `rustc --explain E0434`.
error: could not compile `weather` (bin "weather") due to 1 previous error
```

Read it with the method of [[errors-and-debugging]]: the error is E0434, at line 15, under `limit`. The **environment** of a piece of code is the set of variables around it, and "can't capture dynamic environment in a fn item" means a `fn` cannot use them. A `fn` sees only its own parameters and its own variables, wherever it is written. The help says what to do: use a closure. Rust is not unusual here; in most languages, the thing that can capture is the one called a closure, because it "closes over" the variables it uses.

## Closures in Rust's own library

Many of the methods Rust gives you take a closure. A vector's `retain` keeps the items for which a closure says `true` and removes the others. A weather station writes `-999` when its sensor fails; `retain` throws those readings out:

```rust
fn main() {
    let mut readings = vec![12, -999, 15, 11, -999, 14];
    println!("before: {:?}", readings);
    readings.retain(|r| *r != -999);
    println!("after: {:?}", readings);
}
```

```console
$ cargo run
   Compiling weather v0.1.0 (/home/learner/lab/functions-as-values/weather)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/weather`
before: [12, -999, 15, 11, -999, 14]
after: [12, 15, 11, 14]
```

`retain` lends each item to the closure without handing it over, so `r` is a reference, `&i32`, and `*r` is the number, as in a `for` loop over `&list`. `retain` changes the vector in place, so `readings` is `mut`. The rest of this module is full of methods like this one.

## A closure that changes something

A closure can change a variable it captured. Then calling it changes something, and Rust asks you to say so with `mut` on the closure's own name:

```rust
fn main() {
    let mut alarms = 0;
    let mut alarm = |t: i32| {
        if t > 28 {
            alarms += 1;
        }
    };
    alarm(30);
    alarm(25);
    alarm(31);
    println!("alarms: {}", alarms);
}
```

```console
$ cargo run
   Compiling weather v0.1.0 (/home/learner/lab/functions-as-values/weather)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/weather`
alarms: 2
```

`alarms` is `mut` because it changes, and `alarm` is `mut` because calling it is what changes it. Leave out the second `mut`, and rustc says so (it is in the mistakes below). You will need this less than you might think: most closures you hand to other functions only look at values, like every test in this lesson.

## Check yourself

```rust
fn main() {
    let limit = 3;
    let over = |n: i32| n > limit;
    let limit = 10;
    println!("{} {}", over(5), 5 > limit);
}
```

```quiz
id: predict-captured-limit
question: What does this program print?
options:
  - text: "`true false`"
    correct: true
  - text: "`false false`"
    why: "The closure captured the `limit` that existed when it was written, 3. The second `let` made a new variable; it did not change the first."
  - text: "`true true`"
    why: "`5 > limit` is outside the closure, so it uses the newest `limit`, 10."
  - text: It does not build, because `limit` is used after it is shadowed
    why: Shadowing is allowed. Each `limit` is its own variable, and the closure keeps using the one it captured.
explain: "`over(5)` compares 5 with the captured 3, `true`; `5 > limit` compares 5 with the new `limit`, 10, `false`."
```

```rust
fn apply_twice(f: impl Fn(i32) -> i32, x: i32) -> i32 {
    f(f(x))
}

fn main() {
    let add_tip = |bill| bill + 5;
    println!("{}", apply_twice(add_tip, 20));
    println!("{}", apply_twice(|n| n * 3, 2));
}
```

```quiz
id: predict-apply-twice
question: What does this program print? (Two lines.)
options:
  - text: "`30`, then `18`"
    correct: true
  - text: "`25`, then `6`"
    why: "`apply_twice` calls `f` twice: `f(f(x))` is `f` of `f(x)`."
  - text: "`30`, then `12`"
    why: "2 times 3 is 6, and 6 times 3 is 18. The closure multiplies; it does not add."
  - text: "`40`, then `36`"
    why: "Each call adds 5 or multiplies by 3, once per call: 20, 25, 30 and 2, 6, 18."
explain: "`add_tip` turns 20 into 25 and then 30. `|n| n * 3` turns 2 into 6 and then 18."
```

```rust
fn count_matching(list: &[i32], test: impl Fn(i32) -> bool) -> usize {
    let mut count = 0;
    for n in list {
        if test(*n) {
            count += 1;
        }
    }
    count
}

fn main() {
    let list = [10, 3, 15, -5, 0, 7];
    println!("{}", count_matching(&list, |n| n % 5 == 0));
}
```

```quiz
id: predict-count-multiples
question: What does this program print?
options:
  - text: "`4`"
    correct: true
  - text: "`2`"
    why: "10 and 15 pass, but so do -5 and 0: each leaves a remainder of 0 when divided by 5."
  - text: "`3`"
    why: "0 % 5 is 0, so 0 passes the test too."
  - text: "`6`"
    why: "3 and 7 leave remainders of 3 and 2, so they fail the test."
explain: "10, 15, -5 and 0 are multiples of 5."
```

```quiz
id: fn-or-closure
question: "Inside `main`, `let limit = 24;` is followed by a test written with `fn`, `fn over(t: i32) -> bool { t > limit }`. What happens?"
options:
  - text: "It does not build: E0434, can't capture dynamic environment in a fn item"
    correct: true
  - text: "It builds, because `over` is written inside `main`, next to `limit`"
    why: "Where a `fn` is written does not matter: it sees only its parameters and its own variables."
  - text: "It builds, and `limit` is 0 inside `over`"
    why: "Rust never makes up a value for a variable. A `fn` cannot see `limit` at all."
explain: "Only a closure can capture: `let over = |t| t > limit;`."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their packages in `~/lab/functions-as-values`, if they are not there yet: a program, `hot_days`, and a library, `matching`.

```task
id: fix-hot-days
title: Hot and cold days
goal: |
  `~/lab/functions-as-values/hot_days` should count the hot days, those above `hot`, but its test is a `fn` that tries to use a variable of `main`, and it does not build. Fix it with a closure, then add a second line that counts the cold days, those below a new variable `cold` of 10, with another closure. Keep only the two functions there are, `count_matching` and `main`, so that it prints:

      hot days: 3
      cold days: 2

  with no warnings.
hints:
  - "A closure can use `hot`; a `fn` cannot. `|t| t > hot` is the whole test."
  - "Delete the `fn is_hot` and write the closure in the call: `count_matching(&temps, |t| t > hot)`."
  - "For the second line, `let cold = 10;` and a closure `|t| t < cold`."
folder: /home/learner/lab/functions-as-values/hot_days
setup: |
  @include shared/closures.sh
checks:
  - name: The program counts the hot and the cold days
    run: sy-run /home/learner/lab/functions-as-values/hot_days
    expect: |-
      hot days: 3
      cold days: 2
  - name: src/main.rs has only the functions count_matching and main
    run: grep -c -w fn /home/learner/lab/functions-as-values/hot_days/src/main.rs
    expect: "2"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/functions-as-values/hot_days
    expect: no warnings
solution: |
  cd /home/learner/lab/functions-as-values/hot_days
  cat > src/main.rs <<'RS'
  // Counts the temperatures that pass a test.
  fn count_matching(temps: &[i32], test: impl Fn(i32) -> bool) -> usize {
      let mut count = 0;
      for t in temps {
          if test(*t) {
              count += 1;
          }
      }
      count
  }

  fn main() {
      // the midday temperature of each day, in degrees Celsius
      let temps = [12, 31, 27, 8, 33, 19, 25, 6];
      let hot = 26;
      let cold = 10;
      println!("hot days: {}", count_matching(&temps, |t| t > hot));
      println!("cold days: {}", count_matching(&temps, |t| t < cold));
  }
  RS
  cargo run
```

```task
id: count-and-keep
title: Count and keep with any test
goal: |
  `~/lab/functions-as-values/matching` is a library with two functions whose bodies are `todo!()`. Each takes a list and a test. Write both bodies, with no warnings:

  - `count_matching(list, test)` gives how many items pass the test;
  - `keep_matching(list, test)` gives a new vector of the items that pass, in the order they came.

  The checks call them with closures of their own, some of which capture a variable, such as `keep_matching(&marks, |m| m >= pass)`.
hints:
  - "Both loop over `list`. Each turn, `test(*n)` asks the test about one item."
  - "`count_matching` adds 1 to a `mut` counter when the test says `true`; `keep_matching` pushes `*n` onto a `mut` vector."
folder: /home/learner/lab/functions-as-values/matching
setup: |
  @include shared/closures.sh
checks:
  - name: count_matching counts the items that pass
    run: |
      sy-test /home/learner/lab/functions-as-values/matching <<'RS'
      use matching::count_matching;

      #[test]
      fn counts() {
          assert_eq!(count_matching(&[4, -2, 0, -5, 1], |t| t < 0), 2);
          assert_eq!(count_matching(&[1, 2, 3, 4, 5, 6], |n| n % 2 == 0), 3);
          assert_eq!(count_matching(&[], |n| n > 0), 0);
      }

      #[test]
      fn counts_with_a_captured_limit() {
          let limit = 3;
          assert_eq!(count_matching(&[1, 5, 3, 8], |n| n > limit), 2);
      }
      RS
    expect: ok
  - name: keep_matching keeps the items that pass, in order
    run: |
      sy-test /home/learner/lab/functions-as-values/matching <<'RS'
      use matching::keep_matching;

      #[test]
      fn keeps_in_order() {
          assert_eq!(keep_matching(&[4, -2, 0, -5, 1, -1], |t| t < 0), vec![-2, -5, -1]);
          assert_eq!(keep_matching(&[1, 2], |n| n > 5), Vec::<i32>::new());
      }

      #[test]
      fn keeps_with_a_captured_limit() {
          let pass = 50;
          assert_eq!(keep_matching(&[72, 45, 50, 38, 91], |m| m >= pass), vec![72, 50, 91]);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/functions-as-values/matching
    expect: no warnings
solution: |
  cd /home/learner/lab/functions-as-values/matching
  cat > src/lib.rs <<'RS'
  // How many items of the list pass the test.
  pub fn count_matching(list: &[i32], test: impl Fn(i32) -> bool) -> usize {
      let mut count = 0;
      for n in list {
          if test(*n) {
              count += 1;
          }
      }
      count
  }

  // A new list of the items that pass the test, in the order they came.
  pub fn keep_matching(list: &[i32], test: impl Fn(i32) -> bool) -> Vec<i32> {
      let mut kept = Vec::new();
      for n in list {
          if test(*n) {
              kept.push(*n);
          }
      }
      kept
  }
  RS
  cargo build
```

````mistakes Common mistakes with closures
- **Using a variable of `main` in a `fn`.** Only a closure can capture:

  ```text
  error[E0434]: can't capture dynamic environment in a fn item
    --> src/main.rs:15:13
     |
  15 |         t > limit
     |             ^^^^^
     |
     = help: use the `|| { ... }` closure form instead
  ```

  Turn the `fn` into a closure, `let over_limit = |t| t > limit;`, or pass `limit` to the `fn` as a parameter.
- **Calling the function instead of handing it over.** `count_matching(&temps, is_frosty())` calls `is_frosty` with nothing, and hands over a `bool`, not a test:

  ```text
  error[E0061]: this function takes 1 argument but 0 arguments were supplied
    --> src/main.rs:17:56
     |
  17 |     println!("frosty days: {}", count_matching(&temps, is_frosty()));
     |                                                        ^^^^^^^^^-- argument #1 of type `i32` is missing
  ...
  error[E0277]: expected an `Fn(i32)` closure, found `bool`
  ```

  Drop the brackets: `count_matching(&temps, is_frosty)`.
- **Calling a closure with another type later.** Once a closure without types has been called with a whole number, it takes only whole numbers:

  ```text
  error[E0308]: mismatched types
   --> src/main.rs:4:46
    |
  4 |     println!("2.5 feels like {}", feels_like(2.5));
    |                                   ---------- ^^^ expected integer, found floating-point number
    |                                   |
    |                                   arguments to this function are incorrect
    |
  note: expected because the closure was earlier called with an argument of type `{integer}`
  ```

  A closure has one set of types, like a `fn`. Write the type you mean, `|t: f64| t - 3.0`, and call it with that type only.
- **The wrong number of parameters.** `count_matching` calls its test with one temperature, so a closure with two parameters does not fit:

  ```text
  error[E0593]: closure is expected to take 1 argument, but it takes 2 arguments
    --> src/main.rs:13:20
     |
  13 |     println!("{}", count_matching(&temps, |t, limit| t > limit));
     |                    ^^^^^^^^^^^^^^^^^^^^^^^----------^^^^^^^^^^^
     |                    |                      |
     |                    |                      takes 2 arguments
     |                    expected closure that takes 1 argument
  ```

  Capture the extra value instead of asking for it: `|t| t > limit`, with `limit` a variable around the closure.
- **Forgetting the `*` in `retain`.** `retain` lends each item, so `|r| r != -999` compares a reference with a number:

  ```text
  error[E0277]: can't compare `&{integer}` with `{integer}`
   --> src/main.rs:3:27
    |
  3 |     readings.retain(|r| r != -999);
    |                           ^^ no implementation for `&{integer} == {integer}`
  ...
  help: consider dereferencing here
    |
  3 |     readings.retain(|r| *r != -999);
    |                         +
  ```
- **A closure that changes something, without `mut`.** Calling it changes a captured variable, so its own name needs `mut`:

  ```text
  error[E0596]: cannot borrow `alarm` as mutable, as it is not declared as mutable
    --> src/main.rs:3:9
     |
   3 |     let alarm = |t: i32| {
     |         ^^^^^ not mutable
   4 |         if t > 28 {
   5 |             alarms += 1;
     |             ------ calling `alarm` requires mutable binding due to mutable borrow of `alarms`
  ...
   8 |     alarm(30);
     |     ----- cannot borrow as mutable
  ...
  help: consider changing this to be mutable
     |
   3 |     let mut alarm = |t: i32| {
     |         +++
  ```

  The middle lines say why: calling `alarm` changes `alarms`, so each call needs `alarm` to be `mut`.
````

## Words from this lesson

- **function value**: a function used as a value, by its name without brackets, kept in a variable or passed to another function.
- **`Fn`**: Rust's name for "can be called like a function"; `impl Fn(i32) -> bool` is anything that takes an `i32` and gives a `bool`.
- **higher-order function**: a function that takes another function as a parameter, such as `count_matching` or `retain`.
- **closure**: a function with no name, written where it is used, as `|parameters| body`.
- **capture**: what a closure does when it uses a variable from the code around it.
- **environment**: the variables around a piece of code; a closure can use them, a `fn` cannot.
