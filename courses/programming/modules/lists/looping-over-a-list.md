---
id: looping-over-a-list
title: Looping over a list
summary: Visit every item of a list with `for`, with or without its position, change every item through its index, and read what the compiler says when a loop would take the list away or change it under your feet.
minutes: 35
objectives:
  - Visit every item of an array or a vector with `for`, and keep the vector usable afterwards by looping over `&list`
  - Number the items with `enumerate`, and use `*` to reach the value behind a reference
  - Change every item of a list by looping over its indexes, and say why the loop variable alone does not change the list
sources:
  - title: The Rust Programming Language, Looping Through a Collection with for
    url: https://doc.rust-lang.org/book/ch03-05-control-flow.html#looping-through-a-collection-with-for
  - title: The Rust Programming Language, Iterating Over the Values in a Vector
    url: https://doc.rust-lang.org/book/ch08-01-vectors.html#iterating-over-the-values-in-a-vector
  - title: Trait std::iter::Iterator, method enumerate
    url: https://doc.rust-lang.org/std/iter/trait.Iterator.html#method.enumerate
  - title: Error code E0382
    url: https://doc.rust-lang.org/error_codes/E0382.html
resources:
  - title: Rust by Example, for loops
    url: https://doc.rust-lang.org/rust-by-example/flow_control/for.html
    kind: guide
    note: "`for` over ranges and over lists, with the three ways a loop can see a list's items."
  - title: Error code E0502
    url: https://doc.rust-lang.org/error_codes/E0502.html
    kind: reference
    note: The longer explanation of the error you get when a loop's list is changed inside the loop.
---

A shop's till prints every line of the receipt. A teacher reads every mark to find who needs help. A weather station adds up every reading of the day. "For each item in the list, do this" is the thing you will do most often with a list, and Rust's `for` loop is built for it.

## Visiting every item

To **iterate** over a list is to visit its items one at a time, from the first to the last. In [[repetition]] a `for` loop walked through a range of numbers; it walks through a list the same way, putting each item in the loop variable in turn:

```text
for t in temps          temps = [12, 15, 11, 14]

turn 1:   t = 12
turn 2:   t = 15
turn 3:   t = 11
turn 4:   t = 14        no items left: the loop ends
```

```rust
fn main() {
    let temps = [12, 15, 11, 14];
    for t in temps {
        println!("{} degrees", t);
    }

    let shopping = vec!["bread", "milk", "eggs"];
    for item in &shopping {
        println!("buy {}", item);
    }
    println!("{} items on the list", shopping.len());
}
```

```console
$ cargo run
   Compiling walk v0.1.0 (/home/learner/lab/lists/walk)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/walk`
12 degrees
15 degrees
11 degrees
14 degrees
buy bread
buy milk
buy eggs
3 items on the list
```

- `for t in temps` gives `t` each number of the array, a copy of it, one turn at a time.
- `for item in &shopping` loops over the vector through a `&`. The `&` lends the vector to the loop, as you lent text with `&str` in [[text]]: the loop can look at every item, and the vector is still yours afterwards, so the last line can ask for its length. `for item in shopping.iter()` means exactly the same; you will see both.
- There is no index to get wrong: the loop stops by itself after the last item.

### Without the `&`

Leave out the `&`, and the vector is gone after the loop:

```rust
fn main() {
    let shopping = vec!["bread", "milk", "eggs"];
    for item in shopping {
        println!("buy {}", item);
    }
    println!("{} items on the list", shopping.len());
}
```

```console
$ cargo run
   Compiling walk v0.1.0 (/home/learner/lab/lists/walk)
