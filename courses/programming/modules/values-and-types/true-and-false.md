---
id: true-and-false
title: True and false
summary: "A `bool` is the answer to a yes-or-no question: `true` or `false`. This lesson prints them, asks the questions that produce them, comparisons such as `18 >= 16` and questions you ask a value such as `'Q'.is_uppercase()`, and reads the errors beginners meet on the way."
minutes: 25
objectives:
  - Write the two bool values and say what they are for
  - Produce a bool by comparing two values with ==, !=, <, >, <= or >=
  - Produce a bool by asking a character or a piece of text a question, such as is_uppercase or contains
  - Read the compiler's errors for = in place of ==, a capital True, and comparing two different types
sources:
  - title: The Rust Programming Language, Data Types, The Boolean Type
    url: https://doc.rust-lang.org/book/ch03-02-data-types.html
  - title: Primitive type bool
    url: https://doc.rust-lang.org/std/primitive.bool.html
  - title: Error code E0070
    url: https://doc.rust-lang.org/error_codes/E0070.html
resources:
  - title: The Rust Reference, Boolean type
    url: https://doc.rust-lang.org/reference/types/boolean.html
    kind: reference
    note: "The two values, how they compare, and how much memory a `bool` takes."
  - title: Boolean data type
    url: https://en.wikipedia.org/wiki/Boolean_data_type
    kind: article
    note: How other languages handle true and false, and where the name Boole comes from.
---

## Yes-or-no questions

Is the book overdue? Has the reader paid? Is the shop open yet? Is this password long enough? Programs answer
questions like these all the time, and the answer decides what happens next: send a reminder or not, let the reader
in or not. Every one of those answers is a yes or a no, and programs have a type for exactly that.

## Booleans

A **Boolean**, `bool` in Rust, is a value that is either **`true`** or **`false`**, and nothing else: the whole
type has only two values. Make the project for this lesson:

```console runnable
$ mkdir -p ~/lab/values-and-types
$ cd ~/lab/values-and-types
$ cargo new truth
    Creating binary (application) `truth` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd truth
```

Put this in `src/main.rs`:

```rust
fn main() {
    println!("Has the reader paid? {}", true);
    println!("Is the book overdue? {}", false);
    println!("{:?}", true);
}
```

```console runnable
$ cargo run
   Compiling truth v0.1.0 (/home/learner/lab/values-and-types/truth)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/truth`
Has the reader paid? true
Is the book overdue? false
true
```

`true` and `false` are written in lower case, with no quotes, and print as the words. The debug view prints them the
same way, since that is how you write them in code.

Typing `true` yourself is not very useful: you already knew the answer. Booleans earn their place when the program
works the answer out.

## Comparing two values

A **comparison** asks how two values relate, and its answer is a `bool`. The symbol in the middle is a **comparison
operator**:

| Operator | The question it asks | Example | Answer |
| --- | --- | --- | --- |
| `==` | are they equal? | `7 == 7` | `true` |
| `!=` | are they different? | `7 != 8` | `true` |
| `<` | is the left one less? | `3 < 1` | `false` |
| `>` | is the left one more? | `12 > 10` | `true` |
| `<=` | is the left one less, or equal? | `2.5 <= 2.0` | `false` |
| `>=` | is the left one more, or equal? | `18 >= 18` | `true` |

Put this in `src/main.rs`:

```rust
fn main() {
    println!("Is 12 more than 10? {}", 12 > 10);
    println!("Is 3 less than 1? {}", 3 < 1);
    println!("Is 7 equal to 7? {}", 7 == 7);
    println!("Is 7 not equal to 8? {}", 7 != 8);
    println!("Is 18 at least 18? {}", 18 >= 18);
    println!("Is 2.5 at most 2.0? {}", 2.5 <= 2.0);
    println!("Same text? {}", "tea" == "Tea");
    println!("Does 'a' come before 'b'? {}", 'a' < 'b');
}
```

```console runnable
$ cargo run
   Compiling truth v0.1.0 (/home/learner/lab/values-and-types/truth)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/truth`
Is 12 more than 10? true
Is 3 less than 1? false
Is 7 equal to 7? true
Is 7 not equal to 8? true
Is 18 at least 18? true
Is 2.5 at most 2.0? false
Same text? false
Does 'a' come before 'b'? true
```

