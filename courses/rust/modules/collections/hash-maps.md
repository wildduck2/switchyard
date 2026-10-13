---
id: hash-maps
title: Hash maps
summary: "A `HashMap` stores values by key instead of by position. Bring it into scope, insert pairs, and read them back with `get` or by indexing. Its pairs come out in no particular order, and the map owns the keys and values you insert. Then `insert` over a key, `get_mut`, and the entry API for counting and grouping. Last, how a map finds a key: it hashes the key to pick a bucket, with a seed that changes every run, and doubles its buckets as it fills."
minutes: 40
objectives:
  - Bring `HashMap` into scope, insert pairs, and read them back with `get`, `contains_key` and indexing, and know when indexing panics
  - Walk a map's pairs, keys and values, and sort them when the order matters, since a map's order is arbitrary
  - Know that a map owns the `String`s inserted into it, and that a map of references can't outlive what they point to
  - Replace, change and remove values with `insert`, `get_mut`, `remove` and `retain`, and count and group with `entry`, `or_insert`, `or_default` and `and_modify`
  - Explain how a map finds a key with its hash, why its order changes from run to run, and how its capacity grows
sources:
  - title: The Rust Programming Language, 8.3 Storing Keys with Associated Values in Hash Maps
    url: https://doc.rust-lang.org/book/ch08-03-hash-maps.html
  - title: The standard library, HashMap
    url: https://doc.rust-lang.org/std/collections/struct.HashMap.html
  - title: The standard library, the hash_map Entry enum
    url: https://doc.rust-lang.org/std/collections/hash_map/enum.Entry.html
resources:
  - title: Rust by Example, HashMap
    url: https://doc.rust-lang.org/rust-by-example/std/hash.html
    kind: guide
    note: "A phone book in one commented program: insert numbers, look one up, insert over a key, remove one and call the rest."
  - title: hashbrown
    url: https://github.com/rust-lang/hashbrown
    kind: reference
    note: "The SwissTable map that std's `HashMap` has used since Rust 1.36. Its README lists what that design brings, such as one byte of overhead per entry and SIMD lookups, and links to talks on how it works."
---

## A map from keys to values

A vector finds a value by its position. A `HashMap<K, V>` finds a value by a key of type `K`: a team's name to its score, a word to how many times it appears. A new package, `maps`, in `~/lab`:

```console runnable
$ cargo new maps
    Creating binary (application) `maps` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
fn main() {
    let mut scores = HashMap::new();
    scores.insert(String::from("Blue"), 10);
}
$ cargo build -q
error[E0433]: cannot find type `HashMap` in this scope
 --> src/main.rs:2:22
  |
2 |     let mut scores = HashMap::new();
  |                      ^^^^^^^ use of undeclared type `HashMap`
  |
help: consider importing this struct
  |
1 + use std::collections::HashMap;
  |

For more information about this error, try `rustc --explain E0433`.
error: could not compile `maps` (bin "maps") due to 1 previous error
```

