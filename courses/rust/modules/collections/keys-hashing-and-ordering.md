---
id: keys-hashing-and-ordering
title: "Keys: hashing and ordering"
summary: "A `HashMap` finds a key by its hash and then checks it with `==`, and a `BTreeMap` finds it with `cmp`. So a key's type needs those traits, and they have to agree: equal keys must hash the same, and `cmp` must say `Equal` exactly when `==` says `true`. Derived impls agree on their own. This lesson writes them by hand, for keys that ignore case and for orders of your own, and shows what a map does when they disagree."
minutes: 40
objectives:
  - Read the bounds a map puts on its keys, `Eq` and `Hash` for a `HashMap` and `Ord` for a `BTreeMap`, and derive them
  - Explain why `f64` can't be a key, and key a map by a whole number instead
  - Write `PartialEq`, `Eq` and `Hash` by hand so that equal keys hash the same
  - Write `Ord` and `PartialOrd` by hand for an order of your own that agrees with `==`
  - See what a `HashSet` and a `BTreeSet` do when the traits disagree, and the Clippy lints that catch a derive mixed with a hand-written impl
sources:
  - title: The standard library, std::hash::Hash
    url: https://doc.rust-lang.org/std/hash/trait.Hash.html
  - title: The standard library, std::cmp::Eq
    url: https://doc.rust-lang.org/std/cmp/trait.Eq.html
  - title: The standard library, std::cmp::Ord
    url: https://doc.rust-lang.org/std/cmp/trait.Ord.html
  - title: The standard library, HashMap
    url: https://doc.rust-lang.org/std/collections/struct.HashMap.html
  - title: The standard library, f64
    url: https://doc.rust-lang.org/std/primitive.f64.html
resources:
  - title: The standard library, std::borrow::Borrow
    url: https://doc.rust-lang.org/std/borrow/trait.Borrow.html
    kind: reference
    note: "Why a `HashMap<String, V>` can be searched with a `&str`, the rule a type keeps to allow that, and a case-insensitive string that must not."
  - title: Clippy's lint list, derived_hash_with_manual_eq
    url: https://rust-lang.github.io/rust-clippy/master/index.html#derived_hash_with_manual_eq
    kind: reference
    note: "The lint that stops a derived `Hash` next to a hand-written `PartialEq`, with the reason and an example. Search the list for `derive_ord_xor_partial_ord`, its twin for `Ord`."
  - title: ordered-float, OrderedFloat
    url: https://docs.rs/ordered-float/latest/ordered_float/struct.OrderedFloat.html
    kind: reference
    note: "A crate's wrapper that gives floats `Eq`, `Ord` and `Hash`. It makes other choices than `total_cmp`: every NaN equals every other NaN and sorts after all numbers, and -0.0 equals 0.0."
---

## What a key needs

A map looks keys up, so it needs a way to tell two keys apart. A new package, `keys`, in `~/lab`, with a struct as the key:

