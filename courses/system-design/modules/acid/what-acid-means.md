---
id: what-acid-means
title: "What ACID means"
summary: "ACID is four letters doing very different jobs, and one of them is only there to make the word pronounceable. Atomicity, isolation and durability are real guarantees a database implements and you can test. Consistency is not: it is a property of your application's data that the database can help enforce but cannot define, and the letter was added in 1983 so the acronym would spell something. This lesson pins down each letter against a running Postgres, shows that the C is the application's job by watching the same nonsense write fail with a constraint and succeed without one, and names isolation as the hard one the rest of Part 6 is about."
minutes: 28
objectives:
  - "Define atomicity as all-or-nothing and separate it from the idea of concurrency"
  - "Explain why the C in ACID is an application property the database only partly enforces, not a guarantee it provides"
  - "Define isolation and durability, and name isolation as the genuinely hard letter"
  - "Show on a running database that a write is consistent only against the rules you declared"
  - "Capture the aborted-transaction and constraint behaviour as evidence and assert the invariants"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Transactions (Chapter 7)"
    url: https://dataintensive.net/
  - title: "Haerder & Reuter, Principles of Transaction-Oriented Database Recovery (1983)"
    url: https://dl.acm.org/doi/10.1145/289.291
resources:
  - title: "PostgreSQL: transactions tutorial"
    url: https://www.postgresql.org/docs/17/tutorial-transactions.html
    kind: reference
  - title: "PostgreSQL: CHECK constraints"
    url: https://www.postgresql.org/docs/17/ddl-constraints.html
    kind: reference
---

Everyone who has touched a database knows the word ACID, and almost everyone uses it as a single
quality a database either has or lacks, the way a car has airbags. It is not one quality. It is four
letters standing for four different ideas, implemented by different mechanisms, at different costs,
and one of the four is not a database guarantee at all. The word is useful shorthand and a genuine
source of confusion, and the point of this lesson is to take it apart so that when someone says a
system is ACID you know which of four promises they are actually making, and which of those promises
the database cannot keep on its own.

The letters were assembled by Theo Haerder and Andreas Reuter in 1983, who were looking for a crisp
way to describe the fault-tolerance guarantees a transaction should provide. The honest history,
which DDIA repeats and which Joe Hellerstein has told more than once, is that **A**, **I** and **D**
were the substance and **C** was added so the initials would spell a word. That is not a cheap shot
at the letter; it is the single most useful thing to know about ACID, because the C is the one people
reach for when they mean "my data will be correct," and that is exactly the promise no database can
make for you.

```mermaid The four letters, and who owns each
flowchart TB
  subgraph DB["The database provides"]
    A["Atomicity<br/>all-or-nothing on abort or crash"]
    I["Isolation<br/>concurrent txns do not corrupt each other"]
    D["Durability<br/>a committed write is not lost"]
  end
  subgraph APP["You provide"]
    C["Consistency<br/>the data obeys YOUR invariants"]
  end
  C -. "the DB only enforces the<br/>rules you declared (constraints),<br/>and the logic inside each txn" .-> A
```

## A is atomicity, and it is not about concurrency

Atomicity says a transaction is **all or nothing**. Either every write it made takes effect, or none
of them do. There is no state in which half of a transaction happened. If a transaction cannot
finish -- because a statement errored, because you asked it to roll back, because the server crashed
in the middle -- the database throws away whatever partial writes it had made and leaves the data as
if the transaction had never started.

The word "atomic" is overloaded in computing, and it is worth clearing up the collision right away,
because the other meaning is about concurrency and this one is not. In multi-threaded code, an atomic
operation is one that other threads cannot see halfway through. That is a statement about *isolation*
from concurrent observers. ACID atomicity is a different thing: it is about what happens when a
transaction is **aborted**, not about what concurrent transactions can see. DDIA makes the point that
"abortability" would have been a less confusing name. Atomicity is the guarantee that a failed
transaction leaves no footprints, so that you can safely retry it from the top without worrying that
it got half-done the first time. That property -- a failed write made no change at all -- is what
lets error handling in a transactional system be simple: catch the error, retry the whole thing.

