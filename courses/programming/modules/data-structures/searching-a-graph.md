---
id: searching-a-graph
title: Searching a graph
summary: "To find everything you can reach in a graph, or the way with the fewest stops, you search it. This lesson writes breadth-first search with a queue and depth-first search with recursion, shows why both must remember where they have been, and finds the shortest route by the number of stops."
minutes: 45
objectives:
  - Visit every vertex reachable from a start, remembering where you have been so that cycles do not trap you
  - Search breadth-first with a queue, in rings of distance from the start
  - Search depth-first with recursion, going as deep as possible before backing up
  - Find a route with the fewest stops with breadth-first search, by remembering where each vertex was reached from
sources:
  - title: Hello Algo, Graph traversal
    url: https://www.hello-algo.com/en/chapter_graph/graph_traversal/
  - title: The standard library, HashSet
    url: https://doc.rust-lang.org/std/collections/struct.HashSet.html
  - title: The standard library, VecDeque
    url: https://doc.rust-lang.org/std/collections/struct.VecDeque.html
resources:
  - title: VisuAlgo, Graph traversal
    url: https://visualgo.net/en/dfsbfs
    kind: tool
    note: Run breadth-first and depth-first search step by step on graphs you draw, with the queue and stack shown.
  - title: Red Blob Games, Introduction to the A* algorithm
    url: https://www.redblobgames.com/pathfinding/a-star/introduction.html
    kind: article
    note: Breadth-first search on a map, then the weighted searches that build on it, with pictures you can play with.
---

## Finding the way

You are at Ash station and want to get to Gorse. Which trains do you take, and what is the route with the fewest
stops? A map app answers that for a whole country in a moment, and a game answers it for every character on the
screen many times a second. Underneath, both **search** the graph: they start at one vertex and spread out along
the edges in an order that finds the answer. This lesson writes the two classic searches.

The railway in this lesson has seven stations:

```text
   Ash ------ Birch ------ Dale ------ Gorse
    |                       |
    |                       |
   Cedar ----- Elm ------- Fir
```

Its edges, in the order the programs add them, are Ash to Birch, Ash to Cedar, Birch to Dale, Cedar to Elm, Elm to
Fir, Dale to Fir and Dale to Gorse. Built as an adjacency list, as in the lesson before, each station's neighbours
come in that order: Dale's are Birch, Fir and Gorse.

## The idea: remember where you have been

A **graph search**, or **traversal**, visits every vertex that can be reached from a start, each one once. It keeps
two things:

- the **frontier**: vertices found but not yet visited, waiting their turn;
- the **visited set**: every vertex already found, so that it is never added again.

The visited set is not optional. A graph can have cycles, and a search without one goes round them forever. This
program searches the railway without one, and stops itself after 12 visits:

```rust
use std::collections::{BTreeMap, VecDeque};

fn main() {
    let lines = [
        ("Ash", "Birch"), ("Ash", "Cedar"), ("Birch", "Dale"), ("Cedar", "Elm"),
        ("Elm", "Fir"), ("Dale", "Fir"), ("Dale", "Gorse"),
    ];
    let mut graph: BTreeMap<&str, Vec<&str>> = BTreeMap::new();
    for (a, b) in lines {
        graph.entry(a).or_insert(Vec::new()).push(b);
        graph.entry(b).or_insert(Vec::new()).push(a);
    }

    // no record of where it has been, and a limit so that it stops
    let mut queue = VecDeque::from(["Ash"]);
    let mut visits = 0;
    while let Some(station) = queue.pop_front() {
        print!("{station} ");
        visits += 1;
        if visits == 12 {
            break;
        }
        for next in &graph[station] {
            queue.push_back(*next);
        }
    }
    println!("... {} still waiting", queue.len());
}
```

```console
$ cargo run
   Compiling metro_lost v0.1.0 (/home/learner/lab/data-structures/metro_lost)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.11s
     Running `target/debug/metro_lost`
Ash Birch Cedar Ash Dale Ash Elm Birch Cedar Birch Fir Gorse ... 12 still waiting
```

`use std::collections::{BTreeMap, VecDeque};` brings in two types with one `use`, listed in curly brackets. Ash is
visited three times in the first six visits: Birch and Cedar each send the search back to it, since every
undirected edge leads back the way it came. The queue grows faster than it empties, and without the limit the
program would never end. A `HashSet`, from [[maps-and-sets]], is the right visited set: "have I seen this?" is one
quick lookup.

