---
id: querying-documents
title: "Querying documents"
summary: "A document database stores each record as a nested tree -- objects inside objects, arrays inside objects -- and its query language is built to reach into that tree. Pulling a field out of a nested array in one read is where the document model shines, because the whole record is one locality with no join to assemble it. The trouble starts the moment you need to connect one document to another: the model that made the one-to-many read trivial makes the many-to-many join awkward, and you end up unwinding arrays and bolting a join back on by hand. This lesson queries a nested profile in MongoDB, feels where it reads beautifully and where it fights you, and sets the document form beside the same data in relational and JSONB shapes."
minutes: 32
objectives:
  - "Query nested fields and array elements inside a document, and project a subset of the tree back out"
  - "Explain why the document model serves a one-to-many record as a single local read with no join"
  - "Show where the document model turns awkward: a many-to-many relationship needs an unwind and a hand-built join"
  - "Set the document query beside the relational join and the Postgres JSONB form, and say what each makes easy"
  - "State the invariant each query proves and read it off captured query output rather than a live count"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Chapter 2: Data Models and Query Languages"
    url: https://dataintensive.net/
resources:
  - title: "MongoDB: Query Documents"
    url: https://www.mongodb.com/docs/manual/tutorial/query-documents/
    kind: reference
  - title: "PostgreSQL: JSON Functions and Operators"
    url: https://www.postgresql.org/docs/17/functions-json.html
    kind: reference
---

A document database keeps a record as the tree it naturally is. A user profile is not six rows spread
across six tables; it is one object with a name, a region, an array of positions and an array of
schools, nested exactly the way an application holds it in memory. The selling point is **locality**:
the whole profile is stored together and read together, so loading Bill's page is a single lookup by
key that returns the entire tree, with no joins to reassemble the pieces. For a record that is read as
a unit and has a mostly one-to-many shape -- one user, many positions -- this is genuinely the right
model, and its query language is built to walk the tree.

The catch, which this lesson is really about, is the other half of DDIA's argument: the same nesting
that makes the one-to-many read trivial makes the many-to-many relationship hard. The moment a
position should point at an *organization* that is its own entity -- with a name, a URL, a logo that
many users share -- you are back to connecting one document to another, and the document model, which
was designed to avoid exactly that, has to be talked into doing it. Feeling both of those in the same
session is the point.

```mermaid
flowchart TB
  subgraph doc["One document = one locality"]
    U["user: Bill"] --> R["region"]
    U --> P["positions[ ]"]
    P --> P1["{title, org_id}"]
    P --> P2["{title, org_id}"]
  end
  P1 -. "points at another document" .-> O["organizations<br/>(shared entity)"]
  P2 -. "points at another document" .-> O
  O --> NOTE["many-to-many:<br/>the join the model tried to avoid"]
```

## A nested profile, read the easy way

Start a MongoDB and wait for it, the same containers-not-services discipline as every lesson here.

```console runnable
$ docker run -d --name mongo mongo:7.0
Unable to find image 'mongo:7.0' locally
7.0: Pulling from library/mongo
cb1255a7c865: Pull complete
e054364926f5: Pull complete
fe6484161c0f: Pull complete
46f454e0f684: Pull complete
f808eebf4384: Pull complete
b443c8006d3e: Pull complete
0c7676a4cdcc: Pull complete
7891cbb4618f: Pull complete
b51cb2e1ec8f: Download complete
c3fceebee684: Download complete
Digest: sha256:9896df581dfd0718b7abe112f4c37598d0986c54060e4ec1384997e6503c8c71
Status: Downloaded newer image for mongo:7.0
607f0ad4957b609d0a70ecab1e986800b70adf8684c7e28073b09d2c78afa968
$ wait-for "docker exec mongo mongosh --quiet --eval 'db.runCommand({ping:1})'" --timeout 60
```

Insert two profiles shaped the way DDIA draws Bill's résumé -- a flat top, a nested region, and an
array of positions, each position carrying the id of the organization it was at:

```console runnable
$ docker exec mongo mongosh --quiet test --eval '
>   db.organizations.insertMany([
>     {_id:"wwa", name:"West Wind Associates"},
>     {_id:"li",  name:"LinkedIn"}
>   ]);
>   db.users.insertMany([
>     {first_name:"Bill", last_name:"Gates", region_id:"us:91",
>      positions:[{title:"Co-chair", org_id:"wwa"}, {title:"CEO", org_id:"li"}]},
>     {first_name:"Ada", last_name:"Lovelace", region_id:"uk:44",
>      positions:[{title:"Analyst", org_id:"wwa"}]}
>   ]);
> '
{
  acknowledged: true,
  insertedIds: {
    '0': ObjectId('6af8291b10237b4f022cc3f3'),
    '1': ObjectId('6af8291b10237b4f022cc3f4')
  }
}
```

