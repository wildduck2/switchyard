---
id: modules-in-files
title: Modules in files
summary: "`mod name;` with a semicolon instead of a body tells the compiler the module's body is in another file, `name.rs`, and a child module's file goes in a folder named after its parent. Split the restaurant across files, read E0583 when a file is missing and E0761 when a module has two, meet the older `mod.rs` names, and see why `mod` is not an include: a file is compiled once for every `mod` that declares it."
minutes: 30
objectives:
  - Move a module's body into its own file, declared with `mod name;`, and read E0583 when the file is missing
  - Put a child module's file in a folder named after its parent, and know the older `mod.rs` names and E0761
  - Know that only declared files are compiled, and that `mod` is not an include, so each file is declared once and reached by its path
  - Load a module from another file with `#[path]`, and know why it is rare
sources:
  - title: The Rust Programming Language, 7.5 Separating Modules into Different Files
    url: https://doc.rust-lang.org/book/ch07-05-separating-modules-into-different-files.html
  - title: The Rust Reference, Modules
    url: https://doc.rust-lang.org/reference/items/modules.html
resources:
  - title: Rust by Example, File hierarchy
    url: https://doc.rust-lang.org/rust-by-example/mod/split.html
    kind: reference
    note: "A crate split into folders and files, with `mod` declarations at each level and the output of `tree`."
  - title: The Cargo Book, Package Layout
    url: https://doc.rust-lang.org/cargo/guide/project-layout.html
    kind: reference
    note: "Where Cargo looks for each kind of target, and where a binary made of several files keeps its modules."
---

## Moving a module out of the crate root

So far every module has had its body in braces, all in one file. In `~/lab/restaurant`, a library with a binary that calls `restaurant::eat_at_restaurant()`, the whole module tree is in `src/lib.rs`:

```console runnable
$ cat src/lib.rs
mod front_of_house {
    pub mod hosting {
        pub fn add_to_waitlist() {
            println!("added to the waitlist");
        }
    }
}

pub use crate::front_of_house::hosting;

pub fn eat_at_restaurant() {
    hosting::add_to_waitlist();
}
$ cargo run -q
added to the waitlist
```

To move `front_of_house` out, replace its body, the braces and everything between them, with a semicolon. `mod front_of_house;` still declares the module; the semicolon says its body is in another file. Before that file exists:

```console runnable
$ cat src/lib.rs
mod front_of_house;

pub use crate::front_of_house::hosting;

pub fn eat_at_restaurant() {
    hosting::add_to_waitlist();
}
$ cargo build -q
error[E0583]: file not found for module `front_of_house`
 --> src/lib.rs:1:1
  |
1 | mod front_of_house;
  | ^^^^^^^^^^^^^^^^^^^
  |
  = help: to create the module `front_of_house`, create file "src/front_of_house.rs" or "src/front_of_house/mod.rs"
  = note: if there is a `mod front_of_house` elsewhere in the crate already, import it with `use crate::...` instead

For more information about this error, try `rustc --explain E0583`.
error: could not compile `restaurant` (lib) due to 1 previous error
```

