---
id: binary-search-trees
title: Binary search trees
summary: "A binary search tree keeps every smaller key to the left and every larger key to the right, so a search halves what is left at each step, as binary search does, and new keys go in without moving the others. This lesson builds one with recursive functions, walks it in order, and shows why its shape matters."
minutes: 40
objectives:
  - Name the parts of a tree, root, child, leaf, subtree and height, and tell binary trees from trees with any number of children
  - Search and insert in a binary search tree, by hand and with recursive functions
  - Visit every key in order with an in-order traversal, and say what pre-order gives
  - Explain why a tree built from sorted keys is slow, and what a balanced tree does about it
sources:
  - title: Hello Algo, Binary search tree
    url: https://www.hello-algo.com/en/chapter_tree/binary_search_tree/
  - title: Hello Algo, Binary tree traversal
    url: https://www.hello-algo.com/en/chapter_tree/binary_tree_traversal/
  - title: The standard library, BTreeMap
    url: https://doc.rust-lang.org/std/collections/struct.BTreeMap.html
  - title: The Rust Reference, Type aliases
    url: https://doc.rust-lang.org/reference/items/type-aliases.html
resources:
  - title: VisuAlgo, Binary search tree
    url: https://visualgo.net/en/bst
    kind: tool
    note: Insert and search keys in a tree you can watch, and switch it to an AVL tree to see balancing.
  - title: Hello Algo, AVL tree
    url: https://www.hello-algo.com/en/chapter_tree/avl_tree/
    kind: guide
    note: How a tree keeps itself balanced with rotations, the part this lesson explains without building.
---

## Keeping a catalogue in order

A library gives every book a catalogue number and wants to answer one question fast: is book 4127 on the shelves?
In [[searching-and-sorting]] you answered that with binary search on a sorted list: look at the middle, then throw
away the half that cannot hold the number. But the library buys new books every day, and keeping a list sorted
means shifting every larger number along to make room for each new one. A **binary search tree** keeps the speed
of binary search and lets new keys in without moving anything.

## Trees

You met the word in the lesson on priority queues: a **tree** is a set of nodes joined from the top down. Here are
all the words for its parts, on a tree of catalogue numbers:

```text
                   50            <- the root: the one node with no parent
                /      \
              30        70       <- 30 and 70 are the children of 50, and 50 is their parent
             /  \      /  \
           20    40  60    80    <- leaves: nodes with no children

  the subtree of 30:   30          the height of the whole tree: 3
                      /  \         (the nodes on the longest path from the root down)
                    20    40
```

- The **root** is the node at the top. Every other node has exactly one **parent**, the node just above it, and may
  have **children** below it. A node with no children is a **leaf**.
- Any node and everything below it is a tree too, called a **subtree**. Each node of a binary tree has a **left
  subtree** and a **right subtree**, either of which may be empty.
- The **height** of a tree is the number of nodes on its longest path from the root down to a leaf: 3 here. An
  empty tree has height 0.

A **binary tree** gives each node at most two children. Trees in general can have any number, and are then called
**n-ary trees**. The folders on a computer are one: a folder can hold any number of folders.

```text
  home
   +-- photos
   |    +-- 2025
   |    +-- 2026
   +-- music
   +-- letters
        +-- bank
```

A tree has no loops: you can never walk down from a node and arrive back at it. That is what separates it from the
graphs of the next lesson.

## The rule of a binary search tree

A binary search tree, or BST, is a binary tree that keeps one rule at every node:

- every key in its left subtree is smaller than its key, and
- every key in its right subtree is larger.

The tree above keeps it: everything under 30 on the left is smaller than 30, everything on the right of 50 is
larger than 50, and so on at every node. A key appears at most once.

**Searching** follows the rule down from the root. Compare the key you want with the node's key: if they are
equal, it is found; if yours is smaller, it can only be on the left; if larger, only on the right. Reaching an
empty subtree means it is not in the tree:

```text
  find 60:  50: 60 is larger, go right
            70: 60 is smaller, go left
            60: found, in 3 steps

  find 65:  50: larger, go right
            70: smaller, go left
            60: larger, go right
            empty: 65 is not in the tree
```

