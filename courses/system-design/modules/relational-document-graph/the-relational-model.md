---
id: the-relational-model
title: "The relational model"
summary: "Codd's 1970 model is the one most data still lives in, and it is worth knowing why it won rather than treating it as the default. It makes one promise -- you describe the data as relations and say what you want, and the engine decides how to get it -- and that promise is what let normalization, joins and ad-hoc queries all become cheap at once. This lesson builds a normalized schema in a real Postgres, runs the joins the model was designed for, and reads the plan the optimizer chose, so you can see the physical data independence that the earlier navigational databases never had."
minutes: 34
objectives:
  - "Say what the relational model actually promises: relations, declarative queries and physical data independence"
  - "Explain why the query optimizer, not the schema, is the reason relational beat the navigational databases"
  - "Build a normalized schema where every fact lives in one place, and run the many-to-one and many-to-many joins it was designed for"
  - "Read an EXPLAIN plan and see that you specified the result, not the access path"
  - "Name the workloads the relational model fits and the one property that makes a join cheap"
sources:
  - title: "Designing Data-Intensive Applications, Chapter 3: Data Models and Query Languages"
    url: https://dataintensive.net/
  - title: "E. F. Codd, A Relational Model of Data for Large Shared Data Banks (1970)"
    url: https://www.seas.upenn.edu/~zives/03f/cis550/codd.pdf
resources:
  - title: "PostgreSQL: Joins Between Tables"
    url: https://www.postgresql.org/docs/17/tutorial-join.html
    kind: reference
    note: "The join is the operation the whole model is organised around; this is the tutorial for it."
  - title: "PostgreSQL: Using EXPLAIN"
    url: https://www.postgresql.org/docs/17/using-explain.html
    kind: reference
---

The relational model is so completely the default that it is hard to see it as a choice at all. You
reach for a table the way you reach for a file, without noticing there was ever an alternative. But
there was, it was winning, and the reason the relational model overtook it is the most useful thing
to understand about it -- more useful than the syntax, which you already half know.

In 1970 Edgar Codd wrote down a model with one central idea: store data as **relations** -- what we
now call tables -- where a relation is an unordered set of tuples (rows), each tuple a fixed set of
named, typed fields (columns). No row has a position. No row contains a pointer to another row. A
relationship between two pieces of data is not a link you follow; it is a shared value you match on.
That sounds like a restriction, and it is, and the restriction is the whole point.

The databases Codd was arguing against -- the hierarchical model behind IBM's IMS, and the network
(CODASYL) model -- stored data as records joined by explicit pointers. To answer a query you wrote
code that *navigated*: start at this record, follow this pointer to its children, loop, follow that
pointer sideways. The access path was baked into your program. If the data was laid out for one
query, a second query that wanted a different path was slow or impossible, and the only fix was to
rewrite the program and sometimes reorganise the data on disk. The application knew too much about
how the bytes were arranged.

## The one promise

Codd's model breaks that coupling, and the break is the promise worth stating in one line: **you
describe the data as relations and declare the result you want; the system decides how to compute
it.** You write `SELECT ... WHERE ... JOIN ...` -- a description of the answer -- and a component
called the **query optimizer** chooses the access path: which index to use, which table to scan,
which order to join, whether to sort or hash. That choice is remade every time the query runs,
against current statistics, and you never see it unless you ask.

This is called **physical data independence**, and it is the feature, not a side effect. The
navigational databases forced the application to commit to a physical access path. The relational
model lets the storage layout, the indexes, even the engine change underneath a query that never
changes. Add an index tomorrow and today's query gets faster with no edit. That is why relational
won: not because tables are prettier than pointers, but because an optimizer that re-derives the
access path beats a human who hard-coded it, and it beats them again every time the data changes
shape.

```mermaid
flowchart LR
  Q["SELECT ... WHERE ...<br/>(what you want)"] --> O["Query optimizer<br/>(decides how)"]
  O --> P1["seq scan + hash join"]
  O --> P2["index scan + nested loop"]
  O --> P3["merge join on sorted input"]
  P1 --> R["the same rows"]
  P2 --> R
  P3 --> R
```

Three different physical plans, one result the query asked for. You wrote the box on the left; the
optimizer owns everything to its right, and it will pick a different box tomorrow if the statistics
move.

## Every fact in one place