- [E0583](https://doc.rust-lang.org/error_codes/E0583.html), `file not found for module`, points at the declaration.
- The `help` line names the two files the compiler tried: `src/front_of_house.rs` and `src/front_of_house/mod.rs`. Both are in `src/`, the folder of the file that has the declaration.
- The `note` is about a mistake later in this lesson: if the module already exists somewhere in the crate, reach it with a path instead of declaring it again.

Put the body in `src/front_of_house.rs`:

```console runnable
$ cat src/front_of_house.rs
pub mod hosting {
    pub fn add_to_waitlist() {
        println!("added to the waitlist");
    }
}
$ cargo run -q
added to the waitlist
```

- The file holds what was between the braces, without `mod front_of_house { … }` around it. The file is the body; the module's name comes from the declaration in `src/lib.rs`.
- The Book: "The compiler knows to look in this file because it came across the module declaration in the crate root with the name front_of_house."
- Nothing else changed. `pub use crate::front_of_house::hosting;` and the call in `eat_at_restaurant` are the same, because the module tree is the same: only where its source text lives has moved.

## A child module's file

`hosting` is still inline, inside `src/front_of_house.rs`. Move it the same way: `pub mod hosting;` in `src/front_of_house.rs`, and the body in a file. `hosting` is a child of `front_of_house`, so its file goes in a folder named after the parent, `src/front_of_house/hosting.rs`:

```console runnable
$ cat src/front_of_house.rs
pub mod hosting;
$ cat src/front_of_house/hosting.rs
pub fn add_to_waitlist() {
    println!("added to the waitlist");
}
$ find src -type f | sort
src/front_of_house.rs
src/front_of_house/hosting.rs
src/lib.rs
src/main.rs
$ cargo run -q
added to the waitlist
```

- `find src -type f` lists every file under `src`, one per line; `-type f` leaves out the folders, and `sort` puts the list in order.
- `src/front_of_house.rs` and the folder `src/front_of_house/` sit side by side: the file is the module's body, and the folder holds its children's files.
- The output is unchanged; `hosting` is still `crate::front_of_house::hosting`.

```diagram module-files
```

The diagram puts the module tree beside the files. Each module's file is found from its declaration: `src/lib.rs`, the crate root, declares `front_of_house`, whose body is `src/front_of_house.rs`; that file declares `hosting`, whose body is in the `front_of_house` folder. The Reference: "Ancestor module path components are directories, and the module's contents are in a file with the name of the module plus the .rs extension."

Put `hosting.rs` straight in `src/` instead, with `src/front_of_house.rs` still saying `pub mod hosting;`:

```console runnable
$ find src -type f | sort
src/front_of_house.rs
src/hosting.rs
src/lib.rs
src/main.rs
$ cargo build -q
error[E0583]: file not found for module `hosting`
 --> src/front_of_house.rs:1:1
  |
1 | pub mod hosting;
  | ^^^^^^^^^^^^^^^^
  |
  = help: to create the module `hosting`, create file "src/front_of_house/hosting.rs" or "src/front_of_house/hosting/mod.rs"
  = note: if there is a `mod hosting` elsewhere in the crate already, import it with `use crate::...` instead

For more information about this error, try `rustc --explain E0583`.
error: could not compile `restaurant` (lib) due to 1 previous error
```

- The same E0583, now pointing at `src/front_of_house.rs:1`, where `pub mod hosting;` is.
- The help names `src/front_of_house/hosting.rs` and `src/front_of_house/hosting/mod.rs`. `src/hosting.rs` is not even considered: it is where a module `crate::hosting`, declared in the crate root, would live.
- The Book: "If we instead put hosting.rs in the src directory, the compiler would expect the hosting.rs code to be in a hosting module declared in the crate root and not declared as a child of the front_of_house module."

## The older name: mod.rs

Both help messages named a second file, `mod.rs` in a folder named after the module. That is the naming Rust used before version 1.30, and it is still accepted. Here are the same modules with `src/front_of_house.rs` moved to `src/front_of_house/mod.rs`:

```console runnable
$ find src -type f | sort
src/front_of_house/hosting.rs
src/front_of_house/mod.rs
src/lib.rs
src/main.rs
$ cargo run -q
added to the waitlist
```

- The module tree and the output are the same. `front_of_house`'s body is now `src/front_of_house/mod.rs`, and its child `hosting` is still `src/front_of_house/hosting.rs`, next to it.
- The Reference: "Prior to rustc 1.30, using mod.rs files was the way to load a module with nested children. It is encouraged to use the new naming convention as it is more consistent, and avoids having many files named mod.rs within a project." Many older crates still use `mod.rs`, so expect to read both.
- The Book allows a mix: "Using a mix of both styles for different modules in the same project is allowed but might be confusing for people navigating your project."

One module can't have both. Copy `src/front_of_house/mod.rs` to `src/front_of_house.rs`, so both names exist, and build:

```console runnable
$ find src -type f | sort
src/front_of_house.rs
src/front_of_house/hosting.rs
src/front_of_house/mod.rs
src/lib.rs
src/main.rs
$ cargo build -q
```

`cargo build -q` printed nothing, but that is not a success: Cargo didn't run the compiler. Cargo decides whether a crate needs building again from the files the last build read, and a new file that build never read doesn't make the crate out of date. `touch` sets a file's modification time to now, which Cargo does notice:

```console runnable
$ touch src/lib.rs
$ cargo build -q
error[E0761]: file for module `front_of_house` found at both "src/front_of_house.rs" and "src/front_of_house/mod.rs"
 --> src/lib.rs:1:1
  |
1 | mod front_of_house;
  | ^^^^^^^^^^^^^^^^^^^
  |
  = help: delete or rename one of them to remove the ambiguity

For more information about this error, try `rustc --explain E0761`.
error: could not compile `restaurant` (lib) due to 1 previous error
```

- [E0761](https://doc.rust-lang.org/error_codes/E0761.html): the file for `front_of_house` was `found at both "src/front_of_house.rs" and "src/front_of_house/mod.rs"`.
- The help: `delete or rename one of them to remove the ambiguity`. The Reference says it directly: "It is not allowed to have both util.rs and util/mod.rs."

From here on, `src/front_of_house/mod.rs` is deleted and `src/front_of_house.rs` stays.

## Only declared files are compiled

Cargo doesn't compile every `.rs` file in `src`. It hands the compiler the crate root, and the compiler loads another file only when a `mod` declaration asks for it. A file that isn't Rust at all shows this:

```console runnable
$ cat src/back_of_house.rs
pub fn cook_order() {
    this is not Rust at all
}
$ find src -type f | sort
src/back_of_house.rs
src/front_of_house.rs
src/front_of_house/hosting.rs
src/lib.rs
src/main.rs
$ touch src/lib.rs
$ cargo build -q
```

- `src/back_of_house.rs` is in `src`, and nothing says `mod back_of_house;`, so it isn't part of any crate. The build is clean, even after the `touch` makes Cargo run the compiler.
- So a file you forget to declare is never checked, linted or tested; the compiler doesn't know it exists.

Declare it, with `mod back_of_house;` as the second line of `src/lib.rs`:

```console runnable
$ head -3 src/lib.rs
mod front_of_house;
mod back_of_house;

$ cargo build -q
error: expected one of `!`, `.`, `::`, `;`, `?`, `{`, `}`, or an operator, found `is`
 --> src/back_of_house.rs:2:10
  |
2 |     this is not Rust at all
  |          ^^ expected one of 8 possible tokens

error: could not compile `restaurant` (lib) due to 1 previous error
```

- `head -3` prints the first three lines; the third is the empty line after the declarations.
- Now the file is part of the library, and the parser stops at line 2 of it: `this is not Rust at all` is not a statement, and `is` is the first word that can't continue one.

The broken file and its declaration are removed before the next section.

## mod is not an include

The Book: "you only need to load a file using a mod declaration once in your module tree. … In other words, mod is not an "include" operation that you may have seen in other programming languages."

`src/main.rs` is a crate root too, of the binary crate. Declare `front_of_house` there as well:

```console runnable
$ cat src/main.rs
mod front_of_house;

fn main() {
    restaurant::eat_at_restaurant();
}
$ cargo build -q
warning: function `add_to_waitlist` is never used
 --> src/front_of_house/hosting.rs:1:8
  |
1 | pub fn add_to_waitlist() {
  |        ^^^^^^^^^^^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default
```

- `mod front_of_house;` in `src/main.rs` found the same files, `src/front_of_house.rs` and `src/front_of_house/hosting.rs`, since `main.rs` is in `src/` as well, and compiled them a second time, as a module of the binary.
- The binary never calls its copy, so the compiler warns that `add_to_waitlist` `is never used`, pointing at `src/front_of_house/hosting.rs`. The library's copy is called by `eat_at_restaurant`, so the library has no warning.
- The two copies are two different modules, `front_of_house::hosting` in the binary and `restaurant::front_of_house::hosting` in the library. When a module defines a type, its two copies define two different types with the same name, and passing one where the other is expected is [E0308](https://doc.rust-lang.org/error_codes/E0308.html), mismatched types. The third practice task starts from that error.

The fix is a path, not a second `mod`. The binary reaches the library's modules through `restaurant::`, as `main` already does. Inside one crate, every file reaches a module by its path from where it was declared, such as `crate::front_of_house::hosting`.

The same file rules apply to every crate root, with one Cargo detail: Cargo treats each file in `src/bin` as its own binary, so a module file there would be taken for a binary without a `main`. The Cargo Book: "If a binary, example, bench, or integration test consists of multiple source files, place a main.rs file along with the extra modules within a subdirectory of the src/bin, examples, benches, or tests directory."

## Choosing the file: `#[path]`

The `path` attribute on a `mod` declaration names the file to load, in place of the one the module's name implies:

```console runnable
$ cat src/rooms/kitchen.rs
pub fn cook_order() {
    println!("order cooked");
}
$ cat src/lib.rs
mod front_of_house;

#[path = "rooms/kitchen.rs"]
mod back_of_house;

pub use crate::front_of_house::hosting;

pub fn eat_at_restaurant() {
    hosting::add_to_waitlist();
    back_of_house::cook_order();
}
$ cargo run -q
added to the waitlist
order cooked
```

- `#[path = "rooms/kitchen.rs"]` loads `back_of_house` from `src/rooms/kitchen.rs`. The path is relative to the folder of the file with the declaration, `src/`.
- The module is still named `back_of_house`, and code reaches it as `back_of_house::cook_order()`; the file's name plays no part in paths.
- A reader can no longer find the module's file from its name, so `#[path]` is rare in practice. The Reference has the full rules, including how paths work inside an inline module.

## Check yourself

```quiz
id: child-file
question: "`src/lib.rs` has `mod util;`, and `src/util.rs` has `pub mod config;`. Where does the compiler look for `config`?"
options:
  - text: "`src/util/config.rs`, or the older `src/util/config/mod.rs`"
    correct: true
  - text: "`src/config.rs`"
    why: "That is where a `config` declared in the crate root would live; this one is a child of `util`."
  - text: "Anywhere under `src`, as long as the file is named `config.rs`"
    why: "The compiler never searches; it tries the files the module path names, and E0583 lists them."
explain: "Each ancestor module is a folder, so `crate::util::config` is `src/util/config.rs`."
```

```quiz
id: both-names
question: "`src/lib.rs` has `mod net;`, and both `src/net.rs` and `src/net/mod.rs` exist. What happens on a full build?"
options:
  - text: "E0761: the file for `net` is found at both paths"
    correct: true
  - text: "It uses `src/net.rs`, the newer name"
    why: "Neither name wins; one module can't have both."
  - text: "It compiles both files into the module"
    why: "A module has one body, from one file."
explain: "Delete or rename one of them; the two names are alternatives for the same module."
```

```quiz
id: undeclared-file
question: "You add `src/helpers.rs` with a function in it, but no file says `mod helpers;`. What does `cargo build` do with it?"
options:
  - text: "Nothing: the file isn't part of any crate until a `mod helpers;` declares it"
    correct: true
  - text: "It compiles it as a module named `helpers` of the library"
    why: "The compiler starts from the crate root and loads a file only when a declaration asks for it."
  - text: "It fails with an error about an unused file"
    why: "There is no such error; the file is simply not read."
explain: "Files join a crate through `mod` declarations; even a file with syntax errors is ignored until it is declared."
```

```quiz
id: mod-twice
question: "A package's `src/lib.rs` and `src/main.rs` both say `mod parser;`. What is true?"
options:
  - text: "`src/parser.rs` is compiled twice, and the binary's `parser::Note` is a different type from the library's"
    correct: true
  - text: "The second declaration is ignored, since the file is already loaded"
    why: "`mod` is not an include with a guard; each declaration makes a module of its own crate."
  - text: "E0761: the module is declared twice"
    why: "E0761 is about one module with two files; here two crates each have a module."
explain: "Declare a file once and reach it by path; the binary should `use` the library's module."
```

```quiz
id: path-attribute
question: "`src/lib.rs` has `#[path = \"impl/linux.rs\"]` above `mod sys;`. Which call works in `src/lib.rs`?"
options:
  - text: "`sys::start()`, with the body in `src/impl/linux.rs`"
    correct: true
  - text: "`linux::start()`, the name of the file"
    why: "The module's name comes from the declaration; the attribute only picks the file."
  - text: "`sys::start()`, with the body in `impl/linux.rs` next to `Cargo.toml`"
    why: "The path is relative to the folder of the file with the declaration, here `src/`."
explain: "`#[path]` changes which file holds the body, never the module's name."
```

```quiz
id: a-module-file-in-src-bin
question: "A binary in `src/bin` grows to need a second file of its own. Where does that file go?"
options:
  - text: "In a subdirectory of `src/bin` with a `main.rs` beside it, because Cargo treats every file directly in `src/bin` as its own binary — and a module file there would be a binary with no `main`"
    correct: true
  - text: "Beside it in `src/bin`, declared with `mod` from the binary"
    correct: false
  - text: "In `src/`, since every module file of the package lives there"
    correct: false
  - text: "Anywhere, as long as a `#[path]` attribute names it"
    correct: false
explain: "The Cargo Book gives the same rule for examples, benches and integration tests: a target of several files is a directory with a `main.rs` in it."
```

```command
id: explain-e0583
question: Ask the compiler to explain E0583, the error for a module whose file is missing.
accept: [rustc --explain E0583]
pattern: '^rustc --explain E0583$'
placeholder: rustc …
```

## Practice

```task
id: split-into-files
title: Split into files
goal: |
  `~/lab/crates/zoo` keeps its whole module tree in `src/lib.rs`: a private module `animals` holding two public modules, `mammals` and `birds`. Move each module's body into a file of its own, with the newer names, no `mod.rs`: `animals` in `src/animals.rs`, and its children in `src/animals/`. `src/lib.rs` keeps the declaration `mod animals;` and `tour`. The program must print the same three lines.
hints:
  - "Replace a module's braces with a semicolon, and put what was inside them in the module's file, without the `mod … { }` around it."
  - "`src/animals.rs` holds only `pub mod birds;` and `pub mod mammals;`, and the bodies go in `src/animals/birds.rs` and `src/animals/mammals.rs`."
  - "rustfmt sorts consecutive `mod` lines by name, so `pub mod birds;` comes before `pub mod mammals;`."
folder: /home/learner/lab/crates/zoo
setup: |
  @include shared/files.sh
checks:
  - name: cargo run prints the tour
    run: sy-run /home/learner/lab/crates/zoo
    expect: |
      see the otter
      see the lynx
      see the heron
  - name: one file per module
    run: cd /home/learner/lab/crates/zoo && find src -type f | sort
    expect: |
      src/animals.rs
      src/animals/birds.rs
      src/animals/mammals.rs
      src/lib.rs
      src/main.rs
  - name: src/lib.rs declares animals without a body
    run: grep -c -E '^mod animals;' /home/learner/lab/crates/zoo/src/lib.rs
    expect: "1"
  - name: src/animals.rs declares both children without a body
    run: grep -c -E '^pub mod (mammals|birds);' /home/learner/lab/crates/zoo/src/animals.rs
    expect: "2"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/zoo
    expect: ok
solution: |
  cd /home/learner/lab/crates/zoo
  mkdir -p src/animals
  cat > src/lib.rs <<'RS'
  mod animals;

  pub fn tour() -> Vec<&'static str> {
      let mut stops = animals::mammals::list();
      stops.extend(animals::birds::list());
      stops
  }
  RS
  cat > src/animals.rs <<'RS'
  pub mod birds;
  pub mod mammals;
  RS
  cat > src/animals/mammals.rs <<'RS'
  pub fn list() -> Vec<&'static str> {
      vec!["otter", "lynx"]
  }
  RS
  cat > src/animals/birds.rs <<'RS'
  pub fn list() -> Vec<&'static str> {
      vec!["heron"]
  }
  RS
  cargo build
