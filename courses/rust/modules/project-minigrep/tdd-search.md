---
id: tdd-search
title: "Test-driven search"
summary: "minigrep's `search` is written the Book's way, test first: a test for the function you wish you had, which panics on `unimplemented!()`, then fails on its assertion once `search` returns an empty vector, then passes once `search` loops over `lines()` and keeps the lines that `contains` the query. On the way: the backslash that starts a string on its next line, E0106 and the help that suggests the wrong lifetimes, the E0597 that suggestion causes a caller, and the E0308 of a `for` loop that's the last expression of a function. Then minigrep runs on the poem, and a wrong `search` that still passes the Book's one test shows why a test suite needs more than one case."
minutes: 45
objectives:
  - "Develop a function test first: a failing test, just enough code to pass it, then refactor, and repeat"
  - "Write a multi-line string in a test with a backslash after the opening quote"
  - "Tie the returned slices' lifetime to the right parameter, and know why the compiler's suggestion is wrong here"
  - "Split text into lines with `lines` and test each with `contains`, and know what they do with `\\r\\n` and an empty query"
  - "Add tests that a plausible wrong implementation fails"
sources:
  - title: The Rust Programming Language, Adding Functionality with Test-Driven Development
    url: https://doc.rust-lang.org/book/ch12-04-testing-the-librarys-functionality.html
  - title: std, str::lines
    url: https://doc.rust-lang.org/std/primitive.str.html#method.lines
  - title: std, str::contains
    url: https://doc.rust-lang.org/std/primitive.str.html#method.contains
resources:
  - title: The Rust Reference, String literals
    url: https://doc.rust-lang.org/reference/tokens.html#string-literals
    kind: reference
    note: "A backslash at the end of a line in a string literal removes the newline and the whitespace at the start of the next line."
  - title: The Rust Programming Language, Validating References with Lifetimes
    url: https://doc.rust-lang.org/book/ch10-03-lifetime-syntax.html
    kind: guide
    note: "The lifetime annotations and elision rules that `search`'s signature uses; the *Lifetimes* module covers them."
---

## Test first

The Book writes `search` with test-driven development, TDD:

1. "Write a test that fails and run it to make sure it fails for the reason you expect."
2. "Write or modify just enough code to make the new test pass."
3. "Refactor the code you just added or changed and make sure the tests continue to pass."
4. "Repeat from step 1!"

"Writing the test before you write the code that makes the test pass helps maintain high test coverage throughout the process." `search` is in `src/lib.rs` now, so a unit test can call it with a query and a text, without running the program or reading a file.

## A test for the function you wish you had

Listing 12-15 adds a test module under `search`, which still has `unimplemented!()` for a body:

```console runnable
$ cat src/lib.rs
pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
    unimplemented!();
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn one_result() {
        let query = "duct";
        let contents = "\
Rust:
safe, fast, productive.
Pick three.";

        assert_eq!(vec!["safe, fast, productive."], search(query, contents));
    }
}
$ cargo test 2>&1 | sed -n '/^running 1 test/,$p'
running 1 test
test tests::one_result ... FAILED

failures:

---- tests::one_result stdout ----

thread 'tests::one_result' (285397) panicked at src/lib.rs:2:5:
not implemented
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::one_result

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

- `#[cfg(test)]` compiles the module only for `cargo test`, and `use super::*;` brings `search` into it from the module above.
- `contents` is three lines, and only the second contains `duct`, in `productive`. The test says what `search` must return: that line, alone, in a vector.
- `assert_eq!(vec!["safe, fast, productive."], search(query, contents))` puts the expected value first. `assert_eq!` doesn't care which side is which: it prints them as `left` and `right`.
- The test fails, as TDD wants, but for the wrong reason: `search` panicked, `not implemented`, at `src/lib.rs:2:5`. It never got to the assertion.

## The backslash after the quote

The Book: "note that the backslash after the opening double quote tells Rust not to put a newline character at the beginning of the contents of this string literal". A small program shows what it does:

```console runnable
$ cat src/main.rs
fn main() {
    let with = "\
Rust:
safe";
    let without = "
Rust:
safe";
    let indented = "one \
                    two";
    println!("{with:?}");
    println!("{without:?}");
    println!("{indented:?}");
}
$ cargo run -q
"Rust:\nsafe"
"\nRust:\nsafe"
"one two"
```

