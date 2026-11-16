---
id: vectors
title: Vectors
summary: A vector is a list that grows and shrinks while the program runs. Make one, add and take away items at the end or in the middle, and see how it makes room for more.
minutes: 30
objectives:
  - Make a vector with `Vec::new()` or `vec!`, and add items with `push`
  - Take items out with `pop` and `remove`, put one in the middle with `insert`, and ask a vector what it holds
  - Choose between an array and a vector for a list
sources:
  - title: The Rust Programming Language, Storing Lists of Values with Vectors
    url: https://doc.rust-lang.org/book/ch08-01-vectors.html
  - title: Struct std::vec::Vec
    url: https://doc.rust-lang.org/std/vec/struct.Vec.html
  - title: Error code E0596
    url: https://doc.rust-lang.org/error_codes/E0596.html
  - title: Error code E0282
    url: https://doc.rust-lang.org/error_codes/E0282.html
resources:
  - title: Rust by Example, Vectors
    url: https://doc.rust-lang.org/rust-by-example/std/vec.html
    kind: guide
    note: A short program that makes, grows, reads and loops over a vector.
  - title: Rustlings, vecs exercises
    url: https://github.com/rust-lang/rustlings/tree/main/exercises/05_vecs
    kind: lab
    note: Two small vector exercises to fix, in the same style as this course's tasks.
---

You are writing a shopping list. You do not know how many things will be on it: you add them as you remember them, cross some off, and the list is empty again after the shop. A café's orders are the same, one more every few minutes, and so is the queue at a ticket desk. An array cannot do this, because its length is fixed before the program runs. This lesson's list can.

## A list that grows

A **vector** is a list that can grow and shrink while the program runs. Its items are kept side by side and numbered from 0, as in an array, so everything you learned about indexes still holds. What is new is that you can add and remove items. Rust calls the type `Vec`, short for vector, a word mathematicians use for a list of numbers.

Here is a shopping list growing, one item at a time:

```text
start              []                          length 0
push "bread"       ["bread"]                   length 1
push "milk"        ["bread", "milk"]           length 2
push "eggs"        ["bread", "milk", "eggs"]   length 3
                      0        1       2       <- indexes
```

**Push** means add an item to the end of the list. Each push makes the list one longer, and the new item gets the next index.

## Making a vector and pushing to it

```rust
fn main() {
    let mut shopping: Vec<&str> = Vec::new();
    println!("start: {:?}, {} items", shopping, shopping.len());

    shopping.push("bread");
    shopping.push("milk");
    shopping.push("eggs");
    println!("after three pushes: {:?}, {} items", shopping, shopping.len());

    println!("first: {}", shopping[0]);
}
```

```console
$ cargo run
   Compiling shopping v0.1.0 (/home/learner/lab/lists/shopping)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/shopping`
start: [], 0 items
after three pushes: ["bread", "milk", "eggs"], 3 items
first: bread
```

Line by line:

- `Vec<&str>` is the type: a vector whose items are `&str`, pieces of text. The type of the items goes in the angle brackets `<` and `>`, so a vector of whole numbers is `Vec<i32>` and one of `true`/`false` values is `Vec<bool>`. Unlike an array's type, there is no length in it, because the length changes.
- `Vec::new()` calls the function `new` that belongs to `Vec`, the way `String::from` belongs to `String` in [[text]]. It makes an empty vector, printed as `[]`.
- `mut` is needed because pushing changes the vector. Without it, the compiler refuses the first `push`; the mistakes at the end show its message.
- `shopping.push("bread")` adds `"bread"` at the end. After three pushes the length is 3.
- `shopping[0]` reads an item by its index, exactly as with an array.

## A vector with items already in it

When you know the first items, write them with `vec!`:

```rust
let mut shopping = vec!["bread", "milk", "eggs"];
```

`vec!` looks like a function call with square brackets, and the `!` marks it as a macro, like `println!`: a shortcut that Rust expands into longer code before compiling. This one makes a new vector and pushes each item. Rust works out the type, `Vec<&str>`, from the items, so you do not have to write it.

## Putting items in and taking them out

A vector can change in the middle too:

```rust
fn main() {
    let mut shopping = vec!["bread", "milk", "eggs"];

    shopping.insert(1, "butter");
    println!("insert at 1: {:?}", shopping);

    let removed = shopping.remove(2);
    println!("removed {}: {:?}", removed, shopping);

    println!("has eggs? {}", shopping.contains(&"eggs"));
    println!("has jam? {}", shopping.contains(&"jam"));

    shopping.clear();
    println!("after clear: {:?}, empty? {}", shopping, shopping.is_empty());
}
```

```console
$ cargo run
   Compiling shopping v0.1.0 (/home/learner/lab/lists/shopping)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/shopping`
insert at 1: ["bread", "butter", "milk", "eggs"]
removed milk: ["bread", "butter", "eggs"]
has eggs? true
has jam? false
after clear: [], empty? true
```

