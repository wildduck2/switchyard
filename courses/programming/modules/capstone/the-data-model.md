---
id: the-data-model
title: The data model
summary: "Before any function that works on entries, decide what an entry is in Rust's types: an amount in cents, a category that is one of six, a date of three numbers, and an entry that holds all four. Each type has a tested function that reads it from text and refuses wrong text with a message for people, so that once a value exists, it is right."
minutes: 50
objectives:
  - Write the body of parse_amount until the tests written for it first pass
  - Model the spec's category as an enum and its date and entry as structs
  - Read each type from text, and refuse wrong text with the spec's message
  - Write tests first for a date's awkward cases
sources:
  - title: The Rust Programming Language, Defining and Instantiating Structs
    url: https://doc.rust-lang.org/book/ch05-01-defining-structs.html
  - title: The Rust Programming Language, Defining an Enum
    url: https://doc.rust-lang.org/book/ch06-01-defining-an-enum.html
  - title: The Rust Programming Language, Derivable Traits
    url: https://doc.rust-lang.org/book/appendix-03-derivable-traits.html
  - title: Primitive type str, split
    url: https://doc.rust-lang.org/std/primitive.str.html#method.split
resources:
  - title: Parse, don't validate
    url: https://lexi-lambda.github.io/blog/2019/11/05/parse-don-t-validate/
    kind: article
    note: The idea behind this lesson, in another language, by the person who named it; read it after the Rust course.
  - title: Rust by Example, Structures
    url: https://doc.rust-lang.org/rust-by-example/custom_types/structs.html
    kind: guide
    note: Structs with named fields, tuple structs and nested structs, each with a program you can run.
---

## Data before functions

Every function in the plan takes or gives back an entry, a category, a date or an amount. So before any of them, decide what each of those is in Rust's types. This is the **data model**: the types a program uses to stand for the things in its problem. The design recipe's first step, before any signature, is this one, because a good data model makes every function after it simpler, and a poor one makes every function check the same things again.

The rule this lesson follows: **turn text into a type once, at the edge of the program, and refuse text that is wrong right there.** The **edge** is where data comes in from outside, here the words you type and the lines of the file. After that, a `Date` is always a date the spec allows and an amount is always more than zero, and no function deeper in the program has to wonder. [[enums-and-options]] modelled state so that impossible states could not be written; this is the same idea for data that comes in as text.

This lesson's tasks work in `~/lab/capstone/budget`, where you left it. If you skipped the last lesson's task, do it first; or, to start from the course's version of it, rename your folder (`mv ~/lab/capstone/budget ~/lab/capstone/budget-mine`) and press **Prepare the sandbox for this task**, which makes it again only when it is missing.

## Amounts: the body of parse_amount

An amount is already modelled: a `u64` of cents. What is left is reading one from text. Your tests from the last lesson say what `parse_amount` must do; now plan the body in plain words, as [[problem-solving]] taught, one rule of the spec at a time:

1. Split the text at each `.`. More than two pieces is more than one point: wrong.
2. The piece before the point must be digits, and so must the piece after it, if there is a point. Otherwise: ``amount `…` should look like 12.50``.
3. More than two digits after the point: ``amount `…` has more than two decimal places``.
4. More than six digits before the point: ``amount `…` is over the largest, 999999.99``.
5. The cents are the whole part times 100, plus the part after the point as cents: one digit is tenths, so `5` is 50 cents.
6. If that is 0: ``amount `…` must be more than 0.00``.

`split` cuts text at every place a character appears and hands back the pieces, and `collect` gathers them into a `Vec`, as in [[functions-as-values]]. Here is the start of the body, steps 1 and 2:

```rust
    let parts: Vec<&str> = text.split('.').collect();
    if parts.len() > 2 || !all_digits(parts[0]) || (parts.len() == 2 && !all_digits(parts[1])) {
        return Err(format!("amount `{text}` should look like 12.50"));
    }
    let whole = parts[0];
    let fraction = if parts.len() == 2 { parts[1] } else { "" };
```

- `parts[0]` is always there: splitting text with no `.` in it gives one piece, the whole text, and splitting the empty text gives one empty piece. `all_digits` is `false` for an empty piece, which refuses `""`, `.5` and `12.`.
- `fraction` is the part after the point, or the empty text when there is none.