- `with` starts with `Rust:`: the backslash and the newline after it are gone.
- `without` starts with `\n`, the newline after the quote.
- `indented`: a backslash at the end of any line removes the newline and the spaces at the start of the next one. That's why the test's lines start at column 0: indenting them would put the spaces in the string.

## Just enough to fail

Listing 12-16 makes `search` return an empty vector, so the test gets to its assertion:

```console runnable
$ head -n 3 src/lib.rs
pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
    vec![]
}
$ cargo test
   Compiling minigrep v0.1.0 (/home/learner/lab/minigrep)
warning: unused variable: `query`
 --> src/lib.rs:1:19
  |
1 | pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
  |                   ^^^^^ help: if this is intentional, prefix it with an underscore: `_query`
  |
  = note: `#[warn(unused_variables)]` (part of `#[warn(unused)]`) on by default

warning: unused variable: `contents`
 --> src/lib.rs:1:32
  |
1 | pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
  |                                ^^^^^^^^ help: if this is intentional, prefix it with an underscore: `_contents`

warning: `minigrep` (lib) generated 2 warnings (run `cargo fix --lib -p minigrep` to apply 2 suggestions)
warning: `minigrep` (lib test) generated 2 warnings (2 duplicates)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.09s
     Running unittests src/lib.rs (target/debug/deps/minigrep-3693971f33ba7f49)

running 1 test
test tests::one_result ... FAILED

failures:

---- tests::one_result stdout ----

thread 'tests::one_result' (285472) panicked at src/lib.rs:17:9:
assertion `left == right` failed
  left: ["safe, fast, productive."]
 right: []
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::one_result

test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

- The two warnings are from the compiler: `query` and `contents` aren't used yet. `(lib test) generated 2 warnings (2 duplicates)`: the test build of the library compiled the same code, and found the same two.
- `Running unittests src/lib.rs` is the library's test binary. Cargo stopped after it failed, before the binary's and the doc tests.
- `assertion left == right failed`, with `left: ["safe, fast, productive."]` and `right: []`: the expected line, and what `search` returned. The test fails for the reason it should: `search` doesn't search yet.

## The lifetime in the signature

`search` returns slices of the text it's given. The Book: "we tell Rust that the data returned by the search function will live as long as the data passed into the search function in the contents argument." Without the annotations:

```console runnable
$ head -n 1 src/lib.rs
pub fn search(query: &str, contents: &str) -> Vec<&str> {
$ cargo build -q
error[E0106]: missing lifetime specifier
 --> src/lib.rs:1:51
  |
1 | pub fn search(query: &str, contents: &str) -> Vec<&str> {
  |                      ----            ----         ^ expected named lifetime parameter
  |
  = help: this function's return type contains a borrowed value, but the signature does not say whether it is borrowed from `query` or `contents`
help: consider introducing a named lifetime parameter
  |
1 | pub fn search<'a>(query: &'a str, contents: &'a str) -> Vec<&'a str> {
  |              ++++         ++                 ++              ++

For more information about this error, try `rustc --explain E0106`.
error: could not compile `minigrep` (lib) due to 1 previous error
```

- `error[E0106]: missing lifetime specifier`: two reference parameters, so the elision rules can't choose which one the returned `&str`s borrow from. The `help` says so: `the signature does not say whether it is borrowed from query or contents`.
- The suggestion puts `'a` on both parameters and the result. It compiles, and it's wrong. The Book: "Note that the help text suggests specifying the same lifetime parameter for all the parameters and the output type, which is incorrect! Because contents is the parameter that contains all of our text and we want to return the parts of that text that match, we know contents is the only parameter that should be connected to the return value using the lifetime syntax."

The section *Why only contents* shows a caller the suggestion breaks.

## Lines that contain the query

The Book's plan for `search`: "Iterate through each line of the contents." "Check whether the line contains our query string." "If it does, add it to the list of values we're returning." "If it doesn't, do nothing." "Return the list of results that match." Listings 12-17 and 12-18 do the first two, and don't compile yet:

