---
id: code-other-people-wrote
title: Code other people wrote
summary: "Code belongs to whoever wrote it, and a licence says what everyone else may do with it. Use others' code within its licence, say where it came from, never pass it off as your own, and test and own everything you ship, whoever wrote it."
minutes: 30
objectives:
  - "Say what copyright and a licence are, and what the MIT, Apache-2.0 and GPL licences ask of you"
  - "Find the licences of your dependencies with `cargo tree`, and give your own package one in `Cargo.toml`"
  - "Credit code you copy or adapt, and say what plagiarism is and how a course's rules decide what help is allowed"
  - "Take responsibility for code you ship by reading and testing it, whoever wrote it"
sources:
  - title: Choose a License, No License
    url: https://choosealicense.com/no-permission/
  - title: The Cargo Book, the license field
    url: https://doc.rust-lang.org/cargo/reference/manifest.html
  - title: The Cargo Book, cargo tree
    url: https://doc.rust-lang.org/cargo/commands/cargo-tree.html
  - title: ACM Code of Ethics and Professional Conduct
    url: https://www.acm.org/code-of-ethics
resources:
  - title: Choose a License
    url: https://choosealicense.com/
    kind: guide
    note: "A short guide to the common open source licences, with what each one allows and asks, side by side."
  - title: SPDX License List
    url: https://spdx.org/licenses/
    kind: reference
    note: "The standard short names for licences, such as `MIT` and `Apache-2.0`, that the `license` field in `Cargo.toml` uses."
  - title: The Open Source Initiative, The MIT License
    url: https://opensource.org/license/mit
    kind: reference
    note: "The full text of the most common permissive licence, about twenty lines long."
---

## Three questions you will meet soon

You find a function on a forum that does exactly what you need. Your due-date program from the last lesson pulled
in chrono, and chrono pulled in three crates you have never read. A classmate offers to show you their finished solution to an
assignment. Each time, someone else wrote the code. What may you do with it, and what do you owe?

This lesson is the general picture, not legal advice. The exact rules differ from country to country, and a school
or an employer adds its own.

## Code belongs to someone

**Copyright** is the right to decide who may copy, change and share a work. In most countries, whoever writes code
owns its copyright from the moment they write it, without signing or registering anything. The guide Choose a
License puts it this way: "When you make a creative work (which includes code), the work is under exclusive
copyright by default." Code you write for an employer usually belongs to the employer instead.

So code you can see is not code you may use. Being able to read it on a website gives you no permission at all.
Permission comes from a **licence**: the owner's written statement of what others may do with the code, and on
what conditions. Code with no licence is code nobody has given you permission to use, copy or share.

## Open source licences

An **open source** licence lets anyone use, study, change and share the code. Most Rust crates use one. Two families
cover nearly all you will meet:

| Licence | You may | You must |
| --- | --- | --- |
| **MIT** | use, change and share the code, in any program, even one you sell | keep its copyright notice and licence text with any copy |
| **Apache-2.0** | the same, and it also grants you the authors' patents for that code | keep the notices, and say which files you changed |
| **GPL** | use, change and share it | if you give your program to others, share its source code too, under the GPL |

MIT and Apache-2.0 are **permissive**: they ask little beyond credit. The GPL is **copyleft**: it keeps the code,
and programs built on it, open for everyone after you. Neither kind is better; they are different choices an author
makes.

Rust itself, and many crates, use `MIT OR Apache-2.0`: you may pick either licence and follow that one. The command
`cargo tree` prints every crate a package uses, as a tree, and with `--format` it shows each crate's licence too.
In `~/lab/organizing-code/due_date`, the package from the last lesson:

```console
$ cargo tree
due_date v0.1.0 (/home/learner/lab/organizing-code/due_date)
└── chrono v0.4.45
    ├── iana-time-zone v0.1.65
    └── num-traits v0.2.19
        [build-dependencies]
        └── autocfg v1.5.1
$ cargo tree --format "{p} {l}"
due_date v0.1.0 (/home/learner/lab/organizing-code/due_date)
└── chrono v0.4.45 MIT OR Apache-2.0
    ├── iana-time-zone v0.1.65 MIT OR Apache-2.0
    └── num-traits v0.2.19 MIT OR Apache-2.0
        [build-dependencies]
        └── autocfg v1.5.1 Apache-2.0 OR MIT
```

