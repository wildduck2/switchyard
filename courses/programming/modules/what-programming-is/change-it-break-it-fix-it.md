---
id: change-it-break-it-fix-it
title: Change it, break it, fix it
summary: "Change a program and run it again, then break it on purpose, one mistake at a time, and read what the compiler says back: the headline, the file, line and column, the picture of the code, and the help. Then finish the postcard and fix three programs, including one whose errors all point below the mistake and one whose second error appears only once the first is fixed."
minutes: 40
objectives:
  - Change a program, save it and run it again
  - Read a compiler error's headline, location, code picture and help
  - Find a mistake that the error points below, and decide whether the compiler's suggestion is right
  - Fix a program one error at a time, building again after each fix
sources:
  - title: The Rust Programming Language, Hello, World!, Anatomy of a Rust Program
    url: https://doc.rust-lang.org/book/ch01-02-hello-world.html#anatomy-of-a-rust-program
  - title: Rust error codes, E0765
    url: https://doc.rust-lang.org/error_codes/E0765.html
  - title: Rust error codes, E0423
    url: https://doc.rust-lang.org/error_codes/E0423.html
  - title: Rust error codes, E0601
    url: https://doc.rust-lang.org/error_codes/E0601.html
resources:
  - title: Rust compiler error index
    url: https://doc.rust-lang.org/error_codes/error-index.html
    kind: reference
    note: Every error code rustc can give, each with a short explanation and an example, the same text `rustc --explain` prints.
  - title: Rustlings
    url: https://github.com/rust-lang/rustlings
    kind: lab
    note: Small broken programs to fix, the way this lesson's tasks are, for practice after the course's early modules.
---

## Programs are rarely right the first time

Every programmer, on every day of their working life, writes code that does not build. What makes them good at it is not that they make no mistakes, but that they fix them quickly, and that comes from reading what the compiler says. This lesson goes round the loop you will go round thousands of times: change the program, build it, read what comes back, fix it. The best way to learn the compiler's messages is to cause them yourself, when you already know what is wrong.

## Change it

Make a project for a postcard, or press **Prepare the sandbox for this task** on the first task below, which makes it for you:

```console runnable
$ cd ~/lab/what-programming-is
$ cargo new postcard
    Creating binary (application) `postcard` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

Press **Open in the editor** on the first task, and open `src/main.rs`. Change `Hello, world!` to `Greetings from the seaside!`, keeping the double quotes around it, and save. Then run it:

```console runnable
$ cd ~/lab/what-programming-is/postcard
$ cargo run
   Compiling postcard v0.1.0 (/home/learner/lab/what-programming-is/postcard)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/postcard`
Greetings from the seaside!
```

`Compiling` is back: the source code changed, so Cargo built the program again before running it. Now add two more lines, one instruction each, so that `main.rs` reads:

```rust
fn main() {
    println!("Greetings from the seaside!");
    println!("The weather is lovely.");
    println!("See you on Sunday.");
}
```

The quickest way is to copy the first `println!` line, paste it twice under it, and change the text in each. Save, and run it again:

```console runnable
$ cargo run
   Compiling postcard v0.1.0 (/home/learner/lab/what-programming-is/postcard)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/postcard`
Greetings from the seaside!
The weather is lovely.
See you on Sunday.
```

Three instructions, three lines, in order. That is the whole loop when nothing goes wrong: change, save, `cargo run`.

## Break it: a missing semicolon

Now break it on purpose. Delete the `;` at the end of line 2, save, and run:

```console runnable
$ cargo run
   Compiling postcard v0.1.0 (/home/learner/lab/what-programming-is/postcard)
error: expected `;`, found `println`
 --> src/main.rs:2:44
  |
2 |     println!("Greetings from the seaside!")
  |                                            ^ help: add `;` here
3 |     println!("The weather is lovely.");
  |     ------- unexpected token