```console runnable
$ cat src/lib.rs
pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
    for line in contents.lines() {
        if line.contains(query) {
            // do something with line
        }
    }
}
$ cargo build -q
error[E0308]: mismatched types
 --> src/lib.rs:2:5
  |
1 |   pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
  |                                                        ------------ expected `Vec<&'a str>` because of return type
2 | /     for line in contents.lines() {
3 | |         if line.contains(query) {
... |
6 | |     }
  | |_____^ expected `Vec<&str>`, found `()`
  |
  = note: expected struct `Vec<&'a str>`
          found unit type `()`
  = note: `for` loops evaluate to unit type `()`
help: consider returning a value here
  |
6 ~     }
7 +     /* `Vec<&'a str>` value */
  |

For more information about this error, try `rustc --explain E0308`.
error: could not compile `minigrep` (lib) due to 1 previous error
```

- `contents.lines()` is an iterator over the lines, as `&str`s that point into `contents`. `for` takes them one at a time.
- `line.contains(query)` is true when `query` appears anywhere in the line.
- `error[E0308]: mismatched types`: the `for` loop is the last expression of the function, and `for loops evaluate to unit type ()`. The signature promised a `Vec<&'a str>`.

## Storing the lines

Listing 12-19 collects the matches in a vector and returns it:

```console runnable
$ sed -n '1,/^}/p' src/lib.rs
pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
    let mut results = Vec::new();

    for line in contents.lines() {
        if line.contains(query) {
            results.push(line);
        }
    }

    results
}
$ cargo test
   Compiling minigrep v0.1.0 (/home/learner/lab/minigrep)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.14s
     Running unittests src/lib.rs (target/debug/deps/minigrep-3693971f33ba7f49)

running 1 test
test tests::one_result ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

     Running unittests src/main.rs (target/debug/deps/minigrep-68f7e1ee14ce03f0)

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

   Doc-tests minigrep

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `let mut results = Vec::new();`: the element type comes from what's pushed, `&'a str`, and from the return type.
- `results.push(line)` keeps the line itself, a slice of `contents`, not a copy. That's what the `'a` on `contents` and on the result allows.
- `results` on the last line, without `;`, is the return value.
- No warnings: `query` and `contents` are used.
- `cargo test` ran three things. `Running unittests src/lib.rs`: the library's tests, `test tests::one_result ... ok`. `Running unittests src/main.rs`: the binary's, which has none. `Doc-tests minigrep`: the library's documentation examples, none yet. Each prints its `test result`.

That's step 2; step 3 refactors with the tests green. The Book leaves the loop as it is for now: "it doesn't take advantage of some useful features of iterators." Lesson 6 does.

## Why only contents

With `'a` on both parameters, as the compiler suggested, a caller whose query doesn't live as long as the text can't use the result:

```console runnable
$ head -n 1 src/lib.rs
pub fn search<'a>(query: &'a str, contents: &'a str) -> Vec<&'a str> {
$ sed -n '/^fn query_dropped_first/,$p' src/lib.rs
fn query_dropped_first() {
    let contents = String::from("one\ntwo");
    let found;
    {
        let query = String::from("tw");
        found = search(&query, &contents);
    }
    assert_eq!(found, vec!["two"]);
}
$ cargo test -q
error[E0597]: `query` does not live long enough
  --> src/lib.rs:35:24
   |
32 |     let found;
   |         ----- variable `found` declared here
33 |     {
34 |         let query = String::from("tw");
   |             ----- binding `query` declared here
35 |         found = search(&query, &contents);
   |                        ^^^^^^ borrowed value does not live long enough
36 |     }
   |     - `query` dropped here while still borrowed
37 |     assert_eq!(found, vec!["two"]);
   |     ------------------------------ borrow later used here
   |
   = note: `found` is a collection that stores borrowed references, but `query` does not live long enough to be stored in it
   = help: buffer reuse with borrowed references requires unsafe code or restructuring

For more information about this error, try `rustc --explain E0597`.
error: could not compile `minigrep` (lib test) due to 1 previous error
$ head -n 1 src/lib.rs
pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
$ cargo test -q --lib

running 2 tests
..
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `found` keeps slices of `contents`, which lives to the end of the test. `query` is dropped at the inner `}`.
- With `query: &'a str`, the result's `'a` must fit both: it's no longer than `query`'s borrow. `error[E0597]: query does not live long enough`, with `found` used later by the `assert_eq!`.
- With the Book's signature, `query` has its own lifetime, not tied to the result, and both tests pass. The returned lines borrow from `contents` only, and the signature says so.

