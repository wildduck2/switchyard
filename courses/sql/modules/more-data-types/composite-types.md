---
id: composite-types
title: Composite types
summary: "A type built from named fields like a small table, a column that holds one, the parentheses that tell a field from a table, a whole row as a single value, a null row that is neither null nor not null, and the rules a field cannot carry until a domain wraps the type."
minutes: 35
objectives:
  - Create a composite type and read its fields back from the catalog
  - Write a composite value as a ROW constructor and as text, and read the quoting
  - Store a composite in a column, read one field, and expand all of them
  - Update one field of a stored composite, and say what that does to a null one
  - Use a table's row as a value, and turn it into JSON
  - Compare rows, and predict IS NULL and IS NOT NULL on a row with some null fields
  - Change a composite type, and put a rule on its fields with a domain
sources:
  - title: "PostgreSQL composite types"
    url: https://www.postgresql.org/docs/18/rowtypes.html
  - title: "PostgreSQL row and array comparisons"
    url: https://www.postgresql.org/docs/18/functions-comparisons.html
  - title: "PostgreSQL ALTER TYPE"
    url: https://www.postgresql.org/docs/18/sql-altertype.html
resources:
  - title: "PostgreSQL row constructors"
    url: https://www.postgresql.org/docs/18/sql-expressions.html#SQL-SYNTAX-ROW-CONSTRUCTORS
    kind: reference
    note: "The ROW keyword, when it can be left out, and how a row constructor is compared with another."
  - title: "SQLite row values"
    url: https://sqlite.org/rowvalue.html
    kind: reference
    note: "The row values SQLite allows in comparisons and nowhere else."
---

## A type made of named fields

```console runnable
$ psql -c "CREATE TYPE address AS (street text, city text, zip text)"
CREATE TYPE

$ psql -tAc "SELECT typname, typtype, typrelid <> 0 FROM pg_type WHERE typname = 'address'"
address|c|t

$ psql -tAc "SELECT attname, format_type(atttypid, atttypmod), attnum FROM pg_attribute WHERE attrelid = 'address'::regclass ORDER BY attnum"
street|text|1
city|text|2
zip|text|3
```

A composite type is a list of named, typed fields, written like the column list of a table. The catalog treats it as one: `typtype` is `c` for composite, the type points at an entry in `pg_class` the way a table does, and its fields are rows in `pg_attribute`, the same catalog that holds a table's columns, numbered from one in the order they were declared.

The resemblance goes both ways. Every table you create also creates a composite type with the same name and the same fields, which is how a whole row can be treated as a single value later in this lesson.

## Three ways to write a value

```console runnable
$ psql -tAc "SELECT ROW('1 Main St', 'Springfield', '12345')::address, '(\"1 Main St\",Springfield,12345)'::address, ('1 Main St', 'Springfield', '12345')::address"
("1 Main St",Springfield,12345)|("1 Main St",Springfield,12345)|("1 Main St",Springfield,12345)
```

The `ROW` constructor lists the field values in order and the cast says which type they make. The keyword can be left out when there is more than one field, as in the third column. The second column is the text form: the fields in parentheses, separated by commas, with double quotes around any field that needs them. All three produce the same value, and the output is always the text form.

```console runnable
$ psql -tAc "SELECT ROW('a,b', 'say \"hi\"', '(x)')::address, ROW('', NULL, ' ')::address"
("a,b","say ""hi""","(x)")|("",," ")

$ psql -tAc "SELECT (ROW('a,b', 'say \"hi\"', '(x)')::address).city"
say "hi"
```

The quoting in the text form follows a few rules. A field containing a comma, a parenthesis, a double quote or a space is wrapped in double quotes, and a double quote inside it is doubled. An empty string is written as `""`, and a null as nothing at all between the commas, which is the only way to tell the two apart. Reading a field gives the value back without any of the quoting.

