---
id: reading-the-keyboard
title: Reading what someone types
summary: "Every program so far kept its data in its code. This lesson reads data while the program runs: one line with `read_line`, then every line until the input ends with `lines()`, typed at the keyboard or fed in from another command with a pipe."
minutes: 40
objectives:
  - Say what standard input and standard output are, and where each one goes by default
  - Read one line with `read_line`, and remove the line break it keeps with `trim`
  - Read every line until the input ends, typed with Ctrl+D at the keyboard or fed in with a pipe
sources:
  - title: The Rust Programming Language, Processing a Guess
    url: https://doc.rust-lang.org/book/ch02-00-guessing-game-tutorial.html#processing-a-guess
  - title: The standard library, Stdin::read_line
    url: https://doc.rust-lang.org/std/io/struct.Stdin.html#method.read_line
  - title: The standard library, Stdin::lines
    url: https://doc.rust-lang.org/std/io/struct.Stdin.html#method.lines
resources:
  - title: Standard streams
    url: https://en.wikipedia.org/wiki/Standard_streams
    kind: article
    note: Where standard input, output and error come from, with a picture of how they connect a program to the terminal.
  - title: The standard library, the std::io module
    url: https://doc.rust-lang.org/std/io/index.html
    kind: reference
    note: Everything Rust has for reading and writing, with short examples of each.
---

## Programs that wait for you

In [[maps-and-sets]] you counted the votes for a class trip, and the ballots were written in the program. To count another class's votes you had to change the code and build it again. A real vote counter works the other way round: it is built once, and each class types its own votes into it while it runs.

Every program in this course so far had its data in its code. From this lesson on, data comes from outside: what a person types, the words they start the program with, and files. This lesson is the first of those, the keyboard.

## Standard input and standard output

Input is data that comes into a program from outside, as [[errors-as-values]] said; **output** is what a program sends out. Every program starts with two ready-made connections for them:

- **Standard input**, often written **stdin**, is where a program reads from. When you start a program in the terminal, it is connected to your keyboard: what you type goes into it.
- **Standard output**, or **stdout**, is where a program writes to. `println!` has been writing there all along, as [[errors-and-debugging]] said, and in the terminal it is connected to the screen.

Each of them is a **stream**: text that comes one piece after another, in order, like water through a pipe. A program reads a stream from the front, and once a piece is read it is gone from the stream.

```text
            standard input                     standard output
 keyboard  ===============>  your program  ===============>  screen
  "Ana⏎"      "Ana\n"        read_line(...)    println!(...)   "Hello, Ana!"
```

The program does not know or care that a keyboard is at the other end of its standard input. That matters later in this lesson, when something other than a keyboard is.

## Reading one line

The programs in this lesson live in a project of their own. Make it once, then paste each example into its `src/main.rs`:

```sh runnable
mkdir -p ~/lab/input-and-output && cd ~/lab/input-and-output && cargo new keyboard && cd keyboard
```

Here is a program that asks for your name and greets you:

```rust
use std::io;

fn main() {
    println!("What is your name?");
    let mut name = String::new();
    io::stdin().read_line(&mut name).expect("could not read a line");
    println!("Hello, {name}!");
}
```

Run it. It prints its question and then stops, with the cursor after it: it is waiting for you. Type `Ana` and press Enter:

```console runnable
$ cargo run
   Compiling keyboard v0.1.0 (/home/learner/lab/input-and-output/keyboard)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/keyboard`
