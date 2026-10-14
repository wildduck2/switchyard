---
id: common-std-traits
title: "Common std traits"
summary: "Module 4 derived the standard library's everyday traits, and Module 7 wrote `Hash`, `Eq` and `Ord` by hand for map keys. This lesson writes them by hand where a derive gives the wrong answer: a `Default` with real values, a `Default` without the bound a derive adds, a `Clone` beside `Copy`, equality with another type, an order of your own, and `FromStr`, which `parse` calls. Each trait has rules the compiler can't check, and an impl that breaks one gives wrong answers without an error."
minutes: 50
objectives:
  - "Write `Default` by hand, mark an enum's default variant with `#[default]`, and leave out the `T: Default` bound that a derive adds"
  - Keep `Clone` equal to a copy for a `Copy` type, and read Clippy's `non_canonical_clone_impl` and `non_canonical_partial_ord_impl`
  - State the rules of `PartialEq`, `Eq`, `PartialOrd` and `Ord`, and spot an impl that breaks transitivity, symmetry or agreement with `==`
  - Implement `Ord` by hand, with `partial_cmp` built on `cmp`, and use the methods `Ord` provides, such as `min` and `clamp`
  - Keep `Hash` in step with `Eq`, and implement `FromStr` so that `parse` reads back what `Display` prints
sources:
  - title: The standard library, Default
    url: https://doc.rust-lang.org/std/default/trait.Default.html
  - title: The standard library, Clone
    url: https://doc.rust-lang.org/std/clone/trait.Clone.html
  - title: The standard library, PartialEq
    url: https://doc.rust-lang.org/std/cmp/trait.PartialEq.html
  - title: The standard library, Eq
    url: https://doc.rust-lang.org/std/cmp/trait.Eq.html
  - title: The standard library, PartialOrd
    url: https://doc.rust-lang.org/std/cmp/trait.PartialOrd.html
  - title: The standard library, Ord
    url: https://doc.rust-lang.org/std/cmp/trait.Ord.html
  - title: The standard library, Hash
    url: https://doc.rust-lang.org/std/hash/trait.Hash.html
  - title: The standard library, FromStr
    url: https://doc.rust-lang.org/std/str/trait.FromStr.html
resources:
  - title: The Rust API Guidelines, C-COMMON-TRAITS
    url: https://rust-lang.github.io/api-guidelines/interoperability.html#c-common-traits
    kind: guide
    note: "Why a library's types should implement the common traits early: the orphan rule stops anyone else from adding them later."
  - title: The standard library, std::cmp
    url: https://doc.rust-lang.org/std/cmp/index.html
    kind: docs
    note: "The comparison traits side by side, with `Reverse`, which reverses an order, and functions such as `max_by_key`."
---

## Rules the compiler can't check

Module 4 derived `Default`, `Clone`, `PartialEq`, `Eq`, `PartialOrd`, `Ord` and `Hash`, and Module 7 wrote `Hash`, `Eq` and `Ord` by hand for a tag that ignores case. A derive is right for most types. This lesson writes the impls where it isn't, and the rules each one must keep.

The compiler checks an impl's signatures, not its answers. The standard library's docs say the same thing about the rules of each of these traits: "Violating these requirements is a logic error. The behavior resulting from a logic error is not specified, but users of the trait must ensure that such logic errors do not result in undefined behavior." A **logic error** gives wrong answers, such as a set that holds two equal values or a list sorted out of order, without an error message. It never breaks memory safety: the code that relies on these traits is written so that a wrong answer can't corrupt memory.

## Default with real values

A derived `Default` gives each field its type's default: 0, `""`, `false`. A server's config wants other values. A new package, `defaults`:

```console runnable
$ cargo new defaults
    Creating binary (application) `defaults` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
#[derive(Debug)]
struct Config {
    host: String,
    port: u16,
    retries: u32,
}

impl Default for Config {
    fn default() -> Config {
        Config {
            host: String::from("localhost"),
            port: 8080,
            retries: 3,
        }
    }
}

fn main() {
    let standard = Config::default();
    let custom = Config {
        port: 9000,
        ..Default::default()
    };
    println!("{standard:?}");
    println!("{custom:?}");
}
$ cargo run -q
warning: fields `host`, `port`, and `retries` are never read
 --> src/main.rs:3:5
  |
2 | struct Config {
  |        ------ fields in this struct
3 |     host: String,
  |     ^^^^
4 |     port: u16,
  |     ^^^^
5 |     retries: u32,
  |     ^^^^^^^
  |
  = note: `Config` has a derived impl for the trait `Debug`, but this is intentionally ignored during dead code analysis
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

Config { host: "localhost", port: 8080, retries: 3 }
Config { host: "localhost", port: 9000, retries: 3 }
```

- `impl Default for Config` writes the trait's one method, `default`, which takes no arguments and returns a `Config`: here, the values a server starts with when its config file leaves them out.
- `Config { port: 9000, ..Default::default() }` is Module 4's struct update syntax: `port` is given, and the other fields come from `Default::default()`. That call names the trait's function without a type, and the compiler picks `Config`'s impl, since the struct needs a `Config`.
- The warning is the dead-code one: the fields are read only by the derived `Debug`.

## An enum's default variant

The `Default` docs: "When using #[derive(Default)] on an enum, you need to choose which unit variant will be default. You do this by placing the #[default] attribute on the variant."

```console runnable
$ cat src/main.rs
#[derive(Debug, Default)]
enum Level {
    Error,
    Warn,
    #[default]
    Info,
    Debug,
}

fn main() {
    let level = Level::default();
    println!("{level:?}");
    let all = [Level::Error, Level::Warn, Level::Info, Level::Debug];
    println!("{all:?}");
}
$ cargo run -q
Info
[Error, Warn, Info, Debug]
```

- `#[default]` on `Info` makes `Level::default()` return `Info`. A unit variant is one without data: `Info`, not `Info(String)`.
- The array of all four variants is there so that each one is used. A variant the program never builds gets a dead-code warning.

## A derive adds bounds

A derive on a generic type writes an impl with a bound on every type parameter. `Queue<T>` holds a `Vec<T>`, and an empty `Vec<T>` needs nothing from `T`:

