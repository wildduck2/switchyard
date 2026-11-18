---
id: how-a-hash-map-works
title: How a hash map works
summary: A hash map turns each key into a number, its hash, and uses that number to go straight to one bucket instead of searching every pair. This lesson builds a toy hash table by hand, shows what happens when two keys land in the same bucket, and explains why Rust's HashMap grows, shuffles its order on every run, and finds a key in about one step.
minutes: 35
objectives:
  - Explain what a hash function and a bucket are, and how a key's hash picks its bucket
  - Say what a collision is and how a hash table still finds the right key when two keys share a bucket
  - Explain why a lookup usually takes one step whatever the map's size, and what that costs in memory
  - Say why Rust's HashMap grows as it fills and why its order changes from run to run
sources:
  - title: The standard library, HashMap (its notes on hashing, SipHash and HashDoS)
    url: https://doc.rust-lang.org/std/collections/struct.HashMap.html
  - title: The standard library, RandomState
    url: https://doc.rust-lang.org/std/hash/struct.RandomState.html
  - title: CS50x, Week 5 notes (hash tables)
    url: https://cs50.harvard.edu/x/notes/5/
resources:
  - title: Hello Algo, Hash collision
    url: https://www.hello-algo.com/en/chapter_hashing/hash_collision/
    kind: book
    note: Drawings of chaining and of open addressing, the two ways a hash table deals with two keys in one bucket.
  - title: Hello Algo, Hash algorithms
    url: https://www.hello-algo.com/en/chapter_hashing/hash_algorithm/
    kind: book
    note: What makes a hash function good, starting from the same add-up-the-characters function as this lesson.
  - title: hashbrown
    url: https://github.com/rust-lang/hashbrown
    kind: tool
    note: The hash table inside Rust's HashMap; its README lists what its design brings, for when you want the real thing.
---

## A cloakroom ticket

At a theatre you hand in your coat and get ticket 47. When you come back, the attendant does not search the racks
for your coat. They walk straight to hook 47. A list works like searching the racks: to find "tea" in a `Vec` of
pairs, a program compares "tea" with the first key, then the second, and so on, so a list of a million pairs can take
a million comparisons. A hash map works like the ticket: it turns the key itself into a hook number. This lesson
opens up a `HashMap` to show how.

## Buckets and a hash function

A hash map, also called a **hash table**, keeps a row of slots called **buckets**, numbered from 0.
A **hash function** turns any key into a number, called the key's **hash**. The remainder of the hash divided by the
number of buckets, `hash % buckets` from [[expressions-and-operators]], is always one of the bucket numbers, so it
says which bucket the key goes in:

```text
   key            hash function        hash      % 8      bucket
  "tea"     -->   add up its bytes  -->  314   -->  314 % 8  -->  2

    0       1       2       3       4       5       6       7
  +-------+-------+-------+-------+-------+-------+-------+-------+
  |       |       | tea   |       |       |       |       |       |
  |       |       | 400   |       |       |       |       |       |
  +-------+-------+-------+-------+-------+-------+-------+-------+
```

Inserting computes the bucket and puts the pair there. Finding computes the same bucket and looks only there. No
other bucket is ever searched, which is the whole trick. For it to work, the hash function must keep one rule: the
same key always gives the same hash. A function that gave "tea" a different number each time would send the lookup
to the wrong bucket.

Here is a toy hash function. Every character is stored as a number ([[how-computers-store-data]]), so it adds up the
numbers of the key's bytes, using `bytes()` from [[text]] to walk them:

```rust
// a toy hash function: add up the numbers of the key's bytes
fn toy_hash(key: &str) -> usize {
    let mut sum = 0;
    for b in key.bytes() {
        sum += b as usize;
    }
    sum
}

fn main() {
    let buckets = 8;
    for key in ["bread", "milk", "eggs", "tea", "jam", "eat"] {
        let hash = toy_hash(key);
        println!("{key:>5}: hash {hash}, bucket {}", hash % buckets);
    }
}
```

```console
$ cargo run
   Compiling buckets v0.1.0 (/home/learner/lab/maps-and-sets/buckets)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/buckets`
bread: hash 510, bucket 6
 milk: hash 429, bucket 5
 eggs: hash 422, bucket 6
  tea: hash 314, bucket 2
  jam: hash 312, bucket 0
  eat: hash 314, bucket 2
