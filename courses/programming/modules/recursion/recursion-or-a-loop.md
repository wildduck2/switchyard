---
id: recursion-or-a-loop
title: Recursion or a loop?
summary: "Anything a recursive function does, a loop can do, and the other way round. Turn recursive functions into loops, see why folders inside folders are clearer with recursion, and see why a function that calls itself twice can do millions of calls where a loop does about thirty steps."
minutes: 40
objectives:
  - Turn a recursive function into a loop, with variables doing what the frames did
  - Explain why data that holds smaller copies of itself, such as folders in folders, is clearer with recursion
  - Spot a recursive function that does the same work again and again, and count its calls
  - Choose between recursion and a loop for a problem
sources:
  - title: Wikipedia, Recursion (computer science), Recursion versus iteration
    url: https://en.wikipedia.org/wiki/Recursion_(computer_science)#Recursion_versus_iteration
  - title: The standard library, Vec
    url: https://doc.rust-lang.org/std/vec/struct.Vec.html
resources:
  - title: Wikipedia, Tail call
    url: https://en.wikipedia.org/wiki/Tail_call
    kind: article
    note: Calls in last position, and the languages that promise to reuse their frame, which Rust does not.
  - title: Wikipedia, Fibonacci sequence
    url: https://en.wikipedia.org/wiki/Fibonacci_sequence
    kind: article
    note: The numbers the staircase counts are, and the classic example of recursion that repeats its own work.
---

## Two tools for repeating

Since [[repetition]] you have repeated work with loops, and in this module with calls. Both run the same code again
and again until something stops them, and any problem one solves, the other can solve too. They are not equally
clear, though, and not equally safe or quick. This lesson puts them side by side, so you can pick.

## The same answer, two ways

Make this lesson's project:

```console runnable
$ mkdir -p ~/lab/recursion
$ cd ~/lab/recursion
$ cargo new both_ways
    Creating binary (application) `both_ways` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cd both_ways
```

Here is the tin pyramid twice, once by calling itself and once with a `while` loop and an **accumulator**, the
running total from [[repetition]]:

```rust
fn tins_recursive(rows: u32) -> u32 {
    if rows == 0 {
        0
    } else {
        rows + tins_recursive(rows - 1)
    }
}

fn tins_loop(rows: u32) -> u32 {
    let mut total = 0;
    let mut row = rows;
    while row > 0 {
        total += row;
        row -= 1;
    }
    total
}

fn main() {
    for rows in [0, 3, 4, 10] {
        println!("{rows} rows: {} and {}", tins_recursive(rows), tins_loop(rows));
    }
}
```

```console runnable
$ cargo run
   Compiling both_ways v0.1.0 (/home/learner/lab/recursion/both_ways)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.11s
     Running `target/debug/both_ways`
0 rows: 0 and 0
3 rows: 6 and 6
4 rows: 10 and 10
10 rows: 55 and 55
```

The two versions match the same ideas to different places:

| Idea | Recursion | Loop |
| --- | --- | --- |
| Where it stops | the base case, `rows == 0` | the loop's condition turning false, `row > 0` |
| The smaller problem | the argument of the call, `rows - 1` | the variable changing, `row -= 1` |
| Partial results | waiting in the frames, added on the way back up | the accumulator `total`, added as it goes |
| Memory | one frame per call: 11 frames for 10 rows | one frame, whatever the number of rows |

The loop does the additions in the other order, 4 + 3 + 2 + 1 instead of 1 + 2 + 3 + 4 on the way back up, but
addition does not care about the order, so the answers match.

## Turning recursion into a loop

To turn a recursive function into a loop:

1. Make variables for the parameters that change, and let them start at the values of the first call.
2. Make the base case's condition the loop's stop: loop while the input is not a base case.
3. Each turn of the loop does what one call did before its recursive call, and changes the variables to the smaller
   input, as the recursive call's arguments did.
4. If the recursive case does work with the call's answer, such as `rows + ...`, keep that work in an accumulator.
   After the loop, return what the base case would have returned, combined with the accumulator.

