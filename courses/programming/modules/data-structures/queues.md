---
id: queues
title: Queues
summary: "A queue is a line: things join at the back and leave from the front, so the first to arrive is the first served. This lesson uses Rust's `VecDeque` as a queue, shows why a `Vec` is the wrong tool for it, and looks inside at the ring that makes both ends fast."
minutes: 35
objectives:
  - Describe a queue by its operations and say what first in, first out means
  - Use a VecDeque as a queue with push_back, pop_front and front
  - Explain why taking from the front of a Vec is slow and from a VecDeque is not, with a ring buffer
  - Use both ends of a deque, and share turns fairly with a round-robin queue
sources:
  - title: The standard library, VecDeque
    url: https://doc.rust-lang.org/std/collections/struct.VecDeque.html
  - title: The standard library, collections and when to use which
    url: https://doc.rust-lang.org/std/collections/index.html
  - title: Hello Algo, Queue
    url: https://www.hello-algo.com/en/chapter_stack_and_queue/queue/
resources:
  - title: Hello Algo, Double-ended queue
    url: https://www.hello-algo.com/en/chapter_stack_and_queue/deque/
    kind: guide
    note: The deque with pictures of each operation, and how a ring buffer wraps around.
  - title: Round-robin scheduling
    url: https://en.wikipedia.org/wiki/Round-robin_scheduling
    kind: article
    note: How operating systems share one processor among many programs, the job the second task simulates.
---

## First come, first served

At a bakery you take a ticket and wait. The person who arrived first is served first, and a new customer goes to
the end of the line. A printer does the same with the pages people send it, and a web server with the requests it
cannot answer at once. Each of them needs a **queue**, the structure that keeps things in the order they arrived
and gives back the oldest first.

## The idea: a line with two ends

A queue has a **front**, where items leave, and a **back**, where they join. Its operations are:

- **enqueue**: add an item at the back.
- **dequeue**: take the item at the front off, and get it back.
- **peek**: look at the front item without taking it off.

```text
  dequeue here                      enqueue here
       |                                 |
       v                                 v
     front                             back
   +-------+   +-------+   +-------+
   |  Ana  |   |  Bo   |   |  Cy   |   <-- Dee joins
   +-------+   +-------+   +-------+
   arrived      arrived     arrived
   first        second      third
```

Ana arrived first, so Ana is served first. That rule is **FIFO**, short for **first in, first out**: the opposite
of the stack's LIFO in the lesson before. Like the stack, a queue is an abstract data type: the operations and the
rule are what make it a queue, whatever stores it.

## A Vec is the wrong tool

You could keep a queue in a `Vec`: `push` at the end to enqueue, and `remove(0)` to dequeue. It gives the right
answers, but think about what `remove(0)` does. The items of a `Vec` sit side by side in memory, and the first one
must always be at the start of the block. When it leaves, every other item moves one place to the left:

```text
  before remove(0):   [ Ana | Bo  | Cy  | Dee ]
  Ana leaves:         [     | Bo  | Cy  | Dee ]
  each one moves:     [ Bo  | Cy  | Dee ]
                        <-    <-    <-        three moves for one customer
```

With n items in the line, serving one costs n - 1 moves, so `remove(0)` is O(n), in the words of [[efficiency]].
Serving a whole line of n people costs about n times n divided by 2 moves: O(n²). The program below times it, with
`Instant` from [[efficiency]], against the structure this lesson is about, for a line of 100,000 tickets. Each
loop adds up the tickets it takes, so the compiler cannot skip the work:

```rust
use std::collections::VecDeque;
use std::time::Instant;

fn main() {
    let n: u64 = 100_000;

    let mut list: Vec<u64> = Vec::new();
    let mut queue: VecDeque<u64> = VecDeque::new();
    for ticket in 0..n {
        list.push(ticket);
        queue.push_back(ticket);
    }

    let start = Instant::now();
    let mut total = 0;
    while !list.is_empty() {
        total += list.remove(0);
    }
    println!("Vec remove(0):       {:?} (total {total})", start.elapsed());

    let start = Instant::now();
    let mut total = 0;
    while let Some(ticket) = queue.pop_front() {
        total += ticket;
    }
    println!("VecDeque pop_front:  {:?} (total {total})", start.elapsed());
}
```

```console
$ cargo run --release
   Compiling line_timing v0.1.0 (/home/learner/lab/data-structures/line_timing)
    Finished `release` profile [optimized] target(s) in 0.05s
     Running `target/release/line_timing`
Vec remove(0):       217.505892ms (total 4999950000)
VecDeque pop_front:  101.459µs (total 4999950000)
```