The comparison is worked out first, and the placeholder gets its answer. A few things to notice:

- **Equal is two equals signs**, `==`. One `=` means something else in Rust, giving a value a name, which
  [[variables-and-state]] teaches; you will see below what happens if you mix them up.
- `>=` is "more than or equal to", so `18 >= 18` is `true`. `>` alone would be `false`.
- **Text is compared exactly**, character by character. `"tea"` and `"Tea"` differ in their first letter, so they
  are not equal.
- **Characters have an order**: `'a'` comes before `'b'`. The order comes from each character's number in Unicode,
  which puts the capitals `'A'` to `'Z'` before the small letters `'a'` to `'z'`, so `'Z' < 'a'` is `true` too.
  [[how-computers-store-data]] shows those numbers.

[[expressions-and-operators]] takes comparisons further, and shows how to join two questions with "and" and "or".

## Asking a value a question

Characters and text can answer questions about themselves. You write the value, a dot, the question's name and a
pair of round brackets: `'Q'.is_uppercase()` asks the character `'Q'` "are you a capital letter?". A question like
this, asked with a dot, is called a **method**, and the brackets are what make it ask. Some questions need more to go
on, and that goes inside the brackets: `"banana".contains("nan")` asks whether the text `"nan"` is somewhere in
`"banana"`.

Put this in `src/main.rs`:

```rust
fn main() {
    println!("Is '7' a digit? {}", '7'.is_ascii_digit());
    println!("Is 'q' a capital letter? {}", 'q'.is_uppercase());
    println!("Is 'Q' a capital letter? {}", 'Q'.is_uppercase());
    println!("Is ' ' whitespace? {}", ' '.is_whitespace());
    println!("Does \"banana\" contain \"nan\"? {}", "banana".contains("nan"));
    println!("Does \"report.pdf\" end with \".pdf\"? {}", "report.pdf".ends_with(".pdf"));
    println!("Does \"Dune\" start with \"D\"? {}", "Dune".starts_with("D"));
    println!("Is \"\" empty? {}", "".is_empty());
}
```

```console runnable
$ cargo run
   Compiling truth v0.1.0 (/home/learner/lab/values-and-types/truth)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/truth`
