---
id: graphs
title: Graphs
summary: "A graph is a set of places and the links between them: stations and railway lines, people and friendships, steps and what must come before them. This lesson names the kinds of graph and stores one two ways, as an adjacency list in a map and as an adjacency matrix in a grid, and compares what each costs."
minutes: 35
objectives:
  - Name the parts of a graph, vertices, edges, neighbours and degree, and tell directed from undirected and weighted from unweighted graphs
  - Store a graph as an adjacency list, a map from each vertex to its neighbours, built from a list of edges
  - Store the same graph as an adjacency matrix, and convert between the two
  - Choose between a list and a matrix by what each costs in memory and time
sources:
  - title: Hello Algo, Graph
    url: https://www.hello-algo.com/en/chapter_graph/graph/
  - title: Hello Algo, Basic operations on graphs
    url: https://www.hello-algo.com/en/chapter_graph/graph_operations/
  - title: The standard library, BTreeMap::entry
    url: https://doc.rust-lang.org/std/collections/struct.BTreeMap.html#method.entry
resources:
  - title: VisuAlgo, Graph data structures
    url: https://visualgo.net/en/graphds
    kind: tool
    note: Draw a graph and watch its adjacency matrix and adjacency list change as you add edges.
  - title: Exercism, Dominoes
    url: https://exercism.org/tracks/rust/exercises/dominoes
    kind: lab
    note: A puzzle that is a graph problem in disguise, for after the next lesson.
---

## Places and the links between them

A small railway joins five stations, Ash, Birch, Cedar, Dale and Elm. A traveller wants to know which stations
they can reach from Ash without changing trains, and how to get from Ash to Elm at all. Neither a list nor a tree
describes a railway well: a station can have any number of lines, and lines can go round in a loop. The structure
for it is a **graph**, and the same structure describes friendships, roads, the links between web pages and the
order of steps in a recipe.

## The idea: vertices and edges

A graph is a set of **vertices**, the places, and a set of **edges**, the links, each joining two vertices.
Vertices are also called nodes, as in the other structures of this module. Here is the railway:

```text
     Ash ---------- Birch
       \           /
        \         /
         \       /
          Cedar ---------- Dale ---------- Elm
```

Five vertices and five edges: Ash to Birch, Ash to Cedar, Birch to Cedar, Cedar to Dale, Dale to Elm.

- Two vertices joined by an edge are **neighbours**, or **adjacent**. Cedar's neighbours are Ash, Birch and Dale.
- The number of edges at a vertex is its **degree**: Cedar has degree 3, Elm has degree 1.
- A **path** is a way from one vertex to another along edges: Ash, Cedar, Dale, Elm is a path from Ash to Elm.
- A **cycle** is a path that comes back to where it started without using an edge twice: Ash, Birch, Cedar, Ash.
- A graph is **connected** if there is a path between every two of its vertices. This one is; if the Dale to Elm
  line closed, Elm would be cut off, and the graph would be disconnected.

The structures before this one are special graphs. A linked list is a graph where every node has one edge to the
next. A tree is a connected graph with no cycles. A graph is the general case, with no rules at all about which
vertices may be joined.

### Kinds of graph

```text
  undirected: an edge goes both ways        directed: each edge has a direction
  (a railway line, a friendship)            (a one-way street, "must come before")

     Ash ----- Birch                           buy ---> chop ---> fry ---> serve
                                                                            ^
                                               boil water ---> cook pasta --+

  weighted: each edge carries a number      (a road's length in km, a ticket's price)

     Ash --12-- Birch --9-- Cedar
       \                    /
        +--------30--------+
```

- In an **undirected graph**, an edge between Ash and Birch can be used both ways.
- In a **directed graph**, each edge goes from one vertex to another, drawn as an arrow. "buy, then chop" is not
  "chop, then buy". A directed graph with no cycles, like the recipe, is called a **DAG**, a directed acyclic graph:
  a recipe with a cycle in it could never be cooked.
