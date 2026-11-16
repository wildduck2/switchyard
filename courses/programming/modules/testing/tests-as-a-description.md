---
id: tests-as-a-description
title: Tests as a description
summary: "Good tests say what code must do, in a form the computer checks: names that read as rules, one behaviour per test, each laid out as arrange, act and assert. They cover the errors a function returns, and with `#[should_panic]` the mistakes it must refuse to go on with. Someone who reads the tests learns what the code promises."
minutes: 40
objectives:
  - "Name each test as a rule, so that the list `cargo test` prints describes the code"
  - "Lay a test out as arrange, act and assert, and test the `Err` a function returns as well as its `Ok`"
  - "Check that code panics when it must with `#[should_panic(expected = \"...\")]`, and keep test helpers out of the program with `#[cfg(test)]`"
sources:
  - title: The Rust Programming Language, Checking for Panics with should_panic
    url: https://doc.rust-lang.org/book/ch11-01-writing-tests.html#checking-for-panics-with-should_panic
  - title: The Rust Reference, The should_panic attribute
    url: https://doc.rust-lang.org/reference/attributes/testing.html#the-should_panic-attribute
  - title: The Rust Reference, Conditional compilation
    url: https://doc.rust-lang.org/reference/conditional-compilation.html
resources:
  - title: Martin Fowler, Given When Then
    url: https://martinfowler.com/bliki/GivenWhenThen.html
    kind: article
    note: "The same three-part layout as arrange, act and assert, written as a specification people can read."
  - title: Rust by Example, Unit testing
    url: https://doc.rust-lang.org/rust-by-example/testing/unit_testing.html
    kind: guide
    note: "Short examples of `#[should_panic]` and `#[ignore]`, with their output."
---

## A description that cannot go out of date

Six months from now someone, perhaps you, needs to know exactly what happens when a library member asks for a book that is already out. A comment in the code might say, but nothing checks a comment, and comments go quietly out of date when the code changes. A test cannot: `cargo test` runs it every time, and the moment the code stops doing what the test says, it fails. Written with care, the tests become the most trustworthy description of what the code does, a **specification**: a precise statement of what code must do.

## Names that read as rules

This calendar function has five tests, and their names are the rules:

```rust
fn is_leap_year(year: u32) -> bool {
    if year % 400 == 0 {
        true
    } else if year % 100 == 0 {
        false
    } else {
        year % 4 == 0
    }
}

fn days_in_month(month: u32, year: u32) -> u32 {
    match month {
        2 => {
            if is_leap_year(year) {
                29
            } else {
                28
            }
        }
        4 | 6 | 9 | 11 => 30,
        1..=12 => 31,
        _ => panic!("there is no month {}", month),
    }
}

fn main() {
    println!("February 2024 has {} days", days_in_month(2, 2024));
}

#[test]
fn january_has_31_days() {
    assert_eq!(days_in_month(1, 2025), 31);
}

#[test]
fn april_has_30_days() {
    assert_eq!(days_in_month(4, 2025), 30);
}

#[test]
fn february_has_28_days_in_most_years() {
    assert_eq!(days_in_month(2, 2025), 28);
}

#[test]
fn february_has_29_days_in_a_leap_year() {
    assert_eq!(days_in_month(2, 2024), 29);
}

#[test]
#[should_panic(expected = "there is no month 13")]
fn there_is_no_month_13() {
    days_in_month(13, 2025);
}
```

```console
$ cargo test
   Compiling calendar v0.1.0 (/home/learner/lab/testing/calendar)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running unittests src/main.rs (target/debug/deps/calendar-05dc0875c55bfd14)

running 5 tests
test april_has_30_days ... ok
test february_has_29_days_in_a_leap_year ... ok
test february_has_28_days_in_most_years ... ok
test january_has_31_days ... ok
test there_is_no_month_13 - should panic ... ok

test result: ok. 5 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

Read only the names, and you know what `days_in_month` promises. Compare tests named `test1`, `test2` and `feb`: when `test2` fails, you have to open the file to find out what broke. A good test name:

- is a sentence about behaviour, `february_has_29_days_in_a_leap_year`, not about code, `days_in_month_test_3`;
- says the situation and the outcome, so that a failing name alone says which rule broke;
- is as long as it needs to be. Nobody types test names; they read them.

The last test, with its `should_panic`, is explained below.

## One behaviour per test, in three parts

A library shelf lends books. Each test checks one behaviour, and each is laid out the same way, as three parts with a blank line between them:

```rust
struct Shelf {
    books: Vec<String>,
}

