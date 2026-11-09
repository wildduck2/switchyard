---
id: postgres-in-a-pipeline
title: "Postgres in a pipeline"
objective: "Run a workflow that starts Postgres in a container, migrates it and runs the tests against it."
objectives:
  - "Run the repository's workflow on this machine with act, and read the step-by-step log it prints."
  - "Write the GitHub-native service-container form, and see why a self-hosted runner ignores it and leaves the test with no database to reach."
  - "Start Postgres yourself in a step on a port you chose, wait until it accepts connections, migrate it, run the tests against it, and tear it down whether the job passed or failed."
---

## The lab, and what a pipeline has to build for itself

The earlier lessons in this module all began with a Postgres that was already running: a cluster in `~/td`, a database called `app`, a server on a port you knew. A pipeline has none of that. It begins on a bare runner: a fresh machine that has just checked out your code and has nothing else of yours on it. The database the tests need does not exist yet. So the job has to build one from nothing on every push -- bring a server up, load the schema into it, run the tests against it, and take it down again -- and it has to do that without a human watching.

The lab is a small repository in `/home/learner/lab/pipe`. It is the thing a pipeline tests: a schema, a test, and a workflow that is meant to tie them together.

```console
$ cd /home/learner/lab/pipe && ls -R
.:
sql  test_books.py  .github

./sql:
schema.sql

./.github/workflows:
ci.yml  ci-services.yml
```

The schema is two tables with a foreign key and a handful of seed rows -- small enough to read, large enough to have something to count.

```sql
create table author (id int primary key, name text not null);
create table book (id int primary key, author_id int not null references author(id), title text not null);
insert into author values (1, 'Ada'), (2, 'Grace');
insert into book values (1, 1, 'Notes'), (2, 1, 'Engine'), (3, 2, 'Compiler'), (4, 2, 'Bug');
```

The test is the kind you already know how to write: it connects to the database the pipeline gives it, reads back what the schema should hold, and asserts on it. It takes its connection details from the standard `PG*` environment variables, so the same test runs against any database the workflow points it at.

```python
import os, psycopg
dsn = (f"host={os.environ['PGHOST']} port={os.environ['PGPORT']} "
       f"user={os.environ['PGUSER']} password={os.environ['PGPASSWORD']} dbname={os.environ['PGDATABASE']}")
with psycopg.connect(dsn, connect_timeout=5, autocommit=True) as c:
    authors = c.execute("select count(*) from author").fetchone()[0]
    books = c.execute("select count(*) from book").fetchone()[0]
    orphans = c.execute(
        "select count(*) from book b left join author a on a.id=b.author_id where a.id is null"
    ).fetchone()[0]
    assert authors == 2, f"authors: want 2 got {authors}"
    assert books == 4, f"books: want 4 got {books}"
    assert orphans == 0, f"orphan books: want 0 got {orphans}"
    print(f"ok: {authors} authors, {books} books, {orphans} orphans")
```

The missing piece is the workflow: the file that starts a database, migrates it and runs that test on every push. This lesson is about getting that one piece right, and about the two ways it quietly goes wrong.

We run the workflow with `act`. The course machine cannot reach GitHub, but `act` reads a real GitHub Actions workflow file and runs its jobs here, on this node, the same way a self-hosted runner would. Everything you see below is what a runner does with the file, minus the trip to GitHub.

## The GitHub-native way: a service container

GitHub Actions has a built-in way to hand a job a database: the `services:` block. You name an image, and the runner starts it as a side-car container for the life of the job, maps its port onto the job's `localhost`, and -- with the health options -- holds the steps back until the container reports healthy. On GitHub's own hosted runners it is the least-code way to get a Postgres, and it is what most tutorials show.

```yaml
name: ci
on: push
jobs:
  test:
    runs-on: ubuntu-latest
    services:
      postgres:
        image: postgres:18-alpine
        env:
          POSTGRES_PASSWORD: secret
        ports:
          - 5441:5432
        options: >-
          --health-cmd "pg_isready -U postgres"
          --health-interval 2s
          --health-retries 15
    env:
      PGHOST: 127.0.0.1
      PGPORT: "5441"
      PGUSER: postgres
      PGPASSWORD: secret
      PGDATABASE: postgres
      PAGER: cat
    steps:
      - uses: actions/checkout@v7
      - name: Migrate
        run: psql -v ON_ERROR_STOP=1 -w -f sql/schema.sql
      - name: Test
        run: python3 test_books.py
```

Read it as GitHub would: start `postgres:18-alpine`, wait until `pg_isready` inside it passes, publish it on port 5441, then check out the code, migrate, and test against `127.0.0.1:5441`. On a hosted runner that is a working pipeline. The question is what happens on a runner that is not GitHub's.