Step 4 comes before step 5 on purpose. `"99999999999999999999999".parse::<u64>()` fails, because that number is too big for a `u64`, the overflow from [[expressions-and-operators]]. Checking the length first means the text is at most six digits when it is turned into a number, so the conversion cannot fail, and `.unwrap()` on it is safe: [[errors-as-values]] said `unwrap` is right exactly when you know an error cannot happen.

```console runnable
$ cargo test parse_amount
   Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.19s
     Running unittests src/lib.rs (target/debug/deps/budget-ceb13ad3e9790090)

running 2 tests
test money::tests::parse_amount_reads_money ... ok
test money::tests::parse_amount_refuses_what_is_not_money ... ok

test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 1 filtered out; finished in 0.00s

     Running unittests src/main.rs (target/debug/deps/budget-976bd2a089a05c95)

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

```

That is the course's version of the tests passing; yours have their own names. The first task below asks you for steps 3 to 6.

## Categories: an enum

The spec says a category is "one of `food`, `rent`, `transport`, `bills`, `fun` and `other`". "One of a fixed set" is an enum, from [[enums-and-options]]. Make a new file, `src/entry.rs`, for the data, and add `pub mod entry;` to `src/lib.rs` so the library includes it:

```rust
pub mod entry;
pub mod money;
```

```rust
/// What an entry was spent on.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Category {
    Food,
    Rent,
    Transport,
    Bills,
    Fun,
    Other,
}
```

- `pub` on the enum lets other modules use it: `store.rs` and `commands.rs` will, and so do the checks.
- `Debug` lets `{:?}` and `assert_eq!` print a category; `PartialEq` lets `==` and `assert_eq!` compare two. `Clone` and `Copy`, from [[memory-and-ownership]], let a category be copied like a number instead of moved, which the reports will need.

The file and the commands write categories as lowercase words, so the enum needs two functions in an `impl Category` block: one from text to a `Category`, and one back.

```rust
impl Category {
    /// The category called `text`, such as `food`, or an error naming the text.
    pub fn parse(text: &str) -> Result<Category, String> {
        match text {
            "food" => Ok(Category::Food),
            "rent" => Ok(Category::Rent),
            "transport" => Ok(Category::Transport),
            "bills" => Ok(Category::Bills),
            "fun" => Ok(Category::Fun),
            "other" => Ok(Category::Other),
            _ => Err(format!(
                "unknown category `{text}` (use food, rent, transport, bills, fun or other)"
            )),
        }
    }
}
```

`match` on text compares it with each word in turn, exactly, capitals and spaces included, so `"Food"` and `"food "` fall to `_`, the error. The message names the text it got and lists the right ones: someone who typed `toys` learns what to type instead. `name`, the other way, is the second task: a `match` on `self` with one arm per category, and no `_`, so the compiler checks every category has a name.

## Dates: a struct

A date is three numbers that belong together: a struct, from [[structs]].

```rust
/// A day, such as 2026-11-03.
#[derive(Debug, PartialEq)]
pub struct Date {
    pub year: u32,
    pub month: u32,
    pub day: u32,
}
```

Why not keep the text `"2026-11-03"`? Because then every function that needs the month cuts the text again, and nothing stops a `"2026-13-45"` from sitting in an entry. As a `Date`, the month is a number you can read as `date.month`, and `Date::parse` is the only way in.

`Date::parse` follows the same plan as `parse_amount`:

1. Split at each `-`. Unless there are exactly three pieces of 4, 2 and 2 digits: ``date `…` should look like 2026-11-03``.
2. Turn each piece into a `u32`, which cannot fail now.
3. A month outside 1 to 12: ``date `…` has no month 13``. A day outside 1 to 31: ``date `…` has no day 32``.

Checking that each piece is digits matters more than it looks: `"+5".parse::<u32>()` is `Ok(5)`, because `parse` accepts a plus sign, so without the check `2026-+1-03` would be a date. Two more methods turn a date back into text: `to_text` gives `2026-11-03`, with `{:04}` and `{:02}` filling with zeros, and `year_month` gives `2026-11`, for the report by month.

The examples, the awkward ones first, are the tests you write before the body, in the third task:

| Text | Expected |
| --- | --- |
| `2026-11-03` | year 2026, month 11, day 3, and back to `2026-11-03` |
| `2024-02-29` and `2026-02-30` | both accepted: version 1 does not know the length of a month |
| `2026-13-01` and `2026-00-01` | no month 13, no month 0 |
| `2026-11-32` and `2026-11-00` | no day 32, no day 0 |
| `2026/11/03`, `2026-11-3`, `26-11-03`, `2026-11` | not written `YYYY-MM-DD` |

## Entries: a struct of the others

An entry is a date, a category, an amount and a note, so its struct holds one of each, and the types already built do the work:

```rust
/// One thing money was spent on.
#[derive(Debug, PartialEq)]
pub struct Entry {
    pub date: Date,
    pub category: Category,
    pub amount: u64,
    pub note: String,
}
```

```text
Entry
+------------------------------------------------------+
| date      Date { year: 2026, month: 11, day: 3 }     |
| category  Category::Food                             |
| amount    1250                                       |
| note      "Lunch with Sam"                           |
+------------------------------------------------------+
   describe()  ->  "2026-11-03 food 12.50 Lunch with Sam"
```

`amount` is the cents, and `note` is a `String` the entry owns, since a note can be any text. An entry needs no `parse` of its own: `store.rs`, in the next lesson, reads one from a line of the file using the three you write here. It needs `describe`, the entry on one line for people, which `add` and `remove` print after `added:` and `removed:`. With an empty note it ends after the amount, with no space left over, so `describe` builds the first three parts with `format!` and adds the note only when it is not empty. `entry.rs` starts with `use crate::money::{all_digits, format_amount};`, the two money functions it uses, by their path from the top of the library, `crate`.

## Check yourself

````quiz
id: split-pieces
question: |
  What does this program print?

  ```rust
  fn main() {
      let parts: Vec<&str> = "2026-11-03".split('-').collect();
      println!("{parts:?}");
      let parts: Vec<&str> = "12".split('.').collect();
      println!("{parts:?} {}", parts.len());
      let parts: Vec<&str> = "".split('.').collect();
      println!("{parts:?} {}", parts.len());
  }
  ```
shuffle: false
options:
  - text: "`[\"2026\", \"11\", \"03\"]`, then `[\"12\"] 1`, then `[\"\"] 1`"
    correct: true
  - text: "`[\"2026\", \"11\", \"03\"]`, then `[\"12\"] 1`, then `[] 0`"
    why: "Splitting the empty text gives one piece, the empty text. That is why `parts[0]` is always there, and why `all_digits` must say no to an empty piece."
  - text: "`[\"2026\", \"11\", \"3\"]`, then `[\"12\"] 1`, then `[\"\"] 1`"
    why: "`split` only cuts; the pieces are the text exactly as it was, so `03` keeps its zero until it is parsed."
explain: "`split` never loses text: text with no `.` in it is one piece, and empty text is one empty piece."
````

````quiz
id: parse-plus
question: |
  What does this program print?

  ```rust
  fn main() {
      println!("{:?}", "03".parse::<u32>());
      println!("{:?}", "+5".parse::<u32>());
      println!("{:04}-{:02}-{:02}", 987, 1, 9);
  }
  ```
shuffle: false
options:
  - text: "`Ok(3)`, `Ok(5)` and `0987-01-09`"
    correct: true
  - text: "`Ok(3)`, an `Err` and `0987-01-09`"
    why: "`parse` accepts a leading `+`. That is why `Date::parse` and `parse_amount` check for digits first."
  - text: "`Ok(3)`, `Ok(5)` and `987-1-9`"
    why: "`{:04}` and `{:02}` fill with zeros to at least four and two digits."
explain: "Leading zeros disappear when text becomes a number, and `{:02}` puts them back when it becomes text again."
````

````quiz
id: describe-trace
question: |
  `describe` here works like the entry's. What does the program print?

  ```rust
  fn describe(date: &str, category: &str, cents: u64, note: &str) -> String {
      let text = format!("{} {} {}.{:02}", date, category, cents / 100, cents % 100);
      if note.is_empty() {
          text
      } else {
          format!("{text} {note}")
      }
  }

  fn main() {
      println!("[{}]", describe("2026-11-04", "transport", 275, ""));
      println!("[{}]", describe("2026-11-03", "food", 1250, "Lunch"));
  }
  ```
