---
id: use-and-re-exports
title: use and re-exports
summary: "`use` binds a path to a short name for the rest of a module or block, like a symbolic link. Bring modules, functions and types into scope the idiomatic way, rename with `as` when two names collide, merge imports with braces and `self`, and see why a glob import is a risk. Then make an import public with `pub use`, a re-export that lets other crates reach an item by a path you choose, whatever the module tree looks like inside."
minutes: 35
objectives:
  - Bring a path into scope with `use`, and know that the name only exists in the module or block where the `use` is
  - Follow the idioms, the parent module for a function and the full path for a type, and resolve E0252 with parent modules or `as`
  - Merge imports with nested paths and `self`, and know what a glob import brings in and when it is ambiguous, E0659
  - Re-export items with `pub use` to give a library a flat public API, and read E0364
sources:
  - title: The Rust Programming Language, 7.4 Bringing Paths into Scope with the use Keyword
    url: https://doc.rust-lang.org/book/ch07-04-bringing-paths-into-scope-with-the-use-keyword.html
  - title: The Rust Reference, Use declarations
    url: https://doc.rust-lang.org/reference/items/use-declarations.html
resources:
  - title: Rust by Example, The use declaration
    url: https://doc.rust-lang.org/rust-by-example/mod/use.html
    kind: reference
    note: "`use` with `as`, at the top of a file and inside a block, where it shadows a name from outside."
  - title: The Rust Programming Language, 14.2 Exporting a Convenient Public API
    url: https://doc.rust-lang.org/book/ch14-02-publishing-to-crates-io.html#exporting-a-convenient-public-api
    kind: reference
    note: "The Book's longer example of `pub use`, and how re-exports show up in a crate's documentation."
---

## A shortcut to a path

Writing `crate::front_of_house::hosting::` before every call gets long. A `use` declaration makes a short name for a path once. In `~/lab/restaurant`, a library with a binary that calls `restaurant::eat_at_restaurant()`:

```console runnable
$ cat src/lib.rs
mod front_of_house {
    pub mod hosting {
        pub fn add_to_waitlist() {
            println!("added to the waitlist");
        }
    }
}

use crate::front_of_house::hosting;

pub fn eat_at_restaurant() {
    hosting::add_to_waitlist();
    hosting::add_to_waitlist();
}
$ cargo run -q
added to the waitlist
added to the waitlist
```

- `use crate::front_of_house::hosting;` makes `hosting` a name at the crate root that means `crate::front_of_house::hosting`.
- After it, `hosting::add_to_waitlist()` works at the root, as if `hosting` were defined there.
- The Book: "Adding use and a path in a scope is similar to creating a symbolic link in the filesystem." And: "Paths brought into scope with use also check privacy, like any other paths."

The Reference calls this a binding: "A use declaration creates one or more local name bindings synonymous with some other path." Local means it is not inherited: move `eat_at_restaurant` into a child module and the name is gone:

```console runnable
$ cat src/lib.rs
mod front_of_house {
    pub mod hosting {
        pub fn add_to_waitlist() {
            println!("added to the waitlist");
        }
    }
}

use crate::front_of_house::hosting;

pub mod customer {
    pub fn eat_at_restaurant() {
        hosting::add_to_waitlist();
    }
}
$ cargo build -q
error[E0433]: cannot find module or crate `hosting` in this scope
  --> src/lib.rs:13:9
   |
13 |         hosting::add_to_waitlist();
   |         ^^^^^^^ use of unresolved module or unlinked crate `hosting`
   |
   = help: if you wanted to use a crate named `hosting`, use `cargo add hosting` to add it to your `Cargo.toml`
help: consider importing this module through its public re-export
   |
12 +     use crate::hosting;
   |

warning: unused import: `crate::front_of_house::hosting`
 --> src/lib.rs:9:5
  |
9 | use crate::front_of_house::hosting;
  |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |
  = note: `#[warn(unused_imports)]` (part of `#[warn(unused)]`) on by default

