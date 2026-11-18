---
id: looking-up-by-key
title: Looking up by key
summary: A map stores values under keys, so a program can find a price by the item's name instead of searching a list. This lesson builds a shop's price list with Rust's HashMap and uses its core operations, insert, get and remove.
minutes: 30
objectives:
  - Say what a map, a key and a value are, and name the operations every map has
  - Make a HashMap, add pairs to it, and find, replace and remove them
  - Handle a key that is missing with get and Option, and know why square brackets can panic
  - Say why a HashMap prints its pairs in a different order from run to run
sources:
  - title: The Rust Programming Language, Storing Keys with Associated Values in Hash Maps
    url: https://doc.rust-lang.org/book/ch08-03-hash-maps.html
  - title: The standard library, HashMap
    url: https://doc.rust-lang.org/std/collections/struct.HashMap.html
  - title: The rustc error index, E0433
    url: https://doc.rust-lang.org/error_codes/E0433.html
resources:
  - title: Rust by Example, HashMap
    url: https://doc.rust-lang.org/rust-by-example/std/hash.html
    kind: guide
    note: A short phone-book program that inserts, looks up, removes and loops over a HashMap.
  - title: Rustlings, hashmaps exercises
    url: https://github.com/rust-lang/rustlings/tree/main/exercises/11_hashmaps
    kind: lab
    note: Three small programs to fix with a HashMap, in the same style as this course's tasks.
---

## Finding a price by its name

A shop's till scans a loaf of bread and has to show its price. If the prices sat in a list of pairs, the till would
have to walk down the list, comparing names one at a time, until it reached "bread". A shop with ten thousand items
would make every scan slow. What the till wants is to say "bread" and get the price straight back. That is the job of
a map.

## A map holds values under keys

A **map** is a collection of pairs. A **collection** is one value that holds many values, as the vectors of
[[lists]] do. Each pair in a map has a **key**, the thing you look up by, and a **value**, the thing you get back.
A shop's price list is a map from an item's name (the key) to its price (the value):

```text
  prices: a map from an item's name to its price in cents

     key          value
  +----------+----------+
  |  "bread" |   250    |
  |  "milk"  |   120    |
  |  "eggs"  |   310    |
  +----------+----------+

  look up "milk"  ->  found: 120
  look up "tea"   ->  not there
```

A dictionary is a map from a word to its meaning, and a phone book is a map from a name to a number. Two rules
make a map a map:

- Each key appears at most once. The price list cannot have two rows for "bread".
- Values may repeat. Milk and a newspaper may both cost 120.

Programmers describe a kind of data by what you can do with it, without saying how it is built inside. That
description is called an **abstract data type**. The map, also called a **dictionary**, is an abstract data type with
three main operations: **insert** a pair, **find** the value for a key, and **remove** a pair. Most languages have
maps (Python calls them dicts, JavaScript has `Map`), and they all offer these three. Rust has two: `HashMap`, in
this lesson, and `BTreeMap`, which keeps its keys sorted, in the lesson Maps in order later in this module.

## A HashMap in Rust

Rust comes with a large amount of ready-made code called the **standard library**, or `std`. `Vec` and `String` are
part of it and always ready to use. `HashMap` is part of it too, but a program has to ask for it by name with a `use`
line at the top of the file. Here is a shop with three prices, in a project called `shop`:

```rust
use std::collections::HashMap;

fn main() {
    let mut prices = HashMap::new();
    prices.insert("bread", 250);
    prices.insert("milk", 120);
    prices.insert("eggs", 310);

    match prices.get("milk") {
        Some(price) => println!("milk costs {price} cents"),
        None => println!("we do not sell milk"),
    }
    match prices.get("tea") {
        Some(price) => println!("tea costs {price} cents"),
        None => println!("we do not sell tea"),
    }
    println!("{} items for sale", prices.len());
}
```

```console
$ cargo run
   Compiling shop v0.1.0 (/home/learner/lab/maps-and-sets/shop)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/shop`
