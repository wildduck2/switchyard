---
id: maps-in-order
title: Maps in order
summary: A BTreeMap is a map that keeps its keys sorted, so walking it gives the same, sorted order on every run. This lesson prints reports in order, finds the first and last key and every key in a range, keeps a sorted set with BTreeSet, and shows how text is sorted.
minutes: 30
objectives:
  - Use BTreeMap when keys must come out sorted, and say how it differs from HashMap
  - Find the smallest and largest key, and every key in a range, with first_key_value, last_key_value and range
  - Keep sorted unique values in a BTreeSet, and predict how numbers and text are sorted
sources:
  - title: The standard library, BTreeMap
    url: https://doc.rust-lang.org/std/collections/struct.BTreeMap.html
  - title: The standard library, BTreeSet
    url: https://doc.rust-lang.org/std/collections/struct.BTreeSet.html
  - title: The standard library, the Ord trait
    url: https://doc.rust-lang.org/std/cmp/trait.Ord.html
resources:
  - title: The standard library, BTreeMap::range
    url: https://doc.rust-lang.org/std/collections/struct.BTreeMap.html#method.range
    kind: reference
    note: Every kind of range you can ask a BTreeMap for, with a short example of each.
  - title: The rustc error index, E0277
    url: https://doc.rust-lang.org/error_codes/E0277.html
    kind: reference
    note: The error for a key type that cannot be sorted, such as a decimal number, and what it means.
---

## A report in order

A shoe shop wants Saturday's sales by size, from the smallest size to the largest, so the manager can see at a glance
which sizes to reorder. A `HashMap` counts the sizes perfectly well, but prints them in a jumbled order that changes
every time. Sorting the output yourself is a whole topic of its own, in [[searching-and-sorting]]. Rust has a map that
does it for you, by keeping its keys sorted all the time: the `BTreeMap`.

## The problem: a HashMap has no order

Here are the sizes counted with the `HashMap` from the lesson Counting with a map, run twice:

```rust
use std::collections::HashMap;

fn main() {
    // the shoe sizes a shop sold on Saturday
    let sold = [38, 42, 40, 38, 44, 40, 38, 41];

    let mut pairs = HashMap::new();
    for size in sold {
        *pairs.entry(size).or_insert(0) += 1;
    }

    for (size, count) in &pairs {
        println!("size {size}: {count}");
    }
}
```

```console
$ cargo run
   Compiling shoes v0.1.0 (/home/learner/lab/maps-and-sets/shoes)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/shoes`
size 44: 1
size 40: 2
size 38: 3
size 42: 1
size 41: 1
$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/shoes`
size 44: 1
size 42: 1
size 41: 1
size 40: 2
size 38: 3
```

The counts are right both times. The order is neither sorted nor the same twice.

## The fix: a BTreeMap

A `BTreeMap` is a map that keeps its keys in sorted order: from smallest to largest for numbers, and for text much
like a dictionary, with a twist about capital letters shown below. You use it the same way as a `HashMap`, with the
same `insert`, `get`, `remove`, `contains_key`, `len` and `entry`. Change the two words `HashMap` to `BTreeMap` and
nothing else:

```rust
use std::collections::BTreeMap;

fn main() {
    // the shoe sizes a shop sold on Saturday
    let sold = [38, 42, 40, 38, 44, 40, 38, 41];

    let mut pairs = BTreeMap::new();
    for size in sold {
        *pairs.entry(size).or_insert(0) += 1;
    }

    for (size, count) in &pairs {
        println!("size {size}: {count}");
    }
}
```

```console
$ cargo run
   Compiling shoes v0.1.0 (/home/learner/lab/maps-and-sets/shoes)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/shoes`
size 38: 3
size 40: 2
size 41: 1
size 42: 1
size 44: 1
$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/shoes`
size 38: 3
size 40: 2
size 41: 1
size 42: 1
size 44: 1
```

Sorted, and the same every run. A `BTreeMap` does not remember the order you inserted the keys in either: size 38
came first here only because it is the smallest. If you need the order things happened in, that is a `Vec`'s job.

The name comes from how it is built. Inside, a `BTreeMap` is a **B-tree**, a kind of **tree**: keys are kept in
small sorted blocks linked from a top block downwards, so the map can go down to the right block in a few steps
instead of looking through every key. [[data-structures]] builds a simpler tree, a binary search tree, by hand. For
now, one consequence matters: finding a key takes a few steps more than in a `HashMap`, and in return the keys are
always in order.

## The ends and the middle