```console runnable
$ psql -tAc "SELECT '(a,b)'::address"
ERROR:  malformed record literal: "(a,b)"
LINE 1: SELECT '(a,b)'::address
               ^
DETAIL:  Too few columns.

$ psql -tAc "SELECT '(a,b,c,d)'::address"
ERROR:  malformed record literal: "(a,b,c,d)"
LINE 1: SELECT '(a,b,c,d)'::address
               ^
DETAIL:  Too many columns.

$ psql -tAc "SELECT ROW('a','b')::address"
ERROR:  cannot cast type record to address
LINE 1: SELECT ROW('a','b')::address
                           ^
DETAIL:  Input has too few columns.
```

A value must have exactly as many fields as the type. The text form is refused as a malformed record literal, with a DETAIL line saying which way it was wrong, and a `ROW` constructor with the wrong count cannot be cast at all. A composite value is called a record in these messages, because that is the general name for a row of fields.

## A column of that type

```console runnable
$ psql -q -c "CREATE TABLE customers (id int, name text, home address)" -c "INSERT INTO customers VALUES (1, 'ana', ROW('1 Main St', 'Springfield', '12345')), (2, 'ben', ROW('9 Elm Rd', 'Shelbyville', '54321')), (3, 'cy', NULL), (4, 'dee', ROW('2 Oak Av', 'Springfield', '12346'))"

$ psql -tAc "SELECT id, home FROM customers ORDER BY id"
1|("1 Main St",Springfield,12345)
2|("9 Elm Rd",Shelbyville,54321)
3|
4|("2 Oak Av",Springfield,12346)
```

A composite type can be the type of a column. Each value is a whole address, and `cy` has none: the column is null, not an address with empty fields.

```console runnable
$ psql -tAc "SELECT name, (home).city FROM customers ORDER BY id"
ana|Springfield
ben|Shelbyville
cy|
dee|Springfield

$ psql -tAc "SELECT home.city FROM customers"
ERROR:  missing FROM-clause entry for table "home"
LINE 1: SELECT home.city FROM customers
               ^
```

A field is read with a dot after the value, and the value has to be in parentheses. Without them, `home.city` reads as the column `city` of a table called `home`, which this query does not have, and the error says so. The parentheses are the whole difference between a table name and a composite column, and forgetting them is the most common mistake with these types.

```console runnable
$ psql -tAc "SELECT (home).* FROM customers WHERE id = 1"
1 Main St|Springfield|12345

$ psql -tAc "SELECT c.name, (c.home).zip FROM customers c WHERE id = 2"
ben|54321
```

`(home).*` expands a composite into one column per field, which turns the address back into three ordinary columns. With a table alias, the alias goes inside the parentheses, `(c.home).zip`, because the parentheses wrap the column and the dot after them picks the field.

```console runnable
$ psql -tAc "SELECT (home).city, count(*) FROM customers GROUP BY (home).city ORDER BY (home).city"
Shelbyville|1
Springfield|2
|1

$ psql -tAc "SELECT name FROM customers ORDER BY home"
ana
dee
ben
cy

$ psql -tAc "SELECT name FROM customers WHERE home = ROW('9 Elm Rd','Shelbyville','54321')::address"
ben
```

A field works anywhere a column does, in a `GROUP BY` as well as a select list. The whole composite can be sorted and compared too: ordering by `home` compares the first field, then the second for ties, then the third, so the addresses sort by street, and the null address sorts last as nulls do. An equality test with a whole value compares every field.

## Changing one field

```console runnable
$ psql -c "UPDATE customers SET home.city = 'Capital City' WHERE id = 1"
UPDATE 1

$ psql -c "UPDATE customers SET (home).city = 'X' WHERE id = 1"
ERROR:  syntax error at or near "."
LINE 1: UPDATE customers SET (home).city = 'X' WHERE id = 1
                                   ^
```

`SET` names the field with a dot and no parentheses, the opposite of reading it. On the left of `SET` there can only be a column of the table being updated, so there is nothing to confuse it with, and the parentheses that a `SELECT` needs are a syntax error here.

