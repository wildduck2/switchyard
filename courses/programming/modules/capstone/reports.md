---
id: reports
title: Reports
summary: "Where did the money go? A map answers it in one pass over the entries, an ordered map gives the totals in the spec's order once the category can be put in order, and a new command, report, joins the enum while the compiler names every place that has to handle it."
minutes: 40
objectives:
  - Total the spending by category and by month with a map, in one pass over the entries
  - Choose an ordered map so the totals come out in the spec's order, and make a type a key it can sort
  - Add a variant to an enum and follow the compiler to every match that must handle it
  - Build the report's text and check it from the terminal
sources:
  - title: Struct std::collections::BTreeMap
    url: https://doc.rust-lang.org/std/collections/struct.BTreeMap.html
  - title: Trait std::cmp::Ord, Derivable
    url: https://doc.rust-lang.org/std/cmp/trait.Ord.html#derivable
  - title: The Rust Programming Language, Storing Keys with Associated Values in Hash Maps
    url: https://doc.rust-lang.org/book/ch08-03-hash-maps.html
resources:
  - title: Module std::collections
    url: https://doc.rust-lang.org/std/collections/index.html
    kind: reference
    note: "\"When Should You Use Which Collection?\", the standard library's own advice, with a table of what each operation costs."
  - title: Rust by Example, HashMap
    url: https://doc.rust-lang.org/rust-by-example/std/hash.html
    kind: guide
    note: The unordered map, for comparison, with keys of your own types.
---

## Where the money went

Entries say what happened, one at a time. The question a person actually asks is a total: how much went on food this month, and how this month compares with the last. That is the report. It is the part of the tracker that turns a list of records into an answer, and it is short, because the maps from [[maps-and-sets]] do the work. The code goes in a new module, `src/report.rs`, with `pub mod report;` in `src/lib.rs`.

## Totals with a map

[[maps-and-sets]] counted things with a map: look up the key, start it at 0 if it is not there yet, add one. A **total** is the same with the amount instead of one. Walk the entries once, and each one adds its amount to its category's total:

```text
entry                            totals after it
2026-11-01  rent       650.00    rent 65000
2026-11-04  transport    2.75    rent 65000, transport 275
2026-10-28  food        20.00    food 2000, rent 65000, transport 275
2026-11-03  food        12.50    food 3250, rent 65000, transport 275
```

```rust
use std::collections::BTreeMap;

use crate::entry::{Category, Entry};

/// The total spent in each category, in cents, in the order the categories are declared.
pub fn totals_by_category(entries: &[Entry]) -> BTreeMap<Category, u64> {
    let mut totals = BTreeMap::new();
    for entry in entries {
        *totals.entry(entry.category).or_insert(0) += entry.amount;
    }
    totals
}
```

- `totals.entry(key)` finds the key's place in the map, and `or_insert(0)` puts a 0 there if the key is new. Either way it gives back a `&mut` to the total, a borrow to change it.
- `*` in front reaches through the borrow to the number itself, and `+=` adds the amount to it.
- `entry.category` is copied out of the entry, which is only borrowed, because `Category` derives `Copy`. That is the reason it was given `Copy` in the data model lesson.

`totals_by_month` is the same loop with a different key: `entry.date.year_month()`, the text `2026-11`. Each entry is looked at once, so both totals take time in proportion to the number of entries, O(n) from [[efficiency]], and a map keeps one total per key, not one per entry.

## Which map

The spec says the months come out "the earliest first" and the categories "in the order listed above". A `HashMap` gives its keys back in an order that depends on their hashes, which looks random and changes from run to run, as [[maps-and-sets]] showed. A **`BTreeMap`** keeps its keys sorted, so walking it gives them in order, always the same.

For the months that order is right as it is, because the key is text written with zeros. **Text order** compares text character by character, and `"2026-09"` comes before `"2026-10"` because `0` comes before `1` in the sixth character. Without the zero, `"2026-9"` would sort after `"2026-10"`, as `9` comes after `1`. The zero that `{:02}` writes keeps the order.

For the categories, a `BTreeMap` has to be able to put the keys in order, and `Category` cannot yet say which of two categories comes first. The promise that a type's values can be put in order is the trait **`Ord`**, and like `PartialEq`, it can be derived:

```rust
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum Category {
```

A derived `Ord` orders an enum's variants in the order they are written, so `Food` comes before `Rent` and `Other` comes last, which is the spec's order. `Ord` needs **`PartialOrd`**, for the `<` and `>` operators, and **`Eq`**, which promises that every value equals itself; the compiler asks for all three.