error: could not compile `postcard` (bin "postcard") due to 1 previous error
```

An **error message** like this one has the same parts every time. Read them in order:

1. **The headline**, after `error:`: what is wrong. "expected `;`, found `println`": the compiler wanted a semicolon, and found the word `println` instead.
2. **The location**, after `-->`: the file, then the line, then the **column**, which is how many characters along the line the place is. `src/main.rs:2:44` is line 2 of `src/main.rs`, 44 characters along, just after the closing bracket.
3. **The picture of the code**: the lines involved, with their line numbers on the left of the `|`. A `^` marks the exact spot, here with ``help: add `;` here``. A row of `-` marks something else that matters: the **token** `println` on line 3. A token is one word or symbol of code, the smallest piece the compiler reads, and this is the one that surprised it.
4. **The last line**: the program could not be built, because of 1 error. No program was made, and nothing ran.

The compiler got to the end of line 2, did not find the `;` that ends an instruction, went on to line 3, and found a new instruction starting. So it reports the problem where it noticed: at the spot where the `;` should be. Put the semicolon back, save, and run again to see the three lines.

## Break it: a missing quote

Delete the closing `"` on line 2, after `seaside!`, so that the line reads `println!("Greetings from the seaside!);`. Save, and run:

```console runnable
$ cargo run
   Compiling postcard v0.1.0 (/home/learner/lab/what-programming-is/postcard)
error[E0765]: unterminated double quote string
 --> src/main.rs:4:33
  |
4 |       println!("See you on Sunday.");
  |  _________________________________^
5 | | }
  | |__^

For more information about this error, try `rustc --explain E0765`.
error: could not compile `postcard` (bin "postcard") due to 1 previous error
```

The mistake is on line 2, but the error points at line 4. A **string** is a piece of text in double quotes, and "unterminated double quote string" means a string that starts and never ends. To see why line 4, read the code the way the compiler does, pairing each `"` with the next one:

```text
2 |     println!("Greetings from the seaside!);
  |              ^ text starts here, and goes on to the next line
3 |     println!("The weather is lovely.");
  |              ^ text ends            ^ text starts
4 |     println!("See you on Sunday.");
  |              ^ text ends        ^ text starts, and never ends
```

With one quote missing, every quote after it pairs with the wrong partner. The text starts on line 2 and runs on to the first quote on line 3. The words `The weather is lovely.` are read as code, then a new text runs from the end of line 3 to the start of line 4. The last quote on line 4 starts a text that nothing ends, and the line from `4 |` down to `5 |` in the picture shows it running on to the end of the file. That is where the compiler noticed, so that is where it points.

This is the most useful thing to know about errors: **the compiler reports where it noticed the problem, which can be after the mistake.** When the line it points at looks fine, look at the lines above it. In the editor, the colors give it away: from line 2 on, text and code swap colors.

`E0765` is an **error code**. Each one has a page of explanation, and `rustc --explain E0765` prints it in the terminal, with a short example. The error index in this lesson's resources has the same pages. Put the quote back before you go on.

## Break it: a missing bracket

Delete the `}` on the last line, save, and run:

```console runnable
$ cargo run
   Compiling postcard v0.1.0 (/home/learner/lab/what-programming-is/postcard)
error: this file contains an unclosed delimiter
 --> src/main.rs:4:37
  |
1 | fn main() {
  |           - unclosed delimiter
...
4 |     println!("See you on Sunday.");
  |                                    ^

error: could not compile `postcard` (bin "postcard") due to 1 previous error
```

A **delimiter** is a mark that opens or closes a group: `(` and `)`, `{` and `}`, and the quotes around a string. Every one that opens needs one that closes it. The `-` under the `{` on line 1 marks the one left open, and the `^` marks the end of the file, where the compiler gave up looking for its partner. The `...` means lines left out of the picture. If you deleted the `}` but left its empty line, the location says `src/main.rs:5:2` instead, and the `^` sits on line 5: the file now ends there. Put the `}` back.

## Break it: a misspelled name

Change `println!` on line 3 to `printline!`, save, and run:

```console runnable
$ cargo run
   Compiling postcard v0.1.0 (/home/learner/lab/what-programming-is/postcard)
error: cannot find macro `printline` in this scope
   --> src/main.rs:3:5
    |
  3 |     printline!("The weather is lovely.");
    |     ^^^^^^^^^
    |
   ::: /home/learner/.rustup/toolchains/1.99.0-x86_64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/macros.rs:143:1
    |
143 | macro_rules! println {
    | -------------------- similarly named macro `println` defined here
    |
help: a macro with a similar name exists
    |
  3 -     printline!("The weather is lovely.");
  3 +     println!("The weather is lovely.");
    |

error: could not compile `postcard` (bin "postcard") due to 1 previous error
```

The compiler knows no macro called `printline`. The part after `:::` shows a second place, in Rust's own files, where a macro with a similar name is defined; its path depends on the machine, and you can skip it. The `help:` shows a change: the line marked `-` is yours as it is, and the line marked `+` is the line it suggests instead. Here the suggestion is right.

The help is a guess, though, and not always a good one. Misspell it as `printn!` instead, and the help suggests `print!`:

```console runnable
$ cargo run
   Compiling postcard v0.1.0 (/home/learner/lab/what-programming-is/postcard)
error: cannot find macro `printn` in this scope
  --> src/main.rs:3:5
   |
 3 |     printn!("The weather is lovely.");
   |     ^^^^^^
   |
  ::: /home/learner/.rustup/toolchains/1.99.0-x86_64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/macros.rs:86:1
   |
86 | macro_rules! print {
   | ------------------ similarly named macro `print` defined here
   |
help: a macro with a similar name exists
   |
 3 -     printn!("The weather is lovely.");
 3 +     print!("The weather is lovely.");
   |

error: could not compile `postcard` (bin "postcard") due to 1 previous error
```

`print!` is a real macro, so taking the suggestion builds. But `print!` prints its text without ending the line, so the next line's text joins on:

```console runnable
$ cargo run
   Compiling postcard v0.1.0 (/home/learner/lab/what-programming-is/postcard)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/postcard`
Greetings from the seaside!
The weather is lovely.See you on Sunday.
```

The compiler cannot know what you meant; only you can. Read the suggestion and decide. Put `println!` back on line 3.

## More than one error

Make two mistakes at once: delete the `;` at the end of line 2, and misspell line 3 as `printn!` again:

```console runnable
$ cargo run
   Compiling postcard v0.1.0 (/home/learner/lab/what-programming-is/postcard)
error: expected `;`, found `printn`
 --> src/main.rs:2:44
  |
2 |     println!("Greetings from the seaside!")
  |                                            ^ help: add `;` here
3 |     printn!("The weather is lovely.");
  |     ------ unexpected token

error: cannot find macro `printn` in this scope
  --> src/main.rs:3:5
   |
 3 |     printn!("The weather is lovely.");
   |     ^^^^^^
   |
  ::: /home/learner/.rustup/toolchains/1.99.0-x86_64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/macros.rs:86:1
   |
86 | macro_rules! print {
   | ------------------ similarly named macro `print` defined here
   |
help: a macro with a similar name exists
   |
 3 -     printn!("The weather is lovely.");
 3 +     print!("The weather is lovely.");
   |

error: could not compile `postcard` (bin "postcard") due to 2 previous errors
```

Two errors, one after the other, each with its own headline, and "2 previous errors" at the end. Start with the first: a later error is sometimes caused by an earlier one, and goes away when the earlier one is fixed. Other times it is the other way round, and one error hides another: some mistakes, such as a missing `}`, stop the compiler before it looks for the rest, so fixing one makes a new one appear. That is not going backwards. It is the compiler getting further. The last task below has a program like that.

Fix both, and run it once more to see the three lines.

## A way to fix any error

1. Read the first error's headline: what is wrong.
2. Go to its line and column. In the editor, mistakes the compiler finds are underlined with a red wavy line, some as you type and the rest when you save.
3. If that line looks fine, look at the lines above it.
4. Read the help, and decide whether it is what you meant.
5. Fix that one thing, save, and build again. Then do the same with the next error, if there is one.

[[errors-and-debugging]] comes back to errors in depth, along with mistakes that the compiler cannot see.

## Check yourself

```quiz
id: read-location
question: "An error says `--> src/main.rs:7:12`. What does that tell you?"
options:
  - text: The problem was noticed in the file `src/main.rs`, on line 7, 12 characters along it
    correct: true
  - text: The program has 7 errors and 12 warnings
    why: The numbers are a place in the file, not counts. The count is on the last line, "due to 1 previous error".
  - text: The mistake is on line 12, column 7
    why: The line comes first, then the column.