```console runnable
$ cat src/main.rs
#[derive(Debug, Default)]
struct Queue<T> {
    items: Vec<T>,
}

#[derive(Debug)]
struct Job;

fn main() {
    let numbers: Queue<u32> = Queue::default();
    let jobs: Queue<Job> = Queue::default();
    println!("{numbers:?} {jobs:?}");
}
$ cargo build -q
error[E0277]: the trait bound `Job: Default` is not satisfied
  --> src/main.rs:11:28
   |
11 |     let jobs: Queue<Job> = Queue::default();
   |                            ^^^^^ the trait `Default` is not implemented for `Job`
   |
help: the trait `Default` is conditionally implemented for `Queue<T>`
  --> src/main.rs:1:17
   |
 1 | #[derive(Debug, Default)]
   |                 ^^^^^^^
 2 | struct Queue<T> {
   |              - unsatisfied requirement introduced here: `Job: Default`
note: required for `Queue<Job>` to implement `Default`
  --> src/main.rs:2:8
   |
 1 | #[derive(Debug, Default)]
   |                 ------- in this derive macro expansion
 2 | struct Queue<T> {
   |        ^^^^^ - type parameter would need to implement `Default`
   = help: consider manually implementing `Default` to avoid undesired bounds caused by "imperfect derives"
   = note: to learn more, visit <https://github.com/rust-lang/rust/issues/26925>
help: consider annotating `Job` with `#[derive(Default)]`
   |
 7 + #[derive(Default)]
 8 | struct Job;
   |

For more information about this error, try `rustc --explain E0277`.
error: could not compile `defaults` (bin "defaults") due to 1 previous error
```

- E0277: "the trait bound `Job: Default` is not satisfied". `Queue<u32>` works, since a `u32` has a default, 0, and `Queue<Job>` doesn't.
- "the trait `Default` is conditionally implemented for `Queue<T>`": the derive wrote `impl<T: Default> Default for Queue<T>`, an impl with a condition, and `Job` doesn't meet it. "unsatisfied requirement introduced here" points at the `T`.
- The first help names the cause: "consider manually implementing `Default` to avoid undesired bounds caused by "imperfect derives"". A derive sees only the type's declaration. It can't tell that an empty `Vec<T>` needs nothing from `T`, so it asks for `T: Default` on every parameter. The link is the issue about it in the Rust repository.
- The last help derives `Default` for `Job`. That would work, but a `Job` has no meaningful default.

The `Clone` docs say the same about `Clone`: a derive on a generic type can get "unnecessary T: Copy and T: Clone bounds". The impl written by hand has no bound:

```console runnable
$ sed -n '1,11p' src/main.rs
#[derive(Debug)]
struct Queue<T> {
    items: Vec<T>,
}

impl<T> Default for Queue<T> {
    fn default() -> Queue<T> {
        Queue { items: Vec::new() }
    }
}

$ cargo run -q
warning: field `items` is never read
 --> src/main.rs:3:5
  |