- [E0433](https://doc.rust-lang.org/error_codes/E0433.html): `cannot find type HashMap in this scope`. `Vec` and `String` are in the prelude, which every program gets; `HashMap` is not. The Book: "Of our three common collections, this one is the least often used, so it’s not included in the features brought into scope automatically in the prelude. Hash maps also have less support from the standard library; there’s no built-in macro to construct them, for example."
- The help gives the line to add: `use std::collections::HashMap;`. It lives in `std::collections`, with the other collections of the next lesson.

With the `use` at the top:

```console runnable
$ cat src/main.rs
use std::collections::HashMap;

fn main() {
    let mut scores = HashMap::new();
    scores.insert(String::from("Blue"), 10);
    scores.insert(String::from("Yellow"), 50);
    println!("{} teams: {scores:?}", scores.len());
    let team_name = String::from("Blue");
    let score = scores.get(&team_name).copied().unwrap_or(0);
    println!("Blue: {score}");
    println!("{:?} {:?}", scores.get("Red"), scores.get("Yellow"));
    println!("{}", scores.contains_key("Red"));
}
$ cargo run -q
2 teams: {"Yellow": 50, "Blue": 10}
Blue: 10
None Some(50)
false
```

- `HashMap::new()` makes an empty map. Nothing in the code names its types: the first `insert` has a `String` key and an `i32` value, so it is a `HashMap<String, i32>`. Like a vector's elements, the keys all have one type, and the values all have one type. The Book: "All of the keys must have the same type, and all of the values must have the same type."
- `insert(key, value)` adds a pair, and `len()` counts the pairs: 2.
- `{:?}` prints a map in braces, each key with a colon and its value: `{"Yellow": 50, "Blue": 10}`. Yellow went in second and came out first. A map keeps no order, as the next sections show.
- `get(&team_name)` looks up a key. The Book: "The get method returns an Option<&V>; if there’s no value for that key in the hash map, get will return None." `copied()` turns the `Option<&i32>` into an `Option<i32>`, a copy of the score, and `unwrap_or(0)` gives 0 for a team that isn't there. Blue's score is 10.
- `get("Red")` passes a `&str`, where the keys are `String`s. The std docs: "The key may be any borrowed form of the map’s key type". A map with `String` keys can be searched with a `&str`, so a lookup doesn't have to build a `String`. There is no Red: `None`. Yellow's value is `Some(50)`, a reference to the 50 inside the map; `{:?}` prints the value behind it.
- `contains_key("Red")` only answers whether the key is there: `false`.

## Indexing a map

```console runnable
$ cat src/main.rs
use std::collections::HashMap;

fn main() {
    let mut scores = HashMap::new();
    scores.insert("Blue", 10);
    println!("{}", scores["Blue"]);
    println!("{}", scores["Red"]);
}
$ cargo run -q
10

thread 'main' (1196) panicked at src/main.rs:7:26:
no entry found for key
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `scores["Blue"]` reads the value for a key, like indexing a vector reads the value at a position: 10.
- For a key that isn't there, it panics with `no entry found for key`, at `src/main.rs:7:26`: line 7, column 26, where `["Red"]` starts. The std docs: "Panics if the key is not present in the HashMap." Index a map when the key can't be missing, and use `get` when it can.

Indexing reads a value, but it can't change one:

```console runnable
$ cat src/main.rs
use std::collections::HashMap;

fn main() {
    let mut scores = HashMap::new();
    scores.insert("Blue", 10);
    scores["Blue"] += 5;
    println!("{scores:?}");
}
$ cargo build -q
error[E0594]: cannot assign to data in an index of `HashMap<&str, i32>`
 --> src/main.rs:6:5
  |
6 |     scores["Blue"] += 5;
  |     ^^^^^^^^^^^^^^^^^^^ cannot assign
  |
  = help: trait `IndexMut` is required to modify indexed content, but it is not implemented for `HashMap<&str, i32>`
  = help: to modify a `HashMap<&str, i32>`, use `.get_mut()`, `.insert()` or the entry API

For more information about this error, try `rustc --explain E0594`.
error: could not compile `maps` (bin "maps") due to 1 previous error
```

- [E0594](https://doc.rust-lang.org/error_codes/E0594.html): `cannot assign to data in an index of HashMap<&str, i32>`. Changing a value through `[]` needs the trait `IndexMut`, and a map doesn't implement it: an assignment to a missing key would have nothing to change.
- The second help lists the ways to change a map: `.get_mut()`, `.insert()` and the entry API. The rest of this lesson covers all three.
- The keys are `&str` this time, string literals, so the type is `HashMap<&str, i32>`.

`get_mut` is `get` with a mutable reference:

```console runnable
$ cat src/main.rs
use std::collections::HashMap;

fn main() {
    let mut scores = HashMap::from([("Blue", 10)]);
    if let Some(score) = scores.get_mut("Blue") {
        *score += 5;
    }
    println!("{:?}", scores.get_mut("Red"));
    println!("{scores:?}");
}
$ cargo run -q
None
{"Blue": 15}
```

- `get_mut("Blue")` returns `Some(&mut i32)`, a mutable reference to Blue's value inside the map. `if let` takes it out of the `Some`, and `*score += 5` adds through it: the map holds 15.
- For a key that isn't there it returns `None`, and nothing changes. It never adds a key; `insert` and the entry API do.

## In no particular order

```console runnable
$ cat src/main.rs
use std::collections::HashMap;

fn main() {
    let mut scores = HashMap::new();
    for (team, score) in [("Blue", 10), ("Yellow", 50), ("Red", 30), ("Green", 20)] {
        scores.insert(team, score);
    }
    for (team, score) in &scores {
        println!("{team}: {score}");
    }
}
$ cargo run -q
Yellow: 50
Red: 30
Green: 20
Blue: 10
$ cargo run -q
Blue: 10
Yellow: 50
Red: 30
Green: 20
```

- `for (team, score) in &scores` walks the pairs through a reference to the map. Each pair is a tuple of a reference to the key and a reference to the value.
- The same program, run twice, prints the four pairs in two different orders: Yellow, Red, Green, Blue, then Blue, Yellow, Red, Green. Neither is the order they were inserted in, and neither is sorted. The Book: "This code will print each pair in an arbitrary order".
- The order changes from run to run for a reason the last section shows. When output has to come in an order, sort it.

## Keys, values and pairs

```console runnable
$ cat src/main.rs
use std::collections::HashMap;

fn main() {
    let mut scores = HashMap::from([("Blue", 10), ("Yellow", 50), ("Red", 30)]);
    let mut teams: Vec<&&str> = scores.keys().collect();
    teams.sort();
    println!("{teams:?}");
    let total: i32 = scores.values().sum();
    println!("total {total}");
    for score in scores.values_mut() {
        *score += 1;
    }
    let mut pairs: Vec<(&str, i32)> = scores.into_iter().collect();
    pairs.sort();
    println!("{pairs:?}");
}
$ cargo run -q
["Blue", "Red", "Yellow"]
total 90
[("Blue", 11), ("Red", 31), ("Yellow", 51)]
```

- `HashMap::from([...])` builds a map from an array of pairs. It is the nearest thing to a `vec!` for maps.
- `keys()` hands out a reference to each key, in arbitrary order. The keys are `&str`, so the references are `&&str`. Collected into a `Vec` and sorted: `["Blue", "Red", "Yellow"]`.
- `values()` hands out a reference to each value, and `sum` adds them up: 90.
- `values_mut()` hands out a mutable reference to each value, and `*score += 1` changes the values inside the map.
- `into_iter()` moves the pairs out of the map as `(&str, i32)` tuples, and uses the map up. Sorting tuples sorts them by their first field, the key: `[("Blue", 11), ("Red", 31), ("Yellow", 51)]`, each score one higher.

## The map owns what you insert

`insert` takes its key and value by value, as a function that takes a `String` does:

```console runnable
$ cat src/main.rs
use std::collections::HashMap;

fn main() {
    let field_name = String::from("Favorite color");
    let field_value = String::from("Blue");
    let mut map = HashMap::new();
    map.insert(field_name, field_value);
    println!("{field_name}");
}
$ cargo build -q
error[E0382]: borrow of moved value: `field_name`
 --> src/main.rs:8:16
  |
4 |     let field_name = String::from("Favorite color");
  |         ---------- move occurs because `field_name` has type `String`, which does not implement the `Copy` trait
...
7 |     map.insert(field_name, field_value);
  |                ---------- value moved here
8 |     println!("{field_name}");
  |                ^^^^^^^^^^ value borrowed here after move
  |
help: consider cloning the value if the performance cost is acceptable
  |
7 |     map.insert(field_name.clone(), field_value);
  |                          ++++++++

For more information about this error, try `rustc --explain E0382`.
error: could not compile `maps` (bin "maps") due to 1 previous error
```

- [E0382](https://doc.rust-lang.org/error_codes/E0382.html): `borrow of moved value: field_name`. Both `String`s moved into the map at `insert`, and `field_name` can't be used after. The Book: "For types that implement the Copy trait, like i32, the values are copied into the hash map. For owned values like String, the values will be moved and the hash map will be the owner of those values".
- The help inserts a clone, so the map owns a copy and `field_name` keeps its own. Printing `field_name` before the `insert` also works.
- When the map is dropped, it drops the keys and values it owns.

A map can hold references instead, such as a `HashMap<&str, usize>`. Nothing moves into it then, but the map borrows what its keys point to:

```console runnable
$ cat src/main.rs
use std::collections::HashMap;

fn main() {
    let mut lengths: HashMap<&str, usize> = HashMap::new();
    {
        let word = String::from("hello");
        lengths.insert(&word, word.len());
    }
    println!("{lengths:?}");
}
$ cargo build -q
error[E0597]: `word` does not live long enough
 --> src/main.rs:7:24
  |
6 |         let word = String::from("hello");
  |             ---- binding `word` declared here
7 |         lengths.insert(&word, word.len());
  |                        ^^^^^ borrowed value does not live long enough
8 |     }
  |     - `word` dropped here while still borrowed
