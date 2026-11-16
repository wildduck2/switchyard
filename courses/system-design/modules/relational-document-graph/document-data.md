---
id: document-data
title: "Document data"
summary: "The document model stores a whole nested object together -- a resume, an order, a product -- so one read fetches the lot and the shape can vary from one document to the next. That locality is a real win for data that is a self-contained tree and gets read as a unit. The cost arrives the moment the data has references out to shared entities or many-to-many links, because document stores join weakly, so you either denormalize and inherit update anomalies or join in the application. This lesson models the same resume as a JSONB document and as normalized tables in one Postgres, and makes both the locality win and the join cost measurable."
minutes: 32
objectives:
  - "Explain document locality: a self-contained tree stored and read as one unit, with schema-on-read flexibility"
  - "Model the same entity as a JSONB document and as normalized tables, and read each back"
  - "Show where the document model wins: a one-to-many, self-contained read"
  - "Show where it hurts: a many-to-one reference to a shared entity, where you denormalize (and inherit update anomalies) or join in the application"
  - "State the access pattern that should decide between a document and a normalized design"
sources:
  - title: "Designing Data-Intensive Applications, Chapter 3: Data Models and Query Languages"
    url: https://dataintensive.net/
resources:
  - title: "PostgreSQL: JSON Types and jsonb"
    url: https://www.postgresql.org/docs/17/datatype-json.html
    kind: reference
    note: "jsonb gives Postgres a true document column, so we can model both shapes in one engine and compare them fairly."
  - title: "MongoDB: Data Model Design"
    url: https://www.mongodb.com/docs/manual/core/data-model-design/
    kind: reference
    note: "The embed-vs-reference decision stated by the best-known document database; the same trade this lesson measures."
---

The relational model's instinct is to shred a thing into its parts and store each part in the table
it belongs to, trusting the join to put it back together. The document model takes the opposite view:
if a thing is read and written as a whole, store it as a whole. A resume is a person, their
positions, their education, their contact details -- a tree, with the person at the root and
everything else hanging off it. The document model keeps that tree in one document, usually JSON, and
hands it to you in a single read.

This is a genuine idea, not a shortcut, and it has a name worth knowing: **locality**. Related data
that is accessed together is stored together, so fetching it is one lookup rather than a join across
five tables. For a document that is a self-contained tree -- the one-to-many relationships all point
*downward*, from the root toward the leaves, and nothing outside the document needs to point *into*
the middle of it -- locality is a real and large win. The classic example is exactly the resume, and
DDIA uses it deliberately because the resume is almost the best case the document model has.

The second thing the document model offers is **schema flexibility**, sometimes called schema-on-read.
There is no table definition demanding every document have the same columns; one resume can list a
second phone number and the next can omit it, and neither needs a migration. The schema still exists
-- the code that reads the document expects a shape -- but it is enforced when the data is read, by
the application, rather than when it is written, by the database. That is liberating for data whose
shape is genuinely irregular or still moving, and it is a loaded gun for data that quietly needs to
be consistent, because nothing stops the fifth document from spelling a field differently.

```mermaid
flowchart TB
  root["person: Ada"] --> pos["positions[]"]
  root --> edu["education[]"]
  root --> contact["contact{}"]
  pos --> p1["Engineer @ Acme, 2019"]
  pos --> p2["Architect @ Globex, 2022"]
  edu --> e1["BSc, 2015"]
  contact --> c1["email, phone"]
```

Everything in that tree points downward and belongs to one person. Read the root and you have it all.
That is the shape the document model is built for.

## The same resume, two ways, in one engine

To compare the models honestly we want one engine, so a difference is the model talking and not two
vendors' unrelated performance. Postgres gives us that: `jsonb` is a real document column, so we can
store the resume as a document *and* as normalized tables side by side and read each back. Start a
Postgres and wait for it.

```console runnable
$ docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17
855da304d7d9240c4c9461cbe268ade40aedfa612f3e4a233aa306fd1f619021
```