impl Shelf {
    // takes the book off the shelf, or says why it cannot
    fn borrow(&mut self, title: &str) -> Result<String, String> {
        for i in 0..self.books.len() {
            if self.books[i] == title {
                return Ok(self.books.remove(i));
            }
        }
        Err(format!("{} is not on the shelf", title))
    }
}

#[cfg(test)]
fn shelf_with(titles: &[&str]) -> Shelf {
    let mut books = Vec::new();
    for title in titles {
        books.push(String::from(*title));
    }
    Shelf { books }
}

fn main() {
    let mut shelf = Shelf { books: vec![String::from("Dune"), String::from("Emma")] };
    println!("{:?}", shelf.borrow("Dune"));
    println!("{:?}", shelf.borrow("Dune"));
}

#[test]
fn borrowing_takes_the_book_off_the_shelf() {
    let mut shelf = shelf_with(&["Dune", "Emma"]);

    let result = shelf.borrow("Dune");

    assert_eq!(result, Ok(String::from("Dune")));
    assert_eq!(shelf.books, vec![String::from("Emma")]);
}

#[test]
fn a_book_that_is_out_cannot_be_borrowed() {
    let mut shelf = shelf_with(&["Emma"]);

    let result = shelf.borrow("Dune");

    assert_eq!(result, Err(String::from("Dune is not on the shelf")));
    assert_eq!(shelf.books.len(), 1);
}
```

```console
$ cargo test
   Compiling library v0.1.0 (/home/learner/lab/testing/library)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running unittests src/main.rs (target/debug/deps/library-485ab5b7ecd597a4)

running 2 tests
test borrowing_takes_the_book_off_the_shelf ... ok
test a_book_that_is_out_cannot_be_borrowed ... ok

test result: ok. 2 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

The three parts are called **arrange, act, assert**:

1. **Arrange**: set up the situation, here a shelf with the right books on it.
2. **Act**: do the one thing the test is about, here `borrow`, and keep its result.
3. **Assert**: check the result, and anything else the action should have changed or left alone.

Some people say "given, when, then" for the same three: given a shelf with Emma on it, when you borrow Dune, then you are refused. Either way, a reader finds what is set up, what is done and what is expected at a glance.

### Testing the error, not only the success

`borrow` returns a `Result`, from [[errors-as-values]]. The refusal is part of its promise, so it gets a test of its own, which compares the whole `Err`, message included. `Result` and `String` can both be compared and printed, so `assert_eq!` works on them as it is. If only the kind matters, not the message, `assert!(result.is_err())` checks that. The second assertion matters as much as the first: a refused borrow must leave the shelf as it was.

### A helper only the tests use

`shelf_with` builds a shelf from a list of titles, so each test can arrange its shelf in one line. But `main` never calls it, and without the line above it the normal build warns:

```console
$ cargo build
   Compiling library v0.1.0 (/home/learner/lab/testing/library)
warning: function `shelf_with` is never used
  --> src/main.rs:17:4
   |
17 | fn shelf_with(titles: &[&str]) -> Shelf {
   |    ^^^^^^^^^^
   |
   = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

warning: `library` (bin "library") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
```

`#[cfg(test)]` is the attribute that fixes it. **cfg** is short for configuration: `#[cfg(test)]` means "build the item under this line only when building the tests". With it, `cargo build` leaves `shelf_with` out and has nothing to warn about, and `cargo test` builds it for the tests. `#[test]` functions get this treatment by themselves; a helper needs to ask.

## When code must panic

[[errors-as-values]] drew the line: a `Result` for things that can go wrong in normal use, like a book that is out, and a panic for a mistake in the program itself. Month 13 is such a mistake: no calendar has one, so if the program asks for it, the program is broken, and `days_in_month` stops it at once. That refusal is behaviour too, and it deserves a test.