## C is consistency, and it is yours, not the database's

Here is the letter that hides the hard truth. Consistency, in the ACID sense, means that a
transaction takes the database from one *valid* state to another valid state, where "valid" is
defined by the invariants of your application: credits equal debits, an account balance never goes
negative, every order line points at a real order. The trouble is in the word *valid*. The database
has no idea what your application considers valid. It does not know that a negative balance is wrong,
or that an order must have a customer, unless you *tell* it, and the only ways you can tell it are
constraints -- `NOT NULL`, `CHECK`, foreign keys, uniqueness -- plus the correctness of the logic you
write inside each transaction.

So consistency is a property of your data that the database can *help* you maintain, through the
subset of your invariants you managed to express as constraints, and that otherwise rests entirely on
you writing transactions that preserve the rules. Atomicity, isolation and durability are things the
database does. Consistency is a thing *you* do, with the database as an assistant that enforces only
what you declared. This is why DDIA says the C does not really belong in the list: it is a property of
the application sitting on top of the database, not a property of the database itself. Keep the letter
if you like the word; just never mistake it for a guarantee the storage engine hands you for free.

## I is isolation, and it is the hard one

Isolation is about concurrency. When many transactions run at the same time, isolation governs what
each one is allowed to see of the others' in-flight, uncommitted work. The textbook ideal is
**serializability**: the system behaves as if the transactions had run one after another in some
order, even though it actually interleaved them for throughput. If you could always have perfect
serializable isolation at no cost, half of this part of the course would not exist.

But serializability is expensive, and so every real database offers a ladder of **weaker** isolation
levels that run faster by allowing certain anomalies -- a transaction reading a value another has not
committed yet, two transactions both overwriting the same row and one update vanishing, a query
returning a row the first time and not the second. Each weaker level is a named bargain: give up this
specific guarantee, go this much faster. The entire rest of Part 6 -- the anomalies, snapshot
isolation, two-phase locking, serializable isolation -- is the unpacking of this one letter. When a
vendor says "ACID," the I is the letter where the fine print lives, because "we have isolation" is
true at `READ COMMITTED` and true at `SERIALIZABLE` and those are very different promises. The isolation
question is the subject of the third lesson in this module, and the engine of everything after it.

## D is durability, and it is never perfect

Durability says that once a transaction has committed, its writes will not be lost, even if the
database crashes the instant after. On a single node this means the write reached non-volatile storage
-- in practice, the commit's write-ahead-log record was fsynced to disk before `COMMIT` returned, a
mechanism you built and crashed in the storage part of this course. In a replicated system it means
the write reached enough other nodes to survive the loss of any one of them. Durability is the letter
the storage and replication parts spend most of their effort on.

The honest footnote is that perfect durability does not exist. Disks fail, including the one holding
your log; all your replicas can be in a data centre that loses power together; a firmware bug can
corrupt an fsynced page. Durability is always durability *against a specified set of faults* -- a
single disk, a single node, a single rack -- never an absolute. The next lesson pins durability down by
committing a row, pulling the power on the server, and showing the row is still there; this lesson's
job is only to place the letter correctly next to the other three.

## Watch the C belong to you

Talk is cheap, so run it. Start a database and build an accounts table whose only rule is one you
declare: a balance may not go negative. That `CHECK` is the whole of this table's idea of a valid
state.

```console runnable
$ docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine
41b752fd394c72f3bb9fcb5a2d8cd336624d927d5079a3b5ff2182fa61e4d16a
$ wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
$ docker exec -u postgres pg psql -q -c "CREATE TABLE accounts (id int PRIMARY KEY, balance int NOT NULL CHECK (balance >= 0))"
$ docker exec -u postgres pg psql -q -c "INSERT INTO accounts VALUES (1, 1000), (2, 1000)"
```

Now a transfer of 100 from account 1 to account 2, as one transaction. Both updates take effect, the
sum is preserved, the invariant holds -- this is a consistent transition, and it is consistent because
the logic you wrote preserves the rule, not because the database knew the rule:

```console runnable
$ docker exec -i -u postgres pg psql -q <<'SQL'
BEGIN;
UPDATE accounts SET balance = balance - 100 WHERE id = 1;
UPDATE accounts SET balance = balance + 100 WHERE id = 2;
COMMIT;
SQL
$ docker exec -u postgres pg psql -tAc "SELECT id, balance FROM accounts ORDER BY id"
1|900
2|1100
```

Now a transfer that would overdraw account 1 -- debit 2000 from a balance of 900. The debit is the
first statement and it violates the `CHECK`. Watch atomicity and your declared invariant work
together: the statement errors, the transaction is aborted, and the debit that was about to happen is
thrown away. No half-transfer:

```console runnable
$ docker exec -i -u postgres pg psql -q <<'SQL'
BEGIN;
UPDATE accounts SET balance = balance - 2000 WHERE id = 1;
UPDATE accounts SET balance = balance + 2000 WHERE id = 2;
COMMIT;
SQL
ERROR:  new row for relation "accounts" violates check constraint "accounts_balance_check"
DETAIL:  Failing row contains (1, -1100).
ERROR:  current transaction is aborted, commands ignored until end of transaction block
$ docker exec -u postgres pg psql -tAc "SELECT id, balance FROM accounts ORDER BY id"
1|900
2|1100
```

The balances are unchanged: 900 and 1100. The database refused the overdraw because *you* told it
900 minus 2000 is invalid, by writing the `CHECK`. Take that rule away and the database stops caring,
because it never had an opinion about overdrafts of its own:

```console runnable
$ docker exec -u postgres pg psql -q -c "ALTER TABLE accounts DROP CONSTRAINT accounts_balance_check"
$ docker exec -u postgres pg psql -q -c "UPDATE accounts SET balance = balance - 2000 WHERE id = 1"
$ docker exec -u postgres pg psql -tAc "SELECT id, balance FROM accounts ORDER BY id"
1|-1100
2|1100
```

Account 1 now holds -1100, a state your application would call corrupt, and the database wrote it
without complaint. Nothing about the storage engine changed between the refusal and the acceptance.
The only thing that changed is whether the rule existed, and the rule was yours. That is the C: not a
promise the database makes, but a promise you make and ask the database to help you keep. Everything
it cannot express as a constraint -- that a shipment matches an invoice, that a booking does not
double-sell a seat -- rests on the transactions you write being correct, which is why the isolation
letter matters so much: a correct transaction can still produce an invalid state if a concurrent one
interferes with it, and that is the subject this module builds toward.

```console runnable
$ docker rm -f pg
pg
```

## Putting the word back together

ACID is a good word as long as you hold all four letters at arm's length. Atomicity: a transaction is
all-or-nothing, so a failure leaves no trace and a retry is safe. Consistency: your data obeys your
invariants, which the database enforces only to the extent you declared them as constraints, and
otherwise trusts your transaction logic to preserve. Isolation: concurrent transactions are kept from
corrupting each other, to a degree that is a tunable bargain rather than a single promise. Durability:
a committed write survives a specified set of faults, never all conceivable ones. Three of those are
jobs the database does and you can test; one is a job you do with the database's help. The next lesson
takes atomicity and durability to the bench and crashes a server to prove them; the one after frames
isolation as the real question of the whole part.

