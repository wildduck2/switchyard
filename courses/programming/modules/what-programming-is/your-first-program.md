---
id: your-first-program
title: Your first program
summary: Make a Rust project with Cargo, look at every file it makes and what each is for, read the program in `src/main.rs` line by line, and run it. Then make a second project of your own and change its description.
minutes: 30
objectives:
  - Make a project with `cargo new` and run it with `cargo run`
  - Say what `Cargo.toml`, `src/main.rs`, `.gitignore`, `Cargo.lock` and `target` are for
  - Read each line of the "Hello, world!" program and say what it does
  - Read each line Cargo prints when it builds and runs a program
sources:
  - title: The Rust Programming Language, Hello, World!
    url: https://doc.rust-lang.org/book/ch01-02-hello-world.html
  - title: The Rust Programming Language, Hello, Cargo!
    url: https://doc.rust-lang.org/book/ch01-03-hello-cargo.html
  - title: The Cargo Book, Package Layout
    url: https://doc.rust-lang.org/cargo/guide/project-layout.html
resources:
  - title: Macro std::println
    url: https://doc.rust-lang.org/std/macro.println.html
    kind: reference
    note: The official page for `println!`, with more ways to use it than this module needs.
  - title: cargo new
    url: https://doc.rust-lang.org/cargo/commands/cargo-new.html
    kind: reference
    note: Everything `cargo new` can do, for when you want a project made differently.
  - title: About Version Control
    url: https://git-scm.com/book/en/v2/Getting-Started-About-Version-Control
    kind: book
    note: The first pages of the Git book, on why programmers keep every version of their files.
---

## A project for your program

Time to make a program of your own. In Rust, a program lives in a **project**: a folder that holds the program's code and everything needed to build it. You do not make that folder by hand. A tool called **Cargo**, which comes with Rust, makes it for you, builds the program, and runs it. Cargo calls a project a **package**, and you will see both words.

## Make it

In the terminal, go to this module's folder and ask Cargo for a new project named `hello`:

```console runnable
$ cd ~/lab/what-programming-is
$ cargo new hello
    Creating binary (application) `hello` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
```

`cargo` is the command, and `new` tells it what to do: make a new project. `hello` is the project's name, and the name of the folder Cargo makes. The first line it prints says it made a **binary** package, also called an **application**: a program you can run. (The fourth lesson of this module explains the word binary.) The second line points to a web page about one of the files; you do not need it now.

## What is in it

```console runnable
$ cd hello
$ ls
Cargo.toml  src
$ ls -a
.  ..  .git  .gitignore  Cargo.toml  src
```

`ls` shows two things, but `ls -a` shows more. The `-a` option asks for all names, including **hidden files**: files and folders whose names start with a dot, which `ls` leaves out unless asked. `.` and `..` are always there: this folder and the one above it, as in the last lesson. That leaves four things Cargo made:

```text
hello/
├── Cargo.toml       the project's description: its name, version and Rust edition
├── src/             the source code
│   └── main.rs      the program
├── .gitignore       the list of files Git should not keep
└── .git/            Git's own folder, for the project's history
```

### `Cargo.toml`, the description

```console runnable
$ cat Cargo.toml
[package]
name = "hello"
version = "0.1.0"
edition = "2024"

[dependencies]
```

`Cargo.toml` tells Cargo about the project. It is written in **TOML**, a simple file format of `name = value` lines grouped under headings in square brackets:

- `[package]` starts the section about this project.
- `name = "hello"` is the project's name, which is also the name of the program Cargo builds.
- `version = "0.1.0"` is its **version**, a number you raise when you change the program, so that people can tell one release from the next.
- `edition = "2024"` says which **edition** of Rust's rules the code follows. Rust gets a new edition every few years, and each project says which one it was written for.
- `[dependencies]` is where you would list other people's code that the program uses. It is empty: this program uses none. [[organizing-code]] adds one.

### `src/main.rs`, the program

`src` holds the project's source code, and `main.rs` is the file where the program starts. The `.rs` at the end of the name is its **file extension**, the part of a file's name after the last dot, which says what kind of file it is: `.rs` means Rust source code, as `.txt` means plain text.

```console runnable
$ cat src/main.rs
fn main() {
    println!("Hello, world!");
}
```

Cargo already wrote a whole program, three lines long. Here is each part:

- `fn main()` starts a **function** named `main`. A function is a named group of instructions; `fn` is short for function. Every Rust program starts running at the function named `main`. The empty brackets `()` are where a function lists what it needs to be given, and `main` needs nothing. [[functions]] teaches you to write your own.
- `{` and the `}` on the last line wrap the function's **body**, the instructions that run when the function runs. Here there is one.
- `println!` is the instruction "print a line": it shows some text on the screen, then moves on to a new line. The `!` says it is a **macro**, a kind of instruction in Rust that writes some code for you behind the scenes. For now, remember that `println!` always has its `!`.
- `("Hello, world!")`: the brackets hold what to print. The double quotes mark where the text starts and ends; they are not printed themselves.
- `;`, the semicolon, ends the instruction, as a full stop ends a sentence.
- The four spaces before `println!` are **indentation**. Rust does not need them, but they show people at a glance which lines are inside the body. The editor adds them for you.

### `.gitignore` and `.git`

**Git** is a **version control** tool: it keeps every saved version of a project's files, so that you can go back to an earlier one, see exactly what changed, and work on the same code with other people. Almost every programmer uses it, and Cargo makes each new project ready for it: `.git` is the folder where Git will keep the history, and `.gitignore` lists what Git should leave out:

```console runnable
$ cat .gitignore
/target
```