milk costs 120 cents
we do not sell tea
3 items for sale
```

Line by line:

- `use std::collections::HashMap;` brings the name `HashMap` into this file. `std` is the standard library,
  `collections` is the part of it that holds collections, and `::` goes one level down, like a folder in a path.
  Without this line, Rust does not know what `HashMap` means.
- `HashMap::new()` makes an empty map. It is `mut` because the next lines change it.
- `insert("bread", 250)` adds a pair: the key `"bread"` and the value `250`.
- `get("milk")` finds the value for a key. A key might not be there, so `get` cannot promise a value. It returns an
  `Option`, the type from [[enums-and-options]]: `Some(price)` when the key is there, and `None` when it is not.
  Rust has no "null" to return for a missing key, so the `match` must handle both cases.
- `len()` counts the pairs, as it counts the items of a `Vec`.

Nothing in the program says what types the keys and values have. Rust works them out from the first `insert`: the
keys are text (`&str`) and the values are whole numbers. The full name of the type is `HashMap<&str, i32>`, with the
key's type first and the value's type second, inside angle brackets, the way `Vec<i32>` names a vector of `i32`.
Every key in one map has the same type, and so does every value. You can write the type yourself, and when the map
starts empty and nothing goes in yet, you have to:

```rust
let prices: HashMap<&str, u32> = HashMap::new();
```

### What `get` gives back

`get` does not hand over the value itself. It **lends** it: you get a look at the value that stays inside the map,
written `&` in front of its type, as with the `&str` of [[text]]. For `prices`, `get` returns `Option<&i32>`.
Printing a lent value works as you saw. To take the number out and store it in a variable of your own, put a `*` in
front of the name, which means "the value this lends":

```rust
use std::collections::HashMap;

fn main() {
    let stock = HashMap::from([("pens", 12), ("ink", 3)]);

    let pens = match stock.get("pens") {
        Some(count) => *count,
        None => 0,
    };
    let glue = match stock.get("glue") {
        Some(count) => *count,
        None => 0,
    };
    println!("pens: {pens}, glue: {glue}");

    let ink = stock.get("ink").copied().unwrap_or(0);
    println!("ink: {ink}");
}
```

```console
$ cargo run
   Compiling shop v0.1.0 (/home/learner/lab/maps-and-sets/shop)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/shop`
pens: 12, glue: 0
ink: 3
```

- `HashMap::from([...])` builds a map in one go from an array of pairs. Each pair is a tuple, as in [[structs]]:
  `("pens", 12)` is the key `"pens"` with the value `12`.
- `Some(count) => *count` makes the `match` give the number itself, and `None => 0` gives 0 for an item the shop
  never stocked. Both arms now give a plain number, so `pens` is a number.
- The last `let` says the same thing in one line. `copied()` turns `Some` of a lent number into `Some` of a copy of
  it, and `unwrap_or(0)` gives the number inside a `Some`, or 0 for `None`.

[[memory-and-ownership]] explains lending, `&` and `*` in full. For now, read `&` as "a look at" and `*` as "the
value itself".

## Changing a map

`insert` with a key that is already there replaces its value. `remove` takes a pair out. Both tell you what was
there before, in an `Option`:

```rust
use std::collections::HashMap;

fn main() {
    let mut prices = HashMap::from([("bread", 250), ("milk", 120), ("eggs", 310)]);

    let old = prices.insert("milk", 135);
    println!("milk was {old:?}, now {:?}", prices.get("milk"));

    let old = prices.insert("tea", 400);
    println!("tea was {old:?}, now {:?}", prices.get("tea"));

    let gone = prices.remove("eggs");
    println!("removed eggs: {gone:?}");
    let gone = prices.remove("eggs");
    println!("removed eggs again: {gone:?}");

    println!("sells bread? {}", prices.contains_key("bread"));
    println!("sells eggs? {}", prices.contains_key("eggs"));
    println!("{} items for sale", prices.len());
}
```