Is '7' a digit? true
Is 'q' a capital letter? false
Is 'Q' a capital letter? true
Is ' ' whitespace? true
Does "banana" contain "nan"? true
Does "report.pdf" end with ".pdf"? true
Does "Dune" start with "D"? true
Is "" empty? true
```

The questions in it:

| Asked of | Method | The question |
| --- | --- | --- |
| a `char` | `is_ascii_digit()` | is it one of the digits 0 to 9? |
| a `char` | `is_uppercase()` | is it a capital letter? |
| a `char` | `is_whitespace()` | is it a space, a tab or a new line? |
| text | `contains("...")` | is this text somewhere inside it? |
| text | `starts_with("...")`, `ends_with("...")` | does it begin, or end, with this text? |
| text | `is_empty()` | does it have no characters at all? |

The `\"` in the questions' text are the escape sequences from *Text and characters*: they print the quotes. Methods
whose names start with `is_` usually answer with a `bool`, and the **standard library**, the code that comes with Rust
for every program to use, has many more: its pages for
[`char`](https://doc.rust-lang.org/std/primitive.char.html) and [`str`](https://doc.rust-lang.org/std/primitive.str.html)
list them all. [[structs]] shows how to write methods of your own.

## What booleans are for

A `bool` is how a program makes a choice. In [[decisions]] you will write "if the book is overdue, print a reminder",
where "the book is overdue" is a comparison like the ones above. In [[repetition]] you will write "while there are
books left, check the next one". For now, printing the answers is enough to see that the questions work.

Some languages treat numbers as answers too: 0 counts as false and any other number as true. Rust does not. A
question in Rust has a `bool` answer, `true` or `false`, so you always write the question out in full, such as
`7 != 0`.

## Check yourself

```quiz
id: at-least
question: "What does `println!(\"{}\", 10 >= 10);` print?"
options:
  - text: "`true`"
    correct: true
  - text: "`false`"
    why: "`>=` is \"more than or equal to\", and 10 is equal to 10. `10 > 10` would be `false`."
  - text: "It does not build"
    why: "Two whole numbers can always be compared."
explain: "`>=` and `<=` include the case where both sides are equal."
```

```quiz
id: tea-and-tea
question: "What does `println!(\"{}\", \"Tea\" == \"tea\");` print?"
options:
  - text: "`false`"
    correct: true
  - text: "`true`"
    why: "Text is compared character by character, and `'T'` is not `'t'`."
  - text: "It does not build"
    why: "Two pieces of text can be compared with `==`."
explain: "`==` on text is exact: capital and small letters are different characters."
```

```quiz
id: capital-z
question: "What does `println!(\"{}\", 'Z' < 'a');` print?"
options:
  - text: "`true`"
    correct: true
  - text: "`false`"
    why: "Characters are ordered by their Unicode numbers, and the capitals A to Z all come before the small letters a to z."
  - text: "It does not build"
    why: "Two characters can be compared; they have an order."
explain: "In Unicode, `'A'` to `'Z'` come before `'a'` to `'z'`, so a capital Z is \"less\" than a small a."
```

```quiz
id: contains-nan
question: "What does `println!(\"{}\", \"banana\".contains(\"nan\"));` print?"
options:
  - text: "`true`"
    correct: true
  - text: "`false`"
    why: "b-a-**n-a-n**-a: the letters n, a, n are there, in a row."
  - text: "`nan`"
    why: "`contains` answers a question, so it gives a `bool`, not text."
explain: "`contains` asks whether some text appears anywhere inside the value."
```

```quiz
id: which-is-bool
question: "Which of these is a `bool` value?"
options:
  - text: "`false`"
    correct: true
  - text: "`\"false\"`"
    why: "In double quotes it is text that happens to spell the word."
  - text: "`False`"
    why: "Rust's values are in lower case; `False` is error E0425, cannot find value `False`."
explain: "The only two `bool` values are `true` and `false`, in lower case, without quotes."
```

```quiz
id: single-equals
question: "`println!(\"{}\", 7 = 7);` does not build. Why?"
options:
  - text: "One `=` is not a question; to ask whether two values are equal, write `==`"
    correct: true
  - text: "Numbers cannot be compared"
    why: "`7 == 7` builds and prints `true`."
  - text: "`println!` cannot print a `bool`"
    why: "It can: `println!(\"{}\", true);` prints `true`."
explain: "The compiler says error[E0070]: invalid left-hand side of assignment. A single `=` gives a value a name, which [[variables-and-state]] teaches."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their projects in `~/lab/values-and-types`, if they
are not there: `questions` and `book_checks`.

```task
id: fix-the-questions
title: Fix the questions
goal: |
  `~/lab/values-and-types/questions` asks four yes-or-no questions, but every answer has a mistake, and it does not build. Fix them, so that it prints `Is 18 at least 16? true`, `Is the shelf letter H? true`, `Is the book on loan? false` and `Is 'q' a capital letter? false`, with no warnings. Keep the second and fourth answers as questions the program works out.
hints:
  - "Run `cargo run` and read the errors from the top. Three of them end with a `help` that shows the fix, your line marked `-` and the fix marked `+`."
  - "error[E0070] has no help, and the `()` error after it only follows from it. \"Equal\" is two equals signs, `==`."
  - "\"At least\" is `>=`, with the `>` first. A method is asked with round brackets after its name: `is_uppercase()`."
folder: /home/learner/lab/values-and-types/questions
setup: |
  @include shared/truth.sh
checks:
  - name: The program prints the four answers
    run: sy-run /home/learner/lab/values-and-types/questions
    expect: |-
      Is 18 at least 16? true
      Is the shelf letter H? true
      Is the book on loan? false
      Is 'q' a capital letter? false
  - name: The shelf letter and the capital letter are still worked out
    run: |
      grep -c -E "'H'[[:space:]]*==[[:space:]]*'H'" /home/learner/lab/values-and-types/questions/src/main.rs
      grep -c -E "'q'\.is_uppercase\(\)" /home/learner/lab/values-and-types/questions/src/main.rs
    expect: |-
      1
      1
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/values-and-types/questions
    expect: no warnings
solution: |
  cd /home/learner/lab/values-and-types/questions
  cat > src/main.rs <<'RS'
  fn main() {
      println!("Is 18 at least 16? {}", 18 >= 16);
      println!("Is the shelf letter H? {}", 'H' == 'H');
      println!("Is the book on loan? {}", false);
      println!("Is 'q' a capital letter? {}", 'q'.is_uppercase());
  }
  RS
  cargo run
```

```task
id: work-out-the-answers
title: Work out the answers
goal: |
  `~/lab/values-and-types/book_checks` asks five questions, and someone typed every answer in by hand, getting three of them wrong. Replace each typed `true` or `false` with a comparison or a method that works the answer out, so that no `true` or `false` is left in `src/main.rs` and the program prints the right answers: `true`, `false`, `true`, `false` and `true`.
hints:
  - "Each question says what to ask. \"Does \\\"Dune\\\" start with \\\"D\\\"?\" becomes `\"Dune\".starts_with(\"D\")`."
  - "\"Is 412 more than 500?\" is the comparison `412 > 500`."
  - "The others need `is_ascii_digit()`, `ends_with(...)` and `is_empty()`."
folder: /home/learner/lab/values-and-types/book_checks
setup: |
  @include shared/truth.sh
checks:
  - name: The program prints the five right answers
    run: sy-run /home/learner/lab/values-and-types/book_checks
    expect: |-
      Does "Dune" start with "D"? true
      Is 412 more than 500? false
      Is '7' a digit? true
      Does "notes.pdf" end with ".txt"? false
      Is "" empty? true
  - name: No true or false is typed in src/main.rs
    run: grep -c -w -E 'true|false' /home/learner/lab/values-and-types/book_checks/src/main.rs
    expect: "0"
solution: |
  cd /home/learner/lab/values-and-types/book_checks
  cat > src/main.rs <<'RS'
  fn main() {
      println!("Does \"Dune\" start with \"D\"? {}", "Dune".starts_with("D"));
      println!("Is 412 more than 500? {}", 412 > 500);
      println!("Is '7' a digit? {}", '7'.is_ascii_digit());
      println!("Does \"notes.pdf\" end with \".txt\"? {}", "notes.pdf".ends_with(".txt"));
      println!("Is \"\" empty? {}", "".is_empty());
  }
  RS
  cargo run
```

```mistakes Common mistakes
- **One `=` for "equal".** `7 = 7` gives error[E0070]: invalid left-hand side of assignment, "cannot assign to this expression", and a second error, `()` doesn't implement `std::fmt::Display`, which only follows from the first. Write `==`.
- **The two characters the wrong way round.** `18 => 16` gives error: expected one of `,`, `.`, `?`, or an operator, found `=>`, with the help: you might have meant to write a "greater than or equal to" comparison, `18 >= 16`. The `<` or `>` comes first: `<=`, `>=`.
- **A capital letter.** `False` gives error[E0425]: cannot find value `False` in this scope, with the help: you may want to use a bool value instead (notice the capitalization).
- **Leaving off the brackets of a method.** `'q'.is_uppercase` gives error[E0615]: attempted to take value of method `is_uppercase` on type `char`, with the help: use parentheses to call the method. Without `()`, the question is named but never asked.
- **Comparing two different types.** `7 == 7.0` gives error[E0277]: can't compare `{integer}` with `{float}`, followed by error[E0308]: mismatched types, and `"F" == 'F'` gives error[E0277]: can't compare `&str` with `char`. Both sides of a comparison must have the same type: `7.0 == 7.0`, or `'F' == 'F'`.
```

## Words from this lesson

- **Boolean (`bool`)**: a value that is either `true` or `false`, the answer to a yes-or-no question.
- **comparison**: a question about how two values relate, such as `12 > 10`, whose answer is a `bool`.
- **comparison operator**: the symbol in a comparison: `==`, `!=`, `<`, `>`, `<=` or `>=`.
- **method**: a question or action asked of a value with a dot and round brackets, such as `'Q'.is_uppercase()`.
- **standard library**: the code that comes with Rust for every program to use, such as the methods of `char` and text.
