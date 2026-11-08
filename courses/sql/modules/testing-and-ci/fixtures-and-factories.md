---
id: fixtures-and-factories
title: "Fixtures and factories"
objective: "Load the rows a test needs, and keep the fixtures honest when the schema changes."
objectives:
  - "Load a known set of rows as a fixture, and seed the shared ones into the template so every copy inherits them."
  - "Build a test's own rows with a factory that defaults every column, owns the foreign keys, and takes overrides."
  - "Keep fixtures honest by running them through the real schema, and keep each one minimal and deterministic."
---

## The lab, and a test with no data

The previous lesson gave every test run a fresh database with the right schema, built once into a template and copied. A fresh database is empty, though, and an empty database is not enough to test against: a read test checks what the code did by reading rows back, and there are no rows to read. This lesson is about the other half of a known starting point, the data: how to load the rows a test needs, how to build them without spelling out every column, and how to keep them from rotting as the schema changes.

The lab is a single cluster in `/home/learner/ff` on port 6440 with a database `app`, and a driver `ff.py` that reads the port from `CPORT`. The schema is two tables: `authors`, with a `name` and a `country` that defaults to `'NZ'`, and `books`, each with a not-null foreign key to an author, a `title`, and a `year` that defaults to `2000`. It is the schema a migration would leave, and the driver resets it before each section so every run starts from the same empty tables.

```console runnable
$ CPORT=6440 python3 ff.py empty
a read test checks what the code did by reading rows back:
  select count(*) from books, on a freshly migrated schema -> 0
with no rows loaded, a read test has nothing to assert on
```

The count is zero because nothing has been loaded. A test that asserts "the query returns Ada's three books" against this schema asserts against nothing; before it can run, someone has to put Ada and her books there.

## A fixture: a fixed set of rows

The rows a test loads before it runs are its fixture: a fixed, known set, chosen so the test has something definite to assert on. The simplest fixture is a handful of `INSERT` statements run before the test, naming every value, so the test knows exactly what it will find.

```console runnable
$ CPORT=6440 python3 ff.py fixture
a fixture is a fixed set of rows loaded before the test:
  loaded 2 authors and 3 books
  the test reads them back: [('A', 1980), ('B', 1985), ('C', 1990)]
known rows in, known rows to assert on
```

Two authors and three books go in, and the test reads back exactly the three titles and years it put there. Nothing else is in the table, so a `count(*)` is three, a query for Ada's books returns two, a query for Grace's returns one, and every one of those numbers is a fact the test author chose, not an accident of what some other run left behind.

## Seed the shared fixture into the template

Loading a fixture with `INSERT`s before every test works, but it runs those inserts again for every test, the same per-run cost the template was built to avoid for the schema. A fixture that every test wants, the same base set of reference rows, belongs in the template: seed it once, alongside the schema, and every database copied from the template already has it.

```console runnable
$ CPORT=6440 python3 ff.py seed
seed the shared fixture into the template, once:
  the template holds the fixture, so every copy inherits it
  a fresh copy already has 3 books, with no per-run load
```

The copy has the three books without running a single `INSERT`, because they were loaded into the template once and copied with it, block for block, exactly as the schema was. This is the suite-wide fixture: the reference data every test can assume, paid for one time. What a single test needs on top of that, the rows specific to what it checks, it still builds for itself, and the rest of the lesson is how to build those well.

## A factory builds a row from defaults

Spelling every column in every `INSERT` is noise. Most of a row's columns are not what a given test is about; they just have to be set to something valid. A factory is a small function that inserts a row with sensible defaults for every column and lets the caller override the few that matter, so a test asks for "an author" and gets a complete, valid one without naming a single field.

```console runnable
$ CPORT=6440 python3 ff.py factory
a factory builds a row from sensible defaults:
  author() with no arguments -> (1, 'Author1', 'NZ')
  author(name='Grace', country='US') overrides the defaults -> (2, 'Grace', 'US')
the test spells only the fields it cares about; the factory fills the rest
```

