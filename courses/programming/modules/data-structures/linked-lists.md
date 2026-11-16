---
id: linked-lists
title: Linked lists
summary: "A linked list keeps each item in its own node, with a link to the next one, instead of side by side like a `Vec`. This lesson builds one with `Box`, walks it, adds and removes at the front with `take`, and compares it honestly with a `Vec`."
minutes: 40
objectives:
  - Describe a linked list as nodes that each hold an item and a link to the next
  - Build a linked list in Rust with Option and Box, and say why the Box is needed
  - Walk a list with while let, and add and remove at the front with take
  - Compare a linked list with a Vec by what each operation costs, and name the singly, doubly and circular kinds
sources:
  - title: The Rust Programming Language, Using Box to Point to Data on the Heap
    url: https://doc.rust-lang.org/book/ch15-01-box.html
  - title: The standard library, Option::take
    url: https://doc.rust-lang.org/std/option/enum.Option.html#method.take
  - title: The standard library, LinkedList
    url: https://doc.rust-lang.org/std/collections/struct.LinkedList.html
  - title: Hello Algo, Linked list
    url: https://www.hello-algo.com/en/chapter_array_and_linkedlist/linked_list/
resources:
  - title: Learning Rust With Entirely Too Many Linked Lists
    url: https://rust-unofficial.github.io/too-many-lists/
    kind: book
    note: A whole book of linked lists in Rust, for after the Rust course, including the doubly linked kind.
  - title: The rustc error index, E0072
    url: https://doc.rust-lang.org/error_codes/E0072.html
    kind: reference
    note: The recursive type error from this lesson, with the rule behind it.
---

## A treasure hunt

In a treasure hunt, each clue tells you where the next clue is hidden. You do not need a list of all the hiding
places: you only need the first clue, and each one leads to the next until the last one says "the treasure is
here". A **linked list** keeps data the same way. Each item knows only where the next item is, and the list itself
only knows where the first one is.

## The idea: nodes and links

A linked list is made of **nodes**. Each node holds one item and a **link** to the next node, or nothing if it is
the last. The list keeps a link to the first node, called the **head**:

```text
   head
    |
    v
  +-------------+------+     +-------------+------+     +---------------+------+
  | "Yesterday" | next-+---->| "Blackbird" | next-+---->| "Clair de Lune" | none |
  +-------------+------+     +-------------+------+     +---------------+------+
```

Compare it with a `Vec` from [[lists]], which keeps its items side by side in one block of memory. The nodes of a
linked list can be anywhere in memory; only the links tie them together:

```text
  a Vec:          [ "Yesterday" | "Blackbird" | "Clair de Lune" ]     one block

  a linked list:  "Blackbird"  . . .  "Yesterday"  . . . . . "Clair de Lune"
                   three separate nodes, each found through the link before it
```

That changes what things cost:

| Job | `Vec` | Linked list |
| --- | --- | --- |
| Get the item at position i | O(1): its place is worked out from i | O(i): follow i links from the head |
| Add or remove at the front | O(n): every item moves | O(1): change the head's link |
| Add or remove at the end | O(1) | O(n): walk to the end first |
| Memory per item | the item | the item and a link |

A linked list wins at the front, because adding a node there moves nothing: the new node links to the old first
node, and the head links to the new one. It loses at reaching into the middle, because there is no way to jump
there; you have to follow the links one by one.

## A node in Rust

A node is a struct, as in [[structs]]: the item, and the next node or nothing, which is an `Option` from
[[enums-and-options]]. Here is the first try:

```rust
struct Node {
    song: String,
    next: Option<Node>,
}

fn main() {
    let last = Node { song: String::from("Blackbird"), next: None };
    let first = Node { song: String::from("Yesterday"), next: Some(last) };
    println!("{}", first.song);
}
```