For more information about this error, try `rustc --explain E0433`.
error: could not compile `restaurant` (lib) due to 1 previous error; 1 warning emitted
```

- [E0433](https://doc.rust-lang.org/error_codes/E0433.html), "cannot find module or crate \`hosting\` in this scope". The `use` made `hosting` a name in the root module, and `customer` is a different module with its own names.
- The warning is the other half: the `use` in the root is now unused.
- The `help` offers `use crate::hosting;` inside `customer`. That works because the private `use` put `hosting` into the root module, where descendants can see it, so `super::hosting::add_to_waitlist()` works too. The Book's simplest fix is to move the `use` into `customer`.

`use` also works inside a function body, and then the name exists only in that block:

```console runnable
$ cat src/lib.rs
pub fn eat_at_restaurant() {
    use std::cmp::max;
    println!("{}", max(3, 9));
}

pub fn close() {
    println!("{}", max(1, 2));
}
$ cargo build -q
error[E0425]: cannot find function `max` in this scope
 --> src/lib.rs:7:20
  |
7 |     println!("{}", max(1, 2));
  |                    ^^^ not found in this scope
  |
help: consider importing this function
  |
1 + use std::cmp::max;
  |

For more information about this error, try `rustc --explain E0425`.
error: could not compile `restaurant` (lib) due to 1 previous error
```

[E0425](https://doc.rust-lang.org/error_codes/E0425.html), "cannot find function \`max\` in this scope": the `use` is inside `eat_at_restaurant`, and `close` is outside it.

## What to import: the idioms

A `use` can go all the way to the function:

```console runnable
$ cat src/lib.rs
mod front_of_house {
    pub mod hosting {
        pub fn add_to_waitlist() {
            println!("added to the waitlist");
        }
    }
}

use crate::front_of_house::hosting::add_to_waitlist;

pub fn eat_at_restaurant() {
    add_to_waitlist();
}
$ cargo run -q
added to the waitlist
```

It works, but the Book calls `use crate::front_of_house::hosting;` and then `hosting::add_to_waitlist()` "the idiomatic way to bring a function into scope": "Specifying the parent module when calling the function makes it clear that the function isn't locally defined". A bare `add_to_waitlist()` reads as if it were defined in this file.

For structs, enums and other types, the idiom is the other way: the full path to the type.

```console runnable
$ cat src/lib.rs
use std::collections::HashMap;

pub fn eat_at_restaurant() {
    let mut tables = HashMap::new();
    tables.insert(1, "Ana");
    tables.insert(2, "Bo");
    println!("table 2 is {}", tables[&2]);
}
$ cargo run -q
table 2 is Bo
```

- `use std::collections::HashMap;` then `HashMap::new()`, not `collections::HashMap::new()`. `HashMap` is a key-to-value map from the standard library, the next module's subject; `tables[&2]` looks up key 2.
- The Book: "There's no strong reason behind this idiom: It's just the convention that has emerged".

The exception is two items with the same name. `std::fmt` and `std::io` both have a `Result`:

```console runnable
$ cat src/lib.rs
use std::fmt::Result;
use std::io::Result;

fn function1() -> Result {
    Ok(())
}

fn function2() -> Result<()> {
    Ok(())
}

pub fn eat_at_restaurant() {
    println!("{:?} {:?}", function1(), function2());
}
$ cargo build -q
error[E0252]: the name `Result` is defined multiple times
 --> src/lib.rs:2:5
  |
1 | use std::fmt::Result;
  |     ---------------- previous import of the type `Result` here
2 | use std::io::Result;
  |     ^^^^^^^^^^^^^^^ `Result` reimported here
  |
  = note: `Result` must be defined only once in the type namespace of this module
help: you can use `as` to change the binding name of the import
  |
2 | use std::io::Result as OtherResult;
  |                     ++++++++++++++

warning: unused import: `std::io::Result`
 --> src/lib.rs:2:5
  |
2 | use std::io::Result;
  |     ^^^^^^^^^^^^^^^
  |
  = note: `#[warn(unused_imports)]` (part of `#[warn(unused)]`) on by default

