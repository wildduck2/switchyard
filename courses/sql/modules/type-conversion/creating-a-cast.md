---
id: creating-a-cast
title: "Creating a cast"
summary: "CREATE CAST for a type of your own: the casts between built-in types that are already there, a function-based cast from an enum to its position named the way function-style casts expect, the three contexts and the drop and create that moves between them, the implicit cast that makes every comparison with a label ambiguous, an I/O conversion cast between two enums in each direction, the cast to a domain that is stored and never used, and the function a cast will not let you drop."
minutes: 25
objectives:
  - Say who may create a cast, and why the casts between built-in types are left alone
  - Create a function-based cast for a type of your own, named so that the function-style call works too
  - Choose explicit, assignment or implicit for a cast, and change it with DROP CAST and CREATE CAST
  - Show how an implicit cast across categories makes ordinary comparisons ambiguous
  - Create I/O conversion casts between two types, one for each direction
  - Explain why a cast to a domain is ignored, and what a cast depends on
  - Compare what SQLite and MySQL let you do instead
sources:
  - title: "PostgreSQL CREATE CAST"
    url: https://www.postgresql.org/docs/18/sql-createcast.html
  - title: "PostgreSQL DROP CAST"
    url: https://www.postgresql.org/docs/18/sql-dropcast.html
  - title: "PostgreSQL type conversion overview"
    url: https://www.postgresql.org/docs/18/typeconv-overview.html
resources:
  - title: "PostgreSQL pg_cast"
    url: https://www.postgresql.org/docs/18/catalog-pg-cast.html
    kind: reference
    note: "The row a CREATE CAST adds, with the context and the method as one-letter codes."
  - title: "SQLite CAST expressions"
    url: https://www.sqlite.org/lang_expr.html#castexpr
    kind: reference
    note: "Why any type name is accepted in a CAST, and how its letters choose one of five affinities."
  - title: "MySQL cast functions"
    url: https://dev.mysql.com/doc/refman/8.4/en/cast-functions.html
    kind: reference
    note: "The fixed list of types a MySQL CAST can produce, with no way to add one."
---

Every cast in this module so far came with the system. `CREATE CAST` adds a row of your own to `pg_cast`: a source type, a target type, the way the conversion is done, and the contexts in which it may run. [[data-types]] found that an enum has no cast to an integer and used `array_position` instead; this lesson writes that cast, and then shows why it should be explicit.

## Three ways, and who may use them

A cast is done in one of three ways, each with its own clause:

- `WITH FUNCTION f(type)`: a function that takes the source type and returns the target type.
- `WITH INOUT`: the source type's output function writes the value as text, and the target type's input function reads it back.
- `WITHOUT FUNCTION`: the two types store values the same way, and the bytes are reused as they are.

To create a cast you must own the source or the target type and have `USAGE` on the other one, and only a superuser may create a cast `WITHOUT FUNCTION`, because a binary cast between types whose bytes mean different things can crash the server. The casts between the built-in types are there already:

```console runnable
$ psql -c "CREATE CAST (bigint AS int4) WITH FUNCTION int4(bigint) AS ASSIGNMENT"
ERROR:  cast from type bigint to type integer already exists
```

That is the example from the documentation, which notes that it is predefined and that the set of casts between built-in types is best not altered. Every resolution rule in this module was tuned against that set. A cast you create is for a type you created.

## A cast for an enum

```console runnable
$ psql -c "CREATE TYPE size AS ENUM ('small', 'medium', 'large')"
CREATE TYPE

$ psql -tAc "SELECT 'large'::size::text, pg_typeof('large'::size::text)"
large|text

$ psql -tAc "SELECT 'large'::size::integer"
ERROR:  cannot cast type size to integer
LINE 1: SELECT 'large'::size::integer
                            ^
```

The cast to text needs nothing: every type converts to and from the string types through its output and input functions, the conversions this module's first lesson found missing from `pg_cast`. A cast to an integer has to be written. The function comes first, and the documentation recommends naming it after the target type, by its name in `pg_type`, which for `integer` is `int4`:

```console runnable
$ psql -c "CREATE FUNCTION int4(s size) RETURNS integer LANGUAGE sql RETURN array_position(enum_range(NULL::size), s)" -c "CREATE CAST (size AS integer) WITH FUNCTION int4(size)"
CREATE FUNCTION
CREATE CAST

$ psql -tAc "SELECT 'large'::size::integer, CAST('small'::size AS integer), int4('medium'::size)"
3|1|2

$ psql -tAc "SELECT castsource::regtype, casttarget::regtype, castfunc::regprocedure, castcontext, castmethod FROM pg_cast WHERE castsource = 'size'::regtype"
size|integer|int4(size)|e|f
```

The name is what makes `int4('medium'::size)` work. A function-style call is a cast in disguise only for an untyped literal, a binary cast or a conversion through text; for everything else it is an ordinary call to a function of that name, and `int4(size)` is now one. Named `size_rank`, the cast would work and `int4(...)` would not. The new row is a function cast, `f`, and explicit, `e`, because no `AS` clause was given.

A cast function may take two more arguments: an `integer` that receives the target's type modifier, or -1 when there is none, and a `boolean` that is true when the cast is explicit. The sizing casts of this module's first lesson are built that way, and they are the only kind of cast allowed from a type to itself:

```console runnable
$ psql -c "CREATE CAST (size AS size) WITH INOUT"
ERROR:  source data type and target data type are the same
```

## Explicit, assignment or implicit

An explicit cast runs for `CAST` and `::`, and nowhere else:

```console runnable
$ psql -q -c "CREATE TABLE ranks (r integer)"

$ psql -c "INSERT INTO ranks VALUES ('large'::size)" -c "SELECT 'large'::size + 1"
ERROR:  column "r" is of type integer but expression is of type size
LINE 1: INSERT INTO ranks VALUES ('large'::size)
                                  ^
HINT:  You will need to rewrite or cast the expression.
ERROR:  operator does not exist: size + integer
LINE 1: SELECT 'large'::size + 1
                             ^
HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.
```

There is no `ALTER CAST`. A cast changes context by being dropped and created again:

```console runnable
$ psql -c "DROP CAST (size AS integer)" -c "CREATE CAST (size AS integer) WITH FUNCTION int4(size) AS ASSIGNMENT" -c "INSERT INTO ranks VALUES ('large'::size)"
DROP CAST
CREATE CAST
INSERT 0 1

$ psql -tAc "SELECT r FROM ranks"
3
```

As an assignment cast it runs on the way into a column, step 2 of the last lesson, and still not inside an expression. `AS IMPLICIT` lets it run everywhere, and every operator and function that takes an integer becomes a candidate for a `size`:

```console runnable
$ psql -c "DROP CAST (size AS integer)" -c "CREATE CAST (size AS integer) WITH FUNCTION int4(size) AS IMPLICIT"
DROP CAST
CREATE CAST

$ psql -tAc "SELECT 'large'::size + 1, 'large'::size > 2, 'large'::size = 3"
4|t|t

$ psql -tAc "SELECT 'large'::size = 'large'"
ERROR:  operator is not unique: size = unknown
LINE 1: SELECT 'large'::size = 'large'
                             ^
HINT:  Could not choose a best candidate operator. You might need to add explicit type casts.

$ psql -tAc "SELECT 'large'::size = 'large'::size"
ERROR:  operator is not unique: size = size
LINE 1: SELECT 'large'::size = 'large'::size
                             ^
HINT:  Could not choose a best candidate operator. You might need to add explicit type casts.
```

Arithmetic works now, and so does comparing a size with a number, which is the kind of query that used to be a mistake and is now silently accepted. Worse, the most ordinary queries on an enum broke. For `size = unknown` the only candidate before was the enum comparison `anyenum = anyenum`. Now every `=` that takes an `integer` on the left joins it, through the implicit cast. None matches exactly, an enum has no preferred type, and the literal cannot settle it, because the candidates disagree on its category. The last step assumes the literal is a `size` as well, and two candidates still take two sizes: `anyenum = anyenum` and `integer = integer`. That is also why two sizes can no longer be compared at all. There is no operator written for `size` itself, only for `anyenum`, so nothing matches exactly, and the same two candidates are left. Every `WHERE s = 'large'` fails, and so does every join on a `size` column.