Each step throws away a whole subtree, as each step of binary search threw away half the list.

**Inserting** a key searches for it, and where the search falls off the tree, the new key goes in as a new leaf. To
insert 65, the search above reaches the empty right subtree of 60, so 65 becomes the right child of 60. Nothing
else moves.

## A tree in Rust

A node holds a key and two subtrees, and a subtree is either empty or a box holding a node: `Option<Box<Node>>`,
exactly the link of the linked list, but two of them. Writing that type three times gets long, so give it a
shorter name. A **type alias** is a second name for a type: `type Tree = Option<Box<Node>>;` means that `Tree` and
`Option<Box<Node>>` are the same type, written two ways.

Each operation is a function that calls itself on a subtree, as in [[recursion]]. The base case is the empty tree;
the recursive case goes left or right:

```rust
struct Node {
    key: u32,
    left: Tree,
    right: Tree,
}

type Tree = Option<Box<Node>>;

fn insert(tree: &mut Tree, key: u32) {
    match tree {
        None => *tree = Some(Box::new(Node { key, left: None, right: None })),
        Some(node) => {
            if key < node.key {
                insert(&mut node.left, key);
            } else if key > node.key {
                insert(&mut node.right, key);
            }
        }
    }
}

fn contains(tree: &Tree, key: u32) -> bool {
    match tree {
        None => false,
        Some(node) => {
            if key == node.key {
                true
            } else if key < node.key {
                contains(&node.left, key)
            } else {
                contains(&node.right, key)
            }
        }
    }
}

fn print_in_order(tree: &Tree) {
    if let Some(node) = tree {
        print_in_order(&node.left);
        print!("{} ", node.key);
        print_in_order(&node.right);
    }
}

fn main() {
    let mut shelf: Tree = None;
    for book in [50, 30, 70, 20, 40, 60, 80] {
        insert(&mut shelf, book);
    }
    for book in [60, 65, 20, 90] {
        println!("{book}: {}", contains(&shelf, book));
    }
    insert(&mut shelf, 65);
    println!("65 after inserting it: {}", contains(&shelf, 65));
    print_in_order(&shelf);
    println!();
}
```

```console
$ cargo run
   Compiling shelf v0.1.0 (/home/learner/lab/data-structures/shelf)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.12s
     Running `target/debug/shelf`
60: true
65: false
20: true
90: false
65 after inserting it: true
20 30 40 50 60 65 70 80
```

`insert` takes `&mut Tree`, a changeable loan of a subtree, as in [[memory-and-ownership]]:

- `None =>` is the base case: this is where the search fell off the tree. `*tree = ...` writes through the loan,
  replacing the empty subtree with a box holding a new leaf.
- `Some(node) =>` is the recursive case. `node` is a changeable loan of the box, and its fields read through it with
  a dot. `insert(&mut node.left, key)` lends the left subtree to the next call, one level down.
- A key equal to `node.key` matches neither `if`, so a key that is already there is not inserted twice.

`contains` only reads, so a plain `&Tree` is enough. Each call either answers or hands the question to one
subtree, so a search makes one call per level it goes down.

`main` inserts the seven books in the order that builds the tree drawn above. 65 is not there until it is
inserted, and 90 never is.

## Visiting every node: traversals

Visiting every node of a tree once is a **traversal**. A list has one natural order; a tree has several, depending
on when each node is visited compared with its subtrees.

`print_in_order` is an **in-order traversal**: the left subtree first, then the node, then the right subtree. In a
binary search tree, everything smaller than a node is on its left and everything larger on its right, so in-order
visits the keys smallest first. That is why the last line of output came out sorted: `20 30 40 50 60 65 70 80`.

A **pre-order traversal** visits the node first, then its left subtree, then its right. For the program's shelf,
with 65 inserted, that is `50 30 20 40 70 60 65 80`: the root comes first, and each parent before its children. Inserting the keys in
pre-order into an empty tree builds the same tree again, so pre-order is the order to save a tree in. A
**post-order traversal**, both subtrees and then the node, visits every child before its parent, which suits jobs
like adding up the size of each folder from the folders inside it.

