---
id: iterators
title: Iterators
summary: "An iterator is something you can ask for the next item, again and again, until it says there are none left. Every `for` loop you have written asked one. This lesson asks by hand with `next`, shows where iterators come from, how they remember their place, and how one iterator can be built from another."
minutes: 35
objectives:
  - Explain an iterator as something that answers `next` with `Some(item)` until it runs out and answers `None`
  - Write out what a `for` loop does with `next`, `loop` and `match`
  - Get an iterator from a list, a range or some text, and say what each one hands out
  - Build an iterator from another with `take`, `skip`, `step_by`, `enumerate` and `rev`, and say why nothing runs until something asks
sources:
  - title: The Rust Programming Language, Processing a Series of Items with Iterators
    url: https://doc.rust-lang.org/book/ch13-02-iterators.html
  - title: Trait std::iter::Iterator
    url: https://doc.rust-lang.org/std/iter/trait.Iterator.html
  - title: Module std::iter
    url: https://doc.rust-lang.org/std/iter/index.html
resources:
  - title: Rust by Example, Iterators
    url: https://doc.rust-lang.org/rust-by-example/trait/iter.html
    kind: guide
    note: A struct that hands out numbers one at a time, and the methods every iterator gets.
  - title: Rustlings, iterators
    url: https://github.com/rust-lang/rustlings/tree/main/exercises/18_iterators
    kind: lab
    note: Small broken programs about iterators to fix, the way this course's tasks work.
---

At a deli counter you pull a ticket from the roll, and the next customer pulls the next one; when the roll is empty, no more tickets come out. A music player's "next" button works the same way: each press gives you the next song, until the playlist is over. Neither one hands you everything at once. You ask, one at a time, and at the end the answer is "there are no more". Programs walk through lists, text and ranges like this all the time, and the thing that answers "next?" has a name.

## Asking for the next item

An **iterator** is a value you can ask for the next item. It answers with one of two things, the `Option` of [[enums-and-options]]:

- `Some(item)`, the next item, when there is one;
- `None`, when it has run out.

```text
songs:   "Intro"   "Blue Moon"   "Outro"

ask next   ->  Some("Intro")
ask next   ->  Some("Blue Moon")
ask next   ->  Some("Outro")
ask next   ->  None          it has run out
ask next   ->  None          and it stays out
```

In Rust, the asking is a method called `next`. `songs.iter()` gives an iterator over a list:

```rust
fn main() {
    let songs = vec!["Intro", "Blue Moon", "Outro"];
    let mut player = songs.iter();
    println!("{:?}", player.next());
    println!("{:?}", player.next());
    println!("{:?}", player.next());
    println!("{:?}", player.next());
    println!("{:?}", player.next());
}
```

```console
$ cargo run
   Compiling playlist v0.1.0 (/home/learner/lab/functions-as-values/playlist)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/playlist`
Some("Intro")
Some("Blue Moon")
Some("Outro")
None
None
```

- `songs.iter()` makes an iterator over `songs` and puts it in `player`. Making it hands out nothing yet.
- Each `player.next()` hands out one song, wrapped in `Some`, and moves the iterator on to the next one.
- After the third song there are none left, so `next` answers `None`, and keeps answering `None` however often you ask.
- `player` is `mut`, because asking for the next item changes where the iterator is. Without `mut`, rustc refuses to call `next` (see the mistakes at the end).

An iterator does not copy the list. It keeps the list's place: which item comes next. The list itself is not changed, and you can make as many iterators over it as you like.

## What a `for` loop does

You have used iterators since [[repetition]] without seeing them: a `for` loop gets an iterator from what you give it, asks it for the next item each turn, and stops at the first `None`. Here is one loop written three ways:

```rust
fn main() {
    let songs = vec!["Intro", "Blue Moon", "Outro"];

    for song in songs.iter() {
        println!("for: {}", song);
    }

    let mut player = songs.iter();
    loop {
        match player.next() {
            Some(song) => println!("loop: {}", song),
            None => break,
        }
    }

    let mut player = songs.iter();
    while let Some(song) = player.next() {
        println!("while let: {}", song);
    }
}
```

```console
$ cargo run
   Compiling playlist v0.1.0 (/home/learner/lab/functions-as-values/playlist)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/playlist`
for: Intro
for: Blue Moon
for: Outro
loop: Intro
loop: Blue Moon
loop: Outro
while let: Intro
while let: Blue Moon
while let: Outro
```