The documentation's rule of thumb is the one the built-in casts follow: implicit only for conversions that lose nothing between types of one category, such as `smallint` to `integer`; assignment for lossy ones in one category, such as `double precision` to `integer`; explicit for anything that crosses categories, such as `text` to `integer`. An enum to an integer crosses from `E` to `N`, so it goes back to explicit:

```console runnable
$ psql -c "DROP CAST (size AS integer)" -c "CREATE CAST (size AS integer) WITH FUNCTION int4(size)"
DROP CAST
CREATE CAST

$ psql -tAc "SELECT 'large'::size = 'large', 'large'::size > 'medium', 'large'::size::integer"
t|t|3
```

## Through text, both ways

Two enums with labels in common can convert through text, with no function to write. Reusing the bytes is not an option:

```console runnable
$ psql -c "CREATE TYPE tshirt AS ENUM ('small', 'medium', 'large', 'xlarge')"
CREATE TYPE

$ psql -tAc "SELECT 'large'::size::tshirt"
ERROR:  cannot cast type size to tshirt
LINE 1: SELECT 'large'::size::tshirt
                            ^

$ psql -c "CREATE CAST (size AS tshirt) WITHOUT FUNCTION"
ERROR:  enum data types are not binary-compatible

$ psql -c "CREATE CAST (size AS tshirt) WITH INOUT AS ASSIGNMENT" -c "CREATE CAST (tshirt AS size) WITH INOUT"
CREATE CAST
CREATE CAST

$ psql -tAc "SELECT 'large'::size::tshirt, 'medium'::tshirt::size"
large|medium

$ psql -tAc "SELECT 'xlarge'::tshirt::size"
ERROR:  invalid input value for enum size: "xlarge"
```

The learner role is a superuser, so `WITHOUT FUNCTION` gets past its first check and stops at the next: an enum value is stored as the number of its label's row in `pg_enum`, which means nothing to another enum. `WITH INOUT` writes `large` out as text and reads it back as a `tshirt`. A cast goes one way, so converting both ways takes two. Every `size` label is a `tshirt` label, so that direction loses nothing and can be an assignment cast. The way back fails for `xlarge`, when the input function of `size` reads it, so it stays explicit, and a query has to ask for it.

```console runnable
$ psql -tAc "SELECT castsource::regtype, casttarget::regtype, castcontext, castmethod FROM pg_cast WHERE castsource IN ('size'::regtype, 'tshirt'::regtype) ORDER BY castsource::regtype::text, casttarget::regtype::text"
size|integer|e|f
size|tshirt|a|i
tshirt|size|e|i
```

`i` in the last column is the I/O conversion method.

## A domain is not a type for casts

```console runnable
$ psql -c "CREATE DOMAIN rank AS integer CHECK (VALUE > 0)" -c "CREATE CAST (tshirt AS rank) WITH INOUT"
CREATE DOMAIN
WARNING:  cast will be ignored because the target data type is a domain
CREATE CAST

$ psql -tAc "SELECT 'large'::size::rank"
3

$ psql -tAc "SELECT 'large'::tshirt::rank"
ERROR:  cannot cast type tshirt to rank
LINE 1: SELECT 'large'::tshirt::rank
                              ^
```

The cast was stored and is never used. A conversion to a domain is the conversion to its base type, followed by the domain's checks: a `size` reaches `rank` through its cast to `integer`, and a `tshirt` has no cast to `integer`, whatever `pg_cast` says about `rank`.

A cast depends on its function and on its two types, and holds on to them:

