---
id: environment-variables
title: "Environment variables"
summary: "minigrep learns to ignore case when the environment variable `IGNORE_CASE` is set. Test first again: a second test that fails with E0425, a skeleton that fails its assertion, then `search_case_insensitive`, which lowercases the query and each line. On the way: what `to_lowercase` doesn't do (ß, and the Turkish İ), the E0063 of a new field nobody sets, and `env::var(\"IGNORE_CASE\").is_ok()`, which is true for any value, `0` and the empty string too, and false for a value that isn't valid Unicode. Then the Book's exercise: a command-line argument that wins over the variable."
minutes: 45
objectives:
  - "Add a case-insensitive search test first, then the function that lowercases the query and each line"
  - "Know that `to_lowercase` returns a new `String`, and which cases it gets wrong"
  - "Add a field to `Config` and set it in `Config::build`"
  - "Check whether an environment variable is set with `env::var(...).is_ok()`, and know which values count as set"
  - "Set an environment variable for one command, or for the rest of a shell session"
  - "Choose whether a command-line argument or an environment variable wins when both are given"
sources:
  - title: The Rust Programming Language, Working with Environment Variables
    url: https://doc.rust-lang.org/book/ch12-05-working-with-environment-variables.html
  - title: std, env::var
    url: https://doc.rust-lang.org/std/env/fn.var.html
  - title: std, str::to_lowercase
    url: https://doc.rust-lang.org/std/primitive.str.html#method.to_lowercase
resources:
  - title: std, the env module
    url: https://doc.rust-lang.org/std/env/index.html
    kind: reference
    note: "`var_os`, `vars`, `set_var`, `remove_var` and the other functions on the process's environment."
  - title: std, env::VarError
    url: https://doc.rust-lang.org/std/env/enum.VarError.html
    kind: reference
    note: "The two errors `env::var` returns: `NotPresent` and `NotUnicode`."
---

## Ignoring case, on request

The Book adds "an option for case-insensitive searching that the user can turn on via an environment variable". Why not an argument: "We could make this feature a command line option and require that users enter it each time they want it to apply, but by instead making it an environment variable, we allow our users to set the environment variable once and have all their searches be case insensitive in that terminal session."

Two parts: a new function in `src/lib.rs`, written test first like `search`, and a field in `Config` that `run` reads to choose between them.

## Two tests

Listing 12-20 renames the test `one_result` to `case_sensitive`, adds a line to its text, and adds a test for a function that doesn't exist yet:

```console runnable
$ sed -n '/^#\[cfg(test)\]/,$p' src/lib.rs
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn case_sensitive() {
        let query = "duct";
        let contents = "\
Rust:
safe, fast, productive.
Pick three.
Duct tape.";

        assert_eq!(vec!["safe, fast, productive."], search(query, contents));
    }

    #[test]
    fn case_insensitive() {
        let query = "rUsT";
        let contents = "\
Rust:
safe, fast, productive.
Pick three.
Trust me.";

        assert_eq!(
            vec!["Rust:", "Trust me."],
            search_case_insensitive(query, contents)
        );
    }
}
$ cargo test -q
error[E0425]: cannot find function `search_case_insensitive` in this scope
  --> src/lib.rs:40:13
   |
40 |             search_case_insensitive(query, contents)
   |             ^^^^^^^^^^^^^^^^^^^^^^^ not found in this scope

For more information about this error, try `rustc --explain E0425`.
error: could not compile `minigrep` (lib test) due to 1 previous error
```

- `case_sensitive` has a new last line, `Duct tape.`, with a capital `D`. `search` must not return it for `duct`. The Book: "Changing the old test in this way helps ensure that we don't accidentally break the case-sensitive search functionality that we've already implemented."
- `case_insensitive` searches for `rUsT`, which matches `Rust:` and `Trust me.` only when case is ignored. The expected lines are as they are in the text, `Rust:` with its capital: the function returns the lines, not lowercased copies.
- `error[E0425]: cannot find function search_case_insensitive in this scope`, at `src/lib.rs:40:13`, the call in the new test. `(lib test)`: the library's test build is the one that failed. The test fails, as TDD wants: "it will fail to compile because we haven't yet defined the search_case_insensitive function."

## A skeleton that fails