```console
$ cargo build
   Compiling playlist v0.1.0 (/home/learner/lab/data-structures/playlist)
error[E0072]: recursive type `Node` has infinite size
 --> src/main.rs:1:1
  |
1 | struct Node {
  | ^^^^^^^^^^^
2 |     song: String,
3 |     next: Option<Node>,
  |                  ---- recursive without indirection
  |
help: insert some indirection (e.g., a `Box`, `Rc`, or `&`) to break the cycle
  |
3 |     next: Option<Box<Node>>,
  |                  ++++    +

For more information about this error, try `rustc --explain E0072`.
error: could not compile `playlist` (bin "playlist") due to 1 previous error
```

A type that contains itself is a **recursive type**. Rust must know how many bytes every value takes before the
program runs, so that it can lay out stack frames, as in [[memory-and-ownership]]. A `Node` holds a `String` and
maybe a `Node`, which holds a `String` and maybe a `Node`, and so on forever: there is no size that fits. The help
says to break the chain with **indirection**: instead of holding the next node itself, hold its address, which is
always the same size. The tool for that is a `Box`.

## Box: one value on the heap

A **`Box`** is a pointer, as in [[memory-and-ownership]], to one value on the heap, and it owns that value.
`Box::new(value)` moves the value into a new block on the heap and gives back the box; when the box goes away, so
does the value. The box itself is just an address, 8 bytes on this machine, whatever it points to:

```rust
struct Node {
    song: String,
    next: Option<Box<Node>>,
}

fn main() {
    let length = Box::new(214);
    println!("{length} seconds, {} with the pause", *length + 2);
    println!("a Box takes {} bytes", std::mem::size_of_val(&length));

    let node = Node { song: String::from("Blackbird"), next: None };
    println!("{}: the Node takes {} bytes", node.song, std::mem::size_of_val(&node));
    println!("its next takes {} bytes", std::mem::size_of_val(&node.next));
}
```

```console
$ cargo run
   Compiling playlist v0.1.0 (/home/learner/lab/data-structures/playlist)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/playlist`
214 seconds, 216 with the pause
a Box takes 8 bytes
Blackbird: the Node takes 32 bytes
its next takes 8 bytes
```

- `{length}` prints the number in the box, and `*length` reaches through the box to the number, the same `*` as for
  a reference in [[memory-and-ownership]].
- A `Node` is now 32 bytes: 24 for the `String`, as you measured in [[memory-and-ownership]], and 8 for `next`.
- `next` is 8 bytes whether it is `None` or `Some`: Rust uses the address 0, which no real box ever has, to mean
  `None`, so the `Option` costs no extra room.

Now the size is known, and a node can link to another node. The type `Option<Box<Node>>` reads "maybe a box with a
node in it": `None` for the end of the list, `Some(box)` for a link.

## Building and walking a list

Build the list from the back, since each node needs the one after it to exist first, and put each node into a box
with `Box::new` as it goes into the `Some`. To visit every item, keep a reference to the current link and follow it
until it is `None`:

```rust
struct Node {
    song: String,
    next: Option<Box<Node>>,
}

fn main() {
    let third = Node { song: String::from("Clair de Lune"), next: None };
    let second = Node { song: String::from("Blackbird"), next: Some(Box::new(third)) };
    let first = Node { song: String::from("Yesterday"), next: Some(Box::new(second)) };
    let playlist = Some(Box::new(first));

    let mut current = &playlist;
    let mut position = 1;
    while let Some(node) = current {
        println!("{position}. {}", node.song);
        current = &node.next;
        position += 1;
    }
}
```

```console
$ cargo run
   Compiling playlist v0.1.0 (/home/learner/lab/data-structures/playlist)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/playlist`
1. Yesterday
2. Blackbird
3. Clair de Lune
```

- `playlist` is the head: `Some` with a box holding the first node.
- `current` is a borrowed look at one link, a `&Option<Box<Node>>`. It starts at the head.
- `while let Some(node) = current` runs as long as the link leads somewhere, with `node` borrowing that node. Its
  fields read through the box with a plain dot: `node.song`.