explain: "File, line, column, joined by colons. The editor shows the line and column of the cursor in its bottom bar, as `Ln 7, Col 12`."
```

```quiz
id: look-above
question: "An error points at line 9, but line 9 looks correct. Where should you look next?"
options:
  - text: At the lines above line 9
    correct: true
  - text: At the lines below line 9
    why: The compiler reads from the top. It reports where it noticed something wrong, which is at or after the mistake, so the mistake is on that line or above it.
  - text: Nowhere; the compiler must be wrong
    why: It is pointing at where it got confused, which is real. The cause is often earlier, as with a missing quote.
explain: A missing quote or bracket earlier in the file is the usual reason an error points at a line that looks fine.
```

````quiz
id: predict-print
question: |
  What does this program print?

  ```rust
  fn main() {
      print!("Platform ");
      print!("4");
      println!();
      println!("Mind the gap.");
  }
  ```
shuffle: false
options:
  - text: "`Platform 4` on one line, then `Mind the gap.`"
    correct: true
  - text: "`Platform`, `4`, an empty line, then `Mind the gap.`"
    why: "`print!` does not end the line, so `4` goes on the same line as `Platform `. The empty `println!()` ends that line."
  - text: "`Platform 4`, an empty line, then `Mind the gap.`"
    why: "`println!()` ends the line `Platform 4` is on. It prints an empty line only when the line is empty already."
explain: "`print!` prints its text and stays on the line; `println!` prints its text, then ends the line."
````

```quiz
id: new-error-after-fix
question: You fixed the only error in a program, built again, and now there is a different error on another line. What happened?
options:
  - text: The first mistake stopped the compiler before it found the second, and now it got further
    correct: true
  - text: Your fix caused the new error
    why: It can happen, so look at what you changed. But when the new error is somewhere you did not touch, the compiler simply got further this time.
  - text: The compiler is out of date and needs to be run twice
    why: The compiler reads the whole file each time. A new error means a new problem it found.
explain: Fix errors one at a time, building again after each. A new error after a fix often means progress.
```

```quiz
id: take-the-help
question: "The help says to change `printn!` to `print!`. The program builds, but two lines are now joined into one. Why?"
options:
  - text: "The help guessed the closest name it knew, `print!`, but you meant `println!`, which ends the line"
    correct: true
  - text: "`print!` is broken"
    why: "`print!` works as it should: it prints without ending the line. It was the wrong instruction for what you wanted."
  - text: The program has not been built again since the fix
    why: The joined lines are what the new program prints. It was built, with `print!` in it.