The Book: "Feel free to add a skeleton implementation that always returns an empty vector, similar to the way we did for the search function in Listing 12-16 to see the test compile and fail." With the same signature as `search`:

```console runnable
$ sed -n '/^pub fn search_case_insensitive/,/^}/p' src/lib.rs
pub fn search_case_insensitive<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
    vec![]
}
$ cargo test -q 2>&1 | sed -n '/^running/,$p'
running 2 tests
. 1/2
tests::case_insensitive --- FAILED

failures:

---- tests::case_insensitive stdout ----

thread 'tests::case_insensitive' (311973) panicked at src/lib.rs:42:9:
assertion `left == right` failed
  left: ["Rust:", "Trust me."]
 right: []
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace


failures:
    tests::case_insensitive

test result: FAILED. 1 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--lib`
```

- `running 2 tests`, then `.` for the test that passed and `1/2`: with `-q`, `cargo test` prints a dot per test that passes, and the count so far.
- `tests::case_insensitive --- FAILED`: `left` is the expected `["Rust:", "Trust me."]`, `right` is the empty vector.
- `1 passed`: `case_sensitive`, as it should: `search` still matches case, so `Duct tape.` isn't returned.
- `(310029)` after the thread's name is the thread's id. It changes from run to run.

## Lowercase both sides

Listing 12-21 is `search` with two calls to `to_lowercase`:

```console runnable
$ sed -n '/^pub fn search_case_insensitive/,/^}/p' src/lib.rs
pub fn search_case_insensitive<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
    let query = query.to_lowercase();
    let mut results = Vec::new();

    for line in contents.lines() {
        if line.to_lowercase().contains(&query) {
            results.push(line);
        }
    }

    results
}
$ cargo test -q

running 2 tests
..
test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

- `let query = query.to_lowercase();` shadows the parameter. The new `query` is a `String`: "calling to_lowercase creates new data rather than referencing existing data." `rUsT` has no lowercase `u` or `t` for a slice to point to, so `rust` is in a new `String`."
- `line.to_lowercase().contains(&query)`: a lowercased copy of the line, which lives only for the test. The `&` gives `contains` a `&String`, which it takes as a string slice.
- `results.push(line)` pushes the line itself, a slice of `contents`, so the function keeps `search`'s signature and returns the lines as they are.
- `2 passed` in the library's tests. The binary's unit tests and the doc tests run none, as before.

## What to_lowercase does

The Book: "While to_lowercase will handle basic Unicode, it won't be 100 percent accurate." A small program lowercases four strings and prints each result, its length in bytes and its characters' code points in hex:

```console runnable
$ cat src/main.rs
fn main() {
    for s in ["rUsT", "Straße", "STRASSE", "İstanbul"] {
        let lower = s.to_lowercase();
        let points: Vec<String> = lower.chars().map(|c| format!("{:04X}", c as u32)).collect();
        println!(
            "{s:9} {lower:9} {} bytes, {}",
            lower.len(),
            points.join(" ")
        );
    }
}
$ cargo run -q
rUsT      rust      4 bytes, 0072 0075 0073 0074
Straße    straße    7 bytes, 0073 0074 0072 0061 00DF 0065
STRASSE   strasse   7 bytes, 0073 0074 0072 0061 0073 0073 0065
İstanbul  i̇stanbul 10 bytes, 0069 0307 0073 0074 0061 006E 0062 0075 006C
```

- `rUsT` is `rust`, 4 bytes, `0072 0075 0073 0074`: `r`, `u`, `s`, `t`.
- `Straße` keeps its `ß`, `00DF`: it's already lowercase. `STRASSE` is `strasse`. In German, `ß` is written `SS` in capitals, but the lowercase strings differ, so a search for `STRASSE` that ignores case doesn't find `Straße`.
- `İstanbul`, with a capital I with a dot, is `0069 0307`: an `i` followed by U+0307, a combining dot above, then `stanbul`. 10 bytes. The std documentation: to_lowercase "does not handle locale-specific casing, like Turkish and Azeri I/ı/İ/i".
- The `10 bytes` column is one place to the left on that line: `{lower:9}` pads to 9 characters, and the combining dot is a character that takes no column on the screen.

minigrep does the same with a file of three lines:

