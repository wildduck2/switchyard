---
id: modules-in-files
title: Modules in their own files
summary: "`mod recipe;`, with a semicolon and no body, tells Rust that the module's code is in `src/recipe.rs`. A module inside it goes in a folder named after its parent, `src/recipe/units.rs`, so the files on disk mirror the module tree."
minutes: 30
objectives:
  - "Move a module's code into its own file and declare it with `mod name;`"
  - "Put a module inside a module in the folder Cargo expects, `src/parent/child.rs`"
  - "Read E0583, E0432 and E0433 when a module file is missing, misplaced or never declared"
sources:
  - title: The Rust Programming Language, Separating Modules into Different Files
    url: https://doc.rust-lang.org/book/ch07-05-separating-modules-into-different-files.html
  - title: The Rust Reference, Modules
    url: https://doc.rust-lang.org/reference/items/modules.html
  - title: E0583 in the rustc error index
    url: https://doc.rust-lang.org/error_codes/E0583.html
resources:
  - title: Rust by Example, File hierarchy
    url: https://doc.rust-lang.org/rust-by-example/mod/split.html
    kind: guide
    note: "A small program split into files and folders, with the tree and the output side by side."
  - title: The Cargo Book, Package Layout
    url: https://doc.rust-lang.org/cargo/guide/project-layout.html
    kind: reference
    note: "Where Cargo expects every kind of file in a package, which the next lesson uses too."
---

## A file too long to find anything in

Your recipe program has grown: one module for ingredients, one for units like grams and cups, one for printing a
shopping list, all in `src/main.rs`. The file is four hundred lines long, and every change starts with scrolling.
A book is easier to use than one long scroll because it is split into chapters. A program is split into files, one
module per file.

## The idea: the files mirror the modules

In the last lesson a module's code sat between curly brackets, `mod thermometer { ... }`. Write the same line with
a semicolon instead, `mod thermometer;`, and Rust looks for the module's code in a file named after it, the
**module file**. Which file depends on where the `mod` line is. On the right is the crate's **module tree**: how its
modules sit inside each other, starting from the crate's top:

```text
 files on disk                    the module tree
 src/                             crate               (src/main.rs)
 ├── main.rs     mod recipe;      └── recipe          (src/recipe.rs)
 ├── recipe.rs   pub mod units;       └── units       (src/recipe/units.rs)
 └── recipe/
     └── units.rs
```

- `mod recipe;` in `src/main.rs`, the top of the crate, means "the module `recipe` is in `src/recipe.rs`".
- `pub mod units;` in `src/recipe.rs` means "the module `recipe::units` is in `src/recipe/units.rs`": a folder
  with the parent module's name, and a file with the child's.

The file holds what used to be between the curly brackets, and nothing else. The `mod` line stays in the parent,
and it is the only thing that tells the compiler the file exists. A `.rs` file that no `mod` line names is not part
of the program at all: the compiler never reads it. If you know another language, note that `mod` is not an import:
each module is declared once, in its parent, and everywhere else you reach it with a path or `use`.

## A recipe in three files

The pancake recipe below is for 4 people, and the program prints it for 16. It lives in
`~/lab/organizing-code/recipes`:

`src/main.rs`:

```rust
mod recipe;

use recipe::Ingredient;

fn main() {
    let pancakes = [
        Ingredient { name: String::from("flour"), grams: 200 },
        Ingredient { name: String::from("milk"), grams: 300 },
        Ingredient { name: String::from("sugar"), grams: 25 },
    ];
    println!("Pancakes for 16 instead of 4:");
    for item in &pancakes {
        println!("- {}", recipe::scaled(item, 4, 16));
    }
}
```

`src/recipe.rs`:

```rust
pub mod units;

pub struct Ingredient {
    pub name: String,
    pub grams: u32,
}

pub fn scaled(item: &Ingredient, from: u32, to: u32) -> String {
    let grams = item.grams * to / from;
    format!("{} {}", units::describe(grams), item.name)
}
```

`src/recipe/units.rs`:

```rust
pub fn describe(grams: u32) -> String {
    if grams >= 1000 {
        format!("{} kg", grams as f64 / 1000.0)
    } else {
        format!("{grams} g")
    }
}
```

```console
$ cargo run
   Compiling recipes v0.1.0 (/home/learner/lab/organizing-code/recipes)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/recipes`
