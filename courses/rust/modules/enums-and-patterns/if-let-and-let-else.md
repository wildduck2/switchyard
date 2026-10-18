---
id: if-let-and-let-else
title: if let and let else
summary: "A `match` that cares about one pattern is long for what it does. `if let` runs a block when one pattern fits, with an optional `else`; `else if let` chains several. `let...else` binds a pattern for the rest of the function or leaves through an `else` that must diverge (E0308). `while let` loops as long as a pattern fits, and let chains join patterns and conditions with `&&` in the 2024 edition. Clippy points out where each one reads better."
minutes: 30
objectives:
  - Replace a one-pattern `match` with `if let`, add `else` and `else if let`, and say what exhaustiveness checking is given up
  - Bind a pattern for the rest of a function with `let...else`, and read E0308 when its `else` does not diverge
  - Loop while a pattern fits with `while let`
  - Join patterns and conditions with let chains, and know they need the 2024 edition and refuse `||`
sources:
  - title: The Rust Programming Language, 6.3 Concise Control Flow with if let and let...else
    url: https://doc.rust-lang.org/book/ch06-03-if-let.html
  - title: The Rust Reference, if expressions
    url: https://doc.rust-lang.org/reference/expressions/if-expr.html
  - title: The Rust Reference, Statements, let statements
    url: https://doc.rust-lang.org/reference/statements.html#let-statements
resources:
  - title: The Rust Reference, Loop expressions, while let patterns
    url: https://doc.rust-lang.org/reference/expressions/loop-expr.html#while-let-patterns
    kind: reference
    note: "`while let` written out as a `loop` with a `match` and a `break`."
  - title: Rust Edition Guide, if let chains
    url: https://doc.rust-lang.org/edition-guide/rust-2024/let-chains.html
    kind: reference
    note: "Why let chains need the 2024 edition: they rely on its change to the scope of temporaries in `if let`."
---

## One pattern, one branch

Some matches care about one pattern only. The Book's example prints a configured maximum when there is one and does nothing otherwise. The examples run in `~/lab/enums`.

```console runnable
$ cat src/main.rs
fn main() {
    let config_max = Some(3u8);
    match config_max {
        Some(max) => println!("The maximum is configured to be {max}"),
        _ => (),
    }
}
$ cargo run -q
The maximum is configured to be 3
```

The `_ => ()` arm is there only because `match` must be exhaustive, and it is the code Clippy flagged as `single_match` in the last lesson. `if let` says the same with less:

```console runnable
$ cat src/main.rs
fn main() {
    for config_max in [Some(3u8), None] {
        if let Some(max) = config_max {
            println!("The maximum is configured to be {max}");
        }
    }
}
$ cargo run -q
The maximum is configured to be 3
```

- `if let Some(max) = config_max { … }` reads as "if `config_max` fits the pattern `Some(max)`, bind `max` and run the block". The pattern comes first, then `=`, then the value.
- For `Some(3)` the block runs with `max` set to 3. For `None` the pattern does not fit and nothing happens.
- `max` exists only inside the block.

The Book calls `if let` "syntax sugar for a `match` that runs code when the value matches one pattern and then ignores all other values", and names the cost: "you lose the exhaustive checking `match` enforces". If the enum gains a variant, an `if let` will not tell you.

## if let with else

An `else` block runs when the pattern does not fit, like the `_` arm of a `match`:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
enum UsState {
    Alabama,
    Alaska,
}

enum Coin {
    Penny,
    Quarter(UsState),
}

fn main() {
    let coins = [
        Coin::Penny,
        Coin::Quarter(UsState::Alaska),
        Coin::Penny,
        Coin::Quarter(UsState::Alabama),
    ];
    let mut count = 0;
    for coin in coins {
        if let Coin::Quarter(state) = coin {
            println!("State quarter from {state:?}!");
        } else {
            count += 1;
        }
    }
    println!("{count} other coins");
}
$ cargo run -q
State quarter from Alaska!
State quarter from Alabama!
2 other coins
```

Each quarter prints its state, and every other coin goes to the `else`, which counts it: 2 pennies. The same with `match` would have two arms, `Coin::Quarter(state) => …` and `_ => count += 1`.

`if let`, `else if`, `else if let` and `else` mix freely, each testing its own condition. This example, adapted from the Book's chapter on patterns, picks a background color:

```console runnable
$ cat src/main.rs
fn background(favorite_color: Option<&str>, is_tuesday: bool, age: &str) -> String {
    if let Some(color) = favorite_color {
        format!("your favorite, {color}")
    } else if is_tuesday {
        String::from("green, it is Tuesday")
    } else if let Ok(age) = age.parse::<u8>() {
        if age > 30 {
            String::from("purple")
        } else {
            String::from("orange")
        }
    } else {
        String::from("blue")
    }
}

