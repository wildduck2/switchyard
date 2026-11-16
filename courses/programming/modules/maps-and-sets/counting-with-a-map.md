---
id: counting-with-a-map
title: Counting with a map
summary: A map from each thing to how many times you have seen it is a tally. This lesson counts votes, letters and words, first by hand with get and insert, then in one line with the entry API, and finds the most common item so the answer is the same on every run.
minutes: 30
objectives:
  - Count how often each value appears with a map from the value to its count
  - Use entry and or_insert to add to a count in one line, and say what each part does
  - Find the most common item, and break ties with a rule so the answer does not change between runs
sources:
  - title: The Rust Programming Language, Updating a Value Based on the Old Value
    url: https://doc.rust-lang.org/book/ch08-03-hash-maps.html#updating-a-value-based-on-the-old-value
  - title: The standard library, HashMap::entry
    url: https://doc.rust-lang.org/std/collections/struct.HashMap.html#method.entry
  - title: The standard library, the hash_map Entry enum
    url: https://doc.rust-lang.org/std/collections/hash_map/enum.Entry.html
resources:
  - title: The rustc error index, E0368
    url: https://doc.rust-lang.org/error_codes/E0368.html
    kind: reference
    note: The error you get when you forget the star in front of entry, with the rule behind it.
  - title: Exercism, Word Count
    url: https://exercism.org/tracks/rust/exercises/word-count
    kind: lab
    note: A harder word counter to try after this lesson, with punctuation and apostrophes to handle.
---

## A tally sheet

A class votes on where to go for its trip: the zoo, the beach or the museum. The teacher reads out the ballots one by
one and keeps a tally on the board, a mark next to each place every time someone picks it. At the end, the place with
the most marks wins. A program that counts things works the same way, and the board is a map: from each place to the
number of votes it has so far.

## The idea: a map from a thing to its count

Counting with a map means one rule, applied to every item in turn:

- If the item is not in the map yet, it goes in with a count of 1.
- If it is already there, its count goes up by 1.

Here is the map after each ballot, traced the way you traced programs in [[variables-and-state]]:

```text
  ballot    votes after it
  ------    -----------------------------------
  zoo       { zoo: 1 }
  beach     { zoo: 1, beach: 1 }
  zoo       { zoo: 2, beach: 1 }
  museum    { zoo: 2, beach: 1, museum: 1 }
  zoo       { zoo: 3, beach: 1, museum: 1 }
  beach     { zoo: 3, beach: 2, museum: 1 }
```

The keys are the things being counted and the values are their counts. A map is the right tool because you do not
know in advance which things will turn up: a new key appears the first time its thing does.

## Counting by hand

You already have everything you need from the lesson Looking up by key. For each ballot, read the count so far (0 if
the place is not in the map), add 1, and insert the new count, which replaces the old one:

```rust
use std::collections::HashMap;

fn main() {
    let ballots = ["zoo", "beach", "zoo", "museum", "zoo", "beach"];

    let mut votes = HashMap::new();
    for ballot in ballots {
        let so_far = votes.get(ballot).copied().unwrap_or(0);
        votes.insert(ballot, so_far + 1);
    }

    for trip in ["museum", "zoo", "beach", "park"] {
        let count = votes.get(trip).copied().unwrap_or(0);
        println!("{trip}: {count}");
    }
}
```

```console
$ cargo run
   Compiling tally v0.1.0 (/home/learner/lab/maps-and-sets/tally)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/tally`
museum: 1
zoo: 3
beach: 2
park: 0
```

- `votes.get(ballot).copied().unwrap_or(0)` is the count so far: the number in the map, or 0 the first time.
- `votes.insert(ballot, so_far + 1)` puts the new count in, replacing the old one.
- The second loop prints in a fixed order, the order of its own array, because the map has none. Nobody voted for
  the park, so it is not a key at all, and `unwrap_or(0)` turns its `None` into 0.

It works, but it looks the key up twice for every ballot, once to read and once to write, and takes two lines to say
"add one".

## The entry API

Counting is so common that a map has a shortcut for it. An **API**, short for application programming interface, is
the set of functions and methods some code offers for other code to call. The **entry API** is the part of a map's
API for "find the place for this key, and do something there whether or not it is filled". The whole counting rule
fits in one line:

```rust
use std::collections::HashMap;