```console runnable
$ psql -c "UPDATE customers SET home.zip = '00001' WHERE id = 3"
UPDATE 1

$ psql -tAc "SELECT id, home FROM customers ORDER BY id"
1|("1 Main St","Capital City",12345)
2|("9 Elm Rd",Shelbyville,54321)
3|(,,00001)
4|("2 Oak Av",Springfield,12346)
```

Setting one field of a null composite creates a composite: `cy` now has an address whose street and city are null and whose zip is `00001`. That is a different thing from having no address, and the next section shows that the two do not even test the same way. `Capital City` has a space, so it is now quoted in the text form.

## The whole row as a value

```console runnable
$ psql -tAc "SELECT c FROM customers c WHERE id = 2"
(2,ben,"(""9 Elm Rd"",Shelbyville,54321)")

$ psql -tAc "SELECT row_to_json(c) FROM customers c WHERE id = 2"
{"id":2,"name":"ben","home":{"street":"9 Elm Rd","city":"Shelbyville","zip":"54321"}}

$ psql -tAc "SELECT pg_typeof(c), pg_typeof(home) FROM customers c WHERE id = 2"
customers|address
```

Naming the table alias on its own selects the whole row as one value of the table's own composite type, `customers`. Its text form nests the address inside it, and the address's own double quotes are doubled because they now sit inside a quoted field. That gets unreadable quickly, which is why `row_to_json` exists: it writes the row as a JSON object with the field names as keys, and a composite field as an object inside it. The JSON types have a module of their own.

```console runnable
$ psql -tAc "SELECT ROW(9, 'zed', NULL)::customers, (ROW(9, 'zed', NULL)::customers).name"
(9,zed,)|zed

$ psql -tAc "SELECT pg_typeof(ROW(1,'a')), row_to_json(ROW(1,'a')), (ROW(1,'a')).f1"
record|{"f1":1,"f2":"a"}|1

$ psql -tAc "SELECT pg_typeof((1)), pg_typeof(ROW(1))"
integer|record
```

The table's type can be used like any other composite, so a `ROW` constructor can be cast to `customers`. A `ROW` constructor with no cast is an anonymous `record`, whose fields are called `f1`, `f2` and so on. With a single field the `ROW` keyword is required: `(1)` is just the number one in parentheses, and only `ROW(1)` is a row.

## Comparing rows, and the null that is neither

```console runnable
$ psql -tAc "SELECT ROW(1,2) < ROW(1,3), ROW(1,2) = ROW(1,2), ROW(2,0) > ROW(1,9), (1,2) <> (1,3)"
t|t|t|t
```

Rows compare field by field from the left, and the first field that differs decides, as words compare letter by letter. `(2,0)` is greater than `(1,9)` because two is greater than one, and the nine is never looked at. This is the comparison that makes a condition such as `(last_name, first_name) > ('Smith', 'Ann')` work for paging through a sorted list, which comes back with keyset pagination.

```console runnable
$ psql -tAc "SELECT ROW(1,NULL) IS NULL, ROW(1,NULL) IS NOT NULL, ROW(NULL,NULL) IS NULL, ROW(NULL,NULL) IS NOT NULL, ROW(1,2) IS NOT NULL"
f|f|t|f|t
```

For a row, `IS NULL` means every field is null, and `IS NOT NULL` means every field is not null. A row with some of each is neither, and the first two columns show both tests false for the same value. This is the rule the SQL standard sets, and it means `IS NOT NULL` is not the opposite of `IS NULL` for rows.

```console runnable
$ psql -tAc "SELECT id, home IS NULL, home IS NOT NULL, NOT (home IS NULL) FROM customers ORDER BY id"
1|f|t|t
2|f|t|t
3|f|f|t
4|f|t|t
```

That rule applies to a composite column. `cy` now holds `(,,00001)`, which is not null and not not null. The question usually meant, whether a value is there at all, is answered by `NOT (home IS NULL)`, the last column, which is true for all four. Before the update, `cy`'s column was null, and `home IS NULL` would have been true.

