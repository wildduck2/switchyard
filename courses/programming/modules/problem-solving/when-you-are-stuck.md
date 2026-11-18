---
id: when-you-are-stuck
title: When you are stuck
summary: "Everyone gets stuck, and staring at the code rarely helps. Pick a strategy instead: go back a step in the recipe, solve a simpler problem and add the hard parts back one at a time, shrink a failing example until only the cause is left, or read the whole error again, slowly, including its help."
minutes: 40
objectives:
  - Notice being stuck and choose a strategy instead of staring at the code
  - Solve a simpler version of a problem first, then add back what was left out, one rule at a time
  - Shrink a failing example to the smallest one that still fails, and read the cause from it
  - Read every part of an error again, its help and notes too, before changing the code
sources:
  - title: How to Solve It (Wikipedia), Second phase, Solve a related but simpler problem
    url: https://en.wikipedia.org/wiki/How_to_Solve_It
  - title: Delta debugging (Wikipedia)
    url: https://en.wikipedia.org/wiki/Delta_debugging
  - title: Rubber duck debugging (Wikipedia)
    url: https://en.wikipedia.org/wiki/Rubber_duck_debugging
  - title: Rust error codes, E0596
    url: https://doc.rust-lang.org/error_codes/E0596.html
resources:
  - title: The standard library, the dbg! macro
    url: https://doc.rust-lang.org/std/macro.dbg.html
    kind: reference
    note: "The quickest way to see what a program is really doing, from [[errors-and-debugging]]: it prints the expression, its value and the line it is on."
  - title: Exercism, Run-Length Encoding in Rust
    url: https://exercism.org/tracks/rust/exercises/run-length-encoding
    kind: lab
    note: "A bigger version of this lesson's last task, which turns the summary back into the letters too. Solve the simpler half first."
---

## Stuck is normal

You have read the problem, worked examples and written a plan, and the program still does not work, or you cannot see how to write the next line at all. That is **being stuck**, and it happens to every programmer, every week. It is not a sign that you are bad at this. What separates people who get unstuck quickly is that they do not wait for an idea to arrive. They pick a **strategy**, a way of attacking the problem that has worked before, and try it, and if it does not help, they try the next.

Here are the strategies this lesson teaches, and when each one fits:

| You are stuck because | Try |
| --- | --- |
| you cannot say what the answer should be | go back a step: restate the problem and work an example by hand |
| the whole problem is too much at once | solve a simpler problem, then add back what you left out, one part at a time |
| a big input gives a wrong answer and you cannot see why | shrink it to the smallest input that still goes wrong |
| the program does not build and the fix is not obvious | read the whole error again, slowly, including its help and notes |
| the code looks right but is not | print what it is really doing, or explain it out loud line by line |
| you have tried everything for an hour | stop, take a break, and come back |

## Go back a step

Often "I do not know how to write this" really means "I do not know what it should do". Code cannot fix that. Go back to the first lessons of this module: restate the problem in a sentence, list the inputs and the output, and work one example by hand, with the working. If you cannot work the example, the problem is not understood yet, and the next step is to find out, by asking or deciding, and writing the decision down.

## Solve a simpler problem first

A **palindrome** is a phrase that reads the same backwards as forwards, ignoring spaces, punctuation and capitals: "racecar", "Anna", "Never odd or even", "A man, a plan, a canal: Panama!". Write a function that says whether a phrase is one.

All at once, it is a lot: capitals, spaces, commas, colons, comparing the two ends of a phrase. The mathematician George Pólya's advice for this is in the second phase of his method: "solve a related but simpler problem". Drop the hard parts, solve what is left, and then add the parts back one at a time. Here the **simpler problem** is one word in lowercase letters only. The project for this lesson is `~/lab/problem-solving/stuck`:

```sh runnable
mkdir -p ~/lab/problem-solving && cd ~/lab/problem-solving && cargo new stuck && cd stuck
```

The plan for one lowercase word: put its letters in a list, then compare the first with the last, the second with the second-last, and so on to the middle. Any pair that differs means no:

