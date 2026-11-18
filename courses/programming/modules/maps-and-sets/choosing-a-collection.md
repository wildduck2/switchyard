---
id: choosing-a-collection
title: Choosing a collection
summary: Vec, HashMap, HashSet, BTreeMap and BTreeSet can often hold the same data, but each answers different questions well. This lesson turns a program's questions into a choice, combines collections when one is not enough, and shows what a wrong choice costs.
minutes: 30
objectives:
  - Pick Vec, HashMap, HashSet, BTreeMap or BTreeSet from the questions a program has to answer
  - Combine collections, such as a map of sets or a list with a set beside it, when one cannot answer every question
  - Say what a wrong choice costs, in speed, in a changing order, or in a wrong answer
sources:
  - title: The standard library, std::collections (When Should You Use Which Collection?)
    url: https://doc.rust-lang.org/std/collections/index.html
  - title: The Rust Programming Language, Common Collections
    url: https://doc.rust-lang.org/book/ch08-00-common-collections.html
  - title: The rustc error index, E0599
    url: https://doc.rust-lang.org/error_codes/E0599.html
resources:
  - title: Hello Algo, Data structure classification
    url: https://www.hello-algo.com/en/chapter_data_structure/classification_of_data_structure/
    kind: book
    note: A picture of the families of data structures, with lists, maps and sets in their places among the others.
  - title: The standard library, Performance of the collections
    url: https://doc.rust-lang.org/std/collections/index.html#performance
    kind: reference
    note: The cost of each operation on each collection, in the notation that [[efficiency]] teaches.
---

## The same data, five ways

A gym keeps a log of who signs in each day. You could store that log in a `Vec`, a `HashMap`, a `HashSet`, a
`BTreeMap` or a `BTreeSet`, and every one would hold it. But "how many different members came?" is one `len()` with a
set, and with a list it is a loop that checks each name against all the names before it. "Who came on day 3?" is one
`get` with a map and a search through everything with a set. Choosing a collection means asking what the program
needs to know first, then picking the collection that answers those questions directly.

## Four questions

Ask these about the data, in this order:

```text
  1. Do I reach items by their position, or keep them in the order they arrived?
         yes  ->  Vec
  2. Do I look up a value by a key?
         yes  ->  a map: HashMap, or BTreeMap (question 4)
  3. Do I only ask "is this in?", or need each value once?
         yes  ->  a set: HashSet, or BTreeSet (question 4)
  4. For a map or a set: must the keys come out sorted, or do I need the
     smallest, the largest, or everything between two keys?
         yes  ->  BTreeMap or BTreeSet
         no   ->  HashMap or HashSet
```

Here are the five side by side, with what each is good at:

| collection | holds | order | quick to answer | typical job |
| --- | --- | --- | --- | --- |
| `Vec<T>` | values | the order you added them | "what is at position i?", "add to the end" | a queue, the lines of a file, readings over time |
| `HashMap<K, V>` | pairs | none | "what is the value for this key?" | a price list, a phone book, counts |
| `HashSet<T>` | values, once each | none | "is this in?" | who has been seen, a block list |
| `BTreeMap<K, V>` | pairs | sorted by key | the value for a key, and keys in order or in a range | a timetable, a report in order |
| `BTreeSet<T>` | values, once each | sorted | "is this in?", and values in order | an index of words, a sorted list without repeats |

A `Vec` can do the other jobs too, slowly: finding a value means checking every item, and keeping each value once
means checking before every push. Maps and sets cannot do a `Vec`'s job at all: they have no positions, so there is no
"item number 3" and no order of arrival.

## When one collection is not enough

Real questions often need two collections at once, one inside or beside the other. You have met all of these in
this module:

- **A map of counts**, `HashMap<&str, u32>`: how many of each (Counting with a map).
- **A map of lists**, `HashMap<&str, Vec<&str>>`: the items of each group, in the order they came (Grouping with a
  map).