## The trap: a self-hosted runner ignores services

Run the service-container workflow here and watch it fail.

```console
$ act push -W .github/workflows/ci-services.yml
[ci/test] Run Set up job
[ci/test]   Success - Set up job
[ci/test] Run Main actions/checkout@v7
[ci/test]   Success - Main actions/checkout@v7
[ci/test] Run Main Migrate
[ci/test]   | psql: error: connection to server at "127.0.0.1", port 5441 failed: Connection refused
[ci/test]   | 	Is the server running on that host and accepting TCP/IP connections?
[ci/test]   Failure - Main Migrate
[ci/test] exit status 2
[ci/test] Job failed
```

The checkout succeeded. The very first step that needs the database could not reach it: nothing is listening on 5441. The `services:` block was accepted -- it is valid YAML, `actionlint` has nothing to say about it -- and then silently did nothing.

The reason is where `services:` lives. It is not part of the workflow language that runs your steps; it is a feature of the agent on GitHub's hosted runners that starts side-car containers before your job. A self-hosted runner does not have that agent, and neither does `act`, which runs each job on this machine the way a self-hosted runner would. Both read the `services:` block, both ignore it, and no container is started. There is no error until a step tries to connect, because nothing earlier knows the database was supposed to be there. The workflow that is correct on a hosted runner is a workflow that cannot find its database anywhere else.

## The false pass: a stray Postgres on the port

Failing is the good outcome. The dangerous one is passing for the wrong reason.

A workflow that leans on `services:` often points the tests at port 5432, the Postgres default, because that is where the service container is published in most examples. But 5432 is also where a Postgres already running on the machine listens -- and a self-hosted runner, unlike a fresh hosted one, is a machine that may already have a Postgres on it. This node does: the course's own cluster.

```console
$ pg_isready -h 127.0.0.1 -p 5432
127.0.0.1:5432 - accepting connections
```

So on a self-hosted runner where `services:` is ignored, a workflow aimed at 5432 does not get a connection refused. It connects -- to whatever database already owns that port. The migration runs against it, the tests run against it, and the job goes green or red for reasons that have nothing to do with the database your workflow thought it started. A test suite that passes against the wrong database is worse than one that fails, because nobody looks twice at a green run. The rule that falls out of this is simple: depend on a database you started yourself, on a port you chose, not on one that something else might already own.

## The portable way: start Postgres yourself

The way that runs the same everywhere is to stop treating the database as something the runner provides and start it yourself, as an ordinary step. Every runner has `docker` and `psql`; a step that uses only those does not care whether it is hosted, self-hosted or `act`.

```yaml
name: ci
on: push
jobs:
  test:
    runs-on: ubuntu-latest
    env:
      PGHOST: 127.0.0.1
      PGPORT: "55432"
      PGUSER: postgres
      PGPASSWORD: secret
      PGDATABASE: postgres
      PAGER: cat
    steps:
      - uses: actions/checkout@v7
      - name: Start Postgres
        run: |
          docker run -d --name ci-pg -e POSTGRES_PASSWORD=$PGPASSWORD -p $PGPORT:5432 postgres:18-alpine
          for i in $(seq 1 30); do pg_isready -h $PGHOST -p $PGPORT -q && break; sleep 1; done
      - name: Migrate
        run: psql -v ON_ERROR_STOP=1 -w -f sql/schema.sql
      - name: Test
        run: python3 test_books.py
      - name: Stop Postgres
        if: always()
        run: docker rm -f ci-pg
```

Nothing here is GitHub-specific. `Start Postgres` runs the image as a detached container, maps container port 5432 onto host port 55432, then loops on `pg_isready` until the server answers. `Migrate` and `Test` connect to `127.0.0.1:55432` through the `PG*` variables. `Stop Postgres` removes the container, and its `if: always()` means it runs whether the job passed or failed. Run it:

```console
$ act push -W .github/workflows/ci.yml
[ci/test] Run Set up job
[ci/test]   Success - Set up job
[ci/test] Run Main actions/checkout@v7
[ci/test]   Success - Main actions/checkout@v7
[ci/test] Run Main Start Postgres
[ci/test]   | 1cde804442c7a7384a53263b0bcc85bcb2c541cf1de9687c10275436b5b3a9be
[ci/test]   Success - Main Start Postgres
[ci/test] Run Main Migrate
[ci/test]   | CREATE TABLE
[ci/test]   | CREATE TABLE
[ci/test]   | INSERT 0 2
[ci/test]   | INSERT 0 4
[ci/test]   Success - Main Migrate
[ci/test] Run Main Test
[ci/test]   | ok: 2 authors, 4 books, 0 orphans
[ci/test]   Success - Main Test
[ci/test] Run Main Stop Postgres
[ci/test]   | ci-pg
[ci/test]   Success - Main Stop Postgres
[ci/test] Job succeeded
```