The second idea the model makes cheap is **normalization**: arranging the schema so that each fact
is stored exactly once, and relationships are expressed by one row referring to another's key rather
than by copying its data. A many-to-one relationship -- many employees work at one company -- is a
column in the employee row holding the company's id, not the company's name copied into every
employee. The company's name lives in one row of one table, and if it changes you change one row.

That is only tolerable because the join is cheap. If stitching the company name back onto each
employee at query time were expensive, you would denormalize -- copy the name into every employee
row -- and accept the duplication. The relational model's bet is that the engine can do the join
well enough that you never have to make that trade for correctness reasons, only for performance
ones, and only sometimes. Let us build exactly that schema and watch it hold.

## Standing up a real database

The sandbox has Docker, so the "real system" for this part is a Postgres container. Start it with
trust authentication so you are not juggling a password inside a lab, and wait for it to actually
accept connections rather than sleeping and hoping.

```console runnable
$ docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17
c66962a4776142cdf158e6237e1e61430ce6354c988a81e1cbdcc85551c912e1
```

```console runnable
$ wait-for --timeout 60 "docker exec pg pg_isready -U postgres"
```

`pg_isready` returns success only once the server is listening and ready for connections, so a slow
image pull becomes a slow pass rather than a flaky failure. Now build a small, properly normalized
schema: people, the companies they work for, and the positions that connect them. A position is the
many-to-many bridge -- one person can hold several positions over time, one company has many people.

```console runnable
$ docker exec -i pg psql -U postgres <<'SQL'
CREATE TABLE company (
  id    int PRIMARY KEY,
  name  text NOT NULL,
  hq    text NOT NULL
);
CREATE TABLE person (
  id    int PRIMARY KEY,
  name  text NOT NULL
);
CREATE TABLE position (
  id          int PRIMARY KEY,
  person_id   int NOT NULL REFERENCES person(id),
  company_id  int NOT NULL REFERENCES company(id),
  title       text NOT NULL,
  start_year  int  NOT NULL
);
SQL
CREATE TABLE
CREATE TABLE
CREATE TABLE
```

The two `REFERENCES` clauses are the relationships, written as a promise the database will keep: a
position cannot name a company that does not exist. Load a little data -- three people, three
companies, and the positions tying them together, including one person who has worked at two
companies and one company that employs two people.

```console runnable
$ docker exec -i pg psql -U postgres <<'SQL'
INSERT INTO company VALUES
  (1,'Acme','Portland'), (2,'Globex','Austin'), (3,'Initech','Austin');
INSERT INTO person VALUES
  (1,'Ada'), (2,'Ber'), (3,'Cyd');
INSERT INTO position VALUES
  (1, 1, 1, 'Engineer',  2019),
  (2, 1, 2, 'Architect', 2022),
  (3, 2, 1, 'Engineer',  2021),
  (4, 3, 3, 'Manager',   2020);
SQL
INSERT 0 3
INSERT 0 3
INSERT 0 4
```

## The query the model was built for

Now ask a question that spans all three tables: who holds which title at which company, with the
company's headquarters. None of those facts live together; the query assembles them by matching
keys. This is the join, the operation the whole model is organised around.

```console runnable
$ docker exec -i pg psql -U postgres -tA -F '|' <<'SQL'
SELECT p.name, po.title, c.name, c.hq
FROM position po
JOIN person  p ON p.id = po.person_id
JOIN company c ON c.id = po.company_id
ORDER BY p.name, c.name;
SQL
Ada|Engineer|Acme|Portland
Ada|Architect|Globex|Austin
Ber|Engineer|Acme|Portland
Cyd|Manager|Initech|Austin
```

You described the shape of the answer -- these four fields, joined on these keys, in this order --
and said nothing about how to get it. Notice what you did *not* write: no loop, no "open the person
record, follow its pointer to positions, for each position follow the pointer to the company." That
navigation is exactly what the CODASYL program would have been, and it is exactly what the optimizer
now does for you, having chosen the order and method itself.

Because the company name is stored once, a rename is one row and every join picks it up
automatically. Rename Acme and re-run the query in your head: every row that joined to company 1
now reads the new name, with nothing else touched.

```console runnable
$ docker exec -i pg psql -U postgres -c "UPDATE company SET name = 'AcmeCorp' WHERE id = 1;"
UPDATE 1
```

## Reading the plan it chose

Ask the optimizer to show its work. `EXPLAIN` prints the physical plan without running the query;
the point is not the costs but that there *is* a plan, and that you did not write it.