fn main() {
    println!("{}", background(Some("red"), true, "34"));
    println!("{}", background(None, true, "34"));
    println!("{}", background(None, false, "34"));
    println!("{}", background(None, false, "12"));
    println!("{}", background(None, false, "old"));
}
$ cargo run -q
your favorite, red
green, it is Tuesday
purple
orange
blue
```

- The first branch tests the pattern `Some(color)` against `favorite_color`.
- The second is a plain `bool`, `is_tuesday`.
- The third tests a different value, the result of `age.parse::<u8>()`, against `Ok(age)`. `parse` returns a `Result`, `Ok` with the number or `Err` when the text is not one, and `Ok(age)` fits only the first. The new `age`, a `u8`, shadows the `&str` parameter of the same name inside that branch.
- The output walks down the chain: red when there is a favorite, green on a Tuesday, purple for 34, orange for 12, and blue for `"old"`, which is not a number.

The compiler checks none of these branches against each other: forget one and nothing complains. That is the price of the flexibility.

When the binding is not used at all, Clippy has a shorter form:

```console runnable
$ cat src/main.rs
fn main() {
    let found = "hello".find('l');
    if let Some(_) = found {
        println!("has an l");
    }
}
$ cargo clippy -q
warning: redundant pattern matching
 --> src/main.rs:3:12
  |