## The report

`report` builds the text from the two maps: a heading, a line per month, a heading, a line per category, then the total of everything. Walking a `BTreeMap` with `for (key, total) in map` gives each pair in key order:

```rust
use crate::money::format_amount;

/// The text `report` prints: the totals by month, then by category, then the total of all.
pub fn report(entries: &[Entry]) -> String {
    if entries.is_empty() {
        return "no entries yet\n".to_string();
    }
    let mut text = String::from("by month\n");
    for (month, cents) in totals_by_month(entries) {
        text.push_str(&format!("  {:<9}  {:>9}\n", month, format_amount(cents)));
    }
    // the categories and the total of all are yours
    text
}
```

The category lines use the same widths, `{:<9}` for the name and `{:>9}` for the amount, so all the amounts line up, and the last line is `total` and the sum of every amount, padded to line up too:

```text
by month
  2026-10        20.00
  2026-11       665.25
by category
  food           32.50
  rent          650.00
  transport       2.75
total           685.25
```

## A new command

`report` is a new kind of command, so it is a new variant in the enum:

```rust
pub enum Command {
    Add(Entry),
    List,
    Remove(usize),
    Report,
}
```

Add only that line and build. The compiler does not let the new variant go unhandled:

```console
$ cargo build
   Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
error[E0004]: non-exhaustive patterns: `commands::Command::Report` not covered
   --> src/commands.rs:95:11
    |
 95 |     match command {
    |           ^^^^^^^ pattern `commands::Command::Report` not covered
    |
note: `commands::Command` defined here
   --> src/commands.rs:7:10
    |
  7 | pub enum Command {
    |          ^^^^^^^
...
 11 |     Report,
    |     ------ not covered
    = note: the matched value is of type `commands::Command`
help: ensure that all possible cases are being handled by adding a match arm with a wildcard pattern or an explicit pattern as shown
    |
107 ~         },
108 +         commands::Command::Report => todo!()
    |

For more information about this error, try `rustc --explain E0004`.
error: could not compile `budget` (lib) due to 1 previous error
```

That is the `match` in `run`, the one place that does each command. Its new arm is `Command::Report => Ok(report(&entries))`, with `use crate::report::report;` at the top of `commands.rs`. The compiler cannot know that `parse_args` should make the new variant, since its `match` is on text, with an `other` arm that takes anything. The `"report"` arm there is yours to add, by reading your own code. In a bigger program, an enum of commands with one `match` that does them is what keeps a new command from being half done.

## Trying it

With the second task done, on the file the last lesson left, plus two more entries:

```console runnable
$ cd ~/lab/capstone/budget
$ cargo run -q -- add 2026-10-28 food 20 Market
added: 2026-10-28 food 20.00 Market
$ cargo run -q -- add 2026-11-03 food 12.50 Lunch with Sam
added: 2026-11-03 food 12.50 Lunch with Sam
$ cargo run -q -- list
  1  2026-11-01  rent          650.00  November rent
  2  2026-11-04  transport       2.75
  3  2026-10-28  food           20.00  Market
  4  2026-11-03  food           12.50  Lunch with Sam
$ cargo run -q -- report
by month
  2026-10        20.00
  2026-11       665.25
by category
  food           32.50
  rent          650.00
  transport       2.75
total           685.25
$ cargo run -q -- report november
budget: report takes nothing after it
```

The list is in the order the entries were added, and the report sorts by month all the same, because that is the map's order, not the list's. `bills`, `fun` and `other` have no entries, so they have no keys in the map and no lines in the report. A check by hand: 650.00 + 2.75 + 12.50 is 665.25, November's line, and 665.25 + 20.00 is 685.25, the total.

## Check yourself

````quiz
id: month-totals
question: |
  What does this program print?

  ```rust
  use std::collections::BTreeMap;

  fn main() {
      let mut totals = BTreeMap::new();
      for (month, cents) in [("2026-11", 1250), ("2026-10", 2000), ("2026-11", 275)] {
          *totals.entry(month).or_insert(0) += cents;
      }
      println!("{totals:?}");
  }
  ```
shuffle: false
options:
  - text: "`{\"2026-10\": 2000, \"2026-11\": 1525}`"
    correct: true
  - text: "`{\"2026-11\": 1525, \"2026-10\": 2000}`"
    why: "A `BTreeMap` keeps its keys sorted, whatever order they were added in."
  - text: "`{\"2026-11\": 1250, \"2026-10\": 2000, \"2026-11\": 275}`"
    why: "A map holds each key once. The second `2026-11` finds the first one's total and adds to it."