What is your name?
Ana
Hello, Ana
!
```

The line `Ana` is what you typed; the terminal shows your typing as you go. The rest the program printed. Line by line:

- `use std::io;` brings the `io` part of the standard library into the program under the short name `io`, the way `use std::collections::HashMap;` brought in `HashMap`. **I/O** is short for input and output, and `std::io` is where Rust keeps everything for them.
- `io::stdin()` gives back a **handle** to standard input: a value that stands for something outside the program, here the input stream, and that you call methods on to use it.
- `let mut name = String::new();` makes an empty `String` for the line to go into. It is `mut` because reading will change it.
- `.read_line(&mut name)` waits until a whole line has been typed, up to and including the Enter, and adds it to the end of `name`. It needs `&mut name` because it changes the string you lend it, as in [[memory-and-ownership]].
- `read_line` can fail, so it gives back a `Result`, and `.expect(...)` takes the value out of it or stops the program with that message, as in [[errors-as-values]]. Reading the keyboard almost never fails.

And then the greeting comes out broken, with the `!` on a line of its own.

### The line break comes too

When you press Enter, the terminal sends a **line break**, the character `\n`, at the end of the line. `read_line` keeps it: the line it read is everything you typed, Enter included. Print the name with `{:?}`, which shows the `\n` instead of moving to a new line, then take it off with `trim()`, as in [[text]]:

```rust
use std::io;

fn main() {
    println!("What is your name?");
    let mut name = String::new();
    io::stdin().read_line(&mut name).expect("could not read a line");
    println!("{name:?}");
    let name = name.trim();
    println!("Hello, {name}!");
}
```

This time type two spaces, `Ana Lopez` and one more space before you press Enter:

```console runnable
$ cargo run
   Compiling keyboard v0.1.0 (/home/learner/lab/input-and-output/keyboard)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/keyboard`
What is your name?
  Ana Lopez 
"  Ana Lopez \n"
Hello, Ana Lopez!
```

- `"  Ana Lopez \n"` is exactly what was read: the spaces you typed, the name, and the line break from Enter.
- `name.trim()` gives the text without the spaces, tabs and line breaks at its two ends. The space between `Ana` and `Lopez` is inside, so it stays.
- `let name = name.trim();` shadows the old name, as in [[variables-and-state]], so the untrimmed line cannot be used by mistake.

Almost every line a program reads should be trimmed before it is used. A number especially: `"85\n".parse::<u32>()` is an `Err`, because `\n` is not a digit.

````quiz
id: predict-brackets
question: |
  You run this program and type `Bo`, then Enter. What does it print?

  ```rust
  use std::io;

  fn main() {
      let mut name = String::new();
      io::stdin().read_line(&mut name).expect("could not read a line");
      println!("[{name}]");
  }
  ```
options:
  - text: "`[Bo` on one line, then `]` on the next"
    correct: true
  - text: "`[Bo]`"
    why: "`read_line` keeps the line break from Enter, so `name` is `\"Bo\\n\"`, and printing it moves to a new line before the `]`."
  - text: "`[Bo\\n]`, with a backslash and an n"
    why: "Only `{:?}` writes a line break as a backslash and an n. `{name}` prints the line break itself, which starts a new line."
explain: "`name` is `\"Bo\\n\"`. `{}` prints the `\\n` as a real line break, so the `]` lands on the next line. `name.trim()` would give `\"Bo\"`."
````

````quiz
id: predict-parse-untrimmed
question: |
  You run this program and type `85`, then Enter. What does it print?

  ```rust
  use std::io;

  fn main() {
      let mut line = String::new();
      io::stdin().read_line(&mut line).expect("could not read a line");
      println!("{:?}", line.parse::<u32>());
      println!("{:?}", line.trim().parse::<u32>());
  }
  ```
options:
  - text: "`Err(ParseIntError { kind: InvalidDigit })`, then `Ok(85)`"
    correct: true
  - text: "`Ok(85)`, then `Ok(85)`"
    why: "The line is `\"85\\n\"`, and `parse` refuses any character that is not a digit, the `\\n` too."
  - text: "`Ok(85)`, then `Err(ParseIntError { kind: InvalidDigit })`"
    why: "It is the other way round: `trim` removes the `\\n`, and then `parse` is happy."
explain: "The line break from Enter is part of the line. Trim it before you parse."
````

## When the input ends

A program that reads one line is easy: it reads, and goes on. But the vote counter has to read lines until there are no more, and it cannot know in advance how many that will be. So it needs a signal that the input is over.

**End of input** is that signal: the stream has nothing more and never will. At the keyboard you give it by pressing **Ctrl+D**, the Ctrl key and D together, at the start of a line. The terminal prints nothing for it; it only tells the program that the input is over.