```rust
// Whether `word` reads the same forwards and backwards. The simpler problem
// first: one word, lowercase letters only.
fn is_palindrome(word: &str) -> bool {
    let mut letters = Vec::new();
    for c in word.chars() {
        letters.push(c);
    }
    let n = letters.len();
    for i in 0..n / 2 {
        if letters[i] != letters[n - 1 - i] {
            return false;
        }
    }
    true
}

fn check(example: &str, ok: bool) {
    if ok {
        println!("ok     {example}");
    } else {
        println!("WRONG  {example}");
    }
}

fn main() {
    check("racecar is a palindrome", is_palindrome("racecar"));
    check("noon is a palindrome", is_palindrome("noon"));
    check("rust is not", !is_palindrome("rust"));
    check("one letter is", is_palindrome("a"));
    check("no letters at all is", is_palindrome(""));
}
```

```console
$ cargo run
   Compiling stuck v0.1.0 (/home/learner/lab/problem-solving/stuck)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/stuck`
ok     racecar is a palindrome
ok     noon is a palindrome
ok     rust is not
ok     one letter is
ok     no letters at all is
```

- The first loop copies the word's characters into a `Vec<char>`, so that they can be reached by index, as in [[lists]]; text itself cannot be indexed by character, as [[text]] showed.
- The letter at index `i` pairs with the one at `n - 1 - i`: in `racecar`, index 0 with 6, 1 with 5 and 2 with 4. The loop runs to `n / 2`, the middle, and an odd word's middle letter pairs with itself, so it is skipped.
- `!is_palindrome("rust")` is `true` when the function says no, so the `check` reads "rust is not" and expects `ok`.

```figure problem-solving-palindrome-pairs
Each turn of the loop compares one letter with its mirror at the other end, and the loop stops before the middle letter, which has no partner.
```

This version is not the answer, but it is a working piece of the answer, checked, and the hardest part, comparing the two ends, is done.

### Add back one rule at a time

Now add capitals back, as examples first. Two new lines at the end of `main`:

```rust
    check("Anna is a palindrome", is_palindrome("Anna"));
    check("Level is a palindrome", is_palindrome("Level"));
```

```console
$ cargo run
   Compiling stuck v0.1.0 (/home/learner/lab/problem-solving/stuck)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/stuck`
ok     racecar is a palindrome
ok     noon is a palindrome
ok     rust is not
ok     one letter is
ok     no letters at all is
WRONG  Anna is a palindrome
WRONG  Level is a palindrome
```

`'A'` and `'a'` are different characters, numbers 65 and 97, as in [[how-computers-store-data]]. The fix is one line: push each letter in lowercase. **`to_ascii_lowercase`**, as in `c.to_ascii_lowercase()`, gives the lowercase of a letter `A` to `Z`, and leaves every other character as it is:

```rust
        letters.push(c.to_ascii_lowercase());
```

```console
$ cargo run
   Compiling stuck v0.1.0 (/home/learner/lab/problem-solving/stuck)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/stuck`
ok     racecar is a palindrome
ok     noon is a palindrome
ok     rust is not
ok     one letter is
ok     no letters at all is
ok     Anna is a palindrome
ok     Level is a palindrome
```

Then the last rule, spaces and punctuation, the same way: examples first, which fail, then the change. Only letters and digits count, so the loop keeps a character only when `c.is_alphanumeric()` is `true`. **`is_alphanumeric`** is `true` for letters and digits, and `false` for spaces, commas, colons and the rest:

```rust
// Whether `phrase` reads the same forwards and backwards, counting only its
// letters and digits, with capitals the same as lowercase letters.
fn is_palindrome(phrase: &str) -> bool {
    let mut letters = Vec::new();
    for c in phrase.chars() {
        if c.is_alphanumeric() {
            letters.push(c.to_ascii_lowercase());
        }
    }
    let n = letters.len();
    for i in 0..n / 2 {
        if letters[i] != letters[n - 1 - i] {
            return false;
        }
    }
    true
}
```

With three more examples at the end of `main`, `"Never odd or even"`, `"A man, a plan, a canal: Panama!"` and `"Hello, world"`, which is not one:

```console
$ cargo run
   Compiling stuck v0.1.0 (/home/learner/lab/problem-solving/stuck)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/stuck`
ok     racecar is a palindrome
ok     noon is a palindrome
ok     rust is not
ok     one letter is
ok     no letters at all is
ok     Anna is a palindrome
ok     Level is a palindrome
ok     Never odd or even is a palindrome
ok     A man, a plan, a canal: Panama! is a palindrome
ok     Hello, world is not
```

Each step changed one thing and added the examples for it, so when something went wrong, there was only one place to look. That is the point: a simpler problem is not a detour; it is the first part of the answer.