- **A map of sets**, `BTreeMap<u32, BTreeSet<&str>>`: the different items of each group, each once.
- **A list with a set beside it**: a `Vec` keeps the order, and a `HashSet` remembers what is already in it (the
  delivery van in Sets).

Here is one log with three questions, and a collection chosen for each. A school library's loans for a week:

```rust
use std::collections::{BTreeMap, BTreeSet, HashMap};

fn main() {
    // a week of library loans: (day, student, book)
    let loans = [
        (1, "Ana", "Dune"),
        (1, "Bo", "Emma"),
        (2, "Ana", "Ariel"),
        (3, "Cy", "Dune"),
        (3, "Ana", "Emma"),
        (5, "Bo", "Dune"),
    ];

    // which books went out: each once, sorted for the report
    let mut books = BTreeSet::new();
    // how many loans each student made: looked up by name
    let mut per_student = HashMap::new();
    // who borrowed on each day: days in order, students in the order they came
    let mut by_day: BTreeMap<u32, Vec<&str>> = BTreeMap::new();

    for (day, student, book) in loans {
        books.insert(book);
        *per_student.entry(student).or_insert(0) += 1;
        by_day.entry(day).or_default().push(student);
    }

    println!("{} loans of {} books: {books:?}", loans.len(), books.len());
    for student in ["Ana", "Bo", "Cy", "Dee"] {
        println!("{student}: {}", per_student.get(student).copied().unwrap_or(0));
    }
    for (day, students) in &by_day {
        println!("day {day}: {students:?}");
    }
}
```

```console
$ cargo run
   Compiling loans v0.1.0 (/home/learner/lab/maps-and-sets/loans)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.13s
     Running `target/debug/loans`
6 loans of 3 books: {"Ariel", "Dune", "Emma"}
Ana: 3
Bo: 2
Cy: 1
Dee: 0
day 1: ["Ana", "Bo"]
day 2: ["Ana"]
day 3: ["Cy", "Ana"]
day 5: ["Bo"]
```

- `use std::collections::{BTreeMap, BTreeSet, HashMap};` brings in three names from one place. The curly brackets
  list them, so the program does not need three `use` lines.
- The loans themselves stay in an array: their order and their count, 6, are what an array keeps.
- `books` is a `BTreeSet` because the report wants each book once and in alphabetical order. A `HashSet` would also
  count 3 books, but would print them in a changing order.
- `per_student` is a `HashMap` because the program only looks students up by name, and prints them in its own order.
  Dee never borrowed, so `get` gives `None` and the line says 0.
- `by_day` is a `BTreeMap` of `Vec`s: the days must come out in order, and within a day the students in the order
  they came. Day 4 had no loans, so it is not a key and does not print.

## What a wrong choice costs

A wrong choice usually still builds and runs. It costs you in one of three ways.

**Speed.** A `Vec` of pairs can stand in for a map, but finding a key means comparing it with every pair before it.
Here the same 100,000 prices are stored both ways, and the last one is looked up in each:

```rust
use std::collections::HashMap;

fn main() {
    let mut list = Vec::new();
    let mut map = HashMap::new();
    for id in 0..100_000 {
        list.push((id, id * 3));
        map.insert(id, id * 3);
    }

    let wanted = 99_999;
    let mut compared = 0;
    for (id, price) in &list {
        compared += 1;
        if *id == wanted {
            println!("list: found {price} after {compared} comparisons");
            break;
        }
    }
    println!("map:  found {:?} with one get", map.get(&wanted));
}
```

```console
$ cargo run
   Compiling lookup_cost v0.1.0 (/home/learner/lab/maps-and-sets/lookup_cost)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
     Running `target/debug/lookup_cost`
list: found 299997 after 100000 comparisons
map:  found Some(299997) with one get
```

The list compared 100,000 keys; the map computed one hash and looked in one bucket, as the lesson How a hash map
works showed. With ten lookups the difference does not matter. With a lookup for every one of 100,000 items, the list
would make billions of comparisons. [[efficiency]] measures this in real time and names the two growth rates.