## The shape of a tree

The same keys can make very different trees. Insert 10, 20, 30, 40, 50, 60 and 70 in that order: each key is
larger than all before it, so each one goes to the right of the last, and the "tree" is a line:

```text
  inserted in order 10, 20, ..., 70:        inserted as 40, 20, 60, 10, 30, 50, 70:

  10                                                    40
    \                                                /      \
     20                                            20        60
       \                                          /  \      /  \
        30                                      10    30  50    70
          \
           40           height 7                                  height 3
             \
              50
                \
                 60
                   \
                    70
```

The program below builds both, with a function `steps` that counts the nodes a search visits:

```rust
fn steps(tree: &Tree, key: u32) -> u32 {
    match tree {
        None => 0,
        Some(node) => {
            if key == node.key {
                1
            } else if key < node.key {
                1 + steps(&node.left, key)
            } else {
                1 + steps(&node.right, key)
            }
        }
    }
}

fn main() {
    let mut sorted: Tree = None;
    for key in [10, 20, 30, 40, 50, 60, 70] {
        insert(&mut sorted, key);
    }
    let mut mixed: Tree = None;
    for key in [40, 20, 60, 10, 30, 50, 70] {
        insert(&mut mixed, key);
    }
    println!("nodes visited:");
    for key in [10, 40, 70] {
        println!("find {key}: {} in the first tree, {} in the second", steps(&sorted, key), steps(&mixed, key));
    }
    println!("both have 70: {} {}", contains(&sorted, 70), contains(&mixed, 70));
}
```

```console
$ cargo run
   Compiling shape v0.1.0 (/home/learner/lab/data-structures/shape)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.08s
     Running `target/debug/shape`
nodes visited:
find 10: 1 in the first tree, 3 in the second
find 40: 4 in the first tree, 1 in the second
find 70: 7 in the first tree, 3 in the second
both have 70: true true
```

(The program has the same `Node`, `Tree`, `insert` and `contains` as the one before.) Both trees give the right
answers, but in the first, finding 70 visits all seven nodes: it is a linked list with extra steps. A search
visits at most one node per level, so it costs as many steps as the tree's height:

- A tree as bushy as possible, with every level full, holds about 2 to the power h keys in h levels, so its height is
  about log₂ n: 20 levels for a million keys. Search and insert are then O(log n).
- A tree built from sorted keys has height n: O(n), as slow as walking a list.

Real programs often insert keys in sorted order, such as dates or order numbers, so a plain binary search tree is
risky. A **balanced tree** keeps its height close to log₂ n whatever order the keys arrive in. After each insert,
it checks whether one side has grown much taller than the other, and if so it **rotates**: it rearranges a few
nodes, keeping the left-smaller, right-larger rule, so that the tree is bushy again. AVL trees and red-black trees
are two famous kinds. You will not build one in this course; the resources show how.

You have used one already. `BTreeMap`, from [[maps-and-sets]], is a **B-tree**: a balanced search tree whose nodes
each hold several keys instead of one, which suits the way memory is read. Its keys come out in order because it
does an in-order traversal, and it never becomes a line.

| Job | Sorted `Vec` | Binary search tree, balanced | Binary search tree, a line |
| --- | --- | --- | --- |
| Find a key | O(log n), binary search | O(log n) | O(n) |
| Insert a key | O(n), shift the larger keys | O(log n) | O(n) |
| List the keys in order | O(n) | O(n), in-order | O(n) |

## Check yourself

Read each program and work out what it prints before you pick an answer. They use the lesson's `insert`,
`contains` and `steps`, and this `print_pre_order`:

```rust
fn print_pre_order(tree: &Tree) {
    if let Some(node) = tree {
        print!("{} ", node.key);
        print_pre_order(&node.left);
        print_pre_order(&node.right);
    }
}
```

```rust
let mut tree: Tree = None;
for key in [8, 3, 10, 1, 6] {
    insert(&mut tree, key);
}
print_in_order(&tree);
println!();
print_pre_order(&tree);
println!();
```