Pancakes for 16 instead of 4:
- 800 g flour
- 1.2 kg milk
- 100 g sugar
$ find src | sort
src
src/main.rs
src/recipe
src/recipe.rs
src/recipe/units.rs
```

- `mod recipe;` brings in `src/recipe.rs`. Without `pub` it is private to the crate's top, which is fine here: only
  `main.rs` uses it.
- `recipe.rs` starts with `pub mod units;`, which brings in `src/recipe/units.rs`. It is `pub` so that code outside
  `recipe` could reach `recipe::units::describe` too.
- Inside `recipe.rs`, `units::describe` needs no `recipe::` in front: `units` is a module inside the one the code
  is in, so its name is enough.
- The privacy rules from the last lesson do not change. `Ingredient`, its fields and `scaled` need `pub` because
  `main.rs` uses them, and `describe` needs `pub` because `recipe.rs` is outside `units`.
- `find src | sort` lists every file and folder under `src`, in order, so you can see the layout at a glance.

Paths work the same from every file. In `src/recipe/units.rs`, `super::Ingredient` reaches the struct in the
module around `units`, and `crate::recipe::Ingredient` reaches it from the top of the crate. Both name the same
struct.

You may also meet an older layout in other people's code: `src/recipe/mod.rs` instead of `src/recipe.rs`. It
means the same thing. Use one or the other for a module, never both.

### Making the files

In the editor, right-click the `src` folder in the list of files on the left, choose **New File...**, and type
`recipe.rs`. Typing `recipe/units.rs` makes the folder `recipe` and the file inside it in one go. In the terminal,
from the package's folder, `mkdir -p src/recipe` makes the folder (`-p` makes it only if it is not there yet, and
says nothing either way), and `mv` moves a file you put in the wrong place, as in `mv src/units.rs src/recipe/`.
Either way, the file does nothing until its parent has the `mod` line. A good order when you split a module out:

1. Make the new file and move the code from between the curly brackets into it.
2. Replace the whole `mod name { ... }` block in the parent with `mod name;`.
3. Run `cargo run`: the program should do exactly what it did before. If it does not build, the next two
   sections show the two errors you are most likely to meet.

## When a file is in the wrong place

Move `units.rs` up into `src/`, next to `recipe.rs`, and the compiler cannot find it:

```console
$ mv src/recipe/units.rs src/units.rs
$ cargo run
   Compiling recipes v0.1.0 (/home/learner/lab/organizing-code/recipes)
error[E0583]: file not found for module `units`
 --> src/recipe.rs:1:1
  |
1 | pub mod units;
  | ^^^^^^^^^^^^^^
  |
  = help: to create the module `units`, create file "src/recipe/units.rs" or "src/recipe/units/mod.rs"
  = note: if there is a `mod units` elsewhere in the crate already, import it with `use crate::...` instead

For more information about this error, try `rustc --explain E0583`.
error: could not compile `recipes` (bin "recipes") due to 1 previous error
```

E0583 points at the `mod` line, and the help says exactly which two places the file may be in. The `mod` line is in
`recipe.rs`, so the file goes in the folder `src/recipe/`. Moving it back fixes it.

## When a file is never declared

Now the other way round: the files are all in place, but the `mod recipe;` line at the top of `main.rs` is gone.

```console
$ cargo run
   Compiling recipes v0.1.0 (/home/learner/lab/organizing-code/recipes)
error[E0432]: unresolved import `recipe`
 --> src/main.rs:2:5
  |
2 | use recipe::Ingredient;
  |     ^^^^^^ use of unresolved module or unlinked crate `recipe`
  |
help: to make use of source file src/recipe.rs, use `mod recipe` in this file to declare the module
  |
2 + mod recipe;
  |

error[E0433]: cannot find module or crate `recipe` in this scope
  --> src/main.rs:12:26
   |
12 |         println!("- {}", recipe::scaled(item, 4, 16));
   |                          ^^^^^^ use of unresolved module or unlinked crate `recipe`
   |
help: to make use of source file src/recipe.rs, use `mod recipe` in this file to declare the module
   |
 2 + mod recipe;
   |

Some errors have detailed explanations: E0432, E0433.
For more information about an error, try `rustc --explain E0432`.
error: could not compile `recipes` (bin "recipes") due to 2 previous errors
```

Two errors, one cause. E0432 is about the `use` line and E0433 about the path in `main`: neither can find a module
`recipe`, because nothing declared it. "Unlinked crate" is the compiler wondering whether you meant a crate from
somewhere else, which you will meet in the lesson on using a crate. The help has noticed `src/recipe.rs` and says
what to add: `mod recipe;`.

## Check yourself

A package has three files. What does it print?

`src/main.rs`:

```rust
mod timetable;