```console runnable
$ printf 'Straße 5\nİstanbul\nISTANBUL\n' > cities.txt
$ IGNORE_CASE=1 cargo run -q -- STRASSE cities.txt
$ IGNORE_CASE=1 cargo run -q -- straße cities.txt
Straße 5
$ IGNORE_CASE=1 cargo run -q -- istanbul cities.txt
ISTANBUL
```

- `STRASSE` prints nothing, and `straße` finds `Straße 5`.
- `istanbul` finds `ISTANBUL` only: `İstanbul` lowercased contains `i` and a dot, not `istanbul`.

"If we were writing a real application, we'd want to do a bit more work here, but this section is about environment variables, not Unicode, so we'll leave it at that here."

## A field for the choice

`run` needs to know which function to call. The Book adds a `bool` to `Config`: "Adding this field will cause compiler errors because we aren't initializing this field anywhere yet":

```console runnable
$ sed -n '/^pub struct Config/,/^}/p' src/main.rs
pub struct Config {
    pub query: String,
    pub file_path: String,
    pub ignore_case: bool,
}
$ cargo build -q
error[E0063]: missing field `ignore_case` in initializer of `Config`
  --> src/main.rs:37:12
   |
37 |         Ok(Config { query, file_path })
   |            ^^^^^^ missing `ignore_case`

For more information about this error, try `rustc --explain E0063`.
error: could not compile `minigrep` (bin "minigrep") due to 1 previous error
```

- `error[E0063]: missing field ignore_case in initializer of Config`, at `src/main.rs:37:12`: `Config::build`'s `Ok(Config { query, file_path })`. A struct literal must set every field.
- The Book's listing also makes the struct and its fields `pub`. `Config` is in `main.rs`, where nothing outside the binary uses it, so `pub` changes nothing here.

## Reading IGNORE_CASE

Listing 12-22 makes `run` choose, and Listing 12-23 sets the field in `Config::build`:

```console runnable
$ sed -n '/^impl Config/,$p' src/main.rs
impl Config {
    fn build(args: &[String]) -> Result<Config, &'static str> {
        if args.len() < 3 {
            return Err("not enough arguments");
        }

        let query = args[1].clone();
        let file_path = args[2].clone();

        let ignore_case = env::var("IGNORE_CASE").is_ok();

        Ok(Config {
            query,
            file_path,
            ignore_case,
        })
    }
}

fn run(config: Config) -> Result<(), Box<dyn Error>> {
    let contents = fs::read_to_string(config.file_path)?;

    let results = if config.ignore_case {
        search_case_insensitive(&config.query, &contents)
    } else {
        search(&config.query, &contents)
    };

    for line in results {
        println!("{line}");
    }

    Ok(())
}
$ sed -n '1,/^use minigrep/p' src/main.rs
use std::env;
use std::error::Error;
use std::fs;
use std::process;

use minigrep::{search, search_case_insensitive};
$ cargo build -q
```

- `env::var("IGNORE_CASE")` is the `env` module that `env::args` comes from, already imported. The Book: "The env::var function returns a Result that will be the successful Ok variant that contains the value of the environment variable if the environment variable is set to any value. It will return the Err variant if the environment variable is not set."
- `.is_ok()` turns that `Result` into `true` or `false`. "We don't care about the value of the environment variable, just whether it's set or unset, so we're checking is_ok rather than using unwrap, expect, or any of the other methods we've seen on Result."
- `Ok(Config { query, file_path, ignore_case })` uses the field init shorthand for all three. rustfmt puts the fields on separate lines: they're wider than 18 characters, its default `struct_lit_width`.
- `let results = if config.ignore_case { ... } else { ... };`: `if` is an expression, and both branches are a `Vec<&str>`, so `results` is one.
- `use minigrep::{search, search_case_insensitive};` imports both functions from the library.
- `cargo build -q` prints nothing: it compiled, without warnings.

## Running it

`to` without the variable, then with it, set for one command by writing it before the command:

```console runnable
$ cargo run -q -- to poem.txt
Are you nobody, too?
How dreary to be somebody!
$ IGNORE_CASE=1 cargo run -q -- to poem.txt
Are you nobody, too?
How dreary to be somebody!
To tell your name the livelong day
To an admiring bog!
```