```task
id: acid-c-is-yours
title: "Atomicity holds the line; the rule is yours"
goal: |
  The setup has started PostgreSQL in a container named `pg` and built `accounts (id int primary key,
  balance int not null check (balance >= 0))` with two rows, id 1 and id 2, each holding 1000.
  `/tmp/evidence.jsonl` is truncated.

  Show that an aborted transaction leaves no half-change, and that the database only calls a state
  invalid because you declared the rule.

  1. Run one transaction that transfers 100 from account 1 to account 2 and commits. Read the two
     balances afterward and capture `cap transfer acct1=<v> acct2=<v>`.
  2. Run one transaction that tries to debit 2000 from account 1 (a statement that violates the
     CHECK) and then credit account 2, and commits. It will abort on the first statement. Read the
     two balances again and capture `cap verdict no_half_change=<true|false>`, true when account 1 is
     still 900 and account 2 is still 1100 -- that is, neither statement of the aborted transaction
     left a trace.
  3. Drop the CHECK constraint `accounts_balance_check`, run the same 2000 debit on account 1 as a
     plain statement, read account 1, and capture `cap verdict without_rule_negative=<true|false>`,
     true when account 1 is now negative.

  The pair of verdicts is the whole point: with the rule the overdraw is refused and atomicity keeps
  the books balanced; without the rule the database writes the corrupt state without complaint,
  because the notion of a valid balance was never the database's, it was yours.
hints:
  - "A multi-statement transaction is one `docker exec -u postgres pg psql` call fed a heredoc with BEGIN, the UPDATEs and COMMIT; the CHECK violation aborts it and the COMMIT then rolls back."
  - "Read a single balance with `docker exec -u postgres pg psql -tAc \"SELECT balance FROM accounts WHERE id = 1\"`."
  - "Turn a number into a verdict with awk: `awk -v a=\"$A\" -v b=\"$B\" 'BEGIN{print (a==900 && b==1100)?\"true\":\"false\"}'`."
  - "Drop the rule with `ALTER TABLE accounts DROP CONSTRAINT accounts_balance_check` before the final debit."
setup: |
  docker rm -f pg >/dev/null 2>&1 || true
  docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine >/dev/null
  wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
  docker exec -u postgres pg psql -q -c "CREATE TABLE accounts (id int PRIMARY KEY, balance int NOT NULL CHECK (balance >= 0))"
  docker exec -u postgres pg psql -q -c "INSERT INTO accounts VALUES (1, 1000), (2, 1000)"
  : > /tmp/evidence.jsonl
checks:
  - name: "the committed transfer moved 100 from account 1 to account 2"
    run: assert-evidence transfer --where acct1=900 >/dev/null 2>&1 && assert-evidence transfer --where acct2=1100 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the aborted overdraw left no half-change"
    run: assert-evidence verdict --where no_half_change=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "without the declared rule the database accepted the corrupt state"
    run: assert-evidence verdict --where without_rule_negative=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "account 1 is actually negative after the rule was dropped"
    run: docker exec -u postgres pg psql -tAc "SELECT balance < 0 FROM accounts WHERE id = 1"
    expect: "t"
    within: 20
solution: |
  bal() { docker exec -u postgres pg psql -tAc "SELECT balance FROM accounts WHERE id = $1"; }
  docker exec -i -u postgres pg psql -q <<'SQL'
  BEGIN;
  UPDATE accounts SET balance = balance - 100 WHERE id = 1;
  UPDATE accounts SET balance = balance + 100 WHERE id = 2;
  COMMIT;
  SQL
  cap transfer acct1="$(bal 1)" acct2="$(bal 2)"
  docker exec -i -u postgres pg psql -q <<'SQL'
  BEGIN;
  UPDATE accounts SET balance = balance - 2000 WHERE id = 1;
  UPDATE accounts SET balance = balance + 2000 WHERE id = 2;
  COMMIT;
  SQL
  A=$(bal 1); B=$(bal 2)
  nh=$(awk -v a="$A" -v b="$B" 'BEGIN{print (a==900 && b==1100)?"true":"false"}')
  cap verdict no_half_change="$nh"
  docker exec -u postgres pg psql -q -c "ALTER TABLE accounts DROP CONSTRAINT accounts_balance_check"
  docker exec -u postgres pg psql -q -c "UPDATE accounts SET balance = balance - 2000 WHERE id = 1"
  N=$(bal 1)
  neg=$(awk -v n="$N" 'BEGIN{print (n<0)?"true":"false"}')
  cap verdict without_rule_negative="$neg"
