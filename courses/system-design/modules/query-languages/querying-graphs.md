---
id: querying-graphs
title: "Querying graphs"
summary: "The question a graph makes cheap is the one a relational join makes dear: follow an edge an unknown number of times. 'Everyone Alice can reach through friends of friends' has no fixed join count, so plain SQL cannot express it -- you would need a self-join for each hop and you do not know how many hops there are. Two languages solve it. Recursive SQL walks the edges with a WITH RECURSIVE fixpoint, inside the same engine that holds your relational data. Cypher walks them with a single variable-length pattern. This lesson builds one small graph as a Postgres edges table and as a Neo4j property graph, asks the same reachability question of both, and compares what each language makes you say."
minutes: 34
objectives:
  - "Explain why variable-length traversal is the query a graph makes cheap and a fixed join makes impossible"
  - "Walk a graph with a WITH RECURSIVE query, naming the base case, the recursive case and what terminates it"
  - "Walk the same graph with a Cypher variable-length pattern and read the one token that replaces the whole recursion"
  - "Compare recursive SQL and Cypher on conciseness, and on running inside your relational engine versus a second system"
  - "Assert the reachable set as an invariant read off captured query output"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Chapter 2: Data Models and Query Languages"
    url: https://dataintensive.net/
resources:
  - title: "PostgreSQL: WITH Queries (Common Table Expressions)"
    url: https://www.postgresql.org/docs/17/queries-with.html
    kind: reference
  - title: "Neo4j Cypher Manual: Patterns"
    url: https://neo4j.com/docs/cypher-manual/current/patterns/
    kind: reference
---

Most queries you have written have a fixed shape. "Join orders to customers" is one join; "join
orders to customers to regions" is two. You can see the joins in the query because you knew, when you
wrote it, how many there would be. Graph queries break that assumption. The defining graph question
is **reach an unknown distance**: who can Alice reach through friends of friends of friends, however
many "of friends" that turns out to be? How deep is this org chart under a given manager? Which parts
depend, transitively, on this one failing service?

You cannot write that in plain SQL, and the reason is worth stating exactly: a join is a fixed number
of steps, and this question has a number of steps you do not know until you run it. One hop is a
self-join of the edges table. Two hops is two self-joins. "However many hops it takes to stop finding
new nodes" is not a join at all -- it is a loop, repeated until nothing new appears. The relational
model, built on fixed-arity joins, has no word for "repeat until a fixpoint." That missing word is
the whole reason graph traversal gets its own treatment, and two languages supply it in very different
styles.

```mermaid
flowchart LR
  A["alice"] --> B["bob"]
  A --> C["carol"]
  B --> D["dave"]
  C --> D
  D --> E["erin"]
```

That is the graph for the whole lesson: a small directed "knows" graph. The question, both ways, is
the same -- *who is reachable from alice?* The answer is bob and carol one hop out, dave two hops out
by either path, and erin three hops out: four nodes, found by following edges until no new node
appears.

## Recursive SQL: the fixpoint, spelled out

Bring up a Postgres and store the graph the way a relational database stores a graph -- as an edges
table, one row per edge.

```console runnable
$ docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17
d11266c761655a27a8bbcd5bc870e2f639c13927b9bce9993d06788f780b615c
$ wait-for "docker exec pg pg_isready -q" --timeout 60
$ docker exec -i pg psql -U postgres <<'SQL'
CREATE TABLE edges (src text, dst text);
INSERT INTO edges VALUES
  ('alice','bob'), ('alice','carol'),
  ('bob','dave'), ('carol','dave'), ('dave','erin');
SQL
CREATE TABLE
INSERT 0 5
```

A single self-join finds only the one-hop neighbours, and that is the wall you hit: it cannot go
further without you writing another join by hand, and you do not know how many to write.

```console runnable
$ docker exec pg psql -U postgres -c "SELECT dst FROM edges WHERE src = 'alice' ORDER BY dst"
  dst
-------
 bob
 carol
(2 rows)
```

`WITH RECURSIVE` supplies the missing "repeat until" word. It has three parts, and naming them is the
skill. The **base case** is the starting set -- alice's direct neighbours. The **recursive case**
joins the edges table to the rows found *so far*, producing the next hop. The two are combined with
`UNION`, which both stacks the results and, by discarding duplicates, is what makes the loop
**terminate**: once every reachable node is already in the set, the recursive case produces nothing
new and the engine stops.