## Breadth-first search

**Breadth-first search**, or **BFS**, keeps its frontier in a queue, the structure of the lesson on queues. It
visits the start, then every station one stop away, then every station two stops away, and so on: it spreads out in
rings, like ripples from a stone dropped in a pond.

```text
  ring 0:  Ash
  ring 1:  Birch, Cedar          (one stop from Ash)
  ring 2:  Dale, Elm             (two stops)
  ring 3:  Fir, Gorse            (three stops)
```

In plain words:

1. Mark the start as seen and put it in the queue.
2. While the queue is not empty, take the station at its front and visit it.
3. For each of its neighbours that has not been seen, mark it seen and add it at the back of the queue.

A station is marked when it joins the queue, not when it is visited, so it can never be in the queue twice.

```rust
use std::collections::{BTreeMap, HashSet, VecDeque};

fn main() {
    let lines = [
        ("Ash", "Birch"), ("Ash", "Cedar"), ("Birch", "Dale"), ("Cedar", "Elm"),
        ("Elm", "Fir"), ("Dale", "Fir"), ("Dale", "Gorse"),
    ];
    let mut graph: BTreeMap<&str, Vec<&str>> = BTreeMap::new();
    for (a, b) in lines {
        graph.entry(a).or_insert(Vec::new()).push(b);
        graph.entry(b).or_insert(Vec::new()).push(a);
    }

    let mut seen = HashSet::new();
    let mut queue = VecDeque::new();
    seen.insert("Ash");
    queue.push_back("Ash");

    while let Some(station) = queue.pop_front() {
        for next in &graph[station] {
            if !seen.contains(next) {
                seen.insert(*next);
                queue.push_back(*next);
            }
        }
        println!("visit {station}, the queue is now {queue:?}");
    }
}
```

```console
$ cargo run
   Compiling metro v0.1.0 (/home/learner/lab/data-structures/metro)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/metro`
visit Ash, the queue is now ["Birch", "Cedar"]
visit Birch, the queue is now ["Cedar", "Dale"]
visit Cedar, the queue is now ["Dale", "Elm"]
visit Dale, the queue is now ["Elm", "Fir", "Gorse"]
visit Elm, the queue is now ["Fir", "Gorse"]
visit Fir, the queue is now ["Gorse"]
visit Gorse, the queue is now []
```

- `graph[station]` is the station's list of neighbours. Each `next` in it is a `&&str`, a loan of an item of the
  list: `seen.contains(next)` takes the loan as it is, and `*next` is the `&str` itself, to store.
- When Ash is visited, Birch and Cedar join the queue. When Birch is visited, Ash is already seen and only Dale
  joins. When Dale is visited, Fir and Gorse join; so when Elm is visited, Fir is already seen.
- The visits come out ring by ring: Ash; Birch and Cedar; Dale and Elm; Fir and Gorse.

Each station joins the queue once and each edge is looked at from both its ends once, so a BFS of a graph with V
vertices and E edges takes O(V + E) steps.

## Depth-first search

**Depth-first search**, or **DFS**, explores the other way: it follows one path as far as it can go, and only when
it reaches a dead end, or a station it has seen, does it back up and try the next turning. It is how you would
explore a maze with a piece of chalk, marking each junction as you pass it.

Recursion from [[recursion]] says it in a few lines: to explore from a station, mark it, visit it, and explore
from each neighbour not yet seen.

```rust
use std::collections::{BTreeMap, HashSet};

fn depth_first(graph: &BTreeMap<&str, Vec<&str>>, station: &str, seen: &mut HashSet<String>) {
    seen.insert(station.to_string());
    println!("visit {station}");
    for next in &graph[station] {
        if !seen.contains(*next) {
            depth_first(graph, next, seen);
        }
    }
}

fn main() {
    let lines = [
        ("Ash", "Birch"), ("Ash", "Cedar"), ("Birch", "Dale"), ("Cedar", "Elm"),
        ("Elm", "Fir"), ("Dale", "Fir"), ("Dale", "Gorse"),
    ];
    let mut graph: BTreeMap<&str, Vec<&str>> = BTreeMap::new();
    for (a, b) in lines {
        graph.entry(a).or_insert(Vec::new()).push(b);
        graph.entry(b).or_insert(Vec::new()).push(a);
    }

    let mut seen = HashSet::new();
    depth_first(&graph, "Ash", &mut seen);
    println!("{} stations reached", seen.len());
}
```

```console
$ cargo run
   Compiling metro_deep v0.1.0 (/home/learner/lab/data-structures/metro_deep)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.14s
     Running `target/debug/metro_deep`