2 | struct Queue<T> {
  |        ----- field in this struct
3 |     items: Vec<T>,
  |     ^^^^^
  |
  = note: `Queue` has a derived impl for the trait `Debug`, but this is intentionally ignored during dead code analysis
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

Queue { items: [] } Queue { items: [] }
```

- `sed -n '1,11p'` prints the first 11 lines of the file. The rest, `Job` and `main`, is unchanged.
- `impl<T> Default for Queue<T>` declares `T` with no bound, as lesson 1's generic impls did, so `Queue<Job>` has a default too.
- Both queues print as `Queue { items: [] }`.

## Clone beside Copy

`Copy` has no methods: a copy duplicates the value's bits, always. `Clone` has `clone`, which can run any code, and the `Clone` docs give the rule for a type that has both: "Types that are Copy should have a trivial implementation of Clone. More formally: if T: Copy, x: T, and y: &T, then let x = y.clone(); is equivalent to let x = *y;."

```console runnable
$ cat src/main.rs
#[derive(Debug, Copy)]
struct Point {
    x: i32,
    y: i32,
}

impl Clone for Point {
    fn clone(&self) -> Point {
        Point {
            x: self.x,
            y: self.y,
        }
    }
}

fn main() {
    let p = Point { x: 1, y: 2 };
    println!("{:?}", p.clone());
}
$ cargo clippy -q
warning: non-canonical implementation of `clone` on a `Copy` type
  --> src/main.rs:8:30
   |
 8 |       fn clone(&self) -> Point {
   |  ______________________________^
 9 | |         Point {
10 | |             x: self.x,
11 | |             y: self.y,
12 | |         }
13 | |     }
   | |_____^ help: change this to: `{ *self }`
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#non_canonical_clone_impl
   = note: `#[warn(clippy::non_canonical_clone_impl)]` on by default
```

- `#[derive(Debug, Copy)]` derives `Copy`, and `impl Clone for Point` writes `clone` by hand, field by field. `Copy` needs `Clone`, its supertrait, and a hand-written impl counts.
- This `clone` returns what a copy would, so it's correct today. Clippy warns anyway, with `non_canonical_clone_impl`: a later change to `Point` could make `clone` and a copy disagree.
- The help: "change this to: `{ *self }`". `*self` copies the `Point` that `self` refers to, so `clone` is a copy by construction.

Clippy explains any of its lints with `--explain`:

```console runnable
$ cargo clippy --explain non_canonical_clone_impl | head -7
### What it does
Checks for non-canonical implementations of `Clone` when `Copy` is already implemented.

### Why is this bad?
If both `Clone` and `Copy` are implemented, they must agree. This can done by dereferencing
`self` in `Clone`'s implementation, which will avoid any possibility of the implementations
becoming out of sync.
```

- `cargo clippy --explain` takes a lint's name and prints its documentation, from Clippy itself, with no network: what the lint checks, why, and an example. `| head -7` keeps the first two parts.

## PartialEq's rules

The `PartialEq` docs: "The equality relation == must satisfy the following conditions". One is symmetry, "a == b implies b == a", and another is transitivity, "a == b and b == c implies a == c". An `==` with a tolerance breaks the second. A new package, `equality`:

```console runnable
$ cargo new equality
    Creating binary (application) `equality` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
#[derive(Debug)]
struct Meters(f64);

impl PartialEq for Meters {
    fn eq(&self, other: &Meters) -> bool {
        (self.0 - other.0).abs() < 0.01
    }
}

fn main() {
    let a = Meters(1.000);
    let b = Meters(1.008);
    let c = Meters(1.016);
    println!("a == b: {}", a == b);
    println!("b == c: {}", b == c);
    println!("a == c: {}", a == c);
}
$ cargo run -q
a == b: true
b == c: true
a == c: false
```

- Two `Meters` are equal when they differ by less than 0.01: `(self.0 - other.0).abs()` is the distance between them.
- `a == b` and `b == c` are `true`, each pair 0.008 apart, but `a == c` is `false`, 0.016 apart. Transitivity is broken.
- Nothing fails here. Code that treats equal values as interchangeable, such as `dedup`, which drops repeats from a `Vec`, gives answers that depend on the order of the values. Compare with a tolerance in a function with its own name, such as `close_to`, and keep `==` exact.

The docs also require `eq` and `ne` to agree: "a != b if and only if !(a == b)". `ne` is a provided method that returns the opposite of `eq`, and the docs say it "should not be overridden without very good reason."

## Equality with another type

`PartialEq` has a type parameter, `Rhs`, the type on the right of `==`. It defaults to `Self`, and an impl can name another type:

```console runnable
$ cat src/main.rs
#[derive(Debug, PartialEq)]
struct Name(String);

impl PartialEq<&str> for Name {
    fn eq(&self, other: &&str) -> bool {
        self.0 == *other
    }
}

fn main() {
    let name = Name(String::from("Ada"));
    println!("{}", name == "Ada");
    println!("{}", name == Name(String::from("Ada")));
    println!("{}", "Ada" == name);
}
$ cargo build -q
error[E0277]: can't compare `&str` with `Name`
  --> src/main.rs:14:26
   |
14 |     println!("{}", "Ada" == name);
   |                          ^^ no implementation for `&str == Name`
   |
   = help: the trait `PartialEq<Name>` is not implemented for `&str`
   = help: the following other types implement trait `PartialEq<Rhs>`:
             `&str` implements `PartialEq<ByteStr>`
             `&str` implements `PartialEq<ByteString>`
             `&str` implements `PartialEq<Cow<'_, str>>`
             `&str` implements `PartialEq<OsString>`
             `&str` implements `PartialEq<String>`
             `str` implements `PartialEq<ByteStr>`
             `str` implements `PartialEq<ByteString>`
             `str` implements `PartialEq<Cow<'_, str>>`
           and 6 others
   = note: `Name` implements `PartialEq<&'static str>`
help: consider swapping the equality
   |
14 -     println!("{}", "Ada" == name);
14 +     println!("{}", name == "Ada");
   |

For more information about this error, try `rustc --explain E0277`.
error: could not compile `equality` (bin "equality") due to 1 previous error
```

- `impl PartialEq<&str> for Name` compares a `Name` with a `&str`. `eq` gets a reference to the right-hand side, a `&&str`, and `*other` is the `&str`, which `self.0 == *other` compares with the `String`.
- `name == "Ada"` would compile, and so would `name == Name(…)`, through the derived `PartialEq`, a `Name` against a `Name`.
- `"Ada" == name` is E0277: "can't compare `&str` with `Name`". It needs `PartialEq<Name>` for `&str`, a different impl, which nobody wrote. The note finds the one that exists, `PartialEq<&'static str>` for `Name`, and the help suggests "swapping the equality".
- The help lists the types `&str` and `str` do compare with, among them `String` and `Cow`, which the standard library implements in both directions.

The docs: "Note that the B: PartialEq<A> (symmetric) and A: PartialEq<C> (transitive) impls are not forced to exist, but these requirements apply whenever they do exist." A type that compares with `&str` one way usually should the other way too: `impl PartialEq<Name> for &str`, which the orphan rule of lesson 4 allows, because `Name` is local.

## Eq adds one more rule

`Eq` builds on `PartialEq` and adds one rule: "reflexive: a == a". Module 7 wrote `impl Eq for Tag {}` with an empty body, since "This property cannot be checked by the compiler, and therefore Eq is a trait without methods." `f64` has `PartialEq` without `Eq`, because `NaN == NaN` is `false`, and `Meters` can't be `Eq` either: its `f64` may be `NaN`. That keeps `Meters` out of a `HashSet` and a `BTreeSet`, which need `Eq`.

## Ord by hand

`Ord` is a total order. Its docs: "exactly one of a < b, a == b or a > b is true; and < is transitive". A new package, `ordering`, sorts tasks by priority, highest first, and by name within a priority:

```console runnable
$ cargo new ordering
    Creating binary (application) `ordering` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::cmp::Ordering;

#[derive(Debug, PartialEq, Eq)]
struct Task {
    priority: u8,
    name: String,
}

impl Ord for Task {
    fn cmp(&self, other: &Task) -> Ordering {
        other
            .priority
            .cmp(&self.priority)
            .then(self.name.cmp(&other.name))
    }
}

impl PartialOrd for Task {
    fn partial_cmp(&self, other: &Task) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

fn task(priority: u8, name: &str) -> Task {
    Task {
        priority,
        name: name.to_string(),
    }
}

fn main() {
    let mut tasks = vec![
        task(1, "tidy"),
        task(3, "backup"),
        task(3, "alert"),
        task(2, "report"),
    ];
    tasks.sort();
    for t in &tasks {
        println!("{} {}", t.priority, t.name);
    }
    println!("{}", task(3, "alert") < task(1, "tidy"));
}
$ cargo run -q
3 alert
3 backup
2 report
1 tidy
true
```

- `cmp` compares `other.priority` with `self.priority`, the two sides swapped, so a higher priority comes first: the numbers' order, reversed. `.then(...)`, from Module 7, compares the names only when the priorities are equal.
- `partial_cmp` returns `Some(self.cmp(other))`. `PartialOrd` must agree with `Ord`, and the `Ord` docs write it as a formula: "partial_cmp(a, b) == Some(cmp(a, b))."
- `PartialEq` and `Eq` are derived, and compare both fields, the same fields `cmp` compares, so `==` is `true` exactly when `cmp` says `Equal`. The `PartialOrd` docs require it: "a == b if and only if partial_cmp(a, b) == Some(Equal)."
- `task` is a function that builds a `Task`, so each line of the `vec!` is short.
- `tasks.sort()` calls `cmp`: the two priority-3 tasks first, `alert` before `backup`, then 2 and 1.
- `task(3, "alert") < task(1, "tidy")` is `true`: `<` calls `partial_cmp`, and in this order a higher priority is less, so it sorts earlier.

## What Ord gives for free

`Ord` has one required method, `cmp`, and provides `max`, `min` and `clamp`, which call it. The docs require that "max, min, and clamp are consistent with cmp", which the provided methods are.

```console runnable
$ sed -n '/^fn main/,$p' src/main.rs
fn main() {
    let first = task(3, "alert").min(task(1, "tidy"));
    println!("{}", first.name);
    let level: u8 = 7;
    println!("{}", level.clamp(1, 5));
    println!("{:?}", 1.cmp(&2));
}
$ cargo run -q
alert
5
Less
```

- `sed -n '/^fn main/,$p'` prints from the line that starts with `fn main` to the end of the file. The `Task` code above it is unchanged.
- `task(3, "alert").min(task(1, "tidy"))` returns the lesser of the two by `cmp`: `alert`, priority 3.
- `level.clamp(1, 5)` keeps a value within a range, so 7 becomes 5, the upper end. `u8` implements `Ord`, and `clamp` is its provided method.
- `1.cmp(&2)` is `Less`: integers implement `Ord`, and `cmp` returns an `Ordering`.

## Two copies of one order

`partial_cmp` can also repeat `cmp`'s body:

```console runnable
$ sed -n '/^impl PartialOrd/,/^}/p' src/main.rs
impl PartialOrd for Task {
    fn partial_cmp(&self, other: &Task) -> Option<Ordering> {
        Some(other.priority.cmp(&self.priority).then(self.name.cmp(&other.name)))
    }
}
$ cargo clippy -q
warning: non-canonical implementation of `partial_cmp` on an `Ord` type
  --> src/main.rs:18:1
   |
18 | / impl PartialOrd for Task {
19 | |     fn partial_cmp(&self, other: &Task) -> Option<Ordering> {
20 | |         Some(other.priority.cmp(&self.priority).then(self.name.cmp(&other.name)))
21 | |     }
22 | | }
   | |_^
   |
   = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#non_canonical_partial_ord_impl
   = note: `#[warn(clippy::non_canonical_partial_ord_impl)]` on by default
help: change this to
   |
19 -     fn partial_cmp(&self, other: &Task) -> Option<Ordering> {
20 -         Some(other.priority.cmp(&self.priority).then(self.name.cmp(&other.name)))
21 -     }
19 +     fn partial_cmp(&self, other: &Task) -> Option<Ordering> { Some(self.cmp(other)) }
   |
```

- `sed -n '/^impl PartialOrd/,/^}/p'` prints the `PartialOrd` impl, from its first line to the next line that is a lone `}`.
- The two impls agree today, but they're two copies of one order. Clippy's `non_canonical_partial_ord_impl` warns, and its help replaces the body with `Some(self.cmp(other))`, which leaves one copy.
- Module 7's `derive_ord_xor_partial_ord` catches the other way to get two orders: a derived `PartialOrd` beside a hand-written `Ord`.

## An order that breaks the rules

A `cmp` that returns `Less` for every pair breaks the rules: `a < b` and `b < a` are both `true`.

```console runnable
$ cat src/main.rs
use std::cmp::Ordering;