```console runnable
$ wait-for --timeout 60 "docker exec pg pg_isready -U postgres"
```

The document form is one table with one `jsonb` column. The whole resume -- positions and all -- is
a single value in a single row.

```console runnable
$ docker exec -i pg psql -U postgres <<'SQL'
CREATE TABLE resume (id int PRIMARY KEY, doc jsonb NOT NULL);
INSERT INTO resume VALUES (1, '{
  "name": "Ada",
  "positions": [
    {"title": "Engineer",  "company": "Acme",   "year": 2019},
    {"title": "Architect", "company": "Globex", "year": 2022}
  ],
  "education": [{"degree": "BSc", "year": 2015}]
}');
SQL
CREATE TABLE
INSERT 0 1
```

Reading the whole person is one row and one lookup. No join, no assembly -- the locality is the
point.

```console runnable
$ docker exec -i pg psql -U postgres -tA -c "SELECT doc->>'name', jsonb_array_length(doc->'positions') FROM resume WHERE id = 1;"
Ada|2
```

The normalized form is the shape from the previous lesson: the person in one table, their positions
in another, joined by key.

```console runnable
$ docker exec -i pg psql -U postgres <<'SQL'
CREATE TABLE person (id int PRIMARY KEY, name text NOT NULL);
CREATE TABLE position (
  id int PRIMARY KEY, person_id int NOT NULL REFERENCES person(id),
  title text NOT NULL, company text NOT NULL, year int NOT NULL
);
INSERT INTO person VALUES (1,'Ada');
INSERT INTO position VALUES
  (1,1,'Engineer','Acme',2019), (2,1,'Architect','Globex',2022);
SQL
CREATE TABLE
CREATE TABLE
INSERT 0 1
INSERT 0 2
```

Reading the same person back now costs a join:

```console runnable
$ docker exec -i pg psql -U postgres -tA -F '|' <<'SQL'
SELECT p.name, po.title, po.company, po.year
FROM person p JOIN position po ON po.person_id = p.id
WHERE p.id = 1 ORDER BY po.year;
SQL
Ada|Engineer|Acme|2019
Ada|Architect|Globex|2022
```

Both give you Ada's positions. For *this* read -- "give me the whole resume" -- the document is
plainly nicer: one lookup, the data already in the shape the application wants, no join to write and
none for the engine to plan. If every access to this data is "fetch one person's whole resume," the
document model wins outright, and it is not close.

## Where the bet turns against you

Now change the question, and watch the document's advantage invert. The resume mentions companies:
"Acme", "Globex". Those are not leaves that belong to one person; they are shared entities. Many
people worked at Acme. That is a **many-to-one** relationship -- many positions, one company -- and
the moment a shared entity appears, the self-contained tree stops being self-contained.

You have two choices and both cost something. The first is to do what the document above already did:
embed the company as a plain string in every position. That is denormalization, and it means the
company's canonical data -- here just its name, in reality its industry, its logo, its current
headquarters -- is copied into every document that mentions it. When Acme renames itself, there is no
one row to change. You must find and rewrite every position in every resume that named it.

```console runnable
$ docker exec -i pg psql -U postgres -tA -c "SELECT count(*) FROM resume, jsonb_array_elements(doc->'positions') AS pos WHERE pos->>'company' = 'Acme';"
1
```

That query is already working harder than a relational `WHERE c.name='Acme'` would, because it has to
unnest every document's array to find the matches, and the rewrite is worse: a read-modify-write of
each whole document, not an `UPDATE company SET name=...` touching one row. This is the **update
anomaly** -- the same fact stored in many places drifts out of agreement -- and it is the oldest
argument for normalization, now visited on the document model by the embedding it encouraged.

The second choice is to store a reference -- a `company_id` inside the document pointing at a separate
`company` collection -- and join it back at read time. But document databases join weakly or not at
all; historically MongoDB had no join and you did the lookup in application code, issuing a second
query per company, which is the N+1 problem. Even where a document store now offers a join, the model
is no longer buying you locality for this relationship -- you are back to assembling pieces, which is
the thing the relational model does better and was built to do.