```console runnable
$ psql -tAc "SELECT ROW(1,NULL) = ROW(1,NULL), ROW(1,NULL) IS NOT DISTINCT FROM ROW(1,NULL), ROW(1,NULL) = ROW(2,NULL)"
|t|f
```

Equality between rows follows the three-valued logic of the fields. Two rows that match except for a null are not known to be equal, so the result is null, shown as nothing. `IS NOT DISTINCT FROM` treats two nulls as the same and says true. The third column is false rather than null: the first fields already differ, and no value of the null could make the rows equal.

## What a composite costs

```console runnable
$ psql -q -c "CREATE TYPE pair AS (a int, b int)" -c "CREATE TABLE pairs (p pair, a int, b int)" -c "INSERT INTO pairs VALUES (ROW(1,2), 1, 2)"

$ psql -tAc "SELECT pg_column_size(ROW(1,2)::pair), pg_column_size(1), pg_column_size(home) FROM customers WHERE id = 2"
32|4|48

$ psql -tAc "SELECT pg_column_size(p), pg_column_size(a) + pg_column_size(b) FROM pairs"
29|8
```

A composite value carries a header of its own, the same kind of header a table row has, so a pair of four-byte integers takes thirty-two bytes as a value where the two integers alone take eight. Stored in a row the header shrinks a little, to twenty-nine bytes against eight for two plain columns. For a few small fields that overhead is most of the cost, which is one reason a composite column is rarely the right design for data you store; separate columns are smaller, simpler to index and simpler to query. Composites earn their place as values: a function that returns several fields, a whole row passed around, or a field that is genuinely one thing made of parts.

## Changing the type

```console runnable
$ psql -c "ALTER TYPE address ADD ATTRIBUTE country text"
ALTER TYPE

$ psql -tAc "SELECT id, home FROM customers ORDER BY id"
1|("1 Main St","Capital City",12345,)
2|("9 Elm Rd",Shelbyville,54321,)
3|(,,00001,)
4|("2 Oak Av",Springfield,12346,)
```

Adding a field to a type in use gives every stored value a new field that is null, the trailing comma in each row. Nothing is rewritten.

```console runnable
$ psql -c "ALTER TYPE address ALTER ATTRIBUTE zip TYPE int"
ERROR:  cannot alter type "address" because column "customers.home" uses it

$ psql -c "ALTER TYPE address RENAME ATTRIBUTE zip TO postcode"
ALTER TYPE

$ psql -tAc "SELECT (home).postcode FROM customers WHERE id = 2"
54321

$ psql -c "ALTER TYPE address DROP ATTRIBUTE country"
ALTER TYPE
```

Changing a field's type is refused while a column uses the type, because every stored value would have to be converted, and the error names the column. Renaming a field is allowed and changes no data; queries that named the old field stop working, and the new name works at once. Dropping a field removes it from every value.

## Rules on the fields

```console runnable
$ psql -c "CREATE TYPE bad AS (a int CHECK (a > 0))"
ERROR:  syntax error at or near "CHECK"
LINE 1: CREATE TYPE bad AS (a int CHECK (a > 0))
                                  ^
```

A composite type has no constraints: no `CHECK`, no `NOT NULL`, no default on a field. The grammar does not allow them, so the error is a syntax error rather than a message about constraints.

```console runnable
$ psql -c "CREATE DOMAIN us_address AS address CHECK ((VALUE).postcode ~ '^[0-9]{5}\$')"
CREATE DOMAIN

$ psql -tAc "SELECT ROW('1 Main St','Springfield','12345')::us_address"
("1 Main St",Springfield,12345)

$ psql -tAc "SELECT ROW('1 Main St','Springfield','ABC')::us_address"
ERROR:  value for domain us_address violates check constraint "us_address_check"
```

The rule goes on a domain over the composite type, the same domain from [[data-types]] wrapped around a type with fields. `VALUE` is the whole address, so the check reads a field from it with the usual parentheses. A value whose postcode is not five digits is refused, and a column declared as `us_address` keeps every such value out.