`author()` with no arguments produced a full row, a generated name and the default country, enough to satisfy the not-null columns and the foreign keys that point at it. `author(name='Grace', country='US')` produced another, overriding the two fields the caller named and defaulting the rest. The test that calls the factory says only what it cares about; the factory guarantees the row is valid whatever the test leaves out.

## The factory owns the foreign keys

A `books` row cannot exist without an author: the `author_id` is not-null and is a foreign key, so an insert that names an author that is not there is refused.

```console runnable
$ CPORT=6440 python3 ff.py fkey
a book needs an author (a not-null foreign key):
  a raw insert with a missing author -> 23503 ForeignKeyViolation
  the factory creates the author first, then the book -> ('Made', 'Author1')
the factory owns the dependency, so the test never wires it up by hand
```

The raw insert of a book with `author_id` 99 fails with `23503`, a `ForeignKeyViolation`, because no author 99 exists. The factory's `book()` handles this by creating an author first and pointing the book at it, so a test that wants "a book" gets a book and the author it requires, as a unit. A test that already has an author passes its id in; one that does not care lets the factory make one. Either way the dependency is the factory's job, not a thing every test reassembles by hand and gets wrong.

## Override only the field under test

Defaults and overrides together are what make a test readable: a test about one field sets that one field and leaves every other at its default, so the row in the test says exactly what the test is checking and nothing else.

```console runnable
$ CPORT=6440 python3 ff.py override
override only the field under test, default the rest:
  book(year=1980) -> (1, 'Book1', 1980)
  book(year=2020) -> (2, 'Book2', 2020)
the two rows differ only in year, so the test reads as what it checks
```

Two books, built by the same factory, differ only in `year` because `year` is the only thing either call overrode; the titles are generated and the authors are made for them. A test that reads these two rows and asserts something about old books against new ones has, right there in the fixture, two rows that differ in exactly the dimension under test. The noise a full `INSERT` would carry, the title and author and every other column, is gone, defaulted away by the factory.

## Keep fixtures honest

A fixture is code that writes rows, and like any code that touches the schema it can fall out of step with the schema. The protection is that a fixture runs through the real tables, with their real constraints, so when the schema changes under a fixture the fixture breaks loudly rather than quietly loading wrong data.

```console runnable
$ CPORT=6440 python3 ff.py honest
a migration adds a required column; a stale fixture does not set it:
  the old insert, missing isbn -> 23502 NotNullViolation
  the factory, updated in one place to supply isbn -> isbn = 111
fixtures run through the real schema, so a schema change breaks them loudly
```

A migration adds a required `isbn` column to `books`. The old fixture insert, written before the column existed and so not setting it, fails with `23502`, a `NotNullViolation`: it cannot load a book with no `isbn` because the schema now forbids it. That failure is the honest outcome; it points at the one place to fix, the factory, which is updated once to supply an `isbn`, and every test that builds a book through it is correct again. A fixture that silently skipped the new column, or a dump of canned rows loaded straight into the table past the constraints, would have left every test running against data the current schema would never actually hold.

## Minimal fixtures

The temptation with a shared fixture is to make it big, a rich world of rows every test can draw on. The cost is coupling: the more rows the whole suite shares, and the more each test assumes about them, the more a change one test needs breaks the others. A minimal fixture, each test loading only the rows it asserts on, keeps the tests independent.

```console runnable
$ CPORT=6440 python3 ff.py minimal
load only the rows the test needs:
  a focused fixture of 1 author and 1 book supports the assertion:
    the book under test is 'Under test'
  a shared fixture asserted by count breaks when someone adds a row:
    count(*) == 1 now, but a new shared row silently makes it 2
assert on the rows you made, not on a global count a neighbour can move
```

The focused fixture is one author and one book, built for this test, and the test asserts on that book by the handle it was given. Contrast a test that asserts `count(*) from books == 1` against a shared fixture: it reads a global fact, and the moment another test adds a book to the shared set the count is two and the assertion fails, though nothing it was testing changed. Assert on the rows you made and hold a reference to, not on a count or a "first row" that a neighbouring test can move out from under you.

