---
id: sets
title: Sets
summary: A set keeps each value once and answers "is this in?" quickly. This lesson uses HashSet to spot repeats, count different values and remove duplicates, then compares two sticker albums with intersection, union and difference.
minutes: 30
objectives:
  - Say what a set is and how it differs from a list and from a map
  - Use HashSet's insert, contains and len to spot repeats and count different values
  - Find what two sets share, what either has and what only one has, with intersection, union and difference
sources:
  - title: The standard library, HashSet
    url: https://doc.rust-lang.org/std/collections/struct.HashSet.html
  - title: Rust by Example, HashSet
    url: https://doc.rust-lang.org/rust-by-example/std/hash/hashset.html
  - title: The rustc error index, E0608
    url: https://doc.rust-lang.org/error_codes/E0608.html
resources:
  - title: Hello Algo, Hash table
    url: https://www.hello-algo.com/en/chapter_hashing/hash_map/
    kind: book
    note: An illustrated chapter on hash tables, the structure both HashMap and HashSet are built on.
  - title: Exercism, Anagram
    url: https://exercism.org/tracks/rust/exercises/anagram
    kind: lab
    note: A practice problem where a set of answers, with no repeats, is the natural result type.
---

## The same sticker twice

You collect stickers for an album, and every packet has five. Some are new, some you already have. What you care
about is which numbers you have, not how many times each turned up or in what order. When a friend asks "do you have
number 12?", you want the answer straight away, without leafing through a pile. That is a **set**: a collection
that holds each value at most once, keeps no order, and answers "is this in?" quickly.

## The idea: a set

A set is like a bag of values where a value is either in the bag or not. Putting in a value that is already there
changes nothing.

```text
  stickers from the packets, in order:   7  3  12  7  5  3  7

  the set after each one:
    7   ->  { 7 }
    3   ->  { 7, 3 }
    12  ->  { 7, 3, 12 }
    7   ->  { 7, 3, 12 }          already in: nothing changes
    5   ->  { 7, 3, 12, 5 }
    3   ->  { 7, 3, 12, 5 }       already in
    7   ->  { 7, 3, 12, 5 }       already in
```

Compare the three collections you now know:

| | a list (`Vec`) | a map (`HashMap`) | a set (`HashSet`) |
| --- | --- | --- | --- |
| holds | values in order | pairs, a key and a value | values |
| repeats | allowed | no repeated keys | no repeated values |
| order | the order you put them in | none | none |
| quick question | "what is at position 3?" | "what is the value for this key?" | "is this value in?" |

A set is a map with keys and no values. Rust's `HashSet` is built exactly that way, on top of a `HashMap`, which is
why it answers "is this in?" as fast as a map finds a key. The set is another abstract data type, with the
operations **insert**, **contains** (is it in?) and **remove**, plus the ways to combine two sets you will meet below.

## A HashSet in Rust

`HashSet` lives next to `HashMap` in the standard library and needs its own `use` line:

```rust
use std::collections::HashSet;

fn main() {
    let mut album = HashSet::new();
    for sticker in [7, 3, 12, 7, 5, 3, 7] {
        let is_new = album.insert(sticker);
        if is_new {
            println!("sticker {sticker}: new");
        } else {
            println!("sticker {sticker}: a double");
        }
    }
    println!("{} different stickers", album.len());
    println!("have 12? {}", album.contains(&12));
    println!("have 4? {}", album.contains(&4));
    println!("{album:?}");
}
```

```console
$ cargo run
   Compiling album v0.1.0 (/home/learner/lab/maps-and-sets/album)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/album`
