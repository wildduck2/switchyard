---
id: grouping-with-a-map
title: Grouping with a map
summary: A map whose values are lists gathers items into groups, such as library books by genre or students by grade. This lesson groups with entry and push, groups by a key a function computes, and adds up amounts per group.
minutes: 30
objectives:
  - Gather items into groups with a map from a key to a Vec, using entry, or_insert and push
  - Group by a key that a function works out from each item, such as a grade from a score
  - Add up an amount per group, and say how that relates to counting
sources:
  - title: The standard library, Entry::or_insert
    url: https://doc.rust-lang.org/std/collections/hash_map/enum.Entry.html#method.or_insert
  - title: The standard library, Entry::or_default
    url: https://doc.rust-lang.org/std/collections/hash_map/enum.Entry.html#method.or_default
  - title: The standard library, Vec
    url: https://doc.rust-lang.org/std/vec/struct.Vec.html
resources:
  - title: Rust by Example, HashMap
    url: https://doc.rust-lang.org/rust-by-example/std/hash.html
    kind: guide
    note: More small map programs to read and run, including ones whose values are not plain numbers.
  - title: The rustc error index, E0599
    url: https://doc.rust-lang.org/error_codes/E0599.html
    kind: reference
    note: The "no method found" error you meet when you call a Vec method on the Option that get returns.
---

## Books back on the shelves

A library's returns trolley is full of books, and each one goes back on the shelf for its genre. Before walking the
aisles, the librarian sorts the trolley into piles: one pile for science fiction, one for poetry, one for classics.
Nobody knew in advance which genres would turn up or how many books each pile would get. That is **grouping**:
putting items together by something they share, which is called the **group key**. A map does it the way the piles
do, with one key per group and the items of that group as its value.

## The idea: a map from a key to a list

In the lesson Counting with a map, each value was a number. Here each value is a whole `Vec`: the list of items in
that group. Every item goes onto the end of its group's list, and a group that does not exist yet starts as an empty
list.

```text
  the trolley (title, genre)             by_genre after grouping
  --------------------------             --------------------------------------------
  ("Dune", "sci-fi")                     "sci-fi"  -> ["Dune", "Solaris", "Neuromancer"]
  ("Emma", "classic")                    "classic" -> ["Emma", "Persuasion"]
  ("Solaris", "sci-fi")         ==>      "poetry"  -> ["Ariel"]
  ("Ariel", "poetry")
  ("Persuasion", "classic")
  ("Neuromancer", "sci-fi")
```

Two things stay true of every grouping:

- Every item lands in exactly one group, so the group sizes add up to the number of items: 3 + 2 + 1 = 6.
- Inside a group, items keep the order they arrived in, because a `Vec` keeps order. The map has no order between
  groups, but each group's list does.

## Grouping in Rust

```rust
use std::collections::HashMap;

fn main() {
    let books = [
        ("Dune", "sci-fi"),
        ("Emma", "classic"),
        ("Solaris", "sci-fi"),
        ("Ariel", "poetry"),
        ("Persuasion", "classic"),
        ("Neuromancer", "sci-fi"),
    ];

    let mut by_genre: HashMap<&str, Vec<&str>> = HashMap::new();
    for (title, genre) in books {
        by_genre.entry(genre).or_insert(Vec::new()).push(title);
    }

    for genre in ["classic", "poetry", "sci-fi", "travel"] {
        match by_genre.get(genre) {
            Some(titles) => println!("{genre} ({}): {titles:?}", titles.len()),
            None => println!("{genre}: no books"),
        }
    }
}
```

```console
$ cargo run
   Compiling shelves v0.1.0 (/home/learner/lab/maps-and-sets/shelves)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/shelves`