- Without `IGNORE_CASE`, two lines: `too` and `to`, lowercase.
- With `IGNORE_CASE=1`, two more lines that start with `To`. The shell sets the variable for that one command, `cargo`, and `cargo run` passes its environment to minigrep.

## Any value turns it on

`is_ok` doesn't look at the value:

```console runnable
$ IGNORE_CASE=0 cargo run -q -- to poem.txt
Are you nobody, too?
How dreary to be somebody!
To tell your name the livelong day
To an admiring bog!
$ IGNORE_CASE= cargo run -q -- to poem.txt
Are you nobody, too?
How dreary to be somebody!
To tell your name the livelong day
To an admiring bog!
$ IGNORE_CASE=$(printf 'caf\351') cargo run -q -- to poem.txt
Are you nobody, too?
How dreary to be somebody!
```

- `IGNORE_CASE=0` ignores case. `0` is a value, so the variable is set.
- `IGNORE_CASE=` sets it to the empty string: `env::var` returns `Ok("")`, and case is ignored again.
- `$(printf 'caf\351')` is `caf` and the byte `0xE9`, an `é` in Latin-1, which isn't valid UTF-8. The `env::var` documentation: "Returns VarError::NotUnicode if the variable's value is not valid Unicode. If this is not desired, consider using var_os." `is_ok` is false, and the search matches case, though the variable is set. `env::var_os("IGNORE_CASE").is_some()` would be true for it.
- `env::var` returns `VarError::NotPresent` when "The variable is not set", and also when "The variable's name contains an equal sign or NUL ('=' or '\0')".

## For the whole session

`export` sets the variable for every command that follows in the shell, and `unset` removes it:

```console runnable
$ export IGNORE_CASE=1; cargo run -q -- to poem.txt; unset IGNORE_CASE; cargo run -q -- to poem.txt
Are you nobody, too?
How dreary to be somebody!
To tell your name the livelong day
To an admiring bog!
Are you nobody, too?
How dreary to be somebody!
```

- The first `cargo run` ignores case, and the one after `unset IGNORE_CASE` doesn't.
- This is what the Book means by setting it "once" for "that terminal session". It also shows PowerShell's way, `$Env:IGNORE_CASE=1; cargo run -- to poem.txt`: "This will make IGNORE_CASE persist for the remainder of your shell session." `Remove-Item Env:IGNORE_CASE` removes it.

## Argument or variable

The Book: "Some programs allow arguments and environment variables for the same configuration. In those cases, the programs decide that one or the other takes precedence." It leaves the choice as an exercise: "Decide whether the command line argument or the environment variable should take precedence if the program is run with one set to case sensitive and one set to ignore case."

An argument is written for one command. A variable may have been exported long before, for every search. The last task of this lesson makes the argument win.

## Check yourself

```quiz
id: duct-tape
question: "Why does Listing 12-20 add `Duct tape.` to the text of the case-sensitive test?"
options:
  - text: "So the test fails if `search` starts ignoring case"
    correct: true
  - text: "So `search` returns two lines"
    why: "`duct` with a lowercase `d` isn't in `Duct tape.`: `search` still returns one line."
  - text: "So the case-insensitive test has more lines"
    why: "It's in `case_sensitive`'s text. `case_insensitive` has its own, with `Trust me.`."
explain: "\"Changing the old test in this way helps ensure that we don't accidentally break the case-sensitive search functionality that we've already implemented.\""
```

```quiz
id: e0425-new-test
question: "What does `cargo test` print once the test calls `search_case_insensitive`, before the function exists?"
options:
  - text: "`error[E0425]: cannot find function search_case_insensitive in this scope`"
    correct: true
  - text: "`1 passed; 1 failed`"
    why: "That's with the skeleton. Without the function, the test build doesn't compile."
  - text: "`not implemented`"
    why: "That's the panic of `unimplemented!()`, which this function doesn't have yet either."
explain: "The library's test build fails, `(lib test)`, so no test runs."
```

```quiz
id: query-string
question: "After `let query = query.to_lowercase();`, what type is `query`?"
options:
  - text: "`String`"
    correct: true
  - text: "`&str`"
    why: "That was the parameter. The new `query` shadows it."
  - text: "`&'a str`"
    why: "`'a` is `contents`'s lifetime. The query never had it."
