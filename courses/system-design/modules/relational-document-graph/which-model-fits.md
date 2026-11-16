---
id: which-model-fits
title: "Which model fits"
summary: "All three models can store the same facts; the question is never 'which is correct' but 'which makes my important queries cheap and my dangerous updates safe'. This lesson turns the three previous ones into a decision you can defend: match the access pattern to the model by asking what the data's relationships look like and how the hot queries traverse them. You put one dataset into a single Postgres three ways and show each model winning its own question and losing the others', then defend a choice against the two you did not pick."
minutes: 30
objectives:
  - "State the decision rule: the model follows the access pattern and the relationship shape, not the data's intrinsic nature"
  - "Match each of the three relationship shapes -- self-contained tree, many-to-many cross-reference, variable-depth traversal -- to its model"
  - "Store one dataset three ways in one engine and show each model winning its own query and losing the others'"
  - "Defend a model choice against the other two for a concrete access pattern"
  - "Explain why real systems mix models and why the models converged"
sources:
  - title: "Designing Data-Intensive Applications, Chapter 3: Data Models and Query Languages"
    url: https://dataintensive.net/
resources:
  - title: "Martin Fowler: PolyglotPersistence"
    url: https://martinfowler.com/bliki/PolyglotPersistence.html
    kind: article
    note: "The argument that one application reasonably uses several data models at once, one per access pattern."
---

You have now seen three models, and the temptation is to rank them. Resist it, because the ranking
question has no answer: all three can store the same facts. A person with positions at companies, who
knows other people, can be tables, or a document, or a graph; none of them is unable to hold the
data. The useful question is sharper and it is the one a senior engineer actually asks: **given how
this data is accessed, which model makes the hot queries cheap and the dangerous updates safe?** The
model follows the access pattern. It is a query-shape decision wearing a data-shape costume.

The three lessons before this one each handed you one half of a rule. Put them together and you get a
decision table with three rows, keyed not on what the data *is* but on what its **relationships** look
like and how the important queries move through them.

```mermaid
flowchart TB
  Q{"How are the<br/>relationships shaped,<br/>and how do hot queries<br/>move through them?"}
  Q -->|"self-contained tree,<br/>read/written as a whole,<br/>links point downward"| DOC["Document<br/>(locality)"]
  Q -->|"many-to-one / many-to-many,<br/>open-ended ad-hoc queries,<br/>transactions"| REL["Relational<br/>(the join)"]
  Q -->|"densely connected,<br/>variable-depth traversal,<br/>growing edge kinds"| GRAPH["Graph<br/>(the traversal)"]
```

- A **self-contained tree** read and written as a unit -- an order with its line items, a product
  with its variants and images, a config blob -- wants a **document**. The relationships point
  downward from a root, nothing outside reaches into the middle, and locality turns the read into one
  lookup. The price you accept is weak joins and update anomalies if a shared entity sneaks in.
- **Many-to-one and many-to-many** relationships queried in open-ended ways -- the entities cross-
  reference each other and the query set keeps growing -- want the **relational model**. The join is
  cheap, each fact lives in one place, and transactions keep multi-row changes atomic. The price is
  that a deeply nested read is a multi-table assembly rather than one fetch.
- **Densely connected data traversed to a depth you cannot fix in advance** -- social graphs,
  dependency trees, fraud rings, routing -- wants a **graph**. Following a relationship is the native
  operation and new edge kinds cost no schema change. The price is an unfamiliar engine and no payoff
  at all if your relationships turn out to be shallow and known.

## One dataset, three questions, one engine

The cleanest way to feel the rule is to put the same data into one Postgres three ways and ask each
model its own best question. Postgres can play all three parts -- `jsonb` for the document, plain
tables for the relational form, vertex/edge tables for the graph -- so any difference is the model,
not the vendor. Start it and wait.

```console runnable
$ docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17
bbf9c5413db721770f91fd5d0bb3c7012e470457d56775688879dfbc69591acf
```

```console runnable
$ wait-for --timeout 60 "docker exec pg pg_isready -U postgres"
```