```console runnable
$ psql -c "DROP FUNCTION int4(size)"
ERROR:  cannot drop function int4(size) because other objects depend on it
DETAIL:  cast from size to integer depends on function int4(size)
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

`DROP CAST` first, or `CASCADE` on the function or on either type, removes it.

## The other two engines

```console runnable
$ sqlite3 ":memory:" "SELECT CAST('3.5' AS size), typeof(CAST('3.5' AS size)), CAST('3.5' AS point), CAST('3.5' AS floating point), typeof(CAST(3.5 AS varchar));"
3.5|real|3|3|text
```

SQLite has no types to create and no `CREATE CAST`, and it accepts any name in a `CAST`. The name only picks one of the five affinities, by its letters: a name containing `INT` means integer, one containing `CHAR`, `CLOB` or `TEXT` means text, and so on, with numeric for a name that matches nothing. `size` is numeric and keeps 3.5. `point` and `floating point` both contain `INT`, so they are integers, and 3.5 becomes 3. `varchar` contains `CHAR`, so it is text.

```console runnable
$ mysql learner -N -B -e "DROP TABLE IF EXISTS sz; CREATE TABLE sz (s ENUM('small', 'medium', 'large')); INSERT INTO sz VALUES ('large'); SELECT s = 3, s + 0, s > 2, s > 'medium' FROM sz"
1	3	1	0

$ mysql learner -N -B -e "SELECT CAST('large' AS size)"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'size)' at line 1
```

MySQL's `CAST` has a fixed list of target types, and there is no statement to add one. Its `ENUM` behaves as if the implicit cast this lesson removed were built in: among numbers a value is its position, so `s = 3` and `s > 2` are true and `s + 0` is 3. Compared with a string it is its label, so `s > 'medium'` compares `large` and `medium` as text and is false, where PostgreSQL's enum order says true.

```quiz
id: cast-builtin
question: Why does CREATE CAST (bigint AS int4) WITH FUNCTION int4(bigint) AS ASSIGNMENT fail?
options:
  - text: The cast from bigint to integer is already in pg_cast
    correct: true
  - Only a superuser may create casts
  - int4(bigint) does not exist
  - A cast between number types must be implicit
explain: The casts between built-in types are predefined, and the resolution rules depend on them as they are; a new cast is for a type of your own.
```

```quiz
id: cast-function-name
question: A cast from size to integer is created WITH FUNCTION size_rank(size). Which of these fails?
options:
  - text: int4('large'::size), because a function-style call is only a cast for literals, binary casts and conversions through text
    correct: true
  - "'large'::size::integer"
  - CAST('large'::size AS integer)
  - "'large'::size::int4"
explain: Naming the function int4, after the target type, is what makes the function-style call work.
```

```quiz
id: cast-implicit-breaks
question: After CREATE CAST (size AS integer) ... AS IMPLICIT, why does 'large'::size = 'large' fail?
options:
  - text: integer = integer joins anyenum = anyenum as a candidate, and nothing separates them
    correct: true
  - Enums cannot be compared with literals
  - The literal is read as an integer and fails
  - The cast function is called on the literal
explain: The error is operator is not unique. Every comparison of an enum column with a quoted label fails the same way, which is why a cast across categories should be explicit.
```

```quiz
id: cast-inout-directions
question: CREATE CAST (size AS tshirt) WITH INOUT exists. What does 'medium'::tshirt::size do?
options:
  - text: It fails with cannot cast type tshirt to size, because a cast goes one way
    correct: true
  - It returns medium through the same cast
  - It returns medium through text, automatically
  - It returns the position of medium
explain: Each direction is a cast of its own. With a second WITH INOUT cast it works, and fails only for a label size does not have.
```

```quiz
id: cast-domain-ignored
question: CREATE CAST (tshirt AS rank) WITH INOUT, where rank is a domain over integer, prints a warning. What does 'large'::tshirt::rank do?
options:
  - text: It fails, because a conversion to a domain uses the casts of its base type, and tshirt has no cast to integer
    correct: true
  - It returns large
  - It returns 3
  - It returns the null value
