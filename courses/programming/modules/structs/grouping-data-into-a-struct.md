---
id: grouping-data-into-a-struct
title: Grouping data into a struct
summary: "A struct is a new type you design yourself: a list of named fields, each with its own type, that together describe one thing, such as a library book. You define it once and then make as many values of it as you need, each with every field filled in."
minutes: 35
objectives:
  - Define a struct with named fields and say what type each field should have
  - Make a value of a struct, filling in every field, and read its fields with a dot
  - Print a whole struct with `{:?}` and `{:#?}` after adding `#[derive(Debug)]`
  - Use a tuple struct to keep values with different meanings, such as two temperature scales, apart
sources:
  - title: The Rust Programming Language, Defining and Instantiating Structs
    url: https://doc.rust-lang.org/book/ch05-01-defining-structs.html
  - title: The Rust Programming Language, An Example Program Using Structs
    url: https://doc.rust-lang.org/book/ch05-02-example-structs.html
  - title: The Rust standard library, Trait Debug
    url: https://doc.rust-lang.org/std/fmt/trait.Debug.html
resources:
  - title: Rust by Example, Structures
    url: https://doc.rust-lang.org/rust-by-example/custom_types/structs.html
    kind: guide
    note: Runnable examples of structs with named fields, tuple structs and structs inside structs.
  - title: Error code E0063
    url: https://doc.rust-lang.org/error_codes/E0063.html
    kind: reference
    note: "The long explanation of \"missing field in initializer\", the error for a struct value with a field left out."
---

## A book needs names

The town library wants a program that keeps track of its books. Each book has a title, an author, the year
it came out and the number of copies on the shelves. At the end of the tuples lesson you saw what goes
wrong when those four values sit in a tuple: `book.3` printed the copies where the year was meant, and
nothing in the program said so.

What the library needs is a way to say "a book is a title, an author, a year and a number of copies", once,
with a name for each part. Then `book.year` means the year, and asking for `book.yaer` is an error the
compiler catches. That is what a struct is for.

## The idea: a form with labelled boxes

A **struct**, short for structure, is a type you make yourself by listing its parts. Each part is a
**field**: a name and the type of value it holds. Think of a paper form with labelled boxes. The struct's
**definition** is the empty form, saying which boxes exist and what goes in each. A **value** of the struct
is one filled-in copy of the form, with something in every box:

```text
   the definition: which boxes exist      one value: every box filled in

   struct Book                            +------------------------------+
   +------------------+                   | title:  "The Hobbit"         |
   | title:  String   |      ------>      | author: "J. R. R. Tolkien"   |
   | author: String   |                   | year:   1937                 |
   | year:   u32      |                   | copies: 3                    |
   | copies: u32      |                   +------------------------------+
   +------------------+
```

From one definition you can make as many values as you like, one per book in the library, and every one of
them has the same four fields. Most languages have this idea under some name: a record, a class, an object.
Rust calls it a struct.

## Defining a struct in Rust

Make a project for this lesson's examples:

```console runnable
$ mkdir -p ~/lab/structs
$ cd ~/lab/structs
$ cargo new books
    Creating binary (application) `books` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd books
```

Replace what is in `src/main.rs` with this program, save it, and run it:

```rust
struct Book {
    title: String,
    author: String,
    year: u32,
    copies: u32,
}

fn main() {
    let book = Book {
        title: String::from("The Hobbit"),
        author: String::from("J. R. R. Tolkien"),
        year: 1937,
        copies: 3,
    };

    println!("{} by {}", book.title, book.author);
    println!("written in {}", book.year);
    println!("the library has {} copies", book.copies);
}
```

```console runnable
$ cargo run
   Compiling books v0.1.0 (/home/learner/lab/structs/books)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/books`