`#[should_panic]`, under `#[test]`, turns a test around: it passes if the code inside panics, and fails if it does not. `expected = "..."` adds a condition: the panic's message must contain that text. In the run above the test printed `there_is_no_month_13 - should panic ... ok`. Here is what it says when the guard is missing, with the last arm changed to `_ => 31`:

```console
$ cargo test
   Compiling calendar v0.1.0 (/home/learner/lab/testing/calendar)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running unittests src/main.rs (target/debug/deps/calendar-05dc0875c55bfd14)

running 5 tests
test april_has_30_days ... ok
test january_has_31_days ... ok
test there_is_no_month_13 - should panic ... FAILED
test february_has_28_days_in_most_years ... ok
test february_has_29_days_in_a_leap_year ... ok

failures:

---- there_is_no_month_13 stdout ----
note: test did not panic as expected at src/main.rs:52:4

failures:
    there_is_no_month_13

test result: FAILED. 4 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--bin calendar`
```

`test did not panic as expected`: the function happily said month 13 has 31 days. And here it is with the panic kept but its message changed to `"month {} is out of range"`:

```console
$ cargo test
   Compiling calendar v0.1.0 (/home/learner/lab/testing/calendar)
    Finished `test` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running unittests src/main.rs (target/debug/deps/calendar-05dc0875c55bfd14)

running 5 tests
test april_has_30_days ... ok
test february_has_28_days_in_most_years ... ok
test february_has_29_days_in_a_leap_year ... ok
test january_has_31_days ... ok
test there_is_no_month_13 - should panic ... FAILED

failures:

---- there_is_no_month_13 stdout ----

thread 'there_is_no_month_13' (932415) panicked at src/main.rs:22:14:
month 13 is out of range
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
note: panic did not contain expected string
      panic message: "month 13 is out of range"
 expected substring: "there is no month 13"

failures:
    there_is_no_month_13

test result: FAILED. 4 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: test failed, to rerun pass `--bin calendar`
```

It panicked, but not with the message the test expected, so it fails and shows both. A **substring** is a piece of a longer text: the message only has to contain the expected text, not equal it. Always give `expected`. Without it, any panic at all passes the test, including one the function never meant to make, such as an overflow, and the test would happily pass on a broken function.

## Reading tests to learn code

When you meet code you did not write, read its tests before its body. The names tell you the rules, the arranges show how the code is meant to be set up, and the asserts show exact answers for exact inputs. And when you change the code, the tests are the promises you must keep, or change on purpose. That is the last step of the design recipe in [[problem-solving]]: the examples you wrote, kept as tests, are the description that stays true.

## Check yourself

```rust
fn month_name(month: usize) -> String {
    let names = ["January", "February", "March", "April", "May", "June", "July",
        "August", "September", "October", "November", "December"];
    String::from(names[month - 1])
}

fn main() {
    println!("{}", month_name(3));
}

#[test]
#[should_panic]
fn there_is_no_month_0() {
    month_name(0);
}

#[test]
#[should_panic(expected = "there is no month 0")]
fn month_0_says_so() {
    month_name(0);
}
```

```quiz
id: predict-should-panic-any
question: "`month_name` has no check for month 0. What does `cargo test` report for `there_is_no_month_0`?"
options:
  - text: "`there_is_no_month_0 - should panic ... ok`"
    correct: true
  - text: "`there_is_no_month_0 - should panic ... FAILED`, with `test did not panic as expected`"
    why: "It did panic: `month - 1` with `month` at 0 goes below zero, which a `usize` cannot hold."
  - text: "It does not build, because `month_name` has no `panic!`"
    why: "A `should_panic` test only needs the code to panic when it runs, for any reason."
explain: "Without `expected`, any panic passes. Here it is an overflow the function never meant, and the test passes anyway, which is why `expected` matters."
```

```quiz
id: predict-should-panic-expected
question: "And `month_0_says_so`, with `expected = \"there is no month 0\"`?"
options:
  - text: "It fails with `panic did not contain expected string`, showing `attempt to subtract with overflow` as the panic message"
    correct: true
  - text: "It passes, because the function panics"
    why: "With `expected`, the panic's message must contain the expected text, and an overflow's message does not."
  - text: "It fails with `test did not panic as expected`"
    why: "It did panic, on line 4; only the message was wrong."
