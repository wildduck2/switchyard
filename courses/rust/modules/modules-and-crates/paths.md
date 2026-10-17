---
id: paths
title: Paths
summary: "A path names an item by the modules that lead to it, joined with `::`. It starts at the crate root with `crate`, at another crate with that crate's name, or where the code is: a name in the current module, `self` or `super`. Write each kind, see which one breaks when code moves, and tell the three errors a bad path gives: E0433 for a module that isn't there, E0425 for a missing function, E0603 for one that is there but private."
minutes: 30
objectives:
  - Write absolute paths, starting with `crate` or a crate's name, and relative paths, starting with a name, `self` or `super`
  - Predict which of the two breaks when the caller moves, and which when the caller and the item move together
  - Tell E0433, E0425 and E0603 apart, and fix each at its cause
  - Reach associated functions through paths that go through a type, and use `Self` inside an `impl`
sources:
  - title: The Rust Programming Language, 7.3 Paths for Referring to an Item in the Module Tree
    url: https://doc.rust-lang.org/book/ch07-03-paths-for-referring-to-an-item-in-the-module-tree.html
  - title: The Rust Reference, Paths
    url: https://doc.rust-lang.org/reference/paths.html
resources:
  - title: Rust by Example, super and self
    url: https://doc.rust-lang.org/rust-by-example/mod/super.html
    kind: reference
    note: "A short program that calls same-named functions through `self::`, `super::` and a plain name, to show which one each path reaches."
  - title: The Edition Guide, Path and module system changes
    url: https://doc.rust-lang.org/edition-guide/rust-2018/path-changes.html
    kind: reference
    note: "How paths changed in the 2018 edition: `crate::` for the current crate, `::` only for other crates."
---

## Absolute and relative paths

The last lesson called functions by paths without saying much about them. A path is the way to name an item somewhere in the module tree, like a path to a file in a folder tree. The Book:

- "An absolute path is the full path starting from a crate root; for code from an external crate, the absolute path begins with the crate name, and for code from the current crate, it starts with the literal crate."
- "A relative path starts from the current module and uses self, super, or an identifier in the current module."

Both are names joined with `::`. In `~/lab/restaurant`, a library with a `src/main.rs` that calls `restaurant::eat_at_restaurant()`, here is every kind in one file:

```console runnable
$ cat src/lib.rs
fn deliver_order() {
    println!("order delivered");
}

mod front_of_house {
    pub mod hosting {
        pub fn add_to_waitlist() {
            println!("added to the waitlist");
        }

        pub fn seat_at_table() {
            self::add_to_waitlist();
            super::serving::take_order();
            super::super::deliver_order();
        }
    }

    pub mod serving {
        pub fn take_order() {
            println!("order taken");
        }
    }
}

pub fn eat_at_restaurant() {
    // Absolute path
    crate::front_of_house::hosting::add_to_waitlist();
    // Relative path
    front_of_house::hosting::seat_at_table();
}
$ cargo run -q
added to the waitlist
added to the waitlist
order taken
order delivered
```

- `crate::front_of_house::hosting::add_to_waitlist()` is absolute. `crate` is the root of this crate's module tree, then each module down to the function. The Book compares it to a file path starting with `/`.
- `front_of_house::hosting::seat_at_table()` is relative. `eat_at_restaurant` is at the root, where `front_of_house` is defined, so the path starts with that name.
- `self::add_to_waitlist()` starts at the current module, `hosting`. `self::` is optional here; plain `add_to_waitlist()` means the same.
- `super::serving::take_order()` starts at the parent of the current module: `super` is `front_of_house`, which has `serving`. The Book: "This is like starting a filesystem path with the .. syntax".
- `super::super::deliver_order()` goes up twice, from `hosting` to `front_of_house` to `crate`. The Reference: "super may be repeated several times after the first super or self to refer to ancestor modules."
- `deliver_order` is private at the root, and `seat_at_table` may still call it: the root is its ancestor.

The output follows the calls: the absolute call adds to the waitlist, then `seat_at_table` adds again, takes the order and delivers it.

## Which path breaks when code moves

The two kinds break in different situations. Move `eat_at_restaurant` into a module, `dining`, and leave `front_of_house` where it is:

```console runnable
$ cat src/lib.rs
mod front_of_house {
    pub mod hosting {
        pub fn add_to_waitlist() {
            println!("added to the waitlist");
        }
    }
}

pub mod dining {
    pub fn eat_at_restaurant() {
        // Absolute path
        crate::front_of_house::hosting::add_to_waitlist();
        // Relative path
        front_of_house::hosting::add_to_waitlist();
    }
}
$ cargo build -q
error[E0433]: cannot find module or crate `front_of_house` in this scope
  --> src/lib.rs:14:9
   |
14 |         front_of_house::hosting::add_to_waitlist();
   |         ^^^^^^^^^^^^^^ use of unresolved module or unlinked crate `front_of_house`
   |
   = help: if you wanted to use a crate named `front_of_house`, use `cargo add front_of_house` to add it to your `Cargo.toml`
help: consider importing this module
   |
10 +     use crate::front_of_house::hosting;
   |
help: if you import `hosting`, refer to it directly
   |
14 -         front_of_house::hosting::add_to_waitlist();
14 +         hosting::add_to_waitlist();
   |

For more information about this error, try `rustc --explain E0433`.
error: could not compile `restaurant` (lib) due to 1 previous error
```

- The absolute path still works: it starts at `crate`, and `front_of_house` is still at the root.
- The relative path fails, [E0433](https://doc.rust-lang.org/error_codes/E0433.html): "cannot find module or crate \`front_of_house\` in this scope". It now starts in `dining`, and `dining` has no `front_of_house`.
- The `help` lines suggest a `use` declaration, which the next lesson covers, and point out the other reading, a crate named `front_of_house` that was never added. Neither is the fix here: the path starts in the wrong place.

Now move both, `front_of_house` and `eat_at_restaurant`, into `customer_experience`:

```console runnable
$ cat src/lib.rs
pub mod customer_experience {
    mod front_of_house {
        pub mod hosting {
            pub fn add_to_waitlist() {
                println!("added to the waitlist");
            }
        }
    }

    pub fn eat_at_restaurant() {
        // Absolute path
        crate::front_of_house::hosting::add_to_waitlist();
        // Relative path
        front_of_house::hosting::add_to_waitlist();
    }
}
$ cargo build -q
error[E0433]: cannot find `front_of_house` in the crate root
  --> src/lib.rs:12:16
   |
12 |         crate::front_of_house::hosting::add_to_waitlist();
   |                ^^^^^^^^^^^^^^ could not find `front_of_house` in the crate root
   |
help: consider importing this module
   |
 2 +     use crate::customer_experience::front_of_house::hosting;
   |
help: if you import `hosting`, refer to it directly
   |
12 -         crate::front_of_house::hosting::add_to_waitlist();
12 +         hosting::add_to_waitlist();
   |

For more information about this error, try `rustc --explain E0433`.
error: could not compile `restaurant` (lib) due to 1 previous error
```

- This time the relative path works: `front_of_house` is still in the same module as its caller.
- The absolute path fails: "cannot find \`front_of_house\` in the crate root". The module is now `crate::customer_experience::front_of_house`.

So an absolute path survives when the caller moves on its own, and a relative path survives when the caller and the item move together. The Book's choice: "Our preference in general is to specify absolute paths because it's more likely we'll want to move code definitions and item calls independently of each other." `super` is the exception it argues for: code that belongs with its parent module and will move with it.

## Where self, super and crate can go

Each keyword has a place in a path. `super` above the root:

```console runnable
$ cat src/lib.rs
fn deliver_order() {}

pub fn eat_at_restaurant() {
    super::deliver_order();
}
$ cargo build -q
error[E0433]: too many leading `super` keywords within `crate`
 --> src/lib.rs:4:5
  |
4 |     super::deliver_order();
  |     ^^^^^ this `super` would go above the crate root

For more information about this error, try `rustc --explain E0433`.
error: could not compile `restaurant` (lib) due to 1 previous error
```

E0433 again, "too many leading \`super\` keywords within \`crate\`": the root has no parent, so `super` "would go above the crate root".

`crate` anywhere but the start:

```console runnable
$ cat src/lib.rs
mod front_of_house {
    pub fn add_to_waitlist() {}
}

pub fn eat_at_restaurant() {
    front_of_house::crate::front_of_house::add_to_waitlist();
}
$ cargo build -q
error[E0433]: `crate` in paths can only be used in start position
 --> src/lib.rs:6:21
  |
6 |     front_of_house::crate::front_of_house::add_to_waitlist();
  |                     ^^^^^ can only be used in path start position

For more information about this error, try `rustc --explain E0433`.
error: could not compile `restaurant` (lib) due to 1 previous error
```

"\`crate\` in paths can only be used in start position". The Reference states the rules: `crate` only as the first segment; `super` only in the leading segments, "possibly after an initial self segment"; `self` first, or last, as in `use` declarations.

## Three errors, three causes

A path can fail because a module on the way isn't there, because the item at the end isn't there, or because something on the way is private. Each has its own code. A module misspelled:

```console runnable
$ cat src/lib.rs
mod front_of_house {
    pub mod hosting {
        pub fn add_to_waitlist() {}
    }
}

pub fn eat_at_restaurant() {
    front_of_house::hostng::add_to_waitlist();
}
$ cargo build -q
error[E0433]: cannot find `hostng` in `front_of_house`
 --> src/lib.rs:8:21
  |
8 |     front_of_house::hostng::add_to_waitlist();
  |                     ^^^^^^ could not find `hostng` in `front_of_house`

For more information about this error, try `rustc --explain E0433`.
error: could not compile `restaurant` (lib) due to 1 previous error
```

E0433, "cannot find \`hostng\` in \`front_of_house\`". E0433 is about a step in the middle of the path: a module, crate or type that the next `::` would look inside. No suggestion this time; the fix is the spelling.

A function misspelled at the end of a good path:

```console runnable
$ sed -n 7,9p src/lib.rs
pub fn eat_at_restaurant() {
    front_of_house::hosting::add_to_wait_list();
}
$ cargo build -q
error[E0425]: cannot find function `add_to_wait_list` in module `front_of_house::hosting`
 --> src/lib.rs:8:30
  |
3 |         pub fn add_to_waitlist() {}
  |         ------------------------ similarly named function `add_to_waitlist` defined here
...
8 |     front_of_house::hosting::add_to_wait_list();
  |                              ^^^^^^^^^^^^^^^^
  |
help: a function with a similar name exists
  |
8 -     front_of_house::hosting::add_to_wait_list();
8 +     front_of_house::hosting::add_to_waitlist();
  |

For more information about this error, try `rustc --explain E0425`.
error: could not compile `restaurant` (lib) due to 1 previous error
```

- [E0425](https://doc.rust-lang.org/error_codes/E0425.html), "cannot find function \`add_to_wait_list\` in module \`front_of_house::hosting\`". The path reached `hosting`; the last name is the problem.
- The note points at a "similarly named function", and the `help` shows the corrected line, with `-` for the old line and `+` for the new.

The third, [E0603](https://doc.rust-lang.org/error_codes/E0603.html), was the last lesson's: every name on the path exists, but one of them is private to the caller. Fix it at the cause it names:

- E0433: a module on the way is missing or misspelled, or the path starts in the wrong place. Fix the path.
- E0425: the item at the end is missing or misspelled. Fix the name.
- E0603: the path is right and the item is private. Use a public way in, such as a public function that calls it, or change the item's visibility if the item should be open to the caller.

## Paths from another crate

In `src/main.rs`, the library is another crate, and its name starts an absolute path to it. `std` is a crate too:

```console runnable
$ cat src/main.rs
fn main() {
    restaurant::eat_at_restaurant();
    ::restaurant::eat_at_restaurant();
    println!("{}", std::cmp::max(3, 7));
}
$ cargo run -q
eating
eating
7
```

- `restaurant::eat_at_restaurant()` starts with the crate name, as the Book says for "code from an external crate".
- `::restaurant::eat_at_restaurant()` is the same call. A leading `::` means a crate name follows, never a module of this crate; it is rarely needed, only when a local name hides a crate's.
- `std::cmp::max(3, 7)` is an absolute path into the standard library: the crate `std`, its module `cmp`, its function `max`.

`crate` always means the crate the code is in. In the binary, that is the binary:

```console runnable
$ cat src/main.rs
fn main() {
    crate::eat_at_restaurant();
}
$ cargo build -q
error[E0425]: cannot find function `eat_at_restaurant` in the crate root
 --> src/main.rs:2:12
  |
2 |     crate::eat_at_restaurant();
  |            ^^^^^^^^^^^^^^^^^ not found in the crate root

For more information about this error, try `rustc --explain E0425`.
error: could not compile `restaurant` (bin "restaurant") due to 1 previous error
```

E0425, "cannot find function \`eat_at_restaurant\` in the crate root": `crate::` in `src/main.rs` is the binary's root, and the function is in the library. From the binary, the library's root is `restaurant::`.

## Paths through a type

A path can go through a type to reach the type's associated functions, the ones defined in its `impl`. Inside an `impl`, `Self` stands for the type:

```console runnable
$ cat src/lib.rs
pub mod back_of_house {
    pub struct Order {
        pub table: u32,
    }

    impl Order {
        pub fn new(table: u32) -> Self {
            Self { table }
        }

        pub fn for_the_bar() -> Self {
            Self::new(0)
        }
    }
}

pub fn eat_at_restaurant() {
    let order = back_of_house::Order::new(4);
    let drinks = crate::back_of_house::Order::for_the_bar();
    println!("tables {} and {}", order.table, drinks.table);
}
$ cat src/main.rs
fn main() {
    restaurant::eat_at_restaurant();
}
$ cargo run -q
tables 4 and 0
```

- `back_of_house::Order::new(4)` is a relative path: a module, a type, then the associated function `new`.
- `crate::back_of_house::Order::for_the_bar()` is the absolute path to another one.
- `Self { table }` and `Self::new(0)`: inside `impl Order`, `Self` is `Order`. The Reference: "In an implementation, it refers to the type being implemented." `Self` can only start a path.
- `String::from` and `Vec::new` are paths of the same shape, a type then a function.

## Check yourself

```quiz
id: absolute-or-relative
question: "In `crate::a::b`, a function calls `crate::c::f()`. Which call is the same, written relative to where the function is?"
options:
  - text: "`super::super::c::f()`"
    correct: true
  - text: "`super::c::f()`"
    why: "`super` from `b` is `a`, and `c` is not in `a`."
  - text: "`self::c::f()`"
    why: "`self` is `b`, the current module, which has no `c`."
explain: "From `crate::a::b`, the first `super` is `a` and the second is `crate`, where `c` is."
```

```quiz
id: which-survives
question: "`eat` at the root calls `crate::kitchen::cook()` and `kitchen::cook()`. You move `eat` alone into a new module `dining`. Which call still compiles?"
options:
  - text: "`crate::kitchen::cook()`, the absolute path"
    correct: true
  - text: "`kitchen::cook()`, the relative path"
    why: "It now starts in `dining`, which has no `kitchen`: E0433."
  - text: "Both"
    why: "A relative path depends on where the caller is, and the caller moved."
explain: "An absolute path starts at the root, so it survives when the caller moves; a relative path survives only when the caller and the item move together."
```

```quiz
id: which-error
question: "`front_of_house::hosting::seat()` fails with E0425, \"cannot find function `seat` in module `front_of_house::hosting`\". What is wrong?"
options:
  - text: "`hosting` was found, but it has no function named `seat`"
    correct: true
  - text: "`hosting` is private"
    why: "That would be E0603, naming `hosting` as private."
  - text: "`front_of_house` does not exist"
    why: "That would be E0433, at the first segment; this error got as far as `hosting`."
explain: "E0433 is a step on the way that can't be found, E0425 a missing item at the end, E0603 an item that exists but is private."
```

```quiz
id: crate-in-binary
question: "A package `shop` has `src/lib.rs` with `pub fn open()`. Which call works in `src/main.rs`?"
options:
  - text: "`shop::open()`"
    correct: true
  - text: "`crate::open()`"
    why: "`crate` is the binary's own root, which has no `open`: E0425."
  - text: "`super::open()`"
    why: "The binary's root has no parent: too many leading `super` keywords, E0433."
explain: "The library is another crate; its name starts an absolute path to it."
```

```quiz
id: self-type
question: "Inside `impl Order { … }`, what does `Self::new(0)` call?"
options:
  - text: "`Order::new(0)`"
    correct: true
  - text: "A function `new` in the current module"
    why: "That is `self::new(0)`, lowercase: `self` is the module, `Self` the type."
  - text: "The `new` of whatever type is in scope"
    why: "`Self` is always the type of the `impl` it is written in."
explain: "`Self` in an `impl` is the type being implemented, so `Self::new` is that type's associated function."
```

```quiz
id: where-the-keywords-go
question: "Which of these is a path the compiler accepts?"
options:
  - text: "`crate::front_of_house::add_to_waitlist()` — `crate` may only be the first segment, and `super` may only lead, so neither can appear in the middle"
    correct: true
  - text: "`super::deliver_order()` written at the crate root"
    correct: false
  - text: "`front_of_house::crate::front_of_house::add_to_waitlist()`"
    correct: false
  - text: "`front_of_house::super::add_to_waitlist()`"
    correct: false
explain: "Both of the refused forms are E0433: one would go above the crate root, which has no parent, and the other puts `crate` where only a module name belongs."
```

```command
id: explain-e0433
question: Ask the compiler to explain E0433, the error for a path that goes through a module or crate that can't be found.
accept: [rustc --explain E0433]
pattern: '^rustc --explain E0433$'
placeholder: rustc …
```

## Practice

```task
id: fix-the-garden-paths
title: Fix the garden's paths
goal: |
  `~/lab/crates/garden` is a library and a binary. The library does not build: three paths in it are wrong, each in a different way. Fix the paths, and only the paths: don't add or remove any `pub`, and don't move any item. The program must print the three harvest lines.
hints:
  - "Build and read the three errors. Each names the path segment it could not find, and where it looked."
  - "`super` in `vegetables` is `plants`, and `log` is not in `plants`. `crate::log` works from anywhere, as `carrots` shows."
  - "`vegetables` is inside `plants`, not at the root; `fruit` is at the root, not inside `plants`, so from `plants` it is `super::fruit` or `crate::fruit`."
folder: /home/learner/lab/crates/garden
setup: |
  @include shared/paths.sh
checks:
  - name: cargo run prints the harvest
    run: sy-run /home/learner/lab/crates/garden
    expect: |
      [garden] carrots
      [garden] beans
      [garden] apples
  - name: no pub was added or removed
    run: grep -c -w pub /home/learner/lab/crates/garden/src/lib.rs
    expect: "6"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/garden
    expect: ok
solution: |
  cd /home/learner/lab/crates/garden
  sed -i -e 's/super::log("beans")/crate::log("beans")/' \
    -e 's/crate::vegetables::carrots()/self::vegetables::carrots()/' \
    -e 's/self::fruit::apples()/super::fruit::apples()/' src/lib.rs
  cargo build
```

```task
id: make-billing-movable
title: Make billing movable
goal: |
  In `~/lab/crates/ledger`, the module `billing` calls its own functions by absolute paths, `crate::billing::…`, so every move of the module breaks it. Move `billing` into a new public module `shop`, so that the program calls `ledger::shop::billing::invoice::line(150)`. Write the paths inside `billing` relative to where they are, with `super` or `self` or a plain name, so that no path in the library starts with `crate`. It must still print `net 150, total 180`.
hints:
  - "Wrap the whole module: `pub mod shop { pub mod billing { … } }`, and change the call in `main`."
  - "From `invoice`, `tax_rate` is in the parent module: `super::tax_rate()`."
  - "`total` is in the same module as `line`: `total(net)` or `self::total(net)`."
folder: /home/learner/lab/crates/ledger
setup: |
  @include shared/paths.sh
checks:
  - name: cargo run prints the invoice line
    run: sy-run /home/learner/lab/crates/ledger
    expect: "net 150, total 180"
  - name: billing is at shop::billing
    run: |
      sy-test /home/learner/lab/crates/ledger <<'RS'
      #[test]
      fn moved_into_shop() {
          assert_eq!(ledger::shop::billing::invoice::total(100), 120);
          assert_eq!(ledger::shop::billing::invoice::line(100), "net 100, total 120");
      }
      RS
    expect: ok
  - name: no path starts with crate
    run: grep -c 'crate::' /home/learner/lab/crates/ledger/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/ledger
    expect: ok
solution: |
  cd /home/learner/lab/crates/ledger
  cat > src/lib.rs <<'RS'
  pub mod shop {
      pub mod billing {
          pub fn tax_rate() -> u32 {
              20
          }

          pub mod invoice {
              pub fn total(net: u32) -> u32 {
                  net + net * super::tax_rate() / 100
              }

              pub fn line(net: u32) -> String {
                  format!("net {net}, total {}", self::total(net))
              }
          }
      }
  }
  RS
  sed -i 's/ledger::billing::invoice::line/ledger::shop::billing::invoice::line/' src/main.rs
  cargo build
```

```task
id: three-errors-three-fixes
title: Three errors, three fixes
goal: |
  `~/lab/crates/clinic` is one file, `src/main.rs`, with a module `clinic` and a `main` that makes three calls into it. Each call fails with a different error code. Fix `main` so it prints `ana checked in`, `ana examined` and `ana charged`, without changing anything inside `mod clinic`. In particular `examine` stays private: `doctors` already has a public function for it.
hints:
  - "E0433 names a module that does not exist: compare the spelling with the module tree."
  - "E0425 names a function that is not in `billing`: read what `billing` does have."
  - "E0603 means the path is right but the function is private: `doctors::see` calls `examine` for you."
folder: /home/learner/lab/crates/clinic
setup: |
  @include shared/paths.sh
checks:
  - name: cargo run prints the three steps
    run: sy-run /home/learner/lab/crates/clinic
    expect: |
      ana checked in
      ana examined
      ana charged
  - name: examine is still private
    run: grep -c -E '^ +fn examine' /home/learner/lab/crates/clinic/src/main.rs
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/clinic
    expect: ok
solution: |
  cd /home/learner/lab/crates/clinic
  sed -i -e 's/clinic::recepton::check_in/clinic::reception::check_in/' \
    -e 's/clinic::doctors::examine("ana")/clinic::doctors::see("ana")/' \
    -e 's/clinic::billing::charge_patient/clinic::billing::charge/' src/main.rs
  cargo build
```