error[E0107]: type alias takes 0 generic arguments but 1 generic argument was supplied
  --> src/lib.rs:8:19
   |
 8 | fn function2() -> Result<()> {
   |                   ^^^^^^---- help: remove the unnecessary generics
   |                   |
   |                   expected 0 generic arguments
   |
note: type alias defined here, with 0 generic parameters
  --> /home/learner/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu/lib/rustlib/src/rust/library/core/src/fmt/mod.rs:74:10
   |
74 | pub type Result = result::Result<(), Error>;
   |          ^^^^^^

Some errors have detailed explanations: E0107, E0252.
For more information about an error, try `rustc --explain E0107`.
error: could not compile `restaurant` (lib) due to 2 previous errors; 1 warning emitted
```

- [E0252](https://doc.rust-lang.org/error_codes/E0252.html), "the name \`Result\` is defined multiple times". A module can hold one type named `Result`; the second `use` would be another. The `help` suggests renaming with `as`.
- [E0107](https://doc.rust-lang.org/error_codes/E0107.html) follows from the first: with the second import refused, `Result` means `std::fmt::Result`, which takes no generic argument, so `Result<()>` is wrong. The note shows its definition, inside the standard library's source in the toolchain.
- The warning says the refused import is unused.

One fix, the idiom for this case, is to import the parent modules and write `fmt::Result` and `io::Result`:

```console runnable
$ cat src/lib.rs
use std::fmt;
use std::io;

fn function1() -> fmt::Result {
    Ok(())
}

fn function2() -> io::Result<()> {
    Ok(())
}

pub fn eat_at_restaurant() {
    println!("{:?} {:?}", function1(), function2());
}
$ cargo run -q
Ok(()) Ok(())
```

The other is `as`, which gives the import a new local name:

```console runnable
$ cat src/lib.rs
use std::fmt::Result;
use std::io::Result as IoResult;

fn function1() -> Result {
    Ok(())
}

fn function2() -> IoResult<()> {
    Ok(())
}

pub fn eat_at_restaurant() {
    println!("{:?} {:?}", function1(), function2());
}
$ cargo run -q
Ok(()) Ok(())
```

- `use std::io::Result as IoResult;` binds `IoResult` to `std::io::Result`. The name `Result` is left for `std::fmt::Result`.
- The Book: both ways "are considered idiomatic, so the choice is up to you!"

## Nested paths, self and unused imports

Imports that share a prefix can share a line. The common part comes first, then braces around the parts that differ:

```console runnable
$ cat src/lib.rs
use std::cmp::{max, min};
use std::collections::{self, BTreeMap};

pub fn eat_at_restaurant() {
    let mut menu = BTreeMap::new();
    menu.insert("soup", 4);
    menu.insert("bread", 2);
    let mut seen = collections::HashSet::new();
    seen.insert("soup");
    println!("{menu:?}, {} seen", seen.len());
    println!("max {}, min {}", max(4, 2), min(4, 2));
}
$ cargo run -q
{"bread": 2, "soup": 4}, 1 seen
max 4, min 2
```

- `use std::cmp::{max, min};` is `use std::cmp::max;` and `use std::cmp::min;` in one declaration.
- `use std::collections::{self, BTreeMap};` brings in `BTreeMap` and, through `self`, the module `collections` itself. `collections::HashSet` then works without a `use` of its own. `self` inside braces means the path before the braces.
- `BTreeMap` is a map that keeps its keys in order, so `bread` prints before `soup`; `HashSet` holds unique values. The next module covers both.

An import that nothing uses is a warning, not an error:

```console runnable
$ head -2 src/lib.rs
use std::cmp::{Ordering, max, min};
use std::collections::{self, BTreeMap};
$ cargo build -q
warning: unused import: `Ordering`
 --> src/lib.rs:1:16
  |
1 | use std::cmp::{Ordering, max, min};
  |                ^^^^^^^^
  |
  = note: `#[warn(unused_imports)]` (part of `#[warn(unused)]`) on by default
```

- "unused import: \`Ordering\`", pointing at the one name in the braces that is unused. It costs nothing at run time, but it tells the reader the code needs something it doesn't.
- `Ordering` comes first in the braces because `cargo fmt` sorts names there, capitalized types before lowercase functions.

## Glob imports

`*` at the end of a path imports every public item in it:

```console runnable
$ cat src/lib.rs
use std::collections::*;

pub fn eat_at_restaurant() {
    let mut menu = BTreeMap::new();
    menu.insert("soup", 4);
    let mut queue = VecDeque::new();
    queue.push_back("Ana");
    println!("{menu:?} {queue:?}");
}
$ cargo run -q
{"soup": 4} ["Ana"]
```

- `use std::collections::*;` brings in `BTreeMap`, `VecDeque` and every other public name in `std::collections`.
- The Book's warning: "Glob can make it harder to tell what names are in scope and where a name used in your program was defined." A new version of the module can add a name that collides with yours.

Two globs that bring the same name are fine until the name is used:

```console runnable
$ cat src/lib.rs
mod lunch {
    pub fn special() -> &'static str {
        "soup"
    }
}