```console runnable
$ docker exec -i pg psql -U postgres <<'SQL'
WITH RECURSIVE reach(node, depth) AS (
    SELECT dst, 1 FROM edges WHERE src = 'alice'          -- base case: one hop from alice
  UNION
    SELECT e.dst, r.depth + 1                             -- recursive case: one more hop
    FROM edges e JOIN reach r ON e.src = r.node           -- ... from the nodes found so far
)
SELECT node, min(depth) AS depth
FROM reach
GROUP BY node
ORDER BY depth, node;
SQL
 node  | depth
-------+-------
 bob   |     1
 carol |     1
 dave  |     2
 erin  |     3
(4 rows)
```

That returns bob and carol at depth 1, dave at depth 2, erin at depth 3 -- the whole reachable set
and how far each node sits. Read the query as a loop the engine runs for you: start with the base set,
feed it through the recursive case to get the next layer, add the new nodes, and repeat until a layer
adds nothing. The `UNION` deduplication is the terminator; use `UNION ALL` on a graph with a cycle and
it never stops, which is why a traversal over possibly-cyclic data carries a visited-set or a depth
cap. On this directed acyclic graph `UNION` alone is enough.

```mermaid
stateDiagram-v2
  [*] --> Base: alice's neighbours
  Base --> Recurse: join edges to rows so far
  Recurse --> Recurse: new nodes found, add them
  Recurse --> Done: a pass adds nothing new
  Done --> [*]
  note right of Recurse
    UNION discards duplicates;
    that is what makes it stop
  end note
```

The strength of recursive SQL is not its beauty -- it is that the traversal runs inside the same
engine, in the same transaction, next to your ordinary tables. You can join the reachable set straight
back to your relational data with no second system, no export, no copy that can fall out of date. The
weakness is exactly what you just read: the fixpoint, the base and recursive split, and the
termination are all your responsibility, written out longhand.

## Cypher: the same walk in one token

Now the same graph in Neo4j, a database whose data model *is* the graph, so the traversal is native
rather than reconstructed. Neo4j takes longer to come up than Postgres, so give the readiness wait
plenty of room.

```console runnable
$ docker run -d --name neo -e NEO4J_AUTH=none neo4j:5.26
Unable to find image 'neo4j:5.26' locally
5.26: Pulling from library/neo4j
4f4fb700ef54: Pull complete
1281e0457cd6: Pull complete
d1c50e13dd27: Pull complete
4b250459a379: Pull complete
fa72231e8309: Pull complete
7eeada2a1a60: Download complete
eae099be233a: Download complete
Digest: sha256:577eb43120e8688e62e753e962c47d30044ecaa95147ee5386c29f226b878008
Status: Downloaded newer image for neo4j:5.26
96f5a37420ae26b5dda24088892b5ff6dfd20623c03b6371d0e1728df71aeb34
$ wait-for "docker exec neo cypher-shell 'RETURN 1'" --timeout 120
```

Build the identical graph as nodes and relationships:

```console runnable
$ docker exec neo cypher-shell "
>   CREATE (a:Person {name:'alice'}), (b:Person {name:'bob'}),
>          (c:Person {name:'carol'}), (d:Person {name:'dave'}),
>          (e:Person {name:'erin'})
>   CREATE (a)-[:KNOWS]->(b), (a)-[:KNOWS]->(c),
>          (b)-[:KNOWS]->(d), (c)-[:KNOWS]->(d), (d)-[:KNOWS]->(e)
> "
```

Here is the whole point of a graph query language. The entire recursion above -- base case, recursive
case, union, termination -- collapses into one pattern. The `*1..` after the relationship means
"follow a KNOWS edge one or more times," and the engine handles the repeat-until-fixpoint for you:

```console runnable
$ docker exec neo cypher-shell "
>   MATCH (:Person {name:'alice'})-[:KNOWS*1..]->(p:Person)
>   RETURN DISTINCT p.name AS node ORDER BY node
> "
node
"bob"
"carol"
"dave"
"erin"
```