```quiz
id: predict-traversals
question: What does the program above print?
options:
  - text: "`1 3 6 8 10` and then `8 3 1 6 10`"
    correct: true
  - text: "`8 3 10 1 6` and then `8 3 1 6 10`"
    why: "In-order does not give insertion order. In a search tree it gives the keys smallest first."
  - text: "`1 3 6 8 10` and then `1 3 6 8 10`"
    why: "Pre-order visits each node before its subtrees, so the root, 8, comes first."
explain: "8 is the root, 3 and 10 its children, and 1 and 6 the children of 3. In-order is sorted; pre-order starts at the root and goes down the left side first."
```

```rust
let mut t: Tree = None;
for key in [5, 2, 8, 1, 9, 7] {
    insert(&mut t, key);
}
println!("{} {}", steps(&t, 7), steps(&t, 4));
```

```quiz
id: predict-steps
question: What does the program above print?
options:
  - text: "`3 2`"
    correct: true
  - text: "`6 6`"
    why: "A search visits one node per level, not every node: 7 is found by way of 5 and 8."
  - text: "`3 0`"
    why: "A search for a missing key still visits the nodes on its way down: 5, then 2, then an empty subtree."
explain: "7: 5, larger, go right; 8, smaller, go left; 7, found: 3 nodes. 4: 5, smaller, go left; 2, larger, go right; empty: 2 nodes."
```

```rust
let mut dup: Tree = None;
for key in [4, 4, 2, 4] {
    insert(&mut dup, key);
}
print_in_order(&dup);
println!("| {}", contains(&dup, 3));
```

```quiz
id: predict-duplicates
question: What does the program above print?
options:
  - text: "`2 4 | false`"
    correct: true
  - text: "`2 4 4 4 | false`"
    why: "`insert` does nothing when the key is equal to a node's key, so each key is in the tree once."
  - text: "`4 2 | false`"
    why: "In-order visits the left subtree first, and 2 is left of 4."
explain: "Like a set, a binary search tree holds each key at most once."
```

```quiz
id: where-does-45-go
question: "In the lesson's tree (50 at the root, 30 and 70 below it, then 20, 40, 60 and 80), where does `insert` put 45?"
options:
  - text: As the right child of 40
    correct: true
  - text: As the left child of 50
    why: "50 already has a left child, 30. The search goes on down until it finds an empty place."
  - text: Between 40 and 50, moving 40 down
    why: A binary search tree never moves existing nodes on insert; the new key always becomes a leaf.
explain: "50: smaller, go left. 30: larger, go right. 40: larger, go right. Empty: 45 goes there."
```

```quiz
id: sorted-insert-height
question: You insert the numbers 1 to 1,000, in order, into an empty binary search tree that does not balance itself. What is its height?
options:
  - text: "1,000"
    correct: true
  - text: About 10
    why: That would be a balanced tree. Each new number is larger than all the others, so it goes right of the last one.
  - text: "500"
    why: Nothing ever goes left, so every node is on one path.
explain: Sorted keys make a line, and a search then takes up to 1,000 steps. A balanced tree, such as BTreeMap's, stays about 10 levels high.
```

## Practice

**Prepare the sandbox for this task** makes `catalogue` and `tree_tools` in `~/lab/data-structures`, if they are
not there yet.