fn main() {
    let ballots = ["zoo", "beach", "zoo", "museum", "zoo", "beach"];

    let mut votes = HashMap::new();
    for ballot in ballots {
        *votes.entry(ballot).or_insert(0) += 1;
    }

    for trip in ["museum", "zoo", "beach", "park"] {
        let count = votes.get(trip).copied().unwrap_or(0);
        println!("{trip}: {count}");
    }
}
```

```console
$ cargo run
   Compiling tally v0.1.0 (/home/learner/lab/maps-and-sets/tally)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/tally`
museum: 1
zoo: 3
beach: 2
park: 0
```

The same counts. Read the line from the inside out:

```text
  *votes.entry(ballot).or_insert(0) += 1;
   |     |             |             |
   |     |             |             +-- add 1 to it
   |     |             +-- if the place is empty, put 0 there first;
   |     |                 either way, hand back the value in it
   |     +-- find the place for this key
   +-- the value itself, not a look at it
```

- `entry(ballot)` finds the place in the map where the key `ballot` belongs. That place is called an **entry**.
- `or_insert(0)` fills the entry with 0 if it was empty, and then hands back the value in it, with permission to
  change it. It is lent the way `get` lends a value, but **mutably**, which means "you may change it": its type is
  `&mut i32`, a changeable look at the count.
- `*` in front reaches through the loan to the number itself, as in the lesson before, and `+= 1` adds one to it,
  right there in the map.

The map is looked up once per ballot instead of twice. On the first "zoo" the entry is empty, so `or_insert` puts 0
there and `+= 1` makes it 1; on the second, the entry already holds 1, `or_insert` leaves it alone, and `+= 1` makes
it 2.

### An entry is an enum

`entry` returns a value of type `Entry`, an enum like those in [[enums-and-options]], with two variants: `Occupied`
when the key is there and `Vacant` when it is not. Printing one with `{:?}` shows which:

```rust
use std::collections::HashMap;

fn main() {
    let mut votes = HashMap::from([("zoo", 3)]);
    println!("{:?}", votes.entry("zoo"));
    println!("{:?}", votes.entry("park"));
}
```

```console
$ cargo run
   Compiling tally v0.1.0 (/home/learner/lab/maps-and-sets/tally)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.10s
     Running `target/debug/tally`
Entry(OccupiedEntry { key: "zoo", value: 3, .. })
Entry(VacantEntry("park"))
```

`or_insert` is a method on that enum, and it does a `match` for you: for `Occupied` it hands back the value that is
there, and for `Vacant` it inserts the value you gave and hands back that. `entry` needs the map to be `mut` even
when the key is there, because the map cannot know in advance that it will not have to insert.

```figure maps-and-sets-entry-or-insert
The same line on two ballots: or_insert(0) fills a Vacant entry with 0 and leaves an Occupied one alone, then += 1 adds to whatever is there.
```

## Counting letters

The keys can be any type you can compare, not only text. Here are the letters of a word, counted with `char` keys,
using `chars()` from [[text]] to walk the word one character at a time:

```rust
use std::collections::HashMap;

fn main() {
    let word = "mississippi";

    let mut letters = HashMap::new();
    for c in word.chars() {
        *letters.entry(c).or_insert(0) += 1;
    }

    println!("{} different letters", letters.len());
    for c in ['m', 'i', 's', 'p', 'z'] {
        match letters.get(&c) {
            Some(count) => println!("{c}: {count}"),
            None => println!("{c}: none"),
        }
    }
}
```

```console
$ cargo run
   Compiling tally v0.1.0 (/home/learner/lab/maps-and-sets/tally)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/tally`
4 different letters
m: 1
i: 4
s: 4
p: 2
z: none
```

- The map's type is `HashMap<char, i32>`. `len()` is the number of different letters, 4, not the length of the word.
- `get` always wants a lent key. A text key such as `"zoo"` is already a `&str`, a look at some text, so you pass it
  as it is. A `char` key is a plain value, so you lend it with `&`: `letters.get(&c)`.

## The most common word

To find the winner, walk through the map once and remember the best pair seen so far, as you found the largest
number in a list in [[lists]]. Here the words of a short review are counted in lowercase with `to_lowercase()`, so
"Good" and "good" are one word. The keys are then `String`s, since `to_lowercase` makes new text:

```rust
use std::collections::HashMap;