`read_line` reports end of input by reading nothing. The number in its `Ok` is how many bytes it read (a plain letter, digit or line break is one byte, as in [[how-computers-store-data]]), and at the end of input it is `0`. This program reads lines until then, and shows each one exactly:

```rust
use std::io;

fn main() {
    let mut line = String::new();
    loop {
        line.clear();
        let bytes = io::stdin().read_line(&mut line).expect("could not read a line");
        if bytes == 0 {
            println!("end of input");
            break;
        }
        println!("read {bytes} bytes: {line:?}");
    }
}
```

Run it, type `milk`, Enter, `eggs`, Enter, then press Ctrl+D:

```console runnable
$ cargo run
   Compiling keyboard v0.1.0 (/home/learner/lab/input-and-output/keyboard)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/keyboard`
milk
read 5 bytes: "milk\n"
eggs
read 5 bytes: "eggs\n"
end of input
```

- `milk` is 4 bytes and the line break is 1 more, so `read_line` read 5.
- Ctrl+D ended the input, the next `read_line` read 0 bytes, and the `break` left the loop.
- `line.clear()` empties the string at the start of each turn. `read_line` adds to the end of what is already there, so without it the second line would be read onto the end of the first, as the next quiz shows.

````quiz
id: predict-no-clear
question: |
  This is the program above with the line `line.clear();` taken out. You type `milk`, `eggs` and `bread`, each with Enter, then Ctrl+D. What do the first three lines it prints end with?

  ```rust
  use std::io;

  fn main() {
      let mut line = String::new();
      loop {
          let bytes = io::stdin().read_line(&mut line).expect("could not read a line");
          if bytes == 0 {
              println!("end of input");
              break;
          }
          println!("read {bytes} bytes: {line:?}");
      }
  }
  ```
options:
  - text: "`\"milk\\n\"`, then `\"milk\\neggs\\n\"`, then `\"milk\\neggs\\nbread\\n\"`"
    correct: true
  - text: "`\"milk\\n\"`, then `\"eggs\\n\"`, then `\"bread\\n\"`"
    why: "That needs `line.clear()`. `read_line` adds each new line to the end of the string and never empties it."
  - text: "`\"bread\\n\"` three times"
    why: "Nothing replaces what is in `line`; each read adds to the end of it."
explain: "The byte counts are still 5, 5 and 6, because each read reports only what it read. But the string keeps growing. Clear it before each `read_line`."
````

## Input from another command: pipes

Typing the same test input again and again is slow. The shell can connect a program's standard input to something else instead of the keyboard.

**`printf`** is a command that prints exactly the text you give it, with `\n` for each line break, and nothing else. And `|`, the **pipe**, connects the standard output of the command on its left to the standard input of the command on its right:

```text
   printf 'milk\neggs\n'   |   cargo run
   prints two lines   =======>  reads them as its standard input
```

```console runnable
$ printf 'milk\neggs\n' | cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/keyboard`
read 5 bytes: "milk\n"
read 5 bytes: "eggs\n"
end of input
```

The program behaves exactly as when you typed, but nothing waits: when `printf` finishes, the pipe closes, and that is the end of input. You never press Ctrl+D. This is how the checks in this module test your programs, and how they never get stuck waiting for someone to type.

There is no line break after the last line unless the text has one. Leave out the final `\n` and the last line comes without it:

```console runnable
$ printf 'milk\neggs' | cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/keyboard`
read 5 bytes: "milk\n"
read 4 bytes: "eggs"
end of input
```

In [[what-programming-is]], `>` sent what a command printed into a file. `<` does the opposite: it feeds a file to a program as its standard input. Make a file with two lines, then feed it in:

```console runnable
$ printf 'bread\nbutter\n' > list.txt
$ cargo run < list.txt
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/keyboard`
read 6 bytes: "bread\n"
read 7 bytes: "butter\n"
end of input
```

`<` and `>` are both **redirects**: they point a program's standard input or output somewhere other than the keyboard and the screen. The program itself is the same in every case.

## Every line, the easy way: lines()

Reading line after line until the end is so common that standard input has a method for it. `io::stdin().lines()` gives the lines one at a time, each without its line break, and stops at the end of input, so a `for` loop can go over them. It is an iterator, as in [[functions-as-values]]: you ask it for the next line until it runs out.

Here it is in a program that averages exam grades, one per line:

```rust
use std::io;