Every step ran. The container id came back from `docker run`; the migration printed its `CREATE TABLE` and `INSERT 0 2` / `INSERT 0 4`; the test connected and printed its one honest line; and `Stop Postgres` echoed the name of the container it removed. One fresh database, built from nothing, used once, and gone -- which is exactly what a test database should be.

## Running is not accepting connections

The loop in `Start Postgres` is the part that is easy to leave out and expensive to leave out. `docker run -d` returns the instant the container is *created*, not when Postgres inside it is ready. The server still has to initialise its data directory and open its socket, which takes a second or two the first time. If `Migrate` ran the moment `docker run` returned, it would race the server, and sometimes -- not every time -- lose that race and fail with the same `connection refused` you saw from the service-container workflow. A test that fails once in ten runs for no reason you changed is the worst kind of CI failure, because it trains people to re-run the job instead of reading it.

The `pg_isready` loop removes the race. It asks the server, up to thirty times with a second between tries, whether it is accepting connections, and goes on only once it is. It is the same idea the `services:` health check encoded with `--health-cmd "pg_isready"`; starting the database yourself means you write the wait yourself. "The container is up" and "the database accepts connections" are two different moments, and every step after the start depends on the second one.

The port is chosen for the same kind of care. The workflow maps the container's 5432 onto host port 55432, not 5432, precisely so that it cannot collide with a Postgres that is already listening on the default -- the stray-server trap from two sections ago, avoided by never reaching for the port something else is likely to hold.

## The pipeline earns its keep: catching a bad change

A pipeline that always passes is testing nothing. The point of running the tests against a real, migrated database on every push is that a change which breaks the data does not merge. Suppose a migration goes in that seeds one book too few, then the pipeline runs again:

```console
$ act push -W .github/workflows/ci.yml
[ci/test]   Success - Main Start Postgres
[ci/test] Run Main Migrate
[ci/test]   | CREATE TABLE
[ci/test]   | CREATE TABLE
[ci/test]   | INSERT 0 2
[ci/test]   | INSERT 0 3
[ci/test]   Success - Main Migrate
[ci/test] Run Main Test
[ci/test]   |     assert books == 4, f"books: want 4 got {books}"
[ci/test]   | AssertionError: books: want 4 got 3
[ci/test]   Failure - Main Test
[ci/test] Run Main Stop Postgres
[ci/test]   Success - Main Stop Postgres
[ci/test] Job failed
```

The migration still succeeded -- `INSERT 0 3` where the good run showed `INSERT 0 4` -- so the schema is not broken, only the data is wrong, and only the test can tell. It did: `want 4 got 3`, the step fails, the job fails, and the push is rejected. Notice what still happened after the failure: `Stop Postgres` ran anyway, because `if: always()` does not care how the job is going, and the container was removed. A pipeline that cleaned up only on success would leave a dead Postgres container behind on every failed run, and on a self-hosted runner those pile up until the next run collides with them. Clean up on the way out whatever the outcome.

## The rule

On every push, in the pipeline, build the database the tests need and do not assume the runner will: start a Postgres you control, on a port you chose, in a step that uses only `docker`; wait on `pg_isready` until it accepts connections, because running is not ready; migrate it; run the tests against it through the `PG*` variables; and tear it down in a step with `if: always()`, so a failed job still leaves the machine clean. Prefer that self-start form to `services:` unless you know the runner starts service containers, because a self-hosted runner silently ignores the block -- and never point the tests at a port something else might already own, because a suite that passes against the wrong database is the one failure nobody catches.

```quiz
id: q-pp-bare-runner
question: "A pipeline job starts on a hosted runner. What is true about the database its tests need?"
options:
  - text: "Nothing of yours is on the machine yet, so the job has to bring a database up, load the schema and tear it down itself, on every run."
    correct: true
    explain: "A runner is a fresh machine with your checked-out code and nothing else; the test database does not exist until the job creates it."
  - text: "The runner keeps the database from the previous run, so the job can reuse it."
    why: "Each run starts clean; there is no database carried over, which is the whole reason the job must build one."
  - text: "A database is always available on localhost:5432 by default on every runner."
    why: "Nothing guarantees a Postgres on 5432; assuming one is exactly the trap this lesson warns against."
  - text: "The tests run against the production database over the network."
    why: "CI tests run against a throwaway database built for the run, never production."
```

