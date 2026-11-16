---
id: the-debugger
title: Stepping through code in a debugger
summary: "A debugger runs your program for you and can pause it at any line, so you can look at every variable and then go on one line at a time. This lesson uses rust-gdb in the terminal on a thermometer program with a bug, then does the same in the editor."
minutes: 40
objectives:
  - Say what a debugger, a breakpoint and a step are
  - Pause a program at a line or in a function with rust-gdb, and read its variables with print and info locals
  - Step over and into calls, run to the end of a function, and stop only when a condition holds
  - Do the same in VS Code, with a breakpoint set by a click beside a line number
sources:
  - title: "Debugging with GDB: Rust"
    url: https://sourceware.org/gdb/current/onlinedocs/gdb.html/Rust.html
  - title: "Debugging with GDB: Continuing and Stepping"
    url: https://sourceware.org/gdb/current/onlinedocs/gdb.html/Continuing-and-Stepping.html
  - title: "Debugging with GDB: Break Conditions"
    url: https://sourceware.org/gdb/current/onlinedocs/gdb.html/Conditions.html
  - title: Debug code with Visual Studio Code
    url: https://code.visualstudio.com/docs/debugtest/debugging
resources:
  - title: "Debugging with GDB: Command Files"
    url: https://sourceware.org/gdb/current/onlinedocs/gdb.html/Command-Files.html
    kind: reference
    note: "How gdb reads commands from a file, as `-x` does in this lesson."
  - title: CodeLLDB user's manual
    url: https://github.com/vadimcn/codelldb/blob/master/MANUAL.md
    kind: reference
    note: The debugger extension in the sandbox's VS Code, and everything its Debug button can do.
  - title: Rust in Visual Studio Code
    url: https://code.visualstudio.com/docs/languages/rust
    kind: guide
    note: rust-analyzer in VS Code, with a section on debugging a Rust program.
---

## Pausing a running program

Prints show you the values you thought to ask for, at the lines where you put them. When you do not know where to look, it is quicker to stop the program and look at everything. A **debugger** is a program that runs your program for you and can pause it at any line. While it is paused, you can read every variable it has, then let it run one line further and look again.

The sandbox has two ways to do this: **rust-gdb** in the terminal, which is the GNU debugger, gdb, set up to show Rust's values, and the editor's Debug button. This lesson starts with the terminal, because there you see every step written out.

## The program

A thermometer takes a reading every hour, and the program reports the lowest and highest of the day. A made-up formula in `reading` gives each hour's temperature, somewhere from 8 to 18 degrees. The program says the lowest was 0, which none of them was:

```rust
// the temperature the thermometer read at each hour of the day
fn reading(hour: u32) -> u32 {
    8 + hour * 7 % 11
}

fn main() {
    let mut lowest = 0;
    let mut highest = 0;
    for hour in 0..24 {
        let temp = reading(hour);
        if temp < lowest {
            lowest = temp;
        }
        if temp > highest {
            highest = temp;
        }
    }
    println!("lowest: {}", lowest);
    println!("highest: {}", highest);
}
```

It is in `~/lab/errors-and-debugging/thermo`. Press **Prepare the sandbox for this task** on the first task at the end of this lesson to make it, then come back and follow along:

```console runnable
$ cd ~/lab/errors-and-debugging/thermo
$ cargo run
   Compiling thermo v0.1.0 (/home/learner/lab/errors-and-debugging/thermo)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/thermo`
lowest: 0
highest: 18
```

`[unoptimized + debuginfo]` in Cargo's `Finished` line matters here. **Debug info** is extra information the compiler puts in the program it builds: which machine instruction came from which line of `main.rs`, and where each variable is kept. It is what lets a debugger talk about your lines and your variable names. `cargo run` and `cargo build` include it unless you ask them not to. The program they build is `target/debug/thermo`, and that file is what you give the debugger.

## A first breakpoint

A **breakpoint** is a line where the debugger pauses the program before running it. Start rust-gdb with the program, and it waits at its **prompt**, `(gdb)`, for you to type a command:

```sh runnable
rust-gdb -q target/debug/thermo
```

`-q` (quiet) leaves out gdb's welcome text. Then type these commands, one at a time, each followed by <kbd>Enter</kbd>:

```console
$ rust-gdb -q target/debug/thermo
Reading symbols from target/debug/thermo...
(gdb) break main.rs:11
Breakpoint 1 at 0x14f9b: file src/main.rs, line 11.
(gdb) run
Starting program: /home/learner/lab/errors-and-debugging/thermo/target/debug/thermo 
[Thread debugging using libthread_db enabled]
Using host libthread_db library "/usr/lib/x86_64-linux-gnu/libthread_db.so.1".