**A changing order.** A `HashMap` or `HashSet` printed straight out gives a different order on different runs.
That is fine for a lookup table and wrong for a report, which wants a `BTreeMap` or `BTreeSet`.

**A wrong answer.** A `Vec` keeps repeats, so counting "different" things with its `len()` counts every visit, not
every visitor. A set keeps each value once, so its `len()` is the number of different values.

## Check yourself

Read each program and work out what it prints before you pick an answer.

```rust
let log = [(2, "Bo"), (1, "Ana"), (2, "Ana"), (2, "Bo"), (3, "Cy")];
let mut days: BTreeMap<u32, BTreeSet<&str>> = BTreeMap::new();
for (day, name) in log {
    days.entry(day).or_default().insert(name);
}
println!("{days:?}");
```

```quiz
id: predict-map-of-sets
question: What does the program above print?
options:
  - text: "`{1: {\"Ana\"}, 2: {\"Ana\", \"Bo\"}, 3: {\"Cy\"}}`"
    correct: true
  - text: "`{2: {\"Bo\", \"Ana\"}, 1: {\"Ana\"}, 3: {\"Cy\"}}`"
    why: A BTreeMap keeps its keys sorted, and a BTreeSet its values. Neither keeps the order they arrived in.
  - text: "`{1: {\"Ana\"}, 2: {\"Ana\", \"Bo\", \"Bo\"}, 3: {\"Cy\"}}`"
    why: Bo signed in twice on day 2, but a set holds each value once.
explain: "Days come out sorted, and each day's set holds each name once, sorted: Ana before Bo."
```

```rust
let scans = ["A1", "B2", "A1", "C3", "B2", "A1"];
let mut list = Vec::new();
let mut set = HashSet::new();
for s in scans {
    list.push(s);
    set.insert(s);
}
println!("{} {} {:?}", list.len(), set.len(), list[2]);
```

```quiz
id: predict-list-and-set
question: What does the program above print?
options:
  - text: "`6 3 \"A1\"`"
    correct: true
  - text: "`3 3 \"C3\"`"
    why: A Vec keeps every push, repeats included, so it has 6 items, and item 2 (counting from 0) is the second "A1".
  - text: "`6 6 \"A1\"`"
    why: A set ignores a value it already holds, so it has A1, B2 and C3.
explain: The list kept all six scans in order; the set kept the three different codes.
```

```quiz
id: choose-dictionary
question: A dictionary app shows the meaning of the word you type. Which collection holds the words and meanings?
options:
  - text: A `HashMap` from word to meaning
    correct: true
  - text: A `Vec` of (word, meaning) pairs
    why: It works, but every lookup compares the word with every entry before it.
  - text: A `HashSet` of words
    why: A set can say whether a word is known, but has nowhere to keep its meaning.
explain: Looking up a value by a key is a map's job.
```

```quiz
id: choose-queue
question: A bakery serves customers in the order they arrived. Which collection keeps the waiting customers?
options:
  - text: A `Vec`, adding each new customer at the end
    correct: true
  - text: A `BTreeSet` of names
    why: It would sort the customers by name and forget who came first.
  - text: A `HashMap` from name to a ticket number
    why: It has no order, so finding who is next means looking at every ticket.
explain: The order of arrival is what a list keeps. [[data-structures]] meets a queue built for taking from the front.
```

```quiz
id: choose-index
question: The index at the back of a book lists every word that appears in it, once, in alphabetical order. Which collection builds it?
options:
  - text: A `BTreeSet` of words
    correct: true
  - text: A `HashSet` of words
    why: It keeps each word once, but in no order, and a different one each run.
  - text: A `Vec` of words
    why: It keeps repeats and the order of the text, not alphabetical order.
explain: Each value once, and sorted, is exactly a BTreeSet.
```

```quiz
id: choose-error-counts
question: A program reads a log and must print how many times each error code appeared, from the smallest code to the largest. Which collection should count them?
options:
  - text: A `BTreeMap` from code to count
    correct: true
  - text: A `HashMap` from code to count
    why: It counts just as well, but prints the codes in a changing order.
  - text: A `BTreeSet` of codes
    why: A set can list each code once, but has nowhere to keep a count.
explain: Counting needs a map, and printing in order needs a sorted one.
```

## Practice

```task
id: fix-gym-report
title: A gym report that is right every time
goal: |
  `~/lab/maps-and-sets/gym_report` reports on a gym's sign-ins, but it counts every visit as a different member, and
  prints the days in a changing order with members repeated. Change the collections, not the log, so that every run
  prints exactly these lines, with no warnings: `visits: 8`, `different members: 4`, `day 1: {"Ana", "Bo"}`,
  `day 2: {"Cy", "Dee"}` and `day 3: {"Ana", "Bo"}`. Each day lists its members once each, in alphabetical order,
  the way a sorted set prints them.
hints:
  - "Different members means each name once: a set's `len()`."
  - "Days in order need a `BTreeMap`; each day's members once each and sorted need a `BTreeSet`: `BTreeMap<u32, BTreeSet<&str>>`."
  - "A set takes `insert`, not `push`. Bring the names in with `use std::collections::{BTreeMap, BTreeSet, HashSet};`."
folder: /home/learner/lab/maps-and-sets/gym_report
setup: |
  @include shared/choosing.sh
checks:
  - name: Three runs each print the right counts and the days in order
    run: |
      for run in 1 2 3; do sy-run /home/learner/lab/maps-and-sets/gym_report; done
    expect: |-
      visits: 8
      different members: 4
      day 1: {"Ana", "Bo"}
      day 2: {"Cy", "Dee"}
      day 3: {"Ana", "Bo"}
      visits: 8
      different members: 4
      day 1: {"Ana", "Bo"}
      day 2: {"Cy", "Dee"}
      day 3: {"Ana", "Bo"}
      visits: 8
      different members: 4
      day 1: {"Ana", "Bo"}
      day 2: {"Cy", "Dee"}
      day 3: {"Ana", "Bo"}
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/maps-and-sets/gym_report
    expect: no warnings
solution: |
  cd /home/learner/lab/maps-and-sets/gym_report
  cat > src/main.rs <<'RS'
  use std::collections::{BTreeMap, BTreeSet, HashSet};

  fn main() {
      // the gym's sign-ins: (day of the month, member)
      let log = [
          (3, "Ana"),
          (1, "Bo"),
          (1, "Ana"),
          (2, "Cy"),
          (3, "Bo"),
          (1, "Ana"),
          (2, "Dee"),
          (3, "Ana"),
      ];

      let mut members = HashSet::new();
      let mut by_day: BTreeMap<u32, BTreeSet<&str>> = BTreeMap::new();
      for (day, name) in log {
          members.insert(name);
          by_day.entry(day).or_default().insert(name);
      }

      println!("visits: {}", log.len());
      println!("different members: {}", members.len());
      for (day, names) in &by_day {
          println!("day {day}: {names:?}");
      }
  }
  RS
  cargo run
```

```task
id: word-tools
title: Pick the collection for each question
goal: |
  `~/lab/maps-and-sets/word_tools` is a library project with two questions about a list of words. Each needs a
  different combination of collections. Replace both `todo!(...)`s:

  - `first_unique(words)` returns `Some` with the first word in the list that appears only once in the whole list,
    or `None` when there is no such word. For `["tea", "jam", "tea", "bread", "jam"]` it is `"bread"`.
  - `repeated(words)` returns the words that appear more than once, each one once, in alphabetical order. For
    `["pear", "fig", "pear", "apple", "fig", "pear"]` it is `["fig", "pear"]`.
hints:
  - "Both start by counting: a map from each word to how many times it appears. In `for word in words`, `word` is a `&&str`, so count `*word`."
  - "`first_unique` needs the list's order: count first, then walk `words` again and return the first word whose count is 1. `counts[word]` is safe here, since every word was counted."
  - "`repeated` needs sorted output: count into a `BTreeMap`, then walk it and push each word whose count is more than 1. `use std::collections::{BTreeMap, HashMap};` brings in both."
folder: /home/learner/lab/maps-and-sets/word_tools
setup: |
  @include shared/choosing.sh
checks:
  - name: first_unique finds the first word that is not repeated
    run: |
      sy-test /home/learner/lab/maps-and-sets/word_tools <<'RS'
      use word_tools::first_unique;
      #[test]
      fn finds() {
          assert_eq!(first_unique(&["tea", "jam", "tea", "bread", "jam"]), Some(String::from("bread")));
          assert_eq!(first_unique(&["oats", "tea", "oats", "milk"]), Some(String::from("tea")));
          assert_eq!(first_unique(&["solo"]), Some(String::from("solo")));
      }
      #[test]
      fn none() {
          assert_eq!(first_unique(&["tea", "tea", "jam", "jam"]), None);
          assert_eq!(first_unique(&[]), None);
      }
      RS
    expect: ok
  - name: repeated lists each repeated word once, in alphabetical order
    run: |
      sy-test /home/learner/lab/maps-and-sets/word_tools <<'RS'
      use word_tools::repeated;
      #[test]
      fn lists() {
          assert_eq!(repeated(&["pear", "fig", "pear", "apple", "fig", "pear"]), vec![String::from("fig"), String::from("pear")]);
          assert_eq!(repeated(&["zinc", "iron", "zinc", "gold", "iron", "copper", "gold"]), vec![String::from("gold"), String::from("iron"), String::from("zinc")]);
      }
      #[test]
      fn none() {
          assert!(repeated(&["one", "two", "three"]).is_empty());
          assert!(repeated(&[]).is_empty());
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/maps-and-sets/word_tools
    expect: no warnings
solution: |
  cd /home/learner/lab/maps-and-sets/word_tools
  cat > src/lib.rs <<'RS'
  use std::collections::{BTreeMap, HashMap};

  // The first word in `words` that appears only once in the whole list, or None when every
  // word appears more than once.
  pub fn first_unique(words: &[&str]) -> Option<String> {
      let mut counts = HashMap::new();
      for word in words {
          *counts.entry(*word).or_insert(0) += 1;
      }
      for word in words {
          if counts[word] == 1 {
              return Some(word.to_string());
          }
      }
      None
  }

  // The words that appear more than once in `words`, each one once, in alphabetical order.
  pub fn repeated(words: &[&str]) -> Vec<String> {
      let mut counts = BTreeMap::new();
      for word in words {
          *counts.entry(*word).or_insert(0) += 1;
      }
      let mut result = Vec::new();
      for (word, count) in &counts {
          if *count > 1 {
              result.push(word.to_string());
          }
      }
      result
  }
  RS
```

```mistakes
- **A list method on a set.** `seen.push("Ana");` on a `HashSet` gives
  ``error[E0599]: no method named `push` found for struct `HashSet<T, S, A>` in the current scope``, and the help
  says what you meant: `insert`. A set has no end to push onto.
- **Counting different things with a `Vec`'s length.** It builds and runs, and counts repeats too. Use a set's
  `len()`.
- **A `HashMap` for a report.** Its order changes from run to run. Use a `BTreeMap` when the order of keys matters.
- **A `BTreeMap` when the order of arrival matters.** It sorts by key and forgets which came first. Keep a `Vec`.
- **A `Vec` searched in a loop for every lookup.** Correct, and slow once the list is long. When the program's main
  question is "what is the value for this key?" or "is this in?", use a map or a set.
```

## Words from this lesson

- **choosing a collection**: picking the collection that answers the program's questions directly.
- **map of counts**: a map from each thing to how many times it appears.
- **map of lists**: a map from a group key to a `Vec` of the group's items, in arrival order.
- **map of sets**: a map from a group key to a set of the group's different items.
- **`use std::collections::{A, B}`**: brings several names in from one place with one `use` line.
