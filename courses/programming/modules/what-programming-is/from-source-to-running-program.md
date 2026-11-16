---
id: from-source-to-running-program
title: From source code to a running program
summary: "Between `cargo run` and `Hello, world!`, a compiler translated your source code into machine code, a separate file the processor runs. Find that file, run it without Cargo, see that it does not change until you build again, compare the compiler with an interpreter, which runs source code line by line, and see why this course uses Rust."
minutes: 30
objectives:
  - Explain what a compiler does and what it produces
  - Build a program with `cargo build` and run the program it makes without Cargo
  - Say how an interpreter differs from a compiler, and when each finds a mistake
  - Give reasons this course uses Rust
sources:
  - title: The Rust Programming Language, Hello, World!, Compiling and Running Are Separate Steps
    url: https://doc.rust-lang.org/book/ch01-02-hello-world.html#compiling-and-running-are-separate-steps
  - title: The rustc book, What is rustc?
    url: https://doc.rust-lang.org/rustc/what-is-rustc.html
  - title: The Cargo Book, Build Cache
    url: https://doc.rust-lang.org/cargo/reference/build-cache.html
  - title: The Python Tutorial, Using the Python Interpreter
    url: https://docs.python.org/3/tutorial/interpreter.html
resources:
  - title: Compiler Explorer
    url: https://godbolt.org/
    kind: tool
    note: Type a Rust program on the left and see the machine code the compiler makes from it on the right, as you type.
  - title: Rust's home page
    url: https://www.rust-lang.org/
    kind: article
    note: The Rust project's own case for the language, and who uses it.
---

## What happens in between

In the last lesson you typed `cargo run`, and a moment later the screen said `Hello, world!`. In between, your three lines of Rust were translated into a language the computer's processor understands, written into a file of their own, and that file was run. This lesson looks at each of those steps, because knowing them explains most of the surprises a beginner meets: an old program that will not change, a mistake found before anything runs, a program that runs on a machine with no Rust on it.

## Source code and machine code

The first lesson of this module said that a processor understands only machine code: instructions written as numbers. You write source code, which is text for people. Something has to turn one into the other.

Look at both in the `hello` project. (If it is gone, make it again with `cargo new hello` and `cargo run` in `~/lab/what-programming-is`.)

```console runnable
$ cd ~/lab/what-programming-is/hello
$ ls -l src/main.rs target/debug/hello
-rw-r--r-- 1 learner learner      45 Nov 16 13:09 src/main.rs
-rwxr-xr-x 2 learner learner 4545336 Nov 16 13:09 target/debug/hello
```

`ls -l` lists files the long way, one per line, with more about each. The number before the date is the file's size in **bytes**, the unit computers measure stored information in; one byte holds one letter of plain text. The source code is 45 bytes: the 45 letters, spaces and line ends of `main.rs`. The program is about 4.5 million bytes, because it carries the parts of Rust's own code that printing a line needs, and notes for the debugger, not only your one instruction. Your sizes, dates and times will differ a little. The `x` letters at the start of the program's line mark it as **executable**: a file the operating system can run as a program.

The program is not text. Here are its first 16 bytes, each shown as a number from 0 to 255:

```console runnable
$ od -A n -t u1 -N 16 target/debug/hello
 127  69  76  70   2   1   1   0   0   0   0   0   0   0   0   0
```

`od` shows a file's bytes as numbers; you will not need it again, it is only for this look. The first four, 127, 69, 76 and 70, are a label that every Linux program starts with: 69, 76 and 70 are the codes for the letters E, L and F, the name of the format Linux programs are stored in. ([[how-computers-store-data]] explains how letters become numbers.) The machine code instructions come further into the file, and they are numbers like these too. A file of numbers like this, rather than text, is called a **binary** file, which is why Cargo called your project a binary package.

## The compiler

A **compiler** is a program that translates source code into machine code. It reads the whole program, checks it, and only if it finds nothing wrong writes the machine code into a new file. To **compile** is to do that translation. Rust's compiler is called **rustc**, and Cargo runs it for you; the `Compiling` line was Cargo saying so:

```console runnable
$ rustc --version
rustc 1.99.0 (b940084d7 2026-09-28)
```

That is Rust version 1.99.0, the one in your sandbox, with a code for the exact build of it and the date it was made.

`cargo run` does two jobs, building and then running, and each has a command of its own. `cargo build` builds without running:

```console runnable
$ cargo build
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
```

Nothing changed since your last `cargo run`, so there was nothing to compile, and no `Running` line: `cargo build` never runs the program. To run the program it built, type its path:

```console runnable
$ ./target/debug/hello
Hello, world!
```

No Cargo lines this time: only the program's own output, because only the program ran. The `./` at the start means "in this folder". The shell needs it to tell a program in a folder apart from a command such as `ls`.

## The program runs on its own

Once it is built, the program needs neither its source code nor Cargo nor the compiler. Copy it somewhere else and run it there:

```console runnable
$ cp target/debug/hello ~/lab/what-programming-is/hello-copy
$ cd ~/lab/what-programming-is
$ ./hello-copy
Hello, world!
$ rm hello-copy
```

This is how most programs reach the people who use them: they get the built program, not the source code, and they never need Rust. The program is built for one kind of processor and operating system, though. This one runs on Linux with the processor your sandbox has; for Windows or a Mac, it would be compiled again for them.

It also means the program and its source code are two separate files. Change the source code, and the program does not change until you build it again. Run the old program before that, and it does what the old source code said. The practice task at the end of this lesson shows you exactly that.

## A look at machine code

Here, only to look at, is what the compiler made from `println!("Hello, world!");`. The `objdump` command shows a program's machine code, and this is the part of its output for `main`, on a sandbox with an Intel or AMD processor (on an ARM processor, such as a recent Mac's, it looks different):

```text
0000000000014ac0 <hello::main>:
   14ac0:       50                      push   %rax
   14ac1:       48 8d 3d 88 03 ff ff    lea    -0xfc78(%rip),%rdi        # 4e50 <__rustc_debug_gdb_scripts_section__+0x30>
   14ac8:       be 0e 00 00 00          mov    $0xe,%esi
   14acd:       e8 3e ff ff ff          call   14a10 <<core::fmt::Arguments>::from_str>
   14ad2:       48 89 c7                mov    %rax,%rdi
   14ad5:       48 89 d6                mov    %rdx,%rsi
   14ad8:       ff 15 1a dd 03 00       call   *0x3dd1a(%rip)        # 527f8 <_DYNAMIC+0x240>
   14ade:       58                      pop    %rax
   14adf:       c3                      ret
```

The first column says where in the program each instruction is. The middle column is the machine code: the bytes the processor reads, written in hexadecimal, a way of writing numbers that [[how-computers-store-data]] teaches. Each row is one machine instruction, and the words on the right are the same instruction spelled out for people, with notes after the `#`. One line of Rust became nine instructions. On the third row, `0e` is the number 14: the length of `Hello, world!` and the line end after it, which the processor needs to know. Almost nobody writes programs this way today, and you never need to read it. It is here so that you have seen what the compiler does for you.

## Interpreters

Not every language is compiled. An **interpreter** is a program that reads source code and carries out each instruction as it reaches it, with no separate machine code file. Python is the best-known language that is usually run this way, and your sandbox has it. Your shell is an interpreter too: it carries out each command the moment you press Enter.

Here is the tea recipe from the first lesson in Python, with one mistake on purpose: `prnt` on line 3 instead of `print`. Press **Run** to write it to a file:

```sh runnable
cd ~/lab/what-programming-is
cat > tea.py <<'PY'
print("Fill the kettle with water.")
print("Switch the kettle on and wait until it boils.")
prnt("Put a tea bag in the cup.")
print("Pour the hot water into the cup.")
print("Wait three minutes, then take the tea bag out.")
PY
```

`cat > tea.py <<'PY'` writes the lines that follow it, up to the line `PY`, into the file `tea.py`: a way to write a whole file from the terminal in one go, which the course's Run buttons use often. Now run it with the Python interpreter:

```console runnable
$ python3 tea.py
Fill the kettle with water.
Switch the kettle on and wait until it boils.
Traceback (most recent call last):
  File "/home/learner/lab/what-programming-is/tea.py", line 3, in <module>
    prnt("Put a tea bag in the cup.")
    ^^^^
NameError: name 'prnt' is not defined. Did you mean: 'print'?
```

The first two lines ran and printed. Only when the interpreter reached line 3 did it find the mistake, and then it stopped, so lines 4 and 5 never ran. A mistake found while a program is running is a **run-time error**: the program is halfway through when it happens.

Now the same mistake in Rust. Press **Run** to make a project named `tea` and write the program into it:

```sh runnable
cd ~/lab/what-programming-is
cargo new tea
cd tea
cat > src/main.rs <<'RS'
fn main() {
    println!("Fill the kettle with water.");
    println!("Switch the kettle on and wait until it boils.");
    prnt!("Put a tea bag in the cup.");
    println!("Pour the hot water into the cup.");
    println!("Wait three minutes, then take the tea bag out.");
}
RS
```