fn main() {
    let review = "Good soup good bread hot soup fresh bread";

    let mut counts: HashMap<String, u32> = HashMap::new();
    for word in review.split_whitespace() {
        *counts.entry(word.to_lowercase()).or_insert(0) += 1;
    }

    let mut best_word = String::new();
    let mut best_count = 0;
    for (word, count) in &counts {
        if *count > best_count {
            best_word = word.to_string();
            best_count = *count;
        }
    }
    println!("{} different words", counts.len());
    println!("most common: {best_word} ({best_count} times)");
}
```

Run it three times:

```console
$ cargo run
   Compiling common v0.1.0 (/home/learner/lab/maps-and-sets/common)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/common`
5 different words
most common: bread (2 times)
$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/common`
5 different words
most common: good (2 times)
$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/common`
5 different words
most common: soup (2 times)
```

Three runs, three answers. "good", "soup" and "bread" each appear twice: a **tie**. The loop keeps the first word that
reaches 2, and which word comes first depends on the map's order, which changes from run to run. A program whose
answer changes when nothing else did is a bug waiting to surprise someone. The fix is a **tie-break**, a rule that
picks one winner among equals. Here, the alphabetically first word wins:

```rust
if *count > best_count || (*count == best_count && *word < best_word) {
```

`<` on text compares it letter by letter, in alphabetical order for small letters, so `"bread" < "good"` is `true`.
(Capital letters sort before small ones, as the lesson Maps in order shows; here every word is lowercase.) With that
line, every run agrees:

```console
$ cargo run
   Compiling common v0.1.0 (/home/learner/lab/maps-and-sets/common)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/common`
5 different words
most common: bread (2 times)
$ cargo run -q
5 different words
most common: bread (2 times)
$ cargo run -q
5 different words
most common: bread (2 times)
```

`cargo run -q` is `cargo run` with `-q`, for quiet: it leaves out Cargo's own lines and shows only what the program
prints.

## Check yourself

Read each program and work out what it prints before you pick an answer.

```rust
let mut votes = HashMap::new();
for ballot in ["zoo", "beach", "zoo", "zoo"] {
    votes.insert(ballot, 1);
}
println!("{:?} {:?}", votes.get("zoo"), votes.get("beach"));
```

```quiz
id: predict-insert-one
question: What does the program above print?
options:
  - text: "`Some(1) Some(1)`"
    correct: true
  - text: "`Some(3) Some(1)`"
    why: "`insert(ballot, 1)` replaces the count with 1 every time. It never adds to it."
  - text: "`3 1`"
    why: "`get` returns an `Option`, which `{:?}` prints as `Some(...)`."
explain: Each `insert` replaces the value, so every count is 1. Counting has to read the old count first, or use `entry`.
```

```rust
let mut letters = HashMap::new();
for c in "banana".chars() {
    *letters.entry(c).or_insert(0) += 1;
}
println!("{} {:?} {:?}", letters.len(), letters.get(&'a'), letters.get(&'b'));
```

```quiz
id: predict-banana
question: What does the program above print?
options:
  - text: "`3 Some(3) Some(1)`"
    correct: true
  - text: "`6 Some(3) Some(1)`"
    why: "`len()` counts the keys, the different letters: b, a and n."
  - text: "`3 Some(2) Some(1)`"
    why: "\"banana\" has three a's: b-a-n-a-n-a."
explain: The map has one key per different letter, and each value is how many times that letter appears.
```

```rust
let mut points = HashMap::new();
for player in ["Ana", "Bo", "Ana"] {
    *points.entry(player).or_insert(10) += 5;
}
println!("{:?} {:?}", points.get("Ana"), points.get("Bo"));
```

```quiz
id: predict-start-at-ten
question: What does the program above print?
options:
  - text: "`Some(20) Some(15)`"
    correct: true
  - text: "`Some(10) Some(5)`"
    why: "`or_insert(10)` puts 10 in first, and then `+= 5` adds to it."
  - text: "`Some(25) Some(15)`"
    why: "The 10 goes in only the first time, when the entry is empty. Ana gets 10 + 5, then + 5 again: 20."