It is easiest when the recursive call is the very last thing the function does, with nothing done to its answer. Such a
call is a **tail call**. The floor-tile function from the second lesson's practice is made only of tail calls: each
recursive case just returns what the smaller call returns. So the loop needs no accumulator at all; it only changes the
two sides until the base case:

```rust
fn tile_recursive(width: u32, length: u32) -> u32 {
    if width == length {
        width
    } else if width > length {
        tile_recursive(width - length, length)
    } else {
        tile_recursive(width, length - width)
    }
}

fn tile_loop(mut width: u32, mut length: u32) -> u32 {
    while width != length {
        if width > length {
            width -= length;
        } else {
            length -= width;
        }
    }
    width
}

fn main() {
    println!("12 by 18: {} and {}", tile_recursive(12, 18), tile_loop(12, 18));
    println!("400 by 300: {} and {}", tile_recursive(400, 300), tile_loop(400, 300));
}
```

```console runnable
$ cargo run
   Compiling both_ways v0.1.0 (/home/learner/lab/recursion/both_ways)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/both_ways`
12 by 18: 6 and 6
400 by 300: 100 and 100
```

- `mut width` and `mut length` in the parameter list let the loop change its own copies of the arguments, which a
  parameter cannot do without `mut`.
- `while width != length` is "not the base case yet", and `width` after the loop is the base case's answer.
- Each arm of the `if` changes one side, exactly as each recursive case passed one smaller side to the call.

Some languages, such as Scheme, promise to turn tail calls into a loop for you, reusing one frame. Rust makes no such
promise: a tail call still pushes a frame, so a recursive function can run out of stack where the loop would not.
The last lesson of this module shows what that looks like.

## When recursion is clearer: folders inside folders

The examples so far had one smaller copy each: one smaller pyramid, one shorter list. Some data has many. A folder on a
disk holds files and other folders, and each of those folders holds files and folders of its own, as deep as you like.
That is **nested data**, data that holds smaller copies of itself, and recursion follows its shape:

```text
home            20 KB, 30 KB
├── photos      300 KB
│   ├── beach       500 KB, 700 KB
│   └── birthday    400 KB
│       └── cake        250 KB, 250 KB
└── music       900 KB
```

A struct from [[structs]] can hold a `Vec` of its own kind, because the `Vec` keeps its items on the heap
([[memory-and-ownership]]): a `Folder` has a name, the sizes of its files and a list of the folders inside it. The size
of a folder is the size of its files plus the size of each folder inside it, and that sentence is the function:

```rust
struct Folder {
    name: String,
    file_sizes: Vec<u64>,
    folders: Vec<Folder>,
}

impl Folder {
    fn new(name: &str, file_sizes: Vec<u64>, folders: Vec<Folder>) -> Folder {
        Folder { name: String::from(name), file_sizes, folders }
    }
}

fn total_size(folder: &Folder) -> u64 {
    let mut total = 0;
    for size in &folder.file_sizes {
        total += size;
    }
    for inner in &folder.folders {
        total += total_size(inner);
    }
    total
}

fn total_size_loop(top: &Folder) -> u64 {
    let mut total = 0;
    let mut to_visit = vec![top];
    while let Some(folder) = to_visit.pop() {
        for size in &folder.file_sizes {
            total += size;
        }
        for inner in &folder.folders {
            to_visit.push(inner);
        }
    }
    total
}

fn main() {
    let cake = Folder::new("cake", vec![250, 250], vec![]);
    let birthday = Folder::new("birthday", vec![400], vec![cake]);
    let beach = Folder::new("beach", vec![500, 700], vec![]);
    let photos = Folder::new("photos", vec![300], vec![beach, birthday]);
    let music = Folder::new("music", vec![900], vec![]);
    let home = Folder::new("home", vec![20, 30], vec![photos, music]);

    println!("{}: {} KB and {} KB", home.name, total_size(&home), total_size_loop(&home));
    let photos = &home.folders[0];
    println!("{}: {} KB and {} KB", photos.name, total_size(photos), total_size_loop(photos));
}
```

```console runnable
$ cargo run
   Compiling both_ways v0.1.0 (/home/learner/lab/recursion/both_ways)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.10s
     Running `target/debug/both_ways`