classic (2): ["Emma", "Persuasion"]
poetry (1): ["Ariel"]
sci-fi (3): ["Dune", "Solaris", "Neuromancer"]
travel: no books
```

- `HashMap<&str, Vec<&str>>` is a map from text to a vector of text: a genre to its titles. Writing the type out
  makes the program easier to read, though Rust could work it out.
- `for (title, genre) in books` takes each pair apart, as in [[structs]].
- `by_genre.entry(genre).or_insert(Vec::new()).push(title)` is the whole grouping step. `entry(genre)` finds the
  genre's place. `or_insert(Vec::new())` puts an empty vector there if the genre is new, and either way hands back
  the vector in the map, mutably lent. `.push(title)` adds the title to the end of that vector, right inside the map.
- Unlike counting, no `*` is needed. A method call such as `.push` reaches through the loan by itself. The `*` was
  for `+=`, which works on the number itself.
- The printing loop asks for groups in its own order. `titles.len()` is the size of a group, and "travel" was never
  a key, so `get` returns `None`.

### A shorter way: `or_default`

Every type that has an obvious "empty" or "zero" value has a **default**: `0` for numbers, an empty `String`, an
empty `Vec`. `or_default()` fills an empty entry with the default of the value's type, so
`entry(genre).or_default().push(title)` does the same as `or_insert(Vec::new())`. It needs the map's type to be
known, which is one more reason to write it out.

### Walking every group

To print every group without listing the keys yourself, walk the map, and inside the loop walk each group's vector.
Here is the end of the shelves program written that way, run twice:

```rust
    for (genre, titles) in &by_genre {
        println!("{genre}:");
        for title in titles {
            println!("  {title}");
        }
    }
```

```console
$ cargo run
   Compiling shelves v0.1.0 (/home/learner/lab/maps-and-sets/shelves)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/shelves`
sci-fi:
  Dune
  Solaris
  Neuromancer
classic:
  Emma
  Persuasion
poetry:
  Ariel
$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/shelves`
classic:
  Emma
  Persuasion
sci-fi:
  Dune
  Solaris
  Neuromancer
poetry:
  Ariel
```

- The outer loop takes one pair at a time: a genre, and its vector of titles, lent.
- The inner loop, a loop inside a loop as in [[repetition]], walks that vector. `for title in titles` works on the
  lent vector and visits its titles in order.
- The genres came out in a different order on the second run, because the map has no order. The titles inside each
  genre came out in the same order both times, the order they were pushed. That is the second rule from the start of
  this lesson, seen in real output. The lesson Maps in order shows how to get the groups sorted too.

## A key you work out

The group key does not have to be part of the item. A function can work it out. Here exam scores are grouped by
grade, and a function with a `match` on ranges, from [[decisions]], turns each score into its grade:

```rust
use std::collections::HashMap;

fn grade(score: u32) -> char {
    match score {
        90..=100 => 'A',
        75..=89 => 'B',
        50..=74 => 'C',
        _ => 'F',
    }
}

fn main() {
    let results = [("Ana", 93), ("Bo", 61), ("Cy", 78), ("Dee", 44), ("Eli", 97), ("Fay", 70)];

    let mut by_grade: HashMap<char, Vec<&str>> = HashMap::new();
    for (name, score) in results {
        by_grade.entry(grade(score)).or_default().push(name);
    }

    for g in ['A', 'B', 'C', 'F'] {
        match by_grade.get(&g) {
            Some(names) => println!("{g}: {names:?}"),
            None => println!("{g}: nobody"),
        }
    }
}
```

```console
$ cargo run
   Compiling grades v0.1.0 (/home/learner/lab/maps-and-sets/grades)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/grades`
A: ["Ana", "Eli"]
B: ["Cy"]
C: ["Bo", "Fay"]
F: ["Dee"]
```

- `grade(score)` is the key: Ana's 93 becomes `'A'`, so Ana goes into the `'A'` group.
- The groups hold names, not scores. You choose what goes into the list: the whole item, or the part you need.
- `by_grade.get(&g)` lends the `char` key with `&`, as in the lesson before.

The same shape groups words by their first letter, readings by day, or orders by customer: one function from an
item to its key, and one `entry(...).or_default().push(...)` line.

## Adding up per group

Sometimes you do not need the items in a group, only their total. Then the value is a number, and each item adds its
amount to its group's number. Here is a week of spending, in cents, totalled per category:

```rust
use std::collections::HashMap;

fn main() {
    // one week of spending, in cents: (category, amount)
    let spending = [
        ("food", 1250),
        ("bus", 300),
        ("food", 875),
        ("books", 1599),
        ("bus", 300),
        ("food", 2010),
    ];

    let mut totals: HashMap<&str, u32> = HashMap::new();
    for (category, amount) in spending {
        *totals.entry(category).or_insert(0) += amount;
    }

    for category in ["food", "bus", "books", "films"] {
        let total = totals.get(category).copied().unwrap_or(0);
        println!("{category:>6}: {total:>5}");
    }
}
```

```console
$ cargo run
   Compiling budget v0.1.0 (/home/learner/lab/maps-and-sets/budget)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/budget`
  food:  4135
   bus:   600
 books:  1599
 films:     0
```

This is the counting line from the lesson before with `amount` in place of `1`: food is 1250 + 875 + 2010 = 4135.
Counting is the special case of adding up where every item is worth 1. Whether you keep a list, a count or a total
per group, the shape is the same: find the group's entry, start it empty or at zero, and add this item to it.

## Check yourself

Read each program and work out what it prints before you pick an answer.

```rust
let mut by_letter: HashMap<char, Vec<&str>> = HashMap::new();
for name in ["Ana", "Ben", "Ali", "Bea", "Cy"] {
    let first = name.chars().next().unwrap();
    by_letter.entry(first).or_insert(Vec::new()).push(name);
}
println!("{} {:?}", by_letter.len(), by_letter.get(&'A'));
```

```quiz
id: predict-first-letter
question: "What does the program above print? (`name.chars().next()` is the first character of the name, in a `Some`, and `unwrap()` takes it out.)"
options:
  - text: "`3 Some([\"Ana\", \"Ali\"])`"
    correct: true
  - text: "`5 Some([\"Ana\", \"Ali\"])`"
    why: "`len()` counts the groups, A, B and C, not the names."
  - text: "`3 Some([\"Ali\", \"Ana\"])`"
    why: Inside a group, names keep the order they were pushed in. Ana came first.
  - text: "`3 Some([\"Ali\"])`"
    why: "`push` adds to the group's vector. Nothing is replaced."
explain: Three groups, A, B and C, and the A group holds Ana and Ali in the order they arrived.
```

```rust
let mut by_day: HashMap<&str, Vec<u32>> = HashMap::new();
for (day, temp) in [("Mon", 14), ("Tue", 17), ("Mon", 9), ("Mon", 12)] {
    by_day.insert(day, vec![temp]);
}
println!("{:?} {:?}", by_day.get("Mon"), by_day.get("Wed"));
```

```quiz
id: predict-insert-group
question: What does the program above print?
options:
  - text: "`Some([12]) None`"
    correct: true
  - text: "`Some([14, 9, 12]) None`"
    why: "`insert` replaces Monday's vector each time with a new one-item vector. Only the last survives."
  - text: "`Some([14]) None`"
    why: The first vector is replaced, not kept. The last insert for "Mon" wins.
explain: "`insert(day, vec![temp])` throws the old group away. To add to a group, use `entry(day).or_default().push(temp)`."
```

```rust
let mut totals = HashMap::new();
for (who, paid) in [("Ana", 12), ("Bo", 5), ("Ana", 8), ("Cy", 0)] {
    *totals.entry(who).or_insert(0) += paid;
}
println!("{} {:?} {:?}", totals.len(), totals.get("Ana"), totals.get("Cy"));
```

```quiz
id: predict-totals
question: What does the program above print?
options:
  - text: "`3 Some(20) Some(0)`"
    correct: true
  - text: "`2 Some(20) None`"
    why: "Cy paid 0, but `entry` still made Cy's entry and `or_insert(0)` filled it. Cy is a key."
  - text: "`4 Some(20) Some(0)`"
    why: Ana appears twice but is one key, so there are three keys.
  - text: "`3 Some(8) Some(0)`"
    why: "`+=` adds to Ana's total: 12 + 8."