Breakpoint 1, thermo::main () at src/main.rs:11
11	        if temp < lowest {
(gdb) print temp
$1 = 8
(gdb) next
14	        if temp > highest {
(gdb) next
15	            highest = temp;
(gdb) print highest
$2 = 0
(gdb) quit
A debugging session is active.

	Inferior 1 [process 229562] will be killed.

Quit anyway? (y or n) y
```

- **`break main.rs:11`** sets breakpoint number 1 on line 11. The program is not running yet; `0x14f9b` is the place in the program that line 11 became, which you can ignore.
- **`run`** starts the program. The two `Thread debugging` lines are gdb getting ready, every time.
- **`Breakpoint 1, thermo::main () at src/main.rs:11`**: the program paused in `main` of the package `thermo`, and gdb shows line 11. The line shown is the **next** line to run: `if temp < lowest` has not been checked yet.
- **`print temp`**, or `p temp` for short, shows a variable's value. `$1` is gdb numbering its answers.
- **`next`**, or `n`, runs one line and pauses again. It went from 11 straight to 14: `8 < 0` was false, so lines 12 and 13 were skipped. That is the moment the bug happened, and you just watched it.
- `next` again: `8 > 0` is true, so line 15 is next.
- **`quit`**, or `q`, leaves gdb. The program is still paused, so gdb asks before stopping it; answer `y`. gdb calls the program it runs the **inferior**.

```figure errors-and-debugging-gdb-paused-line
The highlighted line has not run yet, which is why `print highest` still shows 0 while gdb is paused at line 15.
```

`lowest` starts at 0, and no reading is ever below 0, so `temp < lowest` is never true and `lowest` never changes. The debugger did not find the bug for you, but it let you see each step the program took.

## Seeing everything at once

`info locals` prints every variable in scope at the pause. A breakpoint can also have a **condition**, written after `if` in Rust: it pauses only when the condition is true. Here the program runs past hours 0 to 5 and pauses at hour 6:

```console
$ rust-gdb -q target/debug/thermo
Reading symbols from target/debug/thermo...
(gdb) break main.rs:11 if hour == 6
Breakpoint 1 at 0x14f9b: file src/main.rs, line 11.
(gdb) run
Starting program: /home/learner/lab/errors-and-debugging/thermo/target/debug/thermo 
[Thread debugging using libthread_db enabled]
Using host libthread_db library "/usr/lib/x86_64-linux-gnu/libthread_db.so.1".

Breakpoint 1, thermo::main () at src/main.rs:11
11	        if temp < lowest {
(gdb) info locals
temp = 17
hour = 6
iter = core::ops::range::Range<u32> {start: 7, end: 24}
highest = 18
lowest = 0
(gdb) continue
Continuing.
lowest: 0
highest: 18
[Inferior 1 (process 248955) exited normally]
(gdb) quit
```

- `info locals` lists the newest variables first. `temp`, `hour`, `highest` and `lowest` are yours. After six hours, `highest` is already 18 and `lowest` is still 0.
- `iter` is a variable the `for` loop makes for itself, to keep its place in the range: the next hour it will give is 7, and it stops before 24.
- **`continue`**, or `c`, lets the program run on until the next pause. There is none, because hour 6 comes only once, so the program prints its two lines and ends. `exited normally` means it finished without a panic.

## Stepping into a call

`next` runs a whole line, including any function it calls. **`step`**, or `s`, goes into the function instead and pauses at its first line. **`finish`** runs the rest of the function you are in, pauses back in the caller, and prints the value the function returned. **`bt`**, short for backtrace, lists the calls, as a panic's backtrace did in the lesson on panics:

```console
$ rust-gdb -q target/debug/thermo
Reading symbols from target/debug/thermo...
(gdb) break main.rs:10
Breakpoint 1 at 0x14f8e: file src/main.rs, line 10.
(gdb) run
Starting program: /home/learner/lab/errors-and-debugging/thermo/target/debug/thermo 
[Thread debugging using libthread_db enabled]
Using host libthread_db library "/usr/lib/x86_64-linux-gnu/libthread_db.so.1".

Breakpoint 1, thermo::main () at src/main.rs:10
10	        let temp = reading(hour);
(gdb) continue
Continuing.

Breakpoint 1, thermo::main () at src/main.rs:10
10	        let temp = reading(hour);
(gdb) step
thermo::reading (hour=1) at src/main.rs:3
3	    8 + hour * 7 % 11
(gdb) print hour
$1 = 1
(gdb) bt
#0  thermo::reading (hour=1) at src/main.rs:3
#1  0x000056180b019f93 in thermo::main () at src/main.rs:10
(gdb) finish
Run till exit from #0  thermo::reading (hour=1) at src/main.rs:3
0x000056180b019f93 in thermo::main () at src/main.rs:10
10	        let temp = reading(hour);
Value returned is $2 = 15
(gdb) next
11	        if temp < lowest {
(gdb) print temp
$3 = 15
(gdb) quit
A debugging session is active.

	Inferior 1 [process 243574] will be killed.

Quit anyway? (y or n) y
```

- The first pause is hour 0. `continue` runs one turn of the loop and pauses at line 10 again, for hour 1.
- `step` went into `reading`, and gdb shows its argument: `thermo::reading (hour=1)`.
- `bt` shows two frames: `reading`, called from `main` at line 10. The long number in frame 1 is the place in the program to go back to.
- `finish` ran `reading` to its end: `Value returned is $2 = 15`. It pauses in the middle of line 10, with the value returned but not yet stored in `temp`, so `next` finishes the line and moves to 11, and now `print temp` shows 15.

The commands so far, with the short forms you can type:

| Command | Short | Does |
| --- | --- | --- |
| `break main.rs:11` | `b` | pause before line 11 runs; `break thermo::reading` pauses at the start of a function |
| `run` | `r` | start the program |
| `print temp` | `p` | show a value |
| `next` | `n` | run one line, calls and all, then pause |
| `step` | `s` | run to the first line inside the function this line calls |
| `continue` | `c` | run until the next breakpoint, or the end |
| `finish` | | run to the end of this function and show what it returns |
| `info locals` | | show every variable here |
| `bt` | | show the calls that led here |
| `quit` | `q` | leave gdb |

## Commands from a file

Typing the same commands every time is slow, and your tasks need them written down. A **command file** is a text file with one gdb command per line. `-x` reads one, and `-batch` makes gdb run it and then quit, without a prompt. This file pauses in `reading` the first time it is called, by the function's name with the package in front, and runs it to its end:

```console
$ cat look.gdb
break thermo::reading
run
finish
$ rust-gdb -q -batch -x look.gdb target/debug/thermo
Breakpoint 1 at 0x1507a: file src/main.rs, line 3.
[Thread debugging using libthread_db enabled]
Using host libthread_db library "/usr/lib/x86_64-linux-gnu/libthread_db.so.1".

Breakpoint 1, thermo::reading (hour=0) at src/main.rs:3
3	    8 + hour * 7 % 11
0x00005603f2dfef93 in thermo::main () at src/main.rs:10
10	        let temp = reading(hour);
Value returned is $1 = 8
```

With `-batch`, gdb leaves out its prompts and the `Run till exit` line, and stops the program when the file is done. Make the file in the editor, as any other file. The same commands can also go on the command line, each after `-ex`: `rust-gdb -q -batch -ex 'break main.rs:11' -ex run -ex 'print temp' target/debug/thermo`.

## Pausing at a panic

A panic does not pause the debugger; the program just ends. To look around at the moment it panics, set a breakpoint in the function every panic goes through, `core::panicking::panic_fmt`. Here it is on the timetable program from the lesson on panics, before its fix, run in its folder:

```console
$ rust-gdb -q -batch -ex 'break core::panicking::panic_fmt' -ex run -ex bt target/debug/timetable
Breakpoint 1 at 0x4cd64: file library/core/src/panicking.rs, line 72.
[Thread debugging using libthread_db enabled]
Using host libthread_db library "/usr/lib/x86_64-linux-gnu/libthread_db.so.1".
train 1: 70 minutes

Breakpoint 1, core::panicking::panic_fmt () at library/core/src/panicking.rs:72
72	    let pi = PanicInfo::new(
#0  core::panicking::panic_fmt () at library/core/src/panicking.rs:72
#1  0x0000564fbc701949 in core::panicking::panic_const::panic_const_sub_overflow () at library/core/src/panicking.rs:175
#2  0x0000564fbc6c8c6e in timetable::minutes_between (leaves=1380, arrives=90) at src/main.rs:3
#3  0x0000564fbc6c8bb7 in timetable::print_trip (train=2, leaves=1380, arrives=90) at src/main.rs:7
#4  0x0000564fbc6c8c99 in timetable::main () at src/main.rs:12
```

Frames 0 and 1 are Rust's own; frame 2 is yours. Unlike `RUST_BACKTRACE`, gdb's backtrace shows each call's arguments: `minutes_between` got `leaves=1380, arrives=90`. That is the whole bug in one line.

## The debugger in the editor

The sandbox's VS Code has the same kind of debugger built in, with buttons for the commands. Open the `thermo` folder with the first task's **Open in the editor** button, open `src/main.rs`, and wait a moment for the editor to finish reading the project; then **Run | Debug** appears above `fn main`.

- A click in the margin just left of a line number sets a breakpoint, shown as a red dot. A second click removes it.
- **Debug** builds the program and runs it under the debugger. It pauses at your dot, with that line highlighted.
- The **VARIABLES** panel on the left shows the variables, as `info locals` does, and **CALL STACK** shows the calls, as `bt` does.
- The keys: <kbd>F10</kbd> runs one line, like `next`; <kbd>F11</kbd> goes into a call, like `step`; <kbd>Shift</kbd>+<kbd>F11</kbd> runs to the end of the function, like `finish`; <kbd>F5</kbd> continues, like `continue`; <kbd>Shift</kbd>+<kbd>F5</kbd> stops.

```checklist
id: debug-in-the-editor
title: Debug thermo in VS Code
intro: "With `~/lab/errors-and-debugging/thermo` open in the editor, tick each step as you do it."
items:
  - id: lens
    text: "**Run | Debug** shows above `fn main` in `src/main.rs`."
  - id: dot
    text: "A click left of the number 11 puts a red dot there."
  - id: pause
    text: "**Debug** runs the program and pauses with line 11 highlighted, and VARIABLES shows `temp` as 8 and `lowest` as 0."
  - id: next
    text: "<kbd>F10</kbd> moves the highlight to line 14, skipping lines 12 and 13."
  - id: continue
    text: "<kbd>F5</kbd> pauses at line 11 again, for the next hour, and VARIABLES shows the new `temp`."
  - id: stop
    text: "<kbd>Shift</kbd>+<kbd>F5</kbd> stops the program, and a click on the red dot removes it."
```

## Check yourself

```quiz
id: next-line
question: "gdb pauses with `11	        if temp < lowest {`. Has line 11 run yet?"
options:
  - text: No; the line shown is the next one to run
    correct: true
  - text: Yes; gdb shows the line it just ran
    why: "A breakpoint pauses before its line. `next` runs it."
  - text: Half of it
    why: "A pause at a breakpoint is always at the start of its line."
explain: "That is why `print temp` works at line 11 (it was set on line 10) but the comparison has not happened yet."
```

```quiz
id: next-or-step
question: "Paused at `let temp = reading(hour);`, you want to see the lines inside `reading`. Which command?"
options:
  - text: "`step`"
    correct: true
  - text: "`next`"
    why: "`next` runs the whole line, call included, and pauses at the next line of `main`."
  - text: "`finish`"
    why: "`finish` runs to the end of the function you are in, which here is `main`."
explain: "`step` goes into the call; `finish` comes back out of it with the returned value."
```

```quiz
id: predict-next-skip
question: "Paused at line 11, `if temp < lowest {`, with `temp` 8 and `lowest` 0. You type `next`. Which line does gdb show?"
options:
  - text: "Line 14, `if temp > highest {`"
    correct: true
  - text: "Line 12, `lowest = temp;`"
    why: "`8 < 0` is false, so the body of the `if` is skipped."
  - text: "Line 10, the start of the next turn"
    why: "The loop body goes on to the second `if` first."
explain: "The debugger shows the path the program really takes, which is how you see a condition that is never true."
```

```quiz
id: predict-finish
question: "Paused inside `reading` with `hour` 3, you type `finish`. `reading` is `8 + hour * 7 % 11`. What does gdb print after `Value returned is`?"
options:
  - text: "`18`"
    correct: true
  - text: "`29`"
    why: "`*` and `%` come before `+`, and go left to right: 3 * 7 is 21, 21 % 11 is 10."
  - text: "`8`"
    why: "That is `reading(0)`. For hour 3 the remainder adds 10."
explain: "21 % 11 is 10, and 8 + 10 is 18, the highest reading of the day."
```

```quiz
id: condition-stops
question: "`break main.rs:11 if hour == 6` and `run`, in a loop over `0..24`. How many times does the program pause at line 11?"
options:
  - text: Once
    correct: true
  - text: 24 times
    why: "That is a breakpoint without a condition. With `if hour == 6`, gdb lets every other turn go by."
  - text: 6 times
    why: "The condition is `hour == 6`, not `hour <= 6`."
explain: "A condition is a Rust expression that gdb checks every time the line is reached."
```

```quiz
id: panic-in-gdb
question: "You run a program that panics under rust-gdb with no breakpoints. What happens?"
options:
  - text: The program prints its panic message and ends; there is nothing left to look at
    correct: true
  - text: gdb pauses at the line that panicked
    why: "A panic is not a pause. Set `break core::panicking::panic_fmt` first."
  - text: The program does not panic under a debugger
    why: "It runs the same way. Only a breakpoint makes it pause."
explain: "With the breakpoint, gdb pauses as the panic starts, and `bt` shows your frames with their arguments."
```

## Practice

The **Prepare the sandbox for this task** button makes `~/lab/errors-and-debugging/thermo`, if it is not there yet.

```task
id: stop-at-six
title: Pause at hour 6
goal: |
  In `~/lab/errors-and-debugging/thermo`, write a gdb command file named `six.gdb` that pauses the program inside `reading` when `hour` is 6, and at no other hour, then runs `reading` to its end so that gdb prints the value it returns. It is run as `rust-gdb -q -batch -x six.gdb target/debug/thermo`, after `cargo build`.
hints:
  - "A breakpoint at a function names its package too: `break thermo::reading`."
  - "A condition goes after `if`, in Rust, on the same line as the `break`."
  - "Then `run`, and `finish` to run `reading` to its end and print what it returns."
folder: /home/learner/lab/errors-and-debugging/thermo
setup: |
  @include shared/debugger.sh
checks:
  - name: six.gdb pauses in reading once, when hour is 6
    run: |
      cd /home/learner/lab/errors-and-debugging/thermo || exit
      [ -f six.gdb ] || { echo "There is no six.gdb in $(pwd)"; exit; }
      cargo build --offline -q 2>/dev/null || { echo "build failed: $(sy-build .)"; exit; }
      out=$(rust-gdb -q -batch -x six.gdb target/debug/thermo 2>&1)
      echo "pauses in reading: $(echo "$out" | grep -c -E '^(Temporary breakpoint|Breakpoint) [0-9]+, thermo::reading ')"
      echo "with hour 6: $(echo "$out" | grep -c -E '^(Temporary breakpoint|Breakpoint) [0-9]+, thermo::reading \(hour=6\)')"
    expect: |-
      pauses in reading: 1
      with hour 6: 1
  - name: gdb prints the value reading returns for hour 6
    run: |
      cd /home/learner/lab/errors-and-debugging/thermo || exit
      [ -f six.gdb ] || { echo "There is no six.gdb in $(pwd)"; exit; }
      cargo build --offline -q 2>/dev/null || { echo "build failed: $(sy-build .)"; exit; }
      v=$(rust-gdb -q -batch -x six.gdb target/debug/thermo 2>&1 | sed -n 's/^Value returned is \$[0-9]* = //p' | head -n 1)
      echo "returned: ${v:-nothing}"
    expect: "returned: 17"
solution: |
  cd /home/learner/lab/errors-and-debugging/thermo
  cat > six.gdb <<'GDB'
  break thermo::reading if hour == 6
  run
  finish
  GDB
  cargo build
  rust-gdb -q -batch -x six.gdb target/debug/thermo
```

```task
id: fix-lowest
title: The lowest temperature
goal: |
  `~/lab/errors-and-debugging/thermo` says the lowest temperature of the day was 0, though every reading was 8 or more. With the debugger, watch `lowest` on a few turns of the loop and see why it never changes. Then fix `main` so that the program prints `lowest: 8` and `highest: 18`, with no warnings. Leave `reading` as it is.
hints:
  - "A breakpoint on line 11, then `print lowest` and `next` on a few turns: is `temp < lowest` ever true?"
  - "`lowest` has to start at a temperature that really was read, or at one higher than any reading."
  - "`let mut lowest = reading(0);` starts it at the first reading of the day."
folder: /home/learner/lab/errors-and-debugging/thermo
setup: |
  @include shared/debugger.sh
checks:
  - name: The program prints the right lowest and highest
    run: sy-run /home/learner/lab/errors-and-debugging/thermo
    expect: |-
      lowest: 8
      highest: 18
  - name: reading gives the same temperatures as before
    run: |
      @include shared/hidden.sh
      hidden /home/learner/lab/errors-and-debugging/thermo <<'RS'
      #[test]
      fn readings() {
          assert_eq!(reading(0), 8);
          assert_eq!(reading(3), 18);
          assert_eq!(reading(6), 17);
          assert_eq!(reading(23), 15);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/errors-and-debugging/thermo
    expect: no warnings
solution: |
  cd /home/learner/lab/errors-and-debugging/thermo
  cat > src/main.rs <<'RS'
  // the temperature the thermometer read at each hour of the day
  fn reading(hour: u32) -> u32 {
      8 + hour * 7 % 11
  }

  fn main() {
      let mut lowest = reading(0);
      let mut highest = 0;
      for hour in 0..24 {
          let temp = reading(hour);
          if temp < lowest {
              lowest = temp;
          }
          if temp > highest {
              highest = temp;
          }
      }
      println!("lowest: {}", lowest);
      println!("highest: {}", highest);
  }
  RS
  cargo run
```

```mistakes Common mistakes
- **A function's name without its package.** `break reading` answers `Function "reading" not defined.` and asks `Make breakpoint pending on future shared library load? (y or [n])`. Answer `n`, and write `break thermo::reading`, the package's name first.
- **Printing before `run`.** `print temp` before the program has started answers `No symbol 'temp' in current context`: there is no running program to look in yet. `break`, `run`, and then `print`.
- **Debugging the wrong build.** A program built with `cargo build --release` has no debug info by default: `break main.rs:11` answers `No symbol table is loaded.  Use the "file" command.` Use `target/debug/...`, which `cargo build` makes.
- **Expecting a pause at a panic.** The program just ends, and gdb says `exited with code 0145`, which is 101 written in base 8, a way of writing numbers you will meet in [[how-computers-store-data]]. Set `break core::panicking::panic_fmt` before `run`.
- **Reading a variable at the wrong moment.** Right after `finish`, the returned value is shown but not yet stored: `next` once more before you `print` the variable it goes into.
```

## Words from this lesson

- **debugger**: a program that runs your program and can pause it, so you can look at its variables and go on step by step.
- **rust-gdb**: the GNU debugger, gdb, set up to show Rust's values; it comes with Rust.
- **debug info**: what the compiler adds to a program so a debugger can match it to your lines and variable names.
- **breakpoint**: a line or a function where the debugger pauses the program before running it.
- **prompt**: the text a program shows when it waits for you to type, such as `(gdb)`.
- **step**: running one more line, or going into a call, then pausing again.
- **condition**: a Rust expression after `if` on a breakpoint; the debugger pauses only when it is true.
- **command file**: a text file of debugger commands, one per line, run with `-x`.
- **inferior**: gdb's name for the program it is running.