Same four nodes. The difference is everything that is *not* in the Cypher query: no base case, no
recursive case, no explicit union, no termination condition. You described the shape of the path you
wanted -- a person, then one-or-more KNOWS hops, then another person -- and the engine found every
such path. The `*1..` is doing exactly what `WITH RECURSIVE` did, but it is a built-in of the language
because traversal is the thing the language is for. Add a bound like `*1..2` and you have "within two
hops," which in recursive SQL is a `WHERE depth <= 2` you add to the recursive case.

So which do you reach for? The comparison is not about power -- both express the traversal, and DDIA's
point is precisely that the query languages differ in style while the underlying expressive power is
similar. It is about where the data lives. If the graph is a few relationships inside a
mostly-relational system, recursive SQL keeps everything in one engine and one transaction, and that
operational simplicity usually wins. If the graph *is* the workload -- deep traversals, shortest
paths, pattern matching over a web of many-to-many edges as the main thing the system does -- a graph
database makes those queries both shorter to write and faster to run, and the cost is running and
operating a second datastore. You are trading a concise, fast traversal against one fewer system to
keep alive.

```console runnable
$ docker rm -f pg neo
pg
neo
```

```quiz
id: qg-why-not-sql
question: "Why can plain SQL with ordinary joins not answer 'who is reachable from alice through any number of KNOWS hops'?"
options:
  - text: "A join is a fixed number of steps chosen when the query is written, but this question needs the edge followed an unknown number of times -- a loop until no new node appears, which fixed-arity joins cannot express"
    correct: true
  - text: "SQL cannot read a table that references itself, so an edges table is illegal"
    correct: false
  - text: "Joins only work between two different tables, and both ends of an edge are in the same table"
    correct: false
  - text: "SQL has no way to compare two text columns like src and dst for equality"
    correct: false
explain: "One hop is one self-join, two hops is two, and 'however many it takes' is not a join count at all -- it is a repeat-until-fixpoint, a loop. The relational model is built on joins of fixed arity, so it has no word for 'keep following the edge until nothing new turns up.' That missing word is supplied by WITH RECURSIVE in SQL and by the variable-length pattern in Cypher; everything else about graph querying follows from needing it."
```

```quiz
id: qg-recursive-parts
question: "In a WITH RECURSIVE reachability query, what makes the recursion terminate?"
options:
  - text: "A fixed iteration limit built into Postgres that stops every recursive CTE after a set number of passes"
    correct: false
  - text: "UNION discards duplicate rows, so once every reachable node is already in the set the recursive case produces nothing new and the engine stops"
    correct: true
  - text: "The ORDER BY at the end, which signals the engine that no more rows are wanted"
    correct: false
  - text: "The base case, which is only evaluated once and therefore bounds the whole query"
    correct: false
explain: "The recursive case keeps joining the edges table to the rows found so far, producing each next hop. UNION combines base and recursive results while discarding duplicates, so when a pass rediscovers only nodes already present it contributes nothing and the fixpoint is reached. UNION ALL keeps duplicates and would loop forever on a cycle, which is why a traversal over possibly-cyclic data needs a visited-set or a depth cap. On a DAG, UNION's deduplication alone terminates it."
```

```quiz
id: qg-cypher-vs-sql
question: "Cypher's (:Person {name:'alice'})-[:KNOWS*1..]->(p) answers the same question as the whole WITH RECURSIVE query. What is the real trade between them, given both can express the traversal?"
options:
  - text: "Cypher is strictly more powerful, since recursive SQL cannot bound the hop count"
    correct: false
  - text: "They have similar expressive power; the trade is operational -- recursive SQL keeps the traversal in your existing relational engine and transaction, while Cypher is shorter and faster for deep traversal but means running a second datastore"
    correct: true
  - text: "Recursive SQL is always faster because it avoids the overhead of a graph engine"
    correct: false
  - text: "Cypher cannot join its results back to relational tables, so it is only for standalone graphs"
    correct: false
explain: "Both express the repeat-until-fixpoint traversal, so the choice is not about what is possible. Recursive SQL runs inside the engine that already holds your data, in one transaction, with no second system to operate and no copy to keep in sync -- which usually wins when the graph is a small part of a relational workload. A graph database makes deep traversals, shortest paths and pattern matching both terser to write and faster to execute, at the cost of operating another datastore -- which wins when the graph is the workload itself. The *1.. token versus the base-and-recursive longhand is the visible tip of that trade."
```

