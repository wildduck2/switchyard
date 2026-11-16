---
id: loops-or-iterators
title: Loops or iterators?
summary: "Every chain in this module could be a loop, and most loops could be a chain. This lesson turns one into the other, step by step, in both directions, and gives you a way to choose: a chain when each step is one of the named patterns, a loop when the work prints, changes things or stops on what it has done so far."
minutes: 35
objectives:
  - Rewrite a loop that filters, changes and combines items as a chain, step by step
  - Rewrite a chain as a `for` loop with a `mut` answer
  - Choose the clearer of the two for a given job, and say why
sources:
  - title: The Rust Programming Language, Comparing Performance, Loops vs. Iterators
    url: https://doc.rust-lang.org/book/ch13-04-performance.html
  - title: The Rust Programming Language, Improving Our I/O Project
    url: https://doc.rust-lang.org/book/ch13-03-improving-our-io-project.html
  - title: Rust by Example, Higher Order Functions
    url: https://doc.rust-lang.org/rust-by-example/fn/hof.html
resources:
  - title: Exercism's Rust track
    url: https://exercism.org/tracks/rust
    kind: lab
    note: Solve a problem with a loop, then look at other people's solutions with chains, and compare.
  - title: The Rust Programming Language, Making Code Clearer with Iterator Adapters
    url: https://doc.rust-lang.org/book/ch13-03-improving-our-io-project.html#making-code-clearer-with-iterator-adapters
    kind: book
    note: The Book's own example of a search loop rewritten as a chain, and why it reads better.
---

Two people are asked for the total price of the items in stock in a shopping basket. One writes a `for` loop with a `mut` total and an `if`. The other writes one chain: filter the items in stock, map each to its price, sum. Both programs are right and both give the same number. When you write it, which should it be? This lesson shows that the two are the same work in two shapes, how to turn one into the other, and how to choose.

## The same work in two shapes

A loop and a chain that do the same thing are built from the same parts. Each part of a loop has a step in the chain that does its job:

| In the loop | In the chain |
| --- | --- |
| `for item in &list` | `list.iter()` |
| an `if` that skips the items that fail a test | `.filter(test)` |
| a new value worked out from each item | `.map(closure)` |
| `total += value` | `.sum()` |
| `count += 1` | `.count()` |
| `found = true; break;` | `.any(test)`, or `.find(test)` to keep the item |
| `push` onto a `mut` vector | `.collect()` |
| any other answer carried from turn to turn | `.fold(start, closure)` |

The loop says how to get the answer, one step at a time, with variables that change. The chain says what the answer is made of, with no variable that changes. Writing programs from functions handed to other functions, and from chains that make new values instead of changing old ones, is called **functional programming**, and the closures and iterators of this module are Rust's share of it. Most languages today have both styles: JavaScript's arrays have `map` and `filter`, and Python has the same ideas in its own forms.

## From a loop to a chain

Here is the basket, with the loop and the chain side by side:

```rust
struct Item {
    name: String,
    price: u32,
    in_stock: bool,
}

fn main() {
    let basket = vec![
        Item { name: String::from("bread"), price: 180, in_stock: true },
        Item { name: String::from("milk"), price: 95, in_stock: false },
        Item { name: String::from("eggs"), price: 240, in_stock: true },
        Item { name: String::from("jam"), price: 310, in_stock: true },
    ];

    // the loop
    let mut total = 0;
    for item in &basket {
        if item.in_stock {
            total += item.price;
        }
    }
    println!("loop:  {}", total);

    // the chain
    let total: u32 = basket
        .iter()
        .filter(|item| item.in_stock)
        .map(|item| item.price)
        .sum();
    println!("chain: {}", total);

    let missing: Vec<String> = basket
        .iter()
        .filter(|item| !item.in_stock)
        .map(|item| item.name.clone())
        .collect();
    println!("missing: {:?}", missing);
}
```

```console
$ cargo run
   Compiling receipt v0.1.0 (/home/learner/lab/functions-as-values/receipt)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/receipt`