`/target` is the folder Cargo builds the program into, which appears the first time you run it. Git does not need to keep it, as Cargo can always build it again. This course does not use Git; [the Git course](#/learn/git-and-ci) in this catalog teaches it, and is worth taking once you are writing programs you want to keep.

## Run it

```console runnable
$ cargo run
   Compiling hello v0.1.0 (/home/learner/lab/what-programming-is/hello)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/hello`
Hello, world!
```

Cargo did two jobs, and reported on each:

- `Compiling hello v0.1.0 (...)`: it turned the source code into a program the computer can run, which is called **building** the program. It names the project and its version, from `Cargo.toml`, and the folder it is in.
- `Finished ... in 0.04s`: the build is done, and took 0.04 seconds. Your number will differ. `dev` means it was built for development: built fast, rather than made to run as fast as possible.
- `Running target/debug/hello`: Cargo started the program it built, which is the file `hello` in the folder `target/debug`.
- `Hello, world!` is the only line the program printed. Everything above it came from Cargo.

The project has two new things now:

```console runnable
$ ls
Cargo.lock  Cargo.toml  src  target
$ ls target/debug
build  deps  examples  hello  hello.d  incremental
```

`target` holds what Cargo built, and the program is `target/debug/hello`. The other files in there are Cargo's notes to itself, which make the next build faster. `Cargo.lock` is Cargo's record of the exact versions of other people's code the project was built with. With no dependencies it has almost nothing in it, and you never edit it: Cargo writes it.

Run it again:

```console runnable
$ cargo run
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.00s
     Running `target/debug/hello`
Hello, world!
```

No `Compiling` line this time. Nothing in the source code changed, so Cargo ran the program it had already built. Change `src/main.rs`, and the next `cargo run` builds again first; the last lesson of this module does exactly that.

## Your project in the editor

Press **Open in the editor** on the first task below. VS Code opens on the `hello` folder, and the Explorer lists `src`, `target`, `.gitignore`, `Cargo.lock` and `Cargo.toml`. Click `src`, then `main.rs`. The code is in colors: the editor gives each kind of word its own, which is called **syntax highlighting**, so that the text in quotes stands out from the instructions around it. VS Code's Rust helper, rust-analyzer, also puts a small `Run | Debug` above `fn main()`. Clicking **Run** there does the same as typing `cargo run`, in the editor's terminal panel.

## Check yourself

```quiz
id: which-file-is-the-program
question: In a project made with `cargo new`, which file holds the program's code?
options:
  - text: "`src/main.rs`"
    correct: true
  - text: "`Cargo.toml`"
    why: "`Cargo.toml` describes the project: its name, version and edition. The code is in `src`."
  - text: "`target/debug/hello`"
    why: That is the program Cargo built from the code, not the code itself.
explain: "`src` holds the source code, and `main.rs` is where the program starts."
```

```quiz
id: cargo-toml-for
question: What is `Cargo.toml` for?
options:
  - text: It tells Cargo about the project, such as its name, version and edition
    correct: true
  - text: It holds the program's instructions
    why: The instructions are in `src/main.rs`. `Cargo.toml` is about the project, not its code.
  - text: It lists the files Git should not keep
    why: That is `.gitignore`.
explain: "Cargo reads it every time it builds. The name in it becomes the program's name, and the version shows in the `Compiling` line."
```

```quiz
id: no-compiling-line
question: You ran `cargo run` twice in a row without changing anything. Why did the second run print no `Compiling` line?
options:
  - text: Nothing had changed, so Cargo ran the program it had already built
    correct: true
  - text: The second run failed
    why: It printed `Finished` and ran the program, which printed `Hello, world!` again.
  - text: Cargo only compiles a project once, ever
    why: It builds again whenever the source code changes.
explain: Cargo rebuilds only when something changed since the last build, which saves time.
```

````quiz
id: predict-blank-line
question: |
  What does this program print?

  ```rust
  fn main() {
      println!("Shopping list:");
      println!();
      println!("milk");
      println!("bread");
  }
  ```
shuffle: false
options:
  - text: "`Shopping list:`, an empty line, `milk`, `bread`"
    correct: true
  - text: "`Shopping list:`, `milk`, `bread`"
    why: "`println!()` with nothing in its brackets still prints a line, an empty one."
  - text: "`Shopping list:`, `()`, `milk`, `bread`"
    why: The brackets are not printed. They hold what to print, and here they hold nothing.
explain: "Each `println!` prints one line and ends it, even when it has no text to print."
````

```command
id: new-recipes
question: You are in `~/lab/what-programming-is`. Type the command that makes a new Cargo project named `recipes`.
accept: [cargo new recipes]
placeholder: cargo …
```

```command
id: run-project
question: You are in a project's folder. Type the command that builds the program and runs it.
accept: [cargo run]
placeholder: cargo …
```

## Practice

```task
id: first-project
title: Your first project
goal: |
  In `~/lab/what-programming-is`, make a Cargo project named `hello`, and run it with Cargo. If you followed the lesson, it is done already: press **Check my work**.
hints:
  - "`cd ~/lab/what-programming-is` first, then `cargo new hello`."
  - "`cargo run` runs only inside the project's folder: `cd hello` first."
folder: /home/learner/lab/what-programming-is/hello
setup: |
  @include shared/first.sh
checks:
  - name: ~/lab/what-programming-is/hello is a project named hello
    run: sed -n 's/^name = "\(.*\)"$/\1/p' /home/learner/lab/what-programming-is/hello/Cargo.toml 2>&1
    expect: hello
  - name: You ran it, so Cargo built target/debug/hello
    run: test -x /home/learner/lab/what-programming-is/hello/target/debug/hello && echo built || echo "not built yet"
    expect: built
  - name: The program you built prints Hello, world!
    run: /home/learner/lab/what-programming-is/hello/target/debug/hello 2>&1
    expect: Hello, world!
solution: |
  cd /home/learner/lab/what-programming-is
  cargo new hello
  cd hello
  cargo run
```

```task
id: shopping-list-project
title: A project with a two-word name
goal: |
  Make a second project in `~/lab/what-programming-is`, for a shopping list program, named `shopping_list`: two words joined by an underscore. Run it: like every new project, it prints `Hello, world!`.
hints:
  - "A name cannot have a space in it: `cargo new shopping list` is an error. Join the words with `_`."
  - "Go back to `~/lab/what-programming-is` first, or the project ends up inside `hello`."
folder: /home/learner/lab/what-programming-is/shopping_list
setup: |
  @include shared/first.sh
checks:
  - name: ~/lab/what-programming-is/shopping_list is a project named shopping_list
    run: sed -n 's/^name = "\(.*\)"$/\1/p' /home/learner/lab/what-programming-is/shopping_list/Cargo.toml 2>&1
    expect: shopping_list
  - name: You ran it, so Cargo built target/debug/shopping_list
    run: test -x /home/learner/lab/what-programming-is/shopping_list/target/debug/shopping_list && echo built || echo "not built yet"
    expect: built
  - name: The program you built prints Hello, world!
    run: /home/learner/lab/what-programming-is/shopping_list/target/debug/shopping_list 2>&1
    expect: Hello, world!
solution: |
  cd /home/learner/lab/what-programming-is
  cargo new shopping_list
  cd shopping_list
  cargo run
```

```task
id: version-one
title: Version 1.0.0
goal: |
  The shopping list program from the task above is ready for its first real release. In the editor, change its version in `shopping_list/Cargo.toml` from `0.1.0` to `1.0.0`, save, and run it with `cargo run`. Cargo's first line then says `Compiling shopping_list v1.0.0`. If you skipped that task, **Prepare the sandbox for this task** makes the project for you.
hints:
  - "Press **Open in the editor** and click `Cargo.toml` in the Explorer."
  - "Change only the numbers between the quotes, and keep the quotes: `version = \"1.0.0\"`."
folder: /home/learner/lab/what-programming-is/shopping_list
setup: |
  @include shared/version.sh
checks:
  - name: Cargo.toml gives the version 1.0.0
    run: sed -n 's/^version = "\(.*\)"$/\1/p' /home/learner/lab/what-programming-is/shopping_list/Cargo.toml 2>&1
    expect: 1.0.0
  - name: It still builds and prints Hello, world!
    run: sy-run /home/learner/lab/what-programming-is/shopping_list
    expect: Hello, world!
solution: |
  cd /home/learner/lab/what-programming-is/shopping_list
  cat > Cargo.toml <<'TOML'
  [package]
  name = "shopping_list"
  version = "1.0.0"
  edition = "2024"

  [dependencies]
  TOML
  cargo run
```

````mistakes
- **`cargo run` outside a project.** Cargo looks for `Cargo.toml` in the folder you are in, and in the folders above it. In `~/lab/what-programming-is` there is none:

  ```console
  $ cargo run
  error: could not find `Cargo.toml` in `/home/learner/lab/what-programming-is` or any parent directory
  ```

  `cd` into the project's folder first: `cd hello`.
- **A project that is already there.** Cargo never overwrites a folder. It prints its `Creating` line, then refuses:

  ```console
  $ cargo new hello
      Creating binary (application) `hello` package
  error: destination `/home/learner/lab/what-programming-is/hello` already exists

  Use `cargo init` to initialize the directory
  ```

  Your project is safe. Pick another name, or use the project you have.
- **A space in the name.** The shell splits the line at the space, so Cargo gets two names where it expects one:

  ```console
  $ cargo new shopping list
  error: unexpected argument 'list' found

  Usage: cargo new [OPTIONS] <PATH>

  For more information, try '--help'.
  ```

- **Capital letters in the name.** Cargo makes the project but warns, and suggests a better name:

  ```console
  $ cargo new Shopping
      Creating binary (application) `Shopping` package
  warning: package name `Shopping` is not snake_case or kebab-case which is recommended for package names, consider `shopping`
  note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
  ```

  Rust's custom is **snake_case**: lower-case words joined by underscores, such as `shopping_list`. (kebab-case joins them with dashes instead.) Delete the folder with `rm -r Shopping` and make it again with a lower-case name.
- **Reading Cargo's lines as the program's.** `Compiling`, `Finished` and `Running` are Cargo talking. The program's own output starts on the line after `Running`.
````

## Words from this lesson

- **project**, or **package**: a folder with a program's code and everything needed to build it.
- **Cargo**: Rust's tool for making, building and running projects.
- **binary**, or **application**: a program you can run.
- **hidden file**: a file or folder whose name starts with a dot; `ls -a` shows them.
- **TOML**: the file format of `Cargo.toml`, made of `name = value` lines under headings.
- **version**: a number that tells one release of a program from the next.
- **edition**: the set of Rust's rules a project follows, such as 2024.
- **file extension**: the end of a file's name after the last dot, such as `.rs` for Rust code.
- **function**: a named group of instructions; every Rust program starts at the one named `main`.
- **body**: the instructions inside a function's curly brackets.
- **macro**: a kind of instruction whose name ends in `!`, such as `println!`.
- **`println!`**: prints a line of text, then moves on to a new line.
- **indentation**: the spaces at the start of a line, which show what is inside what.
- **Git**: the most used version control tool.
- **version control**: keeping every saved version of a project's files.
- **build**: to turn a project's source code into a program the computer can run.
- **syntax highlighting**: the editor's colors for each kind of word in code.
- **snake_case**: lower-case words joined by underscores, Rust's custom for names.