explain: The row is stored in pg_cast and never used. A size reaches the domain through its own cast to integer, and the domain's check runs after.
```

```mistakes
- **Creating casts between built-in types.** They exist, and the resolution rules are tuned to them; create casts for your own types.
- **Naming the cast function anything but the target type.** CAST works, but the function-style call type(x) does not.
- **Making a cast across categories implicit.** Comparisons of the type with itself and with untyped literals become ambiguous, and mistakes start to work.
- **Looking for ALTER CAST.** Drop the cast and create it again with the new context.
- **Expecting one cast to work both ways.** Each direction is a cast of its own, with its own context.
- **Creating a cast to or from a domain.** It is stored and ignored; the base type's casts are used.
- **Dropping the function behind a cast.** The cast depends on it; drop the cast first.
```

## Practice

```task
id: cast-enum-to-integer
title: A cast for an enum
goal: |
  The button below empties the working folder, drops the type `size` with everything that depends on it, and creates it again as an enum of `small`, `medium` and `large`. It also creates the table `ranks (r integer)`, dropping the old one.

  Create a function `int4(s size)` that returns the position of `s` among the labels, and an explicit cast from `size` to `integer` that uses it. Then write four files, as bare lines with no headers:

  - `cast.txt`: one line, pipe separated, `'large'::size::integer` and `CAST('small'::size AS integer)`.
  - `call.txt`: one line, `int4('medium'::size)`.
  - `catalog.txt`: one line, pipe separated, the function, the context and the method of the new cast, from `pg_cast`.
  - `assign.txt`: one line, the count of lines saying the expression is of type `size`, from inserting `'large'::size` into `ranks`.