explain: "One pass, one total per key, and the keys come out in order."
````

````quiz
id: text-order
question: |
  What does this program print?

  ```rust
  fn main() {
      println!("{}", "2026-9" < "2026-10");
      println!("{}", "2026-09" < "2026-10");
  }
  ```
shuffle: false
options:
  - text: "`false`, then `true`"
    correct: true
  - text: "`true`, then `true`"
    why: "Text is compared character by character, not as numbers. At the sixth character, `9` comes after `1`, so `\"2026-9\"` sorts after `\"2026-10\"`."
  - text: "`false`, then `false`"
    why: "With the zero, the sixth characters are `0` and `1`, and `0` comes first."
explain: "That is why `year_month` writes the month with `{:02}`: the zero makes text order and date order the same."
````

````quiz
id: derived-order
question: |
  What does this program print?

  ```rust
  #[derive(Debug, PartialEq, Eq, PartialOrd, Ord)]
  enum Category {
      Food,
      Rent,
      Transport,
  }

  fn main() {
      println!("{}", Category::Rent < Category::Transport);
      let mut list = vec![Category::Transport, Category::Food, Category::Rent];
      list.sort();
      println!("{list:?}");
  }
  ```
shuffle: false
options:
  - text: "`true`, then `[Food, Rent, Transport]`"
    correct: true
  - text: "`false`, then `[Food, Rent, Transport]`"
    why: "A derived order follows the order the variants are written in, and `Rent` is written before `Transport`."
  - text: "`true`, then `[Transport, Food, Rent]`"
    why: "`sort` puts the list in the order `Ord` gives, from the first variant written to the last."
explain: "The names play no part: written in another order, the variants would sort in that order. `sort` uses the same order a `BTreeMap` does."
````

```quiz
id: why-btreemap
question: Why does the report use a `BTreeMap` and not a `HashMap`?
options:
  - text: The spec asks for the months and the categories in order, and a `BTreeMap` gives its keys back sorted
    correct: true
  - text: A `HashMap` cannot add up numbers
    why: "It can, with the same `entry` and `or_insert`. It would give the totals back in an order that changes from run to run."
  - text: A `BTreeMap` is always faster
    why: "Looking up a key is usually quicker in a `HashMap`. The reason here is the order, which the report needs and a `HashMap` does not keep."
explain: "Choose a collection by what the program needs from it, as [[maps-and-sets]] did: here, keys in order."
```

```quiz
id: missing-category
question: "There are entries for `food` and `rent` only. How many lines does the `by category` part of the report have?"
options:
  - text: "2"
    correct: true
  - text: "6, with `0.00` for the four without entries"
    why: "A category gets a key in the map only when an entry adds to it, and the report prints one line per key."
  - text: "0, because the report needs every category"
    why: "The report prints the keys the map has, whichever they are."
explain: "Leaving out a category with nothing spent keeps the report short; a spec could ask for the other choice."
```

## Practice

The two tasks work in `~/lab/capstone/budget`, as the last lesson left it. If you skipped a task there, finish it first; or move your folder aside (`mv ~/lab/capstone/budget ~/lab/capstone/budget-before-reports`) and press **Prepare the sandbox for this task**, which makes the course's version only when the folder is missing.

```task
id: totals
title: Totals by category and by month
goal: |
  Make `src/report.rs` with `pub fn totals_by_category(entries: &[Entry]) -> BTreeMap<Category, u64>` and `pub fn totals_by_month(entries: &[Entry]) -> BTreeMap<String, u64>`, as this lesson describes, and add `pub mod report;` to `src/lib.rs`. Make `Category` derive `Eq`, `PartialOrd` and `Ord` too, so that it can be a key of a `BTreeMap` and sorts in the order it is declared.
hints:
  - "`use std::collections::BTreeMap;` and `use crate::entry::{Category, Entry};` at the top of `report.rs`."
  - "`*totals.entry(entry.date.year_month()).or_insert(0) += entry.amount;` is the month's line."
  - "The derive line in `entry.rs` becomes `#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]`."
folder: /home/learner/lab/capstone/budget
setup: |
  @include shared/reports.sh