visit Ash
visit Birch
visit Dale
visit Fir
visit Elm
visit Cedar
visit Gorse
7 stations reached
```

Trace the calls, as you drew call stacks in [[recursion]]:

```text
  depth_first(Ash)                Ash's neighbours: Birch, Cedar
    depth_first(Birch)            Birch's: Ash (seen), Dale
      depth_first(Dale)           Dale's: Birch (seen), Fir, Gorse
        depth_first(Fir)          Fir's: Elm, Dale (seen)
          depth_first(Elm)        Elm's: Cedar, Fir (seen)
            depth_first(Cedar)    Cedar's: Ash (seen), Elm (seen): nothing new, it returns
          Elm returns
        Fir returns
        depth_first(Gorse)        back in Dale, its next neighbour; Gorse's: Dale (seen)
      Dale returns, then Birch, then Ash (Cedar is seen), and the search is over
```

The search ran all the way round the loop, Ash, Birch, Dale, Fir, Elm, Cedar, before it came back to Dale for
Gorse. The `seen` set holds `String`s, its own copies of the names. A set of `&str` loans would need marks in the
function's types saying how long each loan lasts, which
[the Rust course's Lifetimes module](#/learn/rust/lifetimes/why-lifetimes) explains; copies need none.
`seen.contains(*next)` looks up a `&str` among those `String`s. The cost is O(V + E), as for BFS.

The frontier of DFS is a stack: here it is the call stack itself, one frame per station on the current path. A
program can also keep it in a `Vec` and pop from its end, the stack of the first lesson. Breadth-first and
depth-first search are then the same loop with one difference, `pop_front` from a queue or `pop` from a stack.
Recursion has a limit the `Vec` has not. Here is the same search on a million stations in a line, numbered 0 to
999,999 so that the graph can be a `Vec` of neighbour lists, indexed by station:

```rust
fn depth_first(graph: &[Vec<usize>], vertex: usize, seen: &mut [bool]) {
    seen[vertex] = true;
    for next in &graph[vertex] {
        if !seen[*next] {
            depth_first(graph, *next, seen);
        }
    }
}

fn main() {
    // a million stops in a line: 0 - 1 - 2 - ... - 999999
    let n = 1_000_000;
    let mut graph = vec![Vec::new(); n];
    for i in 1..n {
        graph[i - 1].push(i);
        graph[i].push(i - 1);
    }
    let mut seen = vec![false; n];
    depth_first(&graph, 0, &mut seen);
    println!("done");
}
```

```console
$ cargo run
   Compiling deep_line v0.1.0 (/home/learner/lab/data-structures/deep_line)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/deep_line`

thread 'main' (1146611) has overflowed its stack
fatal runtime error: stack overflow, aborting
```

Each call waits for the next one, a million frames deep, and the call stack runs out of room long before the end:
the stack overflow from [[recursion]]. It never prints `done`. For graphs that large, keep the frontier in a `Vec`
instead.

| | Breadth-first | Depth-first |
| --- | --- | --- |
| Frontier | a queue, `VecDeque` | a stack: the call stack or a `Vec` |
| Order | in rings, nearest first | one path as deep as it goes, then back up |
| Finds the fewest stops | yes | no: its first way to a station may be long |
| Good for | shortest routes, "who is within 2 steps" | exploring everything, mazes, checking for cycles |

## The fewest stops

Because BFS visits in rings, the first time it finds a station is by a route with the fewest stops: a shorter one
would have been in an earlier ring. To get the route itself and not only the count, remember for each station the
station it was found from. Then walk those links back from the goal to the start, and turn the list around:

```rust
use std::collections::{BTreeMap, HashMap, VecDeque};

fn main() {
    let lines = [
        ("Ash", "Birch"), ("Ash", "Cedar"), ("Birch", "Dale"), ("Cedar", "Elm"),
        ("Elm", "Fir"), ("Dale", "Fir"), ("Dale", "Gorse"),
    ];
    let mut graph: BTreeMap<&str, Vec<&str>> = BTreeMap::new();
    for (a, b) in lines {
        graph.entry(a).or_insert(Vec::new()).push(b);
        graph.entry(b).or_insert(Vec::new()).push(a);
    }

    let start = "Ash";
    // for each station reached, the station it was reached from
    let mut came_from: HashMap<&str, &str> = HashMap::new();
    let mut stops: BTreeMap<&str, u32> = BTreeMap::new();
    let mut queue = VecDeque::new();
    stops.insert(start, 0);
    queue.push_back(start);

    while let Some(station) = queue.pop_front() {
        for next in &graph[station] {
            if !stops.contains_key(next) {
                stops.insert(*next, stops[station] + 1);
                came_from.insert(*next, station);
                queue.push_back(*next);
            }
        }
    }
    println!("stops from {start}: {stops:?}");

    for goal in ["Gorse", "Fir", "Ash"] {
        let mut route = vec![goal];
        let mut at = goal;
        while at != start {
            at = came_from[at];
            route.push(at);
        }
        route.reverse();
        println!("to {goal}: {route:?}");
    }
}
```

```console
$ cargo run
   Compiling metro_route v0.1.0 (/home/learner/lab/data-structures/metro_route)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.14s
     Running `target/debug/metro_route`
stops from Ash: {"Ash": 0, "Birch": 1, "Cedar": 1, "Dale": 2, "Elm": 2, "Fir": 3, "Gorse": 3}
to Gorse: ["Ash", "Birch", "Dale", "Gorse"]
to Fir: ["Ash", "Birch", "Dale", "Fir"]
to Ash: ["Ash"]
```

- `stops` does the visited set's job as well as counting: a station is seen once it has a count. A neighbour's
  count is one more than the count of the station it was found from.
- `came_from` records, for each station found, the station it was found from: Gorse from Dale, Dale from Birch,
  Birch from Ash.
- The route is built backwards, from the goal, following `came_from` until it reaches the start, and then
  `reverse()` from [[lists]] puts it the right way round. For the start itself, the loop does not run at all.
- Every station here can be reached from Ash, so `came_from[at]` always finds one. For a station that cannot be
  reached, it would panic: check with `contains_key` first, as the third task does.
- There are two routes to Fir with three stops: through Birch and Dale, or through Cedar and Elm. BFS gives the one
  it found first, by the order of the neighbour lists. Both are shortest.

"Fewest stops" counts every edge as 1. When edges have weights, such as kilometres, the route with the fewest stops
may not be the shortest in km. Searches for weighted graphs, such as Dijkstra's algorithm, replace the queue with
the priority queue of this module, always taking the nearest station found so far; an algorithms course is the
place for them.

### Searching a tree

A tree is a graph, so both searches work on it, and you have seen their orders already. BFS on a tree visits it
row by row from the root, which is called **level order**. DFS that visits each node as it arrives is the pre-order
of the lesson on binary search trees. A tree has no cycles, so a search there needs no visited set.

## Check yourself

The questions use the lesson's programs on a smaller graph. Its edges are a to b, a to c, b to d, c to d and d to
e, added in that order and both ways, so the adjacency list is:

```text
  {"a": ["b", "c"], "b": ["a", "d"], "c": ["a", "d"], "d": ["b", "c", "e"], "e": ["d"]}

     b
    / \
   a   d --- e
    \ /
     c
```

```quiz
id: predict-bfs-from-d
question: The lesson's breadth-first program, started at `d` instead of Ash, prints a line for each visit. In what order are the stations visited?
options:
  - text: "d, b, c, e, a"
    correct: true
  - text: "d, b, a, c, e"
    why: "That is depth-first: it goes from b on to a before c. Breadth-first visits all of d's neighbours, b, c and e, before anything two steps away."
  - text: "d, e, c, b, a"
    why: "The queue keeps the order neighbours were added, and d's list is b, c, e."
explain: "Visiting d puts b, c and e in the queue. Visiting b adds a; c and e add nothing new. The last line is `visit a, the queue is now []`."
```

```quiz
id: predict-dfs-from-d
question: The lesson's depth-first program, started at `d`, prints a line for each visit. In what order?
options:
  - text: "d, b, a, c, e"
    correct: true
  - text: "d, b, c, e, a"
    why: That is breadth-first. Depth-first goes on from b to b's first unseen neighbour, a, before it comes back.
  - text: "d, b, a, c, d, e"
    why: d is in the seen set from the first call, so c does not explore it again.
explain: "From d to b, from b to a, from a to c (b is seen), and c's neighbours are all seen. Back up to d, whose last unseen neighbour is e."
```