- In a **weighted graph**, each edge has a number, its **weight**: the road from Ash to Birch is 12 km. Without
  weights, every edge counts the same.

## An adjacency list

The most common way to store a graph is an **adjacency list**: for each vertex, the list of its neighbours. In Rust
that is a map from each vertex to a `Vec` of its neighbours. A `BTreeMap` from [[maps-and-sets]] keeps the vertices
in alphabetical order, so the program prints the same lines on every run.

A graph usually arrives as a list of its edges, so the program builds the adjacency list from them. For an
undirected graph, each edge is added twice, once from each end:

```rust
use std::collections::BTreeMap;

fn main() {
    // the railway lines, each joining two stations; trains run both ways
    let lines = [("Ash", "Birch"), ("Ash", "Cedar"), ("Birch", "Cedar"), ("Cedar", "Dale"), ("Dale", "Elm")];

    let mut graph: BTreeMap<&str, Vec<&str>> = BTreeMap::new();
    for (a, b) in lines {
        graph.entry(a).or_insert(Vec::new()).push(b);
        graph.entry(b).or_insert(Vec::new()).push(a);
    }

    for (station, neighbours) in &graph {
        println!("{station} ({}): {:?}", neighbours.len(), neighbours);
    }
    println!("Cedar to Dale: {}", graph["Cedar"].contains(&"Dale"));
    println!("Ash to Elm: {}", graph["Ash"].contains(&"Elm"));
}
```

```console
$ cargo run
   Compiling railway v0.1.0 (/home/learner/lab/data-structures/railway)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
     Running `target/debug/railway`
Ash (2): ["Birch", "Cedar"]
Birch (2): ["Ash", "Cedar"]
Cedar (3): ["Ash", "Birch", "Dale"]
Dale (2): ["Cedar", "Elm"]
Elm (1): ["Dale"]
Cedar to Dale: true
Ash to Elm: false
```

- `graph.entry(a).or_insert(Vec::new())` is the entry API from [[maps-and-sets]]: it finds `a`'s place in the map,
  puts an empty `Vec` there the first time, and hands back the `Vec` to change. `.push(b)` adds `b` to `a`'s
  neighbours.
- The second line adds the same edge from `b`'s end. Leave it out, and the graph becomes directed: Ash would know
  about Birch, but Birch would not know about Ash.
- Each station's list length is its degree. The degrees add up to 10, twice the 5 edges, because every edge is
  stored at both of its ends.
- `graph["Cedar"]` reads Cedar's neighbours, and `contains(&"Dale")` looks through them. `contains` wants a loan of
  an item, and the items are `&str`, so it gets `&"Dale"`. Ash and Elm are both in the graph, but not neighbours.

### Directed and weighted lists

For a directed graph, add each edge only from its start. A vertex that only has edges coming in still needs a place
in the map, with an empty list, so that every vertex is a key:

```rust
use std::collections::BTreeMap;

fn main() {
    // each pair says the first step must be done before the second
    let before = [("buy", "chop"), ("chop", "fry"), ("boil water", "cook pasta"), ("fry", "serve"), ("cook pasta", "serve")];

    let mut graph: BTreeMap<&str, Vec<&str>> = BTreeMap::new();
    for (first, then) in before {
        graph.entry(first).or_insert(Vec::new()).push(then);
        graph.entry(then).or_insert(Vec::new());
    }

    for (step, next) in &graph {
        println!("{step} -> {next:?}");
    }
}
```

```console
$ cargo run
   Compiling recipe v0.1.0 (/home/learner/lab/data-structures/recipe)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
     Running `target/debug/recipe`
boil water -> ["cook pasta"]
buy -> ["chop"]
chop -> ["fry"]
cook pasta -> ["serve"]
fry -> ["serve"]
serve -> []
```

`graph.entry(then).or_insert(Vec::new());` makes sure "serve", which no edge starts from, is in the map. For a
weighted graph, each neighbour comes with its weight, as a pair:

```rust
use std::collections::BTreeMap;

fn main() {
    // roads between towns, with their length in kilometres
    let roads = [("Ash", "Birch", 12), ("Ash", "Cedar", 30), ("Birch", "Cedar", 9)];

    let mut graph: BTreeMap<&str, Vec<(&str, u32)>> = BTreeMap::new();
    for (a, b, km) in roads {
        graph.entry(a).or_insert(Vec::new()).push((b, km));
        graph.entry(b).or_insert(Vec::new()).push((a, km));
    }

    for (town, next) in &graph {
        println!("{town}: {next:?}");
    }
}
```

```console
$ cargo run
   Compiling roads v0.1.0 (/home/learner/lab/data-structures/roads)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.04s
     Running `target/debug/roads`
Ash: [("Birch", 12), ("Cedar", 30)]
Birch: [("Ash", 12), ("Cedar", 9)]
Cedar: [("Ash", 30), ("Birch", 9)]
```

## An adjacency matrix

The other way to store a graph is an **adjacency matrix**: a grid with one row and one column for each vertex,
where the cell in row i and column j says whether there is an edge from vertex i to vertex j. The vertices are
numbered by their place in an array, and the grid is a `Vec` of rows, each a `Vec<bool>`:

```rust
fn main() {
    let stations = ["Ash", "Birch", "Cedar", "Dale", "Elm"];
    // the same lines, by the stations' positions in the array: 0 is Ash, 1 is Birch, and so on
    let lines = [(0, 1), (0, 2), (1, 2), (2, 3), (3, 4)];

    let n = stations.len();
    let mut joined = vec![vec![false; n]; n];
    for (a, b) in lines {
        joined[a][b] = true;
        joined[b][a] = true;
    }

    print!("       ");
    for name in stations {
        print!("{name:>6}");
    }
    println!();
    for i in 0..n {
        print!("{:>6} ", stations[i]);
        for j in 0..n {
            print!("{:>6}", if joined[i][j] { 1 } else { 0 });
        }
        println!();
    }
    println!("Cedar to Dale: {}", joined[2][3]);
}
```

```console
$ cargo run
   Compiling railway_grid v0.1.0 (/home/learner/lab/data-structures/railway_grid)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/railway_grid`
          Ash Birch Cedar  Dale   Elm
   Ash      0     1     1     0     0
 Birch      1     0     1     0     0
 Cedar      1     1     0     1     0
  Dale      0     0     1     0     1
   Elm      0     0     0     1     0
Cedar to Dale: true
```

- `vec![vec![false; n]; n]` is `vec![value; count]` from [[maps-and-sets]] twice: n rows, each of n `false`s.
- `joined[a][b]` is row `a`, column `b`. Setting both `joined[a][b]` and `joined[b][a]` makes the edge go both
  ways, so the grid of an undirected graph is the same when flipped along its diagonal.
- `{name:>6}` pads a value with spaces to 6 characters, lined up on the right, so the columns line up.
- Row 2 is Cedar: 1s under Ash, Birch and Dale, its three neighbours. Counting the 1s in a row gives the degree.

### Which to choose

| | Adjacency list | Adjacency matrix |
| --- | --- | --- |
| Memory | one entry per vertex and per edge end | n × n cells, whatever the number of edges |
| Is there an edge from a to b? | look through a's neighbours: O(degree of a) | read one cell: O(1) |
| Visit all of a's neighbours | O(degree of a) | read the whole row: O(n) |
| Add a vertex | add a key | add a row and a column to every row |

Most graphs in real life are **sparse**: each vertex has a few edges compared with the number of vertices. A city
of a million people where each knows about a hundred others has about fifty million friendships. A matrix for it
would have a million times a million cells, a million million, nearly all `false`. An adjacency list stores each
friendship at both ends, a hundred million entries, and nothing for the pairs who are not friends. A matrix suits
a **dense** graph, where most pairs are joined, or a small one where you often ask "are these two joined?". The searches in the next lesson visit each vertex's neighbours over and over, which is
why they use adjacency lists.

## Check yourself

Read each program and work out what it prints before you pick an answer.

```rust
let mut graph: BTreeMap<&str, Vec<&str>> = BTreeMap::new();
for (a, b) in [("a", "b"), ("b", "c"), ("c", "a"), ("c", "d")] {
    graph.entry(a).or_insert(Vec::new()).push(b);
    graph.entry(b).or_insert(Vec::new()).push(a);
}
println!("{} {:?} {}", graph["c"].len(), graph["d"], graph.len());
```

```quiz
id: predict-degree
question: What does the program above print?
options:
  - text: "`3 [\"c\"] 4`"
    correct: true
  - text: "`2 [\"c\"] 4`"
    why: "c is in three edges: b to c, c to a and c to d. Each adds c's neighbour to its list."
  - text: "`3 [] 4`"
    why: "The second line of the loop adds every edge from its other end too, so d knows c."