fn main() -> io::Result<()> {
    let mut count = 0;
    let mut total = 0;

    for line in io::stdin().lines() {
        let line = line?;
        let text = line.trim();
        if text.is_empty() {
            continue;
        }
        match text.parse::<u32>() {
            Ok(grade) => {
                count += 1;
                total += grade;
            }
            Err(_) => println!("skipped {text:?}: not a whole number"),
        }
    }

    if count == 0 {
        println!("no grades");
    } else {
        let average = total as f64 / count as f64;
        println!("{count} grades, average {average:.1}");
    }
    Ok(())
}
```

Run it, type three grades with Enter after each, then Ctrl+D:

```console runnable
$ cargo run
   Compiling keyboard v0.1.0 (/home/learner/lab/input-and-output/keyboard)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/keyboard`
72
85
90
3 grades, average 82.3
```

And with a pipe, with an empty line, a word and spaces in the input:

```console runnable
$ printf '72\n85\n\n90\nabsent\n 64 \n' | cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/keyboard`
skipped "absent": not a whole number
4 grades, average 77.8
```

- `fn main() -> io::Result<()>`: `io::Result<()>` is a shorter name the `io` module gives `Result<(), io::Error>`, where **`io::Error`** is the error type for everything that can go wrong with input and output. `main` can return a `Result`, as in [[errors-as-values]].
- Each `line` from `lines()` is a `Result<String, io::Error>`: reading can fail on any line. `let line = line?;` takes the `String` out, or returns the error from `main`.
- The empty line is skipped with `continue`, as in [[repetition]], and `"absent"` is reported and skipped. `" 64 "` is trimmed, so it counts.
- After the loop, `count` is 4 and `total` is 311, and 311 divided by 4 is 77.75, which `{average:.1}` prints with one decimal place as 77.8.

When can reading a line fail? When the input is not text at all. Feed it a byte that is not part of any UTF-8 character, from [[text]], and `lines()` gives an `Err`, which `?` returns from `main`. In `printf`, `\377` writes the single byte 255, which no UTF-8 text contains:

```console runnable
$ printf '72\n\377\n' | cargo run -q
Error: Error { kind: InvalidData, message: "stream did not contain valid UTF-8" }
```

`-q`, short for quiet, tells Cargo not to print its own `Compiling` and `Running` lines, as in [[expressions-and-operators]], so only the program's output is left.

````quiz
id: predict-lines-count
question: |
  What does this program print when it is run as `printf 'plums\n\npears' | cargo run -q`?

  ```rust
  use std::io;

  fn main() -> io::Result<()> {
      let mut count = 0;
      for line in io::stdin().lines() {
          let line = line?;
          count += 1;
          println!("{count}: {line:?}");
      }
      Ok(())
  }
  ```
options:
  - text: "`1: \"plums\"`, `2: \"\"`, `3: \"pears\"`"
    correct: true
  - text: "`1: \"plums\"`, `2: \"pears\"`"
    why: "An empty line is still a line. `lines()` gives it as `\"\"`; only your own code can skip it."
  - text: "`1: \"plums\\n\"`, `2: \"\\n\"`, `3: \"pears\"`"
    why: "`lines()` takes the line break off each line. `read_line` is the one that keeps it."
  - text: "`1: \"plums\"`, `2: \"\"`, and nothing for `pears`"
    why: "The last line has no `\\n` after it, but it is still a line: the end of input ends it."
explain: "There are three lines: `plums`, an empty one, and `pears` without a line break. `lines()` gives all three, each without its `\\n`."
````

````quiz
id: predict-read-twice
question: |
  What does this program print when it is run as `printf 'tea\n' | cargo run -q`?

  ```rust
  use std::io;

  fn main() {
      let mut line = String::new();
      let first = io::stdin().read_line(&mut line).expect("could not read a line");
      line.clear();
      let second = io::stdin().read_line(&mut line).expect("could not read a line");
      println!("{first} {second}");
  }
  ```