#[derive(Debug, PartialEq, Eq)]
struct Score(u32);

impl Ord for Score {
    fn cmp(&self, _other: &Score) -> Ordering {
        Ordering::Less
    }
}

impl PartialOrd for Score {
    fn partial_cmp(&self, other: &Score) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

fn main() {
    let mut scores: Vec<Score> = (0..100).map(|n| Score(n * 7 % 100)).collect();
    scores.sort();
    println!("{:?}", &scores[..5]);
}
$ cargo run -q
[Score(93), Score(86), Score(79), Score(72), Score(65)]
```

- `(0..100).map(|n| Score(n * 7 % 100))` makes 100 scores from the numbers 0 to 99, out of order: `n * 7 % 100` reaches each of them once. `collect` gathers them into a `Vec`, and [[closures-and-iterators]] covers `map` and `collect` in full.
- `sort` ran, and the first five scores are 93, 86, 79, 72 and 65: not sorted, and not the order they started in either. Nothing said so.

`sort`'s docs, in the standard library's source:

```console runnable
$ grep -n -A2 'does not implement a \[total order\], the function$' "$(rustc --print sysroot)/lib/rustlib/src/rust/library/alloc/src/slice.rs" | head -3
75:    /// If the implementation of [`Ord`] for `T` does not implement a [total order], the function
76-    /// may panic; even if the function exits normally, the resulting order of elements in the slice
77-    /// is unspecified. See also the note on panicking below.
```

- "may panic; even if the function exits normally, the resulting order of elements in the slice is unspecified". The sorting code has a panic for some of these cases, with the message "user-provided comparison function does not correctly implement a total order", and this input didn't reach it.
- Either way, it's a logic error: wrong answers or a panic, never memory corrupted.

## Hash agrees with Eq

Module 7's rule, from the `Hash` docs: "k1 == k2 -> hash(k1) == hash(k2)". A `User` that is equal by its id alone must hash its id alone:

```console runnable
$ cat src/main.rs
use std::collections::HashSet;
use std::hash::{DefaultHasher, Hash, Hasher};

#[derive(Debug)]
struct User {
    id: u32,
    name: String,
}

impl PartialEq for User {
    fn eq(&self, other: &User) -> bool {
        self.id == other.id
    }
}

impl Eq for User {}

impl Hash for User {
    fn hash<H: Hasher>(&self, state: &mut H) {
        self.id.hash(state);
    }
}

fn hash_of<T: Hash>(value: &T) -> u64 {
    let mut hasher = DefaultHasher::new();
    value.hash(&mut hasher);
    hasher.finish()
}

fn main() {
    let a = User {
        id: 7,
        name: String::from("Ada"),
    };
    let b = User {
        id: 7,
        name: String::from("Ada Lovelace"),
    };
    println!(
        "equal: {}, same hash: {}",
        a == b,
        hash_of(&a) == hash_of(&b)
    );
    let mut users = HashSet::new();
    users.insert(a);
    users.insert(b);
    println!("{} user: {:?}", users.len(), users);
}
$ cargo run -q
warning: field `name` is never read
 --> src/main.rs:7:5
  |
5 | struct User {
  |        ---- field in this struct
6 |     id: u32,
7 |     name: String,
  |     ^^^^
  |
  = note: `User` has a derived impl for the trait `Debug`, but this is intentionally ignored during dead code analysis
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

equal: true, same hash: true
1 user: {User { id: 7, name: "Ada" }}
```

- `eq` compares `id`, and `hash` feeds only `id` to the hasher: the same field. Hashing `name` too would give two equal users different hashes, and a `HashSet` could keep both.
- `hash_of` hashes any `T: Hash`. `DefaultHasher::new()` makes the standard library's default hasher, `value.hash(&mut hasher)` feeds the value to it, and `finish` returns the hash, a `u64`.
- `a` and `b` have the same id and different names: `equal: true, same hash: true`.
- The set keeps one user, the first. Inserting `b` finds an equal user already there, and Module 7 showed that `insert` keeps the original.

## FromStr: what parse calls

Module 2 parsed text into numbers with `parse`, such as `"42".parse::<u8>()`. `parse` is generic over the type it returns, and its source shows what it calls:

```console runnable
$ grep -n -B1 -A3 'pub fn parse<F: FromStr>' "$(rustc --print sysroot)/lib/rustlib/src/rust/library/core/src/str/mod.rs"
2781-    #[stable(feature = "rust1", since = "1.0.0")]
2782:    pub fn parse<F: FromStr>(&self) -> Result<F, F::Err> {
2783-        FromStr::from_str(self)
2784-    }
2785-
```

- `parse<F: FromStr>(&self)` returns any `F` that implements `FromStr`, and `F::Err` is that impl's error type: `ParseIntError` for a `u8`.
- The body is one call, `FromStr::from_str(self)`. `parse` is `from_str` called from the other side, as `into` was `from`.

## FromStr for your own type

`FromStr` has one method, `from_str`, and an associated type, `Err`, as `TryFrom` has `Error`. A version such as `1.4.2`, in a new package, `parsing`:

```console runnable
$ cat src/main.rs
use std::fmt;
use std::str::FromStr;

#[derive(Debug, PartialEq)]
struct Version {
    major: u32,
    minor: u32,
    patch: u32,
}

impl FromStr for Version {
    type Err = String;

    fn from_str(s: &str) -> Result<Version, String> {
        let parts: Vec<&str> = s.split('.').collect();
        if parts.len() != 3 {
            return Err(format!("expected 3 numbers, found {}", parts.len()));
        }
        let number = |part: &str| part.parse::<u32>().map_err(|e| format!("{part:?}: {e}"));
        Ok(Version {
            major: number(parts[0])?,
            minor: number(parts[1])?,
            patch: number(parts[2])?,
        })
    }
}

impl fmt::Display for Version {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "{}.{}.{}", self.major, self.minor, self.patch)
    }
}