explain: Each person is one key. Ana's two payments add up to 20, and Cy's entry exists with a total of 0.
```

```quiz
id: group-sizes
question: You group 40 orders by customer into a map from customer to a Vec of orders. What do the lengths of all the vectors add up to?
options:
  - text: "40"
    correct: true
  - text: The number of customers
    why: That is the number of keys, `len()` of the map. The vectors hold the orders.
  - text: It depends on the order the map is in
    why: Order changes how you walk the map, not what is in it.
explain: Every order goes into exactly one group, so the groups' sizes add up to the number of orders.
```

## Practice

```task
id: fix-class-lists
title: Every student in their class
goal: |
  `~/lab/maps-and-sets/class_lists` groups students by class, but each class ends up with only one student. Fix the
  grouping line with the entry API so that `cargo run` prints `1A: ["Ana", "Bo", "Cy"]`, `1B: ["Dev", "Eli"]` and
  `1C: nobody`, one per line, with no warnings.
hints:
  - "`insert(class, vec![name])` replaces the class's list with a new list each time."
  - "`by_class.entry(class).or_default().push(name);` adds the name to the class's list, making the list first if it is new."
folder: /home/learner/lab/maps-and-sets/class_lists
setup: |
  @include shared/grouping.sh
checks:
  - name: The program prints every student in their class, in order
    run: sy-run /home/learner/lab/maps-and-sets/class_lists
    expect: |-
      1A: ["Ana", "Bo", "Cy"]
      1B: ["Dev", "Eli"]
      1C: nobody
  - name: src/main.rs uses the entry API
    run: grep -c 'entry(' /home/learner/lab/maps-and-sets/class_lists/src/main.rs
    match: '[1-9][0-9]*'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/maps-and-sets/class_lists
    expect: no warnings
solution: |
  cd /home/learner/lab/maps-and-sets/class_lists
  sed -i 's/by_class.insert(class, vec.\[name\]);/by_class.entry(class).or_default().push(name);/' src/main.rs
  cargo run
```

```task
id: cafe-tables
title: Orders and bills by table
goal: |
  `~/lab/maps-and-sets/cafe` is a library project for a small café. An order is a pair, `(table number, dish)`, and
  the day's orders come in a slice, `&[(u32, &str)]`. Replace both `todo!(...)`s:

  - `dishes_by_table(orders)` returns a map from each table to the dishes it ordered, as `String`s, in the order they
    were ordered. A table that ordered nothing is not in the map.
  - `bill_by_table(orders, prices)` returns a map from each table to what it owes, in cents: the sum of the prices of
    its dishes, looked up in `prices`. A dish that is not on the price list costs 0, so a table that ordered only such
    dishes is in the map and owes 0.
hints:
  - "The loop `for (table, dish) in orders` works on a lent slice, so each part is lent too: `table` is a `&u32` and `dish` a `&&str`. Use `*table` for the number and `*dish` for the `&str`."
  - "`dishes_by_table` is the grouping line, `tables.entry(*table).or_default().push(dish.to_string());`, with `let mut tables: HashMap<u32, Vec<String>> = HashMap::new();` before the loop (`or_default` needs the type written) and `tables` after it."
  - "`bill_by_table` looks each price up with `prices.get(*dish).copied().unwrap_or(0)` and adds it with `*bills.entry(*table).or_insert(0) += price;`."
folder: /home/learner/lab/maps-and-sets/cafe
setup: |
  @include shared/grouping.sh