## Running minigrep

The program works now. Each line `search` returns is printed by `run`:

```console runnable
$ cargo run -q -- frog poem.txt
How public, like a frog
$ cargo run -q -- body poem.txt
I'm nobody! Who are you?
Are you nobody, too?
How dreary to be somebody!
$ cargo run -q -- monomorphization poem.txt; echo "exit status $?"
exit status 0
```

- `frog` is in one line. `body` is in three, in `nobody` and `somebody`: `contains` matches inside words.
- `monomorphization` is in none: nothing printed, and `exit status 0`. `grep` exits with 1 when nothing matched; lesson 5 makes minigrep do the same.

## What lines and contains do

The std documentation for `lines`: "Lines are split at line endings that are either newlines (\n) or sequences of a carriage return followed by a line feed (\r\n)." And "Line terminators are not included in the lines returned by the iterator."

```console runnable
$ printf 'a frog\r\nno toads\r\n' > crlf.txt
$ cargo run -q -- frog crlf.txt | od -c
0000000   a       f   r   o   g  \n
0000007
$ cargo run -q -- '' poem.txt | cat -n
     1	I'm nobody! Who are you?
     2	Are you nobody, too?
     3	Then there's a pair of us - don't tell!
     4	They'd banish us, you know.
     5	
     6	How dreary to be somebody!
     7	How public, like a frog
     8	To tell your name the livelong day
     9	To an admiring bog!
```

- `crlf.txt` has Windows line endings. The line `a frog` comes back without its `\r`, and `println!` adds `\n`: `od -c` shows `a frog\n`, 7 bytes.
- An empty query is in every line, the empty one too: `"".contains` is true for any string. `cat -n` numbers the 9 lines minigrep printed, the whole poem.

## What one test doesn't catch

The test passed, so `search` works for that test. Here is a `search` that returns as soon as it finds a line:

```console runnable
$ sed -n '1,/^}/p' src/lib.rs
pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
    for line in contents.lines() {
        if line.contains(query) {
            return vec![line];
        }
    }
    vec![]
}
$ cargo test -q --lib

running 1 test
.
test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

$ cargo run -q -- body poem.txt
I'm nobody! Who are you?
```

- The Book's test passes: its text has one matching line, so returning the first one is right for it.
- The program is wrong: `body` printed one line, and the poem has three.

A test suite is good when the wrong implementations someone could write fail it. The last task of this lesson gives you five, and asks for tests that each one fails.

## Check yourself

```quiz
id: tdd-order
question: "In TDD, what comes right after writing a new test?"
options:
  - text: "Running it, to see it fail for the reason you expect"
    correct: true
  - text: "Writing the code that makes it pass"
    why: "First, watch it fail: a test that passes before the code exists tests nothing."
  - text: "Refactoring"
    why: "Refactoring comes once the test passes, and keeps it passing."
explain: "Listing 12-15's test failed with `not implemented`: the wrong reason, so Listing 12-16 made it fail on the assertion."
```

```quiz
id: why-vec-empty
question: "Why does Listing 12-16 make `search` return `vec![]` before writing the real body?"
options:
  - text: "So the test reaches its assertion and fails there, not on the panic of `unimplemented!()`"
    correct: true
  - text: "Because a function must return a value to be tested"
    why: "`unimplemented!()` compiles: it returns `!`. It panics when it runs."
  - text: "So the test passes"
    why: "It fails: `right: []` isn't the expected line."
explain: "The failure now says what's missing: the line `search` should have returned."
```

```quiz
id: backslash-literal
question: "What does the backslash in `let contents = \"\\` (then a newline, then `Rust:`) do?"
options:
  - text: "Removes the newline after the quote, so the string starts with `Rust:`"
    correct: true
  - text: "Escapes the quote"
    why: "That would be `\\\"`. Here the backslash is the last character of the line."
  - text: "Keeps the newline, so the string starts with `\\n`"
    why: "Without the backslash, `without` started with `\\n`. With it, `with` didn't."