checks:
  - name: The totals by category are right, in the spec's order
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::entry::Category;
      use budget::report::totals_by_category;
      use budget::store::parse_file;
      #[test]
      fn by_category() {
          let entries = parse_file("2026-11-03,food,12.50,\n2026-11-01,rent,650.00,\n2026-10-28,food,20.00,\n2026-11-04,transport,2.75,\n").unwrap();
          let pairs: Vec<(Category, u64)> = totals_by_category(&entries).into_iter().collect();
          assert_eq!(pairs, vec![(Category::Food, 3250), (Category::Rent, 65000), (Category::Transport, 275)]);
          assert!(totals_by_category(&[]).is_empty());
      }
      #[test]
      fn categories_in_order() {
          assert!(Category::Food < Category::Rent && Category::Rent < Category::Transport && Category::Transport < Category::Bills && Category::Bills < Category::Fun && Category::Fun < Category::Other);
      }
      RS
    expect: ok
  - name: The totals by month are right, the earliest first
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::report::totals_by_month;
      use budget::store::parse_file;
      #[test]
      fn by_month() {
          let entries = parse_file("2026-11-03,food,12.50,\n2026-09-30,fun,8.00,\n2026-10-28,food,20.00,\n2025-12-31,bills,40.00,\n2026-11-04,transport,2.75,\n").unwrap();
          let pairs: Vec<(String, u64)> = totals_by_month(&entries).into_iter().collect();
          assert_eq!(pairs, vec![("2025-12".to_string(), 4000), ("2026-09".to_string(), 800), ("2026-10".to_string(), 2000), ("2026-11".to_string(), 1525)]);
      }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/capstone/budget
  cat > src/lib.rs <<'RS'
  @include shared/sol/lib-12.rs
  RS
  cat > src/entry.rs <<'RS'
  @include shared/sol/entry-12.rs
  RS
  cat > src/report.rs <<'RS'
  @include shared/sol/report-12.rs
  RS
  cargo test totals
```

```task
id: the-report
title: The report command
goal: |
  Add `pub fn report(entries: &[Entry]) -> String` to `src/report.rs`, which gives back the report exactly as this lesson shows it, or `no entries yet` and a line break. Then add `Report` to the `Command` enum, a `report` arm to `parse_args`, which takes nothing after it (`report takes nothing after it`), and the arm the compiler asks for in `run`.
hints:
  - "The category lines are `format!(\"  {:<9}  {:>9}\\n\", category.name(), format_amount(cents))`."
  - "The last line is `format!(\"total        {:>9}\\n\", format_amount(total))`, with `total` the sum of every entry's amount."
  - "`report.rs` needs `use crate::money::format_amount;`, and `commands.rs` needs `use crate::report::report;`."
folder: /home/learner/lab/capstone/budget
setup: |
  @include shared/reports.sh
checks:
  - name: report builds the spec's report
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::report::report;
      use budget::store::parse_file;
      #[test]
      fn the_report() {
          let entries = parse_file("2026-11-01,rent,650.00,November rent\n2026-11-03,food,12.50,Lunch\n2026-10-28,food,20.00,Market\n").unwrap();
          assert_eq!(report(&entries), "by month\n  2026-10        20.00\n  2026-11       662.50\nby category\n  food           32.50\n  rent          650.00\ntotal           682.50\n");
          assert_eq!(report(&[]), "no entries yet\n");
      }
      RS
    expect: ok
  - name: report is a command, and takes nothing after it
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::commands::{parse_args, Command};
      fn words(text: &str) -> Vec<String> { text.split(' ').map(|word| word.to_string()).collect() }
      #[test]
      fn the_command() {
          assert_eq!(parse_args(&words("report")), Ok(Command::Report));
          assert_eq!(parse_args(&words("report november")), Err("report takes nothing after it".to_string()));
      }
      RS
    expect: ok
  - name: budget report prints the report from budget.txt
    run: |
      @include shared/bt.sh
      printf '2026-11-01,rent,650.00,November rent\n2026-11-03,food,12.50,Lunch with Sam\n2026-10-28,food,20.00,Market\n' | bt out /home/learner/lab/capstone/budget report
      printf '' | bt out /home/learner/lab/capstone/budget report
    expect: |-
      by month
        2026-10        20.00
        2026-11       662.50
      by category
        food           32.50
        rent          650.00
      total           682.50
      no entries yet
solution: |
  cd /home/learner/lab/capstone/budget
  cat > src/lib.rs <<'RS'
  @include shared/sol/lib-12.rs
  RS
  cat > src/entry.rs <<'RS'
  @include shared/sol/entry-12.rs
  RS
  cat > src/report.rs <<'RS'
  @include shared/sol/report-13.rs
  RS
  cat > src/commands.rs <<'RS'
  @include shared/sol/commands-13.rs
  RS
  cargo run -q -- report