checks:
  - name: dishes_by_table groups the dishes by table, in order
    run: |
      sy-test /home/learner/lab/maps-and-sets/cafe <<'RS'
      use cafe::dishes_by_table;
      #[test]
      fn groups() {
          let t = dishes_by_table(&[(1, "soup"), (2, "tea"), (1, "cake"), (1, "tea")]);
          assert_eq!(t.get(&1), Some(&vec![String::from("soup"), String::from("cake"), String::from("tea")]));
          assert_eq!(t.get(&2), Some(&vec![String::from("tea")]));
          assert_eq!(t.get(&3), None);
          assert_eq!(t.len(), 2);
      }
      #[test]
      fn no_orders() {
          assert!(dishes_by_table(&[]).is_empty());
      }
      RS
    expect: ok
  - name: bill_by_table adds up each table's prices, with 0 for a dish not on the list
    run: |
      sy-test /home/learner/lab/maps-and-sets/cafe <<'RS'
      use std::collections::HashMap;
      use cafe::bill_by_table;
      #[test]
      fn bills() {
          let prices = HashMap::from([
              (String::from("soup"), 450),
              (String::from("tea"), 200),
              (String::from("cake"), 350),
          ]);
          let b = bill_by_table(&[(1, "soup"), (2, "tea"), (1, "cake"), (1, "tea"), (3, "water"), (2, "water")], &prices);
          assert_eq!(b.get(&1), Some(&1000));
          assert_eq!(b.get(&2), Some(&200));
          assert_eq!(b.get(&3), Some(&0));
          assert_eq!(b.len(), 3);
          assert!(bill_by_table(&[], &prices).is_empty());
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/maps-and-sets/cafe
    expect: no warnings
solution: |
  cd /home/learner/lab/maps-and-sets/cafe
  cat > src/lib.rs <<'RS'
  use std::collections::HashMap;

  // The dishes each table ordered, in the order they were ordered. Each pair in `orders` is
  // (table number, dish). A table that ordered nothing is not in the map.
  pub fn dishes_by_table(orders: &[(u32, &str)]) -> HashMap<u32, Vec<String>> {
      let mut tables = HashMap::new();
      for (table, dish) in orders {
          tables.entry(*table).or_insert(Vec::new()).push(dish.to_string());
      }
      tables
  }

  // What each table owes, in cents: the sum of the prices of the dishes it ordered. A dish
  // that is not on the price list costs 0, so a table that ordered only such dishes owes 0.
  pub fn bill_by_table(orders: &[(u32, &str)], prices: &HashMap<String, u32>) -> HashMap<u32, u32> {
      let mut bills = HashMap::new();
      for (table, dish) in orders {
          let price = prices.get(*dish).copied().unwrap_or(0);
          *bills.entry(*table).or_insert(0) += price;
      }
      bills
  }
  RS
```

```mistakes
- **`insert` instead of `push`.** `by_genre.insert(genre, vec![title]);` builds and runs, but every group ends up
  with only its last item, `classic (1): ["Persuasion"]`, because `insert` replaces the whole list.
- **Pushing onto what `get` returns.** `by_genre.get(genre).push(title);` gives
  ``error[E0599]: no method named `push` found for enum `Option<T>` in the current scope``, with "method not found
  in `Option<&Vec<&str>>`". `get` returns an `Option`, and a group that does not exist yet has no vector to push to.
  `entry` makes the vector when it is missing.
- **Square brackets to change a group.** `by_genre[genre].push(title);` gives
  ``error[E0596]: cannot borrow data in an index of `HashMap<&str, Vec<&str>>` as mutable``. Square brackets only
  read. Use `entry`.
- **`or_default()` on a map with no type written.** `let mut by_genre = HashMap::new();` followed by
  `by_genre.entry(genre).or_default().push(title);` gives
  ``error[E0282]: type annotations needed for `HashMap<&str, _>` ``: Rust cannot tell which default to make. Write
  the type, `HashMap<&str, Vec<&str>>`, or use `or_insert(Vec::new())`, which names the empty value itself.
```

## Words from this lesson

- **grouping**: putting items together by something they share.
- **group key**: what decides which group an item goes in, such as a book's genre or a score's grade.
- **group**: the items that share a key; in a map from a key to a `Vec`, the vector under that key.
- **default**: the obvious empty or zero value of a type: `0`, an empty `String`, an empty `Vec`.
- **`or_default()`**: fills an empty entry with the default of the value's type, then hands back the value.
- **total per group**: a map from a key to a number that each item adds its amount to; counting is the case where
  every item adds 1.