explain: "It also removes the spaces at the start of the next line, so the test's lines start at column 0."
```

```quiz
id: e0106-help
question: "For `search(query: &str, contents: &str) -> Vec<&str>`, the compiler suggests `'a` on both parameters and the result. Why does the Book not follow it?"
options:
  - text: "The results borrow only from `contents`; tying them to `query` too would limit callers for no reason"
    correct: true
  - text: "It doesn't compile"
    why: "It compiles. The test whose query was dropped first is what failed, with E0597."
  - text: "Lifetimes can't be put on `&str` parameters"
    why: "Both `&'a str` parameters compiled."
explain: "\"we know contents is the only parameter that should be connected to the return value using the lifetime syntax.\""
```

```quiz
id: e0597-query
question: "With `'a` on `query` too, `found = search(&query, &contents);` with `query` dropped before `found` is used fails how?"
options:
  - text: "`error[E0597]: query does not live long enough`"
    correct: true
  - text: "It compiles, and `found` points to freed memory"
    why: "The borrow checker doesn't allow that: the signature ties `found` to `query`."
  - text: "`error[E0106]: missing lifetime specifier`"
    why: "The signature has its lifetimes. The error is at the call."
explain: "With the Book's signature, the same test compiled and passed."
```

```quiz
id: for-is-unit
question: "Listing 12-18 ends `search` with its `for` loop. Why does it fail with E0308?"
options:
  - text: "A `for` loop's value is `()`, and the function must return a `Vec<&'a str>`"
    correct: true
  - text: "`lines()` can't be used in a `for`"
    why: "It returns an iterator, which `for` takes. The error points at the whole loop as the function's value."
  - text: "`contains` returns an `Option`"
    why: "It returns `bool`, which is what `if` needs."
explain: "`for loops evaluate to unit type ()`: Listing 12-19 adds `results` after the loop."
```

```quiz
id: push-line
question: "What does `results.push(line)` put in the vector?"
options:
  - text: "A `&str` that points into `contents`: no text is copied"
    correct: true
  - text: "A `String` copy of the line"
    why: "That would need `line.to_string()`, and a `Vec<String>` return type."
  - text: "The line's index"
    why: "`lines()` gives the lines themselves, as slices."
explain: "That's why the result's lifetime is tied to `contents`."
```

```quiz
id: crlf-lines
question: "A file has `a frog\\r\\n`. What line does `lines()` give `search`?"
options:
  - text: "`a frog`, without `\\r` or `\\n`"
    correct: true
  - text: "`a frog\\r`"
    why: "A `\\r` followed by `\\n` is a line ending, removed with it. A `\\r` alone would stay."
  - text: "`a frog\\r\\n`"
    why: "\"Line terminators are not included in the lines returned by the iterator.\""
explain: "`od -c` showed `a frog\\n`: `println!`'s newline only."
```

```quiz
id: empty-query
question: "`minigrep '' poem.txt` prints what?"
options:
  - text: "Every line of the poem, the empty one too"
    correct: true
  - text: "Nothing"
    why: "The empty string is in every string, so `contains(\"\")` is always true."
  - text: "Only the empty line"
    why: "That would be equality. `contains` looks for the query inside each line."
explain: "`cat -n` counted 9 lines: the whole file."
```

```quiz
id: one-test-enough
question: "A `search` that returns only the first matching line passes the Book's test. Why?"
options:
  - text: "The test's text has one matching line, so the first is all of them"
    correct: true
  - text: "`assert_eq!` compares only the first element"
    why: "It compares the whole vectors: a second element would fail it."
  - text: "The test doesn't call `search`"
    why: "It does. It just never gives it a text with two matches."
