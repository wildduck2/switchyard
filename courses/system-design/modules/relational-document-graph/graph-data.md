---
id: graph-data
title: "Graph data"
summary: "When the relationships matter more than the entities, you model data as a graph: vertices for things, edges for the connections between them, each carrying properties. The query a graph makes cheap is the one the other models make dear -- following a connection to arbitrary depth, 'friends of friends of friends' or 'everyone descended from this ancestor', where you do not know in advance how many hops it takes. This lesson builds a property graph as vertex and edge tables in Postgres, walks it to arbitrary depth with a recursive query, and shows why a fixed number of joins can never express a variable-length traversal."
minutes: 34
objectives:
  - "Model data as a property graph: vertices and edges, each with properties, as the natural fit for many-to-many data"
  - "Express a variable-length traversal with a recursive query and run it to arbitrary depth"
  - "Show why N fixed joins can only ever reach exactly N hops, so they cannot answer a reachability or shortest-path question"
  - "Read the shape of the equivalent Cypher traversal and map it to the recursive query"
  - "Name the workloads where a graph is the right model and where it is overkill"
sources:
  - title: "Designing Data-Intensive Applications, Chapter 3: Data Models and Query Languages"
    url: https://dataintensive.net/
resources:
  - title: "PostgreSQL: WITH Queries (Common Table Expressions)"
    url: https://www.postgresql.org/docs/17/queries-with.html
    kind: reference
    note: "RECURSIVE CTEs are how a relational engine walks a graph to arbitrary depth; the section this lesson leans on."
  - title: "Neo4j: Cypher Query Language"
    url: https://neo4j.com/docs/cypher-manual/current/introduction/
    kind: reference
    note: "The declarative graph language DDIA uses for its examples; we map its traversal shape onto the recursive query."
---

The relational model is organised around the join and the document model around locality, and both
treat relationships as something to assemble from keys or embed in a tree. A graph does the opposite:
it makes the **relationship a first-class thing you store and follow**. You model the world as
**vertices** (also called nodes) for the entities and **edges** for the connections between them, and
in a property graph each vertex and each edge carries a bag of properties -- a label and some
key-value pairs. A person is a vertex, a city is a vertex, and `Ada -[:LIVES_IN]-> Portland` is an
edge with its own type and its own properties.

This looks like it could just be a `person` table and a `lives_in` table with two foreign keys, and
for a single hop it is exactly that. The graph earns its place when the relationships are dense and,
above all, when the interesting queries follow those relationships to a depth you do not know in
advance. "Who are Ada's friends" is one hop and any model does it. "Who are Ada's friends' friends,
out to however many hops it takes to reach Cyd, and what is the shortest such chain" is a
**variable-length traversal**, and that is the query a graph makes cheap and the other models make
genuinely hard.

```mermaid
flowchart LR
  Ada((Ada)) -->|KNOWS| Ber((Ber))
  Ber -->|KNOWS| Cyd((Cyd))
  Cyd -->|KNOWS| Dot((Dot))
  Ada -->|KNOWS| Eve((Eve))
  Eve -->|KNOWS| Dot
```

Ask "can Ada reach Dot, and in how few hops" of that picture. Your eye does it instantly because it
just follows arrows until it arrives. Notice you did not decide up front how many arrows to follow --
you followed until you got there. That "until you got there" is the thing a fixed query cannot say.

## Building a property graph in tables

We do not need a dedicated graph database to see the behaviour; a property graph is two tables -- one
for vertices, one for edges -- and the interesting part is the query, not the storage. Start a
Postgres and wait for it.

```console runnable
$ docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17
66e53735ced507d14503ba76d181e4880aac583d25ad59df7c32ffe28e1163ab
```

```console runnable
$ wait-for --timeout 60 "docker exec pg pg_isready -U postgres"
```

Vertices get an id and a label; edges name a source, a target and a type. This is the generic shape
any property graph reduces to, and it is deliberately not a `friend` table -- the same two tables
hold people, cities, companies and every kind of edge between them at once, which is itself part of
the graph model's pitch.