9 |     println!("{lengths:?}");
  |                ------- borrow later used here

For more information about this error, try `rustc --explain E0597`.
error: could not compile `maps` (bin "maps") due to 1 previous error
```

- [E0597](https://doc.rust-lang.org/error_codes/E0597.html): `word does not live long enough`. The key `&word` points into `word`, which is dropped at the end of the inner block, while the map is still used after it, in the `println!`. The Book: "If we insert references to values into the hash map, the values won’t be moved into the hash map. The values that the references point to must be valid for at least as long as the hash map is valid."

A map that owns its keys has no such limit:

```console runnable
$ cat src/main.rs
use std::collections::HashMap;

fn main() {
    let mut lengths: HashMap<String, usize> = HashMap::new();
    {
        let word = String::from("hello");
        let len = word.len();
        lengths.insert(word, len);
    }
    println!("{lengths:?}");
}
$ cargo run -q
{"hello": 5}
```

- `lengths` is a `HashMap<String, usize>`, and `word` moves into it. The `String` lives as long as the map, wherever `word` was declared.
- `word.len()` runs before the `insert`: `lengths.insert(word, word.len())` would move `word` into the first argument and then call `len` on the moved value.

## Inserting over a key

A key is in a map at most once:

```console runnable
$ cat src/main.rs
use std::collections::HashMap;

fn main() {
    let mut scores = HashMap::new();
    println!("{:?}", scores.insert("Blue", 10));
    println!("{:?}", scores.insert("Blue", 25));
    println!("{scores:?}");
}
$ cargo run -q
None
Some(10)
{"Blue": 25}
```

- `insert` on a key that is already there replaces its value. The std docs: "If the map did not have this key present, None is returned. If the map did have this key present, the value is updated, and the old value is returned."
- The first `insert` returns `None`: Blue was new. The second returns `Some(10)`, the value it replaced, and Blue's value is 25.

## The entry API

To add to a value, or insert one only when the key is missing, a map has `entry`:

```console runnable
$ cat src/main.rs
use std::collections::HashMap;