Reaching into the tree is where this model sings. A dot path walks into the nested array and matches a
document if *any* element matches, so "users who were ever a CEO" is one short filter -- no join, no
unnest, the array handled for you:

```console runnable
$ docker exec mongo mongosh --quiet test --eval 'db.users.find({"positions.title":"CEO"}, {first_name:1, _id:0})'
[ { first_name: 'Bill' } ]
```

Projection trims the tree you get back, so you can ask for only the titles and drop everything else:

```console runnable
$ docker exec mongo mongosh --quiet test --eval 'db.users.find({first_name:"Bill"}, {"positions.title":1, _id:0})'
[
  { positions: [ { title: 'Co-chair' }, { title: 'CEO' } ] }
]
```

Everything so far is the document model at its best. The record is one locality, the query reaches
into it by path, and the one-to-many relationship -- one user, many positions -- needed no machinery
at all, because "many" is just an array and the engine matches into it.

## The join the model tried to avoid

Now ask a question that crosses documents: *which organizations was Bill at, by name?* The position
only stores `org_id`; the human-readable name lives in the `organizations` collection, because it is
shared by many users and you do not want to copy "LinkedIn" into every profile and re-edit them all
when it is renamed. That copy-or-reference choice is the normalisation decision from the data-model
lesson, and here you have referenced, so the name is one hop away -- a hop the document model makes you
build by hand.

First you must **unwind** the positions array into one document per position, because `$lookup` joins
a field, not an array of fields. Then you join to `organizations`, then unwind the single-element
result of that join, then project the name:

```console runnable
$ docker exec mongo mongosh --quiet test --eval '
>   db.users.aggregate([
>     {$match: {first_name:"Bill"}},
>     {$unwind: "$positions"},
>     {$lookup: {from:"organizations", localField:"positions.org_id",
>                foreignField:"_id", as:"org"}},
>     {$unwind: "$org"},
>     {$project: {_id:0, title:"$positions.title", org:"$org.name"}}
>   ])
> '
[
  { title: 'Co-chair', org: 'West Wind Associates' },
  { title: 'CEO', org: 'LinkedIn' }
]
```

Look at the size of that. Four stages of plumbing -- unwind, join, unwind, project -- to answer a
question that in the relational world is one `JOIN`. This is DDIA's point made concrete: the document
model optimised for the record read as a whole, and it charges you back when you need the connections
between records. Early document databases did not even have `$lookup`; you did this join in your
application, issuing a second query per organization, which is the N+1 problem wearing a different hat.

## The same shape, relational and in JSONB

Set it beside the relational form to see the trade clearly. In a normalised schema the many-to-many is
the native move and the one-to-many is the one that costs a join. Here the organizations are a table,
the positions are a table with foreign keys, and the "which orgs was Bill at" question is one join:

```console runnable
$ docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17
dbc034efbe5a632be8ee48e0428cf9c2b14abac210d668a3c031f3d0af9ee91a
$ wait-for "docker exec pg pg_isready -q" --timeout 60
$ docker exec -i pg psql -U postgres <<'SQL'
CREATE TABLE orgs (id text PRIMARY KEY, name text);
CREATE TABLE positions (user_name text, title text, org_id text REFERENCES orgs(id));
INSERT INTO orgs VALUES ('wwa','West Wind Associates'),('li','LinkedIn');
INSERT INTO positions VALUES ('Bill','Co-chair','wwa'),('Bill','CEO','li'),('Ada','Analyst','wwa');
SELECT p.title, o.name FROM positions p JOIN orgs o ON o.id = p.org_id WHERE p.user_name = 'Bill';
SQL
CREATE TABLE
CREATE TABLE
INSERT 0 2
INSERT 0 3
  title   |         name
----------+----------------------
 Co-chair | West Wind Associates
 CEO      | LinkedIn
(2 rows)
```

One join, no unwinding. The relational model paid up front -- you had to split the data across tables
and you pay a join to read Bill's positions back as a group -- and in return the cross-document
question is free. That is the mirror image of the document model's bargain, and choosing between them
is choosing which question you want to be cheap.

