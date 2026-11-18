---
id: the-shared-database-trap
title: "The shared-database trap"
summary: "Two services talking over an HTTP contract are coupled at a layer you can see and version. Two services reading and writing the same database table are coupled at the worst layer there is: the physical schema, which nobody published, nobody versioned, and nobody agreed to keep stable. This lesson puts two services on one Postgres table, has the owning service rename a column, and watches the other service break on a query it never changed. Then it breaks the coupling the right way -- the owning service publishes a stable view as its contract, the consumer reads only that, and the same physical rename now passes straight through because the contract absorbed it. You capture both outcomes and assert the invariant that separates a shared table from a published interface."
minutes: 34
objectives:
  - "Explain why two services sharing a database table are coupled at the physical schema, the worst and least visible layer"
  - "Reproduce a schema change in one service that breaks another service's unchanged query, and capture the break"
  - "Contrast an accidental interface (a base table anyone can read) with a published one (a view or API the owner maintains)"
  - "Break the coupling by putting a stable contract between the consumer and the owner's storage, and show a refactor pass through it"
  - "Say where a view ends and a separate database with an API or events begins"
sources:
  - title: "Building Microservices, 2nd ed (Sam Newman) -- The shared database"
    url: https://www.oreilly.com/library/view/building-microservices-2nd/9781492034018/
  - title: "Software Architecture: The Hard Parts -- Data ownership and distributed data"
    url: https://www.oreilly.com/library/view/software-architecture-the/9781492086888/
resources:
  - title: "Martin Fowler -- IntegrationDatabase vs ApplicationDatabase"
    url: https://martinfowler.com/bliki/IntegrationDatabase.html
    kind: article
    note: "Why a database shared by many applications becomes an integration point that nobody can change."
  - title: "PostgreSQL -- CREATE VIEW"
    url: https://www.postgresql.org/docs/17/sql-createview.html
    kind: reference
    note: "A view is a stable, named interface over a query, which is how you publish a contract without exposing the base table."
---

Every boundary in the last lesson was visible. The orders service read a field from the pricing
service's JSON, and when the field changed, something broke in the open, over a contract you could
point at and version. This lesson is about the boundary you cannot see, and it is the one that does
the most damage: two services reading and writing the same database table.

A shared database feels like the easy choice precisely because it hides the coupling. There is no API
to design, no contract to version, no serialization format to agree on -- both services just `SELECT`
and `INSERT` against the same tables, and it works on day one. What you have actually done is make the
**physical schema** the interface between the two services: the column names, their types, their
nullability, the indexes, the triggers. And that interface has three fatal properties. Nobody
published it, so neither team knows the other depends on it. Nobody versioned it, so there is no way
to change it in a compatible step. And nobody agreed to keep it stable, so the team that owns the
table will refactor it the moment it suits them -- a rename, a split, a type change -- and discover
only from the other service's pager that it was load-bearing. A shared database is coupling at the
deepest, least visible layer a system has.

## Two services, one table

Start a database. One service owns an `orders` table and writes to it; a second, a reporting service,
reads a total out of it. They share the table directly, the way the easy choice always starts.

```console runnable
$ docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine
feffe4383fa8d47552462808354830e7b1c8b521cd97059702a1e2be5971dfef
$ wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
$ docker exec -u postgres pg psql -q -c "CREATE TABLE orders (id int PRIMARY KEY, total_cents int NOT NULL)"
$ docker exec -u postgres pg psql -q -c "INSERT INTO orders VALUES (1, 1500), (2, 2500), (3, 1000)"
```

The reporting service reads the sum of order totals. It knows one thing about the orders service: a
column called `total_cents`. With the schema as it is, the report works:

```console runnable
$ docker exec -u postgres pg psql -tAc "SELECT sum(total_cents) FROM orders"
5000
```

Nothing on that query says it belongs to a different service, which is exactly the problem. The
reporting service's dependency on the orders table is invisible from inside the orders service. As
far as the orders team can see, `orders` is *their* table.

## The owner refactors, the consumer breaks

The orders team decides `total_cents` is a sloppy name and renames it to `amount_cents`. To them this
is a private tidy-up of their own table, the same kind of rename you make inside a class without a
second thought:

```console runnable
$ docker exec -u postgres pg psql -q -c "ALTER TABLE orders RENAME COLUMN total_cents TO amount_cents"
$ docker exec -u postgres pg psql -c "\d orders"
                  Table "public.orders"
    Column    |  Type   | Collation | Nullable | Default
--------------+---------+-----------+----------+---------
 id           | integer |           | not null |
 amount_cents | integer |           | not null |
Indexes:
    "orders_pkey" PRIMARY KEY, btree (id)
```

The reporting service runs the same query it always ran, and it is now broken -- not slow, not wrong,
but refused outright, because the column it names no longer exists:

```console runnable
$ docker exec -u postgres pg psql -v ON_ERROR_STOP=1 -tAc "SELECT sum(total_cents) FROM orders"
ERROR:  column "total_cents" does not exist
LINE 1: SELECT sum(total_cents) FROM orders
                   ^
```

That error -- `column "total_cents" does not exist` -- is the shared-database trap firing. A change
one team made to what they believed was their own private storage reached across an invisible
boundary and broke a service they may not even know exists. There was no contract to break
compatibly, because the "contract" was the raw schema and nobody declared it one.

```mermaid
flowchart TB
  subgraph trap["Shared table -- the schema is the interface"]
    direction TB
    OW[orders service] -->|owns, refactors| T[("orders table<br/>total_cents -> amount_cents")]
    RP[reporting service] -->|SELECT total_cents| T
    RP -.->|breaks on rename| X["column does not exist"]
  end
```

## Publish a contract, keep the storage private

The fix is not "coordinate the rename" -- that just makes the two teams meet every time either one
touches a column, which is the distributed monolith again. The fix is to stop the reporting service
from reading the base table at all, and give it a **published interface** that the orders team owns
and promises to keep stable. Inside one database, the cheapest form of that interface is a view. The
orders team publishes `orders_public` with the column names they are willing to support, mapped onto
whatever the physical schema currently is:

```console runnable
$ docker exec -u postgres pg psql -q -c "CREATE VIEW orders_public AS SELECT id, amount_cents AS total_cents FROM orders"
$ docker exec -u postgres pg psql -tAc "SELECT sum(total_cents) FROM orders_public"
5000
```

The reporting service now reads `orders_public`, never `orders`. The base table is private again, and
the view is a contract the orders team knows they publish -- it is named, it is visible in their
schema, and breaking it is now a deliberate act rather than an accident. Watch what that buys. The
orders team refactors the physical column a second time, renaming it to `amount_minor`, and updates
the view -- their published interface -- to keep `total_cents` stable:

```console runnable
$ docker exec -u postgres pg psql -q -c "ALTER TABLE orders RENAME COLUMN amount_cents TO amount_minor"
$ docker exec -u postgres pg psql -q -c "CREATE OR REPLACE VIEW orders_public AS SELECT id, amount_minor AS total_cents FROM orders"
```

The reporting service runs its unchanged query against the view, and it still works, because the
refactor stayed on the private side of the contract:

```console runnable
$ docker exec -u postgres pg psql -v ON_ERROR_STOP=1 -tAc "SELECT sum(total_cents) FROM orders_public"
5000
```

Same rename, opposite outcome. Against the shared base table it broke the consumer; against the
published view it passed straight through, because now there is a seam the owner maintains on purpose
and a consumer that depends only on that seam. The coupling did not vanish -- the reporting service
still depends on `orders_public(total_cents)` -- but it moved from an invisible, unversioned,
accidental interface to a visible, owned, stable one. That move is the whole lesson.

## How far to take it

A view is the in-database version of a published contract, and it is a real improvement, but be clear
about what it does and does not give you. It stops the consumer depending on physical column names,
and it lets the owner refactor behind it. It does **not** give the two services separate failure
domains, separate scaling, or separate deploys -- they still share one database engine, one
connection limit, one blast radius when the disk fills. The stronger decomposition, which the later
modules in this part build, gives each service its **own** database that no other service may touch,
and a real contract between them: a synchronous API when the reader needs a fresh answer on demand, or
an event stream when it can keep its own copy updated asynchronously. The view is the first honest
step -- establish that storage is private and interfaces are published -- and the separate database
with an API or events is where that principle ends up.