```task
id: fix-search
title: Search the right way
goal: |
  `~/lab/data-structures/catalogue` puts seven books in a binary search tree and then looks for six. It finds book
  50 and says the other books are not there. Its `insert` is right, but its `contains` goes the wrong way at each
  node. Fix `contains`, so that `cargo run` prints:

      50: on the shelf
      20: on the shelf
      40: on the shelf
      60: on the shelf
      80: on the shelf
      45: not here

  with no warnings.
hints:
  - "Trace a search for 20 by hand. At 50, 20 is smaller, so which side can it be on?"
  - "Smaller keys are in the left subtree: `key < node.key` goes with `&node.left`."
folder: /home/learner/lab/data-structures/catalogue
setup: |
  @include shared/binary-search-trees.sh
checks:
  - name: The program finds every book on the shelf, and not 45
    run: sy-run /home/learner/lab/data-structures/catalogue
    expect: |-
      50: on the shelf
      20: on the shelf
      40: on the shelf
      60: on the shelf
      80: on the shelf
      45: not here
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/data-structures/catalogue
    expect: no warnings
solution: |
  cd /home/learner/lab/data-structures/catalogue
  cat > src/main.rs <<'RS'
  struct Node {
      key: u32,
      left: Tree,
      right: Tree,
  }

  // a binary search tree: smaller keys to the left, larger to the right
  type Tree = Option<Box<Node>>;

  fn insert(tree: &mut Tree, key: u32) {
      match tree {
          None => *tree = Some(Box::new(Node { key, left: None, right: None })),
          Some(node) => {
              if key < node.key {
                  insert(&mut node.left, key);
              } else if key > node.key {
                  insert(&mut node.right, key);
              }
          }
      }
  }

  // whether the shelf has the book with this catalogue number
  fn contains(tree: &Tree, key: u32) -> bool {
      match tree {
          None => false,
          Some(node) => {
              if key == node.key {
                  true
              } else if key < node.key {
                  contains(&node.left, key)
              } else {
                  contains(&node.right, key)
              }
          }
      }
  }

  fn main() {
      let mut shelf: Tree = None;
      for book in [50, 30, 70, 20, 40, 60, 80] {
          insert(&mut shelf, book);
      }
      for book in [50, 20, 40, 60, 80, 45] {
          if contains(&shelf, book) {
              println!("{book}: on the shelf");
          } else {
              println!("{book}: not here");
          }
      }
  }
  RS
  cargo run
```

```task
id: in-order-and-height
title: List and measure a tree
goal: |
  `~/lab/data-structures/tree_tools` is a library package with the lesson's `Node`, `Tree` and `insert`. Replace
  the two `todo!(...)`s with recursive functions:

  - `in_order(tree)` returns every key in the tree, smallest first, in a `Vec`. For the keys 50, 30, 70, 20, 40
    inserted in that order it is `[20, 30, 40, 50, 70]`; for an empty tree, an empty `Vec`.
  - `height(tree)` returns the number of nodes on the longest path from the root down to a leaf: 0 for an empty
    tree, 1 for a single node, 3 for the lesson's tree of seven books, and 5 for the keys 1 to 5 inserted in order.
hints:
  - "For `in_order`, make a `Vec`, and fill it with a helper that does the lesson's in-order walk but pushes instead of printing: `fn collect(tree: &Tree, keys: &mut Vec<u32>)`, with `collect(&node.left, keys); keys.push(node.key); collect(&node.right, keys);`."
  - "For `height`, the empty tree is the base case, 0. A node's height is 1 more than the taller of its two subtrees."
  - "`a.max(b)` gives the larger of two numbers: `1 + height(&node.left).max(height(&node.right))`."
folder: /home/learner/lab/data-structures/tree_tools
setup: |
  @include shared/binary-search-trees.sh
checks:
  - name: in_order lists the keys smallest first
    run: |
      sy-test /home/learner/lab/data-structures/tree_tools <<'RS'
      use tree_tools::{in_order, insert, Tree};
      fn build(keys: &[u32]) -> Tree {
          let mut tree: Tree = None;
          for key in keys {
              insert(&mut tree, *key);
          }
          tree
      }
      #[test]
      fn sorted() {
          assert_eq!(in_order(&build(&[50, 30, 70, 20, 40])), vec![20, 30, 40, 50, 70]);
          assert_eq!(in_order(&build(&[5, 9, 1, 7, 3, 8, 2])), vec![1, 2, 3, 5, 7, 8, 9]);
          assert_eq!(in_order(&build(&[4, 4, 4])), vec![4]);
      }
      #[test]
      fn empty() {
          assert!(in_order(&None).is_empty());
      }
      RS
    expect: ok
  - name: height counts the nodes on the longest path down
    run: |
      sy-test /home/learner/lab/data-structures/tree_tools <<'RS'
      use tree_tools::{height, insert, Tree};
      fn build(keys: &[u32]) -> Tree {
          let mut tree: Tree = None;
          for key in keys {
              insert(&mut tree, *key);
          }
          tree
      }
      #[test]
      fn heights() {
          assert_eq!(height(&None), 0);
          assert_eq!(height(&build(&[8])), 1);
          assert_eq!(height(&build(&[50, 30, 70, 20, 40, 60, 80])), 3);
          assert_eq!(height(&build(&[1, 2, 3, 4, 5])), 5);
          assert_eq!(height(&build(&[50, 30, 70, 20, 10])), 4);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/data-structures/tree_tools
    expect: no warnings
solution: |
  cd /home/learner/lab/data-structures/tree_tools
  cat > src/lib.rs <<'RS'
  #[derive(Debug)]
  pub struct Node {
      key: u32,
      left: Tree,
      right: Tree,
  }

  // A binary search tree: smaller keys to the left, larger to the right.
  pub type Tree = Option<Box<Node>>;

  // Puts `key` in its place in the tree; a key that is already there is left alone.
  pub fn insert(tree: &mut Tree, key: u32) {
      match tree {
          None => *tree = Some(Box::new(Node { key, left: None, right: None })),
          Some(node) => {
              if key < node.key {
                  insert(&mut node.left, key);
              } else if key > node.key {
                  insert(&mut node.right, key);
              }
          }
      }
  }

  // Every key in the tree, smallest first.
  pub fn in_order(tree: &Tree) -> Vec<u32> {
      let mut keys = Vec::new();
      collect(tree, &mut keys);
      keys
  }

  fn collect(tree: &Tree, keys: &mut Vec<u32>) {
      if let Some(node) = tree {
          collect(&node.left, keys);
          keys.push(node.key);
          collect(&node.right, keys);
      }
  }

  // How many nodes the longest path from the root down to a leaf has: 0 for an empty tree.
  pub fn height(tree: &Tree) -> usize {
      match tree {
          None => 0,
          Some(node) => 1 + height(&node.left).max(height(&node.right)),
      }
  }
  RS
```