fn main() {
    let mut scores = HashMap::new();
    scores.insert("Blue", 10);
    println!("{:?}", scores.entry("Blue"));
    println!("{:?}", scores.entry("Yellow"));
    scores.entry("Yellow").or_insert(50);
    scores.entry("Blue").or_insert(50);
    println!("Blue {} Yellow {}", scores["Blue"], scores["Yellow"]);
}
$ cargo run -q
Entry(OccupiedEntry { key: "Blue", value: 10, .. })
Entry(VacantEntry("Yellow"))
Blue 10 Yellow 50
```

- `entry("Blue")` looks the key up once and returns an `Entry`. The std docs: "Gets the given key’s corresponding entry in the map for in-place manipulation." `Entry` is an enum with two variants: `Occupied` when the key is there, with the key and its value, and `Vacant` when it isn't, with only the key.
- `{:?}` prints them. Blue's entry is `Entry(OccupiedEntry { key: "Blue", value: 10, .. })`, and Yellow's is `Entry(VacantEntry("Yellow"))`.
- `or_insert(50)` inserts 50 into a vacant entry and leaves an occupied one alone: Yellow gets 50, and Blue keeps 10.
- `entry` takes the key itself, `key: K` in its signature, where `get` takes a reference. With `String` keys, `entry(word.to_string())` makes a `String` even when the word is already in the map.

### Counting

`or_insert` returns a mutable reference to the value, inserted or not. The Book: "The or_insert method on Entry is defined to return a mutable reference to the value for the corresponding Entry key if that key exists, and if not, it inserts the parameter as the new value for this key and returns a mutable reference to the new value." That counts words in two lines, as in the Book:

```console runnable
$ cat src/main.rs
use std::collections::HashMap;

fn main() {
    let text = "hello world wonderful world";
    let mut map = HashMap::new();
    for word in text.split_whitespace() {
        let count = map.entry(word).or_insert(0);
        *count += 1;
    }
    println!("{map:?}");
}
$ cargo run -q
{"hello": 1, "world": 2, "wonderful": 1}
```

- `split_whitespace` hands out the words. For each word, `or_insert(0)` inserts a count of 0 the first time the word comes up, and returns a `&mut` to its count. `*count += 1` adds one through that reference.
- `world` comes up twice: 2. The Book: "in order to assign to that value, we must first dereference count using the asterisk (*)."

Leave out the `*`:

```console runnable
$ cat src/main.rs
use std::collections::HashMap;

fn main() {
    let mut map = HashMap::new();
    for word in "a b a".split_whitespace() {
        let count = map.entry(word).or_insert(0);
        count += 1;
    }
    println!("{map:?}");
}
$ cargo build -q
error[E0368]: binary assignment operation `+=` cannot be applied to type `&mut {integer}`
 --> src/main.rs:7:9
  |
7 |         count += 1;
  |         -----^^^^^
  |         |
  |         cannot use `+=` on type `&mut {integer}`
  |
help: `+=` can be used on `{integer}` if you dereference the left-hand side
  |
7 |         *count += 1;
  |         +

For more information about this error, try `rustc --explain E0368`.
error: could not compile `maps` (bin "maps") due to 1 previous error
```

- [E0368](https://doc.rust-lang.org/error_codes/E0368.html): `+=` can't be applied to `&mut {integer}`. `count` is a reference, and `count += 1` would add 1 to the reference itself. The references lesson met the same error, and the help again adds the `*`.
- `{integer}` is an integer whose type isn't settled yet. Nothing else names it, so it ends up `i32`.

### More than inserting

```console runnable
$ cat src/main.rs
use std::collections::HashMap;

fn main() {
    let mut stock: HashMap<&str, u32> = HashMap::new();
    for fruit in ["apple", "pear", "apple"] {
        stock.entry(fruit).and_modify(|n| *n += 1).or_insert(1);
    }
    *stock.entry("fig").or_default() += 5;
    let mut sorted: Vec<(&str, u32)> = stock.into_iter().collect();
    sorted.sort();
    println!("{sorted:?}");
}
$ cargo run -q
[("apple", 2), ("fig", 5), ("pear", 1)]
```

- `and_modify(|n| *n += 1)` changes the value when the entry is occupied, and `or_insert(1)` inserts 1 when it's vacant. The std docs on `and_modify`: "Provides in-place mutable access to an occupied entry before any potential inserts into the map." The first apple is inserted as 1, the second adds 1: 2.
- `or_default()` inserts the value type's default value: 0 for a `u32`, an empty `Vec` for a `Vec`. The std docs: "Ensures a value is in the entry by inserting the default value if empty, and returns a mutable reference to the value in the entry." `*stock.entry("fig").or_default() += 5` adds 5 to a fig count that starts at 0.
- The pairs go into a `Vec` and are sorted, so they print in the same order every run.

### Grouping

A map of vectors groups values under a key:

```console runnable
$ cat src/main.rs
use std::collections::HashMap;