home: 3350 KB and 3350 KB
photos: 2400 KB and 2400 KB
```

Look at `total_size` first:

- It mixes a loop with recursion: the loops go across one folder, its files and its folders, and the recursive call
  goes down into each folder inside.
- There is no `if` for a base case, and yet the calls end. A folder with no folders inside, such as `cake`, runs its
  second loop zero times, so it makes no call. The empty list of folders is the base case.
- Each call deals with one folder and trusts the calls to deal with everything below it.

Now `total_size_loop`. With no recursion, it has to remember by itself which folders it has not looked at yet. It keeps
them in a **to-do list**, a `Vec` called `to_visit`: it takes one off the end with `pop`, adds up its files, and puts the folders inside
it on the end with `push`, until `while let` from [[enums-and-options]] finds the list empty. That list is a stack, the
same thing the call stack was doing for `total_size`: the loop does by hand what recursion got for free. It works, and
it never runs out of call stack however deep the folders go, but it is longer, and harder to see at a glance that it is
right. [[data-structures]] uses stacks like this one on purpose.

Folders, family trees, a company's chart of who reports to whom, comments with replies to replies: when the data holds
smaller copies of itself, many of them, at any depth, recursion is usually the clearer way.

## When a loop is better: work done twice

How many ways are there to climb a staircase, going up one or two stairs at a time? A staircase of 0 or 1 stairs can be
climbed one way. For any longer one, your first move is one stair or two, so the ways are the ways for one stair fewer
plus the ways for two stairs fewer. That is a recursive case with two calls in it. Count the calls with a counter
lent as `&mut`, from [[memory-and-ownership]]:

```rust
fn ways(steps: u32, calls: &mut u64) -> u64 {
    *calls += 1;
    if steps <= 1 {
        1
    } else {
        ways(steps - 1, calls) + ways(steps - 2, calls)
    }
}

fn main() {
    for steps in [4, 10, 20, 30] {
        let mut calls = 0;
        let answer = ways(steps, &mut calls);
        println!("{steps} stairs: {answer} ways, {calls} calls");
    }
}
```

```console runnable
$ cargo run
   Compiling both_ways v0.1.0 (/home/learner/lab/recursion/both_ways)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/both_ways`
4 stairs: 5 ways, 9 calls
10 stairs: 89 ways, 177 calls
20 stairs: 10946 ways, 21891 calls
30 stairs: 1346269 ways, 2692537 calls
```

Thirty stairs took more than two and a half million calls. Draw the calls for 4 stairs as a tree, each call with the
two calls it makes under it:

```text
ways(4)
├── ways(3)
│   ├── ways(2)
│   │   ├── ways(1)
│   │   └── ways(0)
│   └── ways(1)
└── ways(2)              <- worked out a second time
    ├── ways(1)
    └── ways(0)
```

`ways(2)` is worked out twice, and `ways(1)` three times. Every call above the base cases makes two more, so each extra
stair makes the work about 1.6 times bigger, and every ten stairs more than a hundred times bigger: 177 calls, then
21891, then 2692537. A loop that walks up the stairs once, keeping the ways for the two stairs below, needs about 30
steps for 30 stairs; this lesson's first task asks you to write it. [[efficiency]] measures how fast work like this
grows, and why some programs that look fine never finish.

## Choosing

| Pick | When |
| --- | --- |
| Recursion | the data holds smaller copies of itself, many at a time: folders, trees, replies to replies |
| Recursion | the problem splits into smaller copies of itself, and the recursive version reads like its definition |
| A loop | the input can be large and the recursion would be as deep as the input, such as a list of a million readings |
| A loop | the recursive version works out the same smaller answers again and again |
| Either | a small, simple chain such as the digits of a number: pick the one you find clearer |

## Check yourself

What does this program print?

```rust
fn ways(steps: u32, calls: &mut u32) -> u32 {
    *calls += 1;
    if steps <= 1 {
        1
    } else {
        ways(steps - 1, calls) + ways(steps - 2, calls)
    }
}

fn main() {
    let mut calls = 0;
    let answer = ways(5, &mut calls);
    println!("{answer} {calls}");
}
```