## Deterministic fixtures

A test that asserts on a specific id needs that id to be the same every run. A `serial` or identity column does not promise that: it hands out the next number in a sequence, and which number a row gets depends on how many rows were inserted before it, within the run and across the sequence's history.

```console runnable
$ CPORT=6440 python3 ff.py deterministic
an id a test asserts on must not drift with insertion order:
  serial id of the first author inserted: 1
  after one throwaway insert, the same fixture author gets id: 2
  an explicit id in the fixture is pinned, whatever ran before: 7
fix the ids your assertions depend on; let serial fill the ones they do not
```

The first author inserted into a fresh `serial` table got id 1. But after a single throwaway insert the next author, the one the fixture cares about, got id 2: the value moved because something ran before it. An explicit id in the fixture does not move; the author given id 7 has id 7 regardless of what was inserted first. The rule that falls out is to pin the ids your assertions depend on by setting them in the fixture, and let `serial` fill the ids nothing asserts on. A test that reads back "the author with id 7" then means the row the fixture named, not whichever row the sequence happened to land on.

## The rule

A test needs known data as much as it needs a known schema, and the two are built the same way: the shared base, the reference rows every test assumes, goes into the template once and is copied with it, while the rows a single test is about are built on top by a factory. A factory defaults every column so a test names only what it checks, owns the foreign keys so a test never assembles a dependency by hand, and runs through the real schema so a migration that outdates it breaks it loudly in one findable place. Keep each test's own fixture minimal, so tests do not couple through shared rows, and pin the ids the assertions read, so a test checks the row it meant.

```console runnable
$ CPORT=6440 python3 ff.py rule
give each test the known rows it reads: a fixture, not an empty table
seed shared fixtures into the template; build the rest with factories
a factory defaults every column and takes overrides, and owns the foreign keys
run fixtures through the real schema so a migration breaks them loudly
keep each test's fixture minimal and its ids deterministic
```

The next lesson takes the other route to a clean slate between tests: instead of dropping and recreating the database, it wraps each test in a transaction and rolls it back, and names the cases where that trick does not work.

```quiz
id: q-ff-why-data
question: "The previous lesson already gives each run a fresh database with the right schema. Why is that not enough for a read test?"
options:
  - text: "A fresh database is empty, and a read test checks the code by reading rows back, so it needs known rows loaded before it can assert on anything."
    correct: true
    explain: "A known schema is half a starting point; the other half is known data. With no rows loaded, a query returns nothing and there is nothing to assert on."
  - text: "A fresh database has no schema until the first test inserts rows."
    why: "The schema is already there, built from the migrations into the template; what is missing is data, not schema."
  - text: "A read test does not use a database at all."
    why: "A read test reads from the database to check what the code wrote; it very much uses one, which is why it needs rows."
  - text: "The template cannot be queried until it is copied."
    why: "The copy is an ordinary database and can be queried; the point is that, copied or not, an empty database has no rows to read."
```

```quiz
id: q-ff-fixture
question: "What is a test fixture?"
options:
  - text: "A fixed, known set of rows loaded before a test, chosen so the test has definite data to assert on."
    correct: true
    explain: "The fixture is the known data a test starts from: load Ada and her books, and the test knows exactly what a query should return."
  - text: "A function that runs after a test to delete its rows."
    why: "Cleanup is a separate concern; a fixture is the data loaded before the test, not teardown after it."
  - text: "A copy of the production database used for testing."
    why: "A fixture is a small, deliberate set of rows, not a copy of production; tests assert on data they chose, not on whatever production holds."
  - text: "The assertion a test makes about its result."
    why: "The assertion checks the result; the fixture is the input data loaded so there is a result to check."
```