```console runnable
$ cargo new keys
    Creating binary (application) `keys` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::collections::HashMap;

struct Point {
    x: i32,
    y: i32,
}

fn main() {
    let mut names = HashMap::new();
    names.insert(Point { x: 0, y: 0 }, "origin");
    println!("{}", names.len());
}
$ cargo build -q
error[E0277]: the trait bound `Point: Eq` is not satisfied
    --> src/main.rs:10:11
     |
  10 |     names.insert(Point { x: 0, y: 0 }, "origin");
     |           ^^^^^^ -------------------- `Point` doesn't satisfy the trait bound
     |           |
     |           the trait `Eq` is not implemented for `Point`
     |
note: required by a bound in `HashMap::<K, V, S, A>::insert`
    --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/collections/hash/map.rs:891:8
     |
 891 |     K: Eq + Hash,
     |        ^^ required by this bound in `HashMap::<K, V, S, A>::insert`
...
1332 |     pub fn insert(&mut self, k: K, v: V) -> Option<V> {
     |            ------ required by a bound in this associated function
help: consider annotating `Point` with `#[derive(Eq)]`
     |
   3 + #[derive(Eq)]
   4 | struct Point {
     |

error[E0277]: the trait bound `Point: Hash` is not satisfied
    --> src/main.rs:10:11
     |
  10 |     names.insert(Point { x: 0, y: 0 }, "origin");
     |           ^^^^^^ -------------------- `Point` doesn't satisfy the trait bound
     |           |
     |           the trait `Hash` is not implemented for `Point`
     |
note: required by a bound in `HashMap::<K, V, S, A>::insert`
    --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/collections/hash/map.rs:891:13
     |
 891 |     K: Eq + Hash,
     |             ^^^^ required by this bound in `HashMap::<K, V, S, A>::insert`
...
1332 |     pub fn insert(&mut self, k: K, v: V) -> Option<V> {
     |            ------ required by a bound in this associated function
help: consider annotating `Point` with `#[derive(Hash)]`
     |
   3 + #[derive(Hash)]
   4 | struct Point {
     |

For more information about this error, try `rustc --explain E0277`.
error: could not compile `keys` (bin "keys") due to 2 previous errors
```

- `Point` has no traits, and `insert` fails twice with [E0277](https://doc.rust-lang.org/error_codes/E0277.html): "the trait bound `Point: Eq` is not satisfied", and the same for `Hash`.
- The notes show where the bound comes from: line 891 of std's `map.rs`, `K: Eq + Hash`. It is on the `impl` block that holds `insert` and the other methods that look keys up, such as `get`, `entry` and `remove`. The std docs: "It is required that the keys implement the Eq and Hash traits, although this can frequently be achieved by using #[derive(PartialEq, Eq, Hash)]."
- A `HashMap` uses both. `Hash` turns a key into a number that picks a bucket, and `==` checks that the key found there is the one asked for, since two keys can share a bucket. The hash maps lesson showed both steps.
- The help suggests `#[derive(Eq)]` and `#[derive(Hash)]`. `Eq` builds on `PartialEq`, so the derive needs three names.

The derives, with the ones a `BTreeMap` needs:

```console runnable
$ cat src/main.rs
use std::collections::{BTreeMap, HashMap};

#[derive(Debug, PartialEq, Eq, Hash, PartialOrd, Ord)]
struct Point {
    x: i32,
    y: i32,
}

fn main() {
    let mut names = HashMap::new();
    names.insert(Point { x: 0, y: 0 }, "origin");
    println!("{:?}", names.get(&Point { x: 0, y: 0 }));
    let mut sorted = BTreeMap::new();
    sorted.insert(Point { x: 1, y: -1 }, "b");
    sorted.insert(Point { x: 0, y: 5 }, "a");
    sorted.insert(Point { x: 1, y: -2 }, "c");
    println!("{sorted:?}");
}
$ cargo run -q
Some("origin")
{Point { x: 0, y: 5 }: "a", Point { x: 1, y: -2 }: "c", Point { x: 1, y: -1 }: "b"}
```

- With `PartialEq`, `Eq` and `Hash` derived, `Point` is a `HashMap` key. `get` with a new `Point` built from the same numbers finds `"origin"`: derived `==` compares the fields, and derived `Hash` hashes them, so equal points hash the same.
- A `BTreeMap` compares its keys instead of hashing them, so it needs `Ord`. The std docs: "keys must be of a type that implements the Ord trait, such that two keys can always be compared to determine their Ordering." `Ord` builds on `PartialOrd` and `Eq`, so the full list is six names, with `Debug`.
- The derived order compares the fields from top to bottom: `x` first, and `y` only when the `x`s are equal. So `(0, 5)` comes first, and `(1, -2)` before `(1, -1)`. The structs and methods module showed this order.
- A derive works only when every field has the trait. `i32` has all six, so `Point` can derive them.

## Floats are not keys

`f64` has `PartialEq` and `PartialOrd`, but not `Eq`, `Hash` or `Ord`:

```console runnable
$ cat src/main.rs
use std::collections::{BTreeMap, HashMap};

fn main() {
    let mut by_price: HashMap<f64, &str> = HashMap::new();
    by_price.insert(2.5, "tea");
    let mut sorted: BTreeMap<f64, &str> = BTreeMap::new();
    sorted.insert(2.5, "tea");
}
$ cargo build -q
error[E0599]: the method `insert` exists for struct `HashMap<f64, &str>`, but its trait bounds were not satisfied
 --> src/main.rs:5:14
  |
5 |     by_price.insert(2.5, "tea");
  |              ^^^^^^
  |
  = note: the following trait bounds were not satisfied:
          `f64: Eq`
          `f64: Hash`

error[E0277]: the trait bound `f64: Ord` is not satisfied
    --> src/main.rs:7:12
     |
   7 |     sorted.insert(2.5, "tea");
     |            ^^^^^^ --- `f64` doesn't satisfy the trait bound
     |            |
     |            the trait `Ord` is not implemented for `f64`
     |
     = help: the following other types implement trait `Ord`:
               i128
               i16
               i32
               i64
               i8
               isize
               u128
               u16
             and 4 others
note: required by a bound in `BTreeMap::<K, V, A>::insert`
    --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/alloc/src/collections/btree/map.rs:1047:12
     |
1045 |     pub fn insert(&mut self, key: K, value: V) -> Option<V>
     |            ------ required by a bound in this associated function
1046 |     where
1047 |         K: Ord,
     |            ^^^ required by this bound in `BTreeMap::<K, V, A>::insert`

Some errors have detailed explanations: E0277, E0599.
For more information about an error, try `rustc --explain E0277`.
error: could not compile `keys` (bin "keys") due to 2 previous errors
```

- The `HashMap` fails with [E0599](https://doc.rust-lang.org/error_codes/E0599.html): "the method `insert` exists for struct `HashMap<f64, &str>`, but its trait bounds were not satisfied", and the note lists them, `f64: Eq` and `f64: Hash`.
- The `BTreeMap` fails with E0277: "the trait bound `f64: Ord` is not satisfied", with a list of types that do have `Ord`.
- The same kind of mistake gets two codes, because the bounds sit in different places. `HashMap` puts `K: Eq + Hash` on the `impl` block that holds `insert`. When the key type is already known, here from the annotation, and isn't `Eq + Hash`, that block's methods don't exist for it, so the method call itself fails: E0599. `BTreeMap` puts `K: Ord` on `insert` itself, lines 1045 to 1047: the call finds the method, and then the bound fails: E0277. In the first example the key type was only worked out from `insert`'s argument, so that one was E0277 too.

Why `f64` has none of the three:

```console runnable
$ cat src/main.rs
fn main() {
    let nan = f64::NAN;
    println!("{} {}", nan == nan, 0.0 == -0.0);
    println!(
        "{:?} {:?}",
        nan.partial_cmp(&nan),
        1.0_f64.partial_cmp(&2.0)
    );
    println!("{:x} {:x}", 0.0_f64.to_bits(), (-0.0_f64).to_bits());
}
$ cargo run -q
false true
None Some(Less)
0 8000000000000000
```

- `nan == nan` is `false`. NaN, "not a number", is the `f64` for results such as `0.0 / 0.0`, and it is not equal to itself. `Eq` promises that every value is, "reflexive: a == a" in the std docs, which add: "Floating point types such as f32 and f64 implement only PartialEq but not Eq because NaN != NaN." A NaN key would go into a map and never be found again.
- `nan.partial_cmp(&nan)` is `None`: NaN has no place in the order. That is why `f64` has `PartialOrd`, whose `partial_cmp` returns an `Option`, and not `Ord`, whose `cmp` always returns an answer. The std docs call `Ord` the "Trait for types that form a total order."
- `0.0 == -0.0` is `true`, but their bits differ. `to_bits` returns an `f64`'s 64 bits as a `u64`: `0`, and `8000000000000000` in hex, the sign bit alone. A `Hash` that hashed the bits would give two equal values two hashes.

To key a map by a price, use a whole number of the smallest unit, cents:

```console runnable
$ cat src/main.rs
use std::collections::BTreeMap;

fn main() {
    let items = [("tea", 2.5), ("cake", 3.75), ("coffee", 2.5)];
    let mut by_price: BTreeMap<u64, Vec<&str>> = BTreeMap::new();
    for (name, price) in items {
        let cents = (price * 100.0_f64).round() as u64;
        by_price.entry(cents).or_default().push(name);
    }
    for (cents, names) in &by_price {
        println!("{}.{:02}: {names:?}", cents / 100, cents % 100);
    }
}
$ cargo run -q
2.50: ["tea", "coffee"]
3.75: ["cake"]
```

- `(price * 100.0_f64).round() as u64` turns `2.5` into `250`. `{:02}` pads the cents to two digits, so `250` prints as `2.50`.
- `BTreeMap<u64, Vec<&str>>` keeps the prices in order, and the two items at 2.50 share one entry, through `entry(..).or_default()` from the hash maps lesson.

The `round` is needed:

```console runnable
$ cat src/main.rs
fn main() {
    let price = 0.29_f64;
    println!("{}", price * 100.0);
    println!(
        "{} {}",
        (price * 100.0) as u64,
        (price * 100.0).round() as u64
    );
}
$ cargo run -q
28.999999999999996
28 29
```

- `0.29` has no exact `f64`: the nearest one is a hair below it, so `0.29 * 100.0` comes out as `28.999999999999996`.
- `as u64` cuts the fraction off and gives `28`, a cent short. `round` gives `29`.

To sort floats, no key is needed: `sort_by(|a, b| a.total_cmp(b))`, from Vec in depth, sorts `f64`s, NaNs included. The Practice wraps an `f64` in a struct whose traits all follow `total_cmp`, so that it can be a key.

## Equal keys, equal hashes

A tag that ignores case: `Rust`, `rust` and `RUST` are one tag. Derived `PartialEq` compares the strings exactly, so the impls are written by hand:

```console runnable
$ cat src/main.rs
use std::collections::HashSet;
use std::hash::{Hash, Hasher};

#[derive(Debug)]
struct Tag(String);

impl PartialEq for Tag {
    fn eq(&self, other: &Tag) -> bool {
        self.0.eq_ignore_ascii_case(&other.0)
    }
}

impl Eq for Tag {}

impl Hash for Tag {
    fn hash<H: Hasher>(&self, state: &mut H) {
        self.0.to_ascii_lowercase().hash(state);
    }
}

fn main() {
    let mut tags = HashSet::new();
    for name in ["Rust", "rust", "RUST"] {
        println!("{name}: {}", tags.insert(Tag(name.to_string())));
    }
    println!("{tags:?}");
    println!("{}", tags.contains(&Tag(String::from("rUsT"))));
}
$ cargo run -q
Rust: true
rust: false
RUST: false
{Tag("Rust")}
true
```

- `impl PartialEq for Tag` writes `eq`, the method `==` calls. `eq_ignore_ascii_case`, from String APIs, compares two strings with the case of ASCII letters ignored.
- `impl Eq for Tag {}` has an empty body: `Eq` has no methods. It is a promise that `==` is reflexive, which the compiler can't check. The std docs: "This property cannot be checked by the compiler, and therefore Eq is a trait without methods."
- `impl Hash for Tag` writes `hash`, which feeds a value's parts to a `Hasher`: the `state` that a map, or `hash_one`, passes in. `<H: Hasher>` makes `hash` generic: `H` stands for any type that implements `Hasher`, so one `hash` works with every hasher. Generics and traits, two modules on, covers this syntax. It hashes `to_ascii_lowercase()`, a lowercase copy of the string: the same thing `eq` compares, so equal tags hash the same.
- That is the rule, in the std docs: "When implementing both Hash and Eq, it is important that the following property holds: k1 == k2 -> hash(k1) == hash(k2)". And: "Thankfully, you won’t need to worry about upholding this property when deriving both Eq and Hash with #[derive(PartialEq, Eq, Hash)]."
- `insert` returns `true` for `Rust`, and `false` for `rust` and `RUST`: the set already holds an equal tag. It keeps the first spelling. The std docs, on `insert` when the value is already there: "the set is not modified: original value is not replaced, and the value passed as argument is dropped."
- `contains` finds `rUsT`, a spelling the set has never seen.
- The rule goes one way. Two different tags may share a hash, as any two keys in one bucket do. Equal tags must.
- What `hash` feeds the hasher should also tell different values apart. The std docs ask for it to be "prefix-free", and `str`'s own `Hash` adds a 0xFF byte at the end "so that the values ("ab", "c") and ("a", "bc") hash differently." Hashing a whole string, as here, gets that for free.

## When they disagree

The same `Tag`, with `Hash` derived instead:

```console runnable
$ cat src/main.rs
use std::collections::HashSet;
use std::hash::{BuildHasher, RandomState};

#[derive(Debug, Hash)]
struct Tag(String);

impl PartialEq for Tag {
    fn eq(&self, other: &Tag) -> bool {
        self.0.eq_ignore_ascii_case(&other.0)
    }
}

impl Eq for Tag {}

fn main() {
    let a = Tag(String::from("Rust"));
    let b = Tag(String::from("rust"));
    println!("a == b: {}", a == b);
    let state = RandomState::new();
    println!("{:016x} {:016x}", state.hash_one(&a), state.hash_one(&b));
    let mut tags = HashSet::new();
    tags.insert(a);
    tags.insert(b);
    println!("{tags:?}");
    println!("{}", tags.contains(&Tag(String::from("RUST"))));
}
$ cargo run -q
a == b: true
9316508efa9df473 9915fe5a94b75aba
{Tag("Rust"), Tag("rust")}
false
$ cargo clippy -q
error: you are deriving `Hash` but have implemented `PartialEq` explicitly
 --> src/main.rs:4:17
  |
4 | #[derive(Debug, Hash)]
  |                 ^^^^
  |
note: `PartialEq` implemented here
 --> src/main.rs:7:1
  |
7 | impl PartialEq for Tag {
  | ^^^^^^^^^^^^^^^^^^^^^^
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#derived_hash_with_manual_eq
  = note: `#[deny(clippy::derived_hash_with_manual_eq)]` on by default

error: could not compile `keys` (bin "keys") due to 1 previous error
```

- `a == b` is still `true`, but the derived `Hash` hashes the exact bytes, so `Rust` and `rust` hash to two unrelated numbers.
- The set keeps both. `rust`'s hash sends `insert` to another bucket, where it finds no `Rust` to compare with. And `contains` doesn't find `RUST`, though it is equal to both tags in the set.
- It doesn't always go this way. A lookup calls `==` on each key whose hash looks like a match, and once in a while an unrelated hash does, by chance: then `==` says `true`, and the set keeps one tag. The hashes change every run, and so can the result.
- The std docs call a broken rule a logic error: "The behavior resulting from either logic error is not specified, but will be encapsulated to the HashMap that observed the logic error and not result in undefined behavior. This could include panics, incorrect results, aborts, memory leaks, and non-termination."
- The compiler accepts the code. Clippy doesn't: "you are deriving `Hash` but have implemented `PartialEq` explicitly". The lint, `derived_hash_with_manual_eq`, is `deny` by default, an error rather than a warning.
- The same docs name the other way to break the rule: changing a key while it is in the map, so that its hash or `==` changes. A map hands its keys out only as `&K`, so ordinary code can't: "This is normally only possible through Cell, RefCell, global state, I/O, or unsafe code." `Cell` and `RefCell` come in a later module.

## Looking a key up by another type

A `HashMap<String, i32>` can be searched with a `&str`, as in the hash maps lesson. A `HashSet<Tag>` can't:

```console runnable
$ cat src/main.rs
use std::collections::HashSet;
use std::hash::{Hash, Hasher};

#[derive(Debug)]
struct Tag(String);

impl PartialEq for Tag {
    fn eq(&self, other: &Tag) -> bool {
        self.0.eq_ignore_ascii_case(&other.0)
    }
}

impl Eq for Tag {}

impl Hash for Tag {
    fn hash<H: Hasher>(&self, state: &mut H) {
        self.0.to_ascii_lowercase().hash(state);
    }
}

fn main() {
    let tags = HashSet::from([Tag(String::from("Rust"))]);
    println!("{}", tags.contains("rust"));
}
$ cargo build -q
error[E0308]: mismatched types
   --> src/main.rs:23:34
    |
 23 |     println!("{}", tags.contains("rust"));
    |                         -------- ^^^^^^ expected `&Tag`, found `&str`
    |                         |
    |                         arguments to this method are incorrect
    |
    = note: expected reference `&Tag`
               found reference `&'static str`
note: method defined here
   --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/collections/hash/set.rs:806:12
    |
806 |     pub fn contains<Q: ?Sized>(&self, value: &Q) -> bool
    |            ^^^^^^^^

For more information about this error, try `rustc --explain E0308`.
error: could not compile `keys` (bin "keys") due to 1 previous error
```

- [E0308](https://doc.rust-lang.org/error_codes/E0308.html), mismatched types: "expected `&Tag`, found `&str`". The note shows `contains<Q: ?Sized>(&self, value: &Q)`: it takes a reference to any type `Q` that the set's values can be borrowed as, through the `Borrow` trait. `String` can be borrowed as `str`. A `Tag` can only be borrowed as itself, which every type can, so `Q` is `Tag`.
- `Tag` must not be made borrowable as `str` either. A lookup by `&str` would hash `"rust"` with `str`'s `Hash`, which doesn't ignore case, and miss. The `Borrow` docs: "Eq, Ord and Hash must be equivalent for borrowed and owned values: x.borrow() == y.borrow() should give the same result as x == y." Their example is a case-insensitive string like `Tag`, which "must not, in fact, implement Borrow<str>."
- So a lookup builds a `Tag`: `tags.contains(&Tag(String::from("rust")))`.

## An order of your own

A `BTreeMap` and a `BTreeSet` use `cmp`. A list of names sorted by last name, then first name:

```console runnable
$ cat src/main.rs
use std::cmp::Ordering;
use std::collections::BTreeSet;

#[derive(Debug, PartialEq, Eq)]
struct Name {
    first: String,
    last: String,
}

impl Ord for Name {
    fn cmp(&self, other: &Name) -> Ordering {
        self.last
            .cmp(&other.last)
            .then(self.first.cmp(&other.first))
    }
}

impl PartialOrd for Name {
    fn partial_cmp(&self, other: &Name) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

fn name(first: &str, last: &str) -> Name {
    Name {
        first: first.to_string(),
        last: last.to_string(),
    }
}

fn main() {
    let people = BTreeSet::from([
        name("Grace", "Hopper"),
        name("Ada", "Lovelace"),
        name("Alan", "Turing"),
        name("Anne", "Hopper"),
    ]);
    for person in &people {
        println!("{}, {}", person.last, person.first);
    }
    println!("{:?}", name("Ada", "Lovelace").cmp(&name("Alan", "Turing")));
}
$ cargo run -q
Hopper, Anne
Hopper, Grace
Lovelace, Ada
Turing, Alan
Less
```

- `cmp` returns an `Ordering`: `Less`, `Equal` or `Greater`. `self.last.cmp(&other.last)` compares the last names, and `.then(...)` decides by the first names only when the last names are `Equal`. `then_with` does the same with a closure, which runs only when it is needed.
- `partial_cmp` returns `Some(self.cmp(other))`, so the two can't disagree. The std docs: implementations "must be consistent with the PartialOrd implementation", that is, "partial_cmp(a, b) == Some(cmp(a, b))."
- `PartialEq` and `Eq` are derived: two names are equal when both fields are, which is exactly when `cmp` says `Equal`.
- The set lists the two Hoppers first, `Anne` before `Grace`, then `Lovelace` and `Turing`. Lovelace against Turing is `Less`.
- A derive would do as well here: the derived order compares the fields from top to bottom, so declaring `last` above `first` gives this order. Hand-written `cmp` is for orders that the fields' own orders can't give, such as the highest score first.

The std docs' advice: "If you derive it, you should derive all four traits. If you implement it manually, you should manually implement all four traits, based on the implementation of Ord." Derived `PartialEq` can stay when it agrees with `cmp`, as it does for `Name`. A derived `PartialOrd` can't:

```console runnable
$ cat src/main.rs
use std::cmp::Ordering;

#[derive(Debug, PartialEq, Eq, PartialOrd)]
struct Name {
    first: String,
    last: String,
}

impl Ord for Name {
    fn cmp(&self, other: &Name) -> Ordering {
        self.last
            .cmp(&other.last)
            .then(self.first.cmp(&other.first))
    }
}

fn name(first: &str, last: &str) -> Name {
    Name {
        first: first.to_string(),
        last: last.to_string(),
    }
}

fn main() {
    let grace = name("Grace", "Hopper");
    let ada = name("Ada", "Lovelace");
    println!("{:?} {:?}", grace.cmp(&ada), grace.partial_cmp(&ada));
    println!("{}", grace < ada);
}
$ cargo run -q
Less Some(Greater)
false
$ cargo clippy -q
error: you are implementing `Ord` explicitly but have derived `PartialOrd`
  --> src/main.rs:9:1
   |
 9 | / impl Ord for Name {
10 | |     fn cmp(&self, other: &Name) -> Ordering {
11 | |         self.last
12 | |             .cmp(&other.last)
...  |
15 | | }
   | |_^
   |
note: `PartialOrd` implemented here
  --> src/main.rs:3:32
   |
 3 | #[derive(Debug, PartialEq, Eq, PartialOrd)]
   |                                ^^^^^^^^^^
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#derive_ord_xor_partial_ord
   = note: `#[deny(clippy::derive_ord_xor_partial_ord)]` on by default

error: could not compile `keys` (bin "keys") due to 1 previous error
```

- The derived `PartialOrd` compares `first` first, and `cmp` compares `last` first. For Grace Hopper and Ada Lovelace, `cmp` says `Less`, and `partial_cmp` says `Some(Greater)`.
- `<` calls `partial_cmp`, so `grace < ada` is `false`, while `sort` and a `BTreeSet`, which call `cmp`, put Grace first.
- Clippy: "you are implementing `Ord` explicitly but have derived `PartialOrd`". The lint, `derive_ord_xor_partial_ord`, is `deny` by default.

A `cmp` that disagrees with `==`: this `Tag` derives `PartialEq` and `Eq`, which compare exactly, and orders the lowercase strings, which ignores case:

```console runnable
$ cat src/main.rs
use std::cmp::Ordering;
use std::collections::BTreeSet;

#[derive(Debug, PartialEq, Eq)]
struct Tag(String);

impl Ord for Tag {
    fn cmp(&self, other: &Tag) -> Ordering {
        self.0.to_lowercase().cmp(&other.0.to_lowercase())
    }
}

impl PartialOrd for Tag {
    fn partial_cmp(&self, other: &Tag) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

fn main() {
    let a = Tag(String::from("Rust"));
    let b = Tag(String::from("rust"));
    println!("a == b: {}, a.cmp(&b): {:?}", a == b, a.cmp(&b));
    let mut inserted = BTreeSet::new();
    println!("{}", inserted.insert(Tag(String::from("Rust"))));
    println!("{}", inserted.insert(Tag(String::from("rust"))));
    println!("insert: {inserted:?}");
    let built = BTreeSet::from([a, b]);
    println!("from: {built:?}");
}
$ cargo run -q
a == b: false, a.cmp(&b): Equal
true
false
insert: {Tag("Rust")}
from: {Tag("Rust"), Tag("rust")}
$ cargo clippy -q
```

- `a == b` is `false`, but `a.cmp(&b)` is `Equal`. The std docs: for an `Ord` type, "exactly one of a < b, a == b or a > b is true". Here none is: `<` and `>` go by `partial_cmp`, which is `Some(Equal)`.
- `insert` goes by `cmp`. `rust` compares `Equal` to `Rust`, so `insert` returns `false` and the set keeps one tag.
- `BTreeSet::from` sorts the array with `cmp`, and then drops repeats by comparing neighbors with `==`, which keeps both. The same two tags make two different sets, depending on how the set is built.
- Clippy says nothing this time: no lint checks that `cmp` agrees with `==`. Writing all four traits from one rule keeps them agreeing.

## Check yourself

```quiz
id: key-trait-bounds
question: "Which traits does a `HashMap` need from its key type, and which does a `BTreeMap` need?"
options:
  - text: "`Eq` and `Hash` for a `HashMap`, `Ord` for a `BTreeMap`"
    correct: true
  - text: "`PartialEq` and `Hash` for a `HashMap`, `PartialOrd` for a `BTreeMap`"
    why: "`PartialEq` allows a value that isn't equal to itself, such as NaN, which a map could never find again. Both maps need the full `Eq`, and `Ord` builds on it."
  - text: "`Hash` for both"
    why: "A `BTreeMap` never hashes its keys: it compares them with `cmp`."
explain: "A `HashMap` hashes a key to pick a bucket and checks it with `==`. A `BTreeMap` keeps its keys in order with `cmp`."
```

```quiz
id: f64-not-a-key
question: "Why can't an `f64` be a `HashMap` key?"
options:
  - text: "NaN isn't equal to itself, so `f64` has no `Eq`, and no `Hash` either"
    correct: true
  - text: "An `f64` is too large to hash"
    why: "An `f64` is 8 bytes, the same as a `u64`, which can be a key."
  - text: "`HashMap` only takes keys that are strings or whole numbers"
    why: "Any type with `Eq` and `Hash` can be a key, such as a struct that derives them."
explain: "The std docs: \"Floating point types such as f32 and f64 implement only PartialEq but not Eq because NaN != NaN.\" A whole number of cents makes a good key for a price."
```

```quiz
id: hash-eq-rule
question: "Which pair of keys breaks the rule that `Hash` and `Eq` must keep?"
options:
  - text: "`a == b`, and `a` and `b` hash differently"
    correct: true
  - text: "`a != b`, and `a` and `b` hash the same"
    why: "Different keys may share a hash. They end up in one bucket, and `==` tells them apart."
  - text: "`a != b`, and `a` and `b` hash differently"
    why: "That is the usual case for two different keys."
explain: "The rule is `k1 == k2 -> hash(k1) == hash(k2)`. Equal keys must hash the same, so that a lookup checks the bucket the key is in."
```

```quiz
id: derived-hash-manual-eq
question: "A struct derives `Hash`, and implements `PartialEq` by hand so that it ignores case. What does `cargo clippy` report?"
options:
  - text: "An error, `derived_hash_with_manual_eq`: the derived `Hash` hashes the exact strings, so equal values can hash differently"
    correct: true
  - text: "Nothing: `cargo build` has already rejected the code"
    why: "The compiler accepts it. Only Clippy catches the mismatch."
  - text: "A warning that the program still runs correctly with"
    why: "The lint is `deny` by default, so Clippy reports an error, and a set of these values can keep two equal ones."
explain: "Hash exactly what `eq` compares, here a lowercase copy of the string, and the lint goes away."
```

```quiz
id: set-keeps-first
question: "`tags` is a `HashSet<Tag>` that holds `Tag(\"Rust\")`, and `Tag`'s `PartialEq` and `Hash` both ignore case. What happens on `tags.insert(Tag(String::from(\"RUST\")))`?"
options:
  - text: "It returns `false`, the set still holds `Tag(\"Rust\")`, and the new tag is dropped"
    correct: true
  - text: "It returns `false`, and `Tag(\"RUST\")` replaces `Tag(\"Rust\")`"
    why: "A set's `insert` doesn't replace the value it already holds."
  - text: "It returns `true`, and the set holds both tags"
    why: "The two tags are equal and hash the same, so `insert` finds `Tag(\"Rust\")`."
explain: "The std docs: \"the set is not modified: original value is not replaced, and the value passed as argument is dropped.\""
```

```quiz
id: partial-cmp-from-cmp
question: "A type implements `Ord` by hand, ordering by last name and then first name. What should its `partial_cmp` return?"
options:
  - text: "`Some(self.cmp(other))`"
    correct: true
  - text: "What a derived `PartialOrd` returns"
    why: "The derived one compares the fields from top to bottom, which can disagree with `cmp`. Clippy's `derive_ord_xor_partial_ord` rejects that mix."
  - text: "`None` when the last names differ"
    why: "`None` means two values can't be compared at all. Any two names can."
explain: "The std docs: \"partial_cmp(a, b) == Some(cmp(a, b))\". `<` calls `partial_cmp` and `sort` calls `cmp`, so they agree only if `partial_cmp` comes from `cmp`."
```

```quiz
id: btreeset-ord-disagrees
question: "A `Tag` derives `PartialEq` and `Eq`, but its `cmp` ignores case: `Tag(\"Rust\")` and `Tag(\"rust\")` are not `==`, yet `cmp` says `Equal`. An empty `BTreeSet<Tag>` gets `insert(Tag(\"Rust\"))`, then `insert(Tag(\"rust\"))`. What does it hold?"
options:
  - text: "Only `Tag(\"Rust\")`"
    correct: true
  - text: "Both tags, because they are not `==`"
    why: "`insert` finds a key's place with `cmp`, which says `Equal`, so the set sees `rust` as already there."
  - text: "Only `Tag(\"rust\")`, which replaced the first one"
    why: "A set's `insert` keeps the value it already holds."
explain: "`BTreeSet::from` with the same two tags keeps both, since it drops repeats with `==`. When `cmp` and `==` disagree, the answer depends on how the set was built: a logic error."
```

```command
id: explain-e0599
question: Print rustc's full explanation of E0599, the error for calling a method that a type doesn't have, as a `HashMap<f64, &str>` has no `insert`.
accept: [rustc --explain E0599]
pattern: '^rustc --explain E0599$'
placeholder: rustc …
```

## Practice

```task
id: one-contact-per-email
title: One contact per email
goal: |
  `~/lab/crates/contacts` is a library with a `Contact` type: a name and an email. Two contacts are the same person when their emails match, ignoring ASCII case, and its `PartialEq` says so. But `Contact` derives `Hash`, which hashes both fields exactly: a `HashSet<Contact>` keeps `ada@example.com` and `ADA@Example.com` apart, and Clippy rejects the crate. Make equal contacts hash the same, so that a set or a map keeps one entry per email.
hints:
  - "Hash exactly what `eq` compares: the email, in one case. The name isn't part of `==`, so it must not be part of the hash either."
  - "Take `Hash` out of the derive and write `impl Hash for Contact`, with `fn hash<H: Hasher>(&self, state: &mut H)`. `Hash` and `Hasher` come from `std::hash`."
  - "`self.email.to_ascii_lowercase().hash(state);` hashes a lowercase copy of the email."
folder: /home/learner/lab/crates/contacts
setup: |
  @include shared/keys.sh
checks:
  - name: Contact passes the tests
    run: |
      sy-test /home/learner/lab/crates/contacts <<'RS'
      use contacts::Contact;
      use std::collections::{HashMap, HashSet};
      use std::hash::{BuildHasher, RandomState};

      fn contact(name: &str, email: &str) -> Contact {
          Contact {
              name: name.to_string(),
              email: email.to_string(),
          }
      }

      #[test]
      fn equal_contacts_hash_the_same() {
          let state = RandomState::new();
          let a = contact("Ada", "ada@example.com");
          let b = contact("Ada Lovelace", "ADA@Example.com");
          assert_eq!(a, b);
          assert_eq!(state.hash_one(&a), state.hash_one(&b));
      }

      #[test]
      fn a_set_keeps_one_contact_per_email() {
          let mut book = HashSet::new();
          assert!(book.insert(contact("Ada", "ada@example.com")));
          assert!(!book.insert(contact("A. Lovelace", "Ada@Example.COM")));
          assert!(book.insert(contact("Alan", "alan@example.com")));
          assert_eq!(book.len(), 2);
          assert!(book.contains(&contact("", "ALAN@EXAMPLE.COM")));
      }

      #[test]
      fn a_map_counts_messages_per_contact() {
          let mut sent: HashMap<Contact, u32> = HashMap::new();
          for email in ["grace@example.com", "Grace@Example.com", "alan@example.com"] {
              *sent.entry(contact("", email)).or_default() += 1;
          }
          assert_eq!(sent.len(), 2);
          assert_eq!(sent[&contact("Grace", "GRACE@EXAMPLE.COM")], 2);
      }

      #[test]
      fn different_emails_stay_apart() {
          assert_ne!(contact("Ada", "ada@example.com"), contact("Ada", "ada@example.org"));
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/contacts
    expect: ok
solution: |
  cd /home/learner/lab/crates/contacts
  cat > src/lib.rs <<'RS'
  use std::hash::{Hash, Hasher};

  /// A contact in an address book. Two contacts are the same person when their emails match,
  /// ignoring ASCII case: the name is only what the book shows.
  #[derive(Debug, Clone)]
  pub struct Contact {
      pub name: String,
      pub email: String,
  }

  impl PartialEq for Contact {
      fn eq(&self, other: &Contact) -> bool {
          self.email.eq_ignore_ascii_case(&other.email)
      }
  }

  impl Eq for Contact {}

  impl Hash for Contact {
      fn hash<H: Hasher>(&self, state: &mut H) {
          self.email.to_ascii_lowercase().hash(state);
      }
  }
  RS
  cargo build
```

```task
id: rank-the-players
title: Rank the players
goal: |
  `~/lab/crates/players` is a library with a `Player` type: a name and a score. Players should order the way a leaderboard lists them: the highest score first, and players with the same score by name, A to Z, so that `sort` and a `BTreeSet` give the board. `Player` derives its order instead, which compares the names first. Write the order by hand.
hints:
  - "Take `PartialOrd` and `Ord` out of the derive, and keep `PartialEq` and `Eq`: two players are equal when both fields are, which is when the new order says `Equal`."
  - "In `cmp`, compare the scores the other way round, `other.score.cmp(&self.score)`, so that the higher score comes first, then the names with `.then_with(|| self.name.cmp(&other.name))`."
  - "`partial_cmp` returns `Some(self.cmp(other))`. A derived `PartialOrd` next to a hand-written `Ord` fails Clippy's `derive_ord_xor_partial_ord`."
folder: /home/learner/lab/crates/players
setup: |
  @include shared/keys.sh
checks:
  - name: Player passes the tests
    run: |
      sy-test /home/learner/lab/crates/players <<'RS'
      use players::Player;
      use std::cmp::Ordering;
      use std::collections::BTreeSet;

      fn player(name: &str, score: u32) -> Player {
          Player {
              name: name.to_string(),
              score,
          }
      }

      fn names<'a>(players: impl IntoIterator<Item = &'a Player>) -> Vec<&'a str> {
          players.into_iter().map(|p| p.name.as_str()).collect()
      }

      #[test]
      fn the_highest_score_comes_first() {
          let mut board = vec![player("ana", 30), player("bo", 90), player("cy", 60)];
          board.sort();
          assert_eq!(names(&board), ["bo", "cy", "ana"]);
      }

      #[test]
      fn equal_scores_go_by_name() {
          let board = BTreeSet::from([player("zoe", 50), player("amy", 50), player("max", 70)]);
          assert_eq!(names(&board), ["max", "amy", "zoe"]);
      }

      #[test]
      fn the_operators_agree_with_cmp() {
          let (bo, ana) = (player("bo", 90), player("ana", 30));
          assert_eq!(bo.cmp(&ana), Ordering::Less);
          assert_eq!(bo.partial_cmp(&ana), Some(Ordering::Less));
          assert!(bo < ana);
          assert_eq!(ana.cmp(&ana.clone()), Ordering::Equal);
          assert_eq!(player("amy", 50).cmp(&player("amy", 60)), Ordering::Greater);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/players
    expect: ok
solution: |
  cd /home/learner/lab/crates/players
  cat > src/lib.rs <<'RS'
  use std::cmp::Ordering;

  /// A player on the leaderboard. Players order the way the board lists them: the highest
  /// score first, and players with the same score by name, A to Z.
  #[derive(Debug, Clone, PartialEq, Eq)]
  pub struct Player {
      pub name: String,
      pub score: u32,
  }

  impl Ord for Player {
      fn cmp(&self, other: &Player) -> Ordering {
          other
              .score
              .cmp(&self.score)
              .then_with(|| self.name.cmp(&other.name))
      }
  }

  impl PartialOrd for Player {
      fn partial_cmp(&self, other: &Player) -> Option<Ordering> {
          Some(self.cmp(other))
      }
  }
  RS
  cargo build
```

```task
id: floats-as-keys
title: Floats as keys
goal: |
  `~/lab/crates/samples` is a library with `Total`, a struct around an `f64`, meant to be a key in any map or set. It should compare, order and hash the way `f64::total_cmp` orders: so -0.0 and 0.0 are two keys, a NaN equals itself, and NaN sorts after every number. `Total` derives `PartialEq` and `PartialOrd`, which follow `f64`'s own `==` and `<`, and has no `Eq`, `Ord` or `Hash`, so the tests don't even build. Write the traits by hand.
hints:
  - "Remove the `PartialEq` and `PartialOrd` derives. Write `Ord` first, from `self.0.total_cmp(&other.0)`, then `PartialOrd` as `Some(self.cmp(other))`, `PartialEq` as `self.cmp(other).is_eq()`, and an empty `impl Eq for Total {}`."
  - "`total_cmp` says `Equal` only for two values with the same bits, so hashing the bits agrees with it: `self.0.to_bits().hash(state);`."
  - "`Ordering` comes from `std::cmp`, and `Hash` and `Hasher` from `std::hash`."
folder: /home/learner/lab/crates/samples
setup: |
  @include shared/keys.sh
checks:
  - name: Total passes the tests
    run: |
      sy-test /home/learner/lab/crates/samples <<'RS'
      use samples::Total;
      use std::collections::{BTreeSet, HashMap};
      use std::hash::{BuildHasher, RandomState};

      #[test]
      fn sorts_like_total_cmp() {
          let set: BTreeSet<Total> = [2.5, -1.0, f64::NAN, 0.0, -0.0, 2.5, f64::INFINITY]
              .into_iter()
              .map(Total)
              .collect();
          let got: Vec<u64> = set.iter().map(|t| t.0.to_bits()).collect();
          let want: Vec<u64> = [-1.0, -0.0, 0.0, 2.5, f64::INFINITY, f64::NAN]
              .iter()
              .map(|x| x.to_bits())
              .collect();
          assert_eq!(got, want);
      }

      #[test]
      fn equal_means_the_same_bits() {
          assert_eq!(Total(1.5), Total(3.0 / 2.0));
          assert_eq!(Total(f64::NAN), Total(f64::NAN));
          assert_ne!(Total(0.0), Total(-0.0));
          assert_ne!(Total(1.0), Total(2.0));
          assert!(Total(-0.0) < Total(0.0));
      }

      #[test]
      fn equal_values_hash_the_same() {
          let state = RandomState::new();
          assert_eq!(state.hash_one(Total(2.5)), state.hash_one(Total(5.0 / 2.0)));
          assert_eq!(state.hash_one(Total(f64::NAN)), state.hash_one(Total(f64::NAN)));
      }

      #[test]
      fn counts_readings_in_a_hash_map() {
          let mut counts: HashMap<Total, u32> = HashMap::new();
          for x in [0.5, 0.25, 0.5, f64::NAN, f64::NAN, -0.0, 0.0] {
              *counts.entry(Total(x)).or_default() += 1;
          }
          assert_eq!(counts.len(), 5);
          assert_eq!(counts[&Total(0.5)], 2);
          assert_eq!(counts[&Total(f64::NAN)], 2);
          assert_eq!(counts[&Total(-0.0)], 1);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/samples
    expect: ok
solution: |
  cd /home/learner/lab/crates/samples
  cat > src/lib.rs <<'RS'
  use std::cmp::Ordering;
  use std::hash::{Hash, Hasher};

  /// An `f64` that works as a key in any map or set: it compares, orders and hashes the way
  /// `f64::total_cmp` orders, so -0.0 and 0.0 are two keys and a NaN equals itself.
  #[derive(Debug, Clone, Copy)]
  pub struct Total(pub f64);

  impl Ord for Total {
      fn cmp(&self, other: &Total) -> Ordering {
          self.0.total_cmp(&other.0)
      }
  }

  impl PartialOrd for Total {
      fn partial_cmp(&self, other: &Total) -> Option<Ordering> {
          Some(self.cmp(other))
      }
  }

  impl PartialEq for Total {
      fn eq(&self, other: &Total) -> bool {
          self.cmp(other).is_eq()
      }
  }

  impl Eq for Total {}

  impl Hash for Total {
      fn hash<H: Hasher>(&self, state: &mut H) {
          self.0.to_bits().hash(state);
      }
  }
  RS
  cargo build
```