```

```quiz
id: acid-c-owner
question: "In the ACID sense, who is responsible for consistency, and what does the database actually contribute to it?"
options:
  - text: "The application owns consistency; the database contributes only the invariants you declared as constraints and the guarantee that your transaction logic runs atomically and in isolation"
    correct: true
  - text: "The database owns consistency; it automatically rejects any write that would make the data incorrect"
    correct: false
  - text: "Consistency is shared equally and automatic, so neither side has to do anything special"
    correct: false
  - text: "Consistency is purely a durability concern, satisfied as soon as the write reaches disk"
    correct: false
explain: "The database has no built-in notion of what your application considers valid -- it does not know a balance may not go negative or an order needs a customer. It enforces exactly the rules you expressed as constraints, and otherwise trusts that the logic inside each transaction preserves your invariants. That is why DDIA says the C does not really belong with the others: atomicity, isolation and durability are mechanisms the database implements, while consistency is a property of the application's data that the database merely helps maintain. You proved it by watching the same overdraw fail with a CHECK and succeed once the CHECK was gone."
```

```quiz
id: acid-atomicity-meaning
question: "ACID atomicity is sometimes said to be badly named, and that abortability would be clearer. Why?"
options:
  - text: "Atomicity is about what happens when a transaction is aborted -- a failed transaction leaves no partial writes, so a retry is safe -- not about hiding a transaction's progress from concurrent observers, which is isolation"
    correct: true
  - text: "Atomicity actually means the smallest possible transaction, and abortability would convey that it cannot be subdivided"
    correct: false
  - text: "Atomicity means writes are instantaneous, and abortability would stress that they never take time"
    correct: false
  - text: "There is no difference; the two words mean exactly the same thing in every context"
    correct: false
explain: "The word atomic is overloaded. In concurrent programming it means an operation other threads cannot observe midway through, which is a statement about isolation. ACID atomicity is a different idea: if a transaction cannot complete, the database discards whatever partial writes it made and leaves the data as though the transaction never ran. That all-or-nothing-on-failure property is what makes retrying a failed transaction safe, and abortability captures it without the collision with the concurrency meaning."
```

```quiz
id: acid-hard-letter
question: "Which letter of ACID carries the most consequential fine print when a vendor claims to be ACID, and why?"
options:
  - text: "Isolation, because real databases offer a ladder of weaker levels that trade specific anomalies for speed, so having isolation at READ COMMITTED and at SERIALIZABLE are very different promises"
    correct: true
  - text: "Durability, because the exact disk hardware changes the guarantee entirely"
    correct: false
  - text: "Atomicity, because most databases implement it incorrectly"
    correct: false
  - text: "Consistency, because it is the only letter the database fully controls"
    correct: false
explain: "Serializable isolation -- behaving as if transactions ran one at a time -- is expensive, so every real database offers weaker levels that run faster by permitting named anomalies such as dirty reads, lost updates and write skew. A claim of isolation is therefore underspecified until you know the level: the same word covers a weak bargain and a strong guarantee. That is why the rest of Part 6 is essentially an expansion of the I, and why the isolation question is the one this module builds toward."
```

```mistakes
- mistake: "Treating ACID as a single on/off property a database either has or does not"
  fix: "It is four separate guarantees with different mechanisms and costs, and one of them is not a database guarantee at all. When someone says ACID, ask which letters they mean and, for isolation, at which level -- the answer changes what you are actually promised."
- mistake: "Expecting the database to keep your data correct because it is ACID"
  fix: "The database enforces only the invariants you declared as constraints and runs your transactions atomically and in isolation. Correctness beyond your constraints -- that a transfer balances, that a booking does not double-sell -- rests on the logic you write. Consistency is your job with the database as an assistant."
- mistake: "Reading ACID atomicity as a concurrency guarantee"
  fix: "Atomicity is about aborts, not concurrent visibility. It guarantees a failed transaction leaves no partial writes, which is what makes retries safe. What concurrent transactions can see of each other is isolation, a different letter with its own tunable levels."
- mistake: "Assuming durability is absolute once a commit returns"
  fix: "Durability is always against a specified set of faults -- a single disk, a single node, a rack. Disks fail, replicas share a power domain, firmware corrupts pages. Know which faults your durability survives rather than treating a returned COMMIT as a promise against all possible loss."
```