explain: "`to_lowercase` makes new text: `rUsT` has no lowercase `u` or `t` to point to."
```

```quiz
id: returns-original
question: "`search_case_insensitive(\"rUsT\", \"Rust:\\nTrust me.\")` returns what?"
options:
  - text: "`[\"Rust:\", \"Trust me.\"]`"
    correct: true
  - text: "`[\"rust:\", \"trust me.\"]`"
    why: "It pushes `line`, a slice of `contents`, not the lowercased copy."
  - text: "Nothing: the query and the lines differ in case"
    why: "Both are lowercased before `contains` compares them."
explain: "Only the comparison uses the lowercased strings."
```

```quiz
id: strasse
question: "`IGNORE_CASE=1 cargo run -- STRASSE cities.txt` on a file with `Straße 5` prints what?"
options:
  - text: "Nothing: `straße` lowercased keeps its `ß`, and `strasse` isn't in it"
    correct: true
  - text: "`Straße 5`"
    why: "That needs `ß` and `ss` to compare equal. `to_lowercase` changes case only."
  - text: "An error: the query isn't valid Unicode"
    why: "Both are valid UTF-8. They're different strings once lowercased."
explain: "\"While to_lowercase will handle basic Unicode, it won't be 100 percent accurate.\""
```

```quiz
id: e0063-field
question: "Adding `ignore_case: bool` to `Config` makes `cargo build` fail how?"
options:
  - text: "`error[E0063]: missing field ignore_case in initializer of Config`"
    correct: true
  - text: "It compiles, and `ignore_case` is `false`"
    why: "Rust has no default for a field that isn't set: the struct literal must give it."
  - text: "A warning that the field is never read"
    why: "Before that, the struct literal in `Config::build` doesn't compile."
explain: "`Ok(Config { query, file_path })` is missing the new field."
```

```quiz
id: zero-is-set
question: "With Listing 12-23's `env::var(\"IGNORE_CASE\").is_ok()`, what does `IGNORE_CASE=0 cargo run -- to poem.txt` do?"
options:
  - text: "Ignores case: the variable is set, and its value isn't read"
    correct: true
  - text: "Matches case: `0` means off"
    why: "`is_ok` is true for any value: `env::var` returned `Ok(\"0\")`."
  - text: "Fails: `0` isn't a valid value"
    why: "minigrep doesn't check the value. It printed four lines."
explain: "The empty value, `IGNORE_CASE=`, ignores case too."
```

```quiz
id: not-unicode
question: "`IGNORE_CASE` is set to bytes that aren't valid UTF-8. What does minigrep do?"
options:
  - text: "Matches case: `env::var` returns `Err(VarError::NotUnicode(...))`, so `is_ok` is false"
    correct: true
  - text: "Ignores case: the variable is set"
    why: "`env::var_os` would see it. `env::var` returns an error for it."
  - text: "Panics"
    why: "`is_ok` doesn't panic on an `Err`: it returns `false`."
explain: "With `caf\\351`, minigrep printed the two lowercase lines."
```

```quiz
id: one-command
question: "In a shell, `IGNORE_CASE=1 cargo run -- to poem.txt`, then `cargo run -- to poem.txt`. How does the second search treat case?"
options:
  - text: "It matches case: the variable was set for the first command only"
    correct: true
  - text: "It ignores case: the variable stays set"
    why: "A variable written before a command is in that command's environment only. `export` keeps it."
  - text: "It depends on whether the first run finished"
    why: "The shell never set it for itself, only for that one `cargo`."
explain: "`export IGNORE_CASE=1` sets it for every command after, until `unset IGNORE_CASE`."
```

```quiz
id: run-chooses
question: "In Listing 12-22, why can `results` hold the value of either branch of the `if`?"
options:
  - text: "Both functions return a `Vec<&str>` with the lifetime of `contents`"
    correct: true
  - text: "`if` converts both to `String`s"
    why: "There's no conversion: the branches must have the same type."
  - text: "`results` is a `Box<dyn Iterator>`"
    why: "It's the vector one of the two functions returned."