```console runnable
$ docker exec -i pg psql -U postgres <<'SQL'
CREATE TABLE vertex (id int PRIMARY KEY, label text NOT NULL);
CREATE TABLE edge (
  src  int NOT NULL REFERENCES vertex(id),
  dst  int NOT NULL REFERENCES vertex(id),
  type text NOT NULL
);
INSERT INTO vertex VALUES (1,'Ada'),(2,'Ber'),(3,'Cyd'),(4,'Dot'),(5,'Eve');
INSERT INTO edge VALUES
  (1,2,'KNOWS'), (2,3,'KNOWS'), (3,4,'KNOWS'),
  (1,5,'KNOWS'), (5,4,'KNOWS');
SQL
CREATE TABLE
CREATE TABLE
INSERT 0 5
INSERT 0 5
```

That is the graph drawn above: Ada reaches Dot two ways, a three-hop chain through Ber and Cyd and a
two-hop chain through Eve.

## The query a fixed join cannot write

First see the wall. One hop from Ada is one join. Two hops is two joins. You can keep going, but each
query reaches *exactly* that many hops -- no more, no fewer -- because the number of joins is fixed
when you write the SQL, and it is the number of hops.

```console runnable
$ docker exec -i pg psql -U postgres -tA <<'SQL'
-- exactly two hops from Ada, no other depth
SELECT DISTINCT v2.label
FROM edge e1
JOIN edge e2 ON e2.src = e1.dst
JOIN vertex v2 ON v2.id = e2.dst
WHERE e1.src = 1;
SQL
Dot
Cyd
```

That reaches Cyd (Ada->Ber->Cyd) and Dot (Ada->Eve->Dot) -- the vertices exactly two hops away. It
cannot tell you Dot is also three hops away, and it cannot answer "is Dot reachable at all," because
to do that you would need to try one hop, then two, then three, then stop when you arrive -- and you
cannot write "then stop when you arrive" as a fixed list of joins. For a graph whose depth you do not
know -- an org chart, a dependency tree, a social network -- the fixed-join approach is not slow, it
is *impossible*, because you would have to know the answer (the number of hops) in order to write the
query that finds it.

## The recursive query that can

A relational engine answers this with a `RECURSIVE` common table expression: start from a seed set,
repeatedly apply the edge step, and union the results until no new vertices appear. That "until no new
vertices appear" is the loop the fixed joins could not express.

```console runnable
$ docker exec -i pg psql -U postgres -tA -F '|' <<'SQL'
WITH RECURSIVE reach(id, hops) AS (
  SELECT 1, 0                                 -- seed: Ada, zero hops
  UNION
  SELECT e.dst, r.hops + 1                    -- step: follow one more edge
  FROM reach r JOIN edge e ON e.src = r.id
)
SELECT v.label, min(reach.hops) AS shortest
FROM reach JOIN vertex v ON v.id = reach.id
WHERE reach.id <> 1
GROUP BY v.label
ORDER BY shortest, v.label;
SQL
Ber|1
Eve|1
Cyd|2
Dot|2
```

The `UNION` is doing the work: it dedupes, so a vertex reached by two paths is kept once, and the
recursion halts when a step adds nothing new -- which is how it terminates on a graph with cycles
instead of looping forever. The result is every vertex Ada can reach and the fewest hops to each:
Dot shows up once, at its shortest distance of two, even though a three-hop path to it also exists.
That is a reachability-and-shortest-path answer, and no fixed number of joins could have produced it.

```mermaid
stateDiagram-v2
  [*] --> Seed: start at Ada (0 hops)
  Seed --> Step: follow one edge
  Step --> Step: new vertices found, follow again
  Step --> Done: a step adds nothing new
  Done --> [*]
```

## The same traversal in a graph language

A graph database expresses this declaratively, the way SQL expresses a join declaratively. In
Neo4j's Cypher -- the language DDIA uses for its examples -- the two-hops-or-more reachability query
is a single pattern with a variable-length edge, written `*`:

```text
MATCH (a {name:'Ada'})-[:KNOWS*]->(b)
RETURN DISTINCT b.name
```

The `[:KNOWS*]` means "one or more KNOWS edges," and that little star is the whole difference from the
relational world: the traversal depth is part of the pattern, not baked into the query's structure.
You can bound it (`*1..3`), ask for the shortest path (`shortestPath(...)`), or leave it open, and the
engine walks the graph the way your eye did. The recursive CTE above is the relational engine doing
the same walk with more ceremony; a graph query language makes the walk the primitive. The lesson is
not that one syntax is nicer -- it is that the *operation*, following a relationship to an unknown
depth, is first-class in a graph and bolted-on everywhere else.

## When a graph is the right model, and when it is overkill

Reach for a graph when the data is densely connected and the queries traverse those connections to
depths you cannot fix in advance: social networks (degrees of separation, mutual connections),
recommendation and fraud rings, knowledge graphs, network and dependency topologies, routing and
"shortest path between." The property graph also shines when the *kinds* of relationship are open and
growing -- one edge table absorbs a new relationship type without a schema change, where the
relational model would want a new join table.

It is overkill when your relationships are shallow and known. "A post has an author," "an order has
a customer" -- these are one hop, the relational model does them with a foreign key and a single
join, and wrapping them in a graph buys nothing but an unfamiliar engine. The honest test is the one
from the start of this lesson: **do your important queries follow relationships to a depth you cannot
write down in advance?** If yes, a graph makes the hard query cheap. If no, you are paying for power
you will not use, and the relational model -- or, for self-contained trees, the document model -- is
the simpler right answer. The next lesson puts all three side by side and turns this into a decision
you can defend.

```console runnable
$ docker rm -f pg
pg
```

```quiz
id: gd-firstclass
question: "What does the property-graph model treat as a first-class thing that the relational and document models do not?"
options:
  - text: "The relationship itself -- an edge you store and follow directly, with its own type and properties"
    correct: true
  - text: "The transaction, which graphs support and the other models do not"
    correct: false
  - text: "The schema, which a graph enforces more strictly than tables"
    correct: false
  - text: "The index, which only graph databases provide"
    correct: false
explain: "A graph stores entities as vertices and the connections between them as edges that carry their own type and properties, so a relationship is a thing you follow directly rather than a key you join on or a subtree you embed. That is what makes traversal -- following connections -- the model's native operation, and it is why dense, deeply connected data fits a graph where it strains the other two models."
```

```quiz
id: gd-fixedjoins
question: "Why can a query written as N fixed joins not answer 'is Dot reachable from Ada, and in how few hops?'"
options:
  - text: "N joins reach exactly N hops; answering reachability requires looping -- try one hop, then two, then stop when you arrive -- and a fixed join list cannot express 'stop when you arrive'"
    correct: true
  - text: "Joins cannot follow a relationship more than once in a single query"
    correct: false
  - text: "The join would return duplicates that make the hop count unreadable"
    correct: false
  - text: "Foreign keys forbid a row from being joined to itself"
    correct: false
explain: "The number of joins is fixed when you write the SQL, and it equals the number of hops, so each such query reaches one specific depth and no other. Reachability and shortest-path are variable-length: you follow edges until you arrive or run out, which you cannot know in advance. Expressing that needs a recursive CTE (or a graph language's variable-length edge), where the loop runs until a step adds nothing new."
```

```quiz
id: gd-union
question: "In the recursive CTE, what does the UNION (rather than UNION ALL) accomplish for a graph that may contain cycles?"
options:
  - text: "It dedupes vertices already seen, so a vertex reached by multiple paths is kept once and the recursion halts when a step adds nothing new, which is how it terminates on a cycle"
    correct: true
  - text: "It sorts the results by hop count so the shortest path appears first"
    correct: false
  - text: "It makes the recursion run in parallel across edges"
    correct: false
  - text: "It converts the edges to undirected so traversal can go both ways"
    correct: false
explain: "UNION removes duplicate rows between iterations, so once every reachable vertex has appeared, the next step produces nothing new and the recursion stops. That termination is essential on a graph with cycles -- UNION ALL would keep re-adding vertices around the loop forever. Deduping is also why a vertex reachable by several paths is reported once, at its shortest hop count after the GROUP BY."
```