- The tree is every crate that goes into your program: your package at the top, chrono under it, and the crates
  chrono itself uses under chrono. `[build-dependencies]` are crates used only while building, here to help
  `num-traits` work out what the compiler supports.
- `{p}` is each crate's name and version, and `{l}` its licence. Your own package shows none: it has no licence yet.
- Three crates you never chose by name are part of your program. Their licences apply to you as much as chrono's.

Each crate's code, with its licence file, is kept in the sandbox under `~/.cargo/registry/src`. chrono's
`LICENSE.txt` holds both licences; here is the heart of the MIT one:

```console
$ sed -n 15,31p ~/.cargo/registry/src/*/chrono-0.4.45/LICENSE.txt
Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
```

`sed -n 15,31p` prints lines 15 to 31 of the file, and the `*` stands for the folder name of the registry, which
you do not need to type. Read the first paragraph and you have the permission: anyone may use, copy, change and
share it. The second is the condition: keep the notice. The third, in capitals, matters most to you, and the end of
this lesson comes back to it.

### Your own code's licence

A package says its licence in `Cargo.toml`, in the `[package]` section, with the licence's standard short name:

```console
$ head -6 Cargo.toml
[package]
name = "due_date"
version = "0.1.0"
edition = "2024"
license = "MIT OR Apache-2.0"

$ cargo tree --format "{p} {l}"
due_date v0.1.0 (/home/learner/lab/organizing-code/due_date) MIT OR Apache-2.0
└── chrono v0.4.45 MIT OR Apache-2.0
    ├── iana-time-zone v0.1.65 MIT OR Apache-2.0
    └── num-traits v0.2.19 MIT OR Apache-2.0
        [build-dependencies]
        └── autocfg v1.5.1 Apache-2.0 OR MIT
```

A package meant for others also includes the licence text itself, in a file such as `LICENSE`. The names, such as
`MIT` and `Apache-2.0`, come from a standard list called **SPDX**, so tools like `cargo tree` can read them.

## Saying where code came from

When you copy code, or adapt it, say so in a comment next to it: where it came from, with a link, and its licence.
That keeps the licence's condition, and it is honest: the next reader knows which parts you wrote, and where to look
for the original when it has a bug or a fix. Answers on Stack Overflow, for example, are shared under a Creative
Commons licence, CC BY-SA, which asks for credit.

```rust
// Adapted from Listing 10-5 of The Rust Programming Language,
// https://doc.rust-lang.org/book/ch10-01-syntax.html, licensed MIT OR Apache-2.0.
```

## Plagiarism and honest work

**Plagiarism** is presenting someone else's work as your own: their code, their words or their answers, without
saying whose they are. In a course, **academic integrity** means the work you hand in is yours, within the rules the
course sets. Those rules differ: one course encourages working in pairs, another forbids sharing code; one allows an
AI assistant, another does not. When the rules are unclear, ask, and say what help you used.

The reason is not only the rules. A solution you copy teaches you nothing, and the next problem, which builds on
it, will be harder for it. This course's checks only see that your program works; they cannot see whether you
understand it. You can.

## You own what you ship

Read the third paragraph of the licence again: the software comes "AS IS, WITHOUT WARRANTY OF ANY KIND". A
**warranty** is a promise that something works, and this licence gives none. Nobody promises that chrono works,
and its authors cannot be held to pay for what happens if it does not. The same goes, even more, for a function
from a forum, a classmate's code or an answer from an AI assistant. When you put code in your program and give the
program to someone, you are the one who promised it works. If the library's fees are wrong, the library's members
blame you, and they are right to.

So treat every piece of code you did not write as code you are about to sign:

- **Read it** before you use it, and use only code you understand.
- **Test it** with the edge cases from [[testing]], as you would your own. Copied code has not been tested on your
  problem.