```quiz
id: q-pp-services-meaning
question: "What does a `services: postgres` block with a health check do on a GitHub-hosted runner?"
options:
  - text: "The runner starts the image as a side-car container for the job, maps its port onto the job's localhost, and holds the steps until the health check passes."
    correct: true
    explain: "On hosted runners the service feature starts containers before the job and gates the steps on their health; it is the least-code way to get a database there."
  - text: "It installs Postgres as a package on the runner and starts it as a system service."
    why: "A service block runs a container image; it does not apt-install anything on the runner."
  - text: "It is documentation only and has no effect at run time."
    why: "On a hosted runner it genuinely starts a container; the problem is only on runners that lack the feature."
  - text: "It runs the Postgres image as one of the job's steps, in order with the others."
    why: "The service container runs alongside the job for its whole life, not as a step in the step list."
```

```quiz
id: q-pp-services-ignored
question: "You run the service-container workflow with act (which behaves like a self-hosted runner) and the first psql step fails with `connection refused` on the service port. Why?"
options:
  - text: "The `services:` feature belongs to GitHub's hosted-runner agent; a self-hosted runner and act ignore the block, so no container is started and nothing listens on that port."
    correct: true
    explain: "Services are started by the hosted agent, not by the workflow language; without that agent the block is read and silently skipped."
  - text: "act does not support Postgres images."
    why: "act runs any image fine; it simply never starts the service container the block declares."
  - text: "The health check syntax is wrong, so the container was killed."
    why: "The container is never started at all on a self-hosted runner; the health options are moot."
  - text: "The port mapping needs sudo, which act lacks."
    why: "There is no container to map a port for; the block was ignored, not blocked on permissions."
```

```quiz
id: q-pp-false-pass
question: "On a self-hosted runner that ignores `services:`, a workflow points its tests at port 5432 and the machine already runs a Postgres there. What happens, and why is it the worst outcome?"
options:
  - text: "The tests connect to whatever database already owns 5432 and run against it, so the job goes green or red for reasons unrelated to the database the workflow meant to start -- a pass against the wrong database that nobody rechecks."
    correct: true
    explain: "A silent wrong-database connection is more dangerous than a failure, because a green run is trusted and never looked at again."
  - text: "The job fails with connection refused, exactly as on an unused port."
    why: "Something is listening on 5432, so the connection succeeds; that is the danger, not a refusal."
  - text: "Docker refuses to map 5432 because it is in use, so the job errors clearly."
    why: "The service container is never started on this runner, so nothing tries to bind 5432; the test just connects to the existing server."
  - text: "The two Postgres servers merge their data automatically."
    why: "Connecting to an existing server does not merge anything; the tests simply run against the wrong database."
```

```quiz
id: q-pp-self-start
question: "Why does starting Postgres yourself with a `docker run` step run the same on a hosted runner, a self-hosted runner and act?"
options:
  - text: "The step depends only on `docker` and `psql`, which every runner has, instead of on the hosted-runner-only `services:` feature."
    correct: true
    explain: "Using only tools present on every runner makes the workflow portable; the database comes up the same way regardless of who runs the job."
  - text: "docker run is a GitHub Action that GitHub ships to every runner."
    why: "docker is an ordinary command on the runner, not an action GitHub injects; that is exactly why it is portable."
  - text: "act rewrites services blocks into docker run commands behind the scenes."
    why: "act does not translate services into anything; you write the docker run step yourself, which is why it works."
  - text: "Self-hosted runners enable services automatically when a docker run step is present."
    why: "The docker run step replaces services; it does not switch the ignored feature back on."
```

```quiz
id: q-pp-isready-loop
question: "The `Start Postgres` step runs `docker run -d` and then loops on `pg_isready` before moving on. What breaks if you drop the loop?"
options:
  - text: "docker run returns when the container is created, not when Postgres accepts connections, so the next step can race the server and fail intermittently with connection refused."
    correct: true
    explain: "There is a gap between the container existing and the server opening its socket; without a readiness wait, a step that connects in that gap fails some of the time."
  - text: "Nothing; docker run blocks until Postgres is fully ready."
    why: "The -d flag detaches and returns immediately; the server is not ready yet when it does."
  - text: "The container never starts without the loop."
    why: "The container starts fine; the loop only waits for the server inside it to accept connections."
  - text: "psql would hang forever waiting for the server."
    why: "Without the wait, psql does not hang -- it fails fast with connection refused when the server is not up yet."
```