mod dinner {
    pub fn special() -> &'static str {
        "roast"
    }
}

use dinner::*;
use lunch::*;

pub fn eat_at_restaurant() {
    println!("{}", special());
}
$ cargo build -q
error[E0659]: `special` is ambiguous
  --> src/lib.rs:17:20
   |
17 |     println!("{}", special());
   |                    ^^^^^^^ ambiguous name
   |
   = note: ambiguous because of multiple glob imports of a name in the same module
note: `special` could refer to the function imported here
  --> src/lib.rs:13:5
   |
13 | use dinner::*;
   |     ^^^^^^^^^
   = help: consider adding an explicit import of `special` to disambiguate
note: `special` could also refer to the function imported here
  --> src/lib.rs:14:5
   |
14 | use lunch::*;
   |     ^^^^^^^^
   = help: consider adding an explicit import of `special` to disambiguate

warning: unused import: `lunch::*`
  --> src/lib.rs:14:5
   |
14 | use lunch::*;
   |     ^^^^^^^^
   |
   = note: `#[warn(unused_imports)]` (part of `#[warn(unused)]`) on by default

For more information about this error, try `rustc --explain E0659`.
error: could not compile `restaurant` (lib) due to 1 previous error; 1 warning emitted
```

- [E0659](https://doc.rust-lang.org/error_codes/E0659.html), "\`special\` is ambiguous": both globs bring a `special`, and the notes name each import.
- The `help` is the fix: an explicit `use lunch::special;`, or paths `lunch::special()` and `dinner::special()`.
- The warning calls `lunch::*` unused: with the name ambiguous, the compiler counted only one of the two imports as used.

An item defined in the module wins over a glob:

```console runnable
$ cat src/lib.rs
mod lunch {
    pub fn special() -> &'static str {
        "soup"
    }

    pub fn drink() -> &'static str {
        "water"
    }
}

use lunch::*;

fn special() -> &'static str {
    "the chef's choice"
}

pub fn eat_at_restaurant() {
    println!("{} with {}", special(), drink());
}
$ cargo run -q
warning: function `special` is never used
 --> src/lib.rs:2:12
  |
2 |     pub fn special() -> &'static str {
  |            ^^^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

the chef's choice with water
```

- The local `fn special` hides the `special` that `lunch::*` brings. The Reference: "Items and named imports are allowed to shadow names from glob imports in the same namespace."
- So `special()` is the chef's choice, `drink()` still comes from the glob, and `lunch::special` is dead code.
- The silence is the risk: nothing says that `special` here is not `lunch::special`. Globs are common in one place, test modules, which use `use super::*;` to see everything they test.

## Re-exporting with pub use

A `use` is private to its module, like any item. The binary can't go through it:

```console runnable
$ cat src/lib.rs
mod front_of_house {
    pub mod hosting {
        pub fn add_to_waitlist() {
            println!("added to the waitlist");
        }
    }
}