```console runnable
$ docker exec -i pg psql -U postgres <<'SQL'
EXPLAIN
SELECT p.name, po.title, c.name
FROM position po
JOIN person  p ON p.id = po.person_id
JOIN company c ON c.id = po.company_id;
SQL
                                  QUERY PLAN
-------------------------------------------------------------------------------
 Hash Join  (cost=67.70..94.04 rows=1070 width=96)
   Hash Cond: (po.company_id = c.id)
   ->  Hash Join  (cost=38.58..62.09 rows=1070 width=68)
         Hash Cond: (po.person_id = p.id)
         ->  Seq Scan on "position" po  (cost=0.00..20.70 rows=1070 width=40)
         ->  Hash  (cost=22.70..22.70 rows=1270 width=36)
               ->  Seq Scan on person p  (cost=0.00..22.70 rows=1270 width=36)
   ->  Hash  (cost=18.50..18.50 rows=850 width=36)
         ->  Seq Scan on company c  (cost=0.00..18.50 rows=850 width=36)
(9 rows)
```

On four rows it will pick sequential scans and hash or nested-loop joins, because the tables are
tiny and an index would not pay. Load a million positions and the same unchanged query would get an
index scan and a different join order, chosen from the statistics -- and your SQL would not move a
character. That is physical data independence doing its job: the question is stable, the method is
the optimizer's to revise.

```mermaid
flowchart TB
  subgraph nav["Navigational (CODASYL/IMS)"]
    direction TB
    A1["app opens person record"] --> A2["follows pointer to positions"]
    A2 --> A3["for each, follows pointer to company"]
    A3 --> A4["access path lives in the app"]
  end
  subgraph rel["Relational"]
    direction TB
    B1["app declares the join"] --> B2["optimizer picks access path"]
    B2 --> B3["access path lives in the engine,<br/>re-chosen per run"]
  end
```

## What it fits, and the one thing that makes a join cheap

The relational model is the right default for a reason you can now state precisely. It shines when
the data has many relationships -- many-to-one and many-to-many -- and when the set of queries is
open-ended, because you are not committing to an access path, so a query nobody anticipated is just
another declaration the optimizer will plan. It shines when correctness matters, because
normalization keeps each fact in one place and transactions keep multi-row changes atomic. It is the
workhorse of anything that looks like a business: orders, users, accounts, inventory -- entities
with rich cross-references that get queried in ways the original designers never listed.

The single property underneath all of that is this: **a join is cheap because a relationship is a
shared value, not a traversal.** The engine can satisfy `c.id = po.company_id` with a hash table, a
sorted merge, or an index probe, and it picks whichever the statistics favour. The navigational
databases could not, because their relationship *was* the traversal, and a traversal has exactly one
implementation. The next lesson takes the opposite bet -- store the whole nested thing together and
avoid the join -- and shows precisely where that bet pays and where it quietly costs you.

```console runnable
$ docker rm -f pg
pg
```

```quiz
id: rm-promise
question: "What is the central promise of the relational model that the earlier navigational (CODASYL/hierarchical) databases did not make?"
options:
  - text: "You declare the result you want and the query optimizer chooses the access path, so the physical layout can change without changing the query"
    correct: true
  - text: "Data is stored as records connected by explicit pointers you follow in order"
    correct: false
  - text: "Every table is kept physically sorted on disk so reads are always fast"
    correct: false
  - text: "The application controls exactly which index and scan order each query uses"
    correct: false
explain: "Codd's model decouples the query from the access path. You describe the answer as relations and predicates; the optimizer decides how to compute it and re-decides each run against current statistics. That is physical data independence. The navigational databases did the opposite -- the access path was navigation code baked into the application -- which is the thing the relational model replaced and the reason it won."
```

```quiz
id: rm-normal
question: "A company's name is stored once in a `company` row and referenced by `company_id` from many `position` rows. Why is this normalized design practical rather than merely tidy?"
options:
  - text: "Because the join is cheap, so a fact can live in one place and still be read alongside the rows that reference it; a rename touches one row"
    correct: true
  - text: "Because Postgres automatically copies the name into each position row behind the scenes"
    correct: false
  - text: "Because normalized tables are stored contiguously, making scans faster"
    correct: false
  - text: "Because foreign keys make the referencing rows read-only until the reference is removed"
    correct: false
explain: "Normalization keeps each fact in exactly one place, which is only tolerable if assembling the facts back together at query time is cheap. The relational model's bet is that the engine's join is good enough that you normalize for correctness and denormalize only for performance, and only sometimes. The payoff is concrete: rename the company in one row and every join to it reads the new value, with no duplication to chase down."
```