- The `loop` version is the `for` loop spelled out: ask `next`; with `Some(song)`, run the body; with `None`, `break`.
- The `while let` version, from [[enums-and-options]], says the same more briefly: repeat for as long as `next` gives `Some`.
- The `for` loop does all of that for you. That is why it can never read past the end of a list: it stops at the `None`.

When a `for` loop is given a list itself, `for item in list`, it calls `into_iter()` on it first to get an iterator. That is the "implicit call to `.into_iter()`" that the errors in [[lists]] and [[memory-and-ownership]] talked about.

## Where iterators come from

Lists, ranges and text all give iterators, and each kind hands out its own sort of item:

```rust
fn main() {
    let marks = vec![72, 45, 91];
    for m in marks.iter() {
        print!("{} ", m);
    }
    println!("(lent by iter)");
    for n in 1..4 {
        print!("{} ", n);
    }
    println!("(a range)");
    for c in "tea".chars() {
        print!("{} ", c);
    }
    println!("(chars)");
    for w in "a cup of tea".split_whitespace() {
        print!("[{}] ", w);
    }
    println!("(split_whitespace)");
    for m in marks.into_iter() {
        print!("{} ", m);
    }
    println!("(given away by into_iter)");
}
```

```console
$ cargo run
   Compiling playlist v0.1.0 (/home/learner/lab/functions-as-values/playlist)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/playlist`
72 45 91 (lent by iter)
1 2 3 (a range)
t e a (chars)
[a] [cup] [of] [tea] (split_whitespace)
72 45 91 (given away by into_iter)
```

| You write | Each item is | Afterwards |
| --- | --- | --- |
| `list.iter()`, or `&list` in a `for` | a reference to an item, such as `&i32` | the list is still yours |
| `list.into_iter()`, or `list` in a `for` | the item itself, such as `i32` | a vector is used up and cannot be used again |
| `1..4` | each number, `1`, `2`, `3` | a range is an iterator itself |
| `text.chars()` | each character, a `char` | the text is still yours |
| `text.split_whitespace()` | each word, a `&str` | the text is still yours |

`.iter()` is the one you will use most: it lends the items, as `&list` does, so the list is still there afterwards. `into_iter()` was last here on purpose, because after it `marks` cannot be used again.

## An iterator remembers its place

An iterator you keep in a variable remembers how far it has got. Ask it twice by hand, then give it to a `for` loop, and the loop gets only what is left:

```rust
fn main() {
    let queue = vec!["Ana", "Ben", "Cy", "Dee"];
    let mut waiting = queue.iter();
    println!("served: {:?}", waiting.next());
    println!("served: {:?}", waiting.next());
    for name in waiting {
        println!("still waiting: {}", name);
    }
    println!("the queue still has {} names", queue.len());
}
```

```console
$ cargo run
   Compiling playlist v0.1.0 (/home/learner/lab/functions-as-values/playlist)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/playlist`
served: Some("Ana")
served: Some("Ben")
still waiting: Cy
still waiting: Dee
the queue still has 4 names
```

```text
queue:     Ana    Ben    Cy    Dee
                          ^
                          waiting's place after two calls to next;
                          the for loop starts here
```

- The two calls to `next` use up Ana and Ben. The `for` loop then asks the same iterator, which goes on from Cy.
- `queue` is untouched: the iterator only lent its items. A new `queue.iter()` would start again from Ana.
- `for name in waiting` hands the iterator itself to the loop, which uses it up. After the loop, `waiting` is gone; using it again is error E0382, shown in the mistakes below.

## Iterators made from iterators

Some methods take an iterator and give back a new one that hands out different items. These are called **adapters**: they adapt one iterator into another. You met two in [[repetition]] and [[lists]], `rev` and `enumerate`. Here are those and three more:

```rust
fn main() {
    // a bus leaves at minute 5 past the hour, then every 15 minutes
    let departures = (5..).step_by(15);
    for minute in departures.take(4) {
        println!("a bus leaves at minute {}", minute);
    }

    let songs = vec!["Intro", "Blue Moon", "Summertime", "Outro"];
    for (number, song) in songs.iter().enumerate().skip(1) {
        println!("track {}: {}", number, song);
    }
    for song in songs.iter().rev().take(2) {
        println!("from the end: {}", song);
    }
}
```

```console
$ cargo run
   Compiling playlist v0.1.0 (/home/learner/lab/functions-as-values/playlist)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/playlist`
a bus leaves at minute 5
a bus leaves at minute 20
a bus leaves at minute 35
a bus leaves at minute 50
track 1: Blue Moon
track 2: Summertime
track 3: Outro
from the end: Outro
from the end: Summertime
```

- `5..`, a range with no end, is an iterator that never runs out: 5, 6, 7 and on.
- `step_by(15)` hands out every fifteenth item: 5, 20, 35, 50 and on, still without an end.
- `take(4)` hands out the first 4 items and then says `None`. It is what makes the endless timetable finish.
- `enumerate()` pairs each item with its position, from 0. `skip(1)` then skips the first pair, the intro, so the track numbers start at 1.
- `rev()` walks from the end, and `take(2)` stops after two.

Making an adapter does no work. `let departures = (5..).step_by(15);` computes no departure at all, which is why an endless one is safe to make. Work happens only when something asks for the next item, here the `for` loop, and only as much as it asks for. Rust's word for this is **lazy**: an iterator does nothing until it is asked. The order of the adapters matters, because each one works on what the one before it hands out (the quizzes below try this).

## Your own iterator, by hand

An iterator needs to remember one thing, its place, and to answer one question, `next`. You can build that from what you know: a struct with a field for the place and a method `next` that gives an `Option`. The deli's roll of tickets, which hands out the numbers from a first to a last, is the first task below. In the last lesson of this module you will see how to tell Rust that your struct is an iterator, so that `for` and every method in this module work on it.

## Check yourself

```rust
fn main() {
    let coins = vec![3, 6, 9, 12];
    let mut purse = coins.iter();
    purse.next();
    let mut total = 0;
    for c in purse {
        total += c;
    }
    println!("{}", total);
}
```

```quiz
id: predict-purse-total
question: What does this program print?
options:
  - text: "`27`"
    correct: true
  - text: "`30`"
    why: "The first `next()` takes the 3 out of the iterator, so the loop starts at 6: 6 + 9 + 12."
  - text: "`3`"
    why: "The loop runs for every item still left in `purse`, not only one."
  - text: "`0`"
    why: "One call to `next` uses up only one item. Three are left for the loop."
explain: "`purse.next()` hands out the 3 and the result is not used. The `for` loop asks the same iterator, which goes on from 6."
```

```rust
fn main() {
    let mut letters = "hi".chars();
    letters.next();
    letters.next();
    println!("{:?} {:?}", letters.next(), letters.next());
}
```

```quiz
id: predict-letters-run-out
question: What does this program print?
options:
  - text: "`None None`"
    correct: true
  - text: "`Some('h') Some('i')`"
    why: "The first two calls to `next` already handed out `h` and `i`. The iterator does not start again."
  - text: "`None Some('h')`"
    why: "An iterator that has run out stays out. It never goes back to the start."
  - text: It panics, because the text has only two characters
    why: "Asking a finished iterator is fine: it answers `None`."
explain: "\"hi\" has two characters, and both were asked for before the `println!`. Every call after that gives `None`."
```

```rust
fn main() {
    let songs = vec!["Intro", "Blue Moon", "Outro"];
    for (number, song) in songs.iter().skip(1).enumerate() {
        println!("{} {}", number, song);
    }
}
```

```quiz
id: predict-skip-then-enumerate
question: What does this program print? (Two lines.)
options:
  - text: "`0 Blue Moon`, then `1 Outro`"
    correct: true
  - text: "`1 Blue Moon`, then `2 Outro`"
    why: "That is `enumerate().skip(1)`. Here `skip` comes first, so `enumerate` numbers what is left from 0."
  - text: "`0 Intro`, `1 Blue Moon`, then `2 Outro`"
    why: "`skip(1)` drops the first song before `enumerate` sees it."
  - text: "`1 Intro`, then `2 Blue Moon`"
    why: "`skip(1)` drops Intro; it does not change where the counting starts."