The Hobbit by J. R. R. Tolkien
written in 1937
the library has 3 copies
```

The program has two parts. The first, before `main`, is the definition:

- `struct Book` starts it. `struct` is a keyword, and `Book` is the name of the new type. Type names in Rust
  are written in **UpperCamelCase**: each word starts with a capital letter and there are no underscores,
  as in `Book` or `LibraryCard`.
- Inside the curly brackets, each line is one field: its name, a colon, its type and a comma. Field names
  are lowercase with underscores, like variable names: `title`, `copies`, `rain_mm`.
- The definition makes no book. It only says what a book is, so it lives outside `main`, next to your
  functions, where every function can use it.

The second part, inside `main`, makes a value:

- `Book { ... }` makes one book. Each line inside gives one field its value, as `name: value`.
- Every field must be given a value, each exactly once. The order does not matter, but writing them in the
  definition's order is easier to read.
- `book.title` reads one field: the value's name, a dot and the field's name. The next lesson shows how to
  change fields too.

The title and author are `String`, the text you own from [[text]], so each book keeps its own copy of its
text. That is why the values are written `String::from("The Hobbit")` and not just `"The Hobbit"`, which is a
`&str`, a view of text that lives somewhere else. Use `String` for text fields in this course; a struct can
hold a `&str` only with extra notation that the Rust course explains.

## Printing a whole struct

`{:?}` printed a whole tuple in the last lesson. Try it on a book: keep the definition, and change `main` to
this:

```rust
struct Book {
    title: String,
    author: String,
    year: u32,
    copies: u32,
}

fn main() {
    let book = Book {
        title: String::from("The Hobbit"),
        author: String::from("J. R. R. Tolkien"),
        year: 1937,
        copies: 3,
    };

    println!("{:?}", book);
}
```

```console runnable
$ cargo run
   Compiling books v0.1.0 (/home/learner/lab/structs/books)
error[E0277]: `Book` doesn't implement `Debug`
  --> src/main.rs:16:22
   |
16 |     println!("{:?}", book);
   |               ----   ^^^^ `Book` cannot be formatted using `{:?}` because it doesn't implement `Debug`
   |               |
   |               required by this formatting parameter
   |
   = help: the trait `Debug` is not implemented for `Book`