- **Know what you depend on**: `cargo tree` lists it, and each crate is one more thing that can go wrong.
- **Keep `Cargo.lock`**, so you know exactly which versions you shipped, and run `cargo update` when a fix comes out.

Computing has its own codes of conduct. The ACM, the Association for Computing Machinery, a society of computing
professionals, asks its members to "Avoid harm", to "Be honest and trustworthy", and to "Respect the work required
to produce new ideas, inventions, creative works, and computing artifacts". Crediting code, keeping to its licence
and testing what you ship is how those words look in a day's work.

## Check yourself

A program uses a function copied from a forum:

```rust
fn is_leap_year(year: u32) -> bool {
    year % 4 == 0
}

fn main() {
    for year in [2024, 2026, 1900] {
        println!("{year} {}", is_leap_year(year));
    }
}
```

```quiz
id: predict-copied-leap-year
question: What does it print for 1900?
options:
  - text: "`1900 true`"
    correct: true
    why: "1900 % 4 is 0, so the copied function says yes. That is wrong: a year divisible by 100 is a leap year only if it is also divisible by 400, so 1900 was not one."
  - text: "`1900 false`"
    why: "That is the right answer about the calendar, but not what this code computes. Trace `1900 % 4 == 0`."
  - text: "Nothing; the program panics at 1900"
    why: "Nothing here can panic; the function just returns a wrong answer."
explain: "The program prints `2024 true`, `2026 false` and `1900 true`. The copied code passes the easy cases and fails an edge, and whoever ships it owns that bug."
```

A package with no `license` line in its `Cargo.toml` depends only on chrono.

```quiz
id: predict-tree-licence
question: "What does `cargo tree --format \"{p} {l}\"` show on the package's own line?"
options:
  - text: "Its name, version and folder, and no licence"
    correct: true
  - text: "Its name, version and folder, then `MIT OR Apache-2.0`, taken from chrono"
    why: "A package's licence is only what its own `Cargo.toml` says. Dependencies do not give it theirs."
  - text: "An error, because every package must have a licence"
    why: "The field is optional for a package you keep to yourself. It is needed to publish on crates.io."
explain: "The line is `due_date v0.1.0 (/home/learner/lab/organizing-code/due_date)` and nothing after it, until `license = ...` is added."
```

```quiz
id: no-licence
question: You find useful code on a website with no licence anywhere. What may you do with it?
options:
  - text: Read it and learn from it, but not copy it into your program, unless the author gives permission
    correct: true
  - text: Anything; it is public, so it is free to use
    why: "\"The work is under exclusive copyright by default.\" Being able to see it is not permission."
  - text: Use it if you change the names in it
    why: "Changed code is still copied code. That is plagiarism as well as copying without permission."
explain: "Ask the author for a licence, or write your own code from what you learned."
```

```quiz
id: mit-condition
question: You copy a file from an MIT-licensed crate into your program. What does the licence ask of you?
options:
  - text: Keep its copyright notice and licence text with the copy
    correct: true
  - text: Make your whole program open source under the MIT licence
    why: "That is closer to what the GPL asks. MIT is permissive: it asks only for the notice."
  - text: Nothing, because MIT code is free
    why: "It is free of charge, but it has one condition: \"The above copyright notice and this permission notice shall be included\"."
explain: "And it promises nothing: the code comes \"AS IS\", so testing it is up to you."
```

```quiz
id: own-what-you-ship
question: "Your program's due dates are wrong because a crate it uses has a bug. Who answers to your users?"
options:
  - text: You; you chose the crate and shipped the program
    correct: true
  - text: The crate's authors, because they wrote the bug
    why: "Their licence says the code comes \"AS IS, WITHOUT WARRANTY\"; they promised your users nothing. You did."
  - text: Nobody, because the code was free
    why: "Free code is still code you put in your program. Your users rely on you."