```mistakes Common mistakes
- **Inserting through a plain loan.** `fn insert(tree: &Tree, key: u32)` gives
  ``error[E0594]: cannot assign to `*tree`, which is behind a `&` reference``, and E0596 for each `&mut node.left`.
  Inserting changes the tree, so it takes `&mut Tree`.
- **Forgetting `&mut` at the call.** `insert(shelf, book)` gives ``error[E0308]: mismatched types`` with
  ``expected `&mut Option<Box<Node>>`, found `Option<Box<Node>>` ``. Lend the tree: `insert(&mut shelf, book)`.
  The message spells out the type alias, since `Tree` is only another name for it.
- **Leaving out the base case.** A `match` with only a `Some(node)` arm gives
  ``error[E0004]: non-exhaustive patterns: `&None` not covered``. The empty tree is where every search and every
  insert ends, so it needs its own arm.
- **Going the wrong way.** Sending a smaller key right builds and runs, and finds almost nothing. Smaller is left,
  larger is right, in `insert` and `contains` alike.
- **Expecting a tree to stay fast by itself.** Inserting keys in sorted order builds a line, and every search walks
  it. Use `BTreeMap` or `BTreeSet` when the order of arrival is not under your control.
```

## Words from this lesson

- **root**: the node at the top of a tree, the only one with no parent.
- **parent** and **child**: a node and a node just below it.
- **leaf**: a node with no children.
- **subtree**: a node and everything below it; a tree in its own right.
- **height**: the number of nodes on a tree's longest path from the root down to a leaf.
- **n-ary tree**: a tree whose nodes can have any number of children.
- **binary search tree** (BST): a binary tree where every key on a node's left is smaller than it, and every key on
  its right larger.
- **type alias**: a second name for a type, made with `type`.
- **traversal**: visiting every node of a tree once.
- **in-order**, **pre-order** and **post-order**: visiting the left subtree, the node and the right subtree in that
  order; the node first; the node last.
- **balanced tree**: a search tree that rearranges itself after changes to keep its height about log₂ n.
- **rotation**: the small rearrangement of nodes a balanced tree makes to stay balanced.
- **B-tree**: a balanced search tree with several keys in each node, the tree inside `BTreeMap`.