And the line between the two has blurred: Postgres stores whole documents in a `jsonb` column and
queries into them, so you can have the nested locality inside a relational engine. The containment
operator `@>` asks "does this document contain this fragment", which is the document-style nested match
running next to ordinary SQL:

```console runnable
$ docker exec -i pg psql -U postgres <<'SQL'
CREATE TABLE profiles (id int GENERATED ALWAYS AS IDENTITY, doc jsonb);
INSERT INTO profiles (doc) VALUES
  ('{"first_name":"Bill","positions":[{"title":"Co-chair"},{"title":"CEO"}]}'),
  ('{"first_name":"Ada","positions":[{"title":"Analyst"}]}');
SELECT doc->>'first_name' AS name
FROM profiles
WHERE doc @> '{"positions":[{"title":"CEO"}]}';
SQL
CREATE TABLE
INSERT 0 2
 name
------
 Bill
(1 row)
```

The practical reading of all this: the document model is not a worse relational database, it is a
different bargain. Pick it when your records are read and written as whole trees with a one-to-many
shape, and the connections between records are few. Avoid leaning on it when the data is a web of
many-to-many relationships, because every one of those relationships becomes an unwind-and-join you
build and maintain by hand.

```console runnable
$ docker rm -f mongo pg
mongo
pg
```

```quiz
id: qd-nested-read
question: "Why is 'find every user who was ever a CEO' a single short filter in the document model, with no join?"
options:
  - text: "The positions are a nested array inside each user document, so a dot-path match reaches into the array and matches the document if any element matches -- the one-to-many relationship is stored locally"
    correct: true
  - text: "MongoDB builds a hidden join table for every array, so the join still happens, just invisibly"
    correct: false
  - text: "Document databases cache every possible query, so the CEO query was precomputed"
    correct: false
  - text: "The query engine scans the organizations collection first and follows references back to users"
    correct: false
explain: "A user's positions are embedded in the user document as an array, so the one-to-many relationship -- one user, many positions -- lives inside one locality. A dot path like positions.title matches the document when any array element matches, and no second collection is consulted. This locality is the document model's core win: the record is read as a whole and queried as a whole. The cost shows up only when a relationship points outside the document."
```

```quiz
id: qd-awkward-join
question: "Resolving the organization NAME for each of Bill's positions in MongoDB took $unwind, $lookup, $unwind, $project. What does that complexity reveal about the document model?"
options:
  - text: "It is MongoDB being immature; a mature document database answers cross-document questions with no extra stages"
    correct: false
  - text: "The model optimised for reading a record as a whole tree, so a many-to-many relationship that points at a shared, separate entity has to be joined back on by hand"
    correct: true
  - text: "The name should always be copied into every position, so needing a join means the schema is simply wrong"
    correct: false
  - text: "$lookup is slow by design, so the stages are there to force you to denormalise instead"
    correct: false
explain: "The organization is a shared entity referenced by many users, so its name is stored once and pointed at, which is the normalised choice. The document model made the one-to-many read (user to positions) free by nesting, and in exchange it has no native join, so a reference to another document must be unwound into rows, looked up, and stitched back. Copying the name into every position would remove the join but reintroduce the update anomaly normalisation avoids. The complexity is the model's bargain surfacing, not a defect you can configure away."
```

```quiz
id: qd-bargain
question: "The relational schema answered 'which orgs was Bill at' with one JOIN, while the document form needed an unwind-and-lookup. What is the honest summary?"
options:
  - text: "Relational is strictly better for profiles, since the join was shorter"
    correct: false
  - text: "They are the same model with different syntax, so the choice never matters"
    correct: false
  - text: "Each model makes the opposite question cheap: the document form makes reading one record's nested data free, the relational form makes the cross-record join free, and you pick which you want cheap"
    correct: true
  - text: "Postgres JSONB removes the trade-off entirely, so neither pure model is ever the right choice"
    correct: false
explain: "The relational schema pays a join to read a record's one-to-many data back as a group and gets cross-record joins for free; the document model makes the whole-record read free and charges a hand-built join for cross-record questions. JSONB blurs the line by letting one engine do both, but it does not abolish the trade -- a jsonb column read as a whole still pays to join to other rows, and normalised columns still pay to regroup. Choosing a model is choosing which of your real questions should be the cheap one."
```