```quiz
id: q-pp-chosen-port
question: "The self-start workflow maps the container's 5432 onto host port 55432 rather than 5432. Why pick a non-default host port?"
options:
  - text: "So the pipeline's database cannot collide with a Postgres already listening on the default 5432 -- the stray-server trap, avoided by never reaching for the port something else is likely to hold."
    correct: true
    explain: "Choosing an unlikely port keeps the tests pointed at the database you started, not one that happens to already own the default port."
  - text: "Postgres cannot bind 5432 inside a container."
    why: "Postgres uses 5432 inside the container fine; the choice is about the host-side port the test connects to."
  - text: "55432 is required by act."
    why: "act imposes no particular port; any free host port works, and the point is only to avoid the busy default."
  - text: "Higher port numbers are faster."
    why: "Port number has nothing to do with speed; the reason is collision avoidance."
```

```quiz
id: q-pp-always-cleanup
question: "The `Stop Postgres` step is marked `if: always()`. What does that buy you, and what goes wrong without it?"
options:
  - text: "The cleanup runs whether the job passed or failed, so a failed run still removes its container; without it, cleanup is skipped after a failure and dead containers pile up on a self-hosted runner."
    correct: true
    explain: "By default a step is skipped once an earlier step failed; if: always() overrides that so teardown happens on every outcome."
  - text: "It makes the step run before the others, always first."
    why: "if: always() controls whether a step runs given earlier failures, not its position in the order."
  - text: "It retries the step until it succeeds."
    why: "There is no retry; always() only means the step is not skipped after a failure."
  - text: "It forces the whole job to report success."
    why: "The job still fails if a test failed; always() only ensures the cleanup step itself runs."
```

```quiz
id: q-pp-catches-regression
question: "A change seeds one book too few. The migration step prints `INSERT 0 3` and succeeds, but the job fails. What caught the problem, and what happened to the container?"
options:
  - text: "The test did: it asserted four books and got three, so the Test step failed and the job failed -- and because Stop Postgres is if: always(), the container was still removed."
    correct: true
    explain: "The schema was valid, so migrate succeeded; only the data was wrong, which only the test asserting on counts can catch, and the always() teardown still ran."
  - text: "The migration step failed, because inserting three rows is a schema error."
    why: "Inserting fewer rows is valid SQL; the migration succeeds, and the wrong count surfaces only in the test."
  - text: "Nothing caught it; the job passed because the migration succeeded."
    why: "The test asserts the exact counts, so three-where-four-is-expected fails the job; a passing migration is not a passing suite."
  - text: "The job failed, so the container was left behind for debugging."
    why: "if: always() removed the container regardless of the failure; cleanup does not depend on the outcome."
```

## Practical tasks