The rule to carry out of here is blunt: a database belongs to exactly one service. If another service
needs its data, it asks through a published interface -- never by reaching into the tables. The moment
two services share a table, the schema becomes an interface you did not design and cannot change, and
every migration becomes a negotiation.

## Assert on the captured outcome

Capture whether the reporting service's query worked in each regime -- against the shared base table
after the rename, and against the published view after the second rename -- and assert the invariant:
the shared table broke it, the contract did not.

```task
id: xs-break-then-contract
title: "Break a service through a shared table, then protect it with a contract"
goal: |
  The setup has started Postgres with an `orders` table (`id`, `total_cents`) holding three rows, and
  a reporting query `SELECT sum(total_cents) FROM orders` that currently works. You will play both
  the orders team and the reporting team.

  1. SHARED TABLE. As the orders team, rename the column: `ALTER TABLE orders RENAME COLUMN
     total_cents TO amount_cents`. Then, as the reporting team, run the unchanged query
     `SELECT sum(total_cents) FROM orders` with `-v ON_ERROR_STOP=1`. It will fail. Capture the
     outcome as the event `shared_base` with `ok=1` if the query succeeded, `ok=0` if it failed.

  2. PUBLISHED CONTRACT. As the orders team, publish a view that keeps the old name stable:
     `CREATE VIEW orders_public AS SELECT id, amount_cents AS total_cents FROM orders`. Now refactor
     the physical column again (`ALTER TABLE orders RENAME COLUMN amount_cents TO amount_minor`) and
     update the view to preserve `total_cents` (`CREATE OR REPLACE VIEW orders_public AS SELECT id,
     amount_minor AS total_cents FROM orders`). Then, as the reporting team, run
     `SELECT sum(total_cents) FROM orders_public` with `-v ON_ERROR_STOP=1`. It will succeed. Capture
     it as the event `contract` with `ok=1` on success, `ok=0` on failure.

  Whether the reporting query works depends on which schema is live at that instant, so record each
  outcome with `cap` and let the checks assert the invariant over the evidence.
hints:
  - "Run SQL as: docker exec -u postgres pg psql -v ON_ERROR_STOP=1 -tAc \"<query>\". ON_ERROR_STOP makes a SQL error a non-zero exit so you can branch on it."
  - "Capture the reporting result: docker exec -u postgres pg psql -v ON_ERROR_STOP=1 -tAc 'SELECT sum(total_cents) FROM orders' >/dev/null 2>&1 && cap shared_base ok=1 || cap shared_base ok=0"
  - "A view is published with CREATE VIEW and changed in place with CREATE OR REPLACE VIEW; the consumer never names the base table."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f pg >/dev/null 2>&1
  docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine >/dev/null
  wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
  docker exec -u postgres pg psql -q -c "CREATE TABLE orders (id int PRIMARY KEY, total_cents int NOT NULL)"
  docker exec -u postgres pg psql -q -c "INSERT INTO orders VALUES (1, 1500), (2, 2500), (3, 1000)"
checks:
  - name: "sharing the base table broke the reporting query on the rename"
    run: assert-evidence shared_base --where ok=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the published view survived the same kind of refactor"
    run: assert-evidence contract --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the view still returns the real total through the contract"
    run: docker exec -u postgres pg psql -v ON_ERROR_STOP=1 -tAc "SELECT sum(total_cents) FROM orders_public"
    expect: "5000"
    within: 15
solution: |
  docker exec -u postgres pg psql -q -c "ALTER TABLE orders RENAME COLUMN total_cents TO amount_cents"
  docker exec -u postgres pg psql -v ON_ERROR_STOP=1 -tAc "SELECT sum(total_cents) FROM orders" >/dev/null 2>&1 && cap shared_base ok=1 || cap shared_base ok=0
  docker exec -u postgres pg psql -q -c "CREATE VIEW orders_public AS SELECT id, amount_cents AS total_cents FROM orders"
  docker exec -u postgres pg psql -q -c "ALTER TABLE orders RENAME COLUMN amount_cents TO amount_minor"
  docker exec -u postgres pg psql -q -c "CREATE OR REPLACE VIEW orders_public AS SELECT id, amount_minor AS total_cents FROM orders"
  docker exec -u postgres pg psql -v ON_ERROR_STOP=1 -tAc "SELECT sum(total_cents) FROM orders_public" >/dev/null 2>&1 && cap contract ok=1 || cap contract ok=0
```