options:
  - text: "`4 0`"
    correct: true
  - text: "`3 0`"
    why: "`read_line` counts the line break too: `tea` is 3 bytes and `\\n` is 1."
  - text: "`4 4`"
    why: "The input had one line. The second `read_line` is at the end of input, so it reads 0 bytes."
  - text: "Nothing: the program waits for a second line"
    why: "With a pipe, the input ends when `printf` is done, so the second read returns at once with 0."
explain: "The first read gets `\"tea\\n\"`, 4 bytes. Then the input is over, and every read after that gives `Ok(0)`."
````

```quiz
id: stdin-where
question: "You start a program in the terminal with `cargo run`, with no `|` and no `<`. Where does its standard input come from?"
options:
  - text: The keyboard, through the terminal
    correct: true
  - text: The file `src/main.rs`
    why: "That is the program's source code. Its input is separate from its code."
  - text: Nowhere, until the program opens a file
    why: Every program starts with standard input already connected; in the terminal, to the keyboard.
explain: "With nothing redirecting it, standard input is the keyboard and standard output the screen. `|` and `<` connect them to something else."
```

## Practice

The checks feed your programs their input with `printf` and a pipe, as in this lesson. To try a program yourself, run it with `cargo run` and type, ending with Ctrl+D, or pipe something into it.

```task
id: greet-on-one-line
title: Greet on one line
goal: |
  `~/lab/input-and-output/greeting` asks for a name and greets the person, but the `!` ends up on a line of its own, and spaces typed around the name stay in the greeting. Make it print the greeting on one line, without the spaces around the name: typing `  Kofi Mensah  ` should give `Hello, Kofi Mensah!`. Leave the question as it is, and leave no warnings.
hints:
  - "The line `read_line` gives you ends with the `\\n` from Enter."
  - "Add `let name = name.trim();` after the `read_line` line."
folder: /home/learner/lab/input-and-output/greeting
setup: |
  @include shared/keyboard.sh
checks:
  - name: "Ana gets Hello, Ana! on one line"
    run: printf 'Ana\n' | sy-run /home/learner/lab/input-and-output/greeting
    expect: |-
      What is your name?
      Hello, Ana!
  - name: Spaces around the name are left out
    run: printf '  Kofi Mensah  \n' | sy-run /home/learner/lab/input-and-output/greeting
    expect: |-
      What is your name?
      Hello, Kofi Mensah!
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/input-and-output/greeting
    expect: no warnings
solution: |
  cd /home/learner/lab/input-and-output/greeting
  cat > src/main.rs <<'RS'
  use std::io;

  // asks for a name and greets the person by it
  fn main() {
      println!("What is your name?");
      let mut name = String::new();
      io::stdin().read_line(&mut name).expect("could not read a line");
      let name = name.trim();
      println!("Hello, {name}!");
  }
  RS
  printf 'Ana\n' | cargo run
```