```quiz
id: q-ff-seed-template
question: "Why seed a fixture that every test wants into the template rather than loading it before each test?"
options:
  - text: "Seeding it once into the template means every copied database already has it, instead of re-running the same inserts for every test."
    correct: true
    explain: "A shared base fixture is the same per-run cost the template avoided for the schema; load it once into the template and the copy inherits it block for block."
  - text: "Rows loaded before a test are rolled back when the test ends, so they would not persist."
    why: "Nothing here rolls them back; the reason to seed is to avoid paying the load cost once per test, not because the inserts would vanish."
  - text: "A test cannot run its own inserts, only the template can."
    why: "A test can and does load its own rows; the shared base simply belongs in the template so it is not reloaded every time."
  - text: "The template is the only database a test can read from."
    why: "Each test reads from its own copy, not the template; the template holds the shared fixture so the copies start with it."
```

```quiz
id: q-ff-factory-defaults
question: "What does a factory give a test that a hand-written INSERT does not?"
options:
  - text: "It fills every column with a valid default and lets the test override only the fields it cares about, so the test names nothing it does not check."
    correct: true
    explain: "author() returns a complete valid row from defaults; author(name='Grace', country='US') overrides two fields. The test spells only what matters."
  - text: "It makes the insert run faster inside the database."
    why: "The insert is the same work; the factory is about what the test has to spell, not about database speed."
  - text: "It bypasses the table's constraints so any row can be inserted."
    why: "A factory produces a valid row that satisfies the constraints; it does not bypass them, and relying on the real constraints is the point of the next idea."
  - text: "It stores the rows outside the database so they survive a drop."
    why: "The rows go into the ordinary tables; the factory just builds them conveniently, it does not store them elsewhere."
```

```quiz
id: q-ff-factory-fk
question: "A raw insert of a book with author_id 99 fails with `23503`. How does the factory's book() avoid this?"
options:
  - text: "It creates an author first and points the new book at it, so the not-null foreign key always references a row that exists."
    correct: true
    explain: "23503 is a ForeignKeyViolation: author 99 does not exist. The factory owns the dependency, making the author (or taking one the caller passes) before the book."
  - text: "It disables the foreign key constraint while inserting."
    why: "The constraint stays on; the factory satisfies it by creating the parent row, not by turning the check off."
  - text: "It inserts the book with a null author_id."
    why: "author_id is not-null, so a null would fail too; the factory supplies a real author."
  - text: "It retries the insert until an author with that id happens to exist."
    why: "Nothing creates author 99 by retrying; the factory deterministically makes the author it will reference."
```

```quiz
id: q-ff-override
question: "A test about old versus new books builds two rows with the factory, overriding only `year`. Why is that better than two full INSERTs?"
options:
  - text: "The two rows differ only in the dimension under test, so the fixture reads as exactly what the test checks, with no distracting columns."
    correct: true
    explain: "Title and author are defaulted away; the only difference between the rows is year, which is what the test is about. The fixture states the test's intent."
  - text: "Full INSERTs would violate the table's constraints."
    why: "A full INSERT can be perfectly valid; the issue is readability and noise, not that spelling every column breaks a constraint."
  - text: "The factory inserts the rows in a single statement, which the test requires."
    why: "Whether it is one statement or two is irrelevant; the benefit is that the rows differ only in the field under test."
  - text: "Overriding year makes the test run against production data."
    why: "The rows are test fixtures built by the factory; overriding a field does not pull in production data."
```

```quiz
id: q-ff-honest
question: "A migration adds a required `isbn` column, and an old fixture insert fails with `23502`. Why is that failure the good outcome?"
options:
  - text: "The fixture runs through the real schema, so a schema change that outdates it breaks it loudly and points at the one place to fix."
    correct: true
    explain: "23502 is a NotNullViolation: the old insert cannot load a book with no isbn. Fixing the factory once makes every test correct, instead of silently loading rows the schema would never hold."
  - text: "The failure means the migration was wrong and should be rolled back."
    why: "The migration is fine; the fixture is stale. The loud failure tells you to update the fixture, not to undo the schema change."
  - text: "It proves the fixture should be a canned dump loaded past the constraints."
    why: "A dump loaded past the constraints is exactly what hides the problem; running through the real constraints is what makes the staleness visible."
  - text: "The test should catch the exception and continue."
    why: "Swallowing the error leaves the fixture broken; the right response is to update the factory so the row is valid again."
```