```quiz
id: predict-five-stairs
question: What does the program above print?
options:
  - text: "`8 15`"
    correct: true
  - text: "`8 5`"
    why: "Each call above the base cases makes two calls, so the calls branch out: 9 for 4 stairs, and 15 for 5."
  - text: "`5 9`"
    why: "Those are the numbers for 4 stairs. Five stairs have 5 + 3 = 8 ways."
explain: "The calls for 5 stairs are 1 plus the calls for 4 (9) plus the calls for 3 (5): 15. The ways are 5 + 3 = 8."
```

What does this program print? It is `digits` from the second lesson, turned into a loop.

```rust
fn digits(mut n: u64) -> u32 {
    let mut count = 1;
    while n >= 10 {
        n /= 10;
        count += 1;
    }
    count
}

fn main() {
    println!("{} {} {}", digits(0), digits(99), digits(100));
}
```

```quiz
id: predict-digits-loop
question: What does the program above print?
options:
  - text: "`1 2 3`"
    correct: true
  - text: "`0 2 3`"
    why: "`count` starts at 1, the base case's answer, so a number below 10, 0 included, has 1 digit."
  - text: "`1 1 2`"
    why: "Each turn of the loop is one recursive call: 99 takes one turn, to 9, and 100 takes two, to 10 and then 1."
explain: "`count` starts with the base case's answer, and each turn of the loop adds the 1 that each recursive call added."
```

What does this program print?

```rust
struct Folder {
    folders: Vec<Folder>,
}

fn count_folders(folder: &Folder) -> u32 {
    let mut count = 1;
    for inner in &folder.folders {
        count += count_folders(inner);
    }
    count
}

fn main() {
    let empty = Folder { folders: vec![] };
    let two_inside = Folder { folders: vec![Folder { folders: vec![] }, Folder { folders: vec![] }] };
    let top = Folder { folders: vec![two_inside, Folder { folders: vec![] }] };
    println!("{} {}", count_folders(&empty), count_folders(&top));
}
```

```quiz
id: predict-count-folders
question: What does the program above print?
options:
  - text: "`1 5`"
    correct: true
  - text: "`0 4`"
    why: "Each call counts its own folder with `count = 1`, so even a folder with nothing inside counts as 1."
  - text: "`1 3`"
    why: "The recursive call counts everything inside `two_inside` too: itself and its two folders, 3."
explain: "`top` is 1, plus `two_inside` (1 + 1 + 1 = 3), plus the empty folder (1): 5."
```

```quiz
id: better-as-a-loop
question: "Which of these are better written as a loop than with recursion? Pick every one."
options:
  - text: Adding up a list of a million step readings
    correct: true
    why: "Recursion one item at a time would go a million calls deep."
  - text: Counting the ways up 80 stairs
    correct: true
    why: "The recursion with two calls works out the same staircases again and again, and would take years."
  - text: Adding up the sizes of every file in a folder and the folders inside it
    why: "Folders hold smaller copies of themselves, and recursion follows that shape. Folders are rarely deep enough to be a problem."
  - text: Counting the people in a company's chart of who reports to whom
    why: "Each person's reports have reports of their own: the same shape as folders."
explain: "Pick a loop when recursion would be very deep or would repeat work; pick recursion when the data nests."
```

```quiz
id: what-to-visit-is
question: "In `total_size_loop`, what does the `to_visit` list do?"
options:
  - text: "It keeps the folders still to be looked at, the job the call stack did for `total_size`"
    correct: true
  - text: "It keeps every folder that has been looked at, so none is added twice"
    why: "A folder is popped off `to_visit` when it is looked at, and never put back. The list only holds the ones still waiting."
  - text: "It makes the loop faster than the recursion"
    why: "Both look at every folder once. The list is there because the loop has no other way to remember the folders it has not reached."
explain: "Without recursion, a loop over nested data needs its own stack of what is left to do."
```

## Practice

**Prepare the sandbox for this task** makes the libraries `stairs` and `folders` in `~/lab/recursion`, if they are not
there yet.