fn main() {
    let words = ["apple", "banana", "avocado", "cherry", "blueberry"];
    let mut by_letter: HashMap<char, Vec<&str>> = HashMap::new();
    for word in words {
        if let Some(first) = word.chars().next() {
            by_letter.entry(first).or_default().push(word);
        }
    }
    let mut letters: Vec<&char> = by_letter.keys().collect();
    letters.sort();
    for letter in letters {
        println!("{letter}: {:?}", by_letter[letter]);
    }
}
$ cargo run -q
a: ["apple", "avocado"]
b: ["banana", "blueberry"]
c: ["cherry"]
```

- `by_letter` is a `HashMap<char, Vec<&str>>`, each first letter to the words that start with it. `chars().next()` is a word's first letter, inside `Some`.
- `entry(first).or_default()` gives the letter's `Vec`, empty the first time the letter comes up, and `push` adds the word. One line does it, whether the letter is there yet or not.
- Each `Vec` keeps its words in the order they were pushed: `apple` before `avocado`. Only the letters come out of the map in arbitrary order, so they are sorted before printing.
- `by_letter[letter]` indexes the map with a reference to a key, `&char`, as `keys()` hands them out.

## Removing

```console runnable
$ cat src/main.rs
use std::collections::HashMap;

fn main() {
    let mut scores = HashMap::from([("Blue", 10), ("Yellow", 50), ("Red", 5)]);
    println!("{:?} {:?}", scores.remove("Blue"), scores.remove("Blue"));
    scores.retain(|_, score| *score >= 10);
    println!("{scores:?}");
}
$ cargo run -q
Some(10) None
{"Yellow": 50}
```

- `remove("Blue")` takes Blue's pair out and returns the value. The std docs: "Removes a key from the map, returning the value at the key if the key was previously in the map." The first call returns `Some(10)`, the second `None`: Blue is gone.
- `retain` keeps the pairs for which the closure returns `true`. The std docs: it removes "all pairs (k, v) for which f(&k, &mut v) returns false". The closure gets a reference to each key, ignored here with `_`, and a mutable reference to each value. Red, with 5, is removed.

## How a map finds a key

A map keeps its pairs in an array of buckets on the heap. To insert a key, it hashes it: a hash function turns the key into a `u64`, the hash, and the hash picks a bucket. To find the key again, it hashes it again and looks in that bucket. It doesn't search every pair, so a lookup takes about the same time in a map of ten pairs as in a map of a million. The std::collections docs give `get`, `insert` and `remove` on a `HashMap` an expected cost of O(1), and add: "It is theoretically possible, though very unlikely, for HashMap to experience significantly worse performance than the expected cost."

```diagram hash-buckets
Three keys going into a map with 8 buckets: each key's hash picks a bucket, and Red, whose bucket Blue has taken, goes on to the next free one. The hashes are made up.
```

- With 8 buckets, a key's bucket is its hash's low 3 bits, the hash `% 8`.
- Two keys can land on the same bucket, as Blue and Red do. Red goes on to the next free bucket, and a lookup for Red does the same: it checks bucket 5, compares the key there with `==`, finds Blue, and moves on to 6. The std docs: "A hash map implemented with quadratic probing and SIMD lookup." Quadratic probing is the order in which it tries other buckets. SIMD lookup checks a group of buckets at once; the hashbrown README: "SIMD lookups to scan multiple hash entries in parallel."
- That design comes from Google's: "The hash table implementation is a Rust port of Google’s SwissTable."
- A key's type must be hashable and comparable with `==`. The std docs: "It is required that the keys implement the Eq and Hash traits", and two equal keys must have equal hashes: "k1 == k2 -> hash(k1) == hash(k2)". Otherwise a lookup would check the wrong bucket. The lesson after next, Keys: hashing and ordering, implements both for types of your own.

### Hashing a key

A map's hasher can hash a value on its own:

```console runnable
$ cat src/main.rs
use std::hash::{BuildHasher, RandomState};