explain: "`or_insert` fills an empty entry with its value once. After that it leaves the entry alone and hands back what is there."
```

```quiz
id: why-tie-break
question: A program prints the most common word, and two words tie. Without a tie-break, why can the answer change from run to run?
options:
  - text: The loop keeps whichever tied word it meets first, and a HashMap's order changes between runs
    correct: true
  - text: The counts themselves change between runs
    why: The counts are the same every run. Only the order the loop visits them in changes.
  - text: "`entry` picks a random key when two counts are equal"
    why: "`entry` only finds the place for a key. The order comes from walking the map."
explain: A tie-break, such as "the alphabetically first word wins", makes the answer the same whatever order the map is in.
```

## Practice

```task
id: fix-vote-count
title: Count every vote
goal: |
  `~/lab/maps-and-sets/vote_count` counts the class's votes for its trip, but every place ends up with 1 vote.
  Fix the counting loop with the entry API, so that `cargo run` prints `museum: 1`, `zoo: 4`, `beach: 3` and
  `park: 0`, one per line, with no warnings.
hints:
  - "`votes.insert(ballot, 1)` replaces the count with 1 each time."
  - "One line does the whole job: `*votes.entry(ballot).or_insert(0) += 1;`"
folder: /home/learner/lab/maps-and-sets/vote_count
setup: |
  @include shared/counting.sh
checks:
  - name: The program prints the right count for each place
    run: sy-run /home/learner/lab/maps-and-sets/vote_count
    expect: |-
      museum: 1
      zoo: 4
      beach: 3
      park: 0
  - name: src/main.rs uses the entry API
    run: grep -c 'entry(' /home/learner/lab/maps-and-sets/vote_count/src/main.rs
    match: '[1-9][0-9]*'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/maps-and-sets/vote_count
    expect: no warnings
solution: |
  cd /home/learner/lab/maps-and-sets/vote_count
  sed -i 's/        votes.insert(ballot, 1);/        *votes.entry(ballot).or_insert(0) += 1;/' src/main.rs
  cargo run
```

```task
id: word-count
title: Count the words in a text
goal: |
  `~/lab/maps-and-sets/word_count` is a library project, like `stock` in the lesson before: the checks call its two
  functions from tests. Replace each `todo!(...)`:

  - `word_counts(text)` returns a `HashMap<String, u32>` from each word in `text` to how many times it appears. Words
    are split at spaces and line breaks, and counted in lowercase, so `"Rain rain RAIN"` gives `rain` a count of 3.
    Text with no words gives an empty map.
  - `most_common(counts)` returns `Some` with the word that has the highest count, or `None` when the map is empty.
    When words tie for the highest count, the alphabetically first one wins, so the answer is the same on every run.
hints:
  - "`split_whitespace()` from [[text]] splits at any run of spaces and line breaks."
  - "In `word_counts`, start with `let mut counts = HashMap::new();`, count each `word.to_lowercase()` with `entry`, and end with `counts`."
  - "In `most_common`, keep `best_word` and `best_count` as the lesson does, and return `None` when `best_count` is still 0 after the loop."
folder: /home/learner/lab/maps-and-sets/word_count
setup: |
  @include shared/counting.sh