```mermaid
flowchart TB
  subgraph tree["Downward (one-to-many): document wins"]
    r["resume"] --> a["positions"]
    r --> b["education"]
  end
  subgraph ref["Reference out (many-to-one / many-to-many): document hurts"]
    r2["resume 1"] --> co["company: Acme"]
    r3["resume 2"] --> co
    r4["resume 3"] --> co
    co -.->|"rename = rewrite every resume"| warn["update anomaly"]
  end
```

Many-to-many is the same problem turned up: a document graph of recommendations, or "people who also
worked at companies you worked at," is all references crossing between documents, and the document
model has no cheap way to follow them. DDIA's blunt summary is that the document model's weakness is
precisely many-to-one and many-to-many relationships, and that the more interconnected the data, the
worse the document model fits -- which is the exact mirror image of where the relational model is
strong, and a preview of where a graph goes next.

## The rule the access pattern gives you

The decision is not about the data's intrinsic nature; it is about how the data is accessed. Ask one
question: **is this thing read and written as a self-contained whole, with its one-to-many parts
pointing only downward and nothing outside needing to reach into its middle?** If yes -- a product
with its variants and images, an order with its line items, a single document edited as a unit --
embed it, take the locality win, and enjoy the schema flexibility. If the data has references out to
shared entities that others also reference, or relationships that cross between documents, those
relationships want the relational model (or, when the traversals get deep, a graph), and forcing them
into documents buys you update anomalies and application-side joins. Real systems mix both: a document
for the self-contained core and normalized tables for the shared entities it references, which is
exactly why Postgres grew a `jsonb` column and MongoDB grew a join -- the models converged because the
honest answer to most workloads is "some of each."

```console runnable
$ docker rm -f pg
pg
```

```quiz
id: dd-locality
question: "What does 'locality' mean in the document model, and when is it a genuine win?"
options:
  - text: "Related data accessed together is stored together, so fetching a self-contained tree is one read instead of a multi-table join -- a win when the data's one-to-many parts point only downward and it is read as a whole"
    correct: true
  - text: "Documents are stored on the disk nearest the client, reducing network latency"
    correct: false
  - text: "Each document is locked locally so concurrent writers never conflict"
    correct: false
  - text: "Fields with the same name across documents are stored in one shared location"
    correct: false
explain: "Locality is the document model's core advantage: a resume, an order, a product with its parts is one nested tree, so storing and reading it as a single document is one lookup rather than a join across the tables a normalized design would shred it into. The win is real precisely when the relationships point downward from a root and the thing is accessed as a unit. It stops being a win the moment the data needs references out to shared entities."
```

```quiz
id: dd-anomaly
question: "A resume embeds each position's company name as a string. Many resumes mention 'Acme'. Acme renames itself. What is the problem, and what is it called?"
options:
  - text: "The name is copied into every position in every resume, so there is no single row to change; you must rewrite every document that mentions it -- an update anomaly"
    correct: true
  - text: "No problem: the document database propagates the rename to every embedded copy automatically"
    correct: false
  - text: "The documents become unreadable until a schema migration adds the new name"
    correct: false
  - text: "The rename is rejected because the string is referenced by other documents"
    correct: false
explain: "Embedding a shared entity denormalizes it: the company's name lives in many places, and the same fact stored many times drifts out of agreement. A rename is now a read-modify-write of every document that named the company, not an UPDATE of one company row. That is the update anomaly, the oldest argument for normalization, and it is exactly what the document model invites when a many-to-one relationship is forced into embedding."
```