Because its keys are in order, a `BTreeMap` can answer questions a `HashMap` cannot: which key is the smallest,
which is the largest, and which keys lie between two values. Here is a station's timetable, with each departure time
written as a number, hours times 100 plus minutes, so 9:05 is `905` and the numbers sort in time order:

```rust
use std::collections::BTreeMap;

fn main() {
    // departure time as hours * 100 + minutes, so 9:05 is 905
    let mut timetable = BTreeMap::new();
    timetable.insert(1430, "Leeds");
    timetable.insert(905, "York");
    timetable.insert(1150, "Hull");
    timetable.insert(1015, "Leeds");
    timetable.insert(1710, "Selby");

    println!("first: {:?}", timetable.first_key_value());
    println!("last:  {:?}", timetable.last_key_value());

    println!("from 10:00 to before 15:00:");
    for (time, place) in timetable.range(1000..1500) {
        println!("  {:02}:{:02} {place}", time / 100, time % 100);
    }
}
```

```console
$ cargo run
   Compiling timetable v0.1.0 (/home/learner/lab/maps-and-sets/timetable)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/timetable`
first: Some((905, "York"))
last:  Some((1710, "Selby"))
from 10:00 to before 15:00:
  10:15 Leeds
  11:50 Hull
  14:30 Leeds
```

- `first_key_value()` gives the pair with the smallest key, and `last_key_value()` the pair with the largest. Each
  comes in an `Option`, as a tuple of the key and the value, because an empty map has no first or last pair.
- `range(1000..1500)` walks only the pairs whose keys are in the range: from 1000, and stopping before 1500, as a
  range in [[repetition]] does. `1000..=1500` would include 1500.
- `time / 100` is the hour and `time % 100` the minutes, the integer division and remainder of
  [[expressions-and-operators]]. `{:02}` prints a number at least 2 digits wide, padded with zeros, so 9 hours print
  as `09`.
- Two trains go to Leeds. That is fine: values may repeat. Two trains at 14:30 would not fit, since a key appears
  once, so a real timetable would store a list of trains for each time, as in the lesson Grouping with a map.

## A sorted set: BTreeSet

A `BTreeSet` is to a `HashSet` what a `BTreeMap` is to a `HashMap`: the same set operations, with the values kept
sorted. Here it shows how Rust sorts text:

```rust
use std::collections::BTreeSet;

fn main() {
    let words = ["pear", "Apple", "banana", "apple", "10", "9", "Zoe", "pear"];

    let mut sorted = BTreeSet::new();
    for word in words {
        sorted.insert(word);
    }
    println!("{sorted:?}");
    println!("{} different", sorted.len());
}
```

```console
$ cargo run
   Compiling words v0.1.0 (/home/learner/lab/maps-and-sets/words)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/words`
{"10", "9", "Apple", "Zoe", "apple", "banana", "pear"}
7 different
```

The repeated "pear" is stored once, as in any set. The order is a surprise until you remember
[[how-computers-store-data]]: every character is a number, and text is compared one character at a time by those
numbers. Digits come before capital letters, and capital letters before small ones. So:

- `"Zoe"` comes before `"apple"`, because `Z` (90) is a smaller number than `a` (97).
- `"10"` comes before `"9"`, because the first characters already differ and `1` comes before `9`. As text, ten is
  less than nine. Store numbers as numbers, such as `u32`, when they must sort by size.
- `"Apple"` and `"apple"` are two different values.

## Which map, which set

Both maps can store the same things. The difference is what they let you ask:

| | `HashMap` and `HashSet` | `BTreeMap` and `BTreeSet` |
| --- | --- | --- |
| order of a walk | none, changes between runs | sorted by key |
| smallest, largest, a range of keys | no | `first_key_value`, `last_key_value`, `range` |
| finding one key | about one step | a few steps, growing slowly as the map grows |
| keys must be | comparable for equality, and hashable (next lesson) | comparable for order |

Use a `HashMap` or `HashSet` when you only look things up, and a `BTreeMap` or `BTreeSet` when the order of keys
matters: printing in order, the smallest or largest, or everything between two keys. The lesson How a hash map works
explains where the "about one step" comes from, and the lesson Choosing a collection puts all four next to `Vec`.

## Check yourself

Read each program and work out what it prints before you pick an answer.

```rust
let mut ages = BTreeMap::new();
ages.insert("Cy", 40);
ages.insert("Ana", 31);
ages.insert("Bo", 27);
ages.insert("Ana", 32);
println!("{ages:?}");
```