```task
id: pp-t1
title: "Start Postgres in the pipeline and migrate it"
folder: /home/learner/lab/pp-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/pp-t1
  docker rm -f pp1 >/dev/null 2>&1 || true
  rm -rf $W; mkdir -p $W/sql $W/.github/workflows; cd $W
  git init -q; git config user.email a@b.c; git config user.name lab
  cat > sql/schema.sql <<'SQL'
  create table author (id int primary key, name text not null);
  create table book (id int primary key, author_id int not null references author(id), title text not null);
  insert into author values (1, 'Ada'), (2, 'Grace');
  insert into book values (1, 1, 'Notes'), (2, 1, 'Engine'), (3, 2, 'Compiler'), (4, 2, 'Bug');
  SQL
  cat > test_books.py <<'PY'
  import os, psycopg
  dsn = (f"host={os.environ['PGHOST']} port={os.environ['PGPORT']} "
         f"user={os.environ['PGUSER']} password={os.environ['PGPASSWORD']} dbname={os.environ['PGDATABASE']}")
  with psycopg.connect(dsn, connect_timeout=5, autocommit=True) as c:
      authors = c.execute("select count(*) from author").fetchone()[0]
      books = c.execute("select count(*) from book").fetchone()[0]
      orphans = c.execute(
          "select count(*) from book b left join author a on a.id=b.author_id where a.id is null"
      ).fetchone()[0]
      assert authors == 2, f"authors: want 2 got {authors}"
      assert books == 4, f"books: want 4 got {books}"
      assert orphans == 0, f"orphan books: want 0 got {orphans}"
      print(f"ok: {authors} authors, {books} books, {orphans} orphans")
  PY
  cat > .github/workflows/ci.yml <<'YML'
  name: ci
  on: push
  jobs:
    test:
      runs-on: ubuntu-latest
      env:
        PGHOST: 127.0.0.1
        PGPORT: "55432"
        PGUSER: postgres
        PGPASSWORD: secret
        PGDATABASE: postgres
        PAGER: cat
      steps:
        - uses: actions/checkout@v7
        - name: Start Postgres
          run: |
            docker run -d --name pp1 -e POSTGRES_PASSWORD=$PGPASSWORD -p $PGPORT:5432 postgres:18-alpine
            for i in $(seq 1 30); do pg_isready -h $PGHOST -p $PGPORT -q && break; sleep 1; done
        - name: Migrate
          run: psql -v ON_ERROR_STOP=1 -w -f sql/schema.sql
        - name: Test
          run: python3 test_books.py
        - name: Stop Postgres
          if: always()
          run: docker rm -f pp1
  YML
  docker pull -q postgres:18-alpine >/dev/null 2>&1 || docker pull postgres:18-alpine >/dev/null 2>&1 || true
  git add -A && git commit -qm base >/dev/null 2>&1
  echo "setup done"
goal: |
  The repository in /home/learner/lab/pp-t1 has the schema, the test and a self-start workflow that brings Postgres up on host port 55432 as a container named pp1, waits on pg_isready, migrates, tests, and stops the container with `if: always()`. The postgres:18-alpine image is already pulled. Run the workflow on this machine with act and confirm it built, migrated and cleaned up its database.
  Run `PAGER=cat act push -W .github/workflows/ci.yml > /tmp/t1.log 2>&1 </dev/null; echo $? > /tmp/t1.exit`, then record how many pp1 containers remain in /tmp/t1.left, then remove any leftover pp1 container.
hints:
  - 'Run act from the repository root so it finds .github/workflows and the sql folder.'
  - 'Redirect act stdin from /dev/null and capture its exit on the same line with a semicolon, so the exit belongs to act.'
  - 'Measure the leftover containers with `docker ps -aq --filter name=pp1 | wc -l` before you remove anything.'
  - 'The Stop Postgres step already removes pp1, so a clean run leaves zero behind.'
solution: |
  cd /home/learner/lab/pp-t1
  PAGER=cat act push -W .github/workflows/ci.yml > /tmp/t1.log 2>&1 </dev/null; echo $? > /tmp/t1.exit
  docker ps -aq --filter name=pp1 | wc -l > /tmp/t1.left
  docker rm -f pp1 >/dev/null 2>&1 || true
  echo "ran act, exit $(cat /tmp/t1.exit), containers left $(cat /tmp/t1.left)"
checks:
  - name: "the workflow is valid"
    run: cd /home/learner/lab/pp-t1 && actionlint .github/workflows/ci.yml && echo clean
    expect: clean
  - name: "the pipeline run succeeded"
    run: '[ "$(cat /tmp/t1.exit)" = 0 ] && echo passed'
    expect: passed
  - name: "the migration ran inside the pipeline"
    run: grep -c 'CREATE TABLE' /tmp/t1.log
    match: '[1-9][0-9]*'
  - name: "the database container was torn down"
    run: cat /tmp/t1.left
    expect: "0"
```