```quiz
id: dd-decide
question: "Which single question should decide whether to model something as a document or as normalized tables?"
options:
  - text: "Is it read and written as a self-contained whole, with one-to-many parts pointing only downward and nothing outside reaching into its middle?"
    correct: true
  - text: "Is the data larger than a few kilobytes, in which case normalize it?"
    correct: false
  - text: "Does the team prefer JSON or SQL syntax?"
    correct: false
  - text: "Will the data ever change shape, in which case always use a document for flexibility?"
    correct: false
explain: "The model should follow the access pattern, not the data's intrinsic nature. A self-contained tree accessed as a unit -- an order with its line items, a product with its variants -- embeds well and takes the locality win. Data with references out to shared entities, or relationships crossing between records, wants the relational model or a graph, because forcing those into documents buys update anomalies and application-side joins. Most real systems do some of each, which is why the two models converged."
```

## Practice

```task
id: dd-two-shapes
title: "Model a resume as a document and as tables, and feel the join cost"
goal: |
  The setup has started a Postgres container `pg` (trust auth, ready). Through
  `docker exec -i pg psql -U postgres`, model the same resume both ways and show the contrast.

  1. Create `resume(id int primary key, doc jsonb not null)` and insert one row with `id=1` whose
     `doc` has `"name": "Ada"` and a `"positions"` array of two objects, each with `title`,
     `company` and `year`: Engineer/Acme/2019 and Architect/Globex/2022.
  2. Create the normalized pair `person(id int primary key, name text not null)` and
     `position(id int primary key, person_id int not null references person(id), title text not null,
     company text not null, year int not null)`, and insert the same two positions for person 1
     (Ada), positions `(1,1,'Engineer','Acme',2019)` and `(2,1,'Architect','Globex',2022)`.

  The checks read the whole person from the document in one lookup, reassemble it from the tables with
  a join, and count Acme mentions in the embedded form -- the work the update anomaly would make you
  repeat. These are invariants over the data you insert.
hints:
  - "A jsonb literal is just a quoted JSON string in the INSERT; `doc->>'name'` reads a text field, `doc->'positions'` reads the array."
  - "`jsonb_array_length(doc->'positions')` counts the embedded positions without a join."
  - "To count Acme mentions across documents, unnest with `jsonb_array_elements(doc->'positions')` and filter on `->>'company'`."
checks:
  - name: "The document holds the whole resume and reads in one lookup"
    run: docker exec -i pg psql -U postgres -tA -F '|' -c "SELECT doc->>'name', jsonb_array_length(doc->'positions') FROM resume WHERE id=1"
    expect: "Ada|2"
  - name: "The normalized form reassembles the same positions with a join"
    run: docker exec -i pg psql -U postgres -tA -F '|' -c "SELECT p.name, po.title, po.company FROM person p JOIN position po ON po.person_id=p.id WHERE p.id=1 ORDER BY po.year"
    expect: |
      Ada|Engineer|Acme
      Ada|Architect|Globex
  - name: "Counting a shared entity in the embedded form means unnesting every document"
    run: docker exec -i pg psql -U postgres -tA -c "SELECT count(*) FROM resume, jsonb_array_elements(doc->'positions') pos WHERE pos->>'company'='Acme'"
    expect: "1"
setup: |
  docker rm -f pg >/dev/null 2>&1 || true
  docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17 >/dev/null
  wait-for --timeout 60 "docker exec pg pg_isready -U postgres"
solution: |
  docker exec -i pg psql -U postgres <<'SQL'
  CREATE TABLE resume (id int PRIMARY KEY, doc jsonb NOT NULL);
  INSERT INTO resume VALUES (1, '{
    "name": "Ada",
    "positions": [
      {"title": "Engineer",  "company": "Acme",   "year": 2019},
      {"title": "Architect", "company": "Globex", "year": 2022}
    ]
  }');
  CREATE TABLE person (id int PRIMARY KEY, name text NOT NULL);
  CREATE TABLE position (
    id int PRIMARY KEY, person_id int NOT NULL REFERENCES person(id),
    title text NOT NULL, company text NOT NULL, year int NOT NULL
  );
  INSERT INTO person VALUES (1,'Ada');
  INSERT INTO position VALUES (1,1,'Engineer','Acme',2019),(2,1,'Architect','Globex',2022);
  SQL
```