```quiz
id: q-ff-minimal
question: "Why prefer a minimal per-test fixture over a large shared one, and why is `count(*) == 1` a fragile assertion?"
options:
  - text: "A big shared fixture couples tests to each other, and a global count breaks the moment another test adds a row, though nothing it tested changed."
    correct: true
    explain: "Minimal fixtures keep tests independent. Asserting on a count reads a global fact a neighbour can move; assert on the specific rows you built and hold a handle to."
  - text: "A large fixture is slower to load, which is the only real cost."
    why: "Load time is minor; the real cost is coupling, tests breaking because of rows they do not care about."
  - text: "count(*) is not a valid SQL expression in a test."
    why: "count(*) is perfectly valid; the problem is that it reads a shared total that other tests can change."
  - text: "Minimal fixtures are required because the template holds no rows."
    why: "The template can hold shared rows; minimal per-test fixtures are a choice to avoid coupling, not a limit of the template."
```

```quiz
id: q-ff-deterministic
question: "A test asserts on a specific id. Why pin that id in the fixture rather than rely on a `serial` column?"
options:
  - text: "A serial hands out the next sequence value, which depends on how many rows were inserted before, so the id a fixture row gets can drift between runs."
    correct: true
    explain: "The first author got id 1, but after one throwaway insert the same fixture author got id 2. An explicit id (7) is pinned whatever ran before; let serial fill ids nothing asserts on."
  - text: "A serial column cannot be used in a test database at all."
    why: "serial works fine; the issue is only that an assertion on its value is order-dependent, so pin the ids you assert on."
  - text: "Explicit ids make inserts faster than serial."
    why: "Speed is not the point; determinism is. An explicit id is stable regardless of insertion order."
  - text: "serial values are random, so they cannot be predicted."
    why: "serial is sequential, not random; the drift comes from how many rows preceded the insert, not from randomness."
```

A fresh database has the right schema but no rows, and a read test, which checks the code by reading rows back, needs known data as much as it needs a known schema. The rows a test loads before it runs are its fixture: a fixed, chosen set, so the test has something definite to assert on. A fixture that every test wants, the shared reference rows, belongs in the template from the previous lesson: seed it once alongside the schema and every copied database inherits it block for block, with no per-run inserts. What a single test is actually about, the rows specific to its assertion, it builds for itself on top of that shared base.

It builds them with a factory: a small function that inserts a row with a valid default for every column and lets the caller override only the fields that matter, so a test asks for an author or a book and gets a complete, valid one without naming a column it does not care about. The factory owns the dependencies, too: a `books` row needs a not-null author, and a raw insert naming an author that is not there fails with `23503`, a `ForeignKeyViolation`, so the factory creates the author first and points the book at it. Defaults and overrides together make the fixture read as the test's intent, two books that differ only in the `year` under test because `year` is the only field either call overrode.

Three habits keep fixtures trustworthy. Keep them honest by running them through the real tables and constraints, so a migration that adds a required column makes a stale insert fail loudly with `23502`, a `NotNullViolation`, pointing at the one place to fix, the factory, rather than silently loading rows the schema would never hold. Keep them minimal, each test loading only the rows it asserts on, because a big shared fixture couples tests and a `count(*) == 1` assertion breaks the moment a neighbour adds a row; assert on the rows you built and hold a handle to. And keep them deterministic, pinning the ids an assertion reads, because a `serial` hands out the next sequence value and so drifts with insertion order while an explicit id stays put, whatever ran before.

## Practical tasks