```console
$ cargo run
   Compiling shop v0.1.0 (/home/learner/lab/maps-and-sets/shop)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/shop`
milk was Some(120), now Some(135)
tea was None, now Some(400)
removed eggs: Some(310)
removed eggs again: None
sells bread? true
sells eggs? false
3 items for sale
```

- `insert("milk", 135)` replaced 120 with 135 and returned the old value, `Some(120)`. A map still has one pair for
  milk: a key never appears twice.
- `insert("tea", 400)` added a new pair, and returned `None`, since there was no old value.
- `remove("eggs")` took the pair out and returned its value, `Some(310)`. Removing it again found nothing: `None`.
- `contains_key` answers yes or no, a `bool`, without giving the value.
- Three pairs are left: bread, milk and tea.

## A map has no order

Print a whole map with `{:?}` and run the program a few times:

```rust
use std::collections::HashMap;

fn main() {
    let mut prices = HashMap::new();
    prices.insert("bread", 250);
    prices.insert("milk", 120);
    prices.insert("eggs", 310);
    println!("{prices:?}");
}
```

```console
$ cargo run
   Compiling shop v0.1.0 (/home/learner/lab/maps-and-sets/shop)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/shop`
{"bread": 250, "milk": 120, "eggs": 310}
$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/shop`
{"eggs": 310, "milk": 120, "bread": 250}
$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/shop`
{"eggs": 310, "bread": 250, "milk": 120}
```

Same program, same pairs, three different orders. A `HashMap` does not remember the order you inserted things in,
and does not sort them. The same goes for a `for` loop over a map, which visits every pair, in whatever order the
map has them in that run:

```rust
for (item, price) in &prices {
    println!("{item} costs {price}");
}
```

The `&` lends the map to the loop, so the map is still there after it. Each turn gets one pair, which the pattern
`(item, price)` takes apart. When a program must print in an order, it loops over a list of keys in that order and
looks each one up, as the next example does, or it uses a `BTreeMap`. The lesson How a hash map works explains where
the order comes from, and why Rust shuffles it on purpose.

## Looking up a whole shopping list

Here is the till at last: a list of items scanned, each looked up in the map, and a total.

```rust
use std::collections::HashMap;

fn main() {
    let prices: HashMap<&str, u32> = HashMap::from([
        ("bread", 250),
        ("milk", 120),
        ("eggs", 310),
        ("apples", 95),
    ]);
    let basket = ["milk", "apples", "bread", "apples", "fish"];

    let mut total = 0;
    for item in basket {
        match prices.get(item) {
            Some(price) => {
                println!("{item:>8}: {price:>4}");
                total += price;
            }
            None => println!("{item:>8}: not sold here"),
        }
    }
    println!("   total: {total:>4}");
}
```

```console
$ cargo run
   Compiling shop v0.1.0 (/home/learner/lab/maps-and-sets/shop)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/shop`
    milk:  120
  apples:   95
   bread:  250
  apples:   95
    fish: not sold here
   total:  560
```

- The basket is an ordinary array, so the lines come out in the basket's order, every run.
- Each item is one `get`, wherever it is in the map. The till never walks the price list.
- `total += price` adds the lent price to the total. Rust lets `+=` read through the `&` for numbers.
- `{item:>8}` makes the name 8 characters wide and lines it up on the right, as in [[values-and-types]], so the
  prices line up.
- "fish" is not in the map, so `get` returned `None` and the program said so instead of crashing.

## Square brackets panic on a missing key

You can also read a map with square brackets, like a vector: `prices["bread"]`. It gives the value itself, not an
`Option`, so it has nothing to give for a key that is not there. It panics:

```rust
use std::collections::HashMap;