```console runnable
$ docker rm -f pg
pg
```

```quiz
id: sd-worst-layer
question: "Why is sharing a database table between two services called coupling at the worst layer?"
options:
  - text: "The physical schema becomes the interface between them, but it was never published, never versioned and never agreed to be stable, so the owner refactors it and silently breaks the other service"
    correct: true
  - text: "Databases are slow, so sharing one makes both services slow"
    correct: false
  - text: "SQL is harder to write than an HTTP client, so the integration is more error-prone"
    correct: false
  - text: "Two services cannot hold connections to the same database at once"
    correct: false
explain: "A shared table turns column names, types and nullability into the contract between the services, but it is a contract nobody designed. The owning team sees only their own table and refactors it freely; the consuming team's dependency is invisible from the owner's side. There is no compatible way to change an interface that was never declared one, so an ordinary rename becomes an outage. That is why the coupling is deeper and more dangerous than a visible API."
```

```quiz
id: sd-rename-break
question: "The orders team renames `total_cents` to `amount_cents` on a table the reporting service reads directly. What happens to the reporting service's unchanged query, and whose fault is it?"
options:
  - text: "It fails with 'column does not exist'; the fault is structural -- the schema was an accidental shared interface, so there was no compatible way to make the change"
    correct: true
  - text: "It keeps working, because Postgres remembers the old column name"
    correct: false
  - text: "It returns wrong numbers silently, which is why renames are safe"
    correct: false
  - text: "It fails, and the reporting team is at fault for not watching the orders team's migrations"
    correct: false
explain: "The query is refused because the column it names is gone. Blaming either team misses the point: the orders team made a reasonable change to what looked like their own table, and the reporting team depended on something that was never published as an interface. The defect is the shared table itself. Fix the structure -- private storage, a published contract -- and the rename stops being able to reach across the boundary."
```

```quiz
id: sd-view-contract
question: "After the reporting service reads a published view `orders_public(total_cents)` instead of the base table, the orders team renames the physical column again and updates the view. Why does the reporting query survive this time?"
options:
  - text: "The consumer depends only on the view, which the owner maintains as a stable contract, so the physical rename stays on the private side of the interface"
    correct: true
  - text: "Views are immune to schema changes and never need maintaining"
    correct: false
  - text: "The view caches the old data, so it does not see the rename"
    correct: false
  - text: "Postgres automatically rewrites the consumer's query to match the new column"
    correct: false
explain: "The rename happened behind the view, and the owner updated the view's definition -- its published interface -- to keep `total_cents` stable. The consumer never names the base table, so it cannot be broken by a change to it. The coupling did not disappear; it moved from an invisible, accidental interface to a visible one the owner is responsible for keeping compatible, which is exactly the move from a shared database to a published contract."
```

```quiz
id: sd-how-far
question: "A view gives the consumer a stable interface over the owner's table. What does it still NOT give you, that a separate database with an API or event stream does?"
options:
  - text: "Separate failure domains, scaling and deploys -- the two services still share one database engine, connection limit and blast radius"
    correct: true
  - text: "Nothing; a view is in every way equivalent to a separate database"
    correct: false
  - text: "A view cannot hide column names, so physical coupling remains"
    correct: false
  - text: "A view prevents the consumer from ever reading fresh data"
    correct: false
explain: "The view fixes the interface problem -- storage is private, the contract is published -- but both services still run against one database: one connection pool to exhaust, one engine to overload, one outage to share. The fuller decomposition gives each service its own database that no other service touches, with a synchronous API when the reader needs an on-demand answer or an event stream when it can keep its own copy. The view is the first honest step toward that, not the destination."
```

A database belongs to one service, and everyone else asks through a published interface. Hold that
line and a schema change stays a private decision; cross it and every migration becomes a negotiation
with services you may not know are listening. With boundaries found, coupling measured, and the shared
database pulled apart, the next module turns to the contracts those separated services talk over --
synchronous APIs against asynchronous messages -- and the coupling each one sets.