Both serve the same tickets, and the totals agree. The `Vec` took about 218 milliseconds and the `VecDeque` about
0.1 milliseconds, roughly two thousand times faster. `--release` builds with the compiler's optimizations on, as
timing needs. Your numbers will differ from run to run and machine to machine, but the gap will be just as wide,
and it grows with the line: with 200,000 tickets, one run here took 1.01 seconds for the `Vec`, about five times as
long, and 0.18 milliseconds for the `VecDeque`, under twice as long.

## VecDeque

`VecDeque`, from `std::collections`, is Rust's queue. Its name is said "vec deck": a **deque** is a
**double-ended queue**, a line you can add to and take from at both ends. Used as a queue, it joins at the back and
leaves from the front:

```rust
use std::collections::VecDeque;

fn main() {
    let mut line = VecDeque::new();
    line.push_back("Ana");
    line.push_back("Bo");
    line.push_back("Cy");
    println!("the line: {:?}", line);
    println!("next up: {:?}", line.front());

    println!("serving {:?}", line.pop_front());
    line.push_back("Dee");
    println!("the line: {:?}", line);

    while let Some(customer) = line.pop_front() {
        println!("serving {customer}");
    }
    println!("served everyone: {}", line.is_empty());
}
```

```console
$ cargo run
   Compiling bakery v0.1.0 (/home/learner/lab/data-structures/bakery)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/bakery`
the line: ["Ana", "Bo", "Cy"]
next up: Some("Ana")
serving Some("Ana")
the line: ["Bo", "Cy", "Dee"]
serving Bo
serving Cy
serving Dee
served everyone: true
```

- `use std::collections::VecDeque;` brings the type in by its short name, as `HashMap` was in [[maps-and-sets]].
- `push_back` is enqueue, and `pop_front` is dequeue: it gives an `Option`, `None` once the line is empty.
- `front` is the peek, also an `Option`. There is a `back` too, for the last item.
- `{:?}` prints the queue from front to back.
- Dee joined after Ana left and was served after Bo and Cy, who were already waiting: first in, first out.

## Inside a VecDeque: a ring

How can `pop_front` be fast when the items still sit side by side in one block? The trick is that the front does
not have to be at the start of the block. A `VecDeque` remembers where its front is, and a dequeue just moves that
marker one place on, without moving any items. When the back reaches the end of the block, the next item goes into
the free boxes at the start, wrapping around as if the block were bent into a circle. A block used this way is
called a **ring buffer**.

```text
  a block of 4 boxes, after Ana, Bo, Cy, Dee joined:

    box 0   box 1   box 2   box 3
  [ Ana   | Bo    | Cy    | Dee   ]
    ^ front                 ^ back

  Ana and Bo leave (the front marker moves on), then Eve and Fay join (the back wraps round):

    box 0   box 1   box 2   box 3
  [ Eve   | Fay   | Cy    | Dee   ]
            ^ back  ^ front

  in queue order: Cy, Dee, Eve, Fay
```

You can watch it happen. `with_capacity(4)` asks for a block of room for 4 items, as with a `Vec` in
[[memory-and-ownership]], and `as_slices()` gives the queue as two slices, from [[lists]]: the run of items from the
front to the end of the block, and the run that has wrapped round to its start:

```rust
use std::collections::VecDeque;

fn main() {
    let mut line = VecDeque::with_capacity(4);
    for customer in ["Ana", "Bo", "Cy", "Dee"] {
        line.push_back(customer);
    }
    println!("{:?} capacity {}", line.as_slices(), line.capacity());

    line.pop_front();
    line.pop_front();
    line.push_back("Eve");
    line.push_back("Fay");
    println!("{:?} capacity {}", line.as_slices(), line.capacity());
    println!("{:?}", line);
}
```

```console
$ cargo run
   Compiling ring v0.1.0 (/home/learner/lab/data-structures/ring)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.07s
     Running `target/debug/ring`
(["Ana", "Bo", "Cy", "Dee"], []) capacity 4
(["Cy", "Dee"], ["Eve", "Fay"]) capacity 4
["Cy", "Dee", "Eve", "Fay"]
```

The capacity stayed 4: Eve and Fay went into the boxes Ana and Bo had left, at the start of the block. The second
slice is the wrapped part. When every box is full and another item joins, a `VecDeque` moves to a bigger block, as
a `Vec` does, and that is the only time items move. Joining and leaving at either end cost one step: O(1).

## Both ends: a deque

A deque can also add at the front with `push_front` and take from the back with `pop_back`. A train gets an engine
at the front and a guard's van at the back. And a word is a **palindrome**, the same read forwards and backwards,
if its first and last letters match, then the next pair in, and so on, which is a deque taking from both ends at
once:

```rust
use std::collections::VecDeque;