use crate::front_of_house::hosting;

pub fn eat_at_restaurant() {
    hosting::add_to_waitlist();
}
$ cat src/main.rs
fn main() {
    restaurant::hosting::add_to_waitlist();
}
$ cargo build -q
error[E0603]: module `hosting` is private
 --> src/main.rs:2:17
  |
2 |     restaurant::hosting::add_to_waitlist();
  |                 ^^^^^^^  --------------- function `add_to_waitlist` is not publicly re-exported
  |                 |
  |                 private module
  |
note: the module `hosting` is defined here
 --> src/lib.rs:9:5
  |
9 | use crate::front_of_house::hosting;
  |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0603`.
error: could not compile `restaurant` (bin "restaurant") due to 1 previous error
```

- E0603, "module \`hosting\` is private", and the note points at the `use` line: to other crates, the import is a private item of the library's root.
- "function \`add_to_waitlist\` is not publicly re-exported" names the fix: `pub use`.

```console runnable
$ sed -n 9,13p src/lib.rs
pub use crate::front_of_house::hosting;

pub fn eat_at_restaurant() {
    hosting::add_to_waitlist();
}
$ cargo run -q
added to the waitlist
```

- `pub use crate::front_of_house::hosting;` makes `hosting` a public name at the root. The binary reaches `restaurant::hosting::add_to_waitlist()`, though `front_of_house` is still private.
- The Reference: "A public use declaration can therefore redirect some public name to a different target definition: even a definition with a private canonical path, inside a different module."

The Book's reason for re-exports: "Re-exporting is useful when the internal structure of your code is different from how programmers calling your code would think about the domain." The code is organized by front and back of house; a customer wants a flat menu. Items, braces and `as` work the same in `pub use`:

```console runnable
$ cat src/lib.rs
mod front_of_house {
    pub mod hosting {
        pub fn add_to_waitlist() {
            println!("added to the waitlist");
        }
    }
}

mod back_of_house {
    pub struct Breakfast {
        pub toast: String,
    }

    pub enum Appetizer {
        Soup,
        Salad,
    }
}

pub use back_of_house::{Appetizer, Breakfast};
pub use front_of_house::hosting::add_to_waitlist as join_waitlist;
$ cat src/main.rs
use restaurant::{Appetizer, Breakfast};

fn main() {
    restaurant::join_waitlist();
    let meal = Breakfast {
        toast: String::from("Rye"),
    };
    let starter = Appetizer::Soup;
    match starter {
        Appetizer::Soup => println!("soup, then {} toast", meal.toast),
        Appetizer::Salad => println!("salad, then {} toast", meal.toast),
    }
}
$ cargo run -q
added to the waitlist
soup, then Rye toast
```

- `pub use back_of_house::{Appetizer, Breakfast};` puts both types at the root, so the binary writes `use restaurant::{Appetizer, Breakfast};` and never sees `back_of_house`.
- `pub use … add_to_waitlist as join_waitlist;` re-exports the function under a new public name. Other crates call `restaurant::join_waitlist()`.
- The enum's variants come with it: `Appetizer::Soup` works through the re-exported name.

The original path stays private. A re-export adds a public path; it doesn't open the modules on the old one:

```console runnable
$ cat src/main.rs
fn main() {
    restaurant::back_of_house::Appetizer::Salad;
}
$ cargo build -q
error[E0603]: module `back_of_house` is private
 --> src/main.rs:2:17
  |
2 |     restaurant::back_of_house::Appetizer::Salad;
  |                 ^^^^^^^^^^^^^             ----- unit variant `Salad` is not publicly re-exported
  |                 |
  |                 private module
  |
note: the module `back_of_house` is defined here
 --> src/lib.rs:9:1
  |
9 | mod back_of_house {
  | ^^^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0603`.