```quiz
id: predict-btree-names
question: What does the program above print?
options:
  - text: "`{\"Ana\": 32, \"Bo\": 27, \"Cy\": 40}`"
    correct: true
  - text: "`{\"Cy\": 40, \"Ana\": 32, \"Bo\": 27}`"
    why: A BTreeMap keeps its keys sorted, not in the order they were inserted.
  - text: "`{\"Ana\": 31, \"Bo\": 27, \"Cy\": 40}`"
    why: The second insert for "Ana" replaces 31 with 32, as in any map.
  - text: The order changes from run to run
    why: That is a HashMap. A BTreeMap's order is always sorted.
explain: Sorted by key, with Ana's value replaced by the later insert.
```

```rust
let mut rooms = BTreeSet::new();
for room in ["B12", "a3", "B2", "A10"] {
    rooms.insert(room);
}
println!("{rooms:?}");
```

```quiz
id: predict-room-order
question: What does the program above print?
options:
  - text: "`{\"A10\", \"B12\", \"B2\", \"a3\"}`"
    correct: true
  - text: "`{\"a3\", \"A10\", \"B2\", \"B12\"}`"
    why: "Text is compared character by character by their numbers. Capital letters come before small ones, and \"B1...\" before \"B2\"."
  - text: "`{\"A10\", \"B2\", \"B12\", \"a3\"}`"
    why: "\"B12\" and \"B2\" differ at their second character: 1 comes before 2, whatever follows."
explain: "Capitals sort before small letters, and text is compared one character at a time, so \"B12\" comes before \"B2\"."
```

```rust
let rain = BTreeMap::from([(3, 12), (1, 0), (7, 4), (5, 9), (2, 30)]);
let mut total = 0;
for (_, mm) in rain.range(2..6) {
    total += mm;
}
println!("{total} {:?}", rain.last_key_value());
```

```quiz
id: predict-range
question: "The keys are days and the values millimetres of rain. What does the program above print? (`_` in a pattern means \"I do not need this part\".)"
options:
  - text: "`51 Some((7, 4))`"
    correct: true
  - text: "`55 Some((7, 4))`"
    why: "`2..6` stops before 6, and there is no day 6 anyway, so day 7's 4 mm is not added. Days 2, 3 and 5 give 30 + 12 + 9."
  - text: "`51 Some((2, 30))`"
    why: "`last_key_value` is the pair with the largest key, day 7, not the last one written in the code."
  - text: "`21 Some((7, 4))`"
    why: "The range includes its start, day 2, with its 30 mm."
explain: "`range(2..6)` visits the keys 2, 3 and 5 in order: 30 + 12 + 9 = 51. The largest key is 7."
```

```quiz
id: why-btree
question: A program prints a phone list, one line per person, and it must come out in alphabetical order every time. Which map should hold it?
options:
  - text: A `BTreeMap` from name to number
    correct: true
  - text: A `HashMap` from name to number
    why: A HashMap's order is not sorted and changes between runs.
  - text: Either; maps print their keys in alphabetical order
    why: Only a BTreeMap does. A HashMap prints in an order that changes.
explain: When the order of the keys matters, use a BTreeMap.
```

## Practice

```task
id: score-chart
title: Scores from lowest to highest
goal: |
  `~/lab/maps-and-sets/score_chart` counts how many students got each test score, but prints the scores in a
  different order on every run. Make it print them from the lowest score to the highest, every run, with no warnings:
  `4: 2`, `6: 1`, `7: 3`, `8: 1`, `9: 2` and `10: 1`, one per line.
hints:
  - "A `BTreeMap` keeps its keys sorted, and a walk over it goes in that order."
  - "Change `HashMap` to `BTreeMap` in the `use` line and in `HashMap::new()`. Nothing else needs to change."
folder: /home/learner/lab/maps-and-sets/score_chart
setup: |
  @include shared/in-order.sh
checks:
  - name: Three runs each print the scores from lowest to highest
    run: |
      for run in 1 2 3; do sy-run /home/learner/lab/maps-and-sets/score_chart; done
    expect: |-
      4: 2
      6: 1
      7: 3
      8: 1
      9: 2
      10: 1
      4: 2
      6: 1
      7: 3
      8: 1
      9: 2
      10: 1
      4: 2
      6: 1
      7: 3
      8: 1
      9: 2
      10: 1
  - name: src/main.rs uses a BTreeMap
    run: grep -c 'BTreeMap' /home/learner/lab/maps-and-sets/score_chart/src/main.rs
    match: '[1-9][0-9]*'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/maps-and-sets/score_chart
    expect: no warnings
solution: |
  cd /home/learner/lab/maps-and-sets/score_chart
  sed -i 's/HashMap/BTreeMap/g' src/main.rs
  cargo run
```

```task
id: sales-report
title: A sales report in order
goal: |
  `~/lab/maps-and-sets/sales` is a library project. Each sale is a pair, `(product, how many were sold)`, and a
  product can appear in many sales. Replace the `todo!(...)` in `sales_report(sales)` so it returns a `String` with one
  line per product, in alphabetical order, giving the total sold, each line ending with a line break. For the sales
  `("pears", 3)`, `("apples", 5)`, `("pears", 1)` and `("apples", 2)`, the report is `"apples: 7\npears: 4\n"`.
  No sales give an empty report.
hints:
  - "Add up per product with `*totals.entry(*product).or_insert(0) += *count;`, where `totals` is a `BTreeMap` (with its `use` line). In `for (product, count) in sales`, both parts are lent, hence the stars."
  - "Then start with `let mut report = String::new();`, walk `&totals`, and add each line with `report.push_str(&format!(\"{product}: {total}\\n\"));`, as in [[text]]."
folder: /home/learner/lab/maps-and-sets/sales
setup: |
  @include shared/in-order.sh
checks:
  - name: The report gives each product's total, in alphabetical order
    run: |
      sy-test /home/learner/lab/maps-and-sets/sales <<'RS'
      use sales::sales_report;
      #[test]
      fn report() {
          assert_eq!(sales_report(&[("pears", 3), ("apples", 5), ("pears", 1), ("apples", 2)]), "apples: 7\npears: 4\n");
      }
      #[test]
      fn many_products() {
          let r = sales_report(&[("plums", 2), ("figs", 1), ("dates", 4), ("figs", 6), ("melons", 1)]);
          assert_eq!(r, "dates: 4\nfigs: 7\nmelons: 1\nplums: 2\n");
      }
      RS
    expect: ok
  - name: No sales give an empty report
    run: |
      sy-test /home/learner/lab/maps-and-sets/sales <<'RS'
      use sales::sales_report;
      #[test]
      fn empty() {
          assert_eq!(sales_report(&[]), "");
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/maps-and-sets/sales
    expect: no warnings
solution: |
  cd /home/learner/lab/maps-and-sets/sales
  cat > src/lib.rs <<'RS'
  use std::collections::BTreeMap;

  // Each sale is (product, how many were sold). The report has one line per product, in
  // alphabetical order, with the total sold, such as "apples: 7", and each line ends with a
  // line break. No sales give an empty report.
  pub fn sales_report(sales: &[(&str, u32)]) -> String {
      let mut totals = BTreeMap::new();
      for (product, count) in sales {
          *totals.entry(*product).or_insert(0) += *count;
      }
      let mut report = String::new();
      for (product, total) in &totals {
          report.push_str(&format!("{product}: {total}\n"));
      }
      report
  }
  RS
```

```mistakes
- **Expecting a HashMap to print in order.** It never promises an order, and the order changes between runs. When
  the output must be sorted, use a `BTreeMap`.
- **Expecting a BTreeMap to keep the order you inserted.** It keeps the keys sorted, not the order they arrived in.
  For the order things happened in, keep a `Vec`.
- **Numbers stored as text.** As text, `"10"` sorts before `"9"`. Keep numbers in a number type when they must sort
  by size.
- **No `use` line for `BTreeMap`.** It lives in `std::collections` too, and needs `use std::collections::BTreeMap;`.
  Without it, E0433: "use of undeclared type `BTreeMap`".
- **A decimal number as a key.** `readings.insert(21.5, "kitchen");` on a `BTreeMap` gives
  ``error[E0277]: the trait bound `{float}: Ord` is not satisfied``. A **trait** is a promise a type keeps, and `Ord`
  is the promise "any two of my values can be put in order". Decimals cannot keep it: a decimal can be "not a number",
  which is neither smaller nor larger than anything. Use whole numbers, such as tenths of a degree as an `i32`.
```

## Words from this lesson

- **sorted order**: smallest to largest for numbers; for text, character by character by each character's number.
- **`BTreeMap<K, V>`**: a map that keeps its keys in sorted order.
- **`BTreeSet<T>`**: a set that keeps its values in sorted order.
- **B-tree**: the kind of tree a `BTreeMap` is built from: sorted blocks of keys, linked from a top block down.
- **tree**: a structure of items linked from a top item down to the ones below it.
- **`first_key_value` and `last_key_value`**: the pair with the smallest key and the pair with the largest, in an
  `Option`.
- **`range`**: walks only the pairs whose keys lie in a range, in order.
- **trait**: a promise a type keeps, such as `Ord`, "my values can be put in order".