```task
id: qg-reach-the-set
title: "Reach the whole set with a recursive walk"
goal: |
  Work in /home/learner/lab/query-languages/graphs. The setup has brought up a Postgres container
  named pg and built an edges(src, dst) table holding a small directed graph. There is a start node
  named 'alice'.

  Using a single WITH RECURSIVE query, compute the set of nodes reachable from 'alice' by following
  one or more edges, and write two files on the node:

  1. reach.txt -- the reachable node names, one per line, sorted, NOT including 'alice' itself.
  2. count.txt -- a single line with the number of reachable nodes.

  Run psql inside the container with docker exec pg psql -U postgres and redirect its output to the
  files. Use -tA so there are no table borders or row-count footers to confuse the check.
folder: /home/learner/lab/query-languages/graphs
setup: |
  mkdir -p /home/learner/lab/query-languages/graphs
  rm -f /home/learner/lab/query-languages/graphs/*.txt
  docker rm -f pg >/dev/null 2>&1 || true
  docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17 >/dev/null
  wait-for "docker exec pg pg_isready -q" --timeout 60
  docker exec -i pg psql -U postgres -q <<'SQL'
  CREATE TABLE edges (src text, dst text);
  INSERT INTO edges VALUES
    ('alice','bob'), ('alice','carol'),
    ('bob','dave'), ('carol','dave'), ('dave','erin');
  SQL
hints:
  - "The base case is SELECT dst FROM edges WHERE src = 'alice'; the recursive case joins edges to the rows found so far on edges.src = reach.node."
  - "Combine the two cases with UNION, not UNION ALL, so duplicate nodes (dave is reachable two ways) collapse and the recursion terminates."
  - "SELECT DISTINCT node ... ORDER BY node with -tA gives one clean name per line; pipe a count query to count.txt separately."
checks:
  - name: "The reachable set is exactly bob, carol, dave, erin, sorted"
    run: cd /home/learner/lab/query-languages/graphs && test -s reach.txt && cat reach.txt
    expect: |
      bob
      carol
      dave
      erin
  - name: "The count of reachable nodes is four"
    run: cd /home/learner/lab/query-languages/graphs && test -s count.txt && cat count.txt
    expect: "4"
solution: |
  cd /home/learner/lab/query-languages/graphs
  docker exec pg psql -U postgres -tA -c "
    WITH RECURSIVE reach(node) AS (
        SELECT dst FROM edges WHERE src = 'alice'
      UNION
        SELECT e.dst FROM edges e JOIN reach r ON e.src = r.node
    )
    SELECT DISTINCT node FROM reach ORDER BY node
  " > reach.txt
  docker exec pg psql -U postgres -tA -c "
    WITH RECURSIVE reach(node) AS (
        SELECT dst FROM edges WHERE src = 'alice'
      UNION
        SELECT e.dst FROM edges e JOIN reach r ON e.src = r.node
    )
    SELECT count(DISTINCT node) FROM reach
  " > count.txt
```

```mistakes
- mistake: "Reaching for a graph database the moment the word 'graph' appears"
  fix: "If the graph is a few relationships inside a mostly-relational system, WITH RECURSIVE keeps the traversal in the engine you already run, in one transaction, with nothing to export or keep in sync. Add a second datastore only when deep traversal or pattern matching is the workload, and weigh it as one more system to operate."
- mistake: "Writing the recursive case with UNION ALL on a graph that may have cycles"
  fix: "UNION ALL keeps duplicates, so a cycle feeds itself forever and the query never returns. Use UNION to deduplicate, which also terminates the fixpoint, and on genuinely cyclic data carry a visited-set or a depth cap in the recursive case."
- mistake: "Expecting one self-join to answer a variable-length traversal"
  fix: "A single self-join reaches exactly one hop. The question asks for an unknown number of hops, which is a loop, not a join. Express it with WITH RECURSIVE in SQL or a variable-length pattern like KNOWS*1.. in Cypher; a fixed stack of joins can only ever reach a fixed depth."
```