shuffle: false
options:
  - text: "`[2026-11-04 transport 2.75]` and `[2026-11-03 food 12.50 Lunch]`"
    correct: true
  - text: "`[2026-11-04 transport 2.75 ]` and `[2026-11-03 food 12.50 Lunch]`"
    why: "With an empty note, `describe` returns `text` as it is, with no space added. The brackets make a space at the end visible."
  - text: "`[2026-11-04 transport 275]` and `[2026-11-03 food 1250 Lunch]`"
    why: "The amount is written as `cents / 100`, a point, and `cents % 100` with two digits."
explain: "An `if` with an `else` is a value, from [[decisions]], so each arm here is a whole `String`."
````

```quiz
id: why-a-type
question: Why does an `Entry` hold a `Date` and a `Category` instead of the text `"2026-11-03"` and `"food"`?
options:
  - text: The text is checked once, when it becomes a `Date` or a `Category`, so every function after that can trust it
    correct: true
  - text: Text cannot be stored in a struct
    why: "It can: the note is a `String`. A note can be any text, so there is nothing to check."
  - text: A `Date` takes less memory than the text
    why: "It does, but that is not why. The point is that a wrong date cannot get into an entry at all."
explain: "Read the text into a type at the edge of the program and refuse what is wrong there; deeper in, the types say it is right."
```