fn main() {
    let prices = HashMap::from([("bread", 250), ("milk", 120)]);
    println!("bread: {}", prices["bread"]);
    println!("tea: {}", prices["tea"]);
}
```

```console
$ cargo run
   Compiling shop v0.1.0 (/home/learner/lab/maps-and-sets/shop)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/shop`
bread: 250

thread 'main' (6420) panicked at src/main.rs:6:31:
no entry found for key
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

The panic points at line 6, column 31, where `["tea"]` starts, and says "no entry found for key". Use square brackets
only for a key that cannot be missing, such as one you inserted two lines earlier. For a key that comes from a list,
a person or another part of the program, use `get` and handle `None`.

## Check yourself

Read each program and work out what it prints before you pick an answer.

```rust
let mut stock = HashMap::new();
stock.insert("pens", 4);
stock.insert("ink", 2);
stock.insert("pens", 9);
println!("{} {:?}", stock.len(), stock.get("pens"));
```

```quiz
id: predict-insert-twice
question: What does the program above print?
options:
  - text: "`2 Some(9)`"
    correct: true
  - text: "`3 Some(9)`"
    why: The second insert for "pens" replaces its value. A key appears at most once, so there are two pairs.
  - text: "`2 Some(4)`"
    why: A later insert for the same key wins; the 4 is replaced.
  - text: "`3 Some(4)`"
    why: There are two keys, and "pens" now holds 9.
explain: "`insert` with a key that is already there replaces the value. The map has \"pens\" and \"ink\", and \"pens\" holds 9."
```

```rust
let ages = HashMap::from([("Ana", 31), ("Bo", 27)]);
match ages.get("ana") {
    Some(age) => println!("{age}"),
    None => println!("nobody"),
}
```

```quiz
id: predict-case
question: What does the program above print?
options:
  - text: "`nobody`"
    correct: true
  - text: "`31`"
    why: "The key is \"Ana\" with a capital A. \"ana\" is different text, so it is a different key."
  - text: The program panics
    why: "`get` never panics. A missing key gives `None`."
explain: Keys are compared exactly. Text that differs in one capital letter is a different key.
```

```rust
let mut rooms = HashMap::from([("Ana", 12), ("Bo", 14)]);
let first = rooms.remove("Bo");
let second = rooms.remove("Bo");
println!("{first:?} {second:?} {}", rooms.len());
```

```quiz
id: predict-remove-twice
question: What does the program above print?
options:
  - text: "`Some(14) None 1`"
    correct: true
  - text: "`Some(14) Some(14) 0`"
    why: The first `remove` took the pair out, so the second finds nothing.
  - text: "`14 None 1`"
    why: "`remove` returns an `Option`, so the removed value prints as `Some(14)`."
  - text: The program panics on the second `remove`
    why: "Removing a key that is not there is not an error. It returns `None`."
explain: "`remove` gives back the value it took out, in `Some`, or `None` when the key was not there."
```

```quiz
id: dictionary-operations
question: Which three operations does every map, in any language, offer?
options:
  - text: Insert a pair, find the value for a key, remove a pair
    correct: true
  - text: Push to the end, pop from the end, sort
    why: Those are list operations. A map has no end and no order to sort.
  - text: Read by position, write by position, count
    why: A map is read by key, not by position.
explain: These three are the dictionary operations of the map abstract data type. HashMap's are `insert`, `get` and `remove`.
```

## Practice

The **Prepare the sandbox for this task** button makes the task's project in `~/lab/maps-and-sets`, unless it is
already there, so pressing it again never wipes your work.

```task
id: fix-price-check
title: A price check that does not crash
goal: |
  `~/lab/maps-and-sets/price_check` looks up the price of each item on a shopping list. It does not build, and once it
  builds, it crashes on an item the shop does not sell. Fix it so that `cargo run` prints `eggs: 310 cents`,
  `tea: not sold here` and `bread: 250 cents`, one per line, with no warnings.
hints:
  - "Run `cargo run` and read the error: rustc's help shows the `use` line that is missing."
  - "`prices[item]` panics when `item` is not a key. `prices.get(item)` returns an `Option` you can `match` on."
  - "In the `Some(price)` arm print the price; in the `None` arm print `not sold here`."