```

- `b as usize` turns each byte, a `u8`, into a `usize`, the type used for positions in a `Vec`, so the sum can grow
  past 255. "t" is 116, "e" is 101 and "a" is 97, so "tea" is 314.
- `314 % 8` is 2, because 8 times 39 is 312 and 2 is left over.
- Look at the bucket column: "bread" and "eggs" both landed in bucket 6, and "tea" and "eat" both in bucket 2.

## When two keys share a bucket

Two keys in one bucket is called a **collision**, and it happens for two reasons:

- Different hashes can leave the same remainder: 510 and 422 are different, but both leave 6 when divided by 8.
- Different keys can have the same hash: "tea" and "eat" have the same letters, so adding them up gives 314 both
  times. This toy function is weak; a real one mixes in each character's position.

With more keys than buckets, collisions cannot be avoided, so every hash table has a plan for them. The simplest is
**chaining**: each bucket holds a small list of pairs, and finding a key means going to its bucket and comparing the
key with the few pairs in that list. Here is a toy table built that way, a `Vec` of 8 buckets, each a `Vec` of
pairs, with a `find` that reports how many keys it compared:

```rust
// a toy hash function: add up the numbers of the key's bytes
fn toy_hash(key: &str) -> usize {
    let mut sum = 0;
    for b in key.bytes() {
        sum += b as usize;
    }
    sum
}

// looks in the key's bucket only, and says how many keys it compared
fn find(table: &Vec<Vec<(&str, u32)>>, key: &str) -> Option<u32> {
    let bucket = &table[toy_hash(key) % table.len()];
    let mut compared = 0;
    for (k, v) in bucket {
        compared += 1;
        if *k == key {
            println!("  found {key} after comparing {compared} key(s)");
            return Some(*v);
        }
    }
    println!("  no {key}, after comparing {compared} key(s)");
    None
}

fn main() {
    let prices = [("bread", 250), ("milk", 120), ("eggs", 310), ("tea", 400), ("jam", 180)];

    let mut table = vec![Vec::new(); 8];
    for (key, value) in prices {
        let b = toy_hash(key) % table.len();
        table[b].push((key, value));
    }
    for (i, bucket) in table.iter().enumerate() {
        println!("bucket {i}: {bucket:?}");
    }

    println!("{:?}", find(&table, "eggs"));
    println!("{:?}", find(&table, "jam"));
    println!("{:?}", find(&table, "eat"));
    println!("{:?}", find(&table, "fish"));
}
```

```console
$ cargo run
   Compiling buckets v0.1.0 (/home/learner/lab/maps-and-sets/buckets)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/buckets`
bucket 0: [("jam", 180)]
bucket 1: []
bucket 2: [("tea", 400)]
bucket 3: []
bucket 4: []
bucket 5: [("milk", 120)]
bucket 6: [("bread", 250), ("eggs", 310)]
bucket 7: []
  found eggs after comparing 2 key(s)
Some(310)
  found jam after comparing 1 key(s)
Some(180)
  no eat, after comparing 1 key(s)
None
  no fish, after comparing 1 key(s)
None
```

```figure maps-and-sets-hash-table-chaining
The hash of "eggs" sends the lookup straight to bucket 6, and only the two keys in that bucket's list are compared.
```

- `vec![Vec::new(); 8]` is the `vec!` of [[lists]] with a semicolon: `vec![value; count]` makes a vector of `count`
  copies of `value`. Here that is 8 empty vectors, one per bucket, so `table` is a vector of vectors.
- Each pair goes into the bucket its key's hash picks. Bucket 6 has two pairs, the collision from before.
- `find` goes to one bucket and compares keys only there. Finding "eggs" compared 2 keys, because "bread" shares its
  bucket; every other lookup compared 1.
- "eat" goes to bucket 2, finds "tea" there, sees it is a different key, and answers `None`. The hash only says
  where to look; the key itself decides whether it is the right pair. That is why a map's keys must be comparable for
  equality as well as hashable.
- "fish" adds up to 426, which leaves 2 too, so it is compared with "tea" and not found. None of the five keys that
  are not in bucket 2 were looked at.

Rust's real `HashMap` uses another plan, called **open addressing**: there are no lists. Each slot holds at most one
pair, and when a key's slot is taken, the map tries other slots in a fixed order, called **probing**, until it finds
the key or an empty slot. Both plans keep the same promise: look in a few places, never everywhere.