```quiz
id: case-matters
question: "What does `Category::parse(\"Food\")` give back?"
options:
  - text: "``Err(\"unknown category `Food` (use food, rent, transport, bills, fun or other)\")``"
    correct: true
  - text: "`Ok(Category::Food)`"
    why: "`match` on text compares exactly, so `\"Food\"` is not `\"food\"`. The spec says categories are written in lowercase."
  - text: "It panics"
    why: "No arm panics: the `_` arm returns an error for any text that is not one of the six."
explain: "The message quotes what was typed and lists the right words, so the person can fix it."
```

## Practice

All four tasks work in `~/lab/capstone/budget`. The **Prepare** button makes it, as the last lesson left it, only if it is not there.

```task
id: parse-amount
title: The body of parse_amount
goal: |
  Replace the `todo!` in `parse_amount`, in `src/money.rs`, with a body that follows the spec, so that every one of your tests from the last lesson passes, and the checks' tests too: they try each line of the spec's table, error messages included, word for word.
hints:
  - "The lesson's plan has six steps, and the lesson's code does the first two. Each of the others is one `if` with a `return Err(format!(...))`, or one sum."
  - "One digit after the point is tenths: `fraction.parse::<u64>().unwrap() * 10`. Two digits are cents as they are."
  - "Check the length of the whole part before you turn it into a number, so that a huge number cannot overflow."
folder: /home/learner/lab/capstone/budget
setup: |
  @include shared/model.sh
checks:
  - name: parse_amount reads the spec's amounts
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::money::parse_amount;
      #[test]
      fn ordinary() {
          assert_eq!(parse_amount("12.50"), Ok(1250));
          assert_eq!(parse_amount("12"), Ok(1200));
          assert_eq!(parse_amount("12.5"), Ok(1250));
          assert_eq!(parse_amount("0.99"), Ok(99));
          assert_eq!(parse_amount("0.05"), Ok(5));
          assert_eq!(parse_amount("650"), Ok(65000));
          assert_eq!(parse_amount("999999.99"), Ok(99999999));
      }
      RS
    expect: ok
  - name: parse_amount refuses what is not money, with the spec's messages
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::money::parse_amount;
      #[test]
      fn not_money() {
          for text in ["12,50", "-3", "", ".5", "12.", "1.2.3", "+5", " 12", "1e3", "twelve"] {
              assert_eq!(parse_amount(text), Err(format!("amount `{text}` should look like 12.50")), "parse_amount({text:?})");
          }
      }
      #[test]
      fn too_many_places() {
          assert_eq!(parse_amount("12.345"), Err("amount `12.345` has more than two decimal places".to_string()));
      }
      #[test]
      fn too_large() {
          assert_eq!(parse_amount("1000000"), Err("amount `1000000` is over the largest, 999999.99".to_string()));
          assert_eq!(parse_amount("99999999999999999999999"), Err("amount `99999999999999999999999` is over the largest, 999999.99".to_string()));
      }
      #[test]
      fn zero() {
          assert_eq!(parse_amount("0"), Err("amount `0` must be more than 0.00".to_string()));
          assert_eq!(parse_amount("0.00"), Err("amount `0.00` must be more than 0.00".to_string()));
      }
      RS
    expect: ok
  - name: Your own tests pass, at least 2 of them
    run: |
      @include shared/tests.sh
      tests /home/learner/lab/capstone/budget 2
    expect: ok
solution: |
  cd /home/learner/lab/capstone/budget
  cat > src/money.rs <<'RS'
  @include shared/sol/money-2.rs
  RS
  cargo test parse_amount
```

```task
id: categories
title: Categories
goal: |
  Make `src/entry.rs` with the `Category` enum, its derives and its `parse` from this lesson, and add `pub mod entry;` to `src/lib.rs`. Then write `name`, the other way: `pub fn name(&self) -> &str`, which gives back `"food"` for `Category::Food`, and so on for all six.
hints:
  - "`name` is a `match self { ... }` with one arm for each of the six categories, such as `Category::Food => \"food\",`."
  - "Leave out the `_` arm. Then, if a category is ever added, the compiler points at `name` until it has a name too."
folder: /home/learner/lab/capstone/budget
setup: |
  @include shared/model.sh
checks:
  - name: Every category goes from its name and back
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::entry::Category;
      #[test]
      fn every_name() {
          let all = [(Category::Food, "food"), (Category::Rent, "rent"), (Category::Transport, "transport"), (Category::Bills, "bills"), (Category::Fun, "fun"), (Category::Other, "other")];
          for (category, name) in all {
              assert_eq!(Category::parse(name), Ok(category));
              assert_eq!(category.name(), name);
          }
      }
      #[test]
      fn copies() {
          let a = Category::Fun;
          let b = a;
          assert_eq!(a, b);
      }
      RS
    expect: ok
  - name: An unknown category is an error with the spec's message
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::entry::Category;
      #[test]
      fn unknown() {
          for text in ["toys", "Food", "", "food "] {
              assert_eq!(Category::parse(text), Err(format!("unknown category `{text}` (use food, rent, transport, bills, fun or other)")));
          }
      }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/capstone/budget
  cat > src/lib.rs <<'RS'
  @include shared/sol/lib-3.rs
  RS
  cat > src/entry.rs <<'RS'
  @include shared/sol/entry-3.rs
  RS
  cargo test category
```

```task
id: dates
title: Dates, tests first
goal: |
  Add the `Date` struct to `src/entry.rs`, with `parse`, `to_text` and `year_month`, as this lesson describes. Write `Date::parse` with a `todo!` body first, then tests from the examples table, then the body.

  Besides their own tests, the checks swap in versions of `Date::parse`: a right one, which your tests must pass, and two wrong ones, which they must catch.
hints:
  - "Start `entry.rs` with `use crate::money::all_digits;` (or `{all_digits, format_amount}` once you write `describe`)."
  - "`let parts: Vec<&str> = text.split('-').collect();` then check `parts.len() != 3 || parts[0].len() != 4 || ...` and `!all_digits(parts[0]) || ...` in one `if`."
  - "A test that says `Date::parse(\"2026-13-01\").is_err()` catches a version that forgets the top of the month's range; which test catches one that forgets the bottom of the day's?"
  - "`format!(\"{:04}-{:02}-{:02}\", self.year, self.month, self.day)` writes the date with its zeros."
folder: /home/learner/lab/capstone/budget
setup: |
  @include shared/model.sh
checks:
  - name: Date reads and writes the spec's dates
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::entry::Date;
      #[test]
      fn reads_and_writes() {
          let date = Date::parse("2026-11-03").unwrap();
          assert_eq!((date.year, date.month, date.day), (2026, 11, 3));
          assert_eq!(date.to_text(), "2026-11-03");
          assert_eq!(date.year_month(), "2026-11");
          assert_eq!(Date::parse("2024-02-29").unwrap().to_text(), "2024-02-29");
          assert_eq!(Date::parse("2026-02-30").unwrap().to_text(), "2026-02-30");
          assert_eq!(Date { year: 987, month: 1, day: 9 }.to_text(), "0987-01-09");
      }
      #[test]
      fn shape() {
          for text in ["2026/11/03", "2026-11-3", "26-11-03", "2026-11", "2026-11-03-01", "", "2026-1a-03", "2026-+1-03", "3/11/2026"] {
              assert_eq!(Date::parse(text), Err(format!("date `{text}` should look like 2026-11-03")), "Date::parse({text:?})");
          }
      }
      #[test]
      fn month_and_day() {
          assert_eq!(Date::parse("2026-13-01"), Err("date `2026-13-01` has no month 13".to_string()));
          assert_eq!(Date::parse("2026-00-01"), Err("date `2026-00-01` has no month 0".to_string()));
          assert_eq!(Date::parse("2026-11-32"), Err("date `2026-11-32` has no day 32".to_string()));
          assert_eq!(Date::parse("2026-11-00"), Err("date `2026-11-00` has no day 0".to_string()));
      }
      RS
    expect: ok
  - name: Your tests pass with a Date::parse that is right
    run: |
      @include shared/tests.sh
      swapped /home/learner/lab/capstone/budget entry.rs 'impl Date' parse <<'RS'
      @include shared/sol/bug-date-ok.rs
      RS
    match: '[1-9][0-9]* passed, 0 failed'
  - name: Your tests catch a Date::parse that takes 2026-13-01 as a date
    run: |
      @include shared/tests.sh
      swapped /home/learner/lab/capstone/budget entry.rs 'impl Date' parse <<'RS'
      @include shared/sol/bug-date-month13.rs
      RS
    match: '[0-9]+ passed, [1-9][0-9]* failed'
  - name: Your tests catch a Date::parse that takes 2026-11-00 as a date
    run: |
      @include shared/tests.sh
      swapped /home/learner/lab/capstone/budget entry.rs 'impl Date' parse <<'RS'
      @include shared/sol/bug-date-day0.rs
      RS
    match: '[0-9]+ passed, [1-9][0-9]* failed'
solution: |
  cd /home/learner/lab/capstone/budget
  cat > src/lib.rs <<'RS'
  @include shared/sol/lib-3.rs
  RS
  cat > src/entry.rs <<'RS'
  @include shared/sol/entry-4.rs
  RS
  cargo test date
```

```task
id: entries
title: Entries
goal: |
  Add the `Entry` struct to `src/entry.rs`, with its four public fields, `date`, `category`, `amount` and `note`, and `pub fn describe(&self) -> String`, which gives back the entry on one line: the date, the category, the amount with two decimal places and the note, separated by single spaces, such as `2026-11-03 food 12.50 Lunch with Sam`. With an empty note, it ends after the amount, as in `2026-11-04 transport 2.75`.
hints:
  - "`Entry` derives `Debug` and `PartialEq`, so entries can be compared in tests."
  - "`format!(\"{} {} {}\", self.date.to_text(), self.category.name(), format_amount(self.amount))` is the first three parts."
  - "`if self.note.is_empty() { text } else { format!(\"{text} {}\", self.note) }`"
folder: /home/learner/lab/capstone/budget
setup: |
  @include shared/model.sh
checks:
  - name: describe writes the entry on one line
    run: |
      sy-test /home/learner/lab/capstone/budget <<'RS'
      use budget::entry::{Category, Date, Entry};
      #[test]
      fn describes() {
          let mut entry = Entry { date: Date::parse("2026-11-03").unwrap(), category: Category::Food, amount: 1250, note: "Lunch with Sam".to_string() };
          assert_eq!(entry.describe(), "2026-11-03 food 12.50 Lunch with Sam");
          entry.note = String::new();
          assert_eq!(entry.describe(), "2026-11-03 food 12.50");
          entry.amount = 65000;
          entry.category = Category::Rent;
          assert_eq!(entry.describe(), "2026-11-03 rent 650.00");
      }
      #[test]
      fn compares() {
          let a = Entry { date: Date::parse("2026-11-04").unwrap(), category: Category::Transport, amount: 275, note: String::new() };
          let b = Entry { date: Date { year: 2026, month: 11, day: 4 }, category: Category::Transport, amount: 275, note: String::new() };
          assert_eq!(a, b);
      }
      RS
    expect: ok
  - name: Every test in the project passes
    run: |
      @include shared/tests.sh
      tests /home/learner/lab/capstone/budget 3
    expect: ok
solution: |
  cd /home/learner/lab/capstone/budget
  cat > src/lib.rs <<'RS'
  @include shared/sol/lib-3.rs
  RS
  cat > src/entry.rs <<'RS'
  @include shared/sol/entry-5.rs
  RS
  cargo test
```

````mistakes
- **Making `entry.rs` and forgetting `pub mod entry;`.** A file in `src/` is part of the library only when `lib.rs` names it. Without that line, Cargo never reads the file, and says nothing about it. Its tests do not run:

  ```console
  $ cargo test category
     Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
      Finished `test` profile [unoptimized + debuginfo] target(s) in 0.10s
       Running unittests src/lib.rs (target/debug/deps/budget-ceb13ad3e9790090)

  running 0 tests

  test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 3 filtered out; finished in 0.00s

       Running unittests src/main.rs (target/debug/deps/budget-976bd2a089a05c95)

  running 0 tests

  test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
  ```

  `ok` with `running 0 tests`, as [[testing]] warned: always read how many tests ran. The 3 filtered out are `money.rs`'s tests, the only ones the library has.
- **A `match` that forgets a category.** Leave out the `Category::Other` arm in `name`:

  ```console
  $ cargo build
     Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
  error[E0004]: non-exhaustive patterns: `&Category::Other` not covered
    --> src/entry.rs:30:15
     |
  30 |         match self {
     |               ^^^^ pattern `&Category::Other` not covered
     |
  note: `Category` defined here
    --> src/entry.rs:3:10
     |
   3 | pub enum Category {
     |          ^^^^^^^^
  ...
   9 |     Other,
     |     ----- not covered
     = note: the matched value is of type `&Category`
  help: ensure that all possible cases are being handled by adding a match arm with a wildcard pattern or an explicit pattern as shown
     |
  35 ~             Category::Fun => "fun",
  36 ~             &Category::Other => todo!(),
     |

  For more information about this error, try `rustc --explain E0004`.
  error: could not compile `budget` (lib) due to 1 previous error
  ```

  That is the compiler doing its job, as in [[enums-and-options]]. Add the arm it names; do not add a `_`, which would silence it next time too. The `&` is there because `name` takes `&self`, a borrowed category.
- **Leaving `PartialEq` out of the derive.** Then two categories cannot be compared, and every `assert_eq!` on them fails to build. The first of the errors:

  ```console
  $ cargo test
     Compiling budget v0.1.0 (/home/learner/lab/capstone/budget)
  error[E0369]: binary operation `==` cannot be applied to type `Result<entry::Category, String>`
    --> src/entry.rs:47:9
     |
  47 |         assert_eq!(Category::parse("food"), Ok(Category::Food));
     |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
     |         |
     |         Result<entry::Category, String>
     |         Result<entry::Category, String>
     |
  note: an implementation of `PartialEq` might be missing for `entry::Category`
    --> src/entry.rs:3:1
     |
   3 | pub enum Category {
     | ^^^^^^^^^^^^^^^^^ must implement `PartialEq`
  help: consider annotating `entry::Category` with `#[derive(PartialEq)]`
     |
   3 + #[derive(PartialEq)]
   4 | pub enum Category {
     |
  ```

  Add it to the derive line that is already there rather than a second one.
- **Forgetting `pub` on the fields.** Other modules and the checks build entries and read their fields, such as `date.month`. A field without `pub` can be used only inside `entry.rs`.
- **Checking a date's numbers before its shape.** `"2026-1-3"` has three pieces, but the wrong lengths. Check the shape first, all in one `if`, then the numbers.
````

## Words from this lesson

- **data model**: the types a program uses to stand for the things in its problem.
- **edge**: where data comes into a program from outside, such as typed words or a file; the place to check it.
- **`split`**: cuts text at every place a character appears and gives back the pieces, never losing any text.
- **`crate::`**: the start of a path from the top of your own library, such as `crate::money::format_amount`.
- **`derive`**: asks the compiler to write the code for traits such as `Debug`, `PartialEq`, `Clone` and `Copy`.
- **`impl` block**: where a type's own functions and methods, such as `Category::parse`, are written.