loop:  730
chain: 730
missing: ["milk"]
```

To turn the loop into the chain, read the loop from the top and write one step for each part:

1. **What does it walk over?** `for item in &basket` becomes `basket.iter()`.
2. **Does it skip some items?** `if item.in_stock` around the rest of the body becomes `.filter(|item| item.in_stock)`. The test is the `if`'s condition, word for word.
3. **What does it make from each item?** It adds `item.price`, so each item becomes its price: `.map(|item| item.price)`.
4. **How does it combine them?** `total += ...` is a sum: `.sum()`, with the type on the variable, `let total: u32`.

The `mut` is gone, and so is the chance to start the total at the wrong value. The `missing` chain does the same for the loop that would push the names of the items out of stock.

## From a chain to a loop

The other way round, start with an empty answer and a loop over what the chain started from, then turn each step into a line of the body:

```rust
fn main() {
    let note = "please buy bread and strawberry jam";

    // the chain
    let long: Vec<String> = note
        .split_whitespace()
        .filter(|word| word.len() > 4)
        .map(|word| word.to_uppercase())
        .collect();
    println!("chain: {:?}", long);

    // the loop
    let mut long = Vec::new();
    for word in note.split_whitespace() {
        if word.len() > 4 {
            long.push(word.to_uppercase());
        }
    }
    println!("loop:  {:?}", long);
}
```

```console
$ cargo run
   Compiling receipt v0.1.0 (/home/learner/lab/functions-as-values/receipt)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/receipt`
chain: ["PLEASE", "BREAD", "STRAWBERRY"]
loop:  ["PLEASE", "BREAD", "STRAWBERRY"]
```

1. **The consumer decides the starting answer.** `collect()` into a `Vec` starts from `let mut long = Vec::new();`; a `sum` would start from 0, a `count` from 0, an `any` from `false`.
2. **The start of the chain is what the loop walks over.** `note.split_whitespace()` goes straight into the `for`.
3. **Each `filter` becomes an `if`** around the rest of the body, with the same test.
4. **Each `map` becomes the value worked out** in the body, here `word.to_uppercase()`.
5. **The consumer becomes the last line**: `push` for `collect`, `+=` for `sum`.

The order of the steps is kept: a `filter` before a `map` tests the original item, and a `filter` after it tests the new one, in the loop as in the chain.

## Which is clearer?

Neither style wins every time. These rules of thumb help:

- **A chain is clearer** when every step is one of the named patterns: keep some, change each, combine. It reads as a sentence, "the prices of the items in stock, summed", and it has no `mut` variable to get wrong.
- **A loop is clearer** when the work does something as it goes, such as printing a line or changing a variable outside it, the side effects of [[functions]]. A `map` is for making new values; a loop says plainly that something happens on every turn.
- **A loop is clearer** when the moment to stop depends on what has happened so far, such as an account that must stop at the first time it is overdrawn.
- **A loop is often clearer** when one walk must give several answers at once. A chain can do it with a `fold` that carries all of them, but you then read a puzzle where a loop would read like a list of steps.

Here is the account. The balance after each payment depends on all the ones before, every step prints, and the loop stops when the balance goes below zero:

```rust
fn main() {
    // money in and out of an account, in euros
    let moves = [120, -40, -175, 30, -60, 200];
    let mut balance = 50;
    for m in moves {
        balance += m;
        println!("{} gives a balance of {}", m, balance);
        if balance < 0 {
            println!("overdrawn: stopping here");
            break;
        }
    }
}
```

```console
$ cargo run
   Compiling receipt v0.1.0 (/home/learner/lab/functions-as-values/receipt)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/receipt`
120 gives a balance of 170
-40 gives a balance of 130
-175 gives a balance of -45
overdrawn: stopping here
```

There are iterator methods that could do this, but every one of them would hide the three things the loop says outright: the balance changes, each step prints, and the walk stops at the first overdraft.

And here are two answers from one walk, the lowest and the highest temperature, as a chain and as a loop:

```rust
fn main() {
    let temps: Vec<f64> = vec![12.5, -3.0, 20.25, 8.0];

    // a chain that carries two answers in a pair
    let (low, high) = temps.iter().fold((temps[0], temps[0]), |(low, high), t| {
        (if *t < low { *t } else { low }, if *t > high { *t } else { high })
    });
    println!("chain: from {} to {}", low, high);

    // the same with a loop
    let mut low = temps[0];
    let mut high = temps[0];
    for t in &temps {
        if *t < low {
            low = *t;
        }
        if *t > high {
            high = *t;
        }
    }
    println!("loop:  from {} to {}", low, high);
}
```

```console
$ cargo run
   Compiling receipt v0.1.0 (/home/learner/lab/functions-as-values/receipt)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/receipt`
chain: from -3 to 20.25
loop:  from -3 to 20.25
```