sticker 7: new
sticker 3: new
sticker 12: new
sticker 7: a double
sticker 5: new
sticker 3: a double
sticker 7: a double
4 different stickers
have 12? true
have 4? false
{12, 7, 3, 5}
```

- `HashSet::new()` makes an empty set. Its type here is `HashSet<i32>`: one type in the angle brackets, since a set
  holds values, not pairs.
- `album.insert(sticker)` puts the value in and returns a `bool`: `true` if it was new, `false` if the set already
  had it. That answer is how the program tells a new sticker from a double, in the same step that stores it.
- `len()` is the number of different values: 4, though 7 stickers went in.
- `contains(&12)` asks "is 12 in?". Like `get` on a map, it wants a lent value, so the number gets a `&`.
- `{album:?}` prints the set in curly brackets, in no particular order. Run the program again and the last line can
  come out as `{5, 12, 7, 3}`. A `HashSet` has no order, for the same reason a `HashMap` has none.
- `remove(&7)` would take 7 out and return `true`, or `false` if 7 was not in the set.

## Removing duplicates, keeping the order

A set forgets the order, but you can use one alongside a list to keep it. Here a delivery van's stops are cut down to
the towns it visited, in the order it first reached them:

```rust
use std::collections::HashSet;

fn main() {
    // the towns a delivery van stopped in today, in order
    let stops = ["Leeds", "York", "Leeds", "Hull", "York", "Leeds", "Selby"];

    let mut seen = HashSet::new();
    let mut towns = Vec::new();
    for town in stops {
        if seen.insert(town) {
            towns.push(town);
        }
    }
    println!("{} stops in {} towns: {towns:?}", stops.len(), towns.len());
}
```

```console
$ cargo run
   Compiling van v0.1.0 (/home/learner/lab/maps-and-sets/van)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
     Running `target/debug/van`
7 stops in 4 towns: ["Leeds", "York", "Hull", "Selby"]
```

`seen` remembers which towns have appeared, and `towns` keeps them in order. `seen.insert(town)` is `true` only the
first time a town appears, so each town is pushed once. The set does the remembering, and the vector does the
ordering: each collection does the job it is good at.

## Comparing two sets

You and a friend compare albums to see what you could swap. Draw both albums as overlapping circles, a **Venn
diagram**:

```text
            mine                       theirs
     +----------------+--------+----------------+
     |                |        |                |
     |   1   4   9    |  3  7  |   2   8   11   |
     |                |        |                |
     +----------------+--------+----------------+
        only mine        both     only theirs
```

Four questions come up, and each has a name and a method:

- **intersection**: what is in both sets. `mine.intersection(&theirs)` is 3 and 7.
- **union**: what is in either set, or both. `mine.union(&theirs)` is all eight numbers.
- **difference**: what is in the first set but not the second. `mine.difference(&theirs)` is 1, 4 and 9, the
  stickers you could give your friend. The order matters: `theirs.difference(&mine)` is 2, 8 and 11, the ones you
  need.
- **symmetric difference**: what is in exactly one of the two. `mine.symmetric_difference(&theirs)` is 1, 2, 4, 8, 9
  and 11.

```rust
use std::collections::HashSet;

fn main() {
    let mine = HashSet::from([1, 3, 4, 7, 9]);
    let theirs = HashSet::from([2, 3, 7, 8, 11]);

    println!("both have:    {:?}", mine.intersection(&theirs));
    println!("either has:   {:?}", mine.union(&theirs));
    println!("only mine:    {:?}", mine.difference(&theirs));
    println!("only theirs:  {:?}", theirs.difference(&mine));
    println!("just one has: {:?}", mine.symmetric_difference(&theirs));
}
```

```console
$ cargo run
   Compiling trade v0.1.0 (/home/learner/lab/maps-and-sets/trade)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.10s
     Running `target/debug/trade`