explain: "`expected` makes the test check which panic happened. The fix is in the function: check for month 0 and `panic!(\"there is no month {}\", month)` before indexing."
```

```rust
// the shelf, borrow and shelf_with from the lesson, and this one test:
#[test]
fn a_book_that_is_out_cannot_be_borrowed() {
    let mut shelf = shelf_with(&["Emma"]);

    let result = shelf.borrow("Dune");

    assert_eq!(result, Err(String::from("Dune is out")));
}
```

```quiz
id: predict-err-message
question: What does the failure report show for this test?
options:
  - text: "`left: Err(\"Dune is not on the shelf\")` and `right: Err(\"Dune is out\")`"
    correct: true
  - text: "It passes: both are an `Err`"
    why: "`assert_eq!` compares the whole value, the message inside the `Err` included."
  - text: "`left: Err` and `right: Err`"
    why: "`{:?}` prints a `Result` with what is inside it."
explain: "To check only that it is an `Err`, write `assert!(result.is_err())`. To check the message, write the message the function really gives."
```

```quiz
id: best-test-name
question: "A test checks that a withdrawal bigger than the balance is refused. Which name is best?"
options:
  - text: "`taking_out_more_than_the_balance_is_refused`"
    correct: true
  - text: "`test_withdraw_2`"
    why: "It names the code, not the behaviour, and a failure tells you nothing until you open the file."
  - text: "`withdraw_err`"
    why: "Better, but it does not say when the error happens, which is the rule the test checks."
explain: "A name that states the situation and the outcome makes the failure list read as the rules that broke."
```

## Practice

**Prepare the sandbox for this task** makes `savings` and `progress` in `~/lab/testing`, if they are not there yet.

```task
id: describe-the-account
title: Describe the account
goal: |
  `~/lab/testing/savings` has an `Account` with `new`, `deposit` and `withdraw`, and no tests. Its code is right. Write its description as six tests, with exactly these names, each laid out as arrange, act and assert:

  - `a_new_account_has_nothing_in_it`: a new account's balance is 0;
  - `a_deposit_adds_to_the_balance`: deposits of 500 and then 250 make a balance of 750;
  - `a_withdrawal_takes_money_out`: with 1000 in the account, taking out 300 gives `Ok(())` and leaves 700;
  - `you_can_take_out_everything`: taking out exactly the balance gives `Ok(())` and leaves 0;
  - `taking_out_more_than_the_balance_is_refused`: with 1000 in, taking out 1001 gives `Err(String::from("not enough money in the account"))`;
  - `a_refused_withdrawal_leaves_the_balance_alone`: after that refusal the balance is still 1000.

  Do not change the account. The checks run your tests on versions of it with a mistake each, and the build must have no warnings.
hints:
  - "Arrange with `let mut account = Account::new();` and a deposit, act with `let result = account.withdraw(300);`, then assert on `result` and on `account.balance`."
  - "If you write a helper, such as `fn account_with(cents: u32) -> Account`, put `#[cfg(test)]` above it, or the normal build warns that it is never used."
folder: /home/learner/lab/testing/savings
setup: |
  @include shared/description.sh