```task
id: qd-reach-and-join
title: "Read the nest, then pay for the join"
goal: |
  Work in /home/learner/lab/query-languages/documents. The setup has brought up a MongoDB container
  named mongo and loaded the test database with an organizations collection and a users collection.
  Bill's user document has a positions array; each position carries a title and an org_id, and the
  org_id references the organizations collection by _id.

  Feel both sides of the document bargain and write two files on the node:

  1. titles.txt -- the titles of Bill's positions, one per line, sorted. This is the easy nested read:
     reach into the positions array, no join.
  2. orgs.txt -- the NAMES of the organizations Bill was at, one per line, sorted. The name is not in
     the user document, so this forces the cross-document join: unwind the positions, $lookup into
     organizations, project the name.

  Run mongosh inside the container with docker exec mongo mongosh --quiet test --eval '...' and
  redirect its output into the files. Print one value per line (for example with .forEach(d => print(...)))
  and pipe through sort so the order is stable.
folder: /home/learner/lab/query-languages/documents
setup: |
  mkdir -p /home/learner/lab/query-languages/documents
  rm -f /home/learner/lab/query-languages/documents/*.txt
  docker rm -f mongo >/dev/null 2>&1 || true
  docker run -d --name mongo mongo:7.0 >/dev/null
  wait-for "docker exec mongo mongosh --quiet --eval 'db.runCommand({ping:1})'" --timeout 60
  docker exec mongo mongosh --quiet test --eval '
    db.organizations.insertMany([
      {_id:"wwa", name:"West Wind Associates"},
      {_id:"li",  name:"LinkedIn"}
    ]);
    db.users.insertMany([
      {first_name:"Bill", last_name:"Gates",
       positions:[{title:"Co-chair", org_id:"wwa"}, {title:"CEO", org_id:"li"}]},
      {first_name:"Ada", last_name:"Lovelace",
       positions:[{title:"Analyst", org_id:"wwa"}]}
    ]);
  '
hints:
  - "For titles, aggregate with a $match on first_name then $unwind the positions array, and print positions.title for each; or use db.users.distinct(\"positions.title\", {first_name:\"Bill\"})."
  - "For orgs, $unwind the positions, then $lookup from organizations with localField positions.org_id and foreignField _id, then $unwind the joined array and print the name."
  - "End each mongosh pipeline with | sort so the two lines come out in a fixed order the check can match."
checks:
  - name: "The nested read returned Bill's two titles, sorted"
    run: cd /home/learner/lab/query-languages/documents && test -s titles.txt && cat titles.txt
    expect: |
      CEO
      Co-chair
  - name: "The cross-document join resolved both organization names, sorted"
    run: cd /home/learner/lab/query-languages/documents && test -s orgs.txt && cat orgs.txt
    expect: |
      LinkedIn
      West Wind Associates
solution: |
  cd /home/learner/lab/query-languages/documents
  docker exec mongo mongosh --quiet test --eval '
    db.users.aggregate([
      {$match:{first_name:"Bill"}},
      {$unwind:"$positions"},
      {$project:{_id:0, t:"$positions.title"}}
    ]).forEach(d => print(d.t));
  ' | sort > titles.txt
  docker exec mongo mongosh --quiet test --eval '
    db.users.aggregate([
      {$match:{first_name:"Bill"}},
      {$unwind:"$positions"},
      {$lookup:{from:"organizations", localField:"positions.org_id", foreignField:"_id", as:"org"}},
      {$unwind:"$org"},
      {$project:{_id:0, n:"$org.name"}}
    ]).forEach(d => print(d.n));
  ' | sort > orgs.txt
```

```mistakes
- mistake: "Treating the document model as a relational database with nicer syntax"
  fix: "It is a different bargain, not a better dialect. It makes the whole-record read and the one-to-many nesting free and charges for cross-document joins; relational does the reverse. Pick by which of your real questions you need to be cheap, not by which syntax you prefer."
- mistake: "Copying a shared entity's name into every document to avoid the join"
  fix: "That removes the $lookup but reintroduces the update anomaly: rename the organization and you must find and rewrite it in every embedded copy, with no guarantee you caught them all. Reference the shared entity by id and pay the join, or accept the denormalisation only when the value never changes."
- mistake: "Running $lookup directly against an array field and expecting it to match each element"
  fix: "$lookup joins a single field, so an array of references must be $unwound into one document per element first, then joined, then the single-element result unwound again. Forgetting the unwind silently matches nothing or matches the whole array as one value."
```