error[E0382]: borrow of moved value: `shopping`
   --> src/main.rs:6:38
    |
  2 |     let shopping = vec!["bread", "milk", "eggs"];
    |         -------- move occurs because `shopping` has type `Vec<&str>`, which does not implement the `Copy` trait
  3 |     for item in shopping {
    |                 -------- `shopping` moved due to this implicit call to `.into_iter()`
...
  6 |     println!("{} items on the list", shopping.len());
    |                                      ^^^^^^^^ value borrowed here after move
    |
note: the `for` loop is desugared into a call to `std::iter::IntoIterator::into_iter`, which takes ownership of the receiver `self`, which moves `shopping`
   --> /home/learner/.rustup/toolchains/1.99.0-x86_64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/iter/traits/collect.rs:312:18
    |
312 |     fn into_iter(self) -> Self::IntoIter;
    |                  ^^^^
help: consider iterating over a slice of the `Vec<&str>`'s content to avoid moving into the `for` loop
    |
  3 |     for item in &shopping {
    |                 +

For more information about this error, try `rustc --explain E0382`.
error: could not compile `walk` (bin "walk") due to 1 previous error
```

The words in this error belong to [[memory-and-ownership]], but the story is short. `for item in shopping`, without `&`, gives the whole vector to the loop: it **moves** into the loop, which hands its items out one by one and throws the vector away at the end. After that, the name `shopping` has nothing behind it, and line 6 cannot use it. The help at the bottom is the fix: add the `&`. The array of numbers did not have this problem because numbers are simply copied. The rule for now: loop over `&list` when you still need the list after the loop.

## Reaching the value behind a reference

With `for t in &temps`, each `t` is not a number but a **reference** to one: a lent look at an item that stays inside the list. Its type is written `&i32`. Printing a reference prints the value, and adding one to a total works, but comparing one with a plain number does not:

```rust
fn main() {
    let temps = vec![12, 15, 11, 14, 17];
    let mut warm_days = 0;
    for t in &temps {
        if t > 13 {
            warm_days += 1;
        }
    }
    println!("{} warm days", warm_days);
}
```

```console
$ cargo run
   Compiling walk v0.1.0 (/home/learner/lab/lists/walk)
error[E0308]: mismatched types
 --> src/main.rs:5:16
  |
5 |         if t > 13 {
  |                ^^ expected `&_`, found integer
  |
  = note: expected reference `&_`
                  found type `{integer}`
help: consider dereferencing the borrow
  |
5 |         if *t > 13 {
  |            +

For more information about this error, try `rustc --explain E0308`.
error: could not compile `walk` (bin "walk") due to 1 previous error
```

The two sides of `>` have different types: a reference on the left, a number on the right. The help puts a `*` in front of `t`. `*t` means "the value that `t` refers to", and getting a value through a reference is called **dereferencing**. With `if *t > 13`:

```console
$ cargo run
   Compiling walk v0.1.0 (/home/learner/lab/lists/walk)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/walk`
3 warm days
```

15, 14 and 17 are above 13. When the compiler says it expected `&_` and found a number, or the other way round, a `*` is usually the fix.

## The position too: enumerate

A receipt numbers its lines. `enumerate()` hands the loop two things on every turn: the item's position, counting from 0, and the item:

```rust
fn main() {
    let shopping = vec!["bread", "milk", "eggs"];
    for (i, item) in shopping.iter().enumerate() {
        println!("{}. {}", i + 1, item);
    }
}
```

```console
$ cargo run
   Compiling walk v0.1.0 (/home/learner/lab/lists/walk)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/walk`
1. bread
2. milk
3. eggs
```

`shopping.iter()` is the vector's items, lent one at a time, and `.enumerate()` pairs each with its position. `(i, item)` names the two parts of each pair: `i` is the position, a `usize`, and `item` the item. The positions are indexes, so they start at 0; `i + 1` turns them into the numbers people expect on a receipt. A pair like `(i, item)` is a **tuple**, a small group of values in round brackets, which [[structs]] covers.

## Changing every item

Prices go up by 10 cents. A first try changes the loop variable:

```rust
fn main() {
    let prices = [120, 250, 99];
    for mut price in prices {
        price = price + 10;
    }
    println!("{:?}", prices);
}
```

```console
$ cargo run
   Compiling prices v0.1.0 (/home/learner/lab/lists/prices)
warning: value assigned to `price` is never read
 --> src/main.rs:4:9
  |
4 |         price = price + 10;
  |         ^^^^^^^^^^^^^^^^^^
  |
  = help: maybe it is overwritten before being read?
  = note: `#[warn(unused_assignments)]` (part of `#[warn(unused)]`) on by default

warning: `prices` (bin "prices") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/prices`
[120, 250, 99]
```

The prices did not change. `price` is a copy of each item, so adding 10 to it changes the copy, which is thrown away at the end of the turn. The warning is the clue, as warnings so often are in [[errors-and-debugging]]: the new value of `price` "is never read". To change the list itself, loop over its indexes and write through square brackets:

```rust
fn main() {
    let mut prices = vec![120, 250, 99];
    for i in 0..prices.len() {
        prices[i] = prices[i] + 10;
    }
    println!("{:?}", prices);
}
```

```console
$ cargo run
   Compiling prices v0.1.0 (/home/learner/lab/lists/prices)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/prices`
[130, 260, 109]
```

`0..prices.len()` is the range 0, 1, 2: every valid index and nothing past the end, because a range stops before its last number. `prices[i] = prices[i] + 10` reads an item and writes the new price back into the same box. Rust has another way, a loop that lends each item so it can be changed, `for p in &mut prices`, which [[memory-and-ownership]] explains with the rest of `&mut`.

## Not changing the length during the loop

One thing a loop over `&list` cannot do is change the list's length:

```rust
fn main() {
    let mut shopping = vec!["bread", "milk"];
    for item in &shopping {
        if *item == "milk" {
            shopping.push("cheese");
        }
    }
    println!("{:?}", shopping);
}
```

```console
$ cargo run
   Compiling walk v0.1.0 (/home/learner/lab/lists/walk)
error[E0502]: cannot borrow `shopping` as mutable because it is also borrowed as immutable
 --> src/main.rs:5:13
  |
3 |       for item in &shopping {
  |       -           ---------
  |       |           |
  |       |           immutable borrow occurs here
  |  _____|           immutable borrow later used here
  | |
4 | |         if *item == "milk" {
5 | |             shopping.push("cheese");
  | |             ^^^^^^^^^^^^^^^^^^^^^^^ mutable borrow occurs here
6 | |         }
7 | |     }
  | |_____- this for loop borrows `shopping` immutably, preventing mutation within its body
  |
  = help: consider using an index-based loop instead, or collecting modifications into a separate collection

For more information about this error, try `rustc --explain E0502`.
error: could not compile `walk` (bin "walk") due to 1 previous error
```

The loop is still looking at the list when `push` wants to change it. Remember from the vectors lesson that a push may move every item to a bigger place: the loop would then be looking at the old place, where the items no longer are. Many languages let this happen and the program misbehaves in odd ways; Rust refuses to build it. The help gives two ways out: loop over indexes, or put the new items in a second list and add them after the loop.

## A loop inside a loop

A grid is a list of rows, so visiting every square takes a loop inside a loop, a **nested loop**: the outer loop takes one row at a time, and the inner loop the squares of that row:

```rust
fn main() {
    let board = [
        ['X', 'O', 'X'],
        [' ', 'X', 'O'],
        ['O', ' ', 'X'],
    ];
    for row in board {
        for cell in row {
            print!("|{}", cell);
        }
        println!("|");
    }
}
```

```console
$ cargo run
   Compiling board v0.1.0 (/home/learner/lab/lists/board)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/board`
|X|O|X|
| |X|O|
|O| |X|
```

`print!` is `println!` without the line break at the end, so a row's squares go on one line, and the `println!("|")` after the inner loop ends the line. The inner loop runs all three of its turns for each turn of the outer loop: nine squares in all.

## Which loop to use

| You want | Write |
| --- | --- |
| every item, to read it | `for x in &list` |
| every item and its position | `for (i, x) in list.iter().enumerate()` |
| to change every item | `for i in 0..list.len()`, then `list[i] = ...` |
| a list of numbers in an array, copied | `for x in array` |

## Check yourself

```rust
fn main() {
    let names = vec!["Ana", "Ben", "Cy"];
    for (i, name) in names.iter().enumerate() {
        if i == 1 {
            continue;
        }
        println!("{} {}", i, name);
    }
}
```

```quiz
id: predict-enumerate
question: "What does this program print? (Two lines.)"
options:
  - text: "`0 Ana`, then `2 Cy`"
    correct: true
  - text: "`1 Ana`, then `3 Cy`"
    why: "`enumerate` counts from 0, like indexes."
  - text: "`0 Ana`, then `1 Cy`"
    why: "The position belongs to the item: Cy is still at position 2 when Ben is skipped."
  - text: "`0 Ana`, `1 Ben`, then `2 Cy`"
    why: "`continue` skips the rest of the turn where `i` is 1, so Ben is not printed."
explain: "Positions run 0, 1, 2; `continue` from [[repetition]] skips the turn for position 1."
```

```rust
fn main() {
    let mut v = vec![1, 2, 3];
    for i in 0..v.len() {
        v[i] = v[i] * v[i];
    }
    println!("{:?}", v);
}
```

```quiz
id: predict-square-each
question: What does this program print?
options:
  - text: "`[1, 4, 9]`"
    correct: true
  - text: "`[1, 2, 3]`"
    why: "Writing through `v[i]` changes the item in the vector itself."
  - text: "`[2, 4, 6]`"
    why: "Each item is multiplied by itself, not by 2."
  - text: "It panics: index out of bounds"
    why: "`0..v.len()` is 0, 1, 2, and stops before 3."
explain: "Each turn squares one item in place: 1 times 1, 2 times 2, 3 times 3."
```

```rust
fn main() {
    let a = [5, 6, 7];
    let mut total = 0;
    for mut x in a {
        x = x + 1;
        total = total + x;
    }
    println!("{:?} {}", a, total);
}
```

```quiz
id: predict-loop-copy
question: What does this program print?
options:
  - text: "`[5, 6, 7] 21`"
    correct: true
  - text: "`[6, 7, 8] 21`"
    why: "`x` is a copy of each item; changing it does not change `a`."
  - text: "`[5, 6, 7] 18`"
    why: "`total` adds `x` after the `+ 1`: 6, 7 and 8."
  - text: "`[6, 7, 8] 18`"
    why: "Both halves: `a` is unchanged, and the total is of the bigger copies."
explain: "The copies are 6, 7 and 8, which add up to 21; the array still holds 5, 6 and 7."
```

```rust
fn main() {
    let grid = [[1, 2], [3, 4], [5, 6]];
    let mut total = 0;
    for row in grid {
        total = total + row[1];
    }
    println!("{}", total);
}
```

```quiz
id: predict-grid-column
question: What does this program print?
options:
  - text: "`12`"
    correct: true
  - text: "`9`"
    why: "`row[1]` is the second number of each row: 2, 4 and 6."
  - text: "`21`"
    why: "Only one number of each row is added, not all of them."
  - text: "`3`"
    why: "Each turn adds the item at index 1 of a row, not a count of rows."
explain: "The loop takes the rows `[1, 2]`, `[3, 4]` and `[5, 6]`, and adds the item at index 1 of each: 2 + 4 + 6."
```

## Practice

```task
id: number-the-receipt
title: Number the receipt
goal: |
  `~/lab/lists/receipt` prints a numbered receipt, but its `while` loop numbers the lines from 0 and then panics. Rewrite the loop as a `for` over the items with `enumerate`, numbering from 1, with no `while` left. The program should print `1. bread`, `2. milk`, `3. eggs`, `4. apples` and then `4 items`, with no warnings.
hints:
  - "`for (i, item) in items.iter().enumerate()` gives each item with its position."
  - "Positions start at 0, so print `i + 1`."
  - "The `let mut i = 0;` and `i += 1;` lines go too: `enumerate` counts for you."
folder: /home/learner/lab/lists/receipt
setup: |
  @include shared/looping.sh
checks:
  - name: The receipt is numbered from 1 and ends with the count
    run: sy-run /home/learner/lab/lists/receipt
    expect: |-
      1. bread
      2. milk
      3. eggs
      4. apples
      4 items
  - name: src/main.rs uses enumerate and has no while
    run: |
      grep -c -w enumerate /home/learner/lab/lists/receipt/src/main.rs
      grep -c -w while /home/learner/lab/lists/receipt/src/main.rs
    expect: |-
      1
      0
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/lists/receipt
    expect: no warnings
solution: |
  cd /home/learner/lab/lists/receipt
  cat > src/main.rs <<'RS'
  fn main() {
      let items = vec!["bread", "milk", "eggs", "apples"];

      for (i, item) in items.iter().enumerate() {
          println!("{}. {}", i + 1, item);
      }
      println!("{} items", items.len());
  }
  RS
  cargo run
```

```task
id: raise-the-prices
title: Raise every price
goal: |
  `~/lab/lists/price_rise` should add 25 cents to every price, but it prints the old prices and a warning. Make the loop change the array itself, so the program prints `[145, 275, 124, 425]`, with no warnings. Keep the starting prices `[120, 250, 99, 400]` in the code.
hints:
  - "The loop variable is a copy of each price. Changing it does not change the array."
  - "Loop over the indexes, `for i in 0..prices.len()`, and write `prices[i] = prices[i] + 25;`."
  - "The array has to be `mut` now."
folder: /home/learner/lab/lists/price_rise
setup: |
  @include shared/looping.sh
checks:
  - name: The program prints the raised prices
    run: sy-run /home/learner/lab/lists/price_rise
    expect: "[145, 275, 124, 425]"
  - name: The starting prices are still in the code
    run: grep -c -F '[120, 250, 99, 400]' /home/learner/lab/lists/price_rise/src/main.rs
    expect: "1"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/lists/price_rise
    expect: no warnings
solution: |
  cd /home/learner/lab/lists/price_rise
  cat > src/main.rs <<'RS'
  fn main() {
      // prices in cents; every price goes up by 25 cents
      let mut prices = [120, 250, 99, 400];

      for i in 0..prices.len() {
          prices[i] = prices[i] + 25;
      }

      println!("{:?}", prices);
  }
  RS
  cargo run
```

````mistakes Common mistakes when looping over a list
- **Looping over a vector without `&`, then using it again.** The loop takes the vector:

  ```text
  error[E0382]: borrow of moved value: `shopping`
  help: consider iterating over a slice of the `Vec<&str>`'s content to avoid moving into the `for` loop
    |
  3 |     for item in &shopping {
    |                 +
  ```
- **Comparing a reference with a number.** In `for t in &temps`, `t` is a `&i32`, so `t > 13` is `E0308: mismatched types`, "expected `&_`, found integer". Write `*t > 13`, as the help says.
- **Changing the loop variable and expecting the list to change.** The compiler only warns, `value assigned to price is never read`, and the list stays as it was. Loop over the indexes and write `list[i] = ...`.
- **Pushing to the list you are looping over.** `E0502: cannot borrow shopping as mutable because it is also borrowed as immutable`. Collect the new items in a second list and add them after the loop.
- **Writing the index loop by hand with `0..=list.len()`.** `..=` includes the length itself, one past the last index, and the last turn panics with `index out of bounds`. Use `0..list.len()`, or better, `for x in &list`.
````

## Words from this lesson

- **iterate**: visit the items of a list one at a time, first to last.
- **reference**: a lent look at a value that stays where it is, written with `&`, such as `&i32`.
- **dereference**: reach the value behind a reference, written `*`, as in `*t`.
- **move**: hand a value over so that the old name can no longer be used; a `for` without `&` moves a vector into the loop.
- **`iter()`**: lends a list's items one at a time, the same as looping over `&list`.
- **`enumerate()`**: pairs each item with its position, counting from 0.
- **tuple**: a small group of values in round brackets, such as the pair `(i, item)`.
- **nested loop**: a loop inside another loop, such as one over rows and one over the squares of a row.