```console runnable
$ cargo run
   Compiling tea v0.1.0 (/home/learner/lab/what-programming-is/tea)
error: cannot find macro `prnt` in this scope
  --> src/main.rs:4:5
   |
 4 |     prnt!("Put a tea bag in the cup.");
   |     ^^^^
   |
  ::: /home/learner/.rustup/toolchains/1.99.0-x86_64-unknown-linux-gnu/lib/rustlib/src/rust/library/std/src/macros.rs:86:1
   |
86 | macro_rules! print {
   | ------------------ similarly named macro `print` defined here
   |
help: a macro with a similar name exists
   |
 4 |     print!("Put a tea bag in the cup.");
   |       +

error: could not compile `tea` (bin "tea") due to 1 previous error
$ ls target/debug
build  deps  examples  incremental
```

Not one line of the recipe printed, not even the first two, which were fine. The compiler read the whole program first, found the mistake on line 4, and refused to make a program at all: there is no `tea` in `target/debug`. A mistake found by the compiler before the program runs is a **compile-time error**. The `:::` part points into Rust's own files, where the similar `print!` is defined, and its path differs from one machine to another; the last lesson of this module reads messages like this one piece by piece.

```figure what-programming-is-compiled-vs-interpreted
Rust's compiler turns the whole program into a file of its own before anything runs, while Python's interpreter runs each line as it reaches it and stops at the first mistake.
```

| | A compiler (Rust) | An interpreter (Python) |
| --- | --- | --- |
| When it reads the code | All of it, before anything runs | One instruction at a time, as it runs |
| What it makes | A program file you run separately | Nothing: it carries out the code itself |
| A mistake like `prnt` is found | Before the program runs, and nothing runs | When the program reaches it, after the lines before it ran |
| To run the program, you need | Only the built program | The source code and the interpreter |

Neither is better at everything. An interpreter lets you try a line and see what it does at once. A compiler finds many mistakes before anyone runs the program, and the programs it makes run fast, because the translation was done once, ahead of time.

## Why this course uses Rust

- **Its compiler checks a lot before anything runs.** Rust finds many mistakes at compile time that other languages find only at run time, or never, including whole kinds of mistakes that crash programs written in older languages such as C. Every one it finds is one you do not have to hunt for while the program is running.
- **Its messages teach.** You saw it above: the line, the column, a picture of the code with the mistake underlined, and a suggestion. When the suggestion is not quite right (here it offers `print!`, where the recipe meant `println!`), the message still shows you where to look.
- **Its programs are fast and stand alone.** A built Rust program is machine code that runs without Rust installed, as `hello-copy` did.
- **It makes your data visible.** Rust says what kind of value each thing is and where in memory it lives, which other languages hide. That makes it a good language to learn what a computer really does, and [[memory-and-ownership]] uses it for that.
- **It is used for real.** Parts of Firefox, Android, Windows and Linux itself are written in it.

The price of a strict compiler is that you will see a lot of errors at first. That is the compiler doing its job, early and in plain words, and the next lesson is about reading them.

## Check yourself

```quiz
id: compiler-does
question: What does a compiler do?
options:
  - text: It translates a whole program's source code into machine code, into a separate file, before the program runs
    correct: true
  - text: It reads the source code and carries out each instruction as it reaches it
    why: That is an interpreter. A compiler translates everything first and runs nothing itself.
  - text: It runs the program faster by skipping instructions it does not need
    why: It translates the program; it does not decide which of your instructions to carry out.
explain: Rust's compiler is rustc, and Cargo runs it for you when you build.
```

```quiz
id: python-stops-at-line-3
question: A Python file has a mistake on line 3 of 5. What happens when you run it with `python3`?
options:
  - text: Lines 1 and 2 run, then the interpreter stops with an error at line 3
    correct: true
  - text: Nothing runs, and the error is printed
    why: That is what Rust's compiler does. The interpreter carries out each line as it reaches it, so the first two run.
  - text: Lines 1, 2, 4 and 5 run, and line 3 is skipped
    why: An error stops the program where it happens. Lines 4 and 5 never run.
explain: A mistake an interpreter finds while running is a run-time error, found halfway through.
```

```quiz
id: rust-prints-nothing
question: "`src/main.rs` has five `println!` lines, and the fourth is misspelled `prnt!`. What does `cargo run` print?"
options:
  - text: The compiler's error, and none of the five lines
    correct: true
  - text: The first three lines, then the error
    why: The compiler checks the whole program before anything runs. With a mistake in it, no program is built, so nothing runs.
  - text: All the lines except the fourth
    why: A compiler never skips a line it cannot understand. It refuses to build the program at all.
explain: A compile-time error stops the program from being built, so not even the correct lines run.
```