```task
id: ff-t1
title: "Fixtures: the known rows a test reads"
folder: /home/learner/lab/ff-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/ff-t1
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6441
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/ff-t1'
  fsync = off
  cluster_name = 'ffl-1'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6441 -U learner app
  cp /var/tmp/ff.py $W/ff.py
  echo "setup done"
goal: |
  A cluster is running on port 6441 with a database `app`, logging every statement, and `ff.py` is already written and reads the port from `CPORT`. The schema is `authors` and `books`, the schema a migration would leave. Show why an empty database is not enough, what a fixture is, how a shared fixture is seeded into the template, and why a per-test fixture stays minimal.
  empty.txt: a read of a freshly migrated schema returning no rows, nothing for a read test to assert on.
  fixture.txt: a fixed set of rows loaded before the test, read back exactly as loaded.
  seed.txt: a shared fixture seeded into the template once, so a copy inherits it with no per-run load.
  minimal.txt: a focused per-test fixture against a fragile shared-count assertion.
hints:
  - 'Set CPORT to 6441 so ff.py reaches this task cluster, not the lesson one.'
  - 'The subcommands are empty for empty.txt, fixture for fixture.txt, seed for seed.txt, minimal for minimal.txt.'
  - 'A read test needs known rows; an empty table gives it nothing to assert on.'
  - 'A shared base fixture belongs in the template, loaded once and copied block for block.'
  - 'Assert on the rows you built and hold a handle to, not on a global count a neighbour can move.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/ff-t1
  W=/home/learner/lab/ff-t1
  export CPORT=6441
  echo "=== an empty database has no rows to assert on" > $W/empty.txt
  python3 ff.py empty >> $W/empty.txt
  echo "=== a fixture is a fixed set of known rows" > $W/fixture.txt
  python3 ff.py fixture >> $W/fixture.txt
  echo "=== seed the shared fixture into the template" > $W/seed.txt
  python3 ff.py seed >> $W/seed.txt
  echo "=== keep each test's fixture minimal" > $W/minimal.txt
  python3 ff.py minimal >> $W/minimal.txt
  cd $W
  for F in empty.txt fixture.txt seed.txt minimal.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' empty.txt fixture.txt seed.txt minimal.txt
  ls -1 empty.txt fixture.txt seed.txt minimal.txt
checks:
  - name: "an empty database has no rows to assert on"
    run: cd /home/learner/lab/ff-t1 && test -s empty.txt && cat empty.txt
    expect: |
      === an empty database has no rows to assert on
      a read test checks what the code did by reading rows back:
        select count(*) from books, on a freshly migrated schema -> 0
      with no rows loaded, a read test has nothing to assert on
  - name: "a fixture is a fixed set of known rows"
    run: cd /home/learner/lab/ff-t1 && test -s fixture.txt && cat fixture.txt
    expect: |
      === a fixture is a fixed set of known rows
      a fixture is a fixed set of rows loaded before the test:
        loaded 2 authors and 3 books
        the test reads them back: [('A', 1980), ('B', 1985), ('C', 1990)]
      known rows in, known rows to assert on
  - name: "seed the shared fixture into the template"
    run: cd /home/learner/lab/ff-t1 && test -s seed.txt && cat seed.txt
    expect: |
      === seed the shared fixture into the template
      seed the shared fixture into the template, once:
        the template holds the fixture, so every copy inherits it
        a fresh copy already has 3 books, with no per-run load
  - name: "keep each test's fixture minimal"
    run: cd /home/learner/lab/ff-t1 && test -s minimal.txt && cat minimal.txt
    expect: |
      === keep each test's fixture minimal
      load only the rows the test needs:
        a focused fixture of 1 author and 1 book supports the assertion:
          the book under test is 'Under test'
        a shared fixture asserted by count breaks when someone adds a row:
          count(*) == 1 now, but a new shared row silently makes it 2
      assert on the rows you made, not on a global count a neighbour can move
```