```

```task
id: fix-the-missing-files
title: Fix the missing files
goal: |
  `~/lab/crates/weather` fails with E0583 twice: its `mod` declarations are right, but two files are in the wrong place or have the wrong name. Fix it by moving or renaming files only, with the newer names and no `mod.rs`; don't edit any `.rs` file. The program must print `14 C, rain later`.
hints:
  - "`cargo build` names the files it looked for in each `help` line; compare them with `find src -type f`."
  - "`forecast` is declared in `src/lib.rs`, so its file is `src/forecast.rs`. Check the spelling of the file that is there."
  - "`thermometer` is declared in `src/sensors.rs`, so its file goes in a folder named `src/sensors`."
folder: /home/learner/lab/crates/weather
setup: |
  @include shared/files.sh
checks:
  - name: cargo run prints the report
    run: sy-run /home/learner/lab/crates/weather
    expect: "14 C, rain later"
  - name: every file is where its module's path puts it
    run: cd /home/learner/lab/crates/weather && find src -type f | sort
    expect: |
      src/forecast.rs
      src/lib.rs
      src/main.rs
      src/sensors.rs
      src/sensors/thermometer.rs
  - name: the mod declarations are unchanged
    run: cd /home/learner/lab/crates/weather && cat src/lib.rs src/sensors.rs | grep -E '^\s*(pub )?mod '
    expect: |
      mod forecast;
      pub mod sensors;
      pub mod thermometer;
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/weather
    expect: ok