checks:
  - name: cargo test runs at least 6 tests, and they all pass
    run: |
      @include shared/tests.sh
      tests /home/learner/lab/testing/savings 6
    expect: ok
  - name: There are tests with the six names
    run: |
      cd /home/learner/lab/testing/savings && cargo test --offline -q -- --list 2>/dev/null | grep -c -x -E '(a_new_account_has_nothing_in_it|a_deposit_adds_to_the_balance|a_withdrawal_takes_money_out|you_can_take_out_everything|taking_out_more_than_the_balance_is_refused|a_refused_withdrawal_leaves_the_balance_alone): test'
    expect: "6"
  - name: Your tests fail when a deposit replaces the balance instead of adding to it
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/savings deposit <<'RS'
          fn deposit(&mut self, cents: u32) {
              self.balance = cents;
          }
      RS
    expect: caught
  - name: Your tests fail when a withdrawal takes no money out
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/savings withdraw <<'RS'
          fn withdraw(&mut self, cents: u32) -> Result<(), String> {
              if cents > self.balance {
                  return Err(String::from("not enough money in the account"));
              }
              Ok(())
          }
      RS
    expect: caught
  - name: Your tests fail when taking out exactly the balance is refused
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/savings withdraw <<'RS'
          fn withdraw(&mut self, cents: u32) -> Result<(), String> {
              if cents >= self.balance {
                  return Err(String::from("not enough money in the account"));
              }
              self.balance -= cents;
              Ok(())
          }
      RS
    expect: caught
  - name: Your tests fail when taking out too much just empties the account
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/savings withdraw <<'RS'
          fn withdraw(&mut self, cents: u32) -> Result<(), String> {
              if cents > self.balance {
                  self.balance = 0;
                  return Ok(());
              }
              self.balance -= cents;
              Ok(())
          }
      RS
    expect: caught
  - name: Your tests fail when a refused withdrawal still empties the account
    run: |
      @include shared/tests.sh
      caught /home/learner/lab/testing/savings withdraw <<'RS'
          fn withdraw(&mut self, cents: u32) -> Result<(), String> {
              if cents > self.balance {
                  self.balance = 0;
                  return Err(String::from("not enough money in the account"));
              }
              self.balance -= cents;
              Ok(())
          }
      RS
    expect: caught
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/testing/savings
    expect: no warnings
solution: |
  cd /home/learner/lab/testing/savings
  grep -q 'fn account_with(' src/main.rs || cat >> src/main.rs <<'RS'

  #[cfg(test)]
  fn account_with(cents: u32) -> Account {
      let mut account = Account::new();
      account.deposit(cents);
      account
  }

  #[test]
  fn a_new_account_has_nothing_in_it() {
      let account = Account::new();

      assert_eq!(account.balance, 0);
  }

  #[test]
  fn a_deposit_adds_to_the_balance() {
      let mut account = Account::new();

      account.deposit(500);
      account.deposit(250);

      assert_eq!(account.balance, 750);
  }

  #[test]
  fn a_withdrawal_takes_money_out() {
      let mut account = account_with(1000);

      let result = account.withdraw(300);

      assert_eq!(result, Ok(()));
      assert_eq!(account.balance, 700);
  }

  #[test]
  fn you_can_take_out_everything() {
      let mut account = account_with(1000);

      let result = account.withdraw(1000);

      assert_eq!(result, Ok(()));
      assert_eq!(account.balance, 0);
  }

  #[test]
  fn taking_out_more_than_the_balance_is_refused() {
      let mut account = account_with(1000);

      let result = account.withdraw(1001);

      assert_eq!(result, Err(String::from("not enough money in the account")));
  }

  #[test]
  fn a_refused_withdrawal_leaves_the_balance_alone() {
      let mut account = account_with(1000);

      let result = account.withdraw(1001);

      assert!(result.is_err());
      assert_eq!(account.balance, 1000);
  }
  RS
  cargo test
```

```task
id: tests-are-the-spec
title: The tests are the spec
goal: |
  `~/lab/testing/progress` draws a progress bar for a job with a number of steps, such as copying files. This goal does not say what `progress_bar` must do: its six tests do, and `progress_bar` is still a stub. Read the tests, then write `progress_bar` so that all of them pass, with no warnings. Keep the tests as they are.
hints:
  - "The tests say: the bar is 12 characters, `[` then 10 marks then `]`; a `#` for each finished tenth of the job and a `-` for the rest; and a part of a tenth does not count, so whole-number division does the rounding: `done * 10 / total`."
  - "Build the text with `String::from(\"[\")`, then `push('#')` or `push('-')` in a loop over `0..10`, then `push(']')`."
  - "The last test expects a panic whose message contains `done is more than the total`. Check that first, before you divide."
folder: /home/learner/lab/testing/progress
setup: |
  @include shared/description.sh
