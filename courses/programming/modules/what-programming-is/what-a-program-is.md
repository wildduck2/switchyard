---
id: what-a-program-is
title: What a program is
summary: A program is a list of exact instructions that a computer carries out one at a time, in order. Follow a recipe the way a computer would, see a first program and what it prints, watch its state change step by step, and meet algorithms and why some take far fewer steps than others.
minutes: 20
objectives:
  - Describe a program as exact instructions a computer follows one at a time, in order
  - Say what the state of a program is, and how each step can change it
  - Say what an algorithm is, and why two correct algorithms can take very different numbers of steps
sources:
  - title: The Rust Programming Language, Introduction
    url: https://doc.rust-lang.org/book/ch00-00-introduction.html
  - title: How to Design Programs, Preface
    url: https://htdp.org/2023-8-14/Book/part_preface.html
  - title: Wikipedia, Algorithm
    url: https://en.wikipedia.org/wiki/Algorithm
resources:
  - title: CS50x 2024, Lecture 0
    url: https://cs50.harvard.edu/x/2024/weeks/0/
    kind: video
    note: Harvard's first lecture finds a name in a phone book one page at a time, then by tearing it in half, the two algorithms of this lesson.
  - title: Rust by Example, Hello World
    url: https://doc.rust-lang.org/rust-by-example/hello.html
    kind: guide
    note: The smallest Rust program, the one you build yourself in this module's third lesson.
---

## A computer follows instructions

You have followed instructions all your life: a recipe, directions to a friend's house, the leaflet that comes with a flat-pack bookshelf. A computer does only that. It follows instructions very fast and never gets bored, but it has no common sense at all: it does exactly what it is told, never what you meant. Programming is the skill of writing instructions so exact that something with no common sense can follow them, and this lesson is about what those instructions look like.

## A program is a list of exact instructions

A **program** is a list of instructions for a computer. Each **instruction** is one small, exact step, such as "show this line of text" or "add these two numbers". When the computer **runs** a program, which means carries it out, it does the first instruction, then the next, then the next, one at a time and in order, until there are none left.

Here is making a cup of tea, written the way you would say it to a friend:

```text
Make me a cup of tea, please.
```

A friend knows what that means. A computer would need every step spelled out:

```text
1. Fill the kettle with water.
2. Switch the kettle on and wait until it boils.
3. Put a tea bag in the cup.
4. Pour the hot water into the cup.
5. Wait three minutes, then take the tea bag out.
```

Even this list leaves out things a person fills in without thinking: how much water, which cup, where the tea bags are. A person guesses. A computer cannot guess, so the instructions in a program say everything, with no room for two meanings. That is why programs are written in a **programming language**: a language with strict rules, where every instruction means exactly one thing.

## A first look at a program

Here is the tea list as a program in **Rust**, the programming language this course uses. You do not need to understand the code yet: the third lesson of this module takes it apart piece by piece. Look only at its shape:

```rust
fn main() {
    println!("Fill the kettle with water.");
    println!("Switch the kettle on and wait until it boils.");
    println!("Put a tea bag in the cup.");
    println!("Pour the hot water into the cup.");
    println!("Wait three minutes, then take the tea bag out.");
}
```

Each line that starts with `println!` is one instruction: "print this line of text", where **print** means show it on the screen. The text to show is between the double quotes. The first line, `fn main() {`, and the last, `}`, wrap the instructions up and mark where the program starts and ends.

This is what running it looks like:

```console
$ cargo run
   Compiling tea v0.1.0 (/home/learner/lab/what-programming-is/tea)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.03s
     Running `target/debug/tea`
Fill the kettle with water.
Switch the kettle on and wait until it boils.
Put a tea bag in the cup.
Pour the hot water into the cup.
Wait three minutes, then take the tea bag out.
```

`cargo run` is the **command** that runs it: a line you type to tell the computer what to do. From the third lesson on, you type commands like it yourself. The three lines after it, `Compiling`, `Finished` and `Running`, are the tool reporting on its own work, and the third lesson explains them. The last five lines are the program's **output**: what it printed. They come out in the same order as the five instructions, because the computer did the instructions in that order.

## The order is the program's

The computer never changes the order to make more sense. Swap two lines, so that the water is poured before the kettle is on, and it does them in the new order:

```rust
fn main() {
    println!("Fill the kettle with water.");
    println!("Pour the hot water into the cup.");
    println!("Switch the kettle on and wait until it boils.");
    println!("Put a tea bag in the cup.");
    println!("Wait three minutes, then take the tea bag out.");
}
```

```console
$ cargo run -q
Fill the kettle with water.
Pour the hot water into the cup.
Switch the kettle on and wait until it boils.
Put a tea bag in the cup.
Wait three minutes, then take the tea bag out.
```

The `-q` asks for quiet: only the program's output, without the three lines of the tool's report.