3 |     if let Some(_) = found {
  |            ^^^^^^^
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#redundant_pattern_matching
  = note: `#[warn(clippy::redundant_pattern_matching)]` on by default
help: consider using `is_some()`
  |
3 -     if let Some(_) = found {
3 +     if found.is_some() {
  |
```

clippy::redundant_pattern_matching: `if let Some(_) = found` only asks whether there is a value, which is what `found.is_some()` says.

## Staying on the happy path with let...else

`if let` puts the work for the fitting case inside a block. When that case is the main path through a function, the nesting grows. The Book's function describes a state quarter's age:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
enum UsState {
    Alabama,
    Alaska,
}

impl UsState {
    fn existed_in(&self, year: u16) -> bool {
        match self {
            UsState::Alabama => year >= 1819,
            UsState::Alaska => year >= 1959,
        }
    }
}

enum Coin {
    Penny,
    Quarter(UsState),
}

fn describe_state_quarter(coin: Coin) -> Option<String> {
    if let Coin::Quarter(state) = coin {
        if state.existed_in(1900) {
            Some(format!("{state:?} is pretty old, for America!"))
        } else {
            Some(format!("{state:?} is relatively new."))
        }
    } else {
        None
    }
}

fn main() {
    for coin in [
        Coin::Quarter(UsState::Alabama),
        Coin::Quarter(UsState::Alaska),
        Coin::Penny,
    ] {
        println!("{:?}", describe_state_quarter(coin));
    }
}
$ cargo run -q
Some("Alabama is pretty old, for America!")
Some("Alaska is relatively new.")
None
```

The real work, the age check, sits two blocks deep, and the `None` for other coins is far below the pattern it belongs to. `let...else` turns it around:

```console runnable
$ cat src/main.rs
#[derive(Debug)]
enum UsState {
    Alabama,
    Alaska,
}

impl UsState {
    fn existed_in(&self, year: u16) -> bool {
        match self {
            UsState::Alabama => year >= 1819,
            UsState::Alaska => year >= 1959,
        }
    }
}

enum Coin {
    Penny,
    Quarter(UsState),
}

fn describe_state_quarter(coin: Coin) -> Option<String> {
    let Coin::Quarter(state) = coin else {
        return None;
    };

    if state.existed_in(1900) {
        Some(format!("{state:?} is pretty old, for America!"))
    } else {
        Some(format!("{state:?} is relatively new."))
    }
}

fn main() {
    for coin in [
        Coin::Quarter(UsState::Alabama),
        Coin::Quarter(UsState::Alaska),
        Coin::Penny,
    ] {
        println!("{:?}", describe_state_quarter(coin));
    }
}
$ cargo run -q
Some("Alabama is pretty old, for America!")
Some("Alaska is relatively new.")
None
```

- `let Coin::Quarter(state) = coin else { return None; };` binds `state` when the coin is a quarter, and the binding lasts **for the rest of the function**, not only for a block.
- When the pattern does not fit, the `else` block runs, and it must leave: here with `return None`.
- The age check is now at the function's top level, the "happy path" in the Book's phrase. The output is the same as before.

The `else` block must **diverge**: end in something that never finishes normally, such as `return`, `break`, `continue` or `panic!`. In a loop, `continue` skips to the next item:

```console runnable
$ cat src/main.rs
fn main() {
    let lines = ["width=30", "height", "depth=x", "color=red"];
    for line in lines {
        let Some((key, value)) = line.split_once('=') else {
            println!("skip {line:?}: no =");
            continue;
        };
        let Ok(number) = value.parse::<u32>() else {
            println!("skip {key}: {value:?} is not a number");
            continue;
        };
        println!("{key} is {number}");
    }
}
$ cargo run -q
width is 30
skip "height": no =
skip depth: "x" is not a number
skip color: "red" is not a number
```

- `line.split_once('=')` returns `Some((key, value))`, the parts before and after the first `=`, or `None` when there is none. `"height"` has none, so the first `else` prints and continues.
- `value.parse::<u32>()` is `Err` for `"x"` and `"red"`, and the second `else` skips them.
- Only `width=30` passes both, and the last line uses `key` and `number`, both bound by `let...else` statements above it.

An `else` that does not leave is an error, since the code after it would have no binding to use:

```console runnable
$ cat src/main.rs
fn first_word(text: &str) -> &str {
    let Some(word) = text.split_whitespace().next() else {
        println!("no words");
    };
    word
}

fn main() {
    println!("{}", first_word("hello world"));
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error[E0308]: `else` clause of `let...else` does not diverge
 --> src/main.rs:2:58
  |
2 |       let Some(word) = text.split_whitespace().next() else {
  |  __________________________________________________________^
3 | |         println!("no words");
4 | |     };
  | |_____^ expected `!`, found `()`
  |
  = note:   expected type `!`
          found unit type `()`
  = help: try adding a diverging expression, such as `return` or `panic!(..)`
  = help: ...or use `match` instead of `let...else`

For more information about this error, try `rustc --explain E0308`.
error: could not compile `enums` (bin "enums") due to 1 previous error
```

[E0308](https://doc.rust-lang.org/error_codes/E0308.html), "`else` clause of `let...else` does not diverge". The block's type is `()`, from the `println!`, and it is "expected `!`": `!` is the **never type**, the type of an expression that never produces a value, such as `return`. The help names the fixes, a `return` or `panic!`, or a `match` if both outcomes should carry on.

## while let

`while let` runs its block again and again as long as the pattern fits:

```console runnable
$ cat src/main.rs
fn main() {
    let mut stack = vec![1, 2, 3];
    while let Some(top) = stack.pop() {
        println!("popped {top}, {} left", stack.len());
    }
    println!("{stack:?}");
}
$ cargo run -q
popped 3, 2 left
popped 2, 1 left
popped 1, 0 left
[]
```

`stack.pop()` gives `Some(3)`, `Some(2)` and `Some(1)`, and each one runs the block with `top` bound. The fourth `pop()` is `None`, the pattern does not fit, and the loop ends with the vector empty. A `while let` is a short form of a `loop` with a `match` and a `break`, and Clippy suggests it when it sees the long form:

```console runnable
$ cat src/main.rs
fn main() {
    let mut stack = vec![1, 2, 3];
    loop {
        match stack.pop() {
            Some(top) => println!("popped {top}"),
            None => break,
        }
    }
}
$ cargo clippy -q
warning: this loop could be written as a `while let` loop
 --> src/main.rs:3:5
  |
3 | /     loop {
4 | |         match stack.pop() {
5 | |             Some(top) => println!("popped {top}"),
6 | |             None => break,
7 | |         }
8 | |     }
  | |_____^ help: try: `while let Some(top) = stack.pop() { .. }`
  |
  = help: for further information visit https://rust-lang.github.io/rust-clippy/rust-1.99.0/index.html#while_let_loop
  = note: `#[warn(clippy::while_let_loop)]` on by default
```

clippy::while_let_loop, "this loop could be written as a `while let` loop", with the line to write in the help.

## Let chains

Since the 2024 edition, the condition of an `if` or `while` can join several `let` patterns and `bool` expressions with `&&`, a **let chain**:

```console runnable
$ cat src/main.rs
fn port_of(arg: &str) -> Option<u16> {
    if let Some(text) = arg.strip_prefix("--port=")
        && let Ok(port) = text.parse::<u16>()
        && port >= 1024
    {
        Some(port)
    } else {
        None
    }
}

fn main() {
    for arg in ["--port=8080", "--port=80", "--port=http", "--verbose"] {
        println!("{arg:14} {:?}", port_of(arg));
    }
}
$ cargo run -q
--port=8080    Some(8080)
--port=80      None
--port=http    None
--verbose      None
```

- `let Some(text) = arg.strip_prefix("--port=")` fits when the argument starts with `--port=`, and binds the rest.
- `&& let Ok(port) = text.parse::<u16>()` runs only if the first part fit, and can use `text`. The Reference: each part "is evaluated from left-to-right until an operand evaluates as false or a let match fails".
- `&& port >= 1024` is a plain `bool` that uses `port`, bound one line up.
- The block runs only when all three hold. `--port=80` fails the last test, `--port=http` the parse, `--verbose` the prefix.
- `{arg:14}` pads each argument to 14 characters, so the results line up.

Without chains this is three nested `if`s. Chains need the 2024 edition, which `cargo new` sets in `Cargo.toml`; crates on the 2021 edition get an error:

```console runnable
$ sed -i 's/^edition = "2024"/edition = "2021"/' Cargo.toml
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error: let chains are only allowed in Rust 2024 or later
 --> src/main.rs:2:8
  |
2 |     if let Some(text) = arg.strip_prefix("--port=")
  |        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

error: let chains are only allowed in Rust 2024 or later
 --> src/main.rs:3:12
  |
3 |         && let Ok(port) = text.parse::<u16>()
  |            ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

error: could not compile `enums` (bin "enums") due to 2 previous errors
$ sed -i 's/^edition = "2021"/edition = "2024"/' Cargo.toml
$ grep edition Cargo.toml
edition = "2024"
```

The first `sed` sets `edition = "2021"` in `Cargo.toml`, and the build fails: "let chains are only allowed in Rust 2024 or later", once for each `let` that is joined. The second `sed` puts the edition back, and `grep` shows it is 2024 again. The Edition Guide gives the reason for the gate: let chains rely on a 2024 change to how long temporary values in an `if let` live.

A chain may not use `||`:

```console runnable
$ cat src/main.rs
fn main() {
    let port: Option<u16> = Some(8080);
    let debug = false;
    if let Some(p) = port || debug {
        println!("{p}");
    }
}
$ cargo build
   Compiling enums v0.1.0 (/home/learner/lab/enums)
error: `||` operators are not supported in let chain conditions
 --> src/main.rs:4:27
  |
4 |     if let Some(p) = port || debug {
  |                           ^^

error: could not compile `enums` (bin "enums") due to 1 previous error
```

"`||` operators are not supported in let chain conditions". With `||`, `p` would be bound on one side only, and the block could not know whether it exists. Use parentheses around a plain `bool` test, `(a || b)`, or write two branches.

## Which one to use

| Form | Use it when | Exhaustive? |
| --- | --- | --- |
| `match` | several patterns each need their own code | yes, checked |
| `if let … else` | one pattern matters, with an optional fallback | no |
| `let … else` | the rest of the function needs the binding, and the other case leaves | the `else` covers the rest |
| `while let` | a loop runs as long as a value fits, such as popping a stack | no |
| let chains | a pattern and further patterns or conditions must all hold | no |
| `matches!(v, pattern)` | you need a `bool`, not a binding | no |

## Check yourself

```quiz
id: if-let-cost
question: "You replace a `match` on `Coin` with `if let Coin::Quarter(state) = coin { … } else { … }`. What changes when someone later adds a `Coin::HalfDollar`?"
options:
  - text: "Nothing is reported: the half dollar silently goes to the `else` block"
    correct: true
  - text: "E0004, since `if let` must cover every variant"
    why: "Only `match` is checked for exhaustiveness. `if let` handles one pattern and leaves the rest to `else`."
  - text: "The `if let` no longer compiles because the enum changed"
    why: "The pattern `Coin::Quarter(state)` is still valid. The new variant falls through quietly."
explain: "`if let` trades exhaustiveness checking for brevity. Keep a `match` where every variant deserves a decision."
```

```quiz
id: let-else-scope
question: "Where can `n` be used after `let Some(n) = opt else { return; };`?"
options:
  - text: "In every statement after it, to the end of the enclosing block"
    correct: true
  - text: "Only inside the `else` block"
    why: "The `else` block runs when the pattern did not fit, so `n` is not bound there."
  - text: "Only in a block that follows, like with `if let`"
    why: "That is the difference: `let...else` binds in the surrounding scope, like a plain `let`."
explain: "`let...else` is a `let` statement whose pattern may fail; when it fails, the `else` must leave."
```

```quiz
id: let-else-diverge
question: "Which `else` block is allowed in `let Some(x) = opt else { … };` inside a `for` loop?"
options:
  - text: "`{ continue; }`"
    correct: true
  - text: "`{ println!(\"none\"); }`"
    why: "E0308: the block ends with `()`, and the code after it would have no `x`. It must diverge."
  - text: "`{ x = 0; }`"
    why: "`x` is not bound when the pattern fails, and the block still does not leave."
explain: "The `else` must have type `!`: `return`, `break`, `continue`, `panic!` or a call that never returns."
```

```quiz
id: while-let-stop
question: "When does `while let Some(top) = stack.pop() { … }` stop?"
options:
  - text: "When `pop()` returns `None`, which happens once the vector is empty"
    correct: true
  - text: "After one pass, like `if let`"
    why: "`while let` checks the pattern again before each pass."
  - text: "Never; it needs a `break`"
    why: "The pattern failing ends the loop. The `loop` and `match` form needed the `break`."
explain: "`while let` runs its block while the pattern fits, and stops the first time it does not."
```

```quiz
id: chain-edition
question: "`if let Some(a) = x && let Some(b) = y { … }` fails with \"let chains are only allowed in Rust 2024 or later\". What fixes it without changing the code?"
options:
  - text: "Set `edition = \"2024\"` in the package's `Cargo.toml`"
    correct: true
  - text: "Update the Rust toolchain"
    why: "The toolchain already knows let chains. The edition is a per-crate setting in `Cargo.toml`."
  - text: "Add `#![feature(let_chains)]`"
    why: "Feature attributes work only on nightly toolchains, and let chains are stable in the 2024 edition."
explain: "Editions are chosen per crate. `cargo new` writes the current one, 2024, and older crates keep theirs."
```

```quiz
id: no-or-in-a-let-chain
question: "A let chain is written with `||` between two `let` patterns. Why is that refused?"
options:
  - text: "A binding would exist on one side only, so the block could not know whether it has a value — the chain joins its parts with `&&` and nothing else"
    correct: true
  - text: "Because `||` has lower precedence than `let`, which the grammar cannot express"
    correct: false
  - text: "Because it would make the condition non-exhaustive"
    correct: false
  - text: "It is allowed, as long as both patterns bind the same names"
    correct: false
explain: "Two alternatives that each bind something are a `match` with two arms, or two `if let` branches. The chain is for conditions that all have to hold."
```

```command
id: clippy-run
question: Run Clippy on the current package, without Cargo's progress lines, to see lints such as single_match and while_let_loop.
accept: [cargo clippy -q, cargo clippy --quiet]
pattern: '^cargo clippy (-q|--quiet)$'
placeholder: cargo clippy …
```

## Practice

```task
id: one-pattern-if-let
title: One pattern, if let
goal: |
  `~/lab/variants/flags` prints the port given as `--port=…` with a `match` whose second arm is `_ => ()`, and Clippy reports single_match. Rewrite the `match` as an `if let`, so that the program still prints `port 8080` and Clippy is clean.
hints:
  - "`arg.strip_prefix(\"--port=\")` is `Some(rest)` when the argument starts with `--port=`, and `None` otherwise."
  - "The pattern of the useful arm becomes the `if let` pattern: `if let Some(port) = arg.strip_prefix(\"--port=\") { … }`."
  - "The `_ => ()` arm goes away; `if let` without `else` does nothing when the pattern does not fit."
folder: /home/learner/lab/variants/flags
setup: |
  @include shared/iflet.sh
checks:
  - name: cargo run prints the port
    run: sy-run /home/learner/lab/variants/flags
    expect: port 8080
  - name: no match is left
    run: grep -c 'match' /home/learner/lab/variants/flags/src/main.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/variants/flags
    expect: ok
solution: |
  cd /home/learner/lab/variants/flags
  cat > src/main.rs <<'RS'
  fn main() {
      let args = ["--verbose", "--port=8080", "input.txt"];
      for arg in args {
          if let Some(port) = arg.strip_prefix("--port=") {
              println!("port {port}");
          }
      }
  }
  RS
  cargo build
```

```task
id: flatten-with-let-else
title: Flatten it with let else
goal: |
  `~/lab/variants/entries` parses lines such as `ada = 92` with two nested `if let`s, each with an `else` that returns an error. Rewrite `parse_entry` with two `let...else` statements and no `if let`, so that the function reads top to bottom and the program prints the same four results.
hints:
  - "`let Some((name, score)) = line.split_once('=') else { return Err(…); };` binds `name` and `score` for the rest of the function."
  - "The second one is `let Ok(score) = score.trim().parse::<u32>() else { … };`. The new `score`, a `u32`, shadows the `&str`."
  - "The last line is the success case, `Ok((name.trim().to_string(), score))`, with no block around it."
folder: /home/learner/lab/variants/entries
setup: |
  @include shared/iflet.sh
checks:
  - name: cargo run prints the four results
    run: sy-run /home/learner/lab/variants/entries
    expect: |
      Ok(("ada", 92))
      Ok(("grace", 87))
      Err("no = in \"linus\"")
      Err("bad score in \"bob = x\"")
  - name: no if let is left
    run: grep -c 'if let' /home/learner/lab/variants/entries/src/main.rs
    expect: "0"
  - name: two let...else statements
    run: grep -c -E '^ *let .*else \{' /home/learner/lab/variants/entries/src/main.rs
    expect: "2"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/variants/entries
    expect: ok
solution: |
  cd /home/learner/lab/variants/entries
  cat > src/main.rs <<'RS'
  fn parse_entry(line: &str) -> Result<(String, u32), String> {
      let Some((name, score)) = line.split_once('=') else {
          return Err(format!("no = in {line:?}"));
      };
      let Ok(score) = score.trim().parse::<u32>() else {
          return Err(format!("bad score in {line:?}"));
      };
      Ok((name.trim().to_string(), score))
  }

  fn main() {
      for line in ["ada = 92", "grace=87", "linus", "bob = x"] {
          println!("{:?}", parse_entry(line));
      }
  }
  RS
  cargo build
```

```task
id: undo-with-while-let
title: Undo with while let
goal: |
  `~/lab/variants/undo` pops actions off an undo stack with a `loop`, a `match` and a `break`, and Clippy reports while_let_loop. Rewrite the loop as a `while let`, so that it prints the same lines and Clippy is clean.
hints:
  - "Clippy's help shows the first line of the `while let`."
  - "The `Some(action)` arm's code becomes the loop's body. The `None => break` arm goes away: the loop stops when the pattern does not fit."
  - "`undo` is still empty afterwards, so the last line prints `0 left`."
folder: /home/learner/lab/variants/undo
setup: |
  @include shared/iflet.sh
checks:
  - name: cargo run undoes all four actions
    run: sy-run /home/learner/lab/variants/undo
    expect: |
      undo type c
      undo delete b
      undo type b
      undo type a
      0 left
  - name: no loop is left
    run: grep -c 'loop' /home/learner/lab/variants/undo/src/main.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/variants/undo
    expect: ok
solution: |
  cd /home/learner/lab/variants/undo
  cat > src/main.rs <<'RS'
  fn main() {
      let mut undo = vec!["type a", "type b", "delete b", "type c"];
      while let Some(action) = undo.pop() {
          println!("undo {action}");
      }
      println!("{} left", undo.len());
  }
  RS
  cargo build
```