fn main() {
    let a = RandomState::new();
    let b = RandomState::new();
    println!("a apple  {:016x}", a.hash_one("apple"));
    println!("a apple  {:016x}", a.hash_one("apple"));
    println!("a apples {:016x}", a.hash_one("apples"));
    println!("b apple  {:016x}", b.hash_one("apple"));
    let h = a.hash_one("apple");
    println!("bucket of 8: {}", h % 8);
}
$ cargo run -q
a apple  b2b056086432a02e
a apple  b2b056086432a02e
a apples 52d2d0342cd42127
b apple  bc981399a39bcfab
bucket of 8: 6
$ cargo run -q
a apple  ffc3c4d1ecf006f3
a apple  ffc3c4d1ecf006f3
a apples c8c697930a09eb14
b apple  aea9305b8b372a9a
bucket of 8: 3
```

- `RandomState` is what a `HashMap` uses to hash its keys, unless it is given another hasher. `hash_one` hashes one value with it, as the map does with each key.
- With `a`, `apple` hashes to the same number twice: the map finds the key again. `apples`, one letter longer, hashes to an unrelated number.
- `b`, a second `RandomState`, hashes `apple` to another number. Each one starts from its own random seed. The std docs: "HashMap is randomly seeded: each HashMap instance uses a different seed".
- In a map hashing with `a`, with 8 buckets, `apple` would go into bucket 6. `% 8` depends only on the last hex digit: `e` is 14, and 14 `% 8` is 6.
- The second run prints new numbers for all four, and `apple` lands in bucket 3. Each run, the keys land in other buckets, and that is why a map's pairs come out in another order each run.
- The std docs on why: "By default, HashMap uses a hashing algorithm selected to provide resistance against HashDoS attacks. The algorithm is randomly seeded". With a fixed hash, someone who knew it could send a program keys that all land in one bucket, and every lookup would compare them one by one. With a random seed, they can't tell which keys collide.
- The algorithm: "The default hashing algorithm is currently SipHash 1-3, though this is subject to change at any point in the future." The same docs say faster algorithms exist, with less protection, and `with_hasher` makes a map use one.

### How a map grows

```console runnable
$ cat src/main.rs
use std::collections::HashMap;

fn main() {
    let mut map = HashMap::new();
    let mut cap = map.capacity();
    println!("len 0, capacity {cap}");
    for i in 0..60 {
        map.insert(i, i * i);
        if map.capacity() != cap {
            cap = map.capacity();
            println!("len {}, capacity {cap}", map.len());
        }
    }
    let ready: HashMap<i32, i32> = HashMap::with_capacity(100);
    println!("with_capacity(100): {}", ready.capacity());
}
$ cargo run -q
len 0, capacity 0
len 1, capacity 3
len 4, capacity 7
len 8, capacity 14
len 15, capacity 28
len 29, capacity 56
len 57, capacity 112
with_capacity(100): 112
```

- `HashMap::new()` allocates nothing: capacity 0. The std docs: "The hash map is initially created with a capacity of 0, so it will not allocate until it is first inserted into."
- `capacity()` is how many pairs fit before the map has to grow. The std docs: "This number is a lower bound; the HashMap<K, V> might be able to hold more, but is guaranteed to be able to hold at least this many."
- The first insert allocates 4 buckets, room for 3 pairs. A map never fills all its buckets: the fuller it is, the more keys land on taken buckets, and the further lookups probe. With up to 8 buckets it keeps one free, and with more it fills at most 7 in 8. So 8 buckets hold 7 pairs, 16 hold 14, 32 hold 28, 64 hold 56 and 128 hold 112.
- When the map is full, the next insert allocates twice the buckets, and moves every pair into the bucket its hash picks in the bigger array: at the 4th pair, the 8th, the 15th, the 29th and the 57th.
- `with_capacity(100)` allocates room for at least 100 pairs up front. The std docs: "The hash map will be able to hold at least capacity elements without reallocating." Here that is 128 buckets, room for 112.
- The docs promise only the lower bound. The exact numbers come from the current implementation, and may change.

## Check yourself

```quiz
id: index-missing-key
question: "`scores` is a `HashMap<&str, i32>` with no key `\"Red\"`. What does `scores[\"Red\"]` do?"
options:
  - text: "It panics with `no entry found for key`"
    correct: true
  - text: "It returns `None`"
    why: "That is `get`, which returns an `Option`. Indexing returns the value itself, so a missing key has nothing to return."
  - text: "It returns 0"
    why: "A map has no default value for missing keys. `get(\"Red\").copied().unwrap_or(0)` gives 0."
  - text: "It doesn't compile"
    why: "It compiles. Whether the key is there is only known when the program runs."
explain: "Index a map when the key can't be missing, and use `get` when it can."
```

```quiz
id: map-order
question: "A program inserts the keys A, B and C into a `HashMap`, then prints the map with `{:?}`. In what order are the keys printed?"
options:
  - text: "In an arbitrary order, which can change from one run to the next"
    correct: true
  - text: "A, B, C: the order they were inserted in"
    why: "A map doesn't remember the order of its inserts. Each key's bucket depends on its hash."
  - text: "Sorted by key"
    why: "A `HashMap` doesn't sort. Collect the pairs into a `Vec` and sort it, or use the `BTreeMap` of the next lesson."
explain: "The hasher is seeded at random, so the keys land in other buckets, and come out in another order, each run."
```

```quiz
id: insert-moves
question: "`name` is a `String`. After `map.insert(name, 1);`, why can't the program print `name`?"
options:
  - text: "`insert` moved `name` into the map, which owns it now"
    correct: true
  - text: "`insert` borrows `name` mutably until the map is dropped"
    why: "`insert` takes its key by value, not by reference: the `String` moves."
  - text: "The map copies `name`, and the copy can't be printed"
    why: "A `String` isn't `Copy`. Only `Copy` values like an `i32` are copied into the map."