explain: "Read, test and keep track of what you depend on. Report the bug to the crate too: that is how shared code gets better."
```

```command
id: tree-with-licences
question: Type the command that shows every crate your package depends on, with each one's licence.
accept: ['cargo tree --format "{p} {l}"', "cargo tree --format '{p} {l}'"]
pattern: '^cargo tree (--format|-f) (["''])\{p\} \{l\}\2$'
placeholder: cargo …
```

## Practice

**Prepare the sandbox for this task** makes `top_scores` and `leap_years` in `~/lab/organizing-code`, if they are
not there yet.

```task
id: credit-and-licence
title: Credit the borrowed function and licence the package
goal: |
  `~/lab/organizing-code/top_scores` finds the largest item in a list with a function `largest`, adapted from Listing 10-5 of the Rust Book, at https://doc.rust-lang.org/book/ch10-01-syntax.html, which is licensed `MIT OR Apache-2.0`. Nothing in the package says so. Do two things, without changing the code:

  1. Above `largest`, add a comment that credits it: where it came from, with that address, and its licence, `MIT OR Apache-2.0`.
  2. Give the package the same licence: add `license = "MIT OR Apache-2.0"` to the `[package]` section of `Cargo.toml`.

  The program should still print `top score: 100` and `last grade in the alphabet: C`, with no warnings.
hints:
  - "A `//` comment is for the next reader of the code: `// Adapted from Listing 10-5 of The Rust Programming Language, ...`"
  - "The `license` line goes with `name`, `version` and `edition`, before `[dependencies]`. `cargo tree --format \"{p} {l}\"` shows it once it is there."
folder: /home/learner/lab/organizing-code/top_scores
setup: |
  @include shared/credit.sh
checks:
  - name: A comment credits the Rust Book and its licence
    run: |
      grep -c 'doc.rust-lang.org/book/ch10-01-syntax.html' /home/learner/lab/organizing-code/top_scores/src/main.rs
      grep -c -i 'MIT OR Apache-2.0' /home/learner/lab/organizing-code/top_scores/src/main.rs
    match: '[1-9][0-9]*\n[1-9][0-9]*'
  - name: The package is licensed MIT OR Apache-2.0
    run: cd /home/learner/lab/organizing-code/top_scores && cargo metadata --offline --no-deps --format-version 1 2>/dev/null | jq -r '.packages[0].license'
    expect: MIT OR Apache-2.0
  - name: The program still prints the top score and the last grade
    run: sy-run /home/learner/lab/organizing-code/top_scores
    expect: |-
      top score: 100
      last grade in the alphabet: C
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/organizing-code/top_scores
    expect: no warnings
solution: |
  cd /home/learner/lab/organizing-code/top_scores
  grep -q '^license' Cargo.toml || sed -i 's/^edition = "2024"/edition = "2024"\nlicense = "MIT OR Apache-2.0"/' Cargo.toml
  cat > src/main.rs <<'RS'
  // Adapted from Listing 10-5 of The Rust Programming Language,
  // https://doc.rust-lang.org/book/ch10-01-syntax.html, licensed MIT OR Apache-2.0.
  fn largest<T: PartialOrd>(list: &[T]) -> &T {
      let mut largest = &list[0];

      for item in list {
          if item > largest {
              largest = item;
          }
      }

      largest
  }

  fn main() {
      let scores = vec![34, 50, 25, 100, 65];
      println!("top score: {}", largest(&scores));
      let grades = vec!['C', 'A', 'B'];
      println!("last grade in the alphabet: {}", largest(&grades));
  }
  RS
  cargo tree --format "{p} {l}"
```

```task
id: test-the-copied-code
title: Test the copied leap year function before you ship it
goal: |
  `~/lab/organizing-code/leap_years` is a library with `is_leap_year`, copied from a forum, and `days_in_year`, which uses it. Nobody has tested them. Do what you would before shipping anyone's code:

  1. Add a `#[cfg(test)] mod tests` to `src/lib.rs` with at least three tests of your own, including the edge years 1900 and 2000.
  2. Run `cargo test`, see which test fails, and fix `is_leap_year`. The calendar's rule: a year divisible by 4 is a leap year, except a year divisible by 100, which is a leap year only if it is also divisible by 400. So 2024 and 2000 are leap years, and 2026, 1900 and 2100 are not.

  The checks run your tests and their own, and the build must have no warnings.