fn main() {
    println!("{}", timetable::describe("York", 9, 5));
}
```

`src/timetable.rs`:

```rust
mod clock;

pub fn describe(city: &str, hours: u32, minutes: u32) -> String {
    format!("{city} at {}", clock::hhmm(hours, minutes))
}
```

`src/timetable/clock.rs`:

```rust
pub fn hhmm(hours: u32, minutes: u32) -> String {
    format!("{hours:02}:{minutes:02}")
}
```

```quiz
id: predict-three-files
question: What happens when the package above is built and run?
options:
  - text: "It prints `York at 09:05`"
    correct: true
  - text: "E0583: file not found for module `clock`"
    why: "`mod clock;` is in `timetable.rs`, so Rust looks in `src/timetable/clock.rs`, which is where it is."
  - text: "It prints `York at 9:5`"
    why: "`{hours:02}` pads the number to two digits with zeros."
explain: "`main.rs` declares `timetable`, `timetable.rs` declares `clock`, and each file is where its `mod` line says."
```

The same package, with one line added to `main`:

```rust
mod timetable;

fn main() {
    println!("{}", timetable::describe("York", 9, 5));
    println!("{}", timetable::clock::hhmm(17, 30));
}
```

```quiz
id: predict-private-file-module
question: What happens now?
options:
  - text: "E0603: module `clock` is private"
    correct: true
  - text: "It prints `York at 09:05` and `17:30`"
    why: "`hhmm` is public, but `mod clock;` in `timetable.rs` has no `pub`, so `main` cannot reach inside `clock`."
  - text: "E0583: file not found for module `clock`"
    why: "The file is in the right place. The problem is who may see the module, not where it is."
explain: "A module in its own file follows the same privacy rules: `pub mod clock;` would let `main` reach it."
```

```quiz
id: where-does-the-file-go
question: "`src/main.rs` has `mod library;`, and `src/library.rs` has `pub mod fines;`. Where does Rust look for the code of `fines`?"
options:
  - text: "`src/library/fines.rs` or `src/library/fines/mod.rs`"
    correct: true
  - text: "`src/fines.rs`"
    why: "That is where a `mod fines;` written in `main.rs` would look. This one is written in `library.rs`."
  - text: "Anywhere under `src`; Rust searches for it"
    why: "Rust looks in exactly two places and gives E0583 if the file is in neither."
explain: "A child module's file goes in a folder named after its parent."
```

```quiz
id: undeclared-file
question: "You create `src/units.rs` with a public function, but write no `mod units;` anywhere. What happens to the file?"
options:
  - text: The compiler never reads it; it is not part of the program
    correct: true
  - text: Rust finds it by itself and makes it a module named `units`
    why: "Only a `mod` line makes a file part of the crate."
  - text: The build fails with E0583
    why: "E0583 is for a `mod` line with no file. A file with no `mod` line is simply ignored."
explain: "Calling `units::...` from `main` would then fail with E0433, and the help would suggest `mod units;`."
```

```quiz
id: path-from-a-file
question: "In `src/recipe/units.rs`, which paths reach the struct `Ingredient` defined in `src/recipe.rs`? Choose all that work."
options:
  - text: "`super::Ingredient`"
    correct: true
    why: "`super` is the module around `units`, which is `recipe`."
  - text: "`crate::recipe::Ingredient`"
    correct: true
    why: "The full path from the top of the crate works from any file."
  - text: "`Ingredient`, with no path"
    why: "That would look for `Ingredient` inside `units` itself, where it is not."
explain: "`super::` goes up one module and `crate::` starts at the top; both reach the same struct."
```

## Practice

**Prepare the sandbox for this task** makes `departures` and `shop` in `~/lab/organizing-code`, if they are not
there yet.

```task
id: move-times-into-a-file
title: Give the times module its own file
goal: |
  `~/lab/organizing-code/departures` prints a train's departure and arrival time, with a module `times` written between curly brackets in `src/main.rs`. Move the module into its own file, `src/times.rs`, and leave only `mod times;` and `main` in `src/main.rs`. The program should still print:

      departs 08:45
      arrives 10:20

  with no warnings.
hints:
  - "`src/times.rs` holds what was between the module's curly brackets: the two functions, without the `mod times {` line and its closing bracket."
  - "In `src/main.rs`, the whole `mod times { ... }` block becomes one line: `mod times;`."