checks:
  - name: cargo test runs at least 6 tests, and they all pass
    run: |
      @include shared/tests.sh
      tests /home/learner/lab/testing/progress 6
    expect: ok
  - name: The six tests are still there, unchanged
    run: |
      grep -c -F -e 'assert_eq!(progress_bar(0, 4), "[----------]");' -e 'assert_eq!(progress_bar(4, 4), "[##########]");' -e 'assert_eq!(progress_bar(5, 10), "[#####-----]");' -e 'assert_eq!(progress_bar(2, 3), "[######----]");' -e 'assert_eq!(progress_bar(done, 7).len(), 12, "with {} of 7 done", done);' -e '#[should_panic(expected = "done is more than the total")]' /home/learner/lab/testing/progress/src/main.rs
    expect: "6"
  - name: progress_bar draws other bars too, and refuses more done than the total
    run: |
      @include shared/tests.sh
      hidden /home/learner/lab/testing/progress <<'RS'
      #[test]
      fn grade_bars() {
          assert_eq!(progress_bar(1, 3), "[###-------]");
          assert_eq!(progress_bar(7, 8), "[########--]");
          assert_eq!(progress_bar(0, 1), "[----------]");
          assert_eq!(progress_bar(1, 1), "[##########]");
          assert_eq!(progress_bar(99, 100), "[#########-]");
      }
      #[test]
      #[should_panic(expected = "done is more than the total")]
      fn grade_too_many() {
          progress_bar(3, 2);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/testing/progress
    expect: no warnings
solution: |
  cd /home/learner/lab/testing/progress
  cat > src/main.rs <<'RS'
  // a progress bar for a job of `total` steps, `done` of them finished
  fn progress_bar(done: u32, total: u32) -> String {
      if done > total {
          panic!("done is more than the total: {} of {}", done, total);
      }
      let filled = done * 10 / total;
      let mut bar = String::from("[");
      for step in 0..10 {
          if step < filled {
              bar.push('#');
          } else {
              bar.push('-');
          }
      }
      bar.push(']');
      bar
  }

  fn main() {
      for done in 0..=4 {
          println!("{}", progress_bar(done, 4));
      }
  }

  #[test]
  fn nothing_done_is_an_empty_bar() {
      assert_eq!(progress_bar(0, 4), "[----------]");
  }

  #[test]
  fn everything_done_is_a_full_bar() {
      assert_eq!(progress_bar(4, 4), "[##########]");
  }

  #[test]
  fn half_done_is_half_full() {
      assert_eq!(progress_bar(5, 10), "[#####-----]");
  }

  #[test]
  fn a_part_of_a_tenth_does_not_count() {
      assert_eq!(progress_bar(2, 3), "[######----]");
  }

  #[test]
  fn the_bar_is_always_ten_wide() {
      for done in 0..=7 {
          assert_eq!(progress_bar(done, 7).len(), 12, "with {} of 7 done", done);
      }
  }

  #[test]
  #[should_panic(expected = "done is more than the total")]
  fn more_done_than_the_total_is_a_mistake() {
      progress_bar(5, 4);
  }
  RS
  cargo test
```

```mistakes Common mistakes
- **`#[should_panic]` without `expected`.** Any panic passes it, even an overflow the function never meant to make, as `month_name(0)` showed. Give the message the function promises: `#[should_panic(expected = "there is no month 13")]`.
- **A `should_panic` test that does not panic.** `note: test did not panic as expected` means the code went on where it should have stopped. The guard is missing or checks the wrong thing.
- **A panic with another message.** `note: panic did not contain expected string`, followed by the `panic message` and the `expected substring`. Either the function's message or the test's `expected` is wrong; the spec says which.
- **A helper the normal build warns about.** ``warning: function `shelf_with` is never used``: put `#[cfg(test)]` above a function only tests call.
- **Testing only the `Ok`.** A function that returns a `Result` promises an `Err` in some situations. Test them, and test that a refusal changes nothing.
- **Names that describe code, not behaviour.** `test_withdraw_2` fails and says nothing. `a_refused_withdrawal_leaves_the_balance_alone` fails and says exactly what broke.
```

## Words from this lesson

- **specification**: a precise statement of what code must do; good tests are one the computer checks.
- **arrange, act, assert**: the three parts of a test: set up the situation, do the one thing, check the outcome. Also called given, when, then.
- **`#[should_panic]`**: marks a test that passes only if the code in it panics.
- **`expected`**: in `#[should_panic(expected = "...")]`, text the panic's message must contain.
- **substring**: a piece of a longer text.
- **`#[cfg(test)]`**: builds the item under it only when building the tests, for helpers only tests use.
- **cfg**: short for configuration; `#[cfg(...)]` builds an item only in the configuration it names.