folder: /home/learner/lab/maps-and-sets/price_check
setup: |
  @include shared/looking-up.sh
checks:
  - name: The program prints a price or "not sold here" for each item
    run: sy-run /home/learner/lab/maps-and-sets/price_check
    expect: |-
      eggs: 310 cents
      tea: not sold here
      bread: 250 cents
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/maps-and-sets/price_check
    expect: no warnings
solution: |
  cd /home/learner/lab/maps-and-sets/price_check
  cat > src/main.rs <<'RS'
  use std::collections::HashMap;

  fn main() {
      let prices = HashMap::from([
          ("bread", 250),
          ("milk", 120),
          ("eggs", 310),
          ("apples", 95),
      ]);
      let list = ["eggs", "tea", "bread"];

      for item in list {
          match prices.get(item) {
              Some(price) => println!("{item}: {price} cents"),
              None => println!("{item}: not sold here"),
          }
      }
  }
  RS
  cargo run
```

```task
id: stock-room
title: Keep the stock room
goal: |
  `~/lab/maps-and-sets/stock` is a **library** project: it has no `main`, only functions, in `src/lib.rs`, and the
  checks call them with tests of their own. The stock is a `HashMap<String, u32>` from an item's name to how many the
  shop has. Each function body is `todo!(...)`, a placeholder that builds but panics with "not yet implemented" when
  it runs. Replace both:

  - `count_of(stock, item)` returns how many of `item` there are, and 0 for an item that is not in the map.
  - `sell_one(stock, item)` sells one: it takes 1 off the item's count and returns `true`. When that was the last
    one, the item leaves the map. When there are none, it changes nothing and returns `false`.

  `&mut` in front of a type, as in `stock: &mut HashMap<String, u32>`, lends the map with permission to change it.
  `item.to_string()` turns the `&str` into a `String` when you need one as a key.
hints:
  - "`count_of` is the `match` from the lesson: `Some(count) => *count` and `None => 0`."
  - "`sell_one` can start with `let count = count_of(stock, item);` and return `false` when it is 0."
  - "For the last one, `stock.remove(item);`. Otherwise `stock.insert(item.to_string(), count - 1);` replaces the count."
folder: /home/learner/lab/maps-and-sets/stock
setup: |
  @include shared/looking-up.sh