checks:
  - name: word_counts counts each word
    run: |
      sy-test /home/learner/lab/maps-and-sets/word_count <<'RS'
      use word_count::word_counts;
      #[test]
      fn counts_words() {
          let c = word_counts("the cat saw the dog");
          assert_eq!(c.get("the"), Some(&2));
          assert_eq!(c.get("cat"), Some(&1));
          assert_eq!(c.get("dog"), Some(&1));
          assert_eq!(c.len(), 4);
      }
      RS
    expect: ok
  - name: word_counts ignores case and extra spaces, and gives an empty map for no words
    run: |
      sy-test /home/learner/lab/maps-and-sets/word_count <<'RS'
      use word_count::word_counts;
      #[test]
      fn ignores_case() {
          let c = word_counts("Rain rain  RAIN\ngo away");
          assert_eq!(c.get("rain"), Some(&3));
          assert_eq!(c.get("Rain"), None);
          assert_eq!(c.len(), 3);
      }
      #[test]
      fn no_words() {
          assert!(word_counts("").is_empty());
          assert!(word_counts("   ").is_empty());
      }
      RS
    expect: ok
  - name: most_common finds the winner, breaks ties alphabetically, and gives None for an empty map
    run: |
      sy-test /home/learner/lab/maps-and-sets/word_count <<'RS'
      use std::collections::HashMap;
      use word_count::most_common;
      fn map(pairs: &[(&str, u32)]) -> HashMap<String, u32> {
          let mut m = HashMap::new();
          for (w, n) in pairs {
              m.insert(w.to_string(), *n);
          }
          m
      }
      #[test]
      fn winner() {
          assert_eq!(most_common(&map(&[("go", 1), ("rain", 3), ("away", 1)])), Some(String::from("rain")));
      }
      #[test]
      fn ties() {
          // every new map has its own order, so a missing tie-break shows up within a few maps
          for _ in 0..20 {
              let m = map(&[("pear", 2), ("fig", 1), ("apple", 2), ("plum", 2)]);
              assert_eq!(most_common(&m), Some(String::from("apple")));
          }
      }
      #[test]
      fn empty() {
          assert_eq!(most_common(&HashMap::new()), None);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/maps-and-sets/word_count
    expect: no warnings
solution: |
  cd /home/learner/lab/maps-and-sets/word_count
  cat > src/lib.rs <<'RS'
  use std::collections::HashMap;

  // How many times each word appears in `text`. Words are split at spaces and line breaks,
  // and counted in lowercase, so "The" and "the" are the same word.
  pub fn word_counts(text: &str) -> HashMap<String, u32> {
      let mut counts = HashMap::new();
      for word in text.split_whitespace() {
          *counts.entry(word.to_lowercase()).or_insert(0) += 1;
      }
      counts
  }

  // The word with the highest count, or None when there are no words. When several words
  // share the highest count, the one that comes first in alphabetical order wins.
  pub fn most_common(counts: &HashMap<String, u32>) -> Option<String> {
      let mut best_word = String::new();
      let mut best_count = 0;
      for (word, count) in counts {
          if *count > best_count || (*count == best_count && *word < best_word) {
              best_word = word.to_string();
              best_count = *count;
          }
      }
      if best_count == 0 {
          None
      } else {
          Some(best_word)
      }
  }
  RS
```

```mistakes
- **Forgetting the star.** `votes.entry(ballot).or_insert(0) += 1;` gives
  ``error[E0368]: binary assignment operation `+=` cannot be applied to type `&mut {integer}` ``. `or_insert` hands
  back a changeable look at the count, not the count, and the help shows the fix: put `*` in front.
- **Square brackets to add one.** `votes[ballot] += 1;` gives
  ``error[E0594]: cannot assign to data in an index of `HashMap<&str, u32>` ``. Square brackets can only read a
  map, and only a key that is there. Use `entry`.
- **Inserting 1 every time.** `votes.insert(ballot, 1);` builds and runs, and every count is 1, because `insert`
  replaces. No error warns you: check a count you can work out by hand.
- **Counting "The" and "the" apart.** Text keys are compared exactly. Count `word.to_lowercase()` when case should
  not matter.
- **A most-common answer that changes between runs.** With a tie and no tie-break, the winner depends on the map's
  order. Add a rule for ties.
```

## Words from this lesson

- **count** (with a map): a map from each thing to how many times it has appeared.
- **API** (application programming interface): the set of functions and methods some code offers for other code
  to call.
- **entry**: the place in a map where a key belongs, filled (occupied) or empty (vacant).
- **entry API**: the methods for working on an entry, such as `entry` and `or_insert`.
- **`or_insert(v)`**: fills an empty entry with `v`, then hands back the value in the entry, ready to change.
- **mutably lent** (`&mut`): lent with permission to change the value, as `or_insert` lends the count.
- **`Entry`**: the enum `entry` returns, `Occupied` or `Vacant`.
- **tie**: two or more items with the same, highest, count.
- **tie-break**: a rule that picks one winner among items that tie.