```console runnable
$ psql -c "CREATE INDEX customers_city ON customers (((home).city))"
CREATE INDEX

$ psql -c "CREATE INDEX customers_city2 ON customers ((home).city)"
ERROR:  syntax error at or near "."
LINE 1: CREATE INDEX customers_city2 ON customers ((home).city)
                                                         ^

$ psql -tAc "SELECT ARRAY[ROW('a','b','c')::address, ROW('d','e','f')::address], (ARRAY[ROW('a','b','c')::address])[1].city"
{"(a,b,c)","(d,e,f)"}|b
```

An index on one field is an expression index, so the expression needs its own parentheses inside the column list, and the field read needs another pair inside those: three in all. Two pairs are a syntax error. Composite values can also be the elements of an array, and a field of an element is read by subscript and then dot.

```console runnable
$ psql -c "DROP TYPE address"
ERROR:  cannot drop type address because other objects depend on it
DETAIL:  column home of table customers depends on type address
type us_address depends on type address
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

A type in use cannot be dropped, and the DETAIL lists everything that depends on it: the column and the domain. `CASCADE` would drop the column and the domain with it, which is rarely what you want.

## The other two engines

```console runnable
$ sqlite3 ":memory:" "SELECT (1,2) < (1,3), (1,2) = (1,2), (2,0) > (1,9);"
1|1|1

$ sqlite3 ":memory:" "SELECT (1,2);"
Error: in prepare, row value misused
```

SQLite has no composite types, but it has row values for comparisons, and they compare from the left the same way. A row value is allowed only there: selected on its own it is refused as misused. Structured fields in SQLite go in separate columns or in JSON.

```console runnable
$ mysql learner -N -B -e "SELECT ROW(1,2) < ROW(1,3), (1,2) = (1,2), (2,0) > (1,9), (1,NULL) = (1,NULL), (1,NULL) <=> (1,NULL)"
1	1	1	NULL	1

$ mysql learner -N -B -e "SELECT (1,2)"
ERROR 1241 (21000) at line 1: Operand should contain 1 column(s)
```

MySQL is the same: row constructors in comparisons, with the same null logic, and `<=>` as its null-safe equality, but no composite type and no row as a value. The error says a row is not a single column, which is what a select list needs.

```quiz
id: composite-parentheses
question: Why does SELECT home.city FROM customers fail when home is a composite column?
options:
  - text: Without parentheses, home.city is read as column city of a table called home
    correct: true
  - Because a composite field can only be read with the ->> operator
  - Because the field has to be read with (home).* first
  - Because the city field is null for some rows
explain: Writing (home).city wraps the column in parentheses so the dot picks a field. In an UPDATE the SET side takes home.city with no parentheses, since only a column can stand there.
```

```quiz
id: composite-is-null
question: A composite value has one null field and two that are not null. What do IS NULL and IS NOT NULL return for it?
options:
  - text: Both return false
    correct: true
  - IS NULL is false and IS NOT NULL is true
  - IS NULL is true and IS NOT NULL is false
  - Both return null
explain: For a row, IS NULL means every field is null and IS NOT NULL means none is. NOT (x IS NULL) asks whether a value is there at all.
```

```quiz
id: composite-update-null
question: A row's composite column is null, and an UPDATE sets one field of it. What does the column hold afterwards?
options:
  - text: A composite with that field set and every other field null
    correct: true
  - Still null, because a field of a null value cannot be set
  - An error is raised and the row is unchanged
  - A composite with every field set to the new value
explain: The update builds a value to hold the field. It is no longer null, though it is not IS NOT NULL either, since some fields are null.
```

```quiz
id: composite-check
question: How do you make every stored address have a five-digit postcode?
options:
  - text: Create a domain over the composite type with a CHECK that reads (VALUE).postcode
    correct: true
  - Add CHECK to the field in CREATE TYPE
  - Use ALTER TYPE to add a constraint to the field
  - Composite fields cannot be checked at all