Nothing complained. As far as the computer can tell, nothing is wrong: every line is a correct instruction, and it did them all. Only you know that water poured before the kettle is on makes cold tea. A program that runs is not the same as a program that is right, and making sure it is right is your job. [[testing]] is a whole module on how.

The order in which the computer goes through a program's instructions is called its **flow of control**. In the tea program it is the simplest there is: straight down, top to bottom, each instruction once. Real programs also make choices ("if the cup is full, stop pouring"), which [[decisions]] teaches, and repeat steps ("stir until the sugar is gone"), which [[repetition]] teaches. Both change which instructions run and how many times, but the computer still does one instruction at a time.

## State: what is true right now

As the tea instructions run, things change: the kettle fills, then boils, then empties into the cup. The **state** of a program is everything it is keeping track of at one moment, and each instruction can change it. A table with one row for each step shows the state as it changes:

| After step | The kettle | The cup |
| --- | --- | --- |
| (before step 1) | empty | empty |
| 1. Fill the kettle | full of cold water | empty |
| 2. Switch it on and wait | full of boiling water | empty |
| 3. Put a tea bag in | full of boiling water | a tea bag |
| 4. Pour the water | empty | a tea bag in hot water |
| 5. Wait, take the bag out | empty | tea |

Step 3 changed the cup and left the kettle alone; step 4 changed both. Each instruction starts from the state the one before it left, which is why the order matters so much. A program keeps its state in the computer's **memory**, the part of the computer that holds information while it works, and [[variables-and-state]] shows how. **Tracing** a program, which means following it step by step with a table like this one, is the most useful skill a beginner can build, and the course asks you to do it often.

## Algorithms

An **algorithm** is a list of steps that solves a problem and always comes to an end. The tea list is an algorithm for making tea. A program is an algorithm written in a programming language, so that a computer can run it.

There is usually more than one algorithm for a problem, and some take far fewer steps than others. Say you have a list of 1,000 names in alphabetical order, as in a phone book, and you want to find "Okafor".

- **Algorithm A**: look at the first name. If it is not "Okafor", look at the next one. Keep going until you find it.
- **Algorithm B**: look at the name in the middle of the list. If it is "Okafor", stop. If "Okafor" comes before it in the alphabet, throw away the middle name and every name after it; if after, throw away the middle name and every name before it. Do the same with the names that are left.

```figure what-programming-is-two-searches
With Okafor seventh of ten names in order, A looks at seven names to reach it, while B finds it in four looks by throwing away half of what is left each time.
```

Both always find the name. But each look in A rules out one name, and each look in B rules out half of the names that are left. In the worst case, when the name is the last one each algorithm gets to:

| Names in the list | Looks for A | Looks for B |
| --- | --- | --- |
| 10 | 10 | 4 |
| 1,000 | 1,000 | 10 |
| 1,000,000 | 1,000,000 | 20 |

How the work an algorithm does grows as its problem gets bigger is called its **efficiency**. Twice as many names means twice as many looks for A, and only one more for B. A computer can look at millions of names a second, so for one search the difference may not show. It shows on bigger lists, and in programs that search many times. [[searching-and-sorting]] writes both algorithms as programs, and [[efficiency]] counts their steps properly.

## Languages, and why this course uses Rust

The part of a computer that carries out instructions is its **processor**, and it understands only **machine code**: instructions written as numbers, which are hard for people to read or write. People write programs in a programming language instead, as text called **source code**, and a tool turns the source code into machine code. The fourth lesson of this module shows how.

There are hundreds of programming languages, such as Python, JavaScript, Java and C. They differ in their words and rules, but the ideas in this course are the same in all of them: instructions run in order, state changes as they run, choices and repetition change the flow of control, and algorithms solve problems in more or fewer steps. Learn them once, and they carry over to every language you meet.

This course writes those ideas in Rust. Rust is strict: before it lets a program run, it checks it carefully, and when something is wrong, it says what and where in plain sentences. For someone learning, that is a teacher who reads every line you write.

## Check yourself

```quiz
id: what-running-means
question: What does a computer do when it runs a program?
options:
  - text: It carries out the instructions one at a time, in order
    correct: true
  - text: It works out what you meant and does that
    why: A computer has no common sense. It does exactly what the instructions say, even when that makes no sense.
  - text: It carries out all the instructions at the same moment
    why: It does one instruction, then the next. The order of the instructions is the order things happen.
explain: That is why the order of a program's lines matters, and why each instruction has to be exact.
```

```quiz
id: exact-instructions
question: "A recipe says \"Add a little salt.\" Why could that not be an instruction in a program as it stands?"
options:
  - text: It is not exact. A computer cannot decide how much "a little" is.
    correct: true
  - text: Computers cannot work with food
    why: The problem is not the salt. Any instruction that leaves something to guess has the same problem.
  - text: It is too short to be an instruction
    why: Short instructions are fine, as long as they mean exactly one thing. "Add 2 grams of salt" is short and exact.
explain: A person fills in what an instruction leaves out. A computer cannot, so every instruction in a program says everything.
```