explain: "`if` is an expression. With different types in its branches, it would fail with E0308."
```

```command
id: one-run-ignore
question: "Run minigrep with `cargo run`, with `IGNORE_CASE` set to `1` for that command only, to search `poem.txt` for `to`."
accept: ["IGNORE_CASE=1 cargo run -- to poem.txt"]
pattern: '^IGNORE_CASE=1 cargo run( -q)? -- to poem\.txt$'
placeholder: IGNORE_CASE=…
```

```command
id: unset-var
question: "Remove `IGNORE_CASE` from the shell's environment."
accept: ["unset IGNORE_CASE"]
pattern: '^unset IGNORE_CASE$'
placeholder: unset …
```

## Practice

Case-insensitive search in `~/lab/minigrep`, test first, then the variable that turns it on, then an argument that wins over it.

```task
id: case-insensitive-search
title: A search that ignores case
goal: |
  In `~/lab/minigrep/src/lib.rs`, as Listings 12-20 and 12-21 do: rename the test `one_result` to `case_sensitive` and add the line `Duct tape.` to the end of its text; add the test `case_insensitive`; and write `pub fn search_case_insensitive`, with the same signature as `search`. It returns every line of `contents` that contains `query` whatever the case of either, in order, as the lines are in `contents`. `search` still matches case.
hints:
  - "Write the test first and watch it fail, with E0425, then with a `vec![]` skeleton."
  - "`let query = query.to_lowercase();`, then `line.to_lowercase().contains(&query)`."
  - "Push `line`, not its lowercased copy."
folder: /home/learner/lab/minigrep
setup: |
  @include shared/minigrep.sh
  minigrep 7
checks:
  - name: The tests pass
    run: |
      cd /home/learner/lab/minigrep && { cargo test -q >/dev/null 2>&1 && echo ok || cargo test -q 2>&1 | grep -E '^error|panicked|left:|right:' | head -n 8; }
    expect: ok
  - name: The tests are case_sensitive and case_insensitive
    run: |
      cd /home/learner/lab/minigrep && cargo test -q --lib -- --list 2>/dev/null | grep -E '^tests::case_(sensitive|insensitive): test$' | sort
    expect: |
      tests::case_insensitive: test
      tests::case_sensitive: test
  - name: "`search_case_insensitive` finds every line, whatever its case, as it is"
    run: |
      cd /home/learner/lab/minigrep 2>/dev/null && sy-test <<'RS'
      use minigrep::{search, search_case_insensitive};

      #[test]
      fn signature() {
          let f: for<'a> fn(&str, &'a str) -> Vec<&'a str> = search_case_insensitive;
          let _ = f;
      }

      #[test]
      fn any_case_in_order() {
          assert_eq!(
              search_case_insensitive("FrOg", "a frog\ntoad\nA FROG\nFrogs"),
              vec!["a frog", "A FROG", "Frogs"]
          );
      }

      #[test]
      fn none() {
          assert!(search_case_insensitive("toad", "a frog\nfrogs").is_empty());
      }

      #[test]
      fn search_still_matches_case() {
          assert_eq!(search("duct", "Duct tape.\nproductive"), vec!["productive"]);
      }
      RS
    expect: ok
  - name: The tests catch a search that ignores case, and a case-insensitive search that doesn't
    run: |
      @include shared/mg.sh
      mgmutants search <<'RS'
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
      RS
      mgmutants search_case_insensitive <<'RS'
      #### search_case_insensitive lowercases only the query
      pub fn search_case_insensitive<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
          let query = query.to_lowercase();
          let mut results = Vec::new();
          for line in contents.lines() {
              if line.contains(&query) {
                  results.push(line);
              }
          }
          results
      }
      #### search_case_insensitive lowercases only the lines
      pub fn search_case_insensitive<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
          let mut results = Vec::new();
          for line in contents.lines() {
              if line.to_lowercase().contains(query) {
                  results.push(line);
              }
          }
          results
      }
      #### search_case_insensitive matches case
      pub fn search_case_insensitive<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
          let mut results = Vec::new();
          for line in contents.lines() {
              if line.contains(query) {
                  results.push(line);
              }
          }
          results
      }
      RS
    expect: |
      ok
      ok
    timeout: 90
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

  pub fn search_case_insensitive<'a>(query: &str, contents: &'a str) -> Vec<&'a str> {
      let query = query.to_lowercase();
      let mut results = Vec::new();

      for line in contents.lines() {
          if line.to_lowercase().contains(&query) {
              results.push(line);
          }
      }

      results
  }

  #[cfg(test)]
  mod tests {
      use super::*;

      #[test]
      fn case_sensitive() {
          let query = "duct";
          let contents = "\
  Rust:
  safe, fast, productive.
  Pick three.
  Duct tape.";

          assert_eq!(vec!["safe, fast, productive."], search(query, contents));
      }

      #[test]
      fn case_insensitive() {
          let query = "rUsT";
          let contents = "\
  Rust:
  safe, fast, productive.
  Pick three.
  Trust me.";

          assert_eq!(
              vec!["Rust:", "Trust me."],
              search_case_insensitive(query, contents)
          );
      }
  }
  RS
  cargo test