explain: "c has degree 3, d has only c, and the map has one key per vertex: a, b, c and d."
```

```rust
let mut streets: BTreeMap<&str, Vec<&str>> = BTreeMap::new();
for (from, to) in [("mill", "bridge"), ("bridge", "square")] {
    streets.entry(from).or_insert(Vec::new()).push(to);
}
println!("{:?} {:?}", streets.get("bridge"), streets.get("square"));
```

```quiz
id: predict-directed
question: What does the program above print?
options:
  - text: "`Some([\"square\"]) None`"
    correct: true
  - text: "`Some([\"mill\", \"square\"]) Some([\"bridge\"])`"
    why: "Each edge is added only from its start, so the graph is directed: the bridge does not know the mill."
  - text: "`Some([\"square\"]) Some([])`"
    why: "No edge starts at the square, and nothing put it in the map. That is why the lesson's recipe adds every end."
explain: "In a directed graph, only the start of an edge lists it. A vertex nothing leaves from is not a key unless you add it."
```

```rust
let n = 4;
let mut joined = vec![vec![false; n]; n];
for (a, b) in [(0, 1), (1, 2), (2, 3)] {
    joined[a][b] = true;
    joined[b][a] = true;
}
let mut count = 0;
for row in &joined {
    for cell in row {
        if *cell {
            count += 1;
        }
    }
}
println!("{count} of {}", n * n);
```

```quiz
id: predict-matrix-cells
question: What does the program above print?
options:
  - text: "`6 of 16`"
    correct: true
  - text: "`3 of 16`"
    why: "Each undirected edge sets two cells, one for each direction."
  - text: "`6 of 4`"
    why: "A matrix for 4 vertices has 4 rows of 4 cells: 16."
explain: "Three edges, two cells each. The other 10 cells are `false`, room the matrix takes whether or not there are edges."
```

```quiz
id: choose-representation
question: A map app stores 50,000 road junctions, each joined to about 4 others, and its searches visit each junction's neighbours again and again. Which fits?
options:
  - text: An adjacency list
    correct: true
  - text: An adjacency matrix
    why: "It would have 50,000 × 50,000 cells, two and a half thousand million, almost all `false`, and reading a junction's neighbours means reading a row of 50,000."
  - text: A binary search tree of the junctions
    why: A tree has no cycles and gives each node one parent. Roads form loops, so they need a graph.
explain: "The graph is sparse. A list stores about 200,000 neighbour entries, and visiting a junction's neighbours reads only its 4."
```

## Practice

**Prepare the sandbox for this task** makes `friends`, `grid_to_list` and `route_length` in
`~/lab/data-structures`, if they are not there yet.

```task
id: fix-friends
title: Friendship goes both ways
goal: |
  `~/lab/data-structures/friends` builds a graph of friendships, but it adds each one only from its first person,
  so Bo does not list Ana and Eve is missing altogether. Make the graph undirected, so that `cargo run` prints:

      Ana: ["Bo", "Cy"]
      Bo: ["Ana", "Dee"]
      Cy: ["Ana", "Dee"]
      Dee: ["Bo", "Cy", "Eve"]
      Eve: ["Dee"]

  with no warnings.