```quiz
id: rm-fit
question: "For which workload is the relational model the strongest default, based on this lesson?"
options:
  - text: "Data with many-to-one and many-to-many relationships queried in open-ended, often-unanticipated ways"
    correct: true
  - text: "A single self-contained document read and written as a whole, with no cross-references"
    correct: false
  - text: "Variable-depth traversal of a highly connected graph, like friends-of-friends to arbitrary depth"
    correct: false
  - text: "Append-only event logs read back strictly in write order"
    correct: false
explain: "The relational model is organised around the join, so it fits richly cross-referenced data -- orders, accounts, inventory -- especially when the query set is open-ended, because declaring the result means you never committed to an access path and an unanticipated query is just another declaration to plan. A self-contained document favours the document model's locality, and arbitrary-depth traversal favours a graph; both are coming up next."
```

## Practice

```task
id: rm-join-the-facts
title: "Normalize, join, and prove the fact lives in one place"
goal: |
  The setup has started a Postgres container named `pg` (trust auth, ready) with an empty database.

  Work entirely through `docker exec -i pg psql -U postgres`. Build a normalized schema and prove
  two things about it with queries:

  1. Create three tables: `company(id int primary key, name text not null, hq text not null)`,
     `person(id int primary key, name text not null)`, and
     `position(id int primary key, person_id int not null references person(id),
     company_id int not null references company(id), title text not null)`.
  2. Insert: companies `(1,'Acme','Portland')`, `(2,'Globex','Austin')`; people `(1,'Ada')`,
     `(2,'Ber')`; positions `(1,1,1,'Engineer')`, `(2,1,2,'Architect')`, `(3,2,1,'Engineer')`.
  3. The checks run the join and a rename for you, so just get the schema and data right.

  Everything is deterministic -- these are invariants over the data you insert, not values that
  vary with the sandbox.
hints:
  - "You can pipe a heredoc straight in: `docker exec -i pg psql -U postgres <<'SQL' ... SQL`."
  - "A position's person_id and company_id are the relationships; store the company name once in the company row, never copied into position."
  - "Use -tA -F '|' on the query checks so there are no borders or row-count footer, only the piped columns."
checks:
  - name: "The three positions join cleanly to people and companies"
    run: docker exec -i pg psql -U postgres -tA -F '|' -c "SELECT p.name, po.title, c.name FROM position po JOIN person p ON p.id=po.person_id JOIN company c ON c.id=po.company_id ORDER BY p.name, c.name"
    expect: |
      Ada|Engineer|Acme
      Ada|Architect|Globex
      Ber|Engineer|Acme
  - name: "A rename touches one row and every join picks it up"
    run: docker exec -i pg psql -U postgres -tA -c "UPDATE company SET name='AcmeCorp' WHERE id=1; SELECT count(*) FROM position po JOIN company c ON c.id=po.company_id WHERE c.name='AcmeCorp'" | tail -1
    expect: "2"
  - name: "The foreign key refuses an orphan position"
    run: docker exec -i pg psql -U postgres -c "INSERT INTO position VALUES (9,1,99,'Ghost')" 2>&1 | grep -o "violates foreign key constraint"
    expect: violates foreign key constraint
setup: |
  docker rm -f pg >/dev/null 2>&1 || true
  docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17 >/dev/null
  wait-for --timeout 60 "docker exec pg pg_isready -U postgres"
solution: |
  docker exec -i pg psql -U postgres <<'SQL'
  CREATE TABLE company (id int PRIMARY KEY, name text NOT NULL, hq text NOT NULL);
  CREATE TABLE person (id int PRIMARY KEY, name text NOT NULL);
  CREATE TABLE position (
    id int PRIMARY KEY,
    person_id int NOT NULL REFERENCES person(id),
    company_id int NOT NULL REFERENCES company(id),
    title text NOT NULL
  );
  INSERT INTO company VALUES (1,'Acme','Portland'),(2,'Globex','Austin');
  INSERT INTO person VALUES (1,'Ada'),(2,'Ber');
  INSERT INTO position VALUES (1,1,1,'Engineer'),(2,1,2,'Architect'),(3,2,1,'Engineer');
  SQL
```
