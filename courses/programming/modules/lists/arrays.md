---
id: arrays
title: Arrays
summary: Keep a fixed number of values of one type under one name, reach each one by its position, and lay out a grid as an array of arrays.
minutes: 30
objectives:
  - Make an array, read an item by its index, and change an item in a mutable array
  - Read an array's type, such as `[i32; 7]`, and say why every item in it has the same type
  - Keep text, characters or true-or-false values in an array, and build a grid from an array of arrays
sources:
  - title: The Rust Programming Language, The Array Type
    url: https://doc.rust-lang.org/book/ch03-02-data-types.html#the-array-type
  - title: Primitive type array
    url: https://doc.rust-lang.org/std/primitive.array.html
  - title: Error code E0599
    url: https://doc.rust-lang.org/error_codes/E0599.html
resources:
  - title: Rust by Example, Arrays and Slices
    url: https://doc.rust-lang.org/rust-by-example/primitives/array.html
    kind: guide
    note: Short runnable examples of arrays, their types and their length.
  - title: The Rust Reference, Array and array index expressions
    url: https://doc.rust-lang.org/reference/expressions/array-expr.html
    kind: reference
    note: The exact rules for writing an array and for the square brackets that read an item.
---

A thermometer outside your kitchen window gives you one reading a day. After a week you have seven numbers. With what you know so far, you would keep them in seven variables, `monday`, `tuesday` and so on, and finding the warmest day would take a long chain of `if`s. A month would need thirty variables. Programs handle many values of the same kind all the time: the things on a shopping list, the marks of a class, the stops of a train line. This module is about keeping them together in a **list**: one name for many values, kept in order.

## One name, many values