explain: A composite type cannot carry constraints; CREATE TYPE rejects CHECK as a syntax error. A domain wraps the type and checks the whole value, and a check on the table's column would work too.
```

```mistakes
- **Reading a field without parentheses.** home.city names a table; write (home).city, and (c.home).city with an alias.
- **Putting parentheses in SET.** UPDATE takes SET home.city, with no parentheses.
- **Testing a composite with IS NOT NULL.** It is false when any field is null; ask NOT (x IS NULL).
- **Forgetting that setting a field of a null composite creates one.** The column is no longer null afterwards.
- **Writing a one-field row without ROW.** (1) is a number; ROW(1) is a row.
- **Storing small fields as a composite column.** Each value carries a row header; separate columns are smaller and easier to index.
- **Looking for constraints on a composite type.** It has none; wrap it in a domain, or check the column.
- **Indexing a field with two pairs of parentheses.** The expression needs its own pair around (home).city.
- **Expecting MySQL or SQLite to store a row.** Both allow row values in comparisons only.
```

## Practice

```task
id: composite-the-type-and-its-fields
title: The type, and its fields
goal: |
  The button below empties the working folder and drops the table and the type if they are there.

  Create a composite type `address` with the text fields `street`, `city` and `zip`, and a table `customers (id int, name text, home address)` holding `(1, 'ana')` at `1 Main St`, `Springfield`, `12345`; `(2, 'ben')` at `9 Elm Rd`, `Shelbyville`, `54321`; `(3, 'cy')` with no address; and `(4, 'dee')` at `2 Oak Av`, `Springfield`, `12346`.

  Write four files, as bare lines with no headers:

  - `fields.txt`: three lines, pipe separated, each field's name, its type and its number, from `pg_attribute`, in order.
  - `cities.txt`: four lines in id order, pipe separated, the name and the city.
  - `whole.txt`: one line, the whole row of `ben` as one value.
  - `json.txt`: one line, the same row as JSON.