both have:    [7, 3]
either has:   [4, 1, 7, 9, 3, 8, 11, 2]
only mine:    [4, 1, 9]
only theirs:  [8, 11, 2]
just one has: [4, 1, 9, 8, 11, 2]
```

- `HashSet::from([...])` builds a set from an array, as `HashMap::from` builds a map.
- Each method takes the other set lent, `&theirs`, so both sets are still there afterwards.
- Each method gives you the values one at a time, which `{:?}` prints in square brackets. You can also walk them
  with a `for` loop: `for n in mine.intersection(&theirs) { ... }`.
- The order is the sets' order, so it can change from run to run, just as printing a set does.

When the output must be the same every run, walk a list in an order you choose and ask `contains` of each set. That
also shows what the four methods mean:

```rust
use std::collections::HashSet;

fn main() {
    let mine = HashSet::from([1, 3, 4, 7, 9]);
    let theirs = HashSet::from([2, 3, 7, 8, 11]);

    for n in 1..=12 {
        let a = mine.contains(&n);
        let b = theirs.contains(&n);
        if a && b {
            println!("{n:>2}: both");
        } else if a {
            println!("{n:>2}: only mine");
        } else if b {
            println!("{n:>2}: only theirs");
        }
    }
    let needed = HashSet::from([3, 7]);
    println!("needed is a subset of mine: {}", needed.is_subset(&mine));
}
```

```console
$ cargo run
   Compiling trade v0.1.0 (/home/learner/lab/maps-and-sets/trade)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/trade`
 1: only mine
 2: only theirs
 3: both
 4: only mine
 7: both
 8: only theirs
 9: only mine
11: only theirs
needed is a subset of mine: true
```

`a && b` is the intersection, `a || b` the union, `a && !b` the difference, and `a != b` the symmetric difference.
The last line uses one more method: a set is a **subset** of another when every value in it is also in the other.
3 and 7 are both in `mine`, so `needed.is_subset(&mine)` is `true`. The next lesson, Maps in order, has a set that
keeps its values sorted.

## Check yourself

Read each program and work out what it prints before you pick an answer.

```rust
let mut guests = HashSet::new();
let a = guests.insert("Ana");
let b = guests.insert("Bo");
let c = guests.insert("Ana");
println!("{a} {b} {c} {}", guests.len());
```

```quiz
id: predict-insert-bool
question: What does the program above print?
options:
  - text: "`true true false 2`"
    correct: true
  - text: "`true true true 3`"
    why: Ana is already in the set the second time, so nothing is added and `insert` says `false`.
  - text: "`true true false 3`"
    why: "`len()` counts different values: Ana and Bo."
explain: "`insert` returns `true` for a new value and `false` for one the set already holds, and a value is stored once."
```

```rust
let tags = HashSet::from(["rust", "Rust", "maps", "rust", "sets", "maps"]);
println!("{} {}", tags.len(), tags.contains("RUST"));
```

```quiz
id: predict-tags
question: What does the program above print?
options:
  - text: "`4 false`"
    correct: true
  - text: "`3 true`"
    why: "\"rust\" and \"Rust\" differ in one capital letter, so they are different values, and \"RUST\" is a third."
  - text: "`6 false`"
    why: The repeated "rust" and "maps" are stored once each.
explain: "The set holds rust, Rust, maps and sets. Values are compared exactly, capitals included."
```

```rust
let monday = HashSet::from(["Ana", "Bo", "Cy", "Dee"]);
let tuesday = HashSet::from(["Bo", "Dee", "Eli"]);
println!("{:?}", tuesday.difference(&monday));
let mut both = 0;
for _ in monday.intersection(&tuesday) {
    both += 1;
}
println!("{both}");
```