```task
id: count-every-vote
title: Count every vote
goal: |
  `~/lab/input-and-output/votes` counts the votes for the class trip, one place per line, and prints each place with its number of votes, in order. It reads only the first line. Make it read every line until the end of input, trim each one, and skip lines that are empty after trimming. When there are no votes at all, it prints `no votes` and nothing else. Fed `zoo`, `museum`, `zoo`, an empty line, `beach` and ` zoo `, it prints:

  ```text
  beach: 1
  museum: 1
  zoo: 3
  ```
hints:
  - "Replace the four lines from `let mut line = String::new();` to the `votes.entry` line with `for line in io::stdin().lines() { ... }`. Start the loop with `let line = line?;`, and put the counting line inside it."
  - "Inside the loop, `let place = line.trim();`, then `continue` when `place.is_empty()`."
  - "After the loop, `votes.is_empty()` is `true` when nothing was counted."
folder: /home/learner/lab/input-and-output/votes
setup: |
  @include shared/keyboard.sh
checks:
  - name: Every vote is counted, trimmed, with empty lines skipped
    run: printf 'zoo\nmuseum\nzoo\n\nbeach\n zoo \n' | sy-run /home/learner/lab/input-and-output/votes
    expect: |-
      beach: 1
      museum: 1
      zoo: 3
  - name: No input prints no votes
    run: printf '' | sy-run /home/learner/lab/input-and-output/votes
    expect: no votes
  - name: Lines of only spaces are not votes
    run: printf '\n   \n' | sy-run /home/learner/lab/input-and-output/votes
    expect: no votes
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/input-and-output/votes
    expect: no warnings
solution: |
  cd /home/learner/lab/input-and-output/votes
  cat > src/main.rs <<'RS'
  use std::collections::BTreeMap;
  use std::io;

  // counts the votes for the class trip, one place per line, and prints each place's total
  fn main() -> io::Result<()> {
      let mut votes: BTreeMap<String, u32> = BTreeMap::new();

      for line in io::stdin().lines() {
          let line = line?;
          let place = line.trim();
          if place.is_empty() {
              continue;
          }
          *votes.entry(place.to_string()).or_insert(0) += 1;
      }

      if votes.is_empty() {
          println!("no votes");
      }
      for (place, count) in &votes {
          println!("{place}: {count}");
      }
      Ok(())
  }
  RS
  printf 'zoo\nmuseum\nzoo\n\nbeach\n zoo \n' | cargo run
```

```mistakes
- **Forgetting the line break.** The line from `read_line` ends with `\n`, so a greeting breaks in two and `"85\n".parse::<u32>()` is `Err(ParseIntError { kind: InvalidDigit })`. Trim every line before you use it.
- **Passing the string instead of lending it.** `read_line(name)` is `error[E0308]: mismatched types`, "expected `&mut String`, found `String`", and rustc's help says "consider mutably borrowing here": write `read_line(&mut name)`.
- **A string that is not `mut`.** `let name = String::new();` and then `read_line(&mut name)` is `error[E0596]`, "cannot borrow `name` as mutable, as it is not declared as mutable". Make it `let mut name`.
- **Leaving out `use std::io;`.** Then `io::stdin()` is `error[E0433]`, "cannot find module or crate `io` in this scope", and the help says "consider importing this module" with the line `use std::io;`. Add it at the top, or write `std::io::stdin()` in full.
- **Not clearing the string in a loop.** `read_line` adds to the end of what the string holds, so each line piles onto the last. Call `line.clear()` before each read, or use `lines()`, which gives a fresh `String` each time.
- **Waiting for a program that is waiting for you.** A program that reads standard input sits still until you type. If `cargo run` seems to hang, it may be waiting for a line, or for Ctrl+D. Ctrl+C stops it, as in [[repetition]].
```

## Words from this lesson

- **output**: data a program sends out of itself, to the screen, a file or another program.
- **standard input (stdin)**: the stream a program reads from; the keyboard, unless something redirects it.
- **standard output (stdout)**: the stream a program writes to with `println!`; the screen, unless something redirects it.
- **stream**: text that comes one piece after another, in order, and is read from the front.
- **I/O**: short for input and output.
- **handle**: a value that stands for something outside the program, such as the input stream, and that you use it through.
- **`read_line`**: reads one line, line break included, onto the end of a `String`, and gives back how many bytes it read.
- **line break**: the character `\n`, which Enter sends at the end of a line.
- **end of input**: the signal that a stream has nothing more; `read_line` reads 0 bytes and `lines()` stops.
- **Ctrl+D**: the keys that end your input at the keyboard, pressed at the start of a line.
- **`printf`**: a command that prints exactly the text it is given, with `\n` for a line break.
- **pipe (`|`)**: connects one command's standard output to the next command's standard input.
- **redirect**: `<` or `>`, which points a program's standard input or output at a file.
- **`lines()`**: gives standard input one line at a time, without line breaks, until the end of input.
- **`io::Result`**: a short name for a `Result` whose error is an `io::Error`.
- **`io::Error`**: the error type for anything that goes wrong with input and output.