```task
id: pp-t2
title: "Run the tests against it, and catch a bad change"
folder: /home/learner/lab/pp-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/pp-t2
  docker rm -f pp2 >/dev/null 2>&1 || true
  rm -rf $W; mkdir -p $W/sql $W/.github/workflows; cd $W
  git init -q; git config user.email a@b.c; git config user.name lab
  cat > sql/schema.sql <<'SQL'
  create table author (id int primary key, name text not null);
  create table book (id int primary key, author_id int not null references author(id), title text not null);
  insert into author values (1, 'Ada'), (2, 'Grace');
  insert into book values (1, 1, 'Notes'), (2, 1, 'Engine'), (3, 2, 'Compiler'), (4, 2, 'Bug');
  SQL
  cat > test_books.py <<'PY'
  import os, psycopg
  dsn = (f"host={os.environ['PGHOST']} port={os.environ['PGPORT']} "
         f"user={os.environ['PGUSER']} password={os.environ['PGPASSWORD']} dbname={os.environ['PGDATABASE']}")
  with psycopg.connect(dsn, connect_timeout=5, autocommit=True) as c:
      authors = c.execute("select count(*) from author").fetchone()[0]
      books = c.execute("select count(*) from book").fetchone()[0]
      orphans = c.execute(
          "select count(*) from book b left join author a on a.id=b.author_id where a.id is null"
      ).fetchone()[0]
      assert authors == 2, f"authors: want 2 got {authors}"
      assert books == 4, f"books: want 4 got {books}"
      assert orphans == 0, f"orphan books: want 0 got {orphans}"
      print(f"ok: {authors} authors, {books} books, {orphans} orphans")
  PY
  cat > .github/workflows/ci.yml <<'YML'
  name: ci
  on: push
  jobs:
    test:
      runs-on: ubuntu-latest
      env:
        PGHOST: 127.0.0.1
        PGPORT: "55433"
        PGUSER: postgres
        PGPASSWORD: secret
        PGDATABASE: postgres
        PAGER: cat
      steps:
        - uses: actions/checkout@v7
        - name: Start Postgres
          run: |
            docker run -d --name pp2 -e POSTGRES_PASSWORD=$PGPASSWORD -p $PGPORT:5432 postgres:18-alpine
            for i in $(seq 1 30); do pg_isready -h $PGHOST -p $PGPORT -q && break; sleep 1; done
        - name: Migrate
          run: psql -v ON_ERROR_STOP=1 -w -f sql/schema.sql
        - name: Test
          run: python3 test_books.py
        - name: Stop Postgres
          if: always()
          run: docker rm -f pp2
  YML
  docker pull -q postgres:18-alpine >/dev/null 2>&1 || docker pull postgres:18-alpine >/dev/null 2>&1 || true
  git add -A && git commit -qm base >/dev/null 2>&1
  echo "setup done"
goal: |
  The repository in /home/learner/lab/pp-t2 has the schema, the test and the self-start workflow (container pp2 on host port 55433). The seed data is good: two authors and four books. Run the pipeline once as it is, then make a bad change -- a migration that seeds one book too few -- and run it again, to watch the test catch the regression and the push be rejected.
  Run the good pipeline capturing to /tmp/t2pass.log and its exit to /tmp/t2pass.exit. Then drop the fourth book from sql/schema.sql (remove the `, (4, 2, 'Bug')` tuple), run again capturing to /tmp/t2fail.log and /tmp/t2fail.exit, then restore the schema from git.
hints:
  - 'Capture each run with act stdin from /dev/null and the exit on the same line, into the paired .log and .exit files.'
  - 'Delete the fourth book by removing its tuple from the single insert line in sql/schema.sql with sed, so the seed drops from four books to three.'
  - 'Remove the pp2 container between the two runs so the second run starts clean.'
  - 'Restore the good schema with `git checkout -- sql/schema.sql` after the failing run.'
solution: |
  cd /home/learner/lab/pp-t2
  PAGER=cat act push -W .github/workflows/ci.yml > /tmp/t2pass.log 2>&1 </dev/null; echo $? > /tmp/t2pass.exit
  docker rm -f pp2 >/dev/null 2>&1 || true
  sed -i "s/, (4, 2, 'Bug')//" sql/schema.sql
  PAGER=cat act push -W .github/workflows/ci.yml > /tmp/t2fail.log 2>&1 </dev/null; echo $? > /tmp/t2fail.exit
  docker rm -f pp2 >/dev/null 2>&1 || true
  git checkout -- sql/schema.sql
  echo "pass exit $(cat /tmp/t2pass.exit), fail exit $(cat /tmp/t2fail.exit)"
checks:
  - name: "the good run passed its tests"
    run: '[ "$(cat /tmp/t2pass.exit)" = 0 ] && echo passed'
    expect: passed
  - name: "the test ran against the migrated database"
    run: "grep -q 'ok: 2 authors, 4 books, 0 orphans' /tmp/t2pass.log && echo tested"
    expect: tested
  - name: "the bad change failed the job"
    run: '[ "$(cat /tmp/t2fail.exit)" != 0 ] && echo failed'
    expect: failed
  - name: "the test caught the wrong row count"
    run: grep -q 'want 4 got 3' /tmp/t2fail.log && echo caught
    expect: caught
```