- `insert(1, "butter")` puts `"butter"` at index 1. The items from there on each move one place to the right to make room, so `"milk"` goes from index 1 to 2 and `"eggs"` from 2 to 3.
- `remove(2)` takes out the item at index 2, `"milk"`, and hands it back, so `let removed =` can keep it. The items after it each move one place to the left to close the gap.
- `contains(&"eggs")` answers `true` or `false`: is that value in the list? The `&` lends the value to `contains` so it can compare it with each item, the lending you met with `&str` in [[text]]. Without the `&` the compiler stops you, and its help adds it.
- `clear()` removes every item, and `is_empty()` answers whether the length is 0.

```text
insert(1, "butter"):   bread  milk  eggs          ->  bread  butter  milk  eggs
                              -->   -->                        (milk and eggs move right)
remove(2):             bread  butter  milk  eggs  ->  bread  butter  eggs
                                      ^^^^  <--               (eggs moves left)
```

## Taking the last item: pop

**Pop** is the opposite of push: it takes the last item off the end. An empty list has no last item, and Rust never makes up a value, so `pop` answers in one of two ways: `Some(item)` when there was an item, with the item inside, or `None` when the list was empty. A `match` with an arm for each case handles both, as it did for `find` in [[text]]:

```rust
fn main() {
    let mut shopping = vec!["bread", "milk"];

    match shopping.pop() {
        Some(item) => println!("took {} off the end", item),
        None => println!("the list was empty"),
    }
    match shopping.pop() {
        Some(item) => println!("took {} off the end", item),
        None => println!("the list was empty"),
    }
    match shopping.pop() {
        Some(item) => println!("took {} off the end", item),
        None => println!("the list was empty"),
    }
    println!("{:?}", shopping);
}
```

```console
$ cargo run
   Compiling shopping v0.1.0 (/home/learner/lab/lists/shopping)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/shopping`
took milk off the end
took bread off the end
the list was empty
[]
```

The first pop gives `Some("milk")`, and the arm `Some(item)` names the item `item`. The second gives `"bread"`. The third finds the list empty, gives `None`, and the program says so instead of crashing. `Some` and `None` come back in [[enums-and-options]], where you will see how they work and why Rust has no "nothing" value that can sneak into a program unchecked.

## How a vector makes room

A vector keeps its items side by side, like an array, so it has to reserve boxes before it can fill them. The number of items it has room for is its **capacity**, and `capacity()` shows it:

```rust
fn main() {
    let mut readings: Vec<i32> = Vec::new();
    for hour in 0..10 {
        readings.push(hour * 3);
        println!("len {:2}, capacity {:2}", readings.len(), readings.capacity());
    }
}
```

```console
$ cargo run
   Compiling shopping v0.1.0 (/home/learner/lab/lists/shopping)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/shopping`
len  1, capacity  4
len  2, capacity  4
len  3, capacity  4
len  4, capacity  4
len  5, capacity  8
len  6, capacity  8
len  7, capacity  8
len  8, capacity  8
len  9, capacity 16
len 10, capacity 16
```

The first push reserved room for 4. Pushes two to four just filled that room. The fifth found it full, so the vector moved all its items to a new place with room for 8, twice as many, and the ninth did the same again with room for 16:

```text
len 4, capacity 4:   [ 0 | 3 | 6 | 9 ]                          full
push 12:             move everything to a new place twice as big
len 5, capacity 8:   [ 0 | 3 | 6 | 9 | 12 |    |    |    ]      room for three more
```

Moving is slow, but doubling means it happens rarely, so pushing is fast on average. The exact numbers, 4 to start and twice as many each time, are the standard library's own choice and may change in a later Rust. You never have to manage any of this yourself; it explains how a vector can grow when an array cannot. The vector keeps its items in the **heap**, the part of memory meant for data that changes size, which [[memory-and-ownership]] draws. The `{:2}` from [[values-and-types]] pads each number to two characters so the columns line up.

## Array or vector?

|  | Array | Vector |
| --- | --- | --- |
| Length | fixed when you write the program | changes while it runs |
| Type | `[i32; 7]`, with the length | `Vec<i32>`, without it |
| Made with | `[12, 15, 11]` or `[0; 7]` | `vec![12, 15, 11]` or `Vec::new()` |
| `push`, `pop`, `insert`, `remove` | no | yes |
| Index, `len()`, `{:?}` | yes | yes |

Pick an array when the count is part of the problem (7 days, 12 months, 9 squares) and a vector for everything else. Most lists in real programs are vectors.