```task
id: stairs-with-a-loop
title: Climb the stairs with a loop
goal: |
  `~/lab/recursion/stairs` is a library whose `ways(steps)` counts the ways up a staircase with the recursion from this lesson. It is right, but `ways(80)` would take years. Rewrite it with a loop, so that it no longer calls itself and `ways(80)`, which is 37889062373143906, comes back at once. `ways(0)` and `ways(1)` are 1, `ways(2)` is 2, `ways(4)` is 5 and `ways(10)` is 89.
hints:
  - "Walk up the stairs from the bottom, keeping two numbers: the ways for the stair one below and for the stair two below. Both start at 1, for 1 stair and 0 stairs."
  - "Each turn, the ways for the next stair are the sum of the two; then the one below becomes the two below, and the new sum becomes the one below. `for _ in 1..steps` takes the right number of turns, and the answer is the one below at the end."
folder: /home/learner/lab/recursion/stairs
setup: |
  @include shared/or-a-loop.sh
checks:
  - name: Small staircases are right, and ways no longer calls itself
    run: |
      sy-test /home/learner/lab/recursion/stairs <<'RS'
      use stairs::ways;
      #[test]
      fn small() {
          assert_eq!(ways(0), 1);
          assert_eq!(ways(1), 1);
          assert_eq!(ways(2), 2);
          assert_eq!(ways(4), 5);
          assert_eq!(ways(10), 89);
      }
      RS
      @include shared/calls.sh
      selfcalls /home/learner/lab/recursion/stairs/src/lib.rs ways
    expect: |-
      ok
      0
  - name: 80 stairs are counted within 5 seconds
    run: |
      sy-test /home/learner/lab/recursion/stairs <<'RS'
      use stairs::ways;
      use std::sync::mpsc;
      use std::thread;
      use std::time::Duration;
      #[test]
      fn eighty_stairs() {
          let (send, receive) = mpsc::channel();
          thread::spawn(move || {
              let _ = send.send(ways(80));
          });
          let answer = receive.recv_timeout(Duration::from_secs(5)).expect("ways(80) took more than 5 seconds");
          assert_eq!(answer, 37889062373143906);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/recursion/stairs
    expect: no warnings
solution: |
  cd /home/learner/lab/recursion/stairs
  cat > src/lib.rs <<'RS'
  /// How many different ways there are to climb a staircase of `steps` stairs, going up one or two
  /// stairs at a time.
  pub fn ways(steps: u32) -> u64 {
      // the ways to reach the stair two below and the stair one below the one we are working out
      let mut two_below = 1;
      let mut one_below = 1;
      for _ in 1..steps {
          let here = one_below + two_below;
          two_below = one_below;
          one_below = here;
      }
      one_below
  }
  RS
```