````quiz
id: predict-shoes
question: |
  What does this program print?

  ```rust
  fn main() {
      println!("Tie the laces.");
      println!("Put on your socks.");
      println!("Put on your shoes.");
  }
  ```
shuffle: false
options:
  - text: "`Tie the laces.`, then `Put on your socks.`, then `Put on your shoes.`"
    correct: true
  - text: "`Put on your socks.`, then `Put on your shoes.`, then `Tie the laces.`"
    why: That is the sensible order, but the computer does not know about shoes. It prints the lines in the order the program has them.
  - text: Nothing, because the steps are in the wrong order
    why: Every line is a correct instruction, so the program runs. Only a person can tell that the order makes no sense.
explain: The program runs its instructions top to bottom, so it prints the laces line first.
````

```quiz
id: tea-state
question: In the tea table, what is the state after step 3, "Put a tea bag in the cup"?
options:
  - text: The kettle is full of boiling water, and the cup has a tea bag in it
    correct: true
  - text: The kettle is empty, and the cup has a tea bag in hot water
    why: That is after step 4, which pours the water. Step 3 changes only the cup.
  - text: The kettle is full of cold water, and the cup is empty
    why: That is after step 1. Step 2 boiled the water, and step 3 put the tea bag in.
explain: Each step starts from the state the step before it left and changes only what it is about.
```

```quiz
id: halving-steps
question: A list of 1,000 names is in alphabetical order. With algorithm B, which looks at the middle and throws away half each time, how many names do you look at, at most?
options:
  - text: "10"
    correct: true
  - text: "500"
    why: That is how many names are left after the first look. Each look after it halves what is left again.
  - text: "1,000"
    why: That is algorithm A, which looks at the names one by one.
explain: "1,000 halves to 500, 250, 125 and so on, and after at most 10 looks there is nothing left to look at. A million names take at most 20."
```

```quiz
id: runs-is-not-right
question: The tea program with two lines swapped printed its steps in the wrong order. What did the computer say about the mistake?
options:
  - text: Nothing. Every line was a correct instruction, so it ran them all in the order given.
    correct: true
  - text: It printed a warning that the steps were in a strange order
    why: The computer does not know what tea is, so it cannot tell that the order is wrong.
  - text: It put the steps back in the right order and ran them
    why: A computer never reorders a program's instructions to make them make sense.
explain: A program that runs is not always a program that is right. Checking that it does what you meant is the programmer's job.
```

````mistakes
- **Expecting the computer to know what you meant.** It never fills in a gap, even a tiny one. Leave out one character, the `!` after `println` in the fourth line of the tea program, and Rust refuses to run any of it:

  ```console
  $ cargo run
     Compiling tea v0.1.0 (/home/learner/lab/what-programming-is/tea)
  error[E0423]: cannot find function `println` in this scope
   --> src/main.rs:4:5
    |
  4 |     println("Put a tea bag in the cup.");
    |     ^^^^^^^ not found in this scope
    |
    = note: a macro named `println` exists in another namespace
  help: use `!` to invoke the macro
    |
  4 |     println!("Put a tea bag in the cup.");
    |            +

  For more information about this error, try `rustc --explain E0423`.
  error: could not compile `tea` (bin "tea") due to 1 previous error
  ```

  It even points at the line, `src/main.rs:4:5`, and shows the `!` it thinks is missing, with a `+` under it. But it does not add it for you: the program has to say exactly what it means. Words in the message such as "macro" come later in this module, and its last lesson reads messages like this one line by line.
- **Thinking that a program that runs is right.** The tea program with two lines swapped ran without a word. The computer checks that each instruction is one it can carry out, not that the instructions do what you wanted.
- **Leaving out a step because it is obvious.** "Wait until it boils" is obvious to you, so it is easy to forget to write it. Without it, the program pours cold water. When a program does something odd, look for the step you thought went without saying.
````

## Words from this lesson

- **program**: a list of exact instructions for a computer.
- **instruction**: one small, exact step in a program, such as "print this line".
- **run**: to carry out a program's instructions, one at a time, in order.
- **print**: to show text on the screen.
- **output**: what a program prints while it runs.
- **command**: a line you type to tell the computer what to do.
- **flow of control**: the order in which a program's instructions run.
- **state**: everything a program is keeping track of at one moment; each instruction can change it.
- **memory**: the part of a computer that holds information while it works.
- **tracing**: following a program step by step, writing down its state after each one.
- **algorithm**: a list of steps that solves a problem and always comes to an end.
- **efficiency**: how the work an algorithm does grows as its problem gets bigger.
- **processor**: the part of a computer that carries out instructions.
- **machine code**: instructions written as numbers, the only kind a processor understands.
- **programming language**: a language with strict rules for writing programs, where every instruction means one thing.
- **source code**: a program as people write it, as text in a programming language.
- **Rust**: the programming language this course uses.