Load all three shapes of the same little world: people, the companies they held positions at, and who
knows whom.

```console runnable
$ docker exec -i pg psql -U postgres <<'SQL'
-- document form: each person's resume as a self-contained tree
CREATE TABLE resume (id int PRIMARY KEY, doc jsonb NOT NULL);
INSERT INTO resume VALUES
  (1,'{"name":"Ada","positions":[{"company":"Acme","title":"Engineer"},{"company":"Globex","title":"Architect"}]}'),
  (2,'{"name":"Ber","positions":[{"company":"Acme","title":"Engineer"}]}');

-- relational form: facts normalized, each in one place
CREATE TABLE person   (id int PRIMARY KEY, name text NOT NULL);
CREATE TABLE company  (id int PRIMARY KEY, name text NOT NULL);
CREATE TABLE position (person_id int, company_id int, title text);
INSERT INTO person  VALUES (1,'Ada'),(2,'Ber'),(3,'Cyd');
INSERT INTO company VALUES (1,'Acme'),(2,'Globex');
INSERT INTO position VALUES (1,1,'Engineer'),(1,2,'Architect'),(2,1,'Engineer');

-- graph form: who knows whom
CREATE TABLE knows (src int, dst int);
INSERT INTO knows VALUES (1,2),(2,3);
SQL
CREATE TABLE
INSERT 0 2
CREATE TABLE
CREATE TABLE
CREATE TABLE
INSERT 0 3
INSERT 0 2
INSERT 0 3
CREATE TABLE
INSERT 0 2
```

**Question the document wins: "give me Ada's whole resume."** One row, one lookup, already in the
shape the application wants.

```console runnable
$ docker exec -i pg psql -U postgres -tA -c "SELECT doc FROM resume WHERE id = 1;"
{"name": "Ada", "positions": [{"title": "Engineer", "company": "Acme"}, {"title": "Architect", "company": "Globex"}]}
```

The relational form answers the same question with a join and an assembly step, and the graph form
cannot answer it naturally at all -- a resume is not a traversal. Document wins this row.

**Question the relational model wins: "how many people have worked at each company?"** This is an
aggregate across a shared entity -- exactly the many-to-one the document model fumbles.

```console runnable
$ docker exec -i pg psql -U postgres -tA -F '|' <<'SQL'
SELECT c.name, count(*)
FROM position po JOIN company c ON c.id = po.company_id
GROUP BY c.name ORDER BY c.name;
SQL
Acme|2
Globex|1
```

One clean join and a `GROUP BY`. The document form answers this only by unnesting every resume's
array and grouping on an embedded string -- more work, and wrong the moment a company rename leaves
two spellings behind. Relational wins this row.

**Question the graph wins: "is Cyd reachable from Ada through the knows-graph, and how far?"** A
variable-depth traversal -- the query fixed joins cannot write.

```console runnable
$ docker exec -i pg psql -U postgres -tA <<'SQL'
WITH RECURSIVE reach(id, hops) AS (
  SELECT 1, 0
  UNION
  SELECT k.dst, r.hops + 1 FROM reach r JOIN knows k ON k.src = r.id
)
SELECT min(hops) FROM reach WHERE id = 3;
SQL
2
```

Two hops, Ada->Ber->Cyd, found by a loop that ran until it arrived. The relational form would need to
know the hop count in advance; the document form has no edges to follow. Graph wins this row.

Three questions over one dataset, three different winners. That is the whole lesson: there is no best
model, only a best fit for a query shape, and a real application usually has more than one query shape.

## Defending a choice

Picking a model is not enough; a design review asks you to defend it against the two you rejected, and
the defence is always the same shape -- name the hot access pattern, name the relationship shape, and
show the rejected models paying a cost on *your* queries. Take a product catalog where the overwhelming
read is "fetch one product with its variants, images and specs to render a page," and writes replace a
whole product at a time.