## Shrink the failing example

A thermometer program reports the warmest reading of the day. It works in summer. On a January day it says the warmest was 0 degrees, when every reading was below zero:

```rust
// The warmest of the day's readings, in whole degrees. There is always at
// least one reading.
fn warmest(readings: &[i32]) -> i32 {
    let mut warmest = 0;
    for r in readings {
        if *r > warmest {
            warmest = *r;
        }
    }
    warmest
}

fn main() {
    let january = [-3, -5, -1, -8, -2, -4, -6, -7];
    println!("{}", warmest(&january));
}
```

```console
$ cargo run
   Compiling stuck v0.1.0 (/home/learner/lab/problem-solving/stuck)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/stuck`
0
```

The answer should be -1. Eight readings is too many to trace comfortably, so **shrink** the example: make the input smaller while it still goes wrong. Cut it in half and try each half, keep a half that still fails, and repeat, until it cannot get any smaller. Each try is one line of a `check_warmest`, which prints `ok` or `WRONG` with what it got, as the planning lesson's `check` did, and each answer is worked by hand:

```rust
fn check_warmest(readings: &[i32], expected: i32) {
    let got = warmest(readings);
    if got == expected {
        println!("ok     {readings:?}: {got}");
    } else {
        println!("WRONG  {readings:?}: got {got}, expected {expected}");
    }
}

fn main() {
    check_warmest(&[-3, -5, -1, -8, -2, -4, -6, -7], -1);
    check_warmest(&[-3, -5, -1, -8], -1);
    check_warmest(&[-3, -5], -3);
    check_warmest(&[-3], -3);
    check_warmest(&[3], 3);
}
```

```console
$ cargo run
   Compiling stuck v0.1.0 (/home/learner/lab/problem-solving/stuck)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/stuck`
WRONG  [-3, -5, -1, -8, -2, -4, -6, -7]: got 0, expected -1
WRONG  [-3, -5, -1, -8]: got 0, expected -1
WRONG  [-3, -5]: got 0, expected -3
WRONG  [-3]: got 0, expected -3
ok     [3]: 3
```

The **smallest failing example** is `[-3]`: one reading, and the function says 0. With one reading, there is only one place for the bug to hide, and the last line shows what makes the difference: `[3]` works, `[-3]` does not. The only change is the sign. Now the cause is plain: `warmest` starts at 0, and a negative reading is never bigger than 0, so 0 is never replaced. A starting value of 0 is a reading that was never taken.

Start instead with a reading that was taken, the first one: `let mut warmest = readings[0];`. The comment promises at least one reading, so `readings[0]` is always there:

```console
$ cargo run
   Compiling stuck v0.1.0 (/home/learner/lab/problem-solving/stuck)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/stuck`
ok     [-3, -5, -1, -8, -2, -4, -6, -7]: -1
ok     [-3, -5, -1, -8]: -1
ok     [-3, -5]: -3
ok     [-3]: -3
ok     [3]: 3
```

Shrinking works on text too: cut words or characters away, one piece at a time, and keep each cut after which it still fails. When removing something makes the failure disappear, that something is part of the cause, so put it back and remove something else. Done carefully and automatically, this is a real debugging technique called **delta debugging**. And the smallest failing example is also the best thing to show someone when you ask for help: "`warmest(&[-3])` gives 0" is a question anyone can answer in a minute.

## Read the error again

When a program does not build, it is tempting to glance at the first line of the error, change something, and build again, over and over. Slow down. Read every part of it, as in [[errors-and-debugging]]: the headline, the location, the picture of the code, and the `help` and `note` lines, which are often the answer. In the palindrome, forgetting `mut` gives:

```console
$ cargo run
   Compiling stuck v0.1.0 (/home/learner/lab/problem-solving/stuck)
error[E0596]: cannot borrow `letters` as mutable, as it is not declared as mutable
 --> src/main.rs:6:9
  |
6 |         letters.push(c);
  |         ^^^^^^^ cannot borrow as mutable
  |
help: consider changing this to be mutable
  |
4 |     let mut letters = Vec::new();
  |         +++