checks:
  - name: count_of gives the count, and 0 for a missing item
    run: |
      sy-test /home/learner/lab/maps-and-sets/stock <<'RS'
      use std::collections::HashMap;
      use stock::count_of;
      #[test]
      fn counts() {
          let s = HashMap::from([(String::from("pens"), 3), (String::from("maps"), 1)]);
          assert_eq!(count_of(&s, "pens"), 3);
          assert_eq!(count_of(&s, "maps"), 1);
          assert_eq!(count_of(&s, "ink"), 0);
      }
      RS
    expect: ok
  - name: sell_one takes one off and returns true
    run: |
      sy-test /home/learner/lab/maps-and-sets/stock <<'RS'
      use std::collections::HashMap;
      use stock::sell_one;
      #[test]
      fn sells() {
          let mut s = HashMap::from([(String::from("pens"), 3), (String::from("maps"), 1)]);
          assert!(sell_one(&mut s, "pens"));
          assert_eq!(s.get("pens"), Some(&2));
          assert_eq!(s.len(), 2);
      }
      RS
    expect: ok
  - name: Selling the last one removes the item
    run: |
      sy-test /home/learner/lab/maps-and-sets/stock <<'RS'
      use std::collections::HashMap;
      use stock::sell_one;
      #[test]
      fn last_one_leaves() {
          let mut s = HashMap::from([(String::from("pens"), 3), (String::from("maps"), 1)]);
          assert!(sell_one(&mut s, "maps"));
          assert!(!s.contains_key("maps"));
          assert_eq!(s.len(), 1);
      }
      RS
    expect: ok
  - name: An item with none in stock is not sold, and the map does not change
    run: |
      sy-test /home/learner/lab/maps-and-sets/stock <<'RS'
      use std::collections::HashMap;
      use stock::sell_one;
      #[test]
      fn none_left() {
          let start = HashMap::from([(String::from("pens"), 3), (String::from("maps"), 1)]);
          let mut s = start.clone();
          assert!(!sell_one(&mut s, "ink"));
          assert_eq!(s, start);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/maps-and-sets/stock
    expect: no warnings
solution: |
  cd /home/learner/lab/maps-and-sets/stock
  cat > src/lib.rs <<'RS'
  use std::collections::HashMap;

  // How many of `item` the shop has. An item the shop has never stocked has 0.
  pub fn count_of(stock: &HashMap<String, u32>, item: &str) -> u32 {
      match stock.get(item) {
          Some(count) => *count,
          None => 0,
      }
  }

  // Sells one `item`: takes 1 off its count and returns true. When that was the last one,
  // the item leaves the map. An item with none in stock is not sold, and the answer is false.
  pub fn sell_one(stock: &mut HashMap<String, u32>, item: &str) -> bool {
      let count = count_of(stock, item);
      if count == 0 {
          return false;
      }
      if count == 1 {
          stock.remove(item);
      } else {
          stock.insert(item.to_string(), count - 1);
      }
      true
  }
  RS
```

```mistakes
- **No `use` line.** `HashMap` is in the standard library but not ready to use until you name it:
  ``error[E0433]: cannot find type `HashMap` in this scope``, with "use of undeclared type `HashMap`". The help
  shows the fix: `1 + use std::collections::HashMap;`.
- **A map that is not `mut`.** `insert` and `remove` change the map, so it must be `let mut`. Without it:
  ``error[E0596]: cannot borrow `prices` as mutable, as it is not declared as mutable``, and the help adds the `mut`.
- **An empty map with no type.** `let prices = HashMap::new();` with nothing inserted gives
  ``error[E0282]: type annotations needed for `HashMap<_, _>` ``. Write the type:
  `let prices: HashMap<&str, u32> = HashMap::new();`.
- **Two kinds of value in one map.** After `prices.insert("bread", 250);`, the line `prices.insert("milk", "120");`
  gives `error[E0308]: mismatched types` with "expected integer, found `&str`". Every value in a map has one type.
- **Forgetting `*` when taking a value out.** `Some(count) => count, None => 0` gives
  ``error[E0308]: `match` arms have incompatible types``, with "expected `&{integer}`, found integer": one arm
  gives a lent number and the other a number. Write `Some(count) => *count`.
- **Changing a value with square brackets.** `prices["milk"] = 135;` gives
  ``error[E0594]: cannot assign to data in an index of `HashMap<&str, i32>` ``. Use `insert`, which replaces the
  value.
- **Square brackets on a missing key.** `prices["tea"]` builds, then panics with `no entry found for key`. Use `get`.
```

## Words from this lesson

- **map**: a collection of pairs, each a key and a value, where you find a value by its key.
- **collection**: one value that holds many values, such as a `Vec` or a `HashMap`.
- **key**: what you look a value up by; each key appears at most once in a map.
- **value**: what a map stores under a key; values may repeat.
- **dictionary**: another name for a map.
- **abstract data type**: a kind of data described by its operations, not by how it is built.
- **insert, find, remove**: the three dictionary operations; in a `HashMap`, `insert`, `get` and `remove`.
- **standard library** (`std`): the ready-made code that comes with Rust.
- **`use`**: a line that brings a name from a library into the file, such as `use std::collections::HashMap;`.
- **`HashMap<K, V>`**: Rust's usual map, with keys of type `K` and values of type `V`.
- **lend** (`&`): give a look at a value that stays where it is; `get` lends the value in the map.
- **`*`**: in front of a lent value, the value itself.