explain: A suggestion is a guess at what you meant. Read it, and keep it only if it is what you meant.
```

```command
id: explain-code
question: Type the command that prints the compiler's explanation of error code E0765.
accept: [rustc --explain E0765]
placeholder: rustc …
```

## Practice

The **Prepare the sandbox for this task** button makes this lesson's four projects in `~/lab/what-programming-is`, if they are not there yet: `postcard`, `weather_report`, `pancakes` and `train_times`. It never changes a project that is already there.

````task
id: write-the-postcard
title: Write the postcard
goal: |
  Make `~/lab/what-programming-is/postcard` print these three lines, exactly, and nothing else:

  ```text
  Greetings from the seaside!
  The weather is lovely.
  See you on Sunday.
  ```

  If you followed the lesson and fixed everything you broke, it does already.
hints:
  - "One `println!` for each line, each inside `main`'s curly brackets and ending with `;`."
  - "Capitals, spaces and punctuation must match exactly. Run `cargo run` and compare."
folder: /home/learner/lab/what-programming-is/postcard
setup: |
  @include shared/change.sh
checks:
  - name: The postcard prints the three lines
    run: sy-run /home/learner/lab/what-programming-is/postcard
    expect: |-
      Greetings from the seaside!
      The weather is lovely.
      See you on Sunday.
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/what-programming-is/postcard
    expect: no warnings
solution: |
  cd /home/learner/lab/what-programming-is/postcard
  cat > src/main.rs <<'RS'
  fn main() {
      println!("Greetings from the seaside!");
      println!("The weather is lovely.");
      println!("See you on Sunday.");
  }
  RS
  cargo run
````

```task
id: fix-weather-report
title: Fix the weather report
goal: |
  `~/lab/what-programming-is/weather_report` does not build. Run it, read the error, and fix the program, so that it prints `Weather for the week`, `Monday: sunny`, `Tuesday: cloudy` and `Wednesday: rain`, each on its own line.
hints:
  - "The headline says what the compiler expected, and the location says where."
  - "Every instruction ends with a `;`."
folder: /home/learner/lab/what-programming-is/weather_report
setup: |
  @include shared/change.sh
checks:
  - name: The report prints its four lines
    run: sy-run /home/learner/lab/what-programming-is/weather_report
    expect: |-
      Weather for the week
      Monday: sunny
      Tuesday: cloudy
      Wednesday: rain
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/what-programming-is/weather_report
    expect: no warnings
solution: |
  cd /home/learner/lab/what-programming-is/weather_report
  cat > src/main.rs <<'RS'
  fn main() {
      println!("Weather for the week");
      println!("Monday: sunny");
      println!("Tuesday: cloudy");
      println!("Wednesday: rain");
  }
  RS
  cargo run
```

```task
id: fix-pancakes
title: "A harder one: fix the pancake recipe"
optional: true
goal: |
  `~/lab/what-programming-is/pancakes` should print a recipe: `Pancakes for four`, `200 g flour`, `2 eggs` and `300 ml milk`, each on its own line. It has one small mistake, and the compiler answers it with three errors, none of them on the line with the mistake. Find it and fix it.
hints:
  - "All three errors are below the mistake. Look above them."
  - "The two `prefix ... is unknown` errors come from words in quotes that the compiler is reading as code, as it read `The weather is lovely.` in the lesson. Their help, to insert a space, does not fix anything here."
  - "Count the double quotes on each `println!` line: every line's text needs one to start it and one to end it."
  - "In the editor, the colors of the text in quotes go wrong from the line with the mistake on."
folder: /home/learner/lab/what-programming-is/pancakes
setup: |
  @include shared/change.sh
checks:
  - name: The recipe prints its four lines
    run: sy-run /home/learner/lab/what-programming-is/pancakes
    expect: |-
      Pancakes for four
      200 g flour
      2 eggs
      300 ml milk
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/what-programming-is/pancakes
    expect: no warnings
solution: |
  cd /home/learner/lab/what-programming-is/pancakes
  cat > src/main.rs <<'RS'
  fn main() {
      println!("Pancakes for four");
      println!("200 g flour");
      println!("2 eggs");
      println!("300 ml milk");
  }
  RS
  cargo run
```

```task
id: fix-train-times
title: One error at a time
goal: |
  `~/lab/what-programming-is/train_times` should print `Trains from platform 1`, `08:20 to Bristol` and `10:45 to Bath`, each on its own line. It has two mistakes, but the compiler shows only one at first. Fix that one, build again, read the new error, and fix that too.
hints:
  - "The first error is about a delimiter that is opened and never closed."
  - "After that fix, the second error has a help line whose suggestion is right this time."
folder: /home/learner/lab/what-programming-is/train_times
setup: |
  @include shared/change.sh
checks:
  - name: The timetable prints its three lines
    run: sy-run /home/learner/lab/what-programming-is/train_times
    expect: |-
      Trains from platform 1
      08:20 to Bristol
      10:45 to Bath
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/what-programming-is/train_times
    expect: no warnings