explain: "Each adapter works on what the one before it hands out. `skip(1)` hands out Blue Moon and Outro, and `enumerate` numbers those 0 and 1."
```

```rust
fn main() {
    for n in (1..).step_by(5).take(3) {
        print!("{} ", n);
    }
    println!();
}
```

```quiz
id: predict-endless-range
question: What does this program print?
options:
  - text: "`1 6 11`"
    correct: true
  - text: "`1 2 3`"
    why: "`step_by(5)` hands out every fifth number before `take(3)` keeps three of them."
  - text: "`5 10 15`"
    why: "The range starts at 1, and `step_by` always hands out the first item."
  - text: It never stops, because `1..` has no end
    why: "`take(3)` says `None` after three items, so the loop ends. Nothing asks for a fourth."
explain: "`1..` is endless, but iterators are lazy: only the three numbers `take(3)` lets through are ever worked out."
```

## Practice

The tasks' **Prepare the sandbox for this task** button makes their packages in `~/lab/functions-as-values`, if they are not there yet: a library, `tickets`, and a program, `up_next`.

```task
id: ticket-roll
title: A roll of tickets
goal: |
  `~/lab/functions-as-values/tickets` is a library with a struct, `TicketRoll`, for a deli's roll of numbered tickets. `TicketRoll::new(41, 43)` makes a roll whose tickets are 41, 42 and 43, and `next_number` is the ticket it hands out next. Write the body of its `next` method so that each call gives the next ticket in `Some`, and once the last ticket is gone, every call gives `None`. A roll made with `new(7, 6)` has no tickets at all.
hints:
  - "First decide whether the roll has run out: it has when `self.next_number` is past `self.last`. Then `return None;`."
  - "Otherwise keep the ticket, `let ticket = self.next_number;`, move on with `self.next_number += 1;`, and give back `Some(ticket)`."
folder: /home/learner/lab/functions-as-values/tickets
setup: |
  @include shared/iterators.sh