explain: "Insert `name.clone()` to keep `name`, or print it before the `insert`."
```

```quiz
id: insert-returns
question: "`m` holds the pair `\"a\": 1`. What does `m.insert(\"a\", 2)` return, and what does `m[\"a\"]` read after it?"
options:
  - text: "`Some(1)`, and then 2"
    correct: true
  - text: "`None`, and then 1"
    why: "That would be `m.entry(\"a\").or_insert(2)`, which leaves an existing value alone. `insert` replaces it."
  - text: "`Some(2)`, and then 2"
    why: "`insert` returns the value it replaced, 1, not the one it inserted."
explain: "A key is in a map at most once. `insert` returns `None` for a new key and `Some` with the old value for an existing one."
```

```quiz
id: or-insert-existing
question: "`m` holds the pair `\"a\": 1`. What does `m[\"a\"]` read after `*m.entry(\"a\").or_insert(5) += 1;`?"
options:
  - text: "2"
    correct: true
  - text: "6"
    why: "`or_insert` inserts 5 only into a vacant entry. `\"a\"` is there, so its value stays 1 before the `+= 1`."
  - text: "5"
    why: "`or_insert` doesn't replace an existing value, and the `+= 1` adds to it."
explain: "`or_insert` returns a mutable reference to the value that is there, or to the one it inserted."
```

```quiz
id: count-deref
question: "Why does the word count write `*count += 1` after `let count = map.entry(word).or_insert(0);`?"
options:
  - text: "`count` is a mutable reference to the value in the map, and `*` reaches the value"
    correct: true
  - text: "`*` inserts the count into the map"
    why: "`or_insert` already inserted it. `*` only follows the reference."
  - text: "`count` is a copy of the value, and `*` writes it back"
    why: "`or_insert` returns `&mut V`, not a copy. `count += 1` without the `*` is E0368."
explain: "The change goes straight into the map, through the reference."
```

```quiz
id: same-map-same-order
question: "A program walks the same `HashMap` twice, changing nothing in between. Do the two walks give the same order?"
options:
  - text: "Yes: the order comes from the buckets the keys are in, and they didn't move"
    correct: true
  - text: "No: a map shuffles its pairs on every walk"
    why: "A walk goes through the buckets in order. Only the seed, and so the buckets, differ between runs and between maps."
  - text: "Only if the map has fewer than 8 pairs"
    why: "The size doesn't matter. An insert that makes the map grow moves the pairs, though."
explain: "The order is arbitrary, not random on each walk. Sort the pairs when the order matters."
```

```command
id: explain-e0368
question: Print rustc's full explanation of E0368, the error for `+=` on a type that doesn't support it, such as a `&mut` to a count.
accept: [rustc --explain E0368]
pattern: '^rustc --explain E0368$'
placeholder: rustc …
```

## Practice

```task
id: count-the-votes
title: Count the votes
goal: |
  `~/lab/crates/votes` is a library with one function left as `todo!()`: `tally` counts the votes for each name on a list of ballots. A name counts the same in any case and with spaces around it, so `" Ana"` and `"ANA"` are two votes for `"ana"`. A blank ballot doesn't count.
hints:
  - "`ballot.trim().to_lowercase()` is the name a ballot votes for, as a `String`."
  - "Skip the name when it `is_empty()`. Otherwise `*votes.entry(name).or_insert(0) += 1` counts it."
folder: /home/learner/lab/crates/votes
setup: |
  @include shared/hash-maps.sh