```quiz
id: predict-route-e-a
question: The lesson's fewest-stops program, with `start` set to `e`, prints the route to `a`. What is it?
options:
  - text: "`[\"e\", \"d\", \"b\", \"a\"]`"
    correct: true
  - text: "`[\"e\", \"d\", \"c\", \"a\"]`"
    why: "It has as few stops, but BFS finds a from b first: d's list puts b before c, so b is visited first and finds a."
  - text: "`[\"a\", \"b\", \"d\", \"e\"]`"
    why: "The route is built backwards from the goal and then reversed, so it starts at the start, e."
explain: "Both routes have 3 stops. BFS finds a while visiting b, so `came_from` says a came from b, b from d, d from e."
```

```quiz
id: why-visited-set
question: Why does a graph search need a visited set when a search of a tree from its root does not?
options:
  - text: A graph can have cycles, which would lead the search back to vertices it has already found, forever
    correct: true
  - text: Graphs are larger than trees
    why: Size is not the problem. Even the 3-vertex cycle a, b, c sends a search round and round without one.
  - text: The visited set makes the search find the shortest route
    why: The queue's order does that for BFS. The visited set stops the search from going round in circles.
explain: Going down a tree never leads back up, so no node is found twice. In a graph, every cycle is a way back.
```

```quiz
id: which-search
question: A social network wants to suggest people who are exactly two friendships away from you. Which search fits?
options:
  - text: Breadth-first, stopping after the second ring
    correct: true
  - text: Depth-first
    why: It follows one chain of friends as deep as it goes, so it can reach a friend of a friend by a long way round and give the wrong distance.
  - text: Either; they visit the same people in the same order
    why: They visit the same people, but in different orders, and only breadth-first visits them by distance.
explain: BFS visits everyone one step away, then everyone two steps away, so the second ring is exactly the friends of friends.
```

## Practice

**Prepare the sandbox for this task** makes `stops`, `visit_order` and `fewest_stops` in `~/lab/data-structures`,
if they are not there yet.

```task
id: fix-stops
title: Count the stops breadth-first
goal: |
  `~/lab/data-structures/stops` should count how many stops each station of the lesson's railway is from Ash, with
  a breadth-first search. It says Dale is 4 stops away and Gorse 5, because it takes stations from the wrong end of
  its `waiting` line. Fix it, so that `cargo run` prints:

      Ash: 0
      Birch: 1
      Cedar: 1
      Dale: 2
      Elm: 2
      Fir: 3
      Gorse: 3

  with no warnings.
hints:
  - "`pop_back` takes the station added last: the `VecDeque` is being used as a stack, which makes the search depth-first."
  - "A breadth-first search takes the station that has waited longest, from the front."
folder: /home/learner/lab/data-structures/stops
setup: |
  @include shared/searching-a-graph.sh
checks:
  - name: The program counts the fewest stops to every station
    run: sy-run /home/learner/lab/data-structures/stops
    expect: |-
      Ash: 0
      Birch: 1
      Cedar: 1
      Dale: 2
      Elm: 2
      Fir: 3
      Gorse: 3
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/data-structures/stops
    expect: no warnings
solution: |
  cd /home/learner/lab/data-structures/stops
  cat > src/main.rs <<'RS'
  use std::collections::{BTreeMap, VecDeque};

  fn main() {
      let lines = [
          ("Ash", "Birch"), ("Ash", "Cedar"), ("Birch", "Dale"), ("Cedar", "Elm"),
          ("Elm", "Fir"), ("Dale", "Fir"), ("Dale", "Gorse"),
      ];
      let mut graph: BTreeMap<&str, Vec<&str>> = BTreeMap::new();
      for (a, b) in lines {
          graph.entry(a).or_insert(Vec::new()).push(b);
          graph.entry(b).or_insert(Vec::new()).push(a);
      }

      // how many stops each station is from Ash, found with a breadth-first search
      let mut stops: BTreeMap<&str, u32> = BTreeMap::new();
      let mut waiting = VecDeque::new();
      stops.insert("Ash", 0);
      waiting.push_back("Ash");

      while let Some(station) = waiting.pop_front() {
          for next in &graph[station] {
              if !stops.contains_key(next) {
                  stops.insert(*next, stops[station] + 1);
                  waiting.push_back(*next);
              }
          }
      }

      for (station, count) in &stops {
          println!("{station}: {count}");
      }
  }
  RS
  cargo run
```

```task
id: visit-orders
title: Breadth-first and depth-first orders
goal: |
  `~/lab/data-structures/visit_order` is a library package. Replace the two `todo!(...)`s so that each returns the
  stations in the order its search visits them, starting at `start`, taking each station's neighbours in the order
  of its list:

  - `breadth_first(graph, start)` with a queue, as the lesson's `metro` program does. For the lesson's railway from
    `"Ash"` that is Ash, Birch, Cedar, Dale, Elm, Fir, Gorse.
  - `depth_first(graph, start)` going as deep as it can first, as the lesson's `depth_first` does. From `"Ash"` that
    is Ash, Birch, Dale, Fir, Elm, Cedar, Gorse.

  Every station in a graph is a key. Stations that cannot be reached from `start` are left out, and a `start` that
  is not in the graph gives an empty list.
hints:
  - "In `breadth_first`, return an empty `Vec` at once when `!graph.contains_key(start)`. Then the lesson's loop, with `order.push(station.to_string())` for each station taken from the queue."
  - "For `depth_first`, write a helper that does the lesson's recursion but pushes instead of printing: `fn visit(graph: &BTreeMap<&str, Vec<&str>>, station: &str, seen: &mut HashSet<String>, order: &mut Vec<String>)`."
  - "Bring the types in with `use std::collections::{BTreeMap, HashSet, VecDeque};`."
folder: /home/learner/lab/data-structures/visit_order
setup: |
  @include shared/searching-a-graph.sh
checks:
  - name: Both searches visit the lesson's railway in their own order
    run: |
      sy-test /home/learner/lab/data-structures/visit_order <<'RS'
      use std::collections::BTreeMap;
      use visit_order::{breadth_first, depth_first};
      fn railway() -> BTreeMap<&'static str, Vec<&'static str>> {
          let mut graph = BTreeMap::new();
          for (a, b) in [("Ash", "Birch"), ("Ash", "Cedar"), ("Birch", "Dale"), ("Cedar", "Elm"), ("Elm", "Fir"), ("Dale", "Fir"), ("Dale", "Gorse")] {
              graph.entry(a).or_insert(Vec::new()).push(b);
              graph.entry(b).or_insert(Vec::new()).push(a);
          }
          graph
      }
      #[test]
      fn breadth() {
          assert_eq!(breadth_first(&railway(), "Ash"), vec!["Ash", "Birch", "Cedar", "Dale", "Elm", "Fir", "Gorse"]);
          assert_eq!(breadth_first(&railway(), "Dale"), vec!["Dale", "Birch", "Fir", "Gorse", "Ash", "Elm", "Cedar"]);
      }
      #[test]
      fn depth() {
          assert_eq!(depth_first(&railway(), "Ash"), vec!["Ash", "Birch", "Dale", "Fir", "Elm", "Cedar", "Gorse"]);
          assert_eq!(depth_first(&railway(), "Dale"), vec!["Dale", "Birch", "Ash", "Cedar", "Elm", "Fir", "Gorse"]);
      }
      RS
    expect: ok
  - name: Unreachable stations are left out, and an unknown start gives nothing
    run: |
      sy-test /home/learner/lab/data-structures/visit_order <<'RS'
      use std::collections::BTreeMap;
      use visit_order::{breadth_first, depth_first};
      fn two_parts() -> BTreeMap<&'static str, Vec<&'static str>> {
          let mut graph = BTreeMap::new();
          for (a, b) in [("a", "b"), ("b", "c"), ("c", "a"), ("x", "y")] {
              graph.entry(a).or_insert(Vec::new()).push(b);
              graph.entry(b).or_insert(Vec::new()).push(a);
          }
          graph
      }
      #[test]
      fn parts() {
          assert_eq!(breadth_first(&two_parts(), "a"), vec!["a", "b", "c"]);
          assert_eq!(depth_first(&two_parts(), "a"), vec!["a", "b", "c"]);
          assert_eq!(breadth_first(&two_parts(), "y"), vec!["y", "x"]);
          assert_eq!(depth_first(&two_parts(), "x"), vec!["x", "y"]);
      }
      #[test]
      fn unknown_start() {
          assert!(breadth_first(&two_parts(), "zed").is_empty());
          assert!(depth_first(&two_parts(), "zed").is_empty());
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/data-structures/visit_order
    expect: no warnings
solution: |
  cd /home/learner/lab/data-structures/visit_order
  cat > src/lib.rs <<'RS'
  use std::collections::{BTreeMap, HashSet, VecDeque};

  // A graph maps every station to its neighbours. Both searches take a station's neighbours in
  // the order of its list, and give an empty list when `start` is not in the graph.

  // The stations in the order a breadth-first search from `start` visits them.
  pub fn breadth_first(graph: &BTreeMap<&str, Vec<&str>>, start: &str) -> Vec<String> {
      let mut order = Vec::new();
      if !graph.contains_key(start) {
          return order;
      }
      let mut seen = HashSet::new();
      let mut queue = VecDeque::new();
      seen.insert(start);
      queue.push_back(start);
      while let Some(station) = queue.pop_front() {
          order.push(station.to_string());
          for next in &graph[station] {
              if !seen.contains(next) {
                  seen.insert(*next);
                  queue.push_back(*next);
              }
          }
      }
      order
  }

  // The stations in the order a depth-first search from `start` visits them.
  pub fn depth_first(graph: &BTreeMap<&str, Vec<&str>>, start: &str) -> Vec<String> {
      let mut seen = HashSet::new();
      let mut order = Vec::new();
      if graph.contains_key(start) {
          visit(graph, start, &mut seen, &mut order);
      }
      order
  }

  fn visit(graph: &BTreeMap<&str, Vec<&str>>, station: &str, seen: &mut HashSet<String>, order: &mut Vec<String>) {
      seen.insert(station.to_string());
      order.push(station.to_string());
      for next in &graph[station] {
          if !seen.contains(*next) {
              visit(graph, next, seen, order);
          }
      }
  }
  RS
```

```task
id: fewest-stops
title: The route with the fewest stops
goal: |
  `~/lab/data-structures/fewest_stops` is a library package. Replace the `todo!(...)` in `route(graph, from, to)`
  so that it returns a route with the fewest stops from `from` to `to`, both ends included, found with a
  breadth-first search and a `came_from` map, as the lesson's `metro_route` program does:

  - On the lesson's railway, `route(&graph, "Ash", "Gorse")` is `Some` of Ash, Birch, Dale, Gorse, and
    `route(&graph, "Cedar", "Birch")` is `Some` of Cedar, Ash, Birch.
  - From a station to itself, the route is just that station.
  - It is `None` when `from` or `to` is not in the graph, or when `to` cannot be reached from `from`. It must never
    panic.

  When two routes tie for the fewest stops, either is right.
hints:
  - "Return `None` first when `!graph.contains_key(from) || !graph.contains_key(to)`."
  - "Start with `came_from.insert(from, from);` so that the start counts as seen. After the search, `to` was reached only if `came_from.contains_key(to)`."
  - "Build the route from `to` backwards with `came_from[at]` until `at == from`, pushing `at.to_string()` each time, then `reverse()` it."
folder: /home/learner/lab/data-structures/fewest_stops
setup: |
  @include shared/searching-a-graph.sh
checks:
  - name: It finds the routes with the fewest stops
    run: |
      sy-test /home/learner/lab/data-structures/fewest_stops <<'RS'
      use std::collections::BTreeMap;
      use fewest_stops::route;
      fn railway() -> BTreeMap<&'static str, Vec<&'static str>> {
          let mut graph = BTreeMap::new();
          for (a, b) in [("Ash", "Birch"), ("Ash", "Cedar"), ("Birch", "Dale"), ("Cedar", "Elm"), ("Elm", "Fir"), ("Dale", "Fir"), ("Dale", "Gorse")] {
              graph.entry(a).or_insert(Vec::new()).push(b);
              graph.entry(b).or_insert(Vec::new()).push(a);
          }
          graph
      }
      fn owned(names: &[&str]) -> Option<Vec<String>> {
          let mut out = Vec::new();
          for name in names {
              out.push(name.to_string());
          }
          Some(out)
      }
      #[test]
      fn unique_routes() {
          let g = railway();
          assert_eq!(route(&g, "Ash", "Gorse"), owned(&["Ash", "Birch", "Dale", "Gorse"]));
          assert_eq!(route(&g, "Cedar", "Birch"), owned(&["Cedar", "Ash", "Birch"]));
          assert_eq!(route(&g, "Gorse", "Elm"), owned(&["Gorse", "Dale", "Fir", "Elm"]));
          assert_eq!(route(&g, "Ash", "Ash"), owned(&["Ash"]));
      }
      #[test]
      fn tied_routes() {
          let found = route(&railway(), "Ash", "Fir").expect("Fir can be reached from Ash");
          assert_eq!(found.len(), 4);
          assert_eq!(found[0], "Ash");
          assert_eq!(found[3], "Fir");
      }
      RS
    expect: ok
  - name: Unknown and unreachable stations give None without panicking
    run: |
      sy-test /home/learner/lab/data-structures/fewest_stops <<'RS'
      use std::collections::BTreeMap;
      use fewest_stops::route;
      #[test]
      fn none() {
          let mut g = BTreeMap::new();
          for (a, b) in [("a", "b"), ("b", "c"), ("x", "y")] {
              g.entry(a).or_insert(Vec::new()).push(b);
              g.entry(b).or_insert(Vec::new()).push(a);
          }
          assert_eq!(route(&g, "a", "x"), None);
          assert_eq!(route(&g, "a", "zed"), None);
          assert_eq!(route(&g, "zed", "a"), None);
          assert_eq!(route(&g, "zed", "zed"), None);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/data-structures/fewest_stops
    expect: no warnings
solution: |
  cd /home/learner/lab/data-structures/fewest_stops
  cat > src/lib.rs <<'RS'
  use std::collections::{BTreeMap, HashMap, VecDeque};

  // A graph maps every station to its neighbours. Gives a route with the fewest stops from
  // `from` to `to`, both ends included: just `[from]` when they are the same station, and None
  // when either is not in the graph or `to` cannot be reached from `from`.
  pub fn route(graph: &BTreeMap<&str, Vec<&str>>, from: &str, to: &str) -> Option<Vec<String>> {
      if !graph.contains_key(from) || !graph.contains_key(to) {
          return None;
      }
      // for each station reached, the station it was reached from
      let mut came_from: HashMap<&str, &str> = HashMap::new();
      let mut queue = VecDeque::new();
      came_from.insert(from, from);
      queue.push_back(from);
      while let Some(station) = queue.pop_front() {
          if station == to {
              break;
          }
          for next in &graph[station] {
              if !came_from.contains_key(next) {
                  came_from.insert(*next, station);
                  queue.push_back(*next);
              }
          }
      }
      if !came_from.contains_key(to) {
          return None;
      }
      let mut path = vec![to.to_string()];
      let mut at = to;
      while at != from {
          at = came_from[at];
          path.push(at.to_string());
      }
      path.reverse();
      Some(path)
  }
  RS
```

```mistakes Common mistakes
- **No visited set.** The search builds and runs, and goes round the first cycle forever, as the program at the
  start of the lesson showed. Every graph search keeps one.
- **Marking a station when it is visited instead of when it is found.** A station can then join the queue several
  times before its turn comes, and is visited more than once unless the visit checks the set again. Mark it as it
  joins.
- **Taking from the wrong end.** `pop_back` on the queue turns a breadth-first search into a depth-first one, and
  its counts of stops are no longer the fewest.
- **Looking up a `&&str` in a set of `String`s.** `seen.contains(next)` on a `HashSet<String>` gives
  ``error[E0277]: the trait bound `String: Borrow<&str>` is not satisfied``. Pass the `&str` itself:
  `seen.contains(*next)`.
- **Recursing down a very long path.** A depth-first search by recursion on a million stations in a line ends with
  `fatal runtime error: stack overflow, aborting`. Keep the frontier in a `Vec` instead.
```

## Words from this lesson

- **search** (of a graph), or **traversal**: visiting every vertex that can be reached from a start, each once.
- **frontier**: the vertices a search has found but not visited yet.
- **visited set**: the vertices a search has already found, so that it never adds them again.
- **breadth-first search** (BFS): a search that keeps its frontier in a queue, and so visits in rings of distance
  from the start.
- **depth-first search** (DFS): a search that keeps its frontier in a stack, and so follows one path as deep as it
  can before it backs up.
- **shortest route** (by stops): a route with the fewest edges, which BFS finds first.
- **level order**: visiting a tree row by row from the root; a breadth-first search of the tree.