checks:
  - name: next hands out the tickets in order, then None
    run: |
      sy-test /home/learner/lab/functions-as-values/tickets <<'RS'
      use tickets::TicketRoll;

      #[test]
      fn hands_out_in_order() {
          let mut roll = TicketRoll::new(41, 43);
          assert_eq!(roll.next(), Some(41));
          assert_eq!(roll.next(), Some(42));
          assert_eq!(roll.next(), Some(43));
          assert_eq!(roll.next(), None);
      }

      #[test]
      fn stays_empty() {
          let mut roll = TicketRoll::new(41, 42);
          roll.next();
          roll.next();
          assert_eq!(roll.next(), None);
          assert_eq!(roll.next(), None);
      }
      RS
    expect: ok
  - name: next is right for a roll of one ticket and a roll of none
    run: |
      sy-test /home/learner/lab/functions-as-values/tickets <<'RS'
      use tickets::TicketRoll;

      #[test]
      fn one_ticket() {
          let mut roll = TicketRoll::new(5, 5);
          assert_eq!(roll.next(), Some(5));
          assert_eq!(roll.next(), None);
      }

      #[test]
      fn no_tickets() {
          let mut roll = TicketRoll::new(7, 6);
          assert_eq!(roll.next(), None);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/functions-as-values/tickets
    expect: no warnings
solution: |
  cd /home/learner/lab/functions-as-values/tickets
  cat > src/lib.rs <<'RS'
  // A roll of numbered tickets, like the one at a deli counter.
  pub struct TicketRoll {
      pub next_number: u32,
      pub last: u32,
  }

  impl TicketRoll {
      // A roll of the tickets from first to last, both included.
      pub fn new(first: u32, last: u32) -> TicketRoll {
          TicketRoll { next_number: first, last }
      }

      // The next ticket, or None once the roll has run out.
      pub fn next(&mut self) -> Option<u32> {
          if self.next_number > self.last {
              return None;
          }
          let ticket = self.next_number;
          self.next_number += 1;
          Some(ticket)
      }
  }
  RS
  cargo build
```

```task
id: fix-up-next
title: Now playing, up next
goal: |
  `~/lab/functions-as-values/up_next` takes the first song off a playlist with `next` and says it is playing, then lists the songs that come after it. But it lists the first song again. Make the loop go on from where `songs` stopped, so that it prints:

      now playing: Intro
      up next: Blue Moon
      up next: Summertime
      up next: Outro

  with no warnings.
hints:
  - "`playlist.iter()` makes a new iterator, which starts again from the first song."
  - "`songs` remembers its place. Loop over it instead: `for song in songs`."
folder: /home/learner/lab/functions-as-values/up_next
setup: |
  @include shared/iterators.sh
checks:
  - name: The program plays Intro and lists the three songs after it
    run: sy-run /home/learner/lab/functions-as-values/up_next
    expect: |-
      now playing: Intro
      up next: Blue Moon
      up next: Summertime
      up next: Outro
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/functions-as-values/up_next
    expect: no warnings
solution: |
  cd /home/learner/lab/functions-as-values/up_next
  cat > src/main.rs <<'RS'
  fn main() {
      let playlist = vec!["Intro", "Blue Moon", "Summertime", "Outro"];
      let mut songs = playlist.iter();
      match songs.next() {
          Some(song) => println!("now playing: {}", song),
          None => println!("the playlist is empty"),
      }
      for song in songs {
          println!("up next: {}", song);
      }
  }
  RS
  cargo run
```

````mistakes Common mistakes with iterators
- **An iterator that is not `mut`.** Asking for the next item changes the iterator's place, so calling `next` on it needs `mut`:

  ```text
  error[E0596]: cannot borrow `player` as mutable, as it is not declared as mutable
   --> src/main.rs:4:22
    |
  4 |     println!("{:?}", player.next());
    |                      ^^^^^^ cannot borrow as mutable
    |
  help: consider changing this to be mutable
    |
  3 |     let mut player = songs.iter();
    |         +++
  ```

  A `for` loop over a fresh `songs.iter()` needs no `mut`; the loop does the asking.
- **Using an iterator after a `for` loop has taken it.** `for song in player` hands `player` to the loop, which uses it up:

  ```text
  error[E0382]: borrow of moved value: `player`
     --> src/main.rs:7:22
      |
    3 |     let mut player = songs.iter();
      |         ---------- move occurs because `player` has type `std::slice::Iter<'_, &str>`, which does not implement the `Copy` trait
    4 |     for song in player {
      |                 ------ `player` moved due to this implicit call to `.into_iter()`
  ...
    7 |     println!("{:?}", player.next());
      |                      ^^^^^^ value borrowed here after move
      |
      = note: a for loop advances the iterator for you, the result is stored in `song`
      = help: if you want to call `next` on a iterator within the loop, consider using `while let`
  ```

  `std::slice::Iter` is the type of the iterator `iter()` makes; the `'_` in it is detail you can skip. If you want to keep asking after the loop, use `while let Some(song) = player.next()`, which only borrows `player` each turn.
- **Starting again by accident.** `list.iter()` always makes a new iterator from the first item. To go on from where an iterator stopped, keep asking that same iterator. No error tells you this; the program prints an item twice, as in the second task.
- **Expecting an iterator to start again by itself.** One that has given `None` keeps giving `None`. Make a new one with `list.iter()` to walk the list again.
- **An endless range with nothing to stop it.** `for n in 5.. { }` never runs out of numbers. Put a `take(n)` after it, or a `break` inside the loop, as in the runaway loops of [[repetition]].
````

## Words from this lesson

- **iterator**: a value you can ask for the next item with `next`, which answers `Some(item)` until it runs out, then `None`.
- **`next`**: the method that asks an iterator for its next item and moves it on by one.
- **`iter()`**: makes an iterator that lends each item of a list, so the list is still yours afterwards.
- **`into_iter()`**: makes an iterator that hands out the items themselves, using up a vector.
- **adapter**: a method such as `take`, `skip`, `step_by`, `enumerate` or `rev` that makes a new iterator from another one.
- **lazy**: doing no work until asked; an iterator works out an item only when something asks for it.