- `current = &node.next` moves on to the next link. At the last node, `next` is `None`, and the loop ends.

This walk is the pattern for nearly everything you do with a linked list: counting, searching, adding up. It is
also why reaching item i costs i steps.

## A playlist type with push and pop at the front

Wrap the head in a struct, and give it the operations a linked list is good at, adding and removing at the front.
They need one more tool. `take()`, a method on `Option`, takes the value out and leaves `None` in its place:

```rust
fn main() {
    let mut locker = Some(String::from("umbrella"));
    let taken = locker.take();
    println!("taken: {taken:?}, locker: {locker:?}");
    let again = locker.take();
    println!("taken: {again:?}, locker: {locker:?}");
}
```

```console
$ cargo run
   Compiling take v0.1.0 (/home/learner/lab/data-structures/take)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/take`
taken: Some("umbrella"), locker: None
taken: None, locker: None
```

Why that matters: a method with `&mut self` has only borrowed the struct, and you cannot move a field out of
something borrowed, since the owner would be left with a hole. `take` swaps in a `None` as it takes, so there is
never a hole. Here is the playlist:

```rust
struct Node {
    song: String,
    next: Option<Box<Node>>,
}

struct Playlist {
    head: Option<Box<Node>>,
}

impl Playlist {
    fn new() -> Playlist {
        Playlist { head: None }
    }

    fn push_front(&mut self, song: &str) {
        let old_head = self.head.take();
        let node = Node { song: song.to_string(), next: old_head };
        self.head = Some(Box::new(node));
    }

    fn pop_front(&mut self) -> Option<String> {
        match self.head.take() {
            None => None,
            Some(node) => {
                self.head = node.next;
                Some(node.song)
            }
        }
    }

    fn print(&self) {
        let mut current = &self.head;
        while let Some(node) = current {
            print!("{} -> ", node.song);
            current = &node.next;
        }
        println!("end");
    }
}

fn main() {
    let mut playlist = Playlist::new();
    playlist.print();
    for song in ["Clair de Lune", "Blackbird", "Yesterday"] {
        playlist.push_front(song);
        playlist.print();
    }
    println!("playing {:?}", playlist.pop_front());
    playlist.print();
}
```

```console
$ cargo run
   Compiling playlist v0.1.0 (/home/learner/lab/data-structures/playlist)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/playlist`
end
Clair de Lune -> end
Blackbird -> Clair de Lune -> end
Yesterday -> Blackbird -> Clair de Lune -> end
playing Some("Yesterday")
Blackbird -> Clair de Lune -> end
```

**push_front**, step by step:

```text
  before:          head --> [Blackbird] --> [Clair de Lune] --> none

  1. take the head:     old_head --> [Blackbird] --> [Clair de Lune] --> none
                        head is none
  2. new node:          [Yesterday | next = old_head]
  3. head = new node:   head --> [Yesterday] --> [Blackbird] --> [Clair de Lune] --> none
```

No node moved and none was copied. Whatever the length of the list, `push_front` does the same three steps: O(1).

**pop_front** takes the head out. If it was `None`, the list was empty. Otherwise the second node becomes the head,
and the first node's song is handed back. The first node's box is then no longer owned by anything, so Rust frees
it, as in [[memory-and-ownership]].

Each song pushed went in front of the others, so the playlist plays them in the opposite order to the array: the
front of a linked list behaves like the top of a stack. A linked list is one more way to build the stack of the
first lesson.

## Kinds of linked list

The list in this lesson is **singly linked**: each node links only to the next one, so you can walk it one way.
It is also **linear**: it has an end, where `next` is `None`. Two other kinds change one of those:

```text
  doubly linked: each node also links back to the one before it

  none <-- [Yesterday] <--> [Blackbird] <--> [Clair de Lune] --> none

  circular: the last node links back to the first, so there is no end

  +--> [Yesterday] --> [Blackbird] --> [Clair de Lune] --+
  |                                                       |
  +-------------------------------------------------------+
```