## Practice

```task
id: gd-reach
title: "Walk a graph to arbitrary depth"
goal: |
  The setup has started a Postgres container `pg` (trust auth, ready). Through
  `docker exec -i pg psql -U postgres`, build a property graph and traverse it.

  1. Create `vertex(id int primary key, label text not null)` and
     `edge(src int not null references vertex(id), dst int not null references vertex(id),
     type text not null)`.
  2. Insert five vertices: `(1,'Ada')`, `(2,'Ber')`, `(3,'Cyd')`, `(4,'Dot')`, `(5,'Eve')`.
  3. Insert five KNOWS edges forming two paths from Ada to Dot: `1->2`, `2->3`, `3->4` (the
     three-hop path through Ber and Cyd) and `1->5`, `5->4` (the two-hop path through Eve).

  The checks run a two-fixed-join query (reaches exactly two hops) and a recursive CTE (reaches every
  depth and reports the shortest). These are invariants over the graph you build.
hints:
  - "The edge table is generic: src, dst, type. Direction matters -- insert the edges exactly as listed."
  - "A RECURSIVE CTE seeds with Ada and zero hops, then `SELECT e.dst, hops+1 FROM reach JOIN edge ON edge.src = reach.id`, combined with UNION so it terminates."
  - "GROUP BY the vertex and take min(hops) to report the shortest distance when a vertex is reachable by more than one path."
checks:
  - name: "Two fixed joins reach exactly the two-hop vertices"
    run: docker exec -i pg psql -U postgres -tA -c "SELECT DISTINCT v2.label FROM edge e1 JOIN edge e2 ON e2.src=e1.dst JOIN vertex v2 ON v2.id=e2.dst WHERE e1.src=1 ORDER BY v2.label"
    expect: |
      Cyd
      Dot
  - name: "The recursive walk reaches every vertex at its shortest hop count"
    run: docker exec -i pg psql -U postgres -tA -F '|' -c "WITH RECURSIVE reach(id,hops) AS (SELECT 1,0 UNION SELECT e.dst, r.hops+1 FROM reach r JOIN edge e ON e.src=r.id) SELECT v.label, min(reach.hops) FROM reach JOIN vertex v ON v.id=reach.id WHERE reach.id<>1 GROUP BY v.label ORDER BY min(reach.hops), v.label"
    expect: |
      Ber|1
      Eve|1
      Cyd|2
      Dot|2
  - name: "Dot is reachable, at shortest distance 2 (not 3)"
    run: docker exec -i pg psql -U postgres -tA -c "WITH RECURSIVE reach(id,hops) AS (SELECT 1,0 UNION SELECT e.dst, r.hops+1 FROM reach r JOIN edge e ON e.src=r.id) SELECT min(hops) FROM reach WHERE id=4"
    expect: "2"
setup: |
  docker rm -f pg >/dev/null 2>&1 || true
  docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17 >/dev/null
  wait-for --timeout 60 "docker exec pg pg_isready -U postgres"
solution: |
  docker exec -i pg psql -U postgres <<'SQL'
  CREATE TABLE vertex (id int PRIMARY KEY, label text NOT NULL);
  CREATE TABLE edge (
    src int NOT NULL REFERENCES vertex(id),
    dst int NOT NULL REFERENCES vertex(id),
    type text NOT NULL
  );
  INSERT INTO vertex VALUES (1,'Ada'),(2,'Ber'),(3,'Cyd'),(4,'Dot'),(5,'Eve');
  INSERT INTO edge VALUES (1,2,'KNOWS'),(2,3,'KNOWS'),(3,4,'KNOWS'),(1,5,'KNOWS'),(5,4,'KNOWS');
  SQL
```