The `fold` carries a tuple, the pair of [[structs]], and its closure takes the pair apart in its parameter, `|(low, high), t|`, and builds a new pair each turn. It works, and it is hard to read. The loop says the same in plain steps. (With whole numbers, `min()` and `max()` would be two short chains, and clearer than both.)

When you are unsure, write the one that comes to you first, then read it as if someone else wrote it. If you have to stop and work out what it does, try the other shape.

## Is one of them faster?

No. The Rust Book times a search written both ways and finds them about the same speed, the chain even a little ahead. Rust turns a chain into much the same machine code as the loop you would write by hand. The Book calls iterators a **zero-cost abstraction**: an **abstraction** is a way of writing that hides the details of how something is done, and this one costs nothing when the program runs. So choose by what reads best, not by speed.

## Long chains: give the steps names

A chain of six steps on six lines is still one expression, and when its answer is wrong you cannot print what happened half way. Split it with `let`: collect a middle result into a named variable, print it with `{:?}`, and go on from there. Each name is also a note to the reader of what that part means. The print debugging of [[errors-and-debugging]] works on chains this way, and the `println!` inside a closure that the last two lessons used shows the order in which the items go through.

## Check yourself

```rust
fn main() {
    let list = vec![1, 2, 3, 4, 5];
    let chain: i32 = list.iter().map(|n| n + 1).filter(|n| n % 2 == 0).sum();
    let mut looped = 0;
    for n in &list {
        if n % 2 == 0 {
            looped += n + 1;
        }
    }
    println!("{} {}", chain, looped);
}
```

```quiz
id: predict-chain-versus-loop
question: The chain and the loop look alike. What does this program print?
options:
  - text: "`12 8`"
    correct: true
  - text: "`8 8`"
    why: "The chain adds 1 first and tests after: 2, 3, 4, 5, 6 go into the test, and 2, 4 and 6 pass."
  - text: "`12 12`"
    why: "The loop tests first: only 2 and 4 pass, and it adds 3 and 5."
  - text: "`6 8`"
    why: "The chain sums the new values, 2 + 4 + 6."
explain: "The steps are in a different order. To match the loop, the chain needs the `filter` before the `map`: `.filter(|n| **n % 2 == 0).map(|n| n + 1)`."
```

```rust
fn main() {
    let moves = [30, -80, 10];
    let mut balance = 40;
    for m in moves {
        balance += m;
        if balance < 0 {
            break;
        }
    }
    println!("{}", balance);
}
```

```quiz
id: predict-stop-when-overdrawn
question: What does this program print?
options:
  - text: "`-10`"
    correct: true
  - text: "`70`"
    why: "The loop adds -80 before it tests, so the balance is already -10 when it stops."
  - text: "`0`"
    why: "That is the balance if the loop went on and added the 10. The `break` runs first, at -10."
  - text: "`40`"
    why: "`balance += m` changes the balance on every turn before the test."
explain: "40 + 30 is 70, 70 - 80 is -10, and the loop stops there. The 10 is never added."
```

```rust
fn main() {
    let words = vec!["tea", "cake", "scones", "jam"];
    let mut letters = 0;
    for w in &words {
        if w.len() > 3 {
            letters += w.len();
        }
    }
    let chain: usize = words.iter().filter(|w| w.len() > 3).map(|w| w.len()).sum();
    println!("{} {}", letters, chain);
}
```

```quiz
id: predict-same-answer
question: What does this program print?
options:
  - text: "`10 10`"
    correct: true
  - text: "`16 16`"
    why: "Only cake and scones are longer than 3 letters: 4 + 6."
  - text: "`10 16`"
    why: "The chain's `filter` has the same test as the loop's `if`, and comes before the `map`."
  - text: "`6 6`"
    why: "Both add the lengths of every word that passes, not only the longest."
explain: "The loop and the chain are the same work: keep the words longer than 3, take their lengths, add them up."
```