## Why a lookup is usually one step

The work of one lookup is: compute the hash, go to the bucket, compare a key or two. Computing the hash takes the
same time whether the map holds ten pairs or ten million, and going to bucket number 6 is as quick as reaching
element 6 of a `Vec`. So as long as the buckets stay short, a lookup takes about the same number of steps however big
the map is. A list's search grows with its length. [[efficiency]] gives these two kinds of cost names, O(1) and O(n),
and measures them.

Short buckets are not guaranteed. If every key landed in the same bucket, that bucket would be one long list, and
every lookup would search it from the start, as slowly as a `Vec`. Two things keep that from happening.

### A good hash function, with a secret

A good hash function spreads keys evenly over the buckets, so similar keys such as "tea" and "eat" get very
different hashes. Rust's `HashMap` uses one called **SipHash**, and it starts each map from a random number, called a
**seed**, picked when the program runs. You can ask for the hashes directly:

```rust
use std::hash::{BuildHasher, RandomState};

fn main() {
    let state = RandomState::new();
    for key in ["tea", "eat", "tea"] {
        println!("{key}: {}", state.hash_one(key));
    }
}
```

```console
$ cargo run
   Compiling real_hash v0.1.0 (/home/learner/lab/maps-and-sets/real_hash)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/real_hash`
tea: 7678489797585463543
eat: 1431038750307979182
tea: 7678489797585463543
$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/real_hash`
tea: 15672475955791364523
eat: 9056737437235473892
tea: 15672475955791364523
```

- `RandomState` is what every `HashMap` uses to make its hashes, with a new seed each time. `use` brings in two
  names here: `RandomState`, and `BuildHasher`, a **trait**, which is a promise a type keeps. `RandomState` keeps the
  `BuildHasher` promise, and naming the trait in a `use` line is what lets the program call its `hash_one` method.
  [[functions-as-values]] says more about traits.
- Within one run, "tea" gets the same hash both times, so the rule "same key, same hash" holds.
- "tea" and "eat" are far apart, unlike in the toy.
- The second run gives every key different numbers, because the seed changed.

That seed is why a `HashMap` prints in a different order on every run: the order of the pairs is the order of their
buckets, and the buckets depend on the seed. Rust does it on purpose, for safety. If the hash function were fixed,
someone who knew it could send a program thousands of keys chosen to land in one bucket, for instance as the field
names of a web form, and every lookup would crawl through one long list until the program was too slow to use. That
attack is called **hash flooding**. With a random seed, nobody outside the program knows which keys collide.

### Growing before it gets crowded

As a map fills up, its buckets get crowded and collisions become more common. So before that happens, a `HashMap`
makes a bigger array of buckets and moves every pair into it, each to the bucket its hash picks in the new size. That
move is called **rehashing**. A map's **capacity**, which `capacity()` gives, is how many pairs it can hold before it
next grows:

```rust
use std::collections::HashMap;

fn main() {
    let mut squares = HashMap::new();
    let mut room = squares.capacity();
    println!("{:>3} pairs: room for {room}", 0);
    for n in 1..=100 {
        squares.insert(n, n * n);
        if squares.capacity() != room {
            room = squares.capacity();
            println!("{n:>3} pairs: room for {room}");
        }
    }
}
```

```console
$ cargo run
   Compiling growing v0.1.0 (/home/learner/lab/maps-and-sets/growing)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.10s
     Running `target/debug/growing`
  0 pairs: room for 0
  1 pairs: room for 3
  4 pairs: room for 7
  8 pairs: room for 14
 15 pairs: room for 28
 29 pairs: room for 56
 57 pairs: room for 112
```

An empty map has room for nothing and uses no buckets. The first insert makes room for 3. The 4th pair does not fit,
so the map grows to room for 7 and rehashes, and so on: each time, the room roughly doubles. Over 100 inserts the room
changed only six times, so almost every insert was a single step.

This is a trade. A hash map always keeps some buckets empty, so that buckets stay short and lookups stay fast: the
map above, with room for 112 pairs, has 128 buckets, and it grows before the 113th pair rather than fill them all. It
spends memory to save time, a **space-time tradeoff**. For a phone book, that is a good deal. When memory is tight and
lookups are rare, a plain list can be the better choice, which is the subject of the lesson Choosing a collection.