For more information about this error, try `rustc --explain E0596`.
error: could not compile `stuck` (bin "stuck") due to 1 previous error
```

The headline is about borrowing, a word from [[memory-and-ownership]], and it points at line 6, but the help points at line 4 and shows the change: `push` changes the list, so the list must be `mut`. The fix is on a different line from the one the error points at, and the help is the only part that says so. If an error still makes no sense, `rustc --explain E0596` prints a page about it with a small example.

## Look, talk, stop

Three more strategies, for when the code looks right and is not:

- **Look at what it is really doing.** Print the values as the program runs, with `println!` or `dbg!`, as in [[errors-and-debugging]]. Your idea of what the code does and what it really does have split somewhere, and the prints show where.
- **Explain it out loud.** Go through the code line by line, saying what each line does, to someone, or to no one. Programmers call this **rubber duck debugging**, after a story of a programmer who explained their code to a rubber duck on the desk. Saying "and here `warmest` starts at 0, which is lower than... oh" finds a surprising number of bugs.
- **Stop.** After an hour on one problem, a break of ten minutes does more than another hour. Come back and start again from the first strategy in the table.

````quiz
id: predict-simpler-version
question: |
  With the first, simpler `is_palindrome`, the one for lowercase words only, what does this print?

  ```rust
  fn main() {
      println!("{} {}", is_palindrome("Anna"), is_palindrome(""));
  }
  ```
options:
  - text: "`false true`"
    correct: true
  - text: "`true true`"
    why: "The simpler version compares characters exactly, and `'A'` is not `'a'`."
  - text: "`false false`"
    why: "With no letters, the comparing loop never runs, and the function reaches `true`."
explain: "The simpler problem said lowercase only, so \"Anna\" is outside it. That is why capitals were the next rule to add back."
````

````quiz
id: predict-warmest
question: |
  With the first `warmest`, the one that starts at 0, what does this print?

  ```rust
  fn main() {
      println!("{} {}", warmest(&[-2, 5, -9]), warmest(&[-9, -2]));
  }
  ```
options:
  - text: "`5 0`"
    correct: true
  - text: "`5 -2`"
    why: "With only negative readings, none is bigger than the starting 0, so 0 stays."
  - text: "`0 0`"
    why: "5 is bigger than 0, so it replaces it. The bug shows only when every reading is below 0."
explain: "One reading above zero hides the bug. That is why shrinking keeps the example failing: an example that passes tells you nothing about the bug."
````

````quiz
id: predict-madam
question: |
  With the finished `is_palindrome`, what does this print?

  ```rust
  fn main() {
      println!("{} {}", is_palindrome("Madam, I'm Adam"), is_palindrome("Madam, I am Adam"));
  }
  ```
options:
  - text: "`true false`"
    correct: true
  - text: "`true true`"
    why: "Without the punctuation, the second is \"madamiamadam\", which backwards is \"madamaimadam\". The extra `a` breaks it."
  - text: "`false false`"
    why: "The comma, the apostrophe and the spaces are not letters or digits, so they are left out, and \"madamimadam\" reads the same both ways."
explain: "Only letters and digits count, in lowercase: \"madamimadam\" is a palindrome, \"madamiamadam\" is not."
````

```quiz
id: shrink-meaning
question: "A function gives the wrong answer for a list of 40 numbers. You try the first 20, and it gives the right answer. What does that tell you?"
options:
  - text: "Something in the last 20 is needed for the bug: try them on their own, or put some of them back"
    correct: true
  - text: "The bug is fixed"
    why: "Nothing changed in the code. The first 20 simply do not trigger it."
  - text: "The function is right and the example was worked out wrong"
    why: "Possible, so check the working. But the usual reason is that the input that triggers the bug was cut away."
explain: "Shrinking keeps the input failing. When a cut makes it pass, the cut part holds the cause."
```

```quiz
id: pick-a-strategy
question: "You cannot work out what `next_train` should return when nobody has said what happens after the last train. Which strategy fits?"
options:
  - text: "Go back a step: this is a gap in the problem, so decide or ask, and write the decision down"
    correct: true
  - text: "Shrink the failing example"
    why: "Nothing is failing yet. You do not know what the right answer is, which is a question about the problem, not the code."
  - text: "Read the error again"
    why: "There is no error; there is a missing decision."
explain: "When you cannot say what the answer should be, no code will help until you can."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their library packages in `~/lab/problem-solving`, if they are not there: `word_count` and `weather_summary`.