```quiz
id: choose-loop-or-chain
question: "Which job is clearer as a `for` loop than as a chain?"
options:
  - text: Print each payment and the balance after it, and stop at the first overdraft
    correct: true
  - text: The total price of the items in stock
    why: "Filter, map, sum: every step has a name, and the chain reads as a sentence."
  - text: The names of the books longer than 300 pages
    why: "Filter, map, collect: a chain says it in one line, with no `mut` vector."
  - text: Whether any mark is below 50
    why: "`any` is the whole job, and it stops at the first fail by itself."
explain: "The account prints as it goes and stops on what has happened so far. A loop says both outright."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their packages in `~/lab/functions-as-values`, if they are not there yet: two libraries, `stock` and `words`. Both already work. Your job is to change their shape and keep what they do, and the checks test both.

```task
id: loops-to-chains
title: From loops to chains
goal: |
  In `~/lab/functions-as-values/stock`, `total_in_stock(basket)` and `out_of_stock(basket)` work, but each is a `for` loop with a `mut` variable. Rewrite both as chains, with no `for` loop and no `mut` left, so that they give the same answers, with no warnings.
hints:
  - "Read each loop from the top: what it walks over, what it skips, what it takes from each item, and how it combines them."
  - "`total_in_stock` is `filter`, `map`, `sum`; `out_of_stock` is `filter`, `map` with `item.name.clone()`, `collect`."
  - "A function's return type tells `sum` and `collect` what to make, so the chain can be the function's last expression."
folder: /home/learner/lab/functions-as-values/stock
setup: |
  @include shared/loops-or-iterators.sh
checks:
  - name: total_in_stock and out_of_stock still give the same answers
    run: |
      sy-test /home/learner/lab/functions-as-values/stock <<'RS'
      use stock::{out_of_stock, total_in_stock, Item};

      fn item(name: &str, price: u32, in_stock: bool) -> Item {
          Item { name: String::from(name), price, in_stock }
      }

      #[test]
      fn a_basket() {
          let basket = vec![item("bread", 180, true), item("milk", 95, false), item("eggs", 240, true), item("tea", 310, false)];
          assert_eq!(total_in_stock(&basket), 420);
          assert_eq!(out_of_stock(&basket), vec![String::from("milk"), String::from("tea")]);
      }

      #[test]
      fn awkward_baskets() {
          let empty: Vec<Item> = Vec::new();
          assert_eq!(total_in_stock(&empty), 0);
          assert_eq!(out_of_stock(&empty), Vec::<String>::new());
          let all_there = vec![item("jam", 310, true)];
          assert_eq!(total_in_stock(&all_there), 310);
          assert_eq!(out_of_stock(&all_there), Vec::<String>::new());
      }
      RS
    expect: ok
  - name: src/lib.rs has no for loop and no mut
    run: |
      grep -c -E '^[[:space:]]*for[[:space:]]' /home/learner/lab/functions-as-values/stock/src/lib.rs
      grep -c -w mut /home/learner/lab/functions-as-values/stock/src/lib.rs
    expect: |-
      0
      0
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/functions-as-values/stock
    expect: no warnings
solution: |
  cd /home/learner/lab/functions-as-values/stock
  cat > src/lib.rs <<'RS'
  pub struct Item {
      pub name: String,
      pub price: u32,
      pub in_stock: bool,
  }

  // The prices of the items in stock, added up.
  pub fn total_in_stock(basket: &[Item]) -> u32 {
      basket.iter().filter(|item| item.in_stock).map(|item| item.price).sum()
  }

  // The names of the items that are out of stock, in the order they came.
  pub fn out_of_stock(basket: &[Item]) -> Vec<String> {
      basket
          .iter()
          .filter(|item| !item.in_stock)
          .map(|item| item.name.clone())
          .collect()
  }
  RS
  cargo build
```

```task
id: chains-to-loops
title: From chains to loops
goal: |
  In `~/lab/functions-as-values/words`, `shout_long_words(note)` and `count_vowels(note)` work, and each is a chain. Rewrite both as `for` loops, with no `map`, `filter`, `count`, `collect`, `sum` or `fold` left, so that they give the same answers, with no warnings.