```task
id: files-in-folders
title: Count the files in the folders
goal: |
  `~/lab/recursion/folders` is a library with the `Folder` struct from this lesson and two functions whose bodies are `todo!()`. Write both so that they call themselves for each folder inside:

  - `count_files(folder)` returns how many files there are in the folder and in every folder inside it, however deep. The `home` folder from this lesson has 9.
  - `levels(folder)` returns how many levels of folders there are, counting this one: a folder with no folders inside is 1 level, and `home` is 4 levels, home, photos, birthday and cake.
hints:
  - "`count_files` starts from `folder.file_sizes.len()`, the files in this folder, and adds `count_files(inner)` for each `inner` in `&folder.folders`."
  - "`levels` keeps the deepest of its inside folders: start a `deepest` at 0, and for each inside folder keep `levels(inner)` if it is bigger. The answer is `1 + deepest`, one level for this folder."
folder: /home/learner/lab/recursion/folders
setup: |
  @include shared/or-a-loop.sh
checks:
  - name: count_files counts the files at every depth
    run: |
      sy-test /home/learner/lab/recursion/folders <<'RS'
      use folders::{count_files, Folder};
      fn folder(name: &str, file_sizes: Vec<u64>, folders: Vec<Folder>) -> Folder {
          Folder { name: String::from(name), file_sizes, folders }
      }
      fn home() -> Folder {
          let cake = folder("cake", vec![250, 250], vec![]);
          let birthday = folder("birthday", vec![400], vec![cake]);
          let beach = folder("beach", vec![500, 700], vec![]);
          let photos = folder("photos", vec![300], vec![beach, birthday]);
          let music = folder("music", vec![900], vec![]);
          folder("home", vec![20, 30], vec![photos, music])
      }
      #[test]
      fn counts() {
          assert_eq!(count_files(&folder("empty", vec![], vec![])), 0);
          assert_eq!(count_files(&folder("flat", vec![1, 2, 3], vec![])), 3);
          assert_eq!(count_files(&folder("only folders", vec![], vec![folder("a", vec![], vec![])])), 0);
          assert_eq!(count_files(&home()), 9);
          assert_eq!(count_files(&home().folders[0]), 6);
      }
      RS
    expect: ok
  - name: levels finds the deepest folder
    run: |
      sy-test /home/learner/lab/recursion/folders <<'RS'
      use folders::{levels, Folder};
      fn folder(name: &str, file_sizes: Vec<u64>, folders: Vec<Folder>) -> Folder {
          Folder { name: String::from(name), file_sizes, folders }
      }
      #[test]
      fn deepest() {
          assert_eq!(levels(&folder("empty", vec![], vec![])), 1);
          let cake = folder("cake", vec![250, 250], vec![]);
          let birthday = folder("birthday", vec![400], vec![cake]);
          let beach = folder("beach", vec![500, 700], vec![]);
          let photos = folder("photos", vec![300], vec![beach, birthday]);
          let music = folder("music", vec![900], vec![]);
          let home = folder("home", vec![20, 30], vec![music, photos]);
          assert_eq!(levels(&home), 4);
          assert_eq!(levels(&home.folders[0]), 1);
          assert_eq!(levels(&home.folders[1]), 3);
      }
      RS
    expect: ok
  - name: Both functions call themselves
    run: |
      @include shared/calls.sh
      selfcalls /home/learner/lab/recursion/folders/src/lib.rs count_files
      selfcalls /home/learner/lab/recursion/folders/src/lib.rs levels
    match: '[1-9][0-9]*\n[1-9][0-9]*'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/recursion/folders
    expect: no warnings
solution: |
  cd /home/learner/lab/recursion/folders
  cat > src/lib.rs <<'RS'
  /// A folder on a disk: its name, the sizes of the files in it in KB, and the folders inside it.
  pub struct Folder {
      pub name: String,
      pub file_sizes: Vec<u64>,
      pub folders: Vec<Folder>,
  }

  /// How many files there are in this folder and in every folder inside it, however deep.
  pub fn count_files(folder: &Folder) -> usize {
      let mut count = folder.file_sizes.len();
      for inner in &folder.folders {
          count += count_files(inner);
      }
      count
  }

  /// How many levels of folders there are, counting this one: a folder with no folders inside it is
  /// 1 level, and a folder whose deepest inside folder has none inside it is 2.
  pub fn levels(folder: &Folder) -> u32 {
      let mut deepest = 0;
      for inner in &folder.folders {
          let below = levels(inner);
          if below > deepest {
              deepest = below;
          }
      }
      1 + deepest
  }
  RS
```

```mistakes
- **Changing a parameter in the loop without `mut`.** Turn the tile function into a loop that assigns to `width`, and
  rustc says ``error[E0384]: cannot assign to immutable argument `width` ``, with
  `help: consider making this binding mutable`. Write `mut width` in the parameter list, or copy it into a
  `let mut` variable first.
- **Forgetting the accumulator.** A loop for `tins` that only counts `row` down and returns at the end has thrown away
  every row it passed. Whatever the recursive case did with the call's answer, `rows + ...`, the loop must do to a
  running total.
- **Forgetting to put the inside folders on the to-do list.** A `total_size_loop` without the `push` adds up the top
  folder's own files only, and still builds and runs. When a loop version replaces a recursive one, check that every
  recursive call became a `push`.
- **Taking recursion that repeats work for recursion that is slow by nature.** The two-call `ways` is slow because it
  works out the same staircases again and again, not because calls are slow. One call per stair, or a loop, is quick.
```

## Words from this lesson

- **accumulator**: a variable that keeps a running result as a loop goes, such as a total.
- **tail call**: a recursive call that is the last thing a function does, with nothing done to its answer.
- **nested data**: data that holds smaller copies of itself, such as folders inside folders.
- **to-do list**: in a loop over nested data, a list of what is still to be looked at; a stack, like the call stack.