folder: /home/learner/lab/organizing-code/departures
setup: |
  @include shared/files.sh
checks:
  - name: The program prints the departure and the arrival
    run: sy-run /home/learner/lab/organizing-code/departures
    expect: |-
      departs 08:45
      arrives 10:20
  - name: main.rs declares the module, and times.rs holds its two functions
    run: |
      cd /home/learner/lab/organizing-code/departures
      grep -c -E '^mod times;' src/main.rs
      grep -c 'fn ' src/main.rs
      grep -c 'pub fn ' src/times.rs
      grep -c 'mod times' src/times.rs
    expect: |-
      1
      1
      2
      0
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/organizing-code/departures
    expect: no warnings
solution: |
  cd /home/learner/lab/organizing-code/departures
  cat > src/times.rs <<'RS'
  pub fn minutes(hours: u32, mins: u32) -> u32 {
      hours * 60 + mins
  }

  pub fn clock(total: u32) -> String {
      format!("{:02}:{:02}", total / 60, total % 60)
  }
  RS
  cat > src/main.rs <<'RS'
  mod times;

  fn main() {
      let departs = times::minutes(8, 45);
      let journey = 95;
      println!("departs {}", times::clock(departs));
      println!("arrives {}", times::clock(departs + journey));
  }
  RS
  cargo run
```

```task
id: put-discounts-in-its-folder
title: Put the discounts module where Rust looks for it
goal: |
  `~/lab/organizing-code/shop` adds up a basket and takes off a member discount. Its module `prices` is in `src/prices.rs`, and `prices` declares a module of its own, `discounts`, but the file `discounts.rs` is in the wrong folder, so the program does not build. Move the file to where Rust looks for it, without changing any code, so that the program prints:

      total 6.80
      with the member discount 6.12

  and the package's `src` holds exactly `main.rs`, `prices.rs` and `prices/discounts.rs`.
hints:
  - "Build it and read E0583: its help names the two places the file may be."
  - "`mkdir -p src/prices` makes the folder, and `mv src/discounts.rs src/prices/` moves the file into it."
folder: /home/learner/lab/organizing-code/shop
setup: |
  @include shared/files.sh
checks:
  - name: The program prints the total and the discounted total
    run: sy-run /home/learner/lab/organizing-code/shop
    expect: |-
      total 6.80
      with the member discount 6.12
  - name: src holds main.rs, prices.rs and prices/discounts.rs
    run: cd /home/learner/lab/organizing-code/shop && find src -name '*.rs' | sort
    expect: |-
      src/main.rs
      src/prices.rs
      src/prices/discounts.rs
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/organizing-code/shop
    expect: no warnings
solution: |
  cd /home/learner/lab/organizing-code/shop
  mkdir -p src/prices
  mv src/discounts.rs src/prices/discounts.rs
  cargo run
```

```mistakes Common mistakes
- **Copying the `mod name { ... }` lines into the new file.** The file is already the module, so the code ends up one level deeper, in `times::times`. rustc says ``error[E0425]: cannot find function `minutes` in module `times` `` with the note ``function `crate::times::times::minutes` exists but is inaccessible``. Take the `mod times {` line and its closing bracket out of the file.
- **A file in the wrong folder.** ``error[E0583]: file not found for module `units` ``. A module declared in `src/recipe.rs` goes in `src/recipe/`; the help lists the two places.
- **A file with no `mod` line.** ``error[E0432]: unresolved import `recipe` `` and ``error[E0433]: cannot find module or crate `recipe` in this scope``. Add `mod recipe;` to the parent file; the help shows where.
- **Writing `mod recipe;` in every file that uses it.** In `src/recipe/units.rs` it would look for yet another file, `src/recipe/units/recipe.rs`. Declare a module once, in its parent, and reach it from elsewhere with `crate::recipe` or `super::`.
- **Both `src/recipe.rs` and `src/recipe/mod.rs`.** Pick one layout for each module.
```

## Words from this lesson

- **`mod name;`**: declares a module whose code is in its own file, named after it.
- **module file**: the file that holds one module's code, such as `src/recipe.rs` for `recipe`.
- **module tree**: how the crate's modules sit inside each other, starting from `src/main.rs` at the top; the
  folders under `src` follow it.
- **`mod.rs`**: an older name for a module's file, inside a folder named after the module, as in
  `src/recipe/mod.rs`.
- **E0583**: "file not found for module": a `mod` line whose file is not where Rust looks.