```task
id: ff-t2
title: "Factories: build rows from defaults"
folder: /home/learner/lab/ff-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/ff-t2
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6442
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/ff-t2'
  fsync = off
  cluster_name = 'ffl-2'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6442 -U learner app
  cp /var/tmp/ff.py $W/ff.py
  echo "setup done"
goal: |
  A cluster is running on port 6442 with a database `app`, logging every statement, and `ff.py` reads the port from `CPORT`. Show the factory: a row built from valid defaults with only the tested fields overridden, the factory owning the not-null foreign key, and the factory scaling to the bulk a test needs.
  factory.txt: a factory building a complete valid row from defaults, overriding only named fields.
  fkey.txt: a raw insert failing `23503` for a missing author, the factory creating the author first.
  override.txt: two rows differing only in the field under test, the rest defaulted.
  bulk.txt: a factory loop building the volume a pagination test needs.
hints:
  - 'Set CPORT to 6442 so ff.py reaches this task cluster.'
  - 'The subcommands are factory for factory.txt, fkey for fkey.txt, override for override.txt, bulk for bulk.txt.'
  - 'A factory defaults every column and lets the caller override only what the test cares about.'
  - '23503 is a ForeignKeyViolation: a book needs an author, and the factory creates one first.'
  - 'Overriding only the field under test makes the two rows read as exactly what the test checks.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/ff-t2
  W=/home/learner/lab/ff-t2
  export CPORT=6442
  echo "=== a factory builds a valid row from defaults" > $W/factory.txt
  python3 ff.py factory >> $W/factory.txt
  echo "=== the factory owns the not-null foreign key" > $W/fkey.txt
  python3 ff.py fkey >> $W/fkey.txt
  echo "=== override only the field under test" > $W/override.txt
  python3 ff.py override >> $W/override.txt
  echo "=== a factory scales to the volume a test needs" > $W/bulk.txt
  python3 ff.py bulk >> $W/bulk.txt
  cd $W
  for F in factory.txt fkey.txt override.txt bulk.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' factory.txt fkey.txt override.txt bulk.txt
  ls -1 factory.txt fkey.txt override.txt bulk.txt
checks:
  - name: "a factory builds a valid row from defaults"
    run: cd /home/learner/lab/ff-t2 && test -s factory.txt && cat factory.txt
    expect: |
      === a factory builds a valid row from defaults
      a factory builds a row from sensible defaults:
        author() with no arguments -> (1, 'Author1', 'NZ')
        author(name='Grace', country='US') overrides the defaults -> (2, 'Grace', 'US')
      the test spells only the fields it cares about; the factory fills the rest
  - name: "the factory owns the not-null foreign key"
    run: cd /home/learner/lab/ff-t2 && test -s fkey.txt && cat fkey.txt
    expect: |
      === the factory owns the not-null foreign key
      a book needs an author (a not-null foreign key):
        a raw insert with a missing author -> 23503 ForeignKeyViolation
        the factory creates the author first, then the book -> ('Made', 'Author1')
      the factory owns the dependency, so the test never wires it up by hand
  - name: "override only the field under test"
    run: cd /home/learner/lab/ff-t2 && test -s override.txt && cat override.txt
    expect: |
      === override only the field under test
      override only the field under test, default the rest:
        book(year=1980) -> (1, 'Book1', 1980)
        book(year=2020) -> (2, 'Book2', 2020)
      the two rows differ only in year, so the test reads as what it checks
  - name: "a factory scales to the volume a test needs"
    run: cd /home/learner/lab/ff-t2 && test -s bulk.txt && cat bulk.txt
    expect: |
      === a factory scales to the volume a test needs
      a factory makes the volume a test needs, cheaply:
        a loop built 25 books for one author
        a pagination test reads the first page: 10 of 25
      factories scale from one row to the bulk a test needs without new SQL
```