```

```task
id: ignore-case-variable
title: IGNORE_CASE
goal: |
  In `~/lab/minigrep/src/main.rs`, as Listings 12-22 and 12-23 do: give `Config` a field `ignore_case: bool`, which `Config::build` sets to whether the environment variable `IGNORE_CASE` is set, to any value, `0` or an empty one too; and make `run` call `search_case_insensitive` when it's true, and `search` when it's false.
hints:
  - "`env::var(\"IGNORE_CASE\").is_ok()` is true when the variable is set."
  - "`let results = if config.ignore_case { ... } else { ... };`, then the `for` loop over `results`."
  - "`IGNORE_CASE=1 cargo run -- to poem.txt` prints four lines, and without the variable, two."
folder: /home/learner/lab/minigrep
setup: |
  @include shared/minigrep.sh
  minigrep 8
checks:
  - name: "Without IGNORE_CASE, `to` matches lowercase only"
    run: |
      @include shared/mg.sh
      unset IGNORE_CASE; mg to poem.txt
    expect: |
      Are you nobody, too?
      How dreary to be somebody!
  - name: "With IGNORE_CASE=1, `to` matches `To` too"
    run: |
      @include shared/mg.sh
      export IGNORE_CASE=1; mg to poem.txt
    expect: |
      Are you nobody, too?
      How dreary to be somebody!
      To tell your name the livelong day
      To an admiring bog!
  - name: IGNORE_CASE set to 0 or to nothing ignores case too
    run: |
      @include shared/mg.sh
      export IGNORE_CASE=0; mg to poem.txt | wc -l; export IGNORE_CASE=; mg to poem.txt | wc -l
    expect: |
      4
      4
  - name: "`Config::build` sets `ignore_case`"
    run: |
      @include shared/mg.sh
      mgunit <<'RS'
      #[test]
      fn zz_grade_ignore_case() {
          let args: Vec<String> = ["minigrep", "to", "poem.txt"].iter().map(|s| s.to_string()).collect();
          unsafe { std::env::remove_var("IGNORE_CASE") };
          let unset: bool = Config::build(&args).unwrap().ignore_case;
          unsafe { std::env::set_var("IGNORE_CASE", "1") };
          let set: bool = Config::build(&args).unwrap().ignore_case;
          assert!(!unset, "with IGNORE_CASE unset, ignore_case should be false");
          assert!(set, "with IGNORE_CASE=1, ignore_case should be true");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/minigrep
    expect: ok
solution: |
  cd /home/learner/lab/minigrep
  cat > src/main.rs <<'RS'
  use std::env;
  use std::error::Error;
  use std::fs;
  use std::process;

  use minigrep::{search, search_case_insensitive};

  fn main() {
      let args: Vec<String> = env::args().collect();

      let config = Config::build(&args).unwrap_or_else(|err| {
          println!("Problem parsing arguments: {err}");
          process::exit(1);
      });

      if let Err(e) = run(config) {
          println!("Application error: {e}");
          process::exit(1);
      }
  }

  pub struct Config {
      pub query: String,
      pub file_path: String,
      pub ignore_case: bool,
  }

  impl Config {
      fn build(args: &[String]) -> Result<Config, &'static str> {
          if args.len() < 3 {
              return Err("not enough arguments");
          }

          let query = args[1].clone();
          let file_path = args[2].clone();

          let ignore_case = env::var("IGNORE_CASE").is_ok();

          Ok(Config {
              query,
              file_path,
              ignore_case,
          })
      }
  }

  fn run(config: Config) -> Result<(), Box<dyn Error>> {
      let contents = fs::read_to_string(config.file_path)?;

      let results = if config.ignore_case {
          search_case_insensitive(&config.query, &contents)
      } else {
          search(&config.query, &contents)
      };

      for line in results {
          println!("{line}");
      }

      Ok(())
  }
  RS
  IGNORE_CASE=1 cargo run -- to poem.txt