explain: "A test with two matching lines tells the two apart. `minigrep body poem.txt` did, printing one line of three."
```

```command
id: lib-tests-only
question: "Run only the library's unit tests."
accept: [cargo test --lib]
pattern: '^cargo test( -q)? --lib$'
placeholder: cargo test …
```

```command
id: run-one-result
question: "Run only the test `one_result`."
accept: [cargo test one_result]
pattern: '^cargo test( -q)?( --lib)? (tests::)?one_result$'
placeholder: cargo test …
```

## Practice

The three steps of TDD, on `search` in `~/lab/minigrep/src/lib.rs`.

```task
id: failing-test
title: A test that fails for the right reason
goal: |
  In `~/lab/minigrep/src/lib.rs`, add Listing 12-15's test, `one_result`, in a `tests` module, and give `search` just enough of a body for the test to fail on its assertion, not on a panic in `search`, as Listing 12-16 does. Leave `search`'s signature as it is.
hints:
  - "The test module goes under `search`, with `#[cfg(test)]`, `mod tests`, `use super::*;` and `#[test]`."
  - "`vec![]` is an empty vector of the return type."
  - "`cargo test` should print `left` and `right`, not `not implemented`."
folder: /home/learner/lab/minigrep
setup: |
  @include shared/minigrep.sh
  minigrep 5
checks:
  - name: "`cargo test` fails on the assertion, with the expected line and nothing"
    run: |
      cd /home/learner/lab/minigrep && cargo test -q --lib 2>&1 | grep -E '^ *(left|right):|not implemented' | sed 's/^ *//'
    expect: |
      left: ["safe, fast, productive."]
      right: []
  - name: The test is tests::one_result
    run: |
      cd /home/learner/lab/minigrep && cargo test -q --lib -- --list 2>/dev/null | grep ': test$'
    expect: "tests::one_result: test"
  - name: "`search` has the Book's signature"
    run: |
      cd /home/learner/lab/minigrep 2>/dev/null && sy-test <<'RS'
      use minigrep::search;

      #[test]
      fn signature() {
          let f: for<'a> fn(&str, &'a str) -> Vec<&'a str> = search;
          let _ = f;
      }
      RS
    expect: ok
solution: |
  cd /home/learner/lab/minigrep
  cat > src/lib.rs <<'RS'
  pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
      vec![]
  }

  #[cfg(test)]
  mod tests {
      use super::*;

      #[test]
      fn one_result() {
          let query = "duct";
          let contents = "\
  Rust:
  safe, fast, productive.
  Pick three.";

          assert_eq!(vec!["safe, fast, productive."], search(query, contents));
      }
  }
  RS
  cargo test
```

```task
id: pass-the-test
title: Make it pass
goal: |
  Write `search` in `~/lab/minigrep/src/lib.rs`, as Listing 12-19 does: it returns every line of `contents` that contains `query`, in order, as slices of `contents`. The test passes, and minigrep prints the matching lines of a file.
hints:
  - "`contents.lines()` gives the lines; `line.contains(query)` tests one."
  - "`results.push(line)` in a `let mut results = Vec::new();`, then `results` as the last expression."
  - "`cargo run -- body poem.txt` prints three lines."
folder: /home/learner/lab/minigrep
setup: |
  @include shared/minigrep.sh
  minigrep 6
checks:
  - name: The tests pass
    run: |
      cd /home/learner/lab/minigrep && { cargo test -q >/dev/null 2>&1 && echo ok || cargo test -q 2>&1 | grep -E '^error|panicked|left:|right:' | head -n 8; }
    expect: ok
  - name: "`search` finds every line, in order, as it is"
    run: |
      cd /home/learner/lab/minigrep 2>/dev/null && sy-test <<'RS'
      use minigrep::search;

      #[test]
      fn every_line_in_order() {
          assert_eq!(search("frog", "a frog\nnothing\nfrogs\nfrog"), vec!["a frog", "frogs", "frog"]);
      }

      #[test]
      fn none() {
          assert!(search("toad", "a frog\nfrogs").is_empty());
      }

      #[test]
      fn case_matters() {
          assert_eq!(search("Frog", "frog\nFrog"), vec!["Frog"]);
      }

      #[test]
      fn whole_lines() {
          assert_eq!(search("og", "  a frog  \nbog\r\n"), vec!["  a frog  ", "bog"]);
      }
      RS
    expect: ok
  - name: "minigrep finds frog, body, and no monomorphization in the poem"
    run: |
      @include shared/mg.sh
      mg frog poem.txt; mg body poem.txt; mg monomorphization poem.txt; echo end
    expect: |
      How public, like a frog
      I'm nobody! Who are you?
      Are you nobody, too?
      How dreary to be somebody!
      end
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/minigrep
    expect: ok