```task
id: ff-t3
title: "Honest, minimal, deterministic"
folder: /home/learner/lab/ff-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/ff-t3
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6443
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/ff-t3'
  fsync = off
  cluster_name = 'ffl-3'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6443 -U learner app
  cp /var/tmp/ff.py $W/ff.py
  echo "setup done"
goal: |
  A cluster is running on port 6443 with a database `app`, logging every statement, and `ff.py` reads the port from `CPORT`. Show the habits that keep fixtures trustworthy: honest against a schema change, isolated per run, deterministic in the ids a test reads, and the rule that ties them together.
  honest.txt: a migration adding a required column, a stale insert failing `23502`, the factory fixed once.
  deterministic.txt: a serial id drifting with insertion order against an explicit id pinned in the fixture.
  isolated.txt: two runs copying one seeded fixture, each mutating its own copy without colliding.
  rule.txt: the rule, fixtures and factories for known data a test can trust.
hints:
  - 'Set CPORT to 6443 so ff.py reaches this task cluster.'
  - 'The subcommands are honest for honest.txt, deterministic for deterministic.txt, isolated for isolated.txt, rule for rule.txt.'
  - '22502 is wrong; 23502 is a NotNullViolation: a required column added by a migration breaks a stale insert.'
  - 'A serial id depends on how many rows were inserted before it; an explicit id does not drift.'
  - 'Each run copies the seeded fixture into its own database, so one run''s mutation is invisible to the other.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/ff-t3
  W=/home/learner/lab/ff-t3
  export CPORT=6443
  echo "=== a schema change breaks a stale fixture loudly" > $W/honest.txt
  python3 ff.py honest >> $W/honest.txt
  echo "=== pin the ids an assertion reads" > $W/deterministic.txt
  python3 ff.py deterministic >> $W/deterministic.txt
  echo "=== each run mutates its own copy of the fixture" > $W/isolated.txt
  python3 ff.py isolated >> $W/isolated.txt
  echo "=== fixtures and factories for data a test can trust" > $W/rule.txt
  python3 ff.py rule >> $W/rule.txt
  cd $W
  for F in honest.txt deterministic.txt isolated.txt rule.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' honest.txt deterministic.txt isolated.txt rule.txt
  ls -1 honest.txt deterministic.txt isolated.txt rule.txt
checks:
  - name: "a schema change breaks a stale fixture loudly"
    run: cd /home/learner/lab/ff-t3 && test -s honest.txt && cat honest.txt
    expect: |
      === a schema change breaks a stale fixture loudly
      a migration adds a required column; a stale fixture does not set it:
        the old insert, missing isbn -> 23502 NotNullViolation
        the factory, updated in one place to supply isbn -> isbn = 111
      fixtures run through the real schema, so a schema change breaks them loudly
  - name: "pin the ids an assertion reads"
    run: cd /home/learner/lab/ff-t3 && test -s deterministic.txt && cat deterministic.txt
    expect: |
      === pin the ids an assertion reads
      an id a test asserts on must not drift with insertion order:
        serial id of the first author inserted: 1
        after one throwaway insert, the same fixture author gets id: 2
        an explicit id in the fixture is pinned, whatever ran before: 7
      fix the ids your assertions depend on; let serial fill the ones they do not
  - name: "each run mutates its own copy of the fixture"
    run: cd /home/learner/lab/ff-t3 && test -s isolated.txt && cat isolated.txt
    expect: |
      === each run mutates its own copy of the fixture
      two runs copy the same seeded fixture from one template:
        run A deletes a fixture row: A has 1 authors
        run B is untouched: B still has 2 authors
      each run mutates its own copy of the fixture; the runs never collide
  - name: "fixtures and factories for data a test can trust"
    run: cd /home/learner/lab/ff-t3 && test -s rule.txt && cat rule.txt
    expect: |
      === fixtures and factories for data a test can trust
      give each test the known rows it reads: a fixture, not an empty table
      seed shared fixtures into the template; build the rest with factories
      a factory defaults every column and takes overrides, and owns the foreign keys
      run fixtures through the real schema so a migration breaks them loudly
      keep each test's fixture minimal and its ids deterministic
```