fn is_palindrome(word: &str) -> bool {
    let mut letters = VecDeque::new();
    for c in word.chars() {
        letters.push_back(c);
    }
    while letters.len() > 1 {
        if letters.pop_front() != letters.pop_back() {
            return false;
        }
    }
    true
}

fn main() {
    let mut train = VecDeque::from(["coach", "coach"]);
    train.push_front("engine");
    train.push_back("guard's van");
    println!("{train:?}");

    for word in ["level", "racecar", "rotor", "rust"] {
        println!("{word}: {}", is_palindrome(word));
    }
}
```

```console
$ cargo run
   Compiling deque v0.1.0 (/home/learner/lab/data-structures/deque)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/deque`
["engine", "coach", "coach", "guard's van"]
level: true
racecar: true
rotor: true
rust: false
```

- `VecDeque::from([...])` makes a deque from an array, front first, as `HashMap::from` did in [[maps-and-sets]].
- In `is_palindrome`, each turn of the loop takes one letter from each end and compares them. The loop stops when
  one letter or none is left, since a single middle letter always matches itself. For "rust", `r` and `t` differ
  on the first turn.

With only `push_back` and `pop_front` it is a queue, with only `push_back` and `pop_back` a stack, and with all four
a deque. One type, three abstract data types.

## Taking turns: round robin

A computer runs dozens of programs at once on a few processors. It shares them out the way children share a swing:
each program gets a short turn, called a **time slice**, and if it is not finished, it goes to the back of the
queue to wait for its next turn. This is **round-robin scheduling**, and a queue is all it needs.

Here are three jobs, each needing some minutes of work, sharing one processor in slices of 2 minutes:

```text
  clock  runs     queue after its turn         finished
  0-2    print    email(1) backup(5) print(1)
  2-3    email    backup(5) print(1)           email at 3
  3-5    backup   print(1) backup(3)
  5-6    print    backup(3)                    print at 6
  6-8    backup   backup(1)
  8-9    backup   (empty)                      backup at 9
```

At the start the queue is print(3), email(1), backup(5), each with the minutes it still needs. Print works 2
minutes, still needs 1, and joins the back. Email needs only 1 minute, so it finishes at minute 3 without using its
whole slice. The short job finished first even though it arrived second: that is why systems share this way. The
second task asks you to write it.

## Check yourself

Read each program and work out what it prints before you pick an answer.

```rust
let mut q = VecDeque::new();
q.push_back(1);
q.push_back(2);
q.push_front(3);
q.push_back(4);
println!("{:?} {:?} {:?}", q.pop_front(), q.pop_back(), q);
```

```quiz
id: predict-both-ends
question: What does the program above print?
options:
  - text: "`Some(3) Some(4) [1, 2]`"
    correct: true
  - text: "`Some(1) Some(4) [3, 2]`"
    why: "`push_front(3)` put 3 in front of 1, so 3 is at the front."
  - text: "`Some(3) Some(2) [1, 4]`"
    why: "4 was pushed at the back last, so `pop_back` takes it."
explain: "The deque is 3, 1, 2, 4 from front to back. `pop_front` takes 3 and `pop_back` takes 4."
```

```rust
let mut last = VecDeque::new();
for reading in [5, 1, 4, 2, 8] {
    last.push_back(reading);
    if last.len() > 2 {
        last.pop_front();
    }
}
println!("{last:?}");
```

```quiz
id: predict-window
question: What does the program above print?
options:
  - text: "`[2, 8]`"
    correct: true
  - text: "`[5, 1]`"
    why: "`pop_front` takes the oldest reading off each time the queue passes 2, so the newest stay."
  - text: "`[8, 2]`"
    why: A queue keeps arrival order, oldest at the front, so 2 comes before 8.
explain: The queue holds the two most recent readings. Keeping the last few items this way is called a sliding window.
```

```rust
let mut queue = VecDeque::from(["Ana", "Bo", "Cy"]);
for _ in 0..4 {
    if let Some(player) = queue.pop_front() {
        print!("{player} ");
        queue.push_back(player);
    }
}
println!("| {:?}", queue.front());
```