solution: |
  cd /home/learner/lab/minigrep
  cat > src/lib.rs <<'RS'
  pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
      let mut results = Vec::new();

      for line in contents.lines() {
          if line.contains(query) {
              results.push(line);
          }
      }

      results
  }

  #[cfg(test)]
  mod tests {
      use super::*;

      #[test]
      fn one_result() {
          let query = "duct";
          let contents = "\
  Rust:
  safe, fast, productive.
  Pick three.";

          assert_eq!(vec!["safe, fast, productive."], search(query, contents));
      }
  }
  RS
  cargo test
  cargo run -- body poem.txt
```

```task
id: more-tests
title: Tests that catch wrong searches
goal: |
  Add tests to the `tests` module in `~/lab/minigrep/src/lib.rs` so that each of these wrong versions of `search` fails at least one test: it returns only the first line that matches; it skips the first line of `contents`; it skips the last line; it ignores case; it trims the spaces at the start and end of the lines it returns. The tests pass on your `search`.
hints:
  - "A text with two matching lines, the first and the last, catches three of them."
  - "`search(\"Rust\", \"Rust:\\ntrust me.\")` should return only `Rust:`."
  - "A matching line with spaces around it catches the last one."
folder: /home/learner/lab/minigrep
setup: |
  @include shared/minigrep.sh
  minigrep 7
checks:
  - name: The tests pass
    run: |
      cd /home/learner/lab/minigrep && { cargo test -q >/dev/null 2>&1 && echo ok || cargo test -q 2>&1 | grep -E '^error|panicked|left:|right:' | head -n 8; }
    expect: ok
  - name: The tests catch each wrong search
    run: |
      @include shared/mg.sh
      mgmutants search <<'RS'
      #### search returns only the first line that matches
      pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
          for line in contents.lines() {
              if line.contains(query) {
                  return vec![line];
              }
          }
          vec![]
      }
      #### search skips the first line
      pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
          let mut results = Vec::new();
          for line in contents.lines().skip(1) {
              if line.contains(query) {
                  results.push(line);
              }
          }
          results
      }
      #### search skips the last line
      pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
          let lines: Vec<&str> = contents.lines().collect();
          let mut results = Vec::new();
          for line in &lines[..lines.len().saturating_sub(1)] {
              if line.contains(query) {
                  results.push(*line);
              }
          }
          results
      }
      #### search ignores case
      pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
          let mut results = Vec::new();
          for line in contents.lines() {
              if line.to_lowercase().contains(&query.to_lowercase()) {
                  results.push(line);
              }
          }
          results
      }
      #### search trims the lines it returns
      pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
          let mut results = Vec::new();
          for line in contents.lines() {
              if line.contains(query) {
                  results.push(line.trim());
              }
          }
          results
      }
      RS
    expect: ok
    timeout: 60
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/minigrep
    expect: ok
solution: |
  cd /home/learner/lab/minigrep
  cat > src/lib.rs <<'RS'
  pub fn search<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
      let mut results = Vec::new();

      for line in contents.lines() {
          if line.contains(query) {
              results.push(line);
          }
      }

      results
  }

  #[cfg(test)]
  mod tests {
      use super::*;

      #[test]
      fn one_result() {
          let query = "duct";
          let contents = "\
  Rust:
  safe, fast, productive.
  Pick three.";

          assert_eq!(vec!["safe, fast, productive."], search(query, contents));
      }

      #[test]
      fn several_results() {
          let contents = "\
  one frog
  no match
  two frogs";

          assert_eq!(vec!["one frog", "two frogs"], search("frog", contents));
      }

      #[test]
      fn first_line() {
          assert_eq!(vec!["frog first"], search("frog", "frog first\nsecond"));
      }

      #[test]
      fn matches_case() {
          assert_eq!(vec!["Rust:"], search("Rust", "Rust:\ntrust me."));
      }

      #[test]
      fn keeps_spaces() {
          assert_eq!(vec!["  a frog "], search("frog", "  a frog \nnone"));
      }
  }
  RS
  cargo test
```