folder: /home/learner/lab/type-conversion/cast-enum
setup: |
  mkdir -p /home/learner/lab/type-conversion/cast-enum
  rm -f /home/learner/lab/type-conversion/cast-enum/*.txt
  psql -q -c "DROP TABLE IF EXISTS ranks" -c "DROP TYPE IF EXISTS size CASCADE" \
    -c "CREATE TYPE size AS ENUM ('small', 'medium', 'large')" \
    -c "CREATE TABLE ranks (r integer)"
hints:
  - 'enum_range(NULL::size) is the array of labels, and array_position finds one in it.'
  - 'CREATE CAST (size AS integer) WITH FUNCTION int4(size), with no AS clause, is explicit.'
  - 'Read castfunc as a regprocedure to see the function with its argument type.'
checks:
  - name: The cast is in pg_cast
    run: psql -tAc "SELECT castcontext FROM pg_cast WHERE castsource = 'size'::regtype AND casttarget = 'integer'::regtype"
    expect: "e"
  - name: Both cast spellings
    run: cd /home/learner/lab/type-conversion/cast-enum && test -s cast.txt && cat cast.txt
    expect: "3|1"
  - name: The function-style call
    run: cd /home/learner/lab/type-conversion/cast-enum && test -s call.txt && cat call.txt
    expect: "2"
  - name: A function cast, explicit
    run: cd /home/learner/lab/type-conversion/cast-enum && test -s catalog.txt && cat catalog.txt
    expect: "int4(size)|e|f"
  - name: Not on the way into a column
    run: cd /home/learner/lab/type-conversion/cast-enum && test -s assign.txt && cat assign.txt
    expect: "1"
solution: |
  cd ~/lab/type-conversion/cast-enum
  psql -c "CREATE FUNCTION int4(s size) RETURNS integer LANGUAGE sql RETURN array_position(enum_range(NULL::size), s)" -c "CREATE CAST (size AS integer) WITH FUNCTION int4(size)"
  psql -tAc "SELECT 'large'::size::integer, CAST('small'::size AS integer)" > cast.txt
  psql -tAc "SELECT int4('medium'::size)" > call.txt
  psql -tAc "SELECT castfunc::regprocedure, castcontext, castmethod FROM pg_cast WHERE castsource = 'size'::regtype AND casttarget = 'integer'::regtype" > catalog.txt
  psql -c "INSERT INTO ranks VALUES ('large'::size)" 2>&1 | grep -c 'expression is of type size' > assign.txt
  cat cast.txt call.txt catalog.txt assign.txt
```

```task
id: cast-contexts
title: Three contexts
goal: |
  The button below empties the working folder, drops the type `size` with everything that depends on it, and creates it again, with the function `int4(size)` and an explicit cast from `size` to `integer`. It also creates the table `ranks (r integer)`, dropping the old one.

  Write four files, as bare lines with no headers:

  - `before.txt`: one line, pipe separated, `'medium'::size = 'medium'` and the count of lines saying the operator does not exist, from `'large'::size + 1`.
  - `implicit.txt`: replace the cast with an implicit one, then one line, pipe separated, `'large'::size + 1` and the count of lines saying the operator is not unique, from `'medium'::size = 'medium'`.
  - `assignment.txt`: replace the cast with an assignment cast, insert `'large'::size` into `ranks`, then one line, pipe separated, `'medium'::size = 'medium'` and the value stored in `ranks`.
  - `context.txt`: one line, the context of the cast from `size` to `integer` at the end.
folder: /home/learner/lab/type-conversion/cast-contexts
setup: |
  mkdir -p /home/learner/lab/type-conversion/cast-contexts
  rm -f /home/learner/lab/type-conversion/cast-contexts/*.txt
  psql -q -c "DROP TABLE IF EXISTS ranks" -c "DROP TYPE IF EXISTS size CASCADE" \
    -c "CREATE TYPE size AS ENUM ('small', 'medium', 'large')" \
    -c "CREATE FUNCTION int4(s size) RETURNS integer LANGUAGE sql RETURN array_position(enum_range(NULL::size), s)" \
    -c "CREATE CAST (size AS integer) WITH FUNCTION int4(size)" \
    -c "CREATE TABLE ranks (r integer)"
hints:
  - 'There is no ALTER CAST: DROP CAST (size AS integer), then CREATE CAST again with AS IMPLICIT or AS ASSIGNMENT.'
  - 'Send psql''s standard error into the pipeline with 2>&1 before counting what it printed.'
  - 'castcontext is e, a or i.'
checks:
  - name: Explicit, so neither works nor breaks
    run: cd /home/learner/lab/type-conversion/cast-contexts && test -s before.txt && cat before.txt
    expect: "t|1"
  - name: Implicit, arithmetic works and equality breaks
    run: cd /home/learner/lab/type-conversion/cast-contexts && test -s implicit.txt && cat implicit.txt
    expect: "4|1"
  - name: Assignment, stored and unbroken
    run: cd /home/learner/lab/type-conversion/cast-contexts && test -s assignment.txt && cat assignment.txt
    expect: "t|3"
  - name: An assignment cast at the end
    run: cd /home/learner/lab/type-conversion/cast-contexts && test -s context.txt && cat context.txt
    expect: "a"
solution: |
  cd ~/lab/type-conversion/cast-contexts
  a=$(psql -tAc "SELECT 'medium'::size = 'medium'")
  b=$(psql -tAc "SELECT 'large'::size + 1" 2>&1 | grep -c 'operator does not exist')
  echo "$a|$b" > before.txt
  psql -c "DROP CAST (size AS integer)" -c "CREATE CAST (size AS integer) WITH FUNCTION int4(size) AS IMPLICIT"
  c=$(psql -tAc "SELECT 'large'::size + 1")
  d=$(psql -tAc "SELECT 'medium'::size = 'medium'" 2>&1 | grep -c 'operator is not unique')
  echo "$c|$d" > implicit.txt
  psql -c "DROP CAST (size AS integer)" -c "CREATE CAST (size AS integer) WITH FUNCTION int4(size) AS ASSIGNMENT" -c "INSERT INTO ranks VALUES ('large'::size)"
  psql -tAc "SELECT 'medium'::size = 'medium', (SELECT r FROM ranks)" > assignment.txt
  psql -tAc "SELECT castcontext FROM pg_cast WHERE castsource = 'size'::regtype AND casttarget = 'integer'::regtype" > context.txt
  cat before.txt implicit.txt assignment.txt context.txt
```

```task
id: cast-through-text
title: Through text, and into a domain
goal: |
  The button below empties the working folder, drops the types `size` and `tshirt` and the domain `rank` with everything that depends on them, and creates them again: `size` as an enum of `small`, `medium` and `large`, `tshirt` as an enum of `small`, `medium`, `large` and `xlarge`, and `rank` as an `integer` that must be greater than zero.

  Write four files, as bare lines with no headers:

  - `before.txt`: one line, pipe separated, the count of lines saying the cast is impossible, from `'large'::size::tshirt`, and `'large'::size::text::tshirt`.
  - `inout.txt`: create an assignment I/O conversion cast from `size` to `tshirt` and an explicit one back, then one line, pipe separated, `'large'::size::tshirt`, `'medium'::tshirt::size` and the count of lines saying the input value is invalid for `size`, from `'xlarge'::tshirt::size`.
  - `method.txt`: one line, pipe separated, the context and the method of each of the two casts, the one from `size` first.
  - `domain.txt`: create an I/O conversion cast from `tshirt` to `rank`, then one line, pipe separated, the count of lines saying the cast will be ignored, from that `CREATE CAST`, and the count of lines saying the cast is impossible, from `'large'::tshirt::rank`.
folder: /home/learner/lab/type-conversion/cast-inout
setup: |
  mkdir -p /home/learner/lab/type-conversion/cast-inout
  rm -f /home/learner/lab/type-conversion/cast-inout/*.txt
  psql -q -c "DROP TYPE IF EXISTS size CASCADE" -c "DROP TYPE IF EXISTS tshirt CASCADE" \
    -c "DROP DOMAIN IF EXISTS rank CASCADE" \
    -c "CREATE TYPE size AS ENUM ('small', 'medium', 'large')" \
    -c "CREATE TYPE tshirt AS ENUM ('small', 'medium', 'large', 'xlarge')" \
    -c "CREATE DOMAIN rank AS integer CHECK (VALUE > 0)"
hints:
  - 'WITH INOUT needs no function: CREATE CAST (size AS tshirt) WITH INOUT AS ASSIGNMENT.'
  - 'A cast goes one way; the way back is a second CREATE CAST.'
  - 'The warning comes from CREATE CAST itself, on standard error, so count it with 2>&1.'
checks:
  - name: Two casts in pg_cast
    run: psql -tAc "SELECT count(*) FROM pg_cast WHERE castsource IN ('size'::regtype, 'tshirt'::regtype) AND casttarget IN ('size'::regtype, 'tshirt'::regtype)"
    expect: "2"
  - name: Only through text, at first
    run: cd /home/learner/lab/type-conversion/cast-inout && test -s before.txt && cat before.txt
    expect: "1|large"
  - name: Both ways, and the label size lacks
    run: cd /home/learner/lab/type-conversion/cast-inout && test -s inout.txt && cat inout.txt
    expect: "large|medium|1"
  - name: Assignment one way, explicit back, both I/O
    run: cd /home/learner/lab/type-conversion/cast-inout && test -s method.txt && cat method.txt
    expect: "a|i|e|i"
  - name: Stored and ignored
    run: cd /home/learner/lab/type-conversion/cast-inout && test -s domain.txt && cat domain.txt
    expect: "1|1"
solution: |
  cd ~/lab/type-conversion/cast-inout
  a=$(psql -tAc "SELECT 'large'::size::tshirt" 2>&1 | grep -c 'cannot cast type size to tshirt')
  b=$(psql -tAc "SELECT 'large'::size::text::tshirt")
  echo "$a|$b" > before.txt
  psql -c "CREATE CAST (size AS tshirt) WITH INOUT AS ASSIGNMENT" -c "CREATE CAST (tshirt AS size) WITH INOUT"
  c=$(psql -tAc "SELECT 'large'::size::tshirt, 'medium'::tshirt::size")
  d=$(psql -tAc "SELECT 'xlarge'::tshirt::size" 2>&1 | grep -c 'invalid input value for enum size')
  echo "$c|$d" > inout.txt
  e=$(psql -tAc "SELECT castcontext, castmethod FROM pg_cast WHERE castsource = 'size'::regtype AND casttarget = 'tshirt'::regtype")
  f=$(psql -tAc "SELECT castcontext, castmethod FROM pg_cast WHERE castsource = 'tshirt'::regtype AND casttarget = 'size'::regtype")
  echo "$e|$f" > method.txt
  g=$(psql -c "CREATE CAST (tshirt AS rank) WITH INOUT" 2>&1 | grep -c 'will be ignored')
  h=$(psql -tAc "SELECT 'large'::tshirt::rank" 2>&1 | grep -c 'cannot cast type tshirt to rank')
  echo "$g|$h" > domain.txt
  cat before.txt inout.txt method.txt domain.txt
```