The defence for a document: the product is a self-contained tree, read and written as a unit, so
locality makes the hot read one lookup. Against relational: it would shred the product across five
tables and pay a five-way join on every page render, buying normalization you do not need because
nothing else references a product's variants. Against graph: there is no deep traversal here at all,
so a graph is power you would pay for and never use. The choice is defensible precisely because you
can say what the other two cost on the query that dominates.

Now flip one fact: suppose the catalog also needs "customers who bought this also bought" and
"recommend across three degrees of co-purchase." That is a variable-depth traversal, and it does not
belong in the product document -- so the mature answer is not to switch everything to a graph, but to
keep the product as a document for the page render and add a graph (or graph queries) for the
recommendation traversal. One application, two models, each matched to its own access pattern. That
is **polyglot persistence**, and it is why the question is never "which model" but "which model for
which query."

## Why the models converged

If you have used a database recently, you noticed the lines above are blurrier than they sound.
Postgres has `jsonb`, so you can embed a document inside a relational row and index into it. MongoDB
added `$lookup`, a join, and transactions. Graph capabilities layer on top of relational engines. The
convergence is not vendors chasing buzzwords; it is the recognition that most real workloads have more
than one access pattern, so a database that can only serve one model forces you to run several
databases or contort your data. The decision rule survives the convergence unchanged: you still match
each access pattern to the model that makes it cheap. What changed is that one engine can now offer
you more than one of those models, so "polyglot persistence" increasingly happens inside a single
database rather than across several. Knowing which model a given query *wants* is the durable skill;
knowing which product bundles which models is this year's packaging.

```console runnable
$ docker rm -f pg
pg
```

```quiz
id: wm-rule
question: "What is the right first question when choosing between relational, document and graph for a dataset?"
options:
  - text: "How is the data accessed -- what do the relationships look like and how do the hot queries move through them?"
    correct: true
  - text: "Which model is the most powerful or most modern in general?"
    correct: false
  - text: "What type is the data: is it text, numbers, or nested objects?"
    correct: false
  - text: "Which database does the team already run in production?"
    correct: false
explain: "All three models can store the same facts, so 'which is correct' has no answer. The decision follows the access pattern and the relationship shape: a self-contained tree read as a unit wants a document, cross-referenced many-to-one/many-to-many data queried openly wants relational, and variable-depth traversal of densely connected data wants a graph. It is a query-shape decision, which is why the same dataset can have three different right answers for three different queries."
```

```quiz
id: wm-defend
question: "A product catalog's dominant query is 'fetch one product with its variants, images and specs to render a page', and writes replace a whole product. Which model fits, and what is the defence against relational?"
options:
  - text: "A document: the product is a self-contained tree read and written as a unit, so locality makes the read one lookup; relational would shred it across tables and pay a multi-way join on every render for normalization nothing else needs"
    correct: true
  - text: "Relational, because every catalog must be normalized to be correct"
    correct: false
  - text: "A graph, because products connect to variants and images"
    correct: false
  - text: "It does not matter; all three perform identically on this query"
    correct: false
explain: "The hot access pattern is a self-contained tree read and written as a whole, which is exactly the document model's locality win. The defence against relational is concrete: a normalized design would pay a multi-table join on every page render to maintain a separation (variants in their own table) that no other query benefits from, since nothing outside the product references its variants. Against graph: there is no deep traversal, so a graph is unused power. You defend a choice by showing what the rejected models cost on your dominant query."
```

```quiz
id: wm-polyglot
question: "The same product catalog also needs 'recommend across three degrees of co-purchase'. What is the mature design, and what is it called?"
options:
  - text: "Keep the product as a document for the page render and add a graph (or graph queries) for the co-purchase traversal -- one application, two models, each matched to its access pattern: polyglot persistence"
    correct: true
  - text: "Migrate the entire catalog to a graph database so one model serves everything"
    correct: false
  - text: "Store the recommendations as a deeper nested array inside each product document"
    correct: false
  - text: "Drop the recommendation feature because it conflicts with the document model"
    correct: false
explain: "A three-degree co-purchase query is a variable-depth traversal, which the product document cannot serve, but that does not mean abandoning the document that serves the dominant page render well. The mature answer matches each access pattern to its own model -- document for the self-contained product read, graph for the traversal -- within one application. That is polyglot persistence, and the convergence of engines (Postgres jsonb, graph layers) increasingly lets it happen inside a single database."
```