```quiz
id: predict-difference
question: What does the program above print, on two lines?
options:
  - text: "`[\"Eli\"]` and then `2`"
    correct: true
  - text: "`[\"Ana\", \"Cy\"]` and then `2`"
    why: "That is `monday.difference(&tuesday)`. The first set is the one the values come from: Tuesday's, minus Monday's."
  - text: "`[\"Eli\"]` and then `3`"
    why: Bo and Dee came on both days; that is two people.
explain: "`a.difference(&b)` is what is in `a` but not in `b`. The loop counts the intersection, Bo and Dee."
```

```quiz
id: pick-set
question: A program must check each of 10,000 email addresses against a list of 500 blocked addresses. What should hold the blocked addresses?
options:
  - text: A `HashSet` of the blocked addresses, asked `contains` for each email
    correct: true
  - text: A `Vec` of the blocked addresses, searched with a loop for each email
    why: That works, but each check walks up to 500 addresses. A set answers in about one step.
  - text: A `HashMap` from each blocked address to its position in the list
    why: Nothing needs the position. The only question is "is it in?", which is what a set is for.
explain: '"Is this value in the collection?" is the question a set answers fastest.'
```

## Practice

```task
id: museum-visitors
title: Visitors who come back
goal: |
  `~/lab/maps-and-sets/visitors` reads a museum's sign-in sheet and says how many different people came, but it counts
  every visit. Use a `HashSet` so that it prints `back again: NAME` each time someone signs in who already signed in
  that day, in the order of the sheet, then the totals. `cargo run` should print exactly these lines, with no
  warnings: `back again: Ana`, `back again: Bo`, `back again: Ana`, `back again: Cy`, `visits: 9` and
  `different visitors: 5`.
hints:
  - "Add `use std::collections::HashSet;` at the top and make `seen` a `HashSet::new()`."
  - "`seen.insert(name)` returns `false` when `name` was already in the set: that is a person who is back."
  - "`if !seen.insert(name) { println!(\"back again: {name}\"); }` stores the name and spots a return in one step."
folder: /home/learner/lab/maps-and-sets/visitors
setup: |
  @include shared/sets.sh
checks:
  - name: The program prints each return and the totals
    run: sy-run /home/learner/lab/maps-and-sets/visitors
    expect: |-
      back again: Ana
      back again: Bo
      back again: Ana
      back again: Cy
      visits: 9
      different visitors: 5
  - name: src/main.rs uses a HashSet
    run: grep -c 'HashSet' /home/learner/lab/maps-and-sets/visitors/src/main.rs
    match: '[1-9][0-9]*'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/maps-and-sets/visitors
    expect: no warnings
solution: |
  cd /home/learner/lab/maps-and-sets/visitors
  cat > src/main.rs <<'RS'
  use std::collections::HashSet;

  fn main() {
      // the museum's sign-in sheet for one day, in order
      let sign_ins = ["Ana", "Bo", "Ana", "Cy", "Dee", "Bo", "Ana", "Eli", "Cy"];

      let mut seen = HashSet::new();
      for name in sign_ins {
          if seen.insert(name) == false {
              println!("back again: {name}");
          }
      }

      println!("visits: {}", sign_ins.len());
      println!("different visitors: {}", seen.len());
  }
  RS
  cargo run
```

```task
id: recipe-sets
title: What the recipe still needs
goal: |
  `~/lab/maps-and-sets/recipes` is a library project. Ingredients come as slices of text, `&[&str]`, and may repeat.
  Replace both `todo!(...)`s, using `HashSet`s:

  - `missing(recipe, pantry)` returns the ingredients the recipe needs that are not in the pantry, as `String`s, in
    the recipe's order, each one once even when the recipe lists it twice.
  - `in_common(first, second)` returns how many different ingredients two recipes share.
hints:
  - "There is no `HashSet::from` for a slice, so make an empty set and `insert` each item in a loop. In `for item in pantry`, `item` is a `&&str`, so insert `*item`."
  - "For `missing`, keep a set of the pantry, a second set of what you have already added, and a `Vec` for the answer, as the van example keeps `seen` and `towns`."
  - "For `in_common`, make a set of each recipe and count the values of `a.intersection(&b)` with a `for` loop and a counter."
folder: /home/learner/lab/maps-and-sets/recipes
setup: |
  @include shared/sets.sh
checks:
  - name: missing lists what the pantry lacks, in the recipe's order, once each
    run: |
      sy-test /home/learner/lab/maps-and-sets/recipes <<'RS'
      use recipes::missing;
      #[test]
      fn lacks() {
          let m = missing(&["flour", "eggs", "milk", "eggs", "salt"], &["salt", "flour", "sugar"]);
          assert_eq!(m, vec![String::from("eggs"), String::from("milk")]);
      }
      #[test]
      fn has_everything() {
          assert!(missing(&["salt", "salt"], &["salt", "flour"]).is_empty());
          assert_eq!(missing(&["oil"], &[]), vec![String::from("oil")]);
      }
      RS
    expect: ok
  - name: in_common counts the different ingredients two recipes share
    run: |
      sy-test /home/learner/lab/maps-and-sets/recipes <<'RS'
      use recipes::in_common;
      #[test]
      fn shared() {
          assert_eq!(in_common(&["flour", "eggs", "milk", "eggs"], &["eggs", "sugar", "flour", "flour"]), 2);
          assert_eq!(in_common(&["rice"], &["beans", "salt"]), 0);
          assert_eq!(in_common(&[], &["salt"]), 0);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/maps-and-sets/recipes
    expect: no warnings
solution: |
  cd /home/learner/lab/maps-and-sets/recipes
  cat > src/lib.rs <<'RS'
  use std::collections::HashSet;

  // The ingredients `recipe` needs that are not in `pantry`, in the recipe's order, each one
  // once even when the recipe lists it twice.
  pub fn missing(recipe: &[&str], pantry: &[&str]) -> Vec<String> {
      let mut have = HashSet::new();
      for item in pantry {
          have.insert(*item);
      }
      let mut added = HashSet::new();
      let mut needed = Vec::new();
      for item in recipe {
          if have.contains(item) == false && added.insert(*item) {
              needed.push(item.to_string());
          }
      }
      needed
  }

  // How many different ingredients two recipes have in common.
  pub fn in_common(first: &[&str], second: &[&str]) -> usize {
      let mut a = HashSet::new();
      for item in first {
          a.insert(*item);
      }
      let mut b = HashSet::new();
      for item in second {
          b.insert(*item);
      }
      let mut count = 0;
      for _ in a.intersection(&b) {
          count += 1;
      }
      count
  }
  RS
```

```mistakes
- **No `use` line for `HashSet`.** `HashSet` needs `use std::collections::HashSet;` of its own, even when the file
  already uses `HashMap`. Without it, E0433 again: "use of undeclared type `HashSet`".
- **`contains` without `&`.** `album.contains(12)` gives `error[E0308]: mismatched types` with "expected
  `&{integer}`, found integer", and the help adds the `&`: `album.contains(&12)`.
- **Passing the other set without `&`.** `mine.intersection(theirs)` gives `error[E0308]: mismatched types` with
  "expected `&HashSet<{integer}>`, found `HashSet<{integer}>`". The methods borrow the other set: `&theirs`.
- **Reading a set by position.** `album[0]` gives
  ``error[E0608]: cannot index into a value of type `HashSet<{integer}>` ``. A set has no positions, because it has
  no order. Ask `contains`, or keep a `Vec` alongside it when order matters.
- **The difference the wrong way round.** `a.difference(&b)` and `b.difference(&a)` are different answers. Read it
  as "a, without b".
```

## Words from this lesson

- **set**: a collection that holds each value at most once, with no order, and answers "is this in?" quickly.
- **`HashSet<T>`**: Rust's usual set, holding values of type `T`; a `HashMap` with keys and no values.
- **contains**: the set operation that asks whether a value is in the set.
- **Venn diagram**: two overlapping circles that show what two sets share and what only one has.
- **intersection**: the values in both sets.
- **union**: the values in either set, or both.
- **difference**: the values in the first set but not in the second.
- **symmetric difference**: the values in exactly one of the two sets.
- **subset**: a set whose values are all in another set.