```task
id: shrink-word-count
title: Shrink it, then fix it
goal: |
  `~/lab/problem-solving/word_count` has a `count_words` that says the newsletter's text in its comment has 13 words, when it has 10. Do not stare at the long text: shrink it. Find the smallest texts you can on which `count_words` is wrong, such as two words with two spaces between them, or one word with a space in front, and work out from them what the function gets wrong. Then fix `count_words` so it counts runs of characters that are not whitespace, for every text.
hints:
  - "Shrunk examples: `\"a  b\"` should be 2, `\" a\"` 1, `\"a \"` 1, `\"\"` 0 and `\"a\\tb\"` 2. Work out what the function gives for each."
  - "Counting spaces and adding one only works when every word has exactly one space between it and the next, and none at the ends, and nothing else separates them."
  - "`text.split_whitespace()` gives the words, as in [[text]]: count them with `for _ in text.split_whitespace() { words += 1; }`, starting `words` at 0."
folder: /home/learner/lab/problem-solving/word_count
setup: |
  @include shared/stuck.sh
checks:
  - name: The newsletter's text has 10 words
    run: |
      sy-test /home/learner/lab/problem-solving/word_count <<'RS'
      use word_count::count_words;
      #[test]
      fn newsletter() { assert_eq!(count_words("  The  village fete is on Saturday,\tfrom 2 until 5. "), 10); }
      RS
    expect: ok
  - name: Extra spaces, tabs and line breaks do not make words
    run: |
      sy-test /home/learner/lab/problem-solving/word_count <<'RS'
      use word_count::count_words;
      #[test]
      fn spaces() { assert_eq!(count_words("a  b"), 2); assert_eq!(count_words(" a"), 1); assert_eq!(count_words("a "), 1); assert_eq!(count_words("one two three"), 3); }
      #[test]
      fn other_whitespace() { assert_eq!(count_words("a\tb"), 2); assert_eq!(count_words("first line\nsecond line"), 4); }
      RS
    expect: ok
  - name: No text, or only whitespace, has no words
    run: |
      sy-test /home/learner/lab/problem-solving/word_count <<'RS'
      use word_count::count_words;
      #[test]
      fn empty() { assert_eq!(count_words(""), 0); assert_eq!(count_words("   "), 0); assert_eq!(count_words("\n\t "), 0); }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/problem-solving/word_count
  cat > src/lib.rs <<'RS'
  // How many words `text` has. A word is a run of characters that are not
  // whitespace: spaces, tabs and line breaks.
  pub fn count_words(text: &str) -> usize {
      let mut words = 0;
      for _ in text.split_whitespace() {
          words += 1;
      }
      words
  }
  RS
  cargo build
```

```task
id: weather-summary
title: A simpler problem first
goal: |
  `~/lab/problem-solving/weather_summary` turns a weather station's hourly letters into a summary: `"SSSCRR"` is `"S3 C1 R2"`. If you cannot see how to write it all at once, do not try. Solve simpler problems first, and check each before going on:

  1. Only one letter, all the same: `"SSSS"` is `"S4"`.
  2. Two runs: `"SSSC"` is `"S3 C1"`.
  3. Any number of runs, and then no hours at all: `""` is `""`.

  Write `summary` so that it handles all of them.
hints:
  - "For step 1, keep the run's letter and its length as you loop over `hours.chars()`, and build the result at the end with `format!(\"{letter}{length}\")`."
  - "For step 2, when a character differs from the run's letter, the run has ended: add it to the result, then start a new run with that character and a length of 1. The last run has no character after it to end it, so add it after the loop."
  - "A small helper, `fn add_run(result: &mut String, letter: char, length: u32)`, that adds a space first when `result` is not empty, saves writing the same lines twice. With a length of 0, it adds nothing, which covers `\"\"`."
folder: /home/learner/lab/problem-solving/weather_summary
setup: |
  @include shared/stuck.sh