## Practice

```task
id: wm-three-questions
title: "Store one dataset three ways and let each model win its question"
goal: |
  The setup has started a Postgres container `pg` (trust auth, ready). Through
  `docker exec -i pg psql -U postgres`, load the same little world in three shapes and prove each
  model wins its own query.

  1. Document: `resume(id int primary key, doc jsonb not null)` with person 1 = Ada having positions
     at Acme (Engineer) and Globex (Architect), and person 2 = Ber having a position at Acme
     (Engineer). Put `name` and a `positions` array of `{company,title}` objects in each doc.
  2. Relational: `person(id,name)`, `company(id,name)`, `position(person_id,company_id,title)` with
     Ada=1, Ber=2, Cyd=3; Acme=1, Globex=2; positions (1,1,'Engineer'),(1,2,'Architect'),
     (2,1,'Engineer').
  3. Graph: `knows(src,dst)` with edges 1->2 and 2->3.

  The checks ask each model its best question: read Ada's whole resume in one lookup (document),
  count people per company with a join (relational), and find the shortest hops from Ada to Cyd with
  a recursive walk (graph). All invariants over the data you load.
hints:
  - "The document read is a single `SELECT doc->>'name' ... WHERE id=1`; no join."
  - "People-per-company is `JOIN company ... GROUP BY c.name`; store the company once, referenced by id."
  - "Reachability is a RECURSIVE CTE seeded at Ada (id 1), stepping along `knows`, with min(hops) to Cyd (id 3)."
checks:
  - name: "Document wins: Ada's resume is one lookup with two positions"
    run: docker exec -i pg psql -U postgres -tA -F '|' -c "SELECT doc->>'name', jsonb_array_length(doc->'positions') FROM resume WHERE id=1"
    expect: "Ada|2"
  - name: "Relational wins: people per company via a join"
    run: docker exec -i pg psql -U postgres -tA -F '|' -c "SELECT c.name, count(*) FROM position po JOIN company c ON c.id=po.company_id GROUP BY c.name ORDER BY c.name"
    expect: |
      Acme|2
      Globex|1
  - name: "Graph wins: Cyd is two hops from Ada via a recursive walk"
    run: docker exec -i pg psql -U postgres -tA -c "WITH RECURSIVE reach(id,hops) AS (SELECT 1,0 UNION SELECT k.dst, r.hops+1 FROM reach r JOIN knows k ON k.src=r.id) SELECT min(hops) FROM reach WHERE id=3"
    expect: "2"
setup: |
  docker rm -f pg >/dev/null 2>&1 || true
  docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17 >/dev/null
  wait-for --timeout 60 "docker exec pg pg_isready -U postgres"
solution: |
  docker exec -i pg psql -U postgres <<'SQL'
  CREATE TABLE resume (id int PRIMARY KEY, doc jsonb NOT NULL);
  INSERT INTO resume VALUES
    (1,'{"name":"Ada","positions":[{"company":"Acme","title":"Engineer"},{"company":"Globex","title":"Architect"}]}'),
    (2,'{"name":"Ber","positions":[{"company":"Acme","title":"Engineer"}]}');
  CREATE TABLE person (id int PRIMARY KEY, name text NOT NULL);
  CREATE TABLE company (id int PRIMARY KEY, name text NOT NULL);
  CREATE TABLE position (person_id int, company_id int, title text);
  INSERT INTO person VALUES (1,'Ada'),(2,'Ber'),(3,'Cyd');
  INSERT INTO company VALUES (1,'Acme'),(2,'Globex');
  INSERT INTO position VALUES (1,1,'Engineer'),(1,2,'Architect'),(2,1,'Engineer');
  CREATE TABLE knows (src int, dst int);
  INSERT INTO knows VALUES (1,2),(2,3);
  SQL
```