fn main() {
    println!("{:?}", "1.4.2".parse::<Version>());
    println!("{:?}", Version::from_str("1.4"));
    println!("{:?}", "1.x.2".parse::<Version>());
    let v: Version = "10.0.1".parse().unwrap();
    let back: Version = v.to_string().parse().unwrap();
    println!("{v} and back: {}", back == v);
}
$ cargo run -q
Ok(Version { major: 1, minor: 4, patch: 2 })
Err("expected 3 numbers, found 2")
Err("\"x\": invalid digit found in string")
10.0.1 and back: true
```

- `type Err = String;` picks the error type, and `from_str` takes a `&str` and returns `Result<Version, String>`.
- `s.split('.')` cuts the text at each dot, and `collect` gathers the pieces into a `Vec<&str>`. Anything but three pieces is an error.
- `number` is a closure that parses one piece into a `u32`. `map_err` turns the `ParseIntError` into a `String` that names the piece: `{part:?}` prints it in quotes, and `{e}` prints the error's message. `number(parts[0])?` returns that error from `from_str` at once.
- `"1.4.2".parse::<Version>()` and `Version::from_str("1.4")` make the same call. `from_str` needs `use std::str::FromStr;`, since a trait's methods can be called only where the trait is in scope. `parse` is a method of `str` itself, and needs no `use`.
- `"1.x.2"` fails on `x`. The quotes in the message print as `\"x\"`, because `{:?}` prints the whole `String` in quotes, and escapes the quotes inside it.
- The last lines parse `10.0.1`, print it with `Display`, and parse that text back: `back == v`. The `FromStr` docs: "Having both Display and FromStr implementations where the result of Display cannot be parsed with FromStr may surprise users."

A type without `FromStr` can't be parsed:

```console runnable
$ cat src/main.rs
struct Config {
    port: u16,
}

fn main() {
    let config = "port=80".parse::<Config>();
}
$ cargo build -q
error[E0277]: the trait bound `Config: FromStr` is not satisfied
 --> src/main.rs:6:28
  |
6 |     let config = "port=80".parse::<Config>();
  |                            ^^^^^ unsatisfied trait bound
  |
help: the trait `FromStr` is not implemented for `Config`
 --> src/main.rs:1:1
  |
1 | struct Config {
  | ^^^^^^^^^^^^^
  = help: the following other types implement trait `FromStr`:
            ByteString
            CString
            IpAddr
            Ipv4Addr
            Ipv6Addr
            NonZero<i128>
            NonZero<i16>
            NonZero<i32>
          and 32 others

For more information about this error, try `rustc --explain E0277`.
error: could not compile `parsing` (bin "parsing") due to 1 previous error
```

- E0277: "the trait bound `Config: FromStr` is not satisfied". `parse::<Config>()` needs `Config: FromStr`, the bound in `parse`'s signature.
- The help lists types that do implement it: `IpAddr` and its two versions parse IP addresses, `NonZero<i32>` parses an integer that isn't zero, and 32 more.

## Check yourself

```quiz
id: derive-bound
question: "`#[derive(Default)] struct Queue<T> { items: Vec<T> }`. Why is there no `Queue::<Job>::default()` when `Job` has no `Default`?"
options:
  - text: "The derive writes `impl<T: Default> Default for Queue<T>`, with a bound on every type parameter"
    correct: true
  - text: "A `Vec<Job>` has no default"
    why: "`Vec::default()` is an empty `Vec` for any `T`. The bound comes from the derive, not from the field."
  - text: "A generic type can't implement `Default`"
    why: "`impl<T> Default for Queue<T>` does, with no bound."