hints:
  - "The consumer decides the start: `collect` into a `Vec` starts from `let mut long = Vec::new();`, and `count` from `let mut vowels = 0;`."
  - "Loop over what the chain starts from, `note.split_whitespace()` or `note.chars()`, and turn each `filter` into an `if`."
  - "In the loop over `note.chars()`, each `c` is a `char`, not a reference, so the test is `\"aeiou\".contains(c)`."
folder: /home/learner/lab/functions-as-values/words
setup: |
  @include shared/loops-or-iterators.sh
checks:
  - name: shout_long_words and count_vowels still give the same answers
    run: |
      sy-test /home/learner/lab/functions-as-values/words <<'RS'
      use words::{count_vowels, shout_long_words};

      #[test]
      fn long_words() {
          assert_eq!(shout_long_words("please buy bread and strawberry jam"), vec!["PLEASE", "BREAD", "STRAWBERRY"]);
          assert_eq!(shout_long_words("tea for two"), Vec::<String>::new());
          assert_eq!(shout_long_words(""), Vec::<String>::new());
      }

      #[test]
      fn vowels() {
          assert_eq!(count_vowels("please buy bread"), 6);
          assert_eq!(count_vowels("rhythm"), 0);
          assert_eq!(count_vowels(""), 0);
      }
      RS
    expect: ok
  - name: src/lib.rs has two for loops and no chain methods
    run: |
      grep -c -E '^[[:space:]]*for[[:space:]]' /home/learner/lab/functions-as-values/words/src/lib.rs
      grep -c -E '\.(map|filter|count|collect|sum|fold)\(' /home/learner/lab/functions-as-values/words/src/lib.rs
    expect: |-
      2
      0
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/functions-as-values/words
    expect: no warnings
solution: |
  cd /home/learner/lab/functions-as-values/words
  cat > src/lib.rs <<'RS'
  // The words of the note that are longer than four letters, in capitals.
  pub fn shout_long_words(note: &str) -> Vec<String> {
      let mut long = Vec::new();
      for word in note.split_whitespace() {
          if word.len() > 4 {
              long.push(word.to_uppercase());
          }
      }
      long
  }

  // How many of the characters of the note are the vowels a, e, i, o or u.
  pub fn count_vowels(note: &str) -> usize {
      let mut vowels = 0;
      for c in note.chars() {
          if "aeiou".contains(c) {
              vowels += 1;
          }
      }
      vowels
  }
  RS
  cargo build
```

````mistakes Common mistakes when changing shape
- **Swapping the order of the steps.** A `map` before a `filter` tests the new values; after it, the old ones. The program builds and gives another answer, as the first quiz showed. Keep the steps in the order the loop does them.
- **Forgetting `mut` on the loop's answer.** A chain needs none, so it is easy to leave it out when you turn one into a loop:

  ```text
  error[E0596]: cannot borrow `long` as mutable, as it is not declared as mutable
   --> src/main.rs:6:13
    |
  6 |             long.push(word.to_uppercase());
    |             ^^^^ cannot borrow as mutable
    |
  help: consider changing this to be mutable
    |
  3 |     let mut long = Vec::new();
    |         +++
  ```
- **Leaving the old loop's variable behind.** After rewriting a loop as a chain, the old `let mut total = 0;` is still there, unused:

  ```text
  warning: variable does not need to be mutable
   --> src/main.rs:3:9
    |
  3 |     let mut total = 0;
    |         ----^^^^^
    |         |
    |         help: remove this `mut`
  ...
  warning: unused variable: `total`
   --> src/main.rs:3:9
    |
  3 |     let mut total = 0;
    |         ^^^^^^^^^ help: if this is intentional, prefix it with an underscore: `_total`
  ```

  Delete the line. A warning after a rewrite usually points at what the rewrite left over.
- **A `map` that only prints.** Using a chain for its side effects, with nothing collected, gives "unused `Map` that must be used", and nothing happens. Printing each item is a job for a `for` loop.
- **A chain too clever to read.** A `fold` carrying a pair, with `if`s inside, builds and works, and the next reader has to stop and decode it. If you would explain a chain line by line, write the loop.
````

## Words from this lesson

- **functional programming**: writing programs from functions handed to other functions, and from chains that make new values instead of changing old ones.
- **abstraction**: a way of writing something that hides the details of how it is done, such as `sum()` for a loop that adds.
- **zero-cost abstraction**: an abstraction that makes the program no slower when it runs, as Rust's iterators are.