## Check yourself

```rust
fn main() {
    let mut queue = vec!["Ana", "Ben"];
    queue.push("Cy");
    queue.insert(0, "Dee");
    queue.remove(1);
    println!("{:?} {}", queue, queue.len());
}
```

```quiz
id: predict-queue
question: What does this program print?
options:
  - text: "`[\"Dee\", \"Ben\", \"Cy\"] 3`"
    correct: true
  - text: "`[\"Dee\", \"Ana\", \"Cy\"] 3`"
    why: "After the insert, index 1 holds Ana, so `remove(1)` takes Ana out, not Ben."
  - text: "`[\"Ana\", \"Ben\", \"Cy\", \"Dee\"] 4`"
    why: "`insert(0, ...)` puts the new name at the front, and `remove(1)` takes one out."
  - text: "`[\"Dee\", \"Ben\", \"Cy\"] 4`"
    why: "`len()` counts the items left after the remove: three."
explain: "Ana, Ben; then Ana, Ben, Cy; then Dee, Ana, Ben, Cy; removing index 1 takes Ana, leaving Dee, Ben, Cy."
```

```rust
fn main() {
    let mut stack = vec![1, 2, 3];
    stack.push(4);
    match stack.pop() {
        Some(top) => println!("popped {}", top),
        None => println!("empty"),
    }
    stack.push(5);
    println!("{:?}", stack);
}
```

```quiz
id: predict-pop
question: "What does this program print? (Two lines.)"
options:
  - text: "`popped 4`, then `[1, 2, 3, 5]`"
    correct: true
  - text: "`popped 1`, then `[2, 3, 4, 5]`"
    why: "`pop` takes the last item, the one pushed most recently, not the first."
  - text: "`popped 4`, then `[1, 2, 3, 4, 5]`"
    why: "The pop took the 4 out of the vector before 5 was pushed."
  - text: "`empty`, then `[1, 2, 3, 4, 5]`"
    why: "The vector has four items when `pop` runs, so the answer is `Some(4)`."
explain: "push and pop both work at the end: the last item in is the first out."
```

```rust
fn main() {
    let mut laps: Vec<u32> = Vec::new();
    for lap in 1..=4 {
        laps.push(lap * 10);
    }
    println!("{} {:?}", laps.len(), laps);
}
```

```quiz
id: predict-push-loop
question: What does this program print?
options:
  - text: "`4 [10, 20, 30, 40]`"
    correct: true
  - text: "`3 [10, 20, 30]`"
    why: "`1..=4` includes the 4, so the loop runs four times."
  - text: "`4 [0, 10, 20, 30]`"
    why: "The range starts at 1, so the first push is 1 times 10."
  - text: "`0 []`"
    why: "Each turn of the loop pushes one item onto the vector."
explain: "The loop pushes 10, 20, 30 and 40, one per turn, and the length is 4."
```

```quiz
id: array-or-vector
question: Which of these lists should be a vector rather than an array?
options:
  - text: The names of the people who join a waiting list during the day
    correct: true
    why: Nobody knows how many will join, so the list has to grow.
  - text: The number of days in each of the 12 months
    why: There are always 12 months, so an array of 12 fits.
  - text: The 9 squares of a noughts-and-crosses board
    why: A board always has 9 squares; an array of arrays fits.
explain: Use a vector when the number of items changes while the program runs.
```

## Practice

```task
id: packing-list
title: Pack for the trip
goal: |
  `~/lab/lists/packing` keeps a packing list in a vector and does not build yet. Make it build, then change the list with vector methods: the games console stays at home, so take it out with `remove`, and push `"charger"` onto the end. The program should print `["passport", "phone", "toothbrush", "charger"]` and then `4 things to pack`, with no warnings. Keep the `vec![...]` line as it is, so the list still starts with the games console in it.
hints:
  - "Read the error first: what is the compiler's help for E0596?"
  - "The games console is the item at index 2."
  - "`remove` goes before `push`, so the charger ends up last."
folder: /home/learner/lab/lists/packing
setup: |
  @include shared/vectors.sh
checks:
  - name: The program prints the packing list and its length
    run: sy-run /home/learner/lab/lists/packing
    expect: |-
      ["passport", "phone", "toothbrush", "charger"]
      4 things to pack
  - name: The list still starts with the games console in it
    run: grep -c -F 'vec!["passport", "phone", "games console", "toothbrush"]' /home/learner/lab/lists/packing/src/main.rs
    expect: "1"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/lists/packing
    expect: no warnings
solution: |
  cd /home/learner/lab/lists/packing
  cat > src/main.rs <<'RS'
  fn main() {
      let mut packing = vec!["passport", "phone", "games console", "toothbrush"];

      packing.remove(2);
      packing.push("charger");

      println!("{:?}", packing);
      println!("{} things to pack", packing.len());
  }
  RS
  cargo run
```

The next project is a library, as in [[text]]: a package of functions with no `main`, so `cargo run` has nothing to run in it. `cargo build` tells you whether it compiles, and the task's checks call your function themselves with their own numbers, so the function has to be right for every input and not only one. The word `pub` in front of `fn` lets those checks call it from outside the file; [[organizing-code]] explains it.

```task
id: train-departures
title: A train timetable
goal: |
  In `~/lab/lists/timetable`, `src/lib.rs` has a function `departures(first, every, count)` that should give the times of the next `count` trains, in minutes after six o'clock: the first train leaves at `first`, then one leaves every `every` minutes. So `departures(5, 15, 4)` is `[5, 20, 35, 50]`, and `departures(12, 20, 0)` is an empty vector. Right now it only ever pushes the first train. Finish it with a `for` loop that pushes one time per train, and leave no warnings.
hints:
  - "A `for` over `0..count` runs once per train, with the train's number, from 0, in the loop variable."
  - "Train number `i` leaves `i * every` minutes after the first."
  - "Push `first + i * every` inside the loop, and remove the push that is there now."
folder: /home/learner/lab/lists/timetable
setup: |
  @include shared/vectors.sh
checks:
  - name: departures gives every train's time
    run: |
      sy-test /home/learner/lab/lists/timetable <<'RS'
      use timetable::departures;

      #[test]
      fn every_quarter_hour() {
          assert_eq!(departures(5, 15, 4), vec![5, 20, 35, 50]);
      }

      #[test]
      fn other_timetables() {
          assert_eq!(departures(7, 30, 2), vec![7, 37]);
          assert_eq!(departures(0, 10, 1), vec![0]);
      }

      #[test]
      fn no_trains() {
          assert_eq!(departures(12, 20, 0), Vec::<u32>::new());
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/lists/timetable
    expect: no warnings
solution: |
  cd /home/learner/lab/lists/timetable
  cat > src/lib.rs <<'RS'
  // The departure times of the next `count` trains, in minutes after six o'clock:
  // the first leaves at `first`, then one leaves every `every` minutes.
  pub fn departures(first: u32, every: u32, count: u32) -> Vec<u32> {
      let mut times = Vec::new();
      for i in 0..count {
          times.push(first + i * every);
      }
      times
  }
  RS
  cargo build
```

````mistakes Common mistakes with vectors
- **Forgetting `mut`.** Every `push`, `pop`, `insert`, `remove` and `clear` changes the vector, so it has to be made with `let mut`. The help shows where the word goes:

  ```text
  error[E0596]: cannot borrow `shopping` as mutable, as it is not declared as mutable
   --> src/main.rs:3:5
    |
  3 |     shopping.push("eggs");
    |     ^^^^^^^^ cannot borrow as mutable
    |
  help: consider changing this to be mutable
    |
  2 |     let mut shopping = vec!["bread", "milk"];
    |         +++
  ```

  "Borrow as mutable" means lending the vector to `push` so it can change it; [[memory-and-ownership]] explains the words.
- **An empty vector with no type.** `Vec::new()` alone does not say what the items will be. Write the type, `let shopping: Vec<&str> = Vec::new();`, or push an item later so Rust can see it:

  ```text
  error[E0282]: type annotations needed for `Vec<_>`
   --> src/main.rs:2:9
    |
  2 |     let shopping = Vec::new();
    |         ^^^^^^^^   ---------- type must be known at this point
  ```
- **Pushing the wrong type.** A `Vec` of numbers takes only numbers, so `scores.push("100")` is `E0308: mismatched types`, "expected integer, found `&str`". Write `scores.push(100)`, without the quotes.
- **`contains` without `&`.** `scores.contains(88)` is `E0308`, "expected `&{integer}`, found integer". The help, `consider borrowing here`, adds the `&`: `scores.contains(&88)`.
- **Expecting `insert` or `remove` to leave the other indexes alone.** Every item after the change moves one place, so an index you noted before an `insert` or `remove` may point at a different item after it.
````

## Words from this lesson

- **vector** (`Vec`): a list that can grow and shrink while the program runs.
- **`Vec<T>`**: the type of a vector whose items have type `T`, such as `Vec<i32>`.
- **push**: add an item to the end of a list.
- **pop**: take the last item off the end of a list; it answers `Some(item)` or `None`.
- **insert** and **remove**: put an item in, or take one out, at an index, moving the items after it.
- **capacity**: how many items a vector has room for before it must move to a bigger place.
- **heap**: the part of memory where data that can change size, such as a vector's items, is kept.