explain: "Writing the impl by hand leaves the bound out. rustc's help calls these \"imperfect derives\"."
```

```quiz
id: copy-clone
question: "`Point` is `Copy`. What should a hand-written `clone` return?"
options:
  - text: "`*self`: the same as a copy"
    correct: true
  - text: "A new `Point`, built field by field"
    why: "That's correct until a field changes, and then the two can drift apart. Clippy's `non_canonical_clone_impl` suggests `*self`."
  - text: "Anything: a copy doesn't call `clone`"
    why: "A copy doesn't call it, and that's why the two must agree: the docs say `let x = y.clone();` must be equivalent to `let x = *y;`."
explain: "Simplest of all is to derive both: `#[derive(Clone, Copy)]`."
```

```quiz
id: tolerance-eq
question: "Two `Meters` are `==` when they differ by less than 0.01. `a == b` and `b == c`, but `a != c`. Which rule of `PartialEq` is broken?"
options:
  - text: "Transitivity"
    correct: true
  - text: "Symmetry"
    why: "`(a - b).abs()` equals `(b - a).abs()`, so `a == b` and `b == a` always agree."
  - text: "Reflexivity"
    why: "That's `Eq`'s rule, `a == a`, and `Meters` keeps it for every number except NaN."
explain: "Equal values must be interchangeable. Compare with a tolerance in a function with its own name, and keep `==` exact."
```

```quiz
id: rhs-impl
question: "`Name` has `impl PartialEq<&str> for Name`. What does `\"Ada\" == name` do?"
options:
  - text: "Fails with E0277: it needs `PartialEq<Name>` for `&str`, a separate impl"
    correct: true
  - text: "Compiles, by swapping the sides"
    why: "`==` never swaps them. The help suggests swapping them in the source."
  - text: "Compiles, through the derived `PartialEq`"
    why: "The derived impl compares a `Name` with a `Name`."
explain: "Symmetry applies whenever both impls exist, and a type that compares with `&str` one way should usually do it both ways."
```

```quiz
id: cmp-agrees-with-eq
question: "`Task` derives `PartialEq`, which compares `priority` and `name`. Its `cmp` compares only `priority`. What's wrong?"
options:
  - text: "Two tasks with the same priority and different names are `Equal` by `cmp` but not `==`"
    correct: true
  - text: "Nothing: `Ord` and `PartialEq` are separate traits"
    why: "The docs tie them together: \"a == b if and only if partial_cmp(a, b) == Some(Equal)\", and `partial_cmp` is `Some(self.cmp(other))`."
  - text: "`<` is no longer transitive"
    why: "Comparing priorities alone is transitive. It's the agreement with `==` that breaks."
explain: "Compare the same fields in `eq` and `cmp`, or derive all four traits."
```

```quiz
id: broken-sort
question: "A `cmp` returns `Less` for every pair. What can `sort` do?"
options:
  - text: "Panic, or finish with the elements in an unspecified order"
    correct: true
  - text: "Refuse to compile"
    why: "The compiler checks the signature, not the answers. A broken order compiles."
  - text: "Read memory out of bounds"
    why: "A logic error never breaks memory safety: users of the trait must ensure \"such logic errors do not result in undefined behavior\"."
explain: "A broken order is a logic error: wrong answers, or a panic."
```

```quiz
id: hash-fields
question: "Two `User`s are `==` when their `id`s are equal. Which fields should `hash` feed to the hasher?"
options:
  - text: "`id` only"
    correct: true
  - text: "`id` and `name`"
    why: "Two users with one id and different names are equal, and would get different hashes, breaking \"k1 == k2 -> hash(k1) == hash(k2)\"."
  - text: "Any fields: a hash only speeds lookups up"
    why: "A `HashSet` looks only in the bucket the hash picks, so two equal values with different hashes are never compared."
explain: "Hash the fields `eq` compares, or fewer of them."
```

```quiz
id: parse-calls
question: "What does `\"1.4.2\".parse::<Version>()` call?"
options:
  - text: "`Version`'s `from_str`, through `FromStr`"
    correct: true
  - text: "`Version::try_from`"
    why: "`parse`'s body is `FromStr::from_str(self)`. `TryFrom<&str>` is another trait, which `parse` doesn't use."
  - text: "`Display`, in reverse"
    why: "`Display` only prints. Text is read back only by a `FromStr` written for the same format."
explain: "`parse` is generic: `parse<F: FromStr>(&self) -> Result<F, F::Err>`."
```

```command
id: clippy-explain-partial-ord
question: Print Clippy's explanation of the lint `non_canonical_partial_ord_impl`.
accept: [cargo clippy --explain non_canonical_partial_ord_impl]
pattern: '^cargo clippy --explain (clippy::)?non_canonical_partial_ord_impl$'
placeholder: cargo clippy …
```

## Practice

```task
id: defaults
title: Defaults that make sense
goal: |
  `~/lab/crates/settings` has the settings a server reads from its config file: a `Settings` struct, a `Level` for how much it logs, and `Recent<T>`, a list of the most recent items up to a limit. None of them has a default, so a config file that leaves out a field has nothing to fall back on. Give each one a `Default`:

  - `Settings::default()` is host `localhost`, port 8080, 4 workers, not verbose and level `Info`, so a config can write only what it changes: `Settings { port: 9000, ..Default::default() }`
  - `Level::default()` is `Info`
  - `Recent::default()` is empty, with a limit of 10, for items of any type, even a type that has no default of its own
hints:
  - "A derived `Default` gives each field its type's default: `\"\"`, `0`, `false`. These settings need other values, so `Settings` gets an `impl Default for Settings` written by hand."
  - "An enum can derive `Default` when one unit variant is marked with `#[default]`."
  - "A derived `Default` on `Recent<T>` would ask for `T: Default` and give a limit of 0. Write it by hand, with no bound: `impl<T> Default for Recent<T>`."
folder: /home/learner/lab/crates/settings
setup: |
  @include shared/common-std-traits.sh