error: could not compile `restaurant` (bin "restaurant") due to 1 previous error
```

"module \`back_of_house\` is private", and the label says that the variant `Salad` "is not publicly re-exported" by this path. The re-export at the root is the only public way in.

A re-export can't make an item more public than it is:

```console runnable
$ cat src/lib.rs
mod front_of_house {
    pub mod hosting {
        pub(crate) fn add_to_waitlist() {}
    }
}

pub use front_of_house::hosting::add_to_waitlist;
$ cargo build -q
error[E0364]: `add_to_waitlist` is only public within the crate, and cannot be re-exported outside
 --> src/lib.rs:7:9
  |
7 | pub use front_of_house::hosting::add_to_waitlist;
  |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |
note: consider marking `add_to_waitlist` as `pub` in the imported module
 --> src/lib.rs:7:9
  |
7 | pub use front_of_house::hosting::add_to_waitlist;
  |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

warning: unused import: `front_of_house::hosting::add_to_waitlist`
 --> src/lib.rs:7:9
  |
7 | pub use front_of_house::hosting::add_to_waitlist;
  |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  |
  = note: `#[warn(unused_imports)]` (part of `#[warn(unused)]`) on by default

For more information about this error, try `rustc --explain E0364`.
error: could not compile `restaurant` (lib) due to 1 previous error; 1 warning emitted
```

- [E0364](https://doc.rust-lang.org/error_codes/E0364.html), "\`add_to_waitlist\` is only public within the crate, and cannot be re-exported outside". The function is `pub(crate)`, and `pub use` would hand it to other crates.
- The note gives the fix if the function should be public: mark it `pub` where it is defined. The import counts as unused because it failed.

## use paths start where the use is

Since the 2018 edition, a path in `use` is read like any other path: from the current module, or from `crate`, `self`, `super` or a crate name.

```console runnable
$ cat src/lib.rs
mod front_of_house {
    pub fn welcome() -> &'static str {
        "welcome"
    }

    pub mod hosting {
        use self::tables::count;
        use super::welcome;

        pub fn greet() {
            println!("{}, {} tables free", welcome(), count());
        }

        mod tables {
            pub fn count() -> u32 {
                4
            }
        }
    }
}

pub use front_of_house::hosting::greet;
$ cargo run -q
welcome, 4 tables free
```

- `use self::tables::count;` starts in the current module, `hosting`, and goes down to its child `tables`.
- `use super::welcome;` starts in the parent, `front_of_house`.
- `pub use front_of_house::hosting::greet;` at the root is relative to the root, and re-exports `greet` from two modules down.

## Check yourself

```quiz
id: use-scope
question: "`use crate::kitchen::oven;` is at the top of `src/lib.rs`. A function in `mod dining` calls `oven::bake()`. What happens?"
options:
  - text: "E0433: `oven` is a name in the root module, and `dining` is a different module"
    correct: true
  - text: "It compiles: a `use` at the top of a file applies to the whole file"
    why: "A `use` binds a name in the module it is in; child modules have their own names."
  - text: "E0603: `oven` is private"
    why: "Privacy is not the problem; `dining` has no name `oven` at all. `super::oven` would work."
explain: "A `use` creates a binding in its own module or block; code in another module needs its own `use` or a path such as `super::oven`."
```

```quiz
id: idioms
question: "Which pair follows the Book's idioms?"
options:
  - text: "`use std::collections::HashMap;` with `HashMap::new()`, and `use crate::kitchen::oven;` with `oven::bake()`"
    correct: true
  - text: "`use std::collections;` with `collections::HashMap::new()`, and `use crate::kitchen::oven::bake;` with `bake()`"
    why: "That is backwards: types by their full path, functions through their parent module."
  - text: "`use std::collections::*;` with `HashMap::new()`, and `use crate::kitchen::*;` with `oven::bake()`"
    why: "Globs hide where names come from; the Book keeps them for tests and preludes."