help: consider annotating `Book` with `#[derive(Debug)]`
   |
 1 + #[derive(Debug)]
 2 | struct Book {
   |

For more information about this error, try `rustc --explain E0277`.
error: could not compile `books` (bin "books") due to 1 previous error
```

`Debug` is the name of the ability "can be printed with `{:?}`", and the error's word for such an ability is
a **trait**. Numbers, text, tuples and vectors have this one already. A struct you have just invented does
not, because Rust cannot know how you want it shown, so it asks first. The `help:` shows how to say "print
it the obvious way": put `#[derive(Debug)]` on the line above the definition, the `+` marking the line to
add.

`#[...]` is an **attribute**: a note to the compiler about the item under it. `derive` asks the compiler to
**derive**, that is, write for you, the code for an ability, here the printing code for `{:?}`. The last
lesson of this module, Modelling a real thing, says more about which abilities you can derive. Add the
attribute, and make a second book too:

```rust
#[derive(Debug)]
struct Book {
    title: String,
    author: String,
    year: u32,
    copies: u32,
}

fn main() {
    let hobbit = Book {
        title: String::from("The Hobbit"),
        author: String::from("J. R. R. Tolkien"),
        year: 1937,
        copies: 3,
    };
    let dune = Book {
        copies: 1,
        year: 1965,
        title: String::from("Dune"),
        author: String::from("Frank Herbert"),
    };

    println!("{:?}", hobbit);
    println!("{:#?}", dune);
}
```

```console runnable
$ cargo run
   Compiling books v0.1.0 (/home/learner/lab/structs/books)
warning: fields `title`, `author`, `year`, and `copies` are never read
 --> src/main.rs:3:5
  |
2 | struct Book {
  |        ---- fields in this struct
3 |     title: String,
  |     ^^^^^
4 |     author: String,
  |     ^^^^^^
5 |     year: u32,
  |     ^^^^
6 |     copies: u32,
  |     ^^^^^^
  |
  = note: `Book` has a derived impl for the trait `Debug`, but this is intentionally ignored during dead code analysis
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

warning: `books` (bin "books") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/books`
Book { title: "The Hobbit", author: "J. R. R. Tolkien", year: 1937, copies: 3 }
Book {
    title: "Dune",
    author: "Frank Herbert",
    year: 1965,
    copies: 1,
}
```

Start with the last six lines, the program's output:

- `{:?}` prints the struct's name and every field with its value, on one line.
- `{:#?}`, with a `#`, prints the same thing spread over several lines, one field per line. It is called
  **pretty-printing**, and it is easier to read for a struct with many fields.
- `dune` was made with its fields in a different order, and still prints in the definition's order. The
  fields belong to the type, not to the line that filled them in.

Then the warning, which you met in [[errors-and-debugging]]: the program never reads a field by name, as
`book.title` did before. Printing with `{:?}` does not count, as the note says, because the compiler wants to
point out fields that nothing really uses. It is only a warning, and the program ran. Programs that use their
fields, as the rest of this module's do, do not get it.

## Fields of any type

A field can hold any type you know: a number, a `bool`, a `String`, a tuple, a vector, even another struct.
A train on a timetable has a number, a destination, a departure time as `(hour, minute)` and a list of
stops:

```rust
struct Train {
    number: u32,
    destination: String,
    departs: (u32, u32),
    stops: Vec<String>,
}

fn main() {
    let train = Train {
        number: 1742,
        destination: String::from("Glasgow"),
        departs: (14, 5),
        stops: vec![String::from("York"), String::from("Newcastle")],
    };

    println!("train {} to {}", train.number, train.destination);
    println!("leaves at {}:{:02}", train.departs.0, train.departs.1);
    println!("stops on the way: {}, first {}", train.stops.len(), train.stops[0]);
}
```

```console runnable
$ cargo run
   Compiling books v0.1.0 (/home/learner/lab/structs/books)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/books`
train 1742 to Glasgow
leaves at 14:05
stops on the way: 2, first York
```

Dots chain from left to right. `train.departs` is the tuple `(14, 5)`, so `train.departs.0` is its first
element, 14. `train.stops` is a vector, so it has everything a vector has, such as `.len()` and indexing
with `[0]`. `{:02}` prints a number at least two characters wide and fills the gap with zeros, so 5 prints as
`05`.

## Tuple structs: a name without field names

Sometimes a value is one number, but which kind of number matters a great deal. An oven dial in Fahrenheit
and a recipe in Celsius both say "180", and they mean very different temperatures. A **tuple struct** is a
struct whose fields have positions instead of names, like a tuple, but whose type has a name of its own:

```rust
struct Celsius(f64);
struct Fahrenheit(f64);

fn to_fahrenheit(temperature: Celsius) -> Fahrenheit {
    Fahrenheit(temperature.0 * 9.0 / 5.0 + 32.0)
}

fn main() {
    let oven = Celsius(180.0);
    let dial = to_fahrenheit(oven);
    println!("set the dial to {}", dial.0);
}
```

```console runnable
$ cargo run
   Compiling books v0.1.0 (/home/learner/lab/structs/books)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/books`
set the dial to 356
```

`struct Celsius(f64);` defines a type that holds one `f64`. `Celsius(180.0)` makes a value of it, and
`temperature.0` reads the number inside, as with a tuple. The point is what the compiler now refuses. Change
`Celsius(180.0)` to `Fahrenheit(350.0)` and run it:

```console runnable
$ cargo run
   Compiling books v0.1.0 (/home/learner/lab/structs/books)
error[E0308]: mismatched types
  --> src/main.rs:10:30
   |
10 |     let dial = to_fahrenheit(oven);
   |                ------------- ^^^^ expected `Celsius`, found `Fahrenheit`
   |                |
   |                arguments to this function are incorrect
   |
note: function defined here
  --> src/main.rs:4:4
   |
 4 | fn to_fahrenheit(temperature: Celsius) -> Fahrenheit {
   |    ^^^^^^^^^^^^^ --------------------

For more information about this error, try `rustc --explain E0308`.
error: could not compile `books` (bin "books") due to 1 previous error
```

Both are an `f64` inside, but `Celsius` and `Fahrenheit` are different types, so a Fahrenheit value cannot go
where a Celsius one is expected. With plain `f64`s the program would have built and quietly turned 350 into
662. Mixing units has destroyed real spacecraft; a tuple struct turns that mix-up into an error you see before
the program ever runs.

## When it goes wrong

Leave a field out of a value, and Rust stops:

```rust
struct Book {
    title: String,
    author: String,
    year: u32,
    copies: u32,
}

fn main() {
    let book = Book {
        title: String::from("Dune"),
        author: String::from("Frank Herbert"),
        year: 1965,
    };
    println!("{}", book.title);
}
```

```console runnable
$ cargo run
   Compiling books v0.1.0 (/home/learner/lab/structs/books)
error[E0063]: missing field `copies` in initializer of `Book`
 --> src/main.rs:9:16
  |
9 |     let book = Book {
  |                ^^^^ missing `copies`

For more information about this error, try `rustc --explain E0063`.
error: could not compile `books` (bin "books") due to 1 previous error
```

An **initializer** is the `Book { ... }` that makes a value, and this one has no `copies`. Many languages
would fill a missing field with some default value, or with nothing at all. Rust never does: every value of a
struct has every field, so a program can never read a field that was not filled in.

```mistakes Common mistakes
- **Leaving a field out.** ``error[E0063]: missing field `copies` in initializer of `Book` ``: give every field a value.
- **Misspelling a field's name.** ``error[E0560]: struct `Book` has no field named `writer` ``, with the note ``available fields are: `author` ``, the field the compiler is still waiting for.
- **Text in quotes for a `String` field.** `title: "Dune"` gives ``error[E0308]: mismatched types``, "expected `String`, found `&str`". Write `String::from("Dune")`; the help's `"Dune".to_string()` does the same.
- **A `&str` field.** `title: &str` in the definition gives ``error[E0106]: missing lifetime specifier``, and a help with notation this course does not use. Make the field a `String`.
- **Printing a struct without `Debug`.** ``error[E0277]: `Book` doesn't implement `Debug` ``: add `#[derive(Debug)]` on the line above `struct`.
- **A lowercase type name.** `struct book` builds, with ``warning: type `book` should have an upper camel case name``. Call it `Book`: in Rust, a capital letter tells the reader "this is a type".
```

## Check yourself

````quiz
id: struct-fields-read
question: |
  What does this program print?

  ```rust
  struct Pet {
      name: String,
      legs: u32,
  }

  fn main() {
      let spider = Pet { legs: 8, name: String::from("Incy") };
      let dog = Pet { name: String::from("Rex"), legs: 4 };
      println!("{} and {} have {} legs", spider.name, dog.name, spider.legs + dog.legs);
  }
  ```
options:
  - text: "`Incy and Rex have 12 legs`"
    correct: true
  - text: It does not build, because `spider`'s fields are in the wrong order
    why: "The fields of a value can be written in any order. Each one is found by its name."
  - text: "`Incy and Rex have 84 legs`"
    why: "`spider.legs + dog.legs` adds two `u32` numbers, 8 and 4. Numbers are added, not joined like text."
explain: "Each value has its own fields: `spider.legs` is 8 and `dog.legs` is 4."
````

````quiz
id: struct-debug-output
question: |
  What does this program print? Ignore Cargo's lines and any warning.

  ```rust
  #[derive(Debug)]
  struct Point {
      x: i32,
      y: i32,
  }

  fn main() {
      let start = Point { x: 3, y: -1 };
      println!("{:?}", start);
  }
  ```
options:
  - text: "`Point { x: 3, y: -1 }`"
    correct: true
  - text: "`(3, -1)`"
    why: "That is how a tuple prints. A struct prints with its type's name and its field names."
  - text: "`start { x: 3, y: -1 }`"
    why: "`{:?}` shows the type's name, `Point`, not the variable's name."
  - text: It does not build, because `Point` has no `Debug`
    why: "`#[derive(Debug)]` above the definition gives it `Debug`."
explain: "The derived `Debug` prints the struct's name, then each field as `name: value` in curly brackets."
````

````quiz
id: tuple-struct-field
question: |
  What does this program print?

  ```rust
  struct Kilometres(f64);

  fn main() {
      let walk = Kilometres(2.5);
      let run = Kilometres(5.0);
      println!("{}", walk.0 + run.0);
  }
  ```
options:
  - text: "`7.5`"
    correct: true
  - text: It does not build, because two `Kilometres` cannot be added
    why: "The program does not add two `Kilometres`. It adds `walk.0` and `run.0`, which are plain `f64` numbers."
  - text: "`Kilometres(7.5)`"
    why: "`walk.0 + run.0` is an `f64`, and an `f64` prints as a number."
explain: "`.0` reads the one value inside a tuple struct, the same way it reads a tuple's first element."
````

```quiz
id: missing-field
question: "`Book` has four fields, and a value is made with only three of them. What happens?"
options:
  - text: The program does not build, with E0063, missing field
    correct: true
  - text: The fourth field is 0, or empty text
    why: Rust never fills in a field for you. Every value of a struct has every field given to it.
  - text: The program builds, and stops with a panic when the field is read
    why: The compiler checks this before the program can run, so there is nothing to panic about.
explain: "The compiler names the field that is missing: \"missing field `copies` in initializer of `Book`\"."
```

```quiz
id: string-field
question: "Why does a `Book`'s `title` field have the type `String`, and not `&str`?"
options:
  - text: Each book keeps its own copy of its title, and a `String` is text the value owns
    correct: true
  - text: A struct cannot hold text any other way, in any language
    why: "Rust can hold a `&str` in a struct, with extra notation the Rust course explains. A `String` is the simple choice."
  - text: "`String` is shorter to write than `&str`"
    why: "It is longer to write, `String::from(\"...\")`, but it means the book owns its text."
explain: "A `&str` is a view of text that lives somewhere else. A field that is a `String` holds the text itself, from [[text]]."
```

```quiz
id: struct-or-tuple
question: A program keeps, for each student, their name, their class, and three exam marks. Which is the better fit?
options:
  - text: A struct, with a named field for each part
    correct: true
  - text: A tuple of five elements
    why: "It works, but `student.3` says nothing about which mark it is, and a slip prints the wrong one."
  - text: Five separate variables for each student
    why: Nothing ties them together, and a function could not take or return a student as one value.
explain: "Once values need names to be read correctly, give them names: a struct."
```

## Practice

The **Prepare the sandbox for this task** button makes each task's project in `~/lab/structs`, if it is
not there already, so pressing it again never throws away your work.

```task
id: fix-recipe
title: Fill in the recipe
goal: |
  `~/lab/structs/recipe` defines a `Recipe` struct and makes one value of it, but it does not build. Fix the value and the definition so that the program prints this, with no warnings:

  ```text
  Tomato soup for 4 people takes 30 minutes
  Recipe {
      name: "Tomato soup",
      serves: 4,
      minutes: 30,
  }
  ```

  Run `cargo run` and read the errors one at a time: there are three things to fix.
hints:
  - "A `String` field needs `String::from(\"Tomato soup\")`, not just the text in quotes."
  - "E0063 names the field that has no value. The recipe takes 30 minutes."
  - "`{:#?}` needs the struct to have `Debug`: put `#[derive(Debug)]` on the line above `struct Recipe`."
folder: /home/learner/lab/structs/recipe
setup: |
  @include shared/grouping-data-into-a-struct.sh
checks:
  - name: The program prints the recipe's line and the whole struct
    run: sy-run /home/learner/lab/structs/recipe
    expect: |-
      Tomato soup for 4 people takes 30 minutes
      Recipe {
          name: "Tomato soup",
          serves: 4,
          minutes: 30,
      }
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/structs/recipe
    expect: no warnings
solution: |
  cd /home/learner/lab/structs/recipe
  cat > src/main.rs <<'RS'
  #[derive(Debug)]
  struct Recipe {
      name: String,
      serves: u32,
      minutes: u32,
  }

  fn main() {
      let soup = Recipe {
          name: String::from("Tomato soup"),
          serves: 4,
          minutes: 30,
      };

      println!("{} for {} people takes {} minutes", soup.name, soup.serves, soup.minutes);
      println!("{:#?}", soup);
  }
  RS
  cargo run
```

```task
id: weather-reading
title: Define a weather reading
goal: |
  `~/lab/structs/weather` makes two weather readings and prints them, but the struct they use does not exist yet, so it does not build. Above `main`, define a struct `Reading` with three fields:

  - `city`, the city's name, as a `String`
  - `celsius`, the temperature, which can have decimals and be below zero, as an `f64`
  - `rain_mm`, how many whole millimetres of rain fell, as a `u32`

  Leave `main` as it is. The program should then print this, with no warnings:

  ```text
  Oslo: -3.5 C, 2 mm of rain
  Oslo: 1.5 C, 0 mm of rain
  Reading { city: "Oslo", celsius: -3.5, rain_mm: 2 }
  ```
hints:
  - "A definition is `struct Reading { ... }` with one `name: Type,` line per field, outside `main`."
  - "The last line prints with `{:?}`, so the struct needs `#[derive(Debug)]` above it."
folder: /home/learner/lab/structs/weather
setup: |
  @include shared/grouping-data-into-a-struct.sh
checks:
  - name: The program prints both readings and the first one in full
    run: sy-run /home/learner/lab/structs/weather
    expect: |-
      Oslo: -3.5 C, 2 mm of rain
      Oslo: 1.5 C, 0 mm of rain
      Reading { city: "Oslo", celsius: -3.5, rain_mm: 2 }
  - name: The fields have the types the goal gives
    run: |
      sy-test /home/learner/lab/structs/weather <<'RS'
      include!("../src/main.rs");
      #[test]
      fn field_types() {
          let r = Reading { city: String::from("Bergen"), celsius: 0.5, rain_mm: 12 };
          let city: String = r.city;
          let celsius: f64 = r.celsius;
          let rain: u32 = r.rain_mm;
          assert_eq!((city.as_str(), celsius, rain), ("Bergen", 0.5, 12));
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/structs/weather
    expect: no warnings
solution: |
  cd /home/learner/lab/structs/weather
  cat > src/main.rs <<'RS'
  #[derive(Debug)]
  struct Reading {
      city: String,
      celsius: f64,
      rain_mm: u32,
  }

  fn main() {
      let today = Reading {
          city: String::from("Oslo"),
          celsius: -3.5,
          rain_mm: 2,
      };
      let tomorrow = Reading {
          city: String::from("Oslo"),
          celsius: 1.5,
          rain_mm: 0,
      };

      println!("{}: {} C, {} mm of rain", today.city, today.celsius, today.rain_mm);
      println!("{}: {} C, {} mm of rain", tomorrow.city, tomorrow.celsius, tomorrow.rain_mm);
      println!("{:?}", today);
  }
  RS
  cargo run
```

## Words from this lesson

- **struct**: a type you define yourself as a list of named fields, which together describe one thing.
- **field**: one named part of a struct, with its own type, read with a dot, as in `book.title`.
- **definition**: the `struct Book { ... }` that says which fields a type has; it makes no value by itself.
- **value of a struct**: one filled-in copy of the definition, with every field given, made with `Book { ... }`.
- **initializer**: the `Book { ... }` expression that makes a value and fills in its fields.
- **UpperCamelCase**: writing a name with a capital letter for each word and no underscores, as Rust does for types.
- **attribute**: a note to the compiler about the item under it, written `#[...]`.
- **derive**: asking the compiler, with `#[derive(...)]`, to write the code for an ability such as `Debug`.
- **trait**: Rust's word for an ability a type has, such as `Debug`.
- **`Debug`**: the ability to be printed with `{:?}`.
- **pretty-printing**: `{:#?}`, which prints a value over several lines, one field per line.
- **tuple struct**: a struct whose fields have positions instead of names, such as `struct Celsius(f64);`.