hints:
  - "Start the test module with `use super::*;` so the tests can call `is_leap_year`."
  - "`year % 400 == 0 || (year % 4 == 0 && year % 100 != 0)` is the whole rule."
folder: /home/learner/lab/organizing-code/leap_years
setup: |
  @include shared/credit.sh
checks:
  - name: Your own tests, at least three, run and pass
    run: cd /home/learner/lab/organizing-code/leap_years && cargo test -q --offline --lib 2>&1 | grep '^test result'
    match: 'test result: ok\. ([3-9]|[1-9][0-9]+) passed; 0 failed;.*'
  - name: The leap years follow the calendar's rule
    run: |
      sy-test /home/learner/lab/organizing-code/leap_years <<'RS'
      use leap_years::{days_in_year, is_leap_year};
      #[test]
      fn every_four_years() {
          assert!(is_leap_year(2024));
          assert!(!is_leap_year(2026));
      }
      #[test]
      fn centuries() {
          assert!(!is_leap_year(1900));
          assert!(!is_leap_year(2100));
          assert!(is_leap_year(2000));
          assert!(is_leap_year(1600));
      }
      #[test]
      fn days() {
          assert_eq!(days_in_year(1900), 365);
          assert_eq!(days_in_year(2000), 366);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/organizing-code/leap_years
    expect: no warnings
solution: |
  cd /home/learner/lab/organizing-code/leap_years
  cat > src/lib.rs <<'RS'
  // copied from an answer on a programming forum, then fixed for centuries
  /// Whether `year` has a 29 February.
  pub fn is_leap_year(year: u32) -> bool {
      year % 400 == 0 || (year % 4 == 0 && year % 100 != 0)
  }

  /// How many days `year` has.
  pub fn days_in_year(year: u32) -> u32 {
      if is_leap_year(year) { 366 } else { 365 }
  }

  #[cfg(test)]
  mod tests {
      use super::*;

      #[test]
      fn every_four_years() {
          assert!(is_leap_year(2024));
          assert!(!is_leap_year(2026));
      }

      #[test]
      fn a_century_is_not_a_leap_year() {
          assert!(!is_leap_year(1900));
          assert_eq!(days_in_year(1900), 365);
      }

      #[test]
      fn every_four_hundred_years_it_is() {
          assert!(is_leap_year(2000));
      }
  }
  RS
  cargo test -q
```

```mistakes Common mistakes
- **Thinking visible code is free code.** Code with no licence gives you no permission to copy it, however easy it is to see.
- **Dropping the licence notice.** MIT and Apache-2.0 ask for one thing above all: keep the copyright notice and licence with the copy. Keep them, and credit the source in a comment.
- **Making up a licence name.** `license = "MIT license"` is not a name tools understand; use the SPDX name, such as `MIT`, or `MIT OR Apache-2.0` for a choice of two.
- **Handing in someone else's solution.** Even with small changes it is plagiarism. Follow the course's rules, and say what help you used.
- **Trusting code because it is popular, or because a tool wrote it.** It comes "AS IS". Read it, test it and keep `Cargo.lock`, because you answer for it once you ship it.
```

## Words from this lesson

- **copyright**: the right to decide who may copy, change and share a work; the author has it by default.
- **licence**: the owner's written permission saying what others may do with the code, and on what conditions.
- **open source**: code under a licence that lets anyone use, study, change and share it.
- **permissive licence**: an open source licence that asks little beyond credit, such as MIT or Apache-2.0.
- **copyleft licence**: an open source licence, such as the GPL, that asks programs built on the code to be shared under it too.
- **SPDX**: the standard list of short licence names, such as `MIT` and `Apache-2.0`, used in `Cargo.toml`.
- **plagiarism**: presenting someone else's work as your own.
- **academic integrity**: handing in work that is your own, within the rules your course sets.
- **warranty**: a promise that something works; open source licences give none.