explain: "A function called through its module shows it is not local; a type is imported by its full path, unless two types share a name."
```

```quiz
id: same-name
question: "`use std::fmt::Result;` and `use std::io::Result;` in one module fail with E0252. Which change does not fix it?"
options:
  - text: "Move the second `use` below the first function"
    correct: true
  - text: "`use std::io::Result as IoResult;`"
    why: "That fixes it: the second import gets a different name."
  - text: "`use std::fmt;` and `use std::io;`, then write `fmt::Result` and `io::Result`"
    why: "That fixes it: each `Result` is reached through its module."
explain: "A module can hold one binding for each name; where in the file the `use` sits doesn't matter."
```

```quiz
id: glob-shadow
question: "A module has `use lunch::*;`, where `lunch` has a public `fn special`, and also defines its own `fn special`. What does `special()` call?"
options:
  - text: "The module's own `special`; an item shadows a name from a glob"
    correct: true
  - text: "`lunch::special`, because the `use` comes first"
    why: "Order doesn't matter; items and named imports always win over globs."
  - text: "Nothing: E0659, `special` is ambiguous"
    why: "Ambiguity is for two globs that bring the same name, not for a glob and an item."
explain: "Glob imports are weakest: a local item or an explicit `use` of the same name hides them, with no warning."
```

```quiz
id: re-export
question: "`mod internal { pub fn helper() {} }` and `pub use internal::helper;` are in a library `tools`. What can another crate write?"
options:
  - text: "`tools::helper()`, but not `tools::internal::helper()`"
    correct: true
  - text: "Both paths"
    why: "`internal` is still private; the re-export adds a path, it doesn't open the old one."
  - text: "Neither: `helper` is in a private module"
    why: "`pub use` can re-export a public item even when its own path goes through a private module."
explain: "A re-export is a new public name for the item; the canonical path keeps its privacy."
```

```quiz
id: self-inside-braces
question: "`use std::collections::{self, BTreeMap};` — what does the `self` bring in?"
options:
  - text: "The module `collections` itself, so `collections::HashSet` works with no further `use`, alongside `BTreeMap` by its own name"
    correct: true
  - text: "The current module, which is then reachable as `collections`"
    correct: false
  - text: "Nothing: `self` in braces is a no-op kept for compatibility"
    correct: false
  - text: "Every public item of `collections`, as a glob would"
    correct: false
explain: "`self` inside braces means the path written before the braces. It is how one declaration imports both a module and a name out of it."
```

```command
id: explain-e0252
question: Ask the compiler to explain E0252, the error for two imports that bind the same name.
accept: [rustc --explain E0252]
pattern: '^rustc --explain E0252$'
placeholder: rustc …
```

## Practice

```task
id: import-the-modules
title: Import the modules
goal: |
  `~/lab/crates/geometry`'s `main` writes `geometry::shapes::` in front of every call. Add one `use` declaration that brings both modules, `circle` and `square`, into scope, and call the functions through them, as `circle::area(1.5)`, the Book's idiom for functions. `main` must print the same four lines, and the word `shapes` must not appear inside `main`.
hints:
  - "Both modules are in `geometry::shapes`, so one `use` with braces can name both."
  - "`use geometry::shapes::{circle, square};`"
  - "Then every call loses its `geometry::shapes::` prefix and keeps its module name."
folder: /home/learner/lab/crates/geometry
setup: |
  @include shared/imports.sh
checks:
  - name: cargo run prints the four measurements
    run: sy-run /home/learner/lab/crates/geometry
    expect: |
      circle area 7.07
      circle circumference 9.42
      square area 9.00
      square perimeter 12.00
  - name: one use declaration
    run: grep -c '^use ' /home/learner/lab/crates/geometry/src/main.rs
    expect: "1"
  - name: main has no shapes paths
    run: sed -n '/^fn main/,$p' /home/learner/lab/crates/geometry/src/main.rs | grep -c shapes
    expect: "0"
  - name: the calls go through circle and square
    run: grep -o -E '\b(circle|square)::[a-z]+\(' /home/learner/lab/crates/geometry/src/main.rs | wc -l
    expect: "4"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/geometry
    expect: ok