hints:
  - "An undirected edge is stored at both of its ends."
  - "Add a second line in the loop, the same as the first with `a` and `b` swapped."
folder: /home/learner/lab/data-structures/friends
setup: |
  @include shared/graphs.sh
checks:
  - name: Every friendship is listed at both people
    run: sy-run /home/learner/lab/data-structures/friends
    expect: |-
      Ana: ["Bo", "Cy"]
      Bo: ["Ana", "Dee"]
      Cy: ["Ana", "Dee"]
      Dee: ["Bo", "Cy", "Eve"]
      Eve: ["Dee"]
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/data-structures/friends
    expect: no warnings
solution: |
  cd /home/learner/lab/data-structures/friends
  cat > src/main.rs <<'RS'
  use std::collections::BTreeMap;

  fn main() {
      // pairs of people who are friends; a friendship goes both ways
      let friendships = [("Ana", "Bo"), ("Ana", "Cy"), ("Bo", "Dee"), ("Cy", "Dee"), ("Dee", "Eve")];

      let mut friends: BTreeMap<&str, Vec<&str>> = BTreeMap::new();
      for (a, b) in friendships {
          friends.entry(a).or_insert(Vec::new()).push(b);
          friends.entry(b).or_insert(Vec::new()).push(a);
      }

      for (person, theirs) in &friends {
          println!("{person}: {theirs:?}");
      }
  }
  RS
  cargo run
```

```task
id: matrix-to-list
title: From a matrix to a list
goal: |
  `~/lab/data-structures/grid_to_list` is a library package. Replace the `todo!(...)` in `to_list(names, matrix)`
  so that it turns a graph stored as an adjacency matrix into an adjacency list:

  - `names[i]` is the name of vertex i, and `matrix[i][j]` is `true` when there is an edge from vertex i to vertex
    j. The graph may be directed, so `matrix[i][j]` and `matrix[j][i]` can differ.
  - The result maps every vertex's name to the names its edges lead to, in the order of `names`. A vertex with no
    edges leading out of it maps to an empty `Vec`.

  For the names `["a", "b", "c"]` and the rows `[false, true, false]`, `[false, false, false]` and
  `[true, true, false]`, the list is `{"a": ["b"], "b": [], "c": ["a", "b"]}`.
hints:
  - "Start with `let mut graph = BTreeMap::new();`. For each `i` in `0..names.len()`, make a `Vec` of neighbours and insert it under `names[i].to_string()`."
  - "Inside, loop over `j` in `0..names.len()`, and push `names[j].to_string()` when `matrix[i][j]` is `true`."
folder: /home/learner/lab/data-structures/grid_to_list
setup: |
  @include shared/graphs.sh