folder: /home/learner/lab/more-data-types/composite-fields
setup: |
  mkdir -p /home/learner/lab/more-data-types/composite-fields
  rm -f /home/learner/lab/more-data-types/composite-fields/*.txt
  psql -q -c "DROP TABLE IF EXISTS customers CASCADE" -c "DROP DOMAIN IF EXISTS us_address CASCADE" -c "DROP TYPE IF EXISTS address CASCADE"
hints:
  - 'A composite type is created with CREATE TYPE name AS, followed by a field list like a table.'
  - 'A field is read as (home).city, with the column in parentheses.'
  - 'Selecting a table alias on its own gives the whole row, and row_to_json writes it as an object.'
checks:
  - name: Three fields, numbered as declared
    run: cd /home/learner/lab/more-data-types/composite-fields && test -s fields.txt && cat fields.txt
    expect: |
      street|text|1
      city|text|2
      zip|text|3
  - name: One field from each address
    run: cd /home/learner/lab/more-data-types/composite-fields && test -s cities.txt && cat cities.txt
    expect: |
      ana|Springfield
      ben|Shelbyville
      cy|
      dee|Springfield
  - name: A row inside a row
    run: cd /home/learner/lab/more-data-types/composite-fields && test -s whole.txt && cat whole.txt
    expect: '(2,ben,"(""9 Elm Rd"",Shelbyville,54321)")'
  - name: The same row as an object
    run: cd /home/learner/lab/more-data-types/composite-fields && test -s json.txt && cat json.txt
    expect: '{"id":2,"name":"ben","home":{"street":"9 Elm Rd","city":"Shelbyville","zip":"54321"}}'
solution: |
  cd ~/lab/more-data-types/composite-fields
  psql -q -c "CREATE TYPE address AS (street text, city text, zip text)" -c "CREATE TABLE customers (id int, name text, home address)" -c "INSERT INTO customers VALUES (1, 'ana', ROW('1 Main St', 'Springfield', '12345')), (2, 'ben', ROW('9 Elm Rd', 'Shelbyville', '54321')), (3, 'cy', NULL), (4, 'dee', ROW('2 Oak Av', 'Springfield', '12346'))"
  psql -tAc "SELECT attname, format_type(atttypid, atttypmod), attnum FROM pg_attribute WHERE attrelid = 'address'::regclass ORDER BY attnum" > fields.txt
  psql -tAc "SELECT name, (home).city FROM customers ORDER BY id" > cities.txt
  psql -tAc "SELECT c FROM customers c WHERE id = 2" > whole.txt
  psql -tAc "SELECT row_to_json(c) FROM customers c WHERE id = 2" > json.txt
  cat fields.txt cities.txt whole.txt json.txt
```

```task
id: composite-the-null-that-is-neither
title: The null that is neither
goal: |
  The button below empties the working folder, drops the table and the type if they are there, and creates `address (street text, city text, zip text)` and `customers (id int, name text, home address)` with `(3, 'cy')` holding no address.

  Write four files, as bare lines with no headers:

  - `compare.txt`: one line, pipe separated, whether `ROW(1,2)` is less than `ROW(1,3)`, whether `ROW(1,2)` equals itself, whether `ROW(2,0)` is greater than `ROW(1,9)`, and whether `(1,2)` differs from `(1,3)`.
  - `nulls.txt`: one line, pipe separated, `IS NULL` and `IS NOT NULL` for `ROW(1,NULL)`, the same two for `ROW(NULL,NULL)`, and `IS NOT NULL` for `ROW(1,2)`.
  - `equal.txt`: one line, pipe separated, whether `ROW(1,NULL)` equals itself, whether it is not distinct from itself, and whether it equals `ROW(2,NULL)`.
  - `cy.txt`: set the zip of `cy`'s address to `00001`, then one line, pipe separated, `cy`'s address, whether it is null and whether it is not null.
folder: /home/learner/lab/more-data-types/composite-nulls
setup: |
  mkdir -p /home/learner/lab/more-data-types/composite-nulls
  rm -f /home/learner/lab/more-data-types/composite-nulls/*.txt
  psql -q -c "DROP TABLE IF EXISTS customers CASCADE" -c "DROP DOMAIN IF EXISTS us_address CASCADE" -c "DROP TYPE IF EXISTS address CASCADE" \
    -c "CREATE TYPE address AS (street text, city text, zip text)" \
    -c "CREATE TABLE customers (id int, name text, home address)" \
    -c "INSERT INTO customers VALUES (3, 'cy', NULL)"
hints:
  - 'Rows compare from the left, and the first field that differs decides.'
  - 'For a row, IS NULL needs every field null and IS NOT NULL needs every field not null.'
  - 'UPDATE takes SET home.zip, with no parentheses.'
checks:
  - name: Field by field from the left
    run: cd /home/learner/lab/more-data-types/composite-nulls && test -s compare.txt && cat compare.txt
    expect: "t|t|t|t"
  - name: A row with one null is neither
    run: cd /home/learner/lab/more-data-types/composite-nulls && test -s nulls.txt && cat nulls.txt
    expect: "f|f|t|f|t"
  - name: Unknown, the same, and different
    run: cd /home/learner/lab/more-data-types/composite-nulls && test -s equal.txt && cat equal.txt
    expect: "|t|f"
  - name: The update made an address that is neither
    run: cd /home/learner/lab/more-data-types/composite-nulls && test -s cy.txt && cat cy.txt
    expect: "(,,00001)|f|f"
solution: |
  cd ~/lab/more-data-types/composite-nulls
  psql -tAc "SELECT ROW(1,2) < ROW(1,3), ROW(1,2) = ROW(1,2), ROW(2,0) > ROW(1,9), (1,2) <> (1,3)" > compare.txt
  psql -tAc "SELECT ROW(1,NULL) IS NULL, ROW(1,NULL) IS NOT NULL, ROW(NULL,NULL) IS NULL, ROW(NULL,NULL) IS NOT NULL, ROW(1,2) IS NOT NULL" > nulls.txt
  psql -tAc "SELECT ROW(1,NULL) = ROW(1,NULL), ROW(1,NULL) IS NOT DISTINCT FROM ROW(1,NULL), ROW(1,NULL) = ROW(2,NULL)" > equal.txt
  psql -q -c "UPDATE customers SET home.zip = '00001' WHERE id = 3"
  psql -tAc "SELECT home, home IS NULL, home IS NOT NULL FROM customers WHERE id = 3" > cy.txt
  cat compare.txt nulls.txt equal.txt cy.txt
```

```task
id: composite-the-rule-on-the-whole-value
title: The rule on the whole value
goal: |
  The button below empties the working folder, drops the table, domain and type if they are there, and creates `address (street text, city text, zip text)` and `customers (id int, name text, home address)` with one row.

  Write four files, as bare lines with no headers:

  - `refused.txt`: one line, the count of lines saying the type cannot be altered, from changing the type of the field `zip` to `int`.
  - `accepted.txt`: rename the field `zip` to `postcode`, then create a domain `us_address` over `address` whose check requires the postcode to be five digits. One line, `ROW('1 Main St','Springfield','12345')` cast to the domain.
  - `rejected.txt`: one line, the count of lines saying a check constraint was violated, from casting `ROW('1 Main St','Springfield','ABC')` to the domain.
  - `index.txt`: create an index named `customers_city` on the city of each customer's address. One line, its definition from `pg_indexes`.
folder: /home/learner/lab/more-data-types/composite-rules
setup: |
  mkdir -p /home/learner/lab/more-data-types/composite-rules
  rm -f /home/learner/lab/more-data-types/composite-rules/*.txt
  psql -q -c "DROP TABLE IF EXISTS customers CASCADE" -c "DROP DOMAIN IF EXISTS us_address CASCADE" -c "DROP TYPE IF EXISTS address CASCADE" \
    -c "CREATE TYPE address AS (street text, city text, zip text)" \
    -c "CREATE TABLE customers (id int, name text, home address)" \
    -c "INSERT INTO customers VALUES (2, 'ben', ROW('9 Elm Rd', 'Shelbyville', '54321'))"
hints:
  - 'ALTER TYPE takes ALTER ATTRIBUTE, RENAME ATTRIBUTE, ADD ATTRIBUTE and DROP ATTRIBUTE.'
  - 'In the domain check, VALUE is the whole address, so the field is (VALUE).postcode.'
  - 'An index on a field is an expression index, which needs three pairs of parentheses.'
checks:
  - name: The type in use could not change a field type
    run: cd /home/learner/lab/more-data-types/composite-rules && test -s refused.txt && cat refused.txt
    expect: "1"
  - name: The domain took a five-digit postcode
    run: cd /home/learner/lab/more-data-types/composite-rules && test -s accepted.txt && cat accepted.txt
    expect: '("1 Main St",Springfield,12345)'
  - name: And refused three letters
    run: cd /home/learner/lab/more-data-types/composite-rules && test -s rejected.txt && cat rejected.txt
    expect: "1"
  - name: An index on one field of the address
    run: cd /home/learner/lab/more-data-types/composite-rules && test -s index.txt && cat index.txt
    expect: "CREATE INDEX customers_city ON public.customers USING btree (((home).city))"
solution: |
  cd ~/lab/more-data-types/composite-rules
  psql -c "ALTER TYPE address ALTER ATTRIBUTE zip TYPE int" 2>&1 | grep -c 'cannot alter type' > refused.txt
  psql -q -c "ALTER TYPE address RENAME ATTRIBUTE zip TO postcode"
  psql -q -c "CREATE DOMAIN us_address AS address CHECK ((VALUE).postcode ~ '^[0-9]{5}\$')"
  psql -tAc "SELECT ROW('1 Main St','Springfield','12345')::us_address" > accepted.txt
  psql -tAc "SELECT ROW('1 Main St','Springfield','ABC')::us_address" 2>&1 | grep -c 'violates check constraint' > rejected.txt
  psql -q -c "CREATE INDEX customers_city ON customers (((home).city))"
  psql -tAc "SELECT indexdef FROM pg_indexes WHERE indexname = 'customers_city'" > index.txt
  cat refused.txt accepted.txt rejected.txt index.txt
```