```task
id: pp-t3
title: "The service-container trap, and cleanup on failure"
folder: /home/learner/lab/pp-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/pp-t3
  docker rm -f pp3 >/dev/null 2>&1 || true
  rm -rf $W; mkdir -p $W/sql $W/.github/workflows; cd $W
  git init -q; git config user.email a@b.c; git config user.name lab
  cat > sql/schema.sql <<'SQL'
  create table author (id int primary key, name text not null);
  create table book (id int primary key, author_id int not null references author(id), title text not null);
  insert into author values (1, 'Ada'), (2, 'Grace');
  insert into book values (1, 1, 'Notes'), (2, 1, 'Engine'), (3, 2, 'Compiler'), (4, 2, 'Bug');
  SQL
  cat > test_books.py <<'PY'
  import os, psycopg
  dsn = (f"host={os.environ['PGHOST']} port={os.environ['PGPORT']} "
         f"user={os.environ['PGUSER']} password={os.environ['PGPASSWORD']} dbname={os.environ['PGDATABASE']}")
  with psycopg.connect(dsn, connect_timeout=5, autocommit=True) as c:
      authors = c.execute("select count(*) from author").fetchone()[0]
      books = c.execute("select count(*) from book").fetchone()[0]
      orphans = c.execute(
          "select count(*) from book b left join author a on a.id=b.author_id where a.id is null"
      ).fetchone()[0]
      assert authors == 2, f"authors: want 2 got {authors}"
      assert books == 4, f"books: want 4 got {books}"
      assert orphans == 0, f"orphan books: want 0 got {orphans}"
      print(f"ok: {authors} authors, {books} books, {orphans} orphans")
  PY
  cat > .github/workflows/ci-services.yml <<'YML'
  name: ci
  on: push
  jobs:
    test:
      runs-on: ubuntu-latest
      services:
        postgres:
          image: postgres:18-alpine
          env:
            POSTGRES_PASSWORD: secret
          ports:
            - 5441:5432
          options: >-
            --health-cmd "pg_isready -U postgres"
            --health-interval 2s
            --health-retries 15
      env:
        PGHOST: 127.0.0.1
        PGPORT: "5441"
        PGUSER: postgres
        PGPASSWORD: secret
        PGDATABASE: postgres
        PAGER: cat
      steps:
        - uses: actions/checkout@v7
        - name: Migrate
          run: psql -v ON_ERROR_STOP=1 -w -f sql/schema.sql
        - name: Test
          run: python3 test_books.py
  YML
  cat > .github/workflows/ci.yml <<'YML'
  name: ci
  on: push
  jobs:
    test:
      runs-on: ubuntu-latest
      env:
        PGHOST: 127.0.0.1
        PGPORT: "55443"
        PGUSER: postgres
        PGPASSWORD: secret
        PGDATABASE: postgres
        PAGER: cat
      steps:
        - uses: actions/checkout@v7
        - name: Start Postgres
          run: |
            docker run -d --name pp3 -e POSTGRES_PASSWORD=$PGPASSWORD -p $PGPORT:5432 postgres:18-alpine
            for i in $(seq 1 30); do pg_isready -h $PGHOST -p $PGPORT -q && break; sleep 1; done
        - name: Migrate
          run: psql -v ON_ERROR_STOP=1 -w -f sql/schema.sql
        - name: Test
          run: python3 test_books.py
        - name: Stop Postgres
          if: always()
          run: docker rm -f pp3
  YML
  docker pull -q postgres:18-alpine >/dev/null 2>&1 || docker pull postgres:18-alpine >/dev/null 2>&1 || true
  git add -A && git commit -qm base >/dev/null 2>&1
  echo "setup done"
goal: |
  The repository in /home/learner/lab/pp-t3 has two workflows: ci-services.yml, which asks for a database through a `services:` block on port 5441, and ci.yml, the self-start form (container pp3 on host port 55443). Show that act, running like a self-hosted runner, ignores the services block and leaves the job with no database; then show that the self-start workflow removes its container even when the job fails.
  Run the services workflow capturing to /tmp/t3svc.log and /tmp/t3svc.exit. Then break the data (drop the fourth book) and run the self-start workflow capturing to /tmp/t3self.log and /tmp/t3self.exit, record how many pp3 containers remain in /tmp/t3self.left, remove any leftover pp3, and restore the schema.
hints:
  - 'Capture each run with act stdin from /dev/null and its exit on the same line.'
  - 'The services run fails at the first psql because nothing started a container on 5441.'
  - 'Break the data with the same sed as the previous task, so the self-start job fails at the Test step.'
  - 'Because Stop Postgres is if: always(), a failing self-start run still removes pp3, so the leftover count is zero.'
solution: |
  cd /home/learner/lab/pp-t3
  PAGER=cat act push -W .github/workflows/ci-services.yml > /tmp/t3svc.log 2>&1 </dev/null; echo $? > /tmp/t3svc.exit
  sed -i "s/, (4, 2, 'Bug')//" sql/schema.sql
  PAGER=cat act push -W .github/workflows/ci.yml > /tmp/t3self.log 2>&1 </dev/null; echo $? > /tmp/t3self.exit
  docker ps -aq --filter name=pp3 | wc -l > /tmp/t3self.left
  docker rm -f pp3 >/dev/null 2>&1 || true
  git checkout -- sql/schema.sql
  echo "services exit $(cat /tmp/t3svc.exit), self exit $(cat /tmp/t3self.exit), left $(cat /tmp/t3self.left)"
checks:
  - name: "the services workflow failed"
    run: '[ "$(cat /tmp/t3svc.exit)" != 0 ] && echo failed'
    expect: failed
  - name: "it failed because no database was there"
    run: grep -qiE 'connection.*refused|Job failed' /tmp/t3svc.log && echo nodb
    expect: nodb
  - name: "the broken self-start job failed too"
    run: '[ "$(cat /tmp/t3self.exit)" != 0 ] && echo failed'
    expect: failed
  - name: "but if-always cleanup removed its container"
    run: cat /tmp/t3self.left
    expect: "0"
```