solution: |
  cd /home/learner/lab/what-programming-is/train_times
  cat > src/main.rs <<'RS'
  fn main() {
      println!("Trains from platform 1");
      println!("08:20 to Bristol");
      println!("10:45 to Bath");
  }
  RS
  cargo run
```

````mistakes
- **Changing the file and not saving it.** The terminal and `cargo run` see the file as it is saved, so the program prints the old text. A dot on the editor's tab means unsaved changes: press `Ctrl+S` (`Cmd+S` on a Mac) before you run it.
- **Fixing the line the error points at, when the mistake is above.** A missing quote on line 2 gave an error on line 4. If the line looks fine, look up.
- **Leaving out the `!`.** Without it, `println` is not the macro:

  ```console
  $ cargo run
     Compiling postcard v0.1.0 (/home/learner/lab/what-programming-is/postcard)
  error[E0423]: cannot find function `println` in this scope
   --> src/main.rs:2:5
    |
  2 |     println("Greetings from the seaside!");
    |     ^^^^^^^ not found in this scope
    |
    = note: a macro named `println` exists in another namespace
  help: use `!` to invoke the macro
    |
  2 |     println!("Greetings from the seaside!");
    |            +

  For more information about this error, try `rustc --explain E0423`.
  error: could not compile `postcard` (bin "postcard") due to 1 previous error
  ```

  A function is a named group of instructions, as `main` is, and the compiler looked for one called `println`. The `+` under the line shows where the `!` goes.
- **A capital letter in `main`.** Rust's names are exact, capitals included. With `fn Main()`, the program has no `main` to start at:

  ```console
  $ cargo run
     Compiling postcard v0.1.0 (/home/learner/lab/what-programming-is/postcard)
  error[E0601]: `main` function not found in crate `postcard`
   --> src/main.rs:5:2
    |
  5 | }
    |  ^ consider adding a `main` function to `src/main.rs`

  For more information about this error, try `rustc --explain E0601`.
  error: could not compile `postcard` (bin "postcard") due to 1 previous error
  ```

  A **crate** is Rust's word for the code the compiler builds in one go; here it is your project's.
- **Curly quotes.** Text copied from a word processor or a web page often has curly quotes, `“` and `”`, which look like `"` but are different characters. The first of three errors they cause:

  ```console
  $ cargo run
     Compiling postcard v0.1.0 (/home/learner/lab/what-programming-is/postcard)
  error: unknown start of token: \u{201c}
   --> src/main.rs:2:14
    |
  2 |     println!(“Greetings from the seaside!”);
    |              ^
    |
  help: Unicode characters '“' (Left Double Quotation Mark) and '”' (Right Double Quotation Mark) look like '"' (Quotation Mark), but are not
    |
  2 -     println!(“Greetings from the seaside!”);
  2 +     println!("Greetings from the seaside!");
    |
  ```

  The build ends with `due to 3 previous errors`, all from the same two characters. Type the quotes in the editor instead.
- **Taking the help without reading it.** `printn!` became `print!`, which built, and joined two lines into one. The help is a guess; you decide.
````

## Words from this lesson

- **error message**: what the compiler prints when it cannot build a program: a headline, a location, a picture of the code and often a help.
- **headline**: the first line of an error, after `error:`, saying what is wrong.
- **location**: the file, line and column where the compiler noticed a problem, after `-->`.
- **column**: how many characters along a line a place is.
- **token**: one word or symbol of code, the smallest piece the compiler reads.
- **string**: a piece of text in double quotes, such as `"See you on Sunday."`.
- **delimiter**: a mark that opens or closes a group, such as `(` and `)`, `{` and `}`, or the quotes around a string.
- **error code**: a code such as `E0765` that names a kind of error; `rustc --explain` prints its explanation.
- **help**: the part of an error message that suggests a change, with your line marked `-` and the suggestion marked `+`.
- **`print!`**: prints its text without ending the line.
- **crate**: Rust's word for the code the compiler builds in one go, such as your project's.