checks:
  - name: One letter, or one run of the same letter
    run: |
      sy-test /home/learner/lab/problem-solving/weather_summary <<'RS'
      use weather_summary::summary;
      #[test]
      fn one_run() { assert_eq!(summary("R"), "R1"); assert_eq!(summary("SSSSSS"), "S6"); assert_eq!(summary("CCCCCCCCCCCC"), "C12"); }
      RS
    expect: ok
  - name: Several runs, separated by one space
    run: |
      sy-test /home/learner/lab/problem-solving/weather_summary <<'RS'
      use weather_summary::summary;
      #[test]
      fn runs() { assert_eq!(summary("SSSC"), "S3 C1"); assert_eq!(summary("SSSCRR"), "S3 C1 R2"); assert_eq!(summary("SCSC"), "S1 C1 S1 C1"); }
      RS
    expect: ok
  - name: No hours give an empty summary
    run: |
      sy-test /home/learner/lab/problem-solving/weather_summary <<'RS'
      use weather_summary::summary;
      #[test]
      fn empty() { assert_eq!(summary(""), ""); }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/problem-solving/weather_summary
  cat > src/lib.rs <<'RS'
  // A weather station sends one letter for each hour: S for sunny, C for cloudy
  // and R for rain. The summary gives each run of the same letter as the letter
  // and how many hours it lasted, with a space between runs:
  //   "SSSCRR" is "S3 C1 R2", and no hours at all is "".
  pub fn summary(hours: &str) -> String {
      let mut result = String::new();
      let mut letter = ' ';
      let mut length = 0;
      for c in hours.chars() {
          if length > 0 && c == letter {
              length += 1;
          } else {
              add_run(&mut result, letter, length);
              letter = c;
              length = 1;
          }
      }
      add_run(&mut result, letter, length);
      result
  }

  // Adds one run, such as "S3", to the end of `result`, after a space when it has
  // runs already. A run of length 0 adds nothing.
  fn add_run(result: &mut String, letter: char, length: u32) {
      if length == 0 {
          return;
      }
      if !result.is_empty() {
          result.push(' ');
      }
      result.push_str(&format!("{letter}{length}"));
  }
  RS
  cargo build
```

````mistakes
- **Staring.** Reading the same code again and again, hoping to see the bug, rarely works after the first few minutes. Change what you are doing: shrink, simplify, print or explain.
- **Changing many things at once.** If three changes make it work, you do not know which one mattered, and if they make it worse, you do not know which one broke it. One change, then run the examples.
- **Shrinking to an example that passes.** The smaller example must still go wrong; `[-2, 5, -9]` gives the right answer and hides the bug. Keep cutting only while it fails.
- **Reading only the first line of an error.** The help for E0596 was on a different line from the error, and it was the fix. Read to the end, then decide.
- **Comparing a character with a string.** Single quotes make a `char`, double quotes a `&str`, and the help says which you meant:

  ```console
  $ cargo run
     Compiling stuck v0.1.0 (/home/learner/lab/problem-solving/stuck)
  error[E0308]: mismatched types
   --> src/main.rs:6:17
    |
  6 |         if c != " " {
    |            -    ^^^ expected `char`, found `&str`
    |            |
    |            expected because this is `char`
    |
  help: if you meant to write a `char` literal, use single quotes
    |
  6 -         if c != " " {
  6 +         if c != ' ' {
    |

  For more information about this error, try `rustc --explain E0308`.
  error: could not compile `stuck` (bin "stuck") due to 1 previous error
  ```

- **Pairing the ends one place too far.** With `letters[n - i]` instead of `letters[n - 1 - i]`, the first pair reaches one past the last letter, and the program stops with a panic, the off-by-one error from [[repetition]]:

  ```console
  $ cargo run
     Compiling stuck v0.1.0 (/home/learner/lab/problem-solving/stuck)
      Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
       Running `target/debug/stuck`

  thread 'main' (839255) panicked at src/main.rs:10:33:
  index out of bounds: the len is 7 but the index is 7
  note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
  ```

  Shrink this one too: a two-letter word such as `"aa"` panics the same way, with `the len is 2 but the index is 2`, and with two letters it is easy to see that index 2 does not exist.
````

## Words from this lesson

- **being stuck**: not knowing what to try next, which happens to everyone.
- **strategy**: a way of attacking a problem that has worked before, tried on purpose.
- **simpler problem**: the problem with its hard parts left out, solved first and then grown back to the real one.
- **palindrome**: a phrase that reads the same backwards as forwards, ignoring spaces, punctuation and capitals.
- **shrink**: make a failing input smaller while it still fails, until the cause is plain.
- **smallest failing example**: the shortest input that still shows a bug, and the best one to ask for help with.
- **delta debugging**: shrinking done carefully and automatically, by a program.
- **rubber duck debugging**: explaining code out loud, line by line, to find a bug.
- **`to_ascii_lowercase`**: gives the lowercase of a letter `A` to `Z` and leaves other characters as they are.
- **`is_alphanumeric`**: `true` for a letter or a digit, and `false` for spaces and punctuation.