checks:
  - name: tally passes the tests
    run: |
      sy-test /home/learner/lab/crates/votes <<'RS'
      use std::collections::HashMap;
      use votes::tally;

      #[test]
      fn counts_each_name() {
          let expected = HashMap::from([(String::from("ana"), 2), (String::from("bo"), 1)]);
          assert_eq!(tally(&["ana", "bo", "ana"]), expected);
      }

      #[test]
      fn case_and_spaces_dont_matter() {
          let expected = HashMap::from([(String::from("ana"), 3), (String::from("zoë"), 2)]);
          assert_eq!(tally(&[" Ana", "ANA ", "ana", "Zoë", "ZOË"]), expected);
      }

      #[test]
      fn blank_ballots_dont_count() {
          assert_eq!(tally(&["", "  "]), HashMap::new());
          let expected = HashMap::from([(String::from("bo"), 1)]);
          assert_eq!(tally(&["", "bo", "\t"]), expected);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/votes
    expect: ok
solution: |
  cd /home/learner/lab/crates/votes
  cat > src/lib.rs <<'RS'
  use std::collections::HashMap;

  /// The votes for each name in `ballots`. A name counts the same in any case and with spaces
  /// around it, so " Ana" and "ANA" are two votes for "ana", and a blank ballot doesn't count.
  pub fn tally(ballots: &[&str]) -> HashMap<String, u32> {
      let mut votes = HashMap::new();
      for ballot in ballots {
          let name = ballot.trim().to_lowercase();
          if !name.is_empty() {
              *votes.entry(name).or_insert(0) += 1;
          }
      }
      votes
  }
  RS
  cargo build
```

```task
id: sort-the-teams
title: Sort the teams
goal: |
  `~/lab/crates/staff` is a library with one function left as `todo!()`: `teams` takes a list of people, each a name and a team, and returns each team with its members. The members stay in the order they appear on the list, and the teams come sorted by name: `[("ana", "web"), ("bo", "ops"), ("cy", "web")]` gives `[("ops", ["bo"]), ("web", ["ana", "cy"])]`.
hints:
  - "Group into a `HashMap<String, Vec<String>>`: `entry(team.to_string()).or_default().push(name.to_string())`."
  - "A map's pairs come out in arbitrary order. Collect them into a `Vec` with `into_iter().collect()`, and `sort` it."
folder: /home/learner/lab/crates/staff
setup: |
  @include shared/hash-maps.sh
checks:
  - name: teams passes the tests
    run: |
      sy-test /home/learner/lab/crates/staff <<'RS'
      use staff::teams;

      #[test]
      fn members_stay_in_order() {
          let people = [("ana", "web"), ("bo", "ops"), ("cy", "web")];
          let expected = vec![
              (String::from("ops"), vec![String::from("bo")]),
              (String::from("web"), vec![String::from("ana"), String::from("cy")]),
          ];
          assert_eq!(teams(&people), expected);
      }

      #[test]
      fn the_teams_come_sorted_every_time() {
          let people = [("ana", "web"), ("bo", "ops"), ("cy", "db"), ("di", "qa"), ("ed", "ux")];
          for _ in 0..20 {
              let names: Vec<String> = teams(&people).into_iter().map(|(team, _)| team).collect();
              assert_eq!(names, ["db", "ops", "qa", "ux", "web"]);
          }
      }

      #[test]
      fn nobody_makes_no_teams() {
          assert!(teams(&[]).is_empty());
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/staff
    expect: ok
solution: |
  cd /home/learner/lab/crates/staff
  cat > src/lib.rs <<'RS'
  use std::collections::HashMap;

  /// Each team in `people`, a list of (name, team) pairs, with its members in the order they
  /// appear, the teams sorted by name: [("ana", "web"), ("bo", "ops"), ("cy", "web")] gives
  /// [("ops", ["bo"]), ("web", ["ana", "cy"])].
  pub fn teams(people: &[(&str, &str)]) -> Vec<(String, Vec<String>)> {
      let mut by_team: HashMap<String, Vec<String>> = HashMap::new();
      for (name, team) in people {
          by_team
              .entry(team.to_string())
              .or_default()
              .push(name.to_string());
      }
      let mut teams: Vec<(String, Vec<String>)> = by_team.into_iter().collect();
      teams.sort();
      teams
  }
  RS
  cargo build
```

```task
id: add-the-deliveries
title: Add the deliveries
goal: |
  `~/lab/crates/stock` is a library whose `restock` function adds deliveries to a stock count: each delivery is a fruit and how many came. It compiles, but its tests fail: each delivery replaces the fruit's count instead of adding to it. Make each delivery add to the fruit's count, starting from 0 for a fruit that isn't in stock yet.
hints:
  - "`insert` replaces the value of a key that is already in the map."
  - "`*stock.entry(fruit.to_string()).or_insert(0) += count;` adds to the count that is there, or to a new 0."
folder: /home/learner/lab/crates/stock
setup: |
  @include shared/hash-maps.sh
checks:
  - name: restock passes the tests
    run: |
      sy-test /home/learner/lab/crates/stock <<'RS'
      use std::collections::HashMap;
      use stock::restock;

      #[test]
      fn deliveries_add_up() {
          let mut stock = HashMap::new();
          restock(&mut stock, &[("apples", 5), ("pears", 3), ("apples", 7)]);
          assert_eq!(stock["apples"], 12);
          assert_eq!(stock["pears"], 3);
          assert_eq!(stock.len(), 2);
      }

      #[test]
      fn what_was_in_stock_stays() {
          let mut stock = HashMap::from([(String::from("figs"), 4), (String::from("pears"), 1)]);
          restock(&mut stock, &[("pears", 2)]);
          assert_eq!(stock["figs"], 4);
          assert_eq!(stock["pears"], 3);
      }

      #[test]
      fn no_deliveries_change_nothing() {
          let mut stock = HashMap::from([(String::from("figs"), 4)]);
          restock(&mut stock, &[]);
          assert_eq!(stock, HashMap::from([(String::from("figs"), 4)]));
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/stock
    expect: ok
solution: |
  cd /home/learner/lab/crates/stock
  sed -i 's/stock.insert(fruit.to_string(), \*count);/*stock.entry(fruit.to_string()).or_insert(0) += count;/' src/lib.rs
  cargo build
```