solution: |
  cd /home/learner/lab/crates/weather
  mkdir -p src/sensors
  mv src/thermometer.rs src/sensors/thermometer.rs
  mv src/forcast.rs src/forecast.rs
  cargo build
```

```task
id: one-mod-per-file
title: One mod per file
goal: |
  `~/lab/crates/notes` is a library with a module `parser`, and a binary whose `src/main.rs` also says `mod parser;`. The parser is compiled twice, so the binary's `parser::Note` and the library's `notes::parser::Note` are different types, and passing one to `notes::count_tags` fails with E0308. Make the binary use the library's `parser` instead of its own copy, without changing the library. The program must print the tags and their count.
hints:
  - "The library already declares `pub mod parser;`, so the binary can reach it as `notes::parser`."
  - "Replace `mod parser;` in `src/main.rs` with a `use` that brings `notes::parser` into scope."
  - "`use notes::parser;`, and the rest of `main` stays as it is."
folder: /home/learner/lab/crates/notes
setup: |
  @include shared/files.sh
checks:
  - name: cargo run prints the tags and their count
    run: sy-run /home/learner/lab/crates/notes
    expect: |
      ["#home", "#errands"]
      2 tags
  - name: src/main.rs declares no modules
    run: grep -c -E '^\s*(pub )?mod ' /home/learner/lab/crates/notes/src/main.rs
    expect: "0"
  - name: the library still declares parser
    run: grep -c -E '^pub mod parser;' /home/learner/lab/crates/notes/src/lib.rs
    expect: "1"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/notes
    expect: ok
solution: |
  cd /home/learner/lab/crates/notes
  cat > src/main.rs <<'RS'
  use notes::parser;

  fn main() {
      let note = parser::parse("  buy milk #home #errands ");
      println!("{:?}", parser::tags(&note));
      println!("{} tags", notes::count_tags(&note));
  }
  RS
  cargo build
```