checks:
  - name: The defaults pass the tests
    run: |
      sy-test /home/learner/lab/crates/settings <<'RS'
      use settings::{Level, Recent, Settings};

      #[test]
      fn settings() {
          let s = Settings::default();
          assert_eq!(s.host, "localhost");
          assert_eq!((s.port, s.workers, s.verbose, s.level), (8080, 4, false, Level::Info));
          let custom = Settings { port: 9000, verbose: true, ..Default::default() };
          assert_eq!(custom.host, "localhost");
          assert_eq!((custom.port, custom.workers, custom.verbose), (9000, 4, true));
      }

      #[test]
      fn level() {
          assert_eq!(Level::default(), Level::Info);
      }

      struct Job;

      #[test]
      fn recent_of_any_type() {
          let jobs: Recent<Job> = Recent::default();
          assert_eq!((jobs.items.len(), jobs.limit), (0, 10));
          let mut numbers: Recent<u32> = Recent::default();
          for n in 1..=12 {
              numbers.push(n);
          }
          assert_eq!(numbers.items, [3, 4, 5, 6, 7, 8, 9, 10, 11, 12]);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/settings
    expect: ok
solution: |
  cd /home/learner/lab/crates/settings
  cat > src/lib.rs <<'RS'
  /// How much a server logs, from least to most.
  #[derive(Debug, Clone, Copy, PartialEq, Default)]
  pub enum Level {
      Error,
      Warn,
      #[default]
      Info,
      Debug,
  }

  /// What a server reads from its config file. Every field has a default, for a file that
  /// leaves it out.
  #[derive(Debug, Clone, PartialEq)]
  pub struct Settings {
      pub host: String,
      pub port: u16,
      pub workers: u32,
      pub verbose: bool,
      pub level: Level,
  }

  impl Default for Settings {
      fn default() -> Settings {
          Settings {
              host: String::from("localhost"),
              port: 8080,
              workers: 4,
              verbose: false,
              level: Level::default(),
          }
      }
  }

  /// The most recent items, oldest first, up to a limit.
  #[derive(Debug)]
  pub struct Recent<T> {
      pub items: Vec<T>,
      pub limit: usize,
  }

  impl<T> Default for Recent<T> {
      fn default() -> Recent<T> {
          Recent {
              items: Vec::new(),
              limit: 10,
          }
      }
  }

  impl<T> Recent<T> {
      /// Adds an item, and drops the oldest one when there are more than `limit`.
      pub fn push(&mut self, item: T) {
          self.items.push(item);
          if self.items.len() > self.limit {
              self.items.remove(0);
          }
      }
  }
  RS
  cargo build
```

```task
id: an-order-of-your-own
title: The order of versions
goal: |
  `~/lab/crates/semver` has a `Version`: a major, minor and patch number, and a pre-release label for a version that isn't out yet, such as `beta` in 2.0.0-beta. It derives its order, which compares the fields top to bottom, and a derived order puts `None` before any `Some`, so 2.0.0 sorts before 2.0.0-beta. Semantic versioning says the opposite. Write the order by hand:

  - versions compare by major, then minor, then patch
  - a pre-release comes before the release it leads up to: 2.0.0-beta < 2.0.0, and still after every lower version: 1.9.9 < 2.0.0-alpha
  - two pre-releases of the same version compare by their labels, as text: alpha < beta < rc
  - `PartialOrd` agrees with `Ord`, and two versions are `==` exactly when `cmp` says `Equal`
hints:
  - "Take `PartialOrd` and `Ord` out of the derive: a derive is an impl, and a second impl is E0119. Keep `PartialEq`, `Eq` and `Hash` derived."
  - "In `cmp`, compare the numbers and chain them with `Ordering::then`: `self.major.cmp(&other.major).then(self.minor.cmp(&other.minor))…`. `then` uses its argument only when the first is `Equal`."
  - "The labels need a `match` on `(&self.pre, &other.pre)`: `(None, Some(_))` is a release against a pre-release, so `Greater`. Then `partial_cmp` is `Some(self.cmp(other))`."
folder: /home/learner/lab/crates/semver
setup: |
  @include shared/common-std-traits.sh
checks:
  - name: Version's order passes the tests
    run: |
      sy-test /home/learner/lab/crates/semver <<'RS'
      use semver::Version;
      use std::cmp::Ordering;

      fn v(major: u32, minor: u32, patch: u32) -> Version {
          Version::new(major, minor, patch)
      }

      fn pre(major: u32, minor: u32, patch: u32, label: &str) -> Version {
          Version::pre(major, minor, patch, label)
      }

      #[test]
      fn releases() {
          assert!(v(1, 4, 2) < v(1, 10, 0));
          assert!(v(2, 0, 0) > v(1, 99, 99));
          assert_eq!(v(1, 2, 3).cmp(&v(1, 2, 3)), Ordering::Equal);
      }

      #[test]
      fn pre_releases() {
          assert!(pre(2, 0, 0, "beta") < v(2, 0, 0));
          assert!(pre(2, 0, 0, "alpha") < pre(2, 0, 0, "beta"));
          assert!(v(1, 9, 9) < pre(2, 0, 0, "alpha"));
          assert_eq!(v(2, 0, 0).max(pre(2, 0, 0, "rc")), v(2, 0, 0));
      }

      #[test]
      fn sorting() {
          let mut versions = vec![v(2, 0, 0), pre(2, 0, 0, "rc"), v(1, 0, 0), pre(2, 0, 0, "alpha"), v(1, 10, 0)];
          versions.sort();
          assert_eq!(versions, [v(1, 0, 0), v(1, 10, 0), pre(2, 0, 0, "alpha"), pre(2, 0, 0, "rc"), v(2, 0, 0)]);
      }

      #[test]
      fn the_laws() {
          let all = [v(1, 0, 0), pre(1, 0, 0, "alpha"), pre(1, 0, 0, "beta"), v(0, 9, 0), v(1, 0, 0)];
          for a in &all {
              for b in &all {
                  assert_eq!(a.partial_cmp(b), Some(a.cmp(b)));
                  assert_eq!(a == b, a.cmp(b) == Ordering::Equal);
                  assert_eq!(a < b, b > a);
              }
          }
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/semver
    expect: ok
solution: |
  cd /home/learner/lab/crates/semver
  cat > src/lib.rs <<'RS'
  use std::cmp::Ordering;

  /// A version number as semantic versioning writes it: `1.4.2`, or `2.0.0-beta` for a
  /// pre-release of 2.0.0.
  #[derive(Debug, Clone, PartialEq, Eq, Hash)]
  pub struct Version {
      pub major: u32,
      pub minor: u32,
      pub patch: u32,
      pub pre: Option<String>,
  }

  impl Version {
      /// A release: `Version::new(1, 4, 2)` is 1.4.2.
      pub fn new(major: u32, minor: u32, patch: u32) -> Version {
          Version {
              major,
              minor,
              patch,
              pre: None,
          }
      }

      /// A pre-release: `Version::pre(2, 0, 0, "beta")` is 2.0.0-beta.
      pub fn pre(major: u32, minor: u32, patch: u32, label: &str) -> Version {
          Version {
              major,
              minor,
              patch,
              pre: Some(label.to_string()),
          }
      }
  }

  impl Ord for Version {
      fn cmp(&self, other: &Version) -> Ordering {
          let pre = match (&self.pre, &other.pre) {
              (None, None) => Ordering::Equal,
              (None, Some(_)) => Ordering::Greater,
              (Some(_), None) => Ordering::Less,
              (Some(a), Some(b)) => a.cmp(b),
          };
          self.major
              .cmp(&other.major)
              .then(self.minor.cmp(&other.minor))
              .then(self.patch.cmp(&other.patch))
              .then(pre)
      }
  }

  impl PartialOrd for Version {
      fn partial_cmp(&self, other: &Version) -> Option<Ordering> {
          Some(self.cmp(other))
      }
  }
  RS
  cargo build
```

```task
id: parse-and-display
title: Parse what you print
goal: |
  `~/lab/crates/timeofday` has a `Time` on a 24-hour clock, which displays as `09:05`, and an error type, `ParseTimeError`, with three variants. Nothing parses a `Time` yet. Implement `FromStr`, so that `"09:05".parse::<Time>()` works, and so that every time it displays parses back to the same time:

  - text with a colon between two numbers is a time: `09:05` and `9:05` are both 9:05
  - text without a colon fails with `NoColon`
  - an hour or a minute that isn't a number from 0 to 255 fails with `NotANumber`: `nine:05`, `9:` and `-1:00`
  - an hour past 23 or a minute past 59 fails with `OutOfRange`: `24:00` and `12:60`
hints:
  - "`impl FromStr for Time` with `type Err = ParseTimeError;` and `fn from_str(s: &str) -> Result<Time, ParseTimeError>`. `FromStr` is in `std::str`, so `use std::str::FromStr;`."
  - "`s.split_once(':')` gives `Some((hour, minute))`, or `None` with no colon. `ok_or(ParseTimeError::NoColon)?` turns that `None` into the error."
  - "`hour.parse::<u8>()` fails with a `ParseIntError`. `map_err(|_| ParseTimeError::NotANumber)?` turns it into yours. Check the ranges last, once both are numbers."
folder: /home/learner/lab/crates/timeofday
setup: |
  @include shared/common-std-traits.sh
checks:
  - name: Time parses and round-trips
    run: |
      sy-test /home/learner/lab/crates/timeofday <<'RS'
      use std::str::FromStr;
      use timeofday::{ParseTimeError, Time};

      #[test]
      fn times() {
          assert_eq!("09:05".parse::<Time>(), Ok(Time { hour: 9, minute: 5 }));
          assert_eq!("9:05".parse(), Ok(Time { hour: 9, minute: 5 }));
          assert_eq!("23:59".parse(), Ok(Time { hour: 23, minute: 59 }));
          assert_eq!(Time::from_str("0:00"), Ok(Time { hour: 0, minute: 0 }));
      }

      #[test]
      fn not_times() {
          assert_eq!("0905".parse::<Time>(), Err(ParseTimeError::NoColon));
          assert_eq!("nine:05".parse::<Time>(), Err(ParseTimeError::NotANumber));
          assert_eq!("9:".parse::<Time>(), Err(ParseTimeError::NotANumber));
          assert_eq!("-1:00".parse::<Time>(), Err(ParseTimeError::NotANumber));
          assert_eq!("24:00".parse::<Time>(), Err(ParseTimeError::OutOfRange));
          assert_eq!("12:60".parse::<Time>(), Err(ParseTimeError::OutOfRange));
      }

      #[test]
      fn round_trip() {
          for hour in 0..24 {
              for minute in [0, 7, 30, 59] {
                  let time = Time { hour, minute };
                  assert_eq!(time.to_string().parse(), Ok(time));
              }
          }
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/timeofday
    expect: ok
solution: |
  cd /home/learner/lab/crates/timeofday
  cat > src/lib.rs <<'RS'
  use std::fmt;
  use std::str::FromStr;

  /// A time of day on a 24-hour clock, which displays as `09:05`.
  #[derive(Debug, Clone, Copy, PartialEq)]
  pub struct Time {
      pub hour: u8,
      pub minute: u8,
  }

  impl fmt::Display for Time {
      fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
          write!(f, "{:02}:{:02}", self.hour, self.minute)
      }
  }

  /// Why a piece of text isn't a time.
  #[derive(Debug, PartialEq)]
  pub enum ParseTimeError {
      /// There's no `:` between the hour and the minute.
      NoColon,
      /// The hour or the minute isn't a whole number from 0 to 255.
      NotANumber,
      /// The hour is past 23, or the minute past 59.
      OutOfRange,
  }

  impl fmt::Display for ParseTimeError {
      fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
          match self {
              ParseTimeError::NoColon => write!(f, "a time is HH:MM, with a colon"),
              ParseTimeError::NotANumber => write!(f, "the hour and the minute must be numbers"),
              ParseTimeError::OutOfRange => write!(f, "the hour must be 0 to 23, the minute 0 to 59"),
          }
      }
  }

  impl FromStr for Time {
      type Err = ParseTimeError;

      fn from_str(s: &str) -> Result<Time, ParseTimeError> {
          let (hour, minute) = s.split_once(':').ok_or(ParseTimeError::NoColon)?;
          let hour: u8 = hour.parse().map_err(|_| ParseTimeError::NotANumber)?;
          let minute: u8 = minute.parse().map_err(|_| ParseTimeError::NotANumber)?;
          if hour > 23 || minute > 59 {
              return Err(ParseTimeError::OutOfRange);
          }
          Ok(Time { hour, minute })
      }
  }
  RS
  cargo build
```