solution: |
  cd /home/learner/lab/crates/geometry
  cat > src/main.rs <<'RS'
  use geometry::shapes::{circle, square};

  fn main() {
      println!("circle area {:.2}", circle::area(1.5));
      println!("circle circumference {:.2}", circle::circumference(1.5));
      println!("square area {:.2}", square::area(3.0));
      println!("square perimeter {:.2}", square::perimeter(3.0));
  }
  RS
  cargo build
```

```task
id: replace-the-globs
title: Replace the globs
goal: |
  `~/lab/crates/measure`'s `main` imports `measure::metric::*` and `measure::imperial::*`, and both modules have a `Length` and a `describe`, so the names are ambiguous and nothing builds. Replace the globs with explicit imports: both `Length` types by name, renamed with `as` to `MetricLength` and `ImperialLength`, and the two modules, for their `describe` functions and `imperial::from_metric`. Don't change the library. The program must print `400.0 m` and `1312.3 ft`.
hints:
  - "Build first, and read which names E0659 calls ambiguous."
  - "`use measure::metric::{self, Length as MetricLength};` brings the module and the renamed type in one line; the same for `imperial`."
  - "`metric::describe(&track)` and `imperial::describe(&in_feet)` say which `describe` each call means."
folder: /home/learner/lab/crates/measure
setup: |
  @include shared/imports.sh
checks:
  - name: cargo run prints both lengths
    run: sy-run /home/learner/lab/crates/measure
    expect: |
      400.0 m
      1312.3 ft
  - name: no glob import is left
    run: grep -c -F '*' /home/learner/lab/crates/measure/src/main.rs
    expect: "0"
  - name: both Length types are renamed with as
    run: grep -o -E 'Length as (MetricLength|ImperialLength)' /home/learner/lab/crates/measure/src/main.rs | sort -u | wc -l
    expect: "2"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/measure
    expect: ok
solution: |
  cd /home/learner/lab/crates/measure
  cat > src/main.rs <<'RS'
  use measure::imperial::{self, Length as ImperialLength};
  use measure::metric::{self, Length as MetricLength};

  fn main() {
      let track = MetricLength { meters: 400.0 };
      let in_feet: ImperialLength = imperial::from_metric(&track);
      println!("{}", metric::describe(&track));
      println!("{}", imperial::describe(&in_feet));
  }
  RS
  cargo build
```

```task
id: flatten-the-api
title: Flatten the API
goal: |
  `~/lab/crates/recipes`'s binary builds a `recipes::Ingredient` and calls `recipes::bake`: the flat API the library is meant to have. But `bake` lives in the private module `internal::oven`, and `Ingredient` in `pantry`. Re-export both at the library's root with `pub use`, keeping `internal` private, so that the binary builds unchanged and prints `bread baked for 30 minutes`.
hints:
  - "The binary is another crate: read its errors, E0422 and E0425, as names missing at the library's root."
  - "`pub use` in `src/lib.rs` adds a public name at the root for an item defined deeper."
  - "`pub use internal::oven::bake;` and `pub use pantry::Ingredient;`"
folder: /home/learner/lab/crates/recipes
setup: |
  @include shared/imports.sh
checks:
  - name: cargo run bakes the bread
    run: sy-run /home/learner/lab/crates/recipes
    expect: "bread baked for 30 minutes"
  - name: internal stays private
    run: grep -c -E '^mod internal' /home/learner/lab/crates/recipes/src/lib.rs
    expect: "1"
  - name: other crates use the flat paths
    run: |
      sy-test /home/learner/lab/crates/recipes <<'RS'
      #[test]
      fn flat_api() {
          let rye = recipes::Ingredient {
              name: String::from("rye"),
          };
          assert_eq!(recipes::bake(&rye, 5), "rye baked for 5 minutes");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/recipes
    expect: ok
solution: |
  cd /home/learner/lab/crates/recipes
  cat >> src/lib.rs <<'RS'

  pub use internal::oven::bake;
  pub use pantry::Ingredient;
  RS
  cargo build
```