## What a key needs

A key type has to keep two promises, both traits: `Hash`, "my value can be turned into a hash", and `Eq`, "two of my
values are either equal or not". Whole numbers, `char`, `bool`, `&str` and `String` keep both. Decimal numbers do
not keep `Eq`, because a decimal can be NaN, "not a number", which is not even equal to itself, so they cannot be
keys. The compiler says so, as you will see below.

## Check yourself

Read each program and work out what it prints before you pick an answer. Each uses the toy hash function above. The
byte numbers are: "a" 97, "b" 98, "c" 99, "e" 101.

```rust
let mut table: Vec<Vec<&str>> = vec![Vec::new(); 4];
for key in ["a", "c", "e", "ae"] {
    let b = toy_hash(key) % 4;
    table[b].push(key);
}
println!("{table:?}");
```

```quiz
id: predict-buckets
question: What does the program above print?
options:
  - text: "`[[], [\"a\", \"e\"], [\"ae\"], [\"c\"]]`"
    correct: true
  - text: "`[[\"a\"], [\"c\"], [\"e\"], [\"ae\"]]`"
    why: Keys do not go into buckets in turn. Each goes where its hash picks. "a" is 97, and 97 % 4 is 1.
  - text: "`[[], [\"a\", \"e\", \"ae\"], [], [\"c\"]]`"
    why: "\"ae\" adds up to 97 + 101 = 198, and 198 % 4 is 2."
explain: "97 % 4 = 1, 99 % 4 = 3, 101 % 4 = 1 and 198 % 4 = 2. \"a\" and \"e\" collide in bucket 1."
```

```rust
println!("{} {} {}", toy_hash("ab") % 10, toy_hash("ba") % 10, toy_hash("abc") % 10);
```

```quiz
id: predict-anagrams
question: What does the line above print?
options:
  - text: "`5 5 4`"
    correct: true
  - text: "`5 6 4`"
    why: "\"ab\" and \"ba\" have the same bytes, so the toy adds up to 195 for both."
  - text: "`195 195 294`"
    why: "The `% 10` keeps only the remainder: 195 % 10 is 5."
explain: "97 + 98 = 195 for both orders, so they always collide; 97 + 98 + 99 = 294, and 294 % 10 is 4."
```

```quiz
id: why-order-changes
question: Why does a Rust HashMap print its pairs in a different order on different runs?
options:
  - text: Its hash function starts from a random seed each run, so keys land in different buckets
    correct: true
  - text: It sorts the pairs by a random key
    why: It never sorts. The order is the order of the buckets, which depends on the hashes.
  - text: It forgets pairs and inserts them again in a new order
    why: Pairs only move when the map grows. Between runs, it is the seed that changes.
explain: The random seed protects programs from hash flooding, where someone sends keys chosen to all collide.
```

```quiz
id: why-one-step
question: Why does finding a key in a HashMap usually take about the same time whether it holds a hundred pairs or a million?
options:
  - text: The hash picks one bucket, and the map grows to keep buckets short, so only a key or two is compared
    correct: true
  - text: It searches all its pairs, but very quickly
    why: It never searches every pair. That is what a list does.
  - text: It keeps its keys sorted and jumps to the middle
    why: That is closer to how a BTreeMap finds a key. A HashMap does not keep keys in order.
explain: Computing a hash costs the same at any size, and going to bucket n is as quick as reaching element n of a Vec.
```

```quiz
id: worst-case
question: A hash function gives every key the same hash. What happens to lookups?
options:
  - text: Every key collides in one bucket, and a lookup searches it like a list
    correct: true
  - text: Nothing; the map grows and fixes it
    why: Growing gives more buckets, but every key still lands in the same one.
  - text: Every lookup returns the first key's value
    why: Keys are still compared, so answers stay right. Only the speed suffers.
explain: This is the worst case, and the reason a good hash function spreads keys out.
```

## Practice

```task
id: fix-toy-buckets
title: Keep every key inside the table
goal: |
  `~/lab/maps-and-sets/toy_buckets` puts five items into a toy hash table of six buckets, but it panics with
  "index out of bounds" before it prints anything. Fix the line that picks a bucket so that `cargo run` prints every
  bucket, with no warnings: `bucket 0: [("pens", 12), ("tape", 5)]`, `bucket 1: []`, `bucket 2: [("card", 40)]`,
  `bucket 3: [("glue", 7)]`, `bucket 4: [("ink", 3)]` and `bucket 5: []`, one per line.
hints:
  - "Read the panic: the index it names is a whole hash, far bigger than the number of buckets."
  - "The bucket is the remainder of the hash divided by the number of buckets: `toy_hash(key) % table.len()`."
folder: /home/learner/lab/maps-and-sets/toy_buckets
setup: |
  @include shared/hashing.sh
checks:
  - name: The program prints each bucket and its pairs
    run: sy-run /home/learner/lab/maps-and-sets/toy_buckets
    expect: |-
      bucket 0: [("pens", 12), ("tape", 5)]
      bucket 1: []
      bucket 2: [("card", 40)]
      bucket 3: [("glue", 7)]
      bucket 4: [("ink", 3)]
      bucket 5: []
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/maps-and-sets/toy_buckets
    expect: no warnings
solution: |
  cd /home/learner/lab/maps-and-sets/toy_buckets
  sed -i 's/        let b = toy_hash(key);/        let b = toy_hash(key) % table.len();/' src/main.rs
  cargo run
```

```task
id: toy-table
title: A hash table by hand
goal: |
  `~/lab/maps-and-sets/toy_table` is a library project with a toy hash table: a `Vec` of buckets, each bucket a
  `Vec` of `(String, u32)` pairs, as in the lesson. Replace the three `todo!(...)`s:

  - `bucket_for(key, buckets)` adds up the numbers of the key's bytes and returns the remainder after dividing by
    `buckets`. `bucket_for("tea", 8)` is 2.
  - `find(table, key)` returns `Some` with the key's value, or `None`. It looks **only** in the bucket `bucket_for`
    picks for the key, with `table.len()` buckets: a pair sitting in another bucket is not found, just as in a real
    hash map.
  - `put(table, key, value)` puts the pair into the key's bucket. If the key is already there, it changes that pair's
    value instead, so a key is never in the table twice.
hints:
  - "`bucket_for` is the toy hash from the lesson with `% buckets` at the end."
  - "In `find`, `for (k, v) in &table[bucket_for(key, table.len())]` walks one bucket. `k` is a `&String`, and `k == key` compares it with the `&str` key. Return `Some(*v)` on a match, and `None` after the loop."
  - "In `put`, find the bucket number first, then `for pair in &mut table[b]` lets you change a pair: `if pair.0 == key { pair.1 = value; return; }`. After the loop, `table[b].push((key.to_string(), value));`."
folder: /home/learner/lab/maps-and-sets/toy_table
setup: |
  @include shared/hashing.sh
checks:
  - name: bucket_for adds up the bytes and takes the remainder
    run: |
      sy-test /home/learner/lab/maps-and-sets/toy_table <<'RS'
      use toy_table::bucket_for;
      #[test]
      fn buckets() {
          assert_eq!(bucket_for("tea", 8), 2);
          assert_eq!(bucket_for("eat", 8), 2);
          assert_eq!(bucket_for("bread", 8), 6);
          assert_eq!(bucket_for("bread", 1), 0);
          assert_eq!(bucket_for("", 5), 0);
          assert_eq!(bucket_for("zzzzzzzzzz", 7), 1220 % 7);
      }
      RS
    expect: ok
  - name: find finds a key in its bucket, past a collision, and nothing else
    run: |
      sy-test /home/learner/lab/maps-and-sets/toy_table <<'RS'
      use toy_table::find;
      #[test]
      fn finds() {
          let mut t: Vec<Vec<(String, u32)>> = vec![Vec::new(); 8];
          t[2].push((String::from("tea"), 400));
          t[2].push((String::from("eat"), 5));
          t[6].push((String::from("bread"), 250));
          assert_eq!(find(&t, "tea"), Some(400));
          assert_eq!(find(&t, "eat"), Some(5));
          assert_eq!(find(&t, "bread"), Some(250));
          assert_eq!(find(&t, "jam"), None);
      }
      #[test]
      fn looks_in_one_bucket_only() {
          // "milk" belongs in bucket 5, so a pair left in bucket 0 must not be found
          let mut t: Vec<Vec<(String, u32)>> = vec![Vec::new(); 8];
          t[0].push((String::from("milk"), 120));
          assert_eq!(find(&t, "milk"), None);
      }
      RS
    expect: ok
  - name: put adds a pair to the right bucket, and replaces the value of a key that is there
    run: |
      sy-test /home/learner/lab/maps-and-sets/toy_table <<'RS'
      use toy_table::put;
      #[test]
      fn puts() {
          let mut t: Vec<Vec<(String, u32)>> = vec![Vec::new(); 8];
          put(&mut t, "tea", 400);
          put(&mut t, "eat", 5);
          put(&mut t, "jam", 180);
          assert_eq!(t[2], vec![(String::from("tea"), 400), (String::from("eat"), 5)]);
          assert_eq!(t[0], vec![(String::from("jam"), 180)]);
          put(&mut t, "tea", 450);
          assert_eq!(t[2], vec![(String::from("tea"), 450), (String::from("eat"), 5)]);
          let mut pairs = 0;
          for bucket in &t {
              pairs += bucket.len();
          }
          assert_eq!(pairs, 3);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/maps-and-sets/toy_table
    expect: no warnings
solution: |
  cd /home/learner/lab/maps-and-sets/toy_table
  cat > src/lib.rs <<'RS'
  // A toy hash table: a Vec of buckets, each bucket a Vec of (key, value) pairs.

  // Which bucket `key` belongs in: add up the numbers of its bytes, divide by the number of
  // buckets, and take the remainder.
  pub fn bucket_for(key: &str, buckets: usize) -> usize {
      let mut sum = 0;
      for b in key.bytes() {
          sum += b as usize;
      }
      sum % buckets
  }

  // The value for `key`, looking only in the bucket that bucket_for picks, or None.
  pub fn find(table: &Vec<Vec<(String, u32)>>, key: &str) -> Option<u32> {
      for (k, v) in &table[bucket_for(key, table.len())] {
          if k == key {
              return Some(*v);
          }
      }
      None
  }

  // Puts the pair into the key's bucket. A key that is already there gets the new value, so
  // a key is never in the table twice.
  pub fn put(table: &mut Vec<Vec<(String, u32)>>, key: &str, value: u32) {
      let b = bucket_for(key, table.len());
      for pair in &mut table[b] {
          if pair.0 == key {
              pair.1 = value;
              return;
          }
      }
      table[b].push((key.to_string(), value));
  }
  RS
```

```mistakes
- **Using the whole hash as the bucket number.** `let b = toy_hash(key);` builds, then panics with
  `index out of bounds: the len is 8 but the index is 510`. A hash can be any size; `% table.len()` turns it into a
  bucket number that exists.
- **A decimal number as a `HashMap` key.** `rooms.insert(21.5, "kitchen");` gives
  ``error[E0277]: the trait bound `{float}: Eq` is not satisfied``, and a second error for `Hash`. Decimals keep
  neither promise. Use a whole number, such as tenths of a degree.
- **Trusting a HashMap's order.** The order comes from the buckets, which come from a random seed, so it changes
  between runs. Never write a program, or a test, whose answer depends on it.
- **A hash function that gives the same key different hashes.** Then a lookup goes to the wrong bucket and misses a
  key that is there. A hash function must give the same hash for the same key, every time, within one run.
```

## Words from this lesson

- **hash table**: another name for a hash map.
- **bucket**: one numbered slot of a hash table, where the pairs whose keys hash to it are kept.
- **hash function**: a function that turns a key into a number, always the same number for the same key.
- **hash**: the number a hash function gives for a key.
- **collision**: two different keys landing in the same bucket.
- **chaining**: dealing with collisions by keeping a small list of pairs in each bucket.
- **open addressing**: dealing with collisions by trying other slots, in a fixed order called **probing**; Rust's
  `HashMap` does this.
- **SipHash**: the hash function Rust's `HashMap` uses.
- **seed**: a random number a hash function starts from; Rust picks a new one each run.
- **hash flooding**: an attack that sends keys chosen to collide, to make a program slow.
- **rehashing**: moving every pair into a bigger array of buckets when a map grows.
- **capacity**: how many pairs a map can hold before it next grows.
- **space-time tradeoff**: using more memory to make a program faster, or the other way round.
- **`Hash` and `Eq`**: the two promises (traits) a key type must keep: it can be hashed, and it can be compared for
  equality.