```

```task
id: argument-wins
title: An argument that wins
goal: |
  Let minigrep take an optional third argument, after the file path: `--ignore-case` ignores case and `--match-case` matches it, whatever `IGNORE_CASE` says. Without it, `IGNORE_CASE` decides, as before. Any other third argument is an error: `Config::build` returns `Err("unknown option, use --ignore-case or --match-case")`, which `main` prints as `Problem parsing arguments: unknown option, use --ignore-case or --match-case` before exiting with status 1.
hints:
  - "`args.get(3)` is an `Option<&String>`: `None` when there's no third argument."
  - "`.map(String::as_str)` makes it an `Option<&str>`, which a `match` can compare with string literals."
  - "`Some(_) => return Err(...)` returns from `build` in the middle of the `match`."
folder: /home/learner/lab/minigrep
setup: |
  @include shared/minigrep.sh
  minigrep 9
checks:
  - name: "`--ignore-case` ignores case, without IGNORE_CASE"
    run: |
      @include shared/mg.sh
      unset IGNORE_CASE; mg to poem.txt --ignore-case
    expect: |
      Are you nobody, too?
      How dreary to be somebody!
      To tell your name the livelong day
      To an admiring bog!
  - name: "`--match-case` matches case, with IGNORE_CASE=1"
    run: |
      @include shared/mg.sh
      export IGNORE_CASE=1; mg to poem.txt --match-case
    expect: |
      Are you nobody, too?
      How dreary to be somebody!
  - name: Without the argument, IGNORE_CASE decides
    run: |
      @include shared/mg.sh
      unset IGNORE_CASE; mg to poem.txt | wc -l; export IGNORE_CASE=1; mg to poem.txt | wc -l
    expect: |
      2
      4
  - name: Any other third argument is an error, with status 1
    run: |
      @include shared/mg.sh
      unset IGNORE_CASE; mg to poem.txt --loud 2>&1; echo "exit $?"
    expect: |
      Problem parsing arguments: unknown option, use --ignore-case or --match-case
      exit 1
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/minigrep
    expect: ok
solution: |
  cd /home/learner/lab/minigrep
  cat > src/main.rs <<'RS'
  use std::env;
  use std::error::Error;
  use std::fs;
  use std::process;

  use minigrep::{search, search_case_insensitive};

  fn main() {
      let args: Vec<String> = env::args().collect();

      let config = Config::build(&args).unwrap_or_else(|err| {
          println!("Problem parsing arguments: {err}");
          process::exit(1);
      });

      if let Err(e) = run(config) {
          println!("Application error: {e}");
          process::exit(1);
      }
  }

  pub struct Config {
      pub query: String,
      pub file_path: String,
      pub ignore_case: bool,
  }

  impl Config {
      fn build(args: &[String]) -> Result<Config, &'static str> {
          if args.len() < 3 {
              return Err("not enough arguments");
          }

          let query = args[1].clone();
          let file_path = args[2].clone();

          let ignore_case = match args.get(3).map(String::as_str) {
              Some("--ignore-case") => true,
              Some("--match-case") => false,
              Some(_) => return Err("unknown option, use --ignore-case or --match-case"),
              None => env::var("IGNORE_CASE").is_ok(),
          };

          Ok(Config {
              query,
              file_path,
              ignore_case,
          })
      }
  }

  fn run(config: Config) -> Result<(), Box<dyn Error>> {
      let contents = fs::read_to_string(config.file_path)?;

      let results = if config.ignore_case {
          search_case_insensitive(&config.query, &contents)
      } else {
          search(&config.query, &contents)
      };

      for line in results {
          println!("{line}");
      }

      Ok(())
  }
  RS
  cargo run -- to poem.txt --ignore-case
```