The simplest list in Rust is an **array**: a fixed number of values of the same type, stored one after another. Each value in it is an **item** (Rust's documentation also calls it an **element**; the two words mean the same thing). Every item has a position, its **index**, and indexes count from 0. The first item is at index 0, the second at index 1, and the last at index one less than the number of items.

```text
temps     index:   0    1    2    3    4    5    6
                +----+----+----+----+----+----+----+
                | 12 | 15 | 11 | 14 | 17 | 16 | 13 |
                +----+----+----+----+----+----+----+
                  Mon  Tue  Wed  Thu  Fri  Sat  Sun
```

In [[how-computers-store-data]] you pictured memory as a row of numbered boxes. An array is a run of those boxes side by side, and the index says how many items to skip from the start: Monday's reading skips none, Wednesday's skips two. That is why the count starts at 0 and not at 1.

```tip Run the examples yourself
Each example in this module is a whole `src/main.rs`. To run one, make a project in `~/lab/lists` (`mkdir -p ~/lab/lists` first if the folder is not there) with `cargo new` and the name its `Compiling` line shows, such as `cargo new temps`. Open it in the editor, replace `src/main.rs` with the example, and type `cargo run` in the project's folder. The tasks make their own projects, under other names, so yours never get in their way.
```

## An array in Rust

Here is the week of readings as an array:

```rust
fn main() {
    let temps = [12, 15, 11, 14, 17, 16, 13];

    println!("all week: {:?}", temps);
    println!("Monday: {}", temps[0]);
    println!("Wednesday: {}", temps[2]);
    println!("Sunday: {}", temps[6]);
    println!("days: {}", temps.len());
}
```

```console
$ cargo run
   Compiling temps v0.1.0 (/home/learner/lab/lists/temps)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/temps`
all week: [12, 15, 11, 14, 17, 16, 13]
Monday: 12
Wednesday: 11
Sunday: 13
days: 7
```

Line by line:

- `[12, 15, 11, 14, 17, 16, 13]` makes the array: square brackets around the items, with a comma between each two. `let temps =` gives the whole array one name.
- `{:?}`, the debugging format from [[values-and-types]], prints the whole array the way you would write it, in square brackets. Plain `{}` does not work on an array; the mistakes at the end of the lesson show what the compiler says.
- `temps[0]` is the array's name followed by an index in square brackets. It gives the item at that index, here Monday's 12. `temps[2]` is the third item, Wednesday's 11, and `temps[6]` the seventh and last.
- `temps.len()` gives the array's **length**, the number of items in it: 7. It is a method, like the `len()` you called on text in [[text]].

## The type of an array

Every value has a type, and so does an array. The type of `temps` is written `[i32; 7]`: the type of each item, a semicolon, then the length. You can write it yourself after the name, the way `let count: u32 = 0;` names the type of a single number:

```rust
let temps: [i32; 7] = [12, 15, 11, 14, 17, 16, 13];
```

When you leave the type out, Rust works it out from the items: whole numbers are `i32` unless something says otherwise, and there are seven of them.

All the items of an array have the same type. That rule is what lets Rust find an item fast: every box is the same size, so the item at index 5 starts exactly five boxes after the first. A decimal among whole numbers breaks the rule:

```rust
fn main() {
    let temps = [12, 15, 11.5, 14];
    println!("{:?}", temps);
}
```

```console
$ cargo run
   Compiling temps v0.1.0 (/home/learner/lab/lists/temps)
error[E0308]: mismatched types
 --> src/main.rs:2:26
  |
2 |     let temps = [12, 15, 11.5, 14];
  |                          ^^^^ expected integer, found floating-point number

For more information about this error, try `rustc --explain E0308`.
error: could not compile `temps` (bin "temps") due to 1 previous error
```

The first item, `12`, made this an array of whole numbers, so a decimal at index 2 does not fit. To keep half degrees, make every item a decimal: `[12.0, 15.0, 11.5, 14.0]` is a `[f64; 4]`.

The length is part of the type too, so a type that says 7 needs seven items:

```rust
fn main() {
    let temps: [i32; 7] = [12, 15, 11, 14, 17, 16];
    println!("{:?}", temps);
}
```

```console
$ cargo run
   Compiling temps v0.1.0 (/home/learner/lab/lists/temps)
error[E0308]: mismatched types
 --> src/main.rs:2:27
  |
2 |     let temps: [i32; 7] = [12, 15, 11, 14, 17, 16];
  |                --------   ^^^^^^^^^^^^^^^^^^^^^^^^ expected an array with a size of 7, found one with a size of 6
  |                |
  |                expected due to this
  |
help: consider specifying the actual array length
  |
2 -     let temps: [i32; 7] = [12, 15, 11, 14, 17, 16];
2 +     let temps: [i32; 6] = [12, 15, 11, 14, 17, 16];
  |

For more information about this error, try `rustc --explain E0308`.
error: could not compile `temps` (bin "temps") due to 1 previous error
```

The `-` and `+` lines of the help show the change it suggests: write 6 in the type. That is right only if the week really has six readings. Here a reading is missing, so the better fix is to add it.

## Changing an item

An array made with `let mut` can have its items changed. Put an index on the left of `=`:

```rust
fn main() {
    let mut temps: [i32; 7] = [12, 15, 11, 14, 17, 16, 13];
    println!("before: {:?}", temps);

    temps[2] = 10;
    temps[6] = temps[6] + 1;
    println!("after:  {:?}", temps);

    let hours = [0; 24];
    println!("{} hours, all {}", hours.len(), hours[0]);
}
```

```console
$ cargo run
   Compiling temps v0.1.0 (/home/learner/lab/lists/temps)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/temps`
before: [12, 15, 11, 14, 17, 16, 13]
after:  [12, 15, 10, 14, 17, 16, 14]
24 hours, all 0
```

- `temps[2] = 10;` puts 10 in the box at index 2, Wednesday. The other items stay as they were.
- `temps[6] = temps[6] + 1;` reads Sunday's 13, adds 1, and stores 14 back in the same box, as `count = count + 1` does for a single variable.
- `[0; 24]` is a second way to write an array: one value, a semicolon, and how many times to repeat it. It makes 24 zeros, a start for a day of hourly readings, without typing 24 zeros.

You can change the items, but not how many there are. An array's length is fixed when the program is compiled, and nothing can add or remove an item later:

```rust
fn main() {
    let mut temps = [12, 15, 11, 14, 17, 16, 13];
    temps.push(18);
    println!("{:?}", temps);
}
```

```console
$ cargo run
   Compiling temps v0.1.0 (/home/learner/lab/lists/temps)
error[E0599]: no method named `push` found for array `[{integer}; 7]` in the current scope
 --> src/main.rs:3:11
  |
3 |     temps.push(18);
  |           ^^^^ method not found in `[{integer}; 7]`

For more information about this error, try `rustc --explain E0599`.
error: could not compile `temps` (bin "temps") due to 1 previous error
```

`push` adds an item to the end of a list, and an array does not have it. The type in the message, `[{integer}; 7]`, is how rustc writes "an array of 7 whole numbers whose exact type is not decided yet". A list that grows is the next lesson's vector.

## Not only numbers

An array holds any type, as long as every item has the same one:

```rust
fn main() {
    let shopping = ["milk", "eggs", "bread"];
    let grades = ['A', 'B', 'A', 'C'];
    let present = [true, false, true];

    println!("{:?}", shopping);
    println!("{:?}", grades);
    println!("{:?}", present);
    println!("second thing to buy: {}", shopping[1]);
    println!("bytes of tea: {:?}", "tea".as_bytes());
}
```

```console
$ cargo run
   Compiling kinds v0.1.0 (/home/learner/lab/lists/kinds)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/kinds`
["milk", "eggs", "bread"]
['A', 'B', 'A', 'C']
[true, false, true]
second thing to buy: eggs
bytes of tea: [116, 101, 97]
```

`shopping` is a `[&str; 3]`, three pieces of text; `grades` is a `[char; 4]`; `present` is a `[bool; 3]`. The last line shows that a piece of text is itself stored as a list, a run of bytes: `as_bytes()` gives them all at once, where [[text]] walked them one at a time with `bytes()`. 116, 101 and 97 are the numbers for `t`, `e` and `a`, as in [[how-computers-store-data]]. That is why the length of text counts bytes.

## A grid: an array of arrays

An item can itself be an array. A noughts-and-crosses (tic-tac-toe) board is three rows, and each row is three squares:

```rust
fn main() {
    let mut board = [
        ['X', 'O', ' '],
        [' ', 'X', ' '],
        ['O', ' ', ' '],
    ];

    println!("middle: {}", board[1][1]);
    board[2][2] = 'X';
    println!("{:?}", board[0]);
    println!("{:?}", board[1]);
    println!("{:?}", board[2]);
    println!("{} rows of {}", board.len(), board[0].len());
}
```

```console
$ cargo run
   Compiling board v0.1.0 (/home/learner/lab/lists/board)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/board`
middle: X
['X', 'O', ' ']
[' ', 'X', ' ']
['O', ' ', 'X']
3 rows of 3
```

`board[1]` is the row at index 1, itself an array, and `board[1][1]` is the square at index 1 of that row: the middle. Read two indexes as "row, then column":

```text
               column 0   column 1   column 2
board[0]  ->     'X'        'O'        ' '
board[1]  ->     ' '        'X'        ' '
board[2]  ->     'O'        ' '        'X'     <- board[2][2] = 'X' put this one here
```

The board's type is `[[char; 3]; 3]`: an array of 3 rows, each an array of 3 `char`s. A list with one index, like `temps`, is **one-dimensional**; a grid with two, like `board`, is **two-dimensional**. Spreadsheets, seating plans and the pixels of a picture are all grids. A trailing comma after the last row is allowed, and it keeps the rows lined up.

## When an array is the right list

Use an array when the number of items is fixed and known when you write the program: the days of a week, the months of a year, the squares of a board. When the number changes while the program runs, such as orders coming in or names joining a queue, you need a list that can grow: the vector, in the next lesson.

## Check yourself

What does this program print?

```rust
fn main() {
    let prices = [3, 5, 7, 9];
    println!("{} {}", prices[1], prices.len());
}
```

```quiz
id: predict-index-and-len
question: What does the program above print?
options:
  - text: "`5 4`"
    correct: true
  - text: "`3 4`"
    why: "`prices[1]` is the second item. Index 0 is the first."
  - text: "`5 3`"
    why: "`len()` counts the items, four of them. The last index is 3, one less than the length."
  - text: "`3 3`"
    why: "`prices[1]` is the second item, 5, and `len()` counts all four items."
explain: "Index 1 skips one item and gives 5; `len()` counts all four."
```

```rust
fn main() {
    let mut a = [0; 4];
    a[1] = 5;
    a[3] = a[1] + 2;
    println!("{:?}", a);
}
```

```quiz
id: predict-changes
question: What does this program print?
options:
  - text: "`[0, 5, 0, 7]`"
    correct: true
  - text: "`[5, 7, 0, 0]`"
    why: "Each assignment goes to the index in its square brackets, not to the next free place."
  - text: "`[0, 5, 0, 2]`"
    why: "`a[1] + 2` reads the item at index 1, which is 5 by then."
  - text: "`[0, 0, 0, 0]`"
    why: "`a` is `mut`, so the two assignments change it."
explain: "`[0; 4]` is four zeros. Index 1 becomes 5, then index 3 becomes 5 + 2."
```

```rust
fn main() {
    let seats = [
        ['A', 'B', 'C'],
        ['D', 'E', 'F'],
    ];
    println!("{}{}", seats[1][0], seats[0][2]);
}
```

```quiz
id: predict-grid
question: What does this program print?
options:
  - text: "`DC`"
    correct: true
  - text: "`BC`"
    why: "The first index picks the row. `seats[1]` is the second row, `['D', 'E', 'F']`."
  - text: "`AF`"
    why: "Indexes count from 0: row 1 is the second row, and column 2 the third column."
  - text: "`BF`"
    why: "Read two indexes as row, then column."
explain: "`seats[1][0]` is row 1, column 0: `D`. `seats[0][2]` is row 0, column 2: `C`."
```

```quiz
id: array-type
question: "What is the type of `[true, false, true, true]`?"
options:
  - text: "`[bool; 4]`"
    correct: true
  - text: "`[bool; 3]`"
    why: "The number in the type is the length, the count of items, not the last index."
  - text: "`[4; bool]`"
    why: "The item type comes first, then a semicolon, then the length."
  - text: "`bool`"
    why: "That is the type of one item. The array is four of them."
explain: "An array's type is the item type, a semicolon and the length."
```

```command
id: repeat-array
question: "Make a `let` statement that names `seats` an array of 30 `false` values, one for each seat of a small cinema, none booked yet. Write the value with the repeat form, not 30 times."
accept: ["let seats = [false; 30];", "let mut seats = [false; 30];", "let seats: [bool; 30] = [false; 30];", "let mut seats: [bool; 30] = [false; 30];"]
pattern: '^let (mut )?seats(: \[bool; 30\])? = \[false; 30\];$'
placeholder: let seats = …
explain: "`[false; 30]` repeats `false` 30 times. Add `mut` if the program will book seats later."
```

## Practice

The **Prepare the sandbox for this task** button makes each task's project in `~/lab/lists`, unless it is already there, so pressing it again never throws away your work.

```task
id: fix-basket-length
title: Four things in the basket
goal: |
  `~/lab/lists/basket` keeps a shopping basket in an array, but it does not build. Read the error with `cargo run`, then fix the array's type so the program prints `4 things in the basket`, `first: milk` and `last: apples`, with no warnings. Keep all four items.
hints:
  - "The error says the type expects one size and the array has another."
  - "The number after the semicolon in `[&str; 3]` is the length."
folder: /home/learner/lab/lists/basket
setup: |
  @include shared/arrays.sh
checks:
  - name: The program prints the count, the first and the last item
    run: sy-run /home/learner/lab/lists/basket
    expect: |-
      4 things in the basket
      first: milk
      last: apples
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/lists/basket
    expect: no warnings
solution: |
  cd /home/learner/lab/lists/basket
  cat > src/main.rs <<'RS'
  fn main() {
      let items: [&str; 4] = ["milk", "eggs", "bread", "apples"];

      println!("{} things in the basket", items.len());
      println!("first: {}", items[0]);
      println!("last: {}", items[3]);
  }
  RS
  cargo run
```

```task
id: noughts-corner
title: The winning corner
goal: |
  In `~/lab/lists/noughts`, O is about to win down the left column by playing the bottom-left corner. The program's move puts the O in the wrong square. Fix that one line so the O goes into row 2, column 0. The program should then print the board as `['O', 'X', 'X']`, `['O', 'X', ' ']` and `['O', ' ', ' ']`, then `left column: OOO`, with no warnings. Keep the starting board as it is.
hints:
  - "The first index picks the row, the second the column, and both count from 0."
  - "The bottom row is row 2, and the left column is column 0."
folder: /home/learner/lab/lists/noughts
setup: |
  @include shared/arrays.sh
checks:
  - name: The O is in the bottom-left corner
    run: sy-run /home/learner/lab/lists/noughts
    expect: |-
      ['O', 'X', 'X']
      ['O', 'X', ' ']
      ['O', ' ', ' ']
      left column: OOO
  - name: The starting board still has an empty bottom row
    run: grep -c -F "[' ', ' ', ' ']," /home/learner/lab/lists/noughts/src/main.rs
    expect: "1"
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/lists/noughts
    expect: no warnings
solution: |
  cd /home/learner/lab/lists/noughts
  sed -i "s/board\[0\]\[2\] = 'O';/board[2][0] = 'O';/" src/main.rs
  cargo run
```

````mistakes Common mistakes with arrays
- **Counting from 1.** The seventh item of a seven-item array is at index 6. Asking for index 7 is caught before the program runs when the index is a plain number:

  ```text
  error: this operation will panic at runtime
   --> src/main.rs:3:28
    |
  3 |     println!("Sunday: {}", temps[7]);
    |                            ^^^^^^^^ index out of bounds: the length is 7 but the index is 7
  ```

  This module's lesson on indexing and its limits is all about this.
- **Printing an array with `{}`.** `{}` is for values shown to people, and an array has no single way to be shown, so use `{:?}`. The compiler says so in its note:

  ```text
  error[E0277]: `[{integer}; 7]` doesn't implement `std::fmt::Display`
    = note: in format strings you may be able to use `{:?}` (or `{:#?}` for pretty-print) instead
  ```
- **Changing an item of an array made without `mut`.** Like any variable, an array is fixed unless you say otherwise:

  ```text
  error[E0594]: cannot assign to `temps[_]`, as `temps` is not declared as mutable
  ```
- **Mixing types in one array.** `[12, 15, 11.5, 14]` is `E0308: mismatched types`, "expected integer, found floating-point number". Make every item the same type.
- **Trying to add an item.** An array's length never changes: `E0599: no method named push found for array`. Use a vector, the next lesson.
````

## Words from this lesson

- **list**: many values kept together, in order, under one name.
- **array**: a list with a fixed number of items, all of the same type.
- **item** (or **element**): one value in a list.
- **index**: an item's position in a list, counted from 0.
- **length**: the number of items in a list, given by `len()`.
- **array type**: written `[type; length]`, such as `[i32; 7]`; both parts belong to the type.
- **one-dimensional** and **two-dimensional**: a list whose items are found with one index, or a grid whose items are found with two, a row and a column, such as an array of arrays.