- A **doubly linked** list can be walked both ways, and can remove a node it is standing on without walking from
  the head to find the node before it. The price is a second link in every node. Rust's own
  `std::collections::LinkedList` is doubly linked.
- A **circular** list suits things that go round, such as players taking turns in a game or a playlist on repeat.
  A program walking it has to remember where it started, or it never stops.

Both are hard to build in Rust with `Box`, because a node in them is pointed to by two others, and a `Box` has
exactly one owner. [The Rust course's Smart pointers module](#/learn/rust/smart-pointers/rc) and the book in this
lesson's resources show how.

## When to use one

Linked lists are one of the oldest data structures, and every programmer should know how they work. In Rust they
are seldom the right choice. The standard library says so in its own documentation for `LinkedList`: "It is almost
always better to use `Vec` or `VecDeque` because array-based containers are generally faster, more memory
efficient, and make better use of CPU cache." The CPU is the processor, and its cache is a small, fast memory
inside it that holds copies of what it read last. The processor reads memory in chunks, so items side by side arrive
in the cache together, while a linked list makes it fetch each node from a different place. A `VecDeque` is also fast at the
front, which takes away the linked list's main advantage. Reach for a linked list when you need to keep splitting
and joining lists, and measure first.

## Check yourself

Read each program and work out what it prints before you pick an answer. All of them use this `Node`:

```rust
struct Node {
    item: i32,
    next: Option<Box<Node>>,
}
```

```rust
let mut head: Option<Box<Node>> = None;
for item in [1, 2, 3] {
    head = Some(Box::new(Node { item, next: head }));
}
let mut current = &head;
while let Some(node) = current {
    print!("{} ", node.item);
    current = &node.next;
}
println!();
```

```quiz
id: predict-push-front-order
question: What does the program above print?
options:
  - text: "`3 2 1`"
    correct: true
  - text: "`1 2 3`"
    why: "Each new node goes in front, with the old list as its `next`, so the last one added is first."
  - text: "`3`"
    why: "Each new node links to the old head, so nothing is lost; the walk visits all three."
explain: "`Node { item, next: head }` is `Node { item: item, next: head }`, the shorthand from [[structs]]. Each turn puts a node in front of the list so far."
```

```rust
let mut a = Some(5);
let b = a.take();
let c = a.take();
println!("{a:?} {b:?} {c:?}");
```

```quiz
id: predict-take-twice
question: What does the program above print?
options:
  - text: "`None Some(5) None`"
    correct: true
  - text: "`Some(5) Some(5) Some(5)`"
    why: "`take` moves the value out and leaves `None` behind, so it cannot be taken twice."
  - text: "`None Some(5) Some(5)`"
    why: "After the first `take`, `a` is `None`, so the second `take` gives `None`."
explain: "`take` hands over what was there and leaves `None` in its place."
```

```rust
// the list from the first program: 3, then 2, then 1
let mut steps = 0;
let mut current = &head;
while let Some(node) = current {
    steps += 1;
    if node.item == 1 {
        break;
    }
    current = &node.next;
}
println!("{steps}");
```

```quiz
id: predict-steps-to-find
question: What does the program above print?
options:
  - text: "`3`"
    correct: true
  - text: "`1`"
    why: "The list starts at 3. Finding the 1 means walking past the 3 and the 2 first."
  - text: "`0`"
    why: "`steps` goes up once for every node visited, including the one that matches."
explain: "To reach a node, a walk visits every node before it. Finding the last of n nodes takes n steps."
```

```quiz
id: why-box
question: "Why does `struct Node { item: i32, next: Option<Node> }` not build?"
options:
  - text: A Node would contain a Node, which contains a Node, so it has no size Rust can work out
    correct: true
  - text: "`Option` cannot hold a struct"
    why: "`Option<Box<Node>>` holds one fine, and so can `Option<String>`. The problem is a type inside itself."
  - text: "Structs cannot have a field that might be `None`"
    why: "They can. The problem is the size: a `Box` makes it 8 bytes."
explain: "E0072, recursive type has infinite size. A `Box` stores the next node on the heap and keeps only its address, which has a fixed size."
```

```quiz
id: list-or-vec
question: A program reads item number 5,000 of a list many times a second. Which fits better?
options:
  - text: A Vec, because it reaches any position in one step
    correct: true
  - text: A linked list, because it never moves its items
    why: Not moving helps at the front. Reaching position 5,000 means following 5,000 links.
  - text: Either; they cost the same
    why: "A `Vec` works out where item 5,000 is; a linked list has to walk there."
explain: "Indexing a `Vec` is O(1), and reaching position i in a linked list is O(i)."
```

## Practice

**Prepare the sandbox for this task** makes `train`, `songs` and `turn_around` in `~/lab/data-structures`, if they
are not there yet.

```task
id: fix-train
title: Couple the carriages with a Box
goal: |
  `~/lab/data-structures/train` describes a train as a linked list of carriages, each coupled to the one behind
  it, but it does not build: `Carriage` is a recursive type. Make `next` a box, and put every carriage that goes
  into a `Some` into a box too, so that `cargo run` prints:

      engine
      coach
      guard's van
      3 carriages

  with no warnings.
hints:
  - "rustc's help shows the new type: `next: Option<Box<Carriage>>`."
  - "Then every `Some(carriage)` needs `Some(Box::new(carriage))`, the head `train` too. Build again after each change and read the next error."
folder: /home/learner/lab/data-structures/train
setup: |
  @include shared/linked-lists.sh
checks:
  - name: The program prints each carriage and the count
    run: sy-run /home/learner/lab/data-structures/train
    expect: |-
      engine
      coach
      guard's van
      3 carriages
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/data-structures/train
    expect: no warnings
solution: |
  cd /home/learner/lab/data-structures/train
  cat > src/main.rs <<'RS'
  // each carriage is coupled to the one behind it, and the last one to nothing
  struct Carriage {
      name: String,
      next: Option<Box<Carriage>>,
  }

  fn main() {
      let guard = Carriage { name: String::from("guard's van"), next: None };
      let coach = Carriage { name: String::from("coach"), next: Some(Box::new(guard)) };
      let engine = Carriage { name: String::from("engine"), next: Some(Box::new(coach)) };
      let train = Some(Box::new(engine));

      let mut count = 0;
      let mut current = &train;
      while let Some(carriage) = current {
          println!("{}", carriage.name);
          count += 1;
          current = &carriage.next;
      }
      println!("{count} carriages");
  }
  RS
  cargo run
```

```task
id: playlist-len-contains
title: Count and search a playlist
goal: |
  `~/lab/data-structures/songs` is a library package with the lesson's `Playlist`, a linked list of songs with
  `new` and `push_front` written. Replace the two `todo!(...)`s:

  - `len()` returns how many songs the playlist has: 0 for a new one.
  - `contains(song)` returns `true` if the playlist has that song, and `false` if not, or if it is empty.

  Both walk the list from the head, as the lesson's `print` does.
hints:
  - "Start with `let mut current = &self.head;` and loop with `while let Some(node) = current { ... current = &node.next; }`."
  - "`node.song == song` compares a `String` with a `&str`. `return true;` leaves the loop and the function as soon as the song is found."
folder: /home/learner/lab/data-structures/songs
setup: |
  @include shared/linked-lists.sh
checks:
  - name: len counts the songs
    run: |
      sy-test /home/learner/lab/data-structures/songs <<'RS'
      use songs::Playlist;
      #[test]
      fn counts() {
          let mut p = Playlist::new();
          assert_eq!(p.len(), 0);
          p.push_front("Clair de Lune");
          assert_eq!(p.len(), 1);
          p.push_front("Blackbird");
          p.push_front("Yesterday");
          assert_eq!(p.len(), 3);
      }
      RS
    expect: ok
  - name: contains finds songs anywhere in the list, and only those
    run: |
      sy-test /home/learner/lab/data-structures/songs <<'RS'
      use songs::Playlist;
      #[test]
      fn finds() {
          let mut p = Playlist::new();
          assert!(!p.contains("Blackbird"));
          for song in ["Clair de Lune", "Blackbird", "Yesterday"] {
              p.push_front(song);
          }
          assert!(p.contains("Yesterday"));
          assert!(p.contains("Blackbird"));
          assert!(p.contains("Clair de Lune"));
          assert!(!p.contains("Help"));
          assert!(!p.contains("blackbird"));
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/data-structures/songs
    expect: no warnings
solution: |
  cd /home/learner/lab/data-structures/songs
  cat > src/lib.rs <<'RS'
  struct Node {
      song: String,
      next: Option<Box<Node>>,
  }

  // A playlist kept as a linked list: the head is the first song, and each song links to the next.
  pub struct Playlist {
      head: Option<Box<Node>>,
  }

  impl Playlist {
      pub fn new() -> Playlist {
          Playlist { head: None }
      }

      // Adds a song in front of the others.
      pub fn push_front(&mut self, song: &str) {
          let old_head = self.head.take();
          self.head = Some(Box::new(Node { song: song.to_string(), next: old_head }));
      }

      // How many songs the playlist has.
      pub fn len(&self) -> usize {
          let mut count = 0;
          let mut current = &self.head;
          while let Some(node) = current {
              count += 1;
              current = &node.next;
          }
          count
      }

      // Whether the playlist has this song in it.
      pub fn contains(&self, song: &str) -> bool {
          let mut current = &self.head;
          while let Some(node) = current {
              if node.song == song {
                  return true;
              }
              current = &node.next;
          }
          false
      }
  }
  RS
```

```task
id: reverse-playlist
title: Turn a playlist around
optional: true
goal: |
  `~/lab/data-structures/turn_around` has the same `Playlist`, with a `songs()` method that lists the songs in order.
  Replace the `todo!(...)` in `reverse()` so that it turns the list around: the last song becomes the first. Do it
  by changing the links, the way a real linked list does: no new node (no `Box::new` in `reverse`) and no copied
  song (no `clone`).

  The idea: take the nodes off the front one by one, and push each onto the front of a second, growing list. The
  first node taken ends up last.

      start:   done = none                          rest = [a] -> [b] -> [c]
      step 1:  done = [a]                           rest = [b] -> [c]
      step 2:  done = [b] -> [a]                    rest = [c]
      step 3:  done = [c] -> [b] -> [a]             rest = none
      end:     the head is done
hints:
  - "`let mut done = None;` and `let mut rest = self.head.take();` start the two lists."
  - "`while let Some(mut node) = rest` takes the box of the first node of `rest`, ready to change. Inside: `rest = node.next.take();`, then `node.next = done;`, then `done = Some(node);`."
  - "After the loop, `self.head = done;`."
folder: /home/learner/lab/data-structures/turn_around
setup: |
  @include shared/linked-lists.sh
checks:
  - name: reverse turns the playlist around, and back again
    run: |
      sy-test /home/learner/lab/data-structures/turn_around <<'RS'
      use turn_around::Playlist;
      #[test]
      fn turns_around() {
          let mut p = Playlist::new();
          for song in ["Clair de Lune", "Blackbird", "Yesterday"] {
              p.push_front(song);
          }
          assert_eq!(p.songs(), vec!["Yesterday", "Blackbird", "Clair de Lune"]);
          p.reverse();
          assert_eq!(p.songs(), vec!["Clair de Lune", "Blackbird", "Yesterday"]);
          p.reverse();
          assert_eq!(p.songs(), vec!["Yesterday", "Blackbird", "Clair de Lune"]);
      }
      #[test]
      fn short_lists() {
          let mut empty = Playlist::new();
          empty.reverse();
          assert!(empty.songs().is_empty());
          let mut one = Playlist::new();
          one.push_front("Help");
          one.reverse();
          assert_eq!(one.songs(), vec!["Help"]);
      }
      RS
    expect: ok
  - name: reverse makes no new node and copies no song
    run: |
      grep -c 'Box::new' /home/learner/lab/data-structures/turn_around/src/lib.rs
      grep -c 'clone' /home/learner/lab/data-structures/turn_around/src/lib.rs
      grep -c 'todo!' /home/learner/lab/data-structures/turn_around/src/lib.rs
    expect: |-
      1
      1
      0
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/data-structures/turn_around
    expect: no warnings
solution: |
  cd /home/learner/lab/data-structures/turn_around
  cat > src/lib.rs <<'RS'
  struct Node {
      song: String,
      next: Option<Box<Node>>,
  }

  // A playlist kept as a linked list: the head is the first song, and each song links to the next.
  pub struct Playlist {
      head: Option<Box<Node>>,
  }

  impl Playlist {
      pub fn new() -> Playlist {
          Playlist { head: None }
      }

      // Adds a song in front of the others.
      pub fn push_front(&mut self, song: &str) {
          let old_head = self.head.take();
          self.head = Some(Box::new(Node { song: song.to_string(), next: old_head }));
      }

      // The songs from the first to the last.
      pub fn songs(&self) -> Vec<String> {
          let mut all = Vec::new();
          let mut current = &self.head;
          while let Some(node) = current {
              all.push(node.song.clone());
              current = &node.next;
          }
          all
      }

      // Turns the playlist around, so the last song becomes the first, by changing the links:
      // no song is copied and no new node is made.
      pub fn reverse(&mut self) {
          let mut done = None;
          let mut rest = self.head.take();
          while let Some(mut node) = rest {
              rest = node.next.take();
              node.next = done;
              done = Some(node);
          }
          self.head = done;
      }
  }
  RS
```

```mistakes Common mistakes
- **A node that holds the next node itself.** `next: Option<Node>` gives
  ``error[E0072]: recursive type `Node` has infinite size``. Hold the next node in a box: `Option<Box<Node>>`.
- **Forgetting `Box::new` when linking.** With the type fixed, `next: Some(last)` gives
  ``error[E0308]: mismatched types`` with ``expected `Box<Node>`, found `Node` `` and the help
  ``store this in the heap by calling `Box::new` ``: write `Some(Box::new(last))`.
- **Moving the head out of a borrowed list.** `let old_head = self.head;` in a `&mut self` method gives
  ``error[E0507]: cannot move out of `self.head` which is behind a mutable reference``. Its help suggests borrowing
  or cloning, but neither is what you want: `self.head.take()` moves the head out and leaves `None` behind.
- **Walking without moving on.** A `while let Some(node) = current` loop that never sets `current = &node.next`
  looks at the first node forever. Every walk ends with that line.
- **Using a linked list where a Vec would do.** It builds and works, and it is slower to walk and to index than a
  `Vec`. Choose a linked list for its fast front, not by habit.
```

## Words from this lesson

- **linked list**: a list whose items are kept in separate nodes, each linking to the next.
- **node**: one piece of a linked structure, holding an item and links to other nodes.
- **link**: a node's way to the next node; in Rust, an `Option<Box<Node>>`.
- **head**: the link to the first node of a linked list.
- **recursive type**: a type that contains a value of its own type, which needs a box to have a size.
- **indirection**: holding the address of a value instead of the value itself.
- **`Box`**: a pointer to one value on the heap, which owns that value; `Box::new(value)` makes one.
- **`take()`**: takes the value out of an `Option` and leaves `None` in its place.
- **singly linked** and **doubly linked**: each node links to the next only, or to the next and the one before.
- **linear** and **circular**: the last node links to nothing, or back to the first.