```quiz
id: stale-program
question: "You change `println!(\"Hello, world!\");` to `println!(\"Hello, Ada!\");` in `src/main.rs` and save it. Then, without building, you run `./target/debug/hello`. What does it print?"
options:
  - text: "`Hello, world!`"
    correct: true
  - text: "`Hello, Ada!`"
    why: The program is a separate file, built from the source code as it was. It changes only when you build again.
  - text: An error, because the source code changed
    why: The program does not look at the source code when it runs. It does not know the source changed.
explain: "`cargo build`, or `cargo run`, builds a new program from the changed source code."
```

```quiz
id: needs-to-run
question: You give a friend the program `target/debug/hello`, built in your sandbox. What do they need to run it on a Linux machine like your sandbox?
options:
  - text: Only the program
    correct: true
  - text: The program and the source code
    why: The program is machine code. It never reads the source code it was made from.
  - text: The program, Cargo and the Rust compiler
    why: Those are needed to build it, not to run it. `hello-copy` ran with none of them.
explain: A compiled program stands on its own, on the kind of processor and operating system it was built for.
```

```command
id: build-only
question: You are in a project's folder. Type the command that builds the program without running it.
accept: [cargo build]
placeholder: cargo …
```

```command
id: run-built-program
question: You are in the `hello` project's folder, and it has been built. Type the command that runs the program Cargo built, without Cargo.
accept: [./target/debug/hello]
placeholder: ./…
```

## Practice

```task
id: rebuild-the-timetable
title: An out-of-date program
goal: |
  `~/lab/what-programming-is/timetable` prints the trains from platform 2. Someone built it, then changed the Leeds train from 09:40 to 09:55 in `src/main.rs`, but did not build it again.

  1. Run the program that is there, `./target/debug/timetable`, and see the old time, 09:40.
  2. Look at the source code with `cat src/main.rs`, and see the new one, 09:55.
  3. Build it again with `cargo build`, and run `./target/debug/timetable` once more.

  When you are done, `./target/debug/timetable` prints the 09:55 train.
hints:
  - "`cd ~/lab/what-programming-is/timetable` first."
  - "`cargo build` compiles the changed source code into a new `target/debug/timetable`."
folder: /home/learner/lab/what-programming-is/timetable
setup: |
  @include shared/source.sh
checks:
  - name: target/debug/timetable prints the new time, 09:55
    run: cd /home/learner/lab/what-programming-is/timetable 2>/dev/null && ./target/debug/timetable 2>&1
    expect: |-
      Trains from platform 2
      08:15 to York
      09:55 to Leeds
      11:05 to Hull
solution: |
  cd /home/learner/lab/what-programming-is/timetable
  ./target/debug/timetable
  cat src/main.rs
  cargo build
  ./target/debug/timetable
```

````mistakes
- **Running a program without `./`.** Without a path, the shell looks for a command with that name, such as `ls`, and finds none:

  ```console
  $ hello-copy
  zsh: command not found: hello-copy
  ```

  Type `./hello-copy`, with `./` for "in this folder".
- **Running it from the wrong folder.** `./target/debug/hello` is a relative path, so it works only inside the `hello` folder. From `~/lab/what-programming-is`, there is no `target` folder:

  ```console
  $ ./target/debug/hello
  zsh: no such file or directory: ./target/debug/hello
  ```

  `cd hello` first, or use `cargo run`, which finds the program for you.
- **Forgetting to build after a change.** The timetable task shows it: the program says 09:40 while the source code says 09:55. If a program ignores your change, check that you saved the file and built it again. `cargo run` always builds first, which is why the course uses it.
- **Expecting the correct lines of a Rust program to run.** One compile-time error, anywhere in the program, means no program at all, so not even the lines before it print. Fix the error, and the whole program builds.
````

## Words from this lesson

- **byte**: the unit of stored information; one byte holds one letter of plain text, or a number from 0 to 255.
- **executable**: a file the operating system can run as a program.
- **binary file**: a file of numbers, such as a program, rather than text.
- **compiler**: a program that translates source code into machine code, into a file of its own, before anything runs.
- **compile**: to translate source code into machine code.
- **rustc**: Rust's compiler, which Cargo runs for you.
- **`cargo build`**: builds the program without running it.
- **interpreter**: a program that carries out source code one instruction at a time as it reaches it, with no separate program file.
- **run-time error**: a mistake found while the program is running.
- **compile-time error**: a mistake the compiler finds before the program runs, so that no program is built.