```quiz
id: predict-turns
question: What does the program above print?
options:
  - text: "`Ana Bo Cy Ana | Some(\"Bo\")`"
    correct: true
  - text: "`Ana Bo Cy | Some(\"Ana\")`"
    why: "The loop runs four times, and each player goes back in the line after their turn, so Ana plays again."
  - text: "`Ana Ana Ana Ana | Some(\"Ana\")`"
    why: "`push_back` puts the player at the back, behind the others."
explain: Each player takes a turn and rejoins at the back, so the turns go round. After Ana's second turn, Bo is at the front.
```

```quiz
id: why-remove-zero-slow
question: A program serves a line of 1,000 people with `remove(0)` on a `Vec`. Why is it slow?
options:
  - text: Each `remove(0)` moves every remaining item one place, so serving everyone takes about half a million moves
    correct: true
  - text: "`remove(0)` searches the whole `Vec` for the first item"
    why: The first item is always at the start. The cost is the moving that follows.
  - text: The `Vec` copies itself to a new block on every `remove(0)`
    why: It stays in the same block. The items inside it shift left.
explain: "Serving one costs n - 1 moves, and serving all n costs about n × n / 2. A `VecDeque` moves its front marker instead."
```

## Practice

**Prepare the sandbox for this task** makes `till` and `round_robin` in `~/lab/data-structures`, if they are not
there yet.

```task
id: fix-till
title: Serve the first customer first
goal: |
  `~/lab/data-structures/till` keeps the line at a shop's till in a `Vec`, and serves the customer who arrived
  last first: Cy is served before Ana. Make the line a `VecDeque` used as a queue, so that `cargo run` prints:

      Ana joins the line
      Bo joins the line
      Cy joins the line
      serving Ana
      Dee joins the line
      serving Bo
      serving Cy
      serving Dee

  with no warnings.
hints:
  - "Add `use std::collections::VecDeque;` at the top, and make the line with `VecDeque::new()`."
  - "A `VecDeque` has no `push` or `pop`: join with `push_back`, and serve with `pop_front`."
folder: /home/learner/lab/data-structures/till
setup: |
  @include shared/queues.sh
checks:
  - name: The program serves customers in the order they arrived
    run: sy-run /home/learner/lab/data-structures/till
    expect: |-
      Ana joins the line
      Bo joins the line
      Cy joins the line
      serving Ana
      Dee joins the line
      serving Bo
      serving Cy
      serving Dee
  - name: The line is a VecDeque
    run: grep -c 'VecDeque::' /home/learner/lab/data-structures/till/src/main.rs
    match: '[1-9][0-9]*'
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/data-structures/till
    expect: no warnings
solution: |
  cd /home/learner/lab/data-structures/till
  cat > src/main.rs <<'RS'
  use std::collections::VecDeque;

  fn main() {
      let mut line = VecDeque::new();
      for customer in ["Ana", "Bo", "Cy"] {
          line.push_back(customer);
          println!("{customer} joins the line");
      }

      if let Some(customer) = line.pop_front() {
          println!("serving {customer}");
      }
      line.push_back("Dee");
      println!("Dee joins the line");

      while let Some(customer) = line.pop_front() {
          println!("serving {customer}");
      }
  }
  RS
  cargo run
```

```task
id: round-robin
title: Share the processor fairly
goal: |
  `~/lab/data-structures/round_robin` is a library package. Replace the `todo!(...)` in
  `finishing_order(jobs, slice)` so that it simulates round-robin scheduling with a `VecDeque`, as the lesson's
  table does:

  - Each job is a name and the minutes of work it needs, at least 1. They queue in the order given.
  - The job at the front works for `slice` minutes, or less if it needs less. If it still has work left, it joins
    the back of the queue with what it still needs; if not, it is finished.
  - The function returns each job's name with the minute it finished, in the order they finish, with the clock
    starting at 0. For `[("print", 3), ("email", 1), ("backup", 5)]` and a slice of 2 that is
    `[("email", 3), ("print", 6), ("backup", 9)]`. No jobs gives an empty list.
hints:
  - "Start with `let mut queue = VecDeque::new();` and push each job as `(name.to_string(), *minutes)`: a `String` for the name and how many minutes are left."
  - "`while let Some((name, left)) = queue.pop_front()` takes turns until the queue is empty. Keep a `clock` and add the minutes each turn used."
  - "When `left <= slice`, the job finishes at `clock + left`; otherwise it goes back with `left - slice`."
folder: /home/learner/lab/data-structures/round_robin
setup: |
  @include shared/queues.sh
checks:
  - name: The lesson's three jobs finish at 3, 6 and 9
    run: |
      sy-test /home/learner/lab/data-structures/round_robin <<'RS'
      use round_robin::finishing_order;
      fn owned(list: &[(&str, u32)]) -> Vec<(String, u32)> {
          let mut out = Vec::new();
          for (name, minute) in list {
              out.push((name.to_string(), *minute));
          }
          out
      }
      #[test]
      fn lesson_example() {
          let jobs = [("print", 3), ("email", 1), ("backup", 5)];
          assert_eq!(finishing_order(&jobs, 2), owned(&[("email", 3), ("print", 6), ("backup", 9)]));
      }
      RS
    expect: ok
  - name: Other slices give the right order and minutes
    run: |
      sy-test /home/learner/lab/data-structures/round_robin <<'RS'
      use round_robin::finishing_order;
      fn owned(list: &[(&str, u32)]) -> Vec<(String, u32)> {
          let mut out = Vec::new();
          for (name, minute) in list {
              out.push((name.to_string(), *minute));
          }
          out
      }
      #[test]
      fn long_slice_is_first_come_first_served() {
          let jobs = [("print", 3), ("email", 1), ("backup", 5)];
          assert_eq!(finishing_order(&jobs, 10), owned(&[("print", 3), ("email", 4), ("backup", 9)]));
      }
      #[test]
      fn one_minute_slices() {
          let jobs = [("print", 3), ("email", 1), ("backup", 5)];
          assert_eq!(finishing_order(&jobs, 1), owned(&[("email", 2), ("print", 6), ("backup", 9)]));
      }
      #[test]
      fn equal_jobs() {
          assert_eq!(finishing_order(&[("song", 4), ("game", 4)], 3), owned(&[("song", 7), ("game", 8)]));
          assert_eq!(finishing_order(&[("a", 2)], 2), owned(&[("a", 2)]));
      }
      RS
    expect: ok
  - name: No jobs gives an empty list
    run: |
      sy-test /home/learner/lab/data-structures/round_robin <<'RS'
      use round_robin::finishing_order;
      #[test]
      fn no_jobs() {
          assert!(finishing_order(&[], 2).is_empty());
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/data-structures/round_robin
    expect: no warnings
solution: |
  cd /home/learner/lab/data-structures/round_robin
  cat > src/lib.rs <<'RS'
  use std::collections::VecDeque;

  // Each job is a name and the minutes of work it needs, at least 1. The jobs take turns in the
  // order given: a job works for up to `slice` minutes, and if it still has work left it goes to
  // the back of the queue. Gives each job's name and the minute it finished, in the order they
  // finish, with the clock starting at 0.
  pub fn finishing_order(jobs: &[(&str, u32)], slice: u32) -> Vec<(String, u32)> {
      let mut queue = VecDeque::new();
      for (name, minutes) in jobs {
          queue.push_back((name.to_string(), *minutes));
      }
      let mut clock = 0;
      let mut finished = Vec::new();
      while let Some((name, left)) = queue.pop_front() {
          if left <= slice {
              clock += left;
              finished.push((name, clock));
          } else {
              clock += slice;
              queue.push_back((name, left - slice));
          }
      }
      finished
  }
  RS
```

```mistakes Common mistakes
- **Forgetting the `use` line.** `VecDeque::new()` on its own gives
  ``error[E0433]: cannot find type `VecDeque` in this scope``, and the help shows the line to add:
  `use std::collections::VecDeque;`.
- **Calling a `Vec`'s methods on a `VecDeque`.** `line.push("Ana")` gives
  ``error[E0599]: no method named `push` found for struct `VecDeque<T, A>` in the current scope``, with the help
  `you might have meant to use push_back`. A deque has two ends, so every method names one: `push_back`,
  `push_front`, `pop_front`, `pop_back`.
- **Taking from the end you add to.** `push_back` with `pop_back` builds and runs, and serves the newest first: a
  stack, not a queue. A queue adds at one end and takes from the other.
- **A `Vec` with `remove(0)` as a queue.** It gives the right answers and slows down badly as the line grows, since
  every item moves on each `remove(0)`.
```

## Words from this lesson

- **queue**: a collection where items join at the back and leave from the front.
- **front** and **back**: the two ends of a queue; items leave from the front and join at the back.
- **enqueue**: add an item at the back of a queue; `push_back`.
- **dequeue**: take the item at the front off a queue; `pop_front`.
- **FIFO** (first in, first out): the rule that the item that arrived first is the first to leave.
- **deque** (double-ended queue): a line you can add to and take from at both ends.
- **`VecDeque`**: Rust's deque, a ring buffer that is fast at both ends.
- **ring buffer**: a block of memory used as a circle, so the front can move on and the back can wrap round to the
  start.
- **palindrome**: a word that reads the same forwards and backwards.
- **time slice**: a short turn on the processor given to one job.
- **round-robin scheduling**: sharing something by giving each waiter a turn in queue order, then sending it to the
  back.