```

````mistakes
- **A key that cannot be put in order.** Without `Ord`, `Category` cannot be a `BTreeMap`'s key. The first of two errors:

  ```console
  $ cargo build
     Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
  error[E0277]: the trait bound `Category: Ord` is not satisfied
      --> src/report.rs:9:17
       |
     9 |         *totals.entry(entry.category).or_insert(0) += entry.amount;
       |                 ^^^^^ -------------- `Category` doesn't satisfy the trait bound
       |                 |
       |                 the trait `Ord` is not implemented for `Category`
       |
  note: required by a bound in `BTreeMap::<K, V, A>::entry`
      --> /home/learner/.rustup/toolchains/1.99.0-x86_64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/collections/btree/map.rs:1503:12
       |
  1501 |     pub fn entry(&mut self, key: K) -> Entry<'_, K, V, A>
       |            ----- required by a bound in this associated function
  1502 |     where
  1503 |         K: Ord,
       |            ^^^ required by this bound in `BTreeMap::<K, V, A>::entry`
  help: consider annotating `Category` with `#[derive(Ord)]`
      -->  src/entry.rs:5:1
       |
     5 + #[derive(Ord)]
     6 | pub enum Category {
       |
  ```

  The note shows the rule in the standard library's own code: `K: Ord`, the key type must keep the `Ord` promise. The second error's help gives the whole list, `#[derive(Eq, Ord, PartialEq, PartialOrd)]`; add the three that are missing to the derive line that is already there.
- **A category that moves instead of copying.** Without `Copy`, `entry.category` would have to move out of an entry that is only borrowed:

  ```console
  $ cargo build
     Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
  error[E0507]: cannot move out of `entry.category` which is behind a shared reference
   --> src/report.rs:9:23
    |
  9 |         *totals.entry(entry.category).or_insert(0) += entry.amount;
    |                       ^^^^^^^^^^^^^^ move occurs because `entry.category` has type `Category`, which does not implement the `Copy` trait
    |
  note: if `Category` implemented `Clone`, you could clone the value
   --> src/entry.rs:5:1
    |
  5 | pub enum Category {
    | ^^^^^^^^^^^^^^^^^ consider implementing `Clone` for this type
    |
   ::: src/report.rs:9:23
    |
  9 |         *totals.entry(entry.category).or_insert(0) += entry.amount;
    |                       -------------- you could clone this value

  For more information about this error, try `rustc --explain E0507`.
  error: could not compile `budget` (lib) due to 1 previous error
  ```

  A category is a small value with no data on the heap, so `Copy` is right for it, as in [[memory-and-ownership]].
- **Forgetting the `*`.** `or_insert` gives back a borrow of the total, and a borrow cannot be added to:

  ```console
  $ cargo build
     Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
  error[E0368]: binary assignment operation `+=` cannot be applied to type `&mut {integer}`
   --> src/report.rs:9:9
    |
  9 |         totals.entry(entry.category).or_insert(0) += entry.amount;
    |         -----------------------------------------^^^^^^^^^^^^^^^^
    |         |
    |         cannot use `+=` on type `&mut {integer}`
    |
  help: `+=` can be used on `{integer}` if you dereference the left-hand side
    |
  9 |         *totals.entry(entry.category).or_insert(0) += entry.amount;
    |         +

  For more information about this error, try `rustc --explain E0368`.
  error: could not compile `budget` (lib) due to 1 previous error
  ```

- **A `HashMap` for the totals.** It builds and the numbers are right, but the lines come out in an order that changes between runs, and the checks, like the spec, want the same order every time.
- **Adding the variant and the `run` arm, and forgetting `parse_args`.** It builds, and `budget report` says ``unknown command `report` ``: the compiler checks every `match` on the enum, but `parse_args` matches on text. Read the code that makes a `Command` too.
````

## Words from this lesson

- **total**: the sum of the amounts that share a key, such as a category or a month.
- **`BTreeMap`**: a map that keeps its keys sorted, so walking it gives them in order.
- **`Ord`**: the trait that promises a type's values can be put in order; a `BTreeMap`'s keys need it.
- **`PartialOrd`** and **`Eq`**: the traits `Ord` builds on, for `<` and `>`, and for every value equalling itself.
- **text order**: comparing text character by character, which is why months are written with a leading zero.