checks:
  - name: The lesson's railway turns into its adjacency list
    run: |
      sy-test /home/learner/lab/data-structures/grid_to_list <<'RS'
      use grid_to_list::to_list;
      #[test]
      fn railway() {
          let names = ["Ash", "Birch", "Cedar", "Dale", "Elm"];
          let f = false;
          let t = true;
          let matrix = vec![
              vec![f, t, t, f, f],
              vec![t, f, t, f, f],
              vec![t, t, f, t, f],
              vec![f, f, t, f, t],
              vec![f, f, f, t, f],
          ];
          let list = to_list(&names, &matrix);
          assert_eq!(list.len(), 5);
          assert_eq!(list["Ash"], vec!["Birch", "Cedar"]);
          assert_eq!(list["Cedar"], vec!["Ash", "Birch", "Dale"]);
          assert_eq!(list["Elm"], vec!["Dale"]);
      }
      RS
    expect: ok
  - name: A directed graph keeps its directions, and every vertex is a key
    run: |
      sy-test /home/learner/lab/data-structures/grid_to_list <<'RS'
      use grid_to_list::to_list;
      #[test]
      fn directed() {
          let matrix = vec![vec![false, true, false], vec![false, false, false], vec![true, true, false]];
          let list = to_list(&["a", "b", "c"], &matrix);
          assert_eq!(list.len(), 3);
          assert_eq!(list["a"], vec!["b"]);
          assert!(list["b"].is_empty());
          assert_eq!(list["c"], vec!["a", "b"]);
      }
      #[test]
      fn no_vertices() {
          assert!(to_list(&[], &[]).is_empty());
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/data-structures/grid_to_list
    expect: no warnings
solution: |
  cd /home/learner/lab/data-structures/grid_to_list
  cat > src/lib.rs <<'RS'
  use std::collections::BTreeMap;

  // `names[i]` is the name of vertex i, and `matrix[i][j]` is true when there is an edge from
  // vertex i to vertex j. Gives the same graph as an adjacency list: every vertex's name, with
  // the names of the vertices its edges lead to, in the order of `names`.
  pub fn to_list(names: &[&str], matrix: &[Vec<bool>]) -> BTreeMap<String, Vec<String>> {
      let mut graph = BTreeMap::new();
      for i in 0..names.len() {
          let mut neighbours = Vec::new();
          for j in 0..names.len() {
              if matrix[i][j] {
                  neighbours.push(names[j].to_string());
              }
          }
          graph.insert(names[i].to_string(), neighbours);
      }
      graph
  }
  RS
```

```task
id: route-length
title: How long is the route?
optional: true
goal: |
  `~/lab/data-structures/route_length` is a library package with a weighted graph of roads, stored as the lesson's
  weighted list: each town maps to the towns its roads lead to, with each road's length in km. Replace the
  `todo!(...)` in `route_length(roads, towns)` so that it adds up the length of a route that goes through `towns`
  in order:

  - With the lesson's roads, `["Ash", "Birch", "Cedar"]` is `Some(21)`, 12 then 9, and `["Cedar", "Ash", "Birch"]`
    is `Some(42)`.
  - It is `None` when two towns next to each other in the route have no road from the first to the second, or when
    a town is not in the map at all.
  - A route of one town, or none, is `Some(0)`.
hints:
  - "Loop over `i` in `1..towns.len()`: each step goes from `towns[i - 1]` to `towns[i]`. For one town or none, that range is empty."
  - "`roads.get(from)?` gives the town's roads, or returns `None` from the function at once if it is not in the map."
  - "Look through the roads for the one whose town is `to`, keep its length in an `Option`, and add it with `total += road?;`."
folder: /home/learner/lab/data-structures/route_length
setup: |
  @include shared/graphs.sh
checks:
  - name: Routes along roads add up their lengths
    run: |
      sy-test /home/learner/lab/data-structures/route_length <<'RS'
      use std::collections::BTreeMap;
      use route_length::route_length;
      fn roads() -> BTreeMap<&'static str, Vec<(&'static str, u32)>> {
          let mut graph = BTreeMap::new();
          for (a, b, km) in [("Ash", "Birch", 12), ("Ash", "Cedar", 30), ("Birch", "Cedar", 9)] {
              graph.entry(a).or_insert(Vec::new()).push((b, km));
              graph.entry(b).or_insert(Vec::new()).push((a, km));
          }
          graph
      }
      #[test]
      fn along_roads() {
          let r = roads();
          assert_eq!(route_length(&r, &["Ash", "Birch", "Cedar"]), Some(21));
          assert_eq!(route_length(&r, &["Cedar", "Ash", "Birch"]), Some(42));
          assert_eq!(route_length(&r, &["Ash", "Cedar"]), Some(30));
          assert_eq!(route_length(&r, &["Ash", "Birch", "Ash", "Birch"]), Some(36));
      }
      #[test]
      fn short_routes() {
          let r = roads();
          assert_eq!(route_length(&r, &["Birch"]), Some(0));
          assert_eq!(route_length(&r, &[]), Some(0));
      }
      RS
    expect: ok
  - name: A missing road or town gives None, and one-way roads count one way only
    run: |
      sy-test /home/learner/lab/data-structures/route_length <<'RS'
      use std::collections::BTreeMap;
      use route_length::route_length;
      #[test]
      fn missing() {
          let mut r = BTreeMap::new();
          r.insert("Ash", vec![("Birch", 12)]);
          r.insert("Birch", vec![]);
          assert_eq!(route_length(&r, &["Ash", "Birch"]), Some(12));
          assert_eq!(route_length(&r, &["Birch", "Ash"]), None);
          assert_eq!(route_length(&r, &["Ash", "Dale"]), None);
          assert_eq!(route_length(&r, &["Dale", "Ash"]), None);
          assert_eq!(route_length(&r, &["Ash", "Ash"]), None);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/data-structures/route_length
    expect: no warnings
solution: |
  cd /home/learner/lab/data-structures/route_length
  cat > src/lib.rs <<'RS'
  use std::collections::BTreeMap;

  // `roads` maps each town to the towns its roads lead to, with each road's length in km.
  // Gives the length of the route that goes through `towns` in order, or None when two towns
  // next to each other in the route have no road from the first to the second. A route of one
  // town, or none, is 0 km.
  pub fn route_length(roads: &BTreeMap<&str, Vec<(&str, u32)>>, towns: &[&str]) -> Option<u32> {
      let mut total = 0;
      for i in 1..towns.len() {
          let from = towns[i - 1];
          let to = towns[i];
          let mut road = None;
          for (next, km) in roads.get(from)? {
              if *next == to {
                  road = Some(*km);
              }
          }
          total += road?;
      }
      Some(total)
  }
  RS
```

```mistakes Common mistakes
- **Storing an undirected edge once.** It builds and runs, and half the graph is missing: the second person in each
  pair never learns about the first. Add the edge from both ends.
- **Leaving out vertices with no edges going out.** In a directed graph, a vertex that is only ever the end of an
  edge is not a key unless you add it, and `graph["serve"]` then panics with `no entry found for key`. Add every
  vertex, with an empty list if it has to be.
- **Reading a vertex that is not there with square brackets.** `graph["Fir"]` panics with `no entry found for key`.
  Use `graph.get("Fir")`, which gives `None`.
- **Passing a plain `&str` to `contains`.** `graph["Ash"].contains("Elm")` gives ``error[E0308]: mismatched types``
  with ``expected `&&str`, found `&str` ``. The list holds `&str` items and `contains` wants a loan of one:
  `contains(&"Elm")`.
- **A `HashMap` for the vertices when the output must not change.** The graph is right, but the vertices print in
  a different order on each run. A `BTreeMap` keeps them sorted.
```

## Words from this lesson

- **graph**: a set of vertices and the edges between them.
- **vertex**: one of the things a graph joins, such as a station; also called a node.
- **edge**: a link between two vertices.
- **neighbour** (adjacent): a vertex joined to another by an edge.
- **degree**: the number of edges at a vertex.
- **path**: a way from one vertex to another along edges.
- **cycle**: a path that comes back to its start without using an edge twice.
- **connected**: having a path between every two vertices.
- **undirected** and **directed graph**: edges that go both ways, and edges that go from one vertex to another.
- **DAG** (directed acyclic graph): a directed graph with no cycles.
- **weighted graph**: a graph whose edges each carry a number, their weight.
- **adjacency list**: a graph stored as each vertex with the list of its neighbours.
- **adjacency matrix**: a graph stored as a grid, with a cell for every pair of vertices.
- **sparse** and **dense**: having few edges compared with the pairs of vertices, and having most pairs joined.
