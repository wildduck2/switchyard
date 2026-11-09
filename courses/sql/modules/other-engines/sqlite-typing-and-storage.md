---
id: sqlite-typing-and-storage
title: "SQLite typing and storage"
objective: "Demonstrate dynamic typing and type affinity in SQLite, and use `STRICT` tables to get the rules you expected."
objectives:
  - "State that SQLite is dynamically typed: a value carries one of five storage classes, and a column only has an affinity."
  - "Predict, by a column's affinity, which class a value is stored as -- when it is coerced and when it is left alone."
  - "Declare a STRICT table to get per-column types and a loud error on a wrong value, and use ANY for the one column whose class must vary."
---

## Dynamic typing and the five storage classes

Most databases give a column a type and reject anything that does not fit it. SQLite does the opposite: the type belongs to the *value*, not the column, and every value is stored as one of five storage classes -- null, integer, real, text or blob. The lab is a single folder `/home/learner/lab/ty` with a driver `ty.py` that opens a database file `ty.db`, probes how SQLite stores a value, and drops its own tables each run so every section stands alone. SQLite needs no server: the whole engine is a library, and `ty.py` uses the one built into Python. The built-in function `typeof()` reports a value's storage class, so you can read a value's type straight back from the engine.

```console runnable
$ python3 ty.py storage
########## storage
SQLite has one type system with five storage classes, and the type belongs to the
value, not the column: typeof() reports a value's storage class.
  typeof(NULL)    = null  -- null
  typeof(1)       = integer -- the integer 1
  typeof(1.5)     = real  -- the real 1.5
  typeof('x')     = text  -- the text 'x'
  typeof(x'3031') = blob  -- the blob x'3031'
a value carries its own type; a column only suggests one. This is dynamic typing.
```

Those five names are the whole type system. A value is one of them from the moment it is written, and `typeof()` names it. A column, as the next section shows, does not have a type in this sense at all -- it has only a preference, called an affinity, for what to turn a value into.

## A column has an affinity, not a type

When you write `create table t (a integer, b varchar(9), ...)`, SQLite does not bind those columns to a type. It reads each declared type *by name* and assigns the column an affinity -- a preferred storage class -- by a short set of rules: a name containing `INT` gets INTEGER affinity; one containing `CHAR`, `CLOB` or `TEXT` gets TEXT; a name that is empty or contains `BLOB` gets no affinity (shown as `none`); one containing `REAL`, `FLOA` or `DOUB` gets REAL; and anything else gets NUMERIC. Insert the *same* text `'7'` into one column of each affinity and watch where it lands:

```console runnable
$ python3 ty.py affinity
########## affinity
a column has an affinity -- a preferred class -- derived from its declared type by
name: INT -> INTEGER, CHAR/CLOB/TEXT -> TEXT, no type or BLOB -> BLOB (none),
REAL/FLOA/DOUB -> REAL, anything else -> NUMERIC. Insert one text '7' into each:
  declared integer     stored 7     as integer
  declared varchar(9)  stored '7'   as text
  declared blob        stored '7'   as text
  declared double      stored 7.0   as real
  declared numeric     stored 7     as integer
the same text lands as a different class in each column: that is affinity at work.
```

One literal, five columns, and the stored class differs in each: the column's affinity, not the value you wrote, decides what it becomes. The rest of the lesson is just the four affinities applied one at a time.

## INTEGER affinity: coerce when it is lossless

A column with INTEGER affinity tries to store every value as an integer, but only when it can do so without losing anything. Text that spells an integer becomes one; a real with no fractional part becomes one; text that is not a number, or a number with a fraction, is left exactly as it arrived.

```console runnable
$ python3 ty.py intcol
########## intcol
INTEGER affinity coerces a value to an integer when it can do so without loss, and
leaves it alone when it cannot:
  inserted '123'   -> stored 123     as integer
  inserted 45.0    -> stored 45      as integer
  inserted 'abc'   -> stored 'abc'   as text
  inserted '12.5'  -> stored 12.5    as real
'123' and 45.0 convert to integers; 'abc' and '12.5' cannot, so they keep their class.
```

`'123'` and `45.0` convert cleanly, so they are stored as integers. `'abc'` is not a number and `'12.5'` would lose its fraction, so SQLite stores them unchanged, as text and as real. Affinity is a preference that yields to losslessness, never a cast that discards data.

## TEXT affinity: store a number as its text form

TEXT affinity runs the same idea the other way. A column declared `text` (or `varchar`, `char`, `clob`) prefers the text class, so a number inserted into it is converted to its textual spelling and stored as text.

```console runnable
$ python3 ty.py textcol
########## textcol
TEXT affinity goes the other way: a number inserted into a TEXT column is stored as
its text form.
  inserted 123       -> stored '123'     as text
  inserted 45.6      -> stored '45.6'    as text
  inserted 'already' -> stored 'already' as text
the column's affinity, not the literal, decides the stored class.
```

`123` becomes the string `'123'`, `45.6` becomes `'45.6'`, and text that was already text is untouched. Again the column's affinity decides: the literal `123` is an integer when you write it, but a text column stores its spelling.

## A column with no affinity keeps every class

Declare a column with no type at all -- `create table t (x)` -- and it gets no affinity. A column with no affinity (the `none` shown earlier for a `blob` column) coerces nothing: every value is stored with exactly the class it arrived as.

```console runnable
$ python3 ty.py anycol
########## anycol
a column with no declared type (BLOB affinity, shown as none) applies no coercion:
every value keeps exactly the class it arrived as.
  a stored value's class: integer
  a stored value's class: text
  a stored value's class: real
  a stored value's class: null
one column, four classes: with no affinity the data is whatever you put in.
```

Four inserts into one column yield four different classes. This is dynamic typing with the preference switched off: the data in the column is whatever you put there, value by value. It is flexible, and it is also why a column can hold a mix you did not intend -- the problem STRICT tables, later, exist to solve.

## NUMERIC affinity: prefer a number, keep what is not one

NUMERIC affinity is the default for a declared type that names no class SQLite recognises -- `numeric`, `decimal`, `money`, `boolean`. It takes text that looks like a number and stores it as a number, preferring integer over real when the value is whole, and leaves non-numeric text as text.

```console runnable
$ python3 ty.py numericcol
########## numericcol
NUMERIC affinity takes a number when the text is one, preferring integer over real
when the value is whole, and keeps text that is not a number:
  inserted '123'   -> stored 123    as integer
  inserted '12.5'  -> stored 12.5   as real
  inserted '3.0'   -> stored 3      as integer
  inserted 'abc'   -> stored 'abc'  as text
'3.0' is whole, so it lands as integer 3; '12.5' stays real; 'abc' stays text.
```

`'123'` is a whole number, so it lands as integer; `'12.5'` has a fraction, so it stays real; `'3.0'` is whole in value, so NUMERIC narrows it to the integer `3`; and `'abc'` is not a number, so it stays text. NUMERIC is the affinity a `decimal` or `boolean` column actually gets, which is worth remembering when you port a schema that declares those types.

## The rowid and INTEGER PRIMARY KEY

Every ordinary table carries a hidden 64-bit integer key called the rowid, the real address of a row. Most of the time you ignore it, but one declaration ties a column of your own to it: a column declared exactly `integer primary key` becomes an *alias* for the rowid rather than a second integer stored beside it.

```console runnable
$ python3 ty.py rowid
########## rowid
every ordinary table has a hidden integer rowid. Declaring a column INTEGER PRIMARY
KEY makes that column an alias for the rowid, not a second integer:
  id=1 rowid=1 v=a  (id and rowid are the same column)
  id=2 rowid=2 v=b  (id and rowid are the same column)
  typeof(id): integer -- always an integer
```

`id` and `rowid` return the same value because they are the same column, and `typeof(id)` is always `integer` -- the one place SQLite does pin a type, because the rowid is an integer by definition. (Declare the key `int primary key`, not `integer`, and you get an ordinary indexed column instead, not a rowid alias: the exact spelling matters here.)

## STRICT tables turn affinity off

Affinity is convenient until a wrong value slips in unconverted and you find text in a column you treated as integer. SQLite 3.37 added STRICT tables for exactly this. Append `strict` to a `create table` and affinity is switched off: each column must be declared as one of the six names `INT`, `INTEGER`, `REAL`, `TEXT`, `BLOB` or `ANY`, and a value that does not fit its declared type is rejected with an error rather than coerced.

```console runnable
$ python3 ty.py strict
########## strict
a STRICT table (SQLite 3.37+) turns affinity off: each column must be declared one of
INT INTEGER REAL TEXT BLOB ANY, and a value that does not fit is rejected.
  insert 5 into a STRICT integer column: ok, stored 5
  insert 'abc' into a STRICT integer column: cannot store TEXT value in INTEGER column st.x
  declare varchar(9) in a STRICT table: unknown datatype for stbad.x: "varchar(9)"
STRICT gives the rules you expected from a typed database: a wrong value is an error.
```

A STRICT integer column takes `5` and refuses `'abc'` with a clear error naming the column; and the table will not even be created with a vague declared type like `varchar(9)`, because STRICT allows only the six exact names. This is the typed-column behaviour you may have expected from the start -- opt into it with one keyword when a column must hold one kind of value.

## ANY: the escape hatch inside a STRICT table

Sometimes one column in an otherwise strict table genuinely must hold values of different classes -- a settings value, a serialised cell. STRICT provides `ANY` for exactly that: inside a STRICT table an `ANY` column keeps SQLite's dynamic typing, storing each value with its own class and coercing nothing.

```console runnable
$ python3 ty.py strictany
########## strictany
inside a STRICT table, the ANY column is the escape hatch: it keeps SQLite's dynamic
typing, storing each value with its own class and never coercing.
  an ANY value's class: integer
  an ANY value's class: text
  an ANY value's class: real
ANY is how a STRICT table holds a column whose type really does vary, on purpose.
```

An integer, a text and a real stored in one `ANY` column keep their three classes. `ANY` is a deliberate, local choice -- the one column where the varying type is the point -- rather than the accidental mix a no-affinity column gives you by default. (Note `ANY` in a STRICT table does not apply NUMERIC-style narrowing: a value is stored exactly as given.)

## The rule

Typing in SQLite comes down to one distinction -- the value has a class, the column has an affinity -- and one opt-in that replaces the affinity with a real type.

```console runnable
$ python3 ty.py rule
########## rule
  SQLite is dynamically typed: a value carries its class, a column only has an affinity
  affinity by declared-type name: INT->INTEGER, TEXT->TEXT, none/BLOB->none, REAL->REAL, else NUMERIC
  affinity coerces only when lossless, so a column's data can still be a mix of classes
  declare a table STRICT to get real per-column types and a loud error on a wrong value
  use ANY inside a STRICT table for the one column whose class is meant to vary
```

Read SQLite as dynamically typed: `typeof()` names a value's class, a column's affinity (set by its declared-type name) coerces a value only when it loses nothing, and a column can therefore hold a mix of classes. When you want the rules a typed database gives you, declare the table `STRICT` and use one of the six exact type names, reaching for `ANY` only where a column's class is meant to vary. The next lesson stays in SQLite and turns from how a value is stored to how the file behaves under concurrent readers and writers: WAL mode, the busy timeout and the synchronous setting.

```quiz
id: q-ty-dynamic
question: "In SQLite, what does `typeof(x)` report, and where does a value's type live?"
options:
  - text: "It reports the value's storage class (null, integer, real, text or blob); the type belongs to the value, not the column."
    correct: true
    explain: "SQLite is dynamically typed: each value carries one of five storage classes, and typeof() reads it back. A column has only an affinity."
  - text: "The column's declared type, which every value in it shares."
    why: "A column's declared type only sets an affinity; different rows in one column can have different storage classes, so typeof() reads the value, not the column."
  - text: "Always `text`, because SQLite stores everything as text."
    why: "SQLite has five distinct storage classes and typeof() distinguishes them; it does not store everything as text."
  - text: "The SQL standard type name, like VARCHAR or DECIMAL."
    why: "typeof() returns one of five storage-class names, not a declared SQL type; SQLite does not bind values to standard type names."
```

```quiz
id: q-ty-affinity
question: "How does SQLite decide a column's affinity from `create table t (b varchar(9))`?"
options:
  - text: "By the declared type's name: `varchar` contains CHAR, which gives TEXT affinity."
    correct: true
    explain: "Affinity comes from substrings of the declared-type name: CHAR/CLOB/TEXT -> TEXT, INT -> INTEGER, REAL/FLOA/DOUB -> REAL, empty or BLOB -> none, anything else -> NUMERIC."
  - text: "By the value inserted; `varchar` means nothing until data arrives."
    why: "Affinity is fixed when the table is created, from the declared-type name, not from the first value inserted."
  - text: "`varchar(9)` means a hard 9-character limit is enforced."
    why: "SQLite ignores the length; varchar(9) gives TEXT affinity and stores text of any length. The number is accepted and discarded."
  - text: "It has no affinity, because varchar is not a SQLite type."
    why: "varchar is not a storage class, but its name contains CHAR, so the column gets TEXT affinity rather than none."
```

```quiz
id: q-ty-intcol
question: "You insert the text `'123'` and the real `45.0` into a column with INTEGER affinity. What is stored?"
options:
  - text: "Both are stored as the integer class, because each converts to an integer without losing anything."
    correct: true
    explain: "INTEGER affinity coerces a value to integer only when lossless: '123' spells an integer and 45.0 has no fractional part, so both become integers."
  - text: "`'123'` stays text and `45.0` stays real; affinity never changes a literal's class."
    why: "INTEGER affinity does change the class when the conversion is lossless, so both '123' and 45.0 are stored as integers."
  - text: "Both are rejected, because the column expects integer literals only."
    why: "A non-STRICT column rejects nothing; it coerces when it can. Both values are accepted and stored as integers."
  - text: "`'123'` becomes an integer but `45.0` is rejected as a non-integer."
    why: "45.0 is not rejected; its fractional part is zero, so it converts losslessly to the integer 45."
```

```quiz
id: q-ty-nocoerce
question: "Into that same INTEGER-affinity column you insert `'abc'` and `'12.5'`. What happens?"
options:
  - text: "`'abc'` stays text and `'12.5'` stays real; neither converts to an integer without loss, so both are stored unchanged."
    correct: true
    explain: "Affinity coerces only when lossless. 'abc' is not a number and '12.5' has a fraction that would be lost, so SQLite leaves each in its own class."
  - text: "Both are stored as integers -- `'abc'` as 0 and `'12.5'` as 12."
    why: "SQLite does not silently truncate or zero a value; when the conversion would lose data it keeps the original class, so 'abc' stays text and '12.5' stays real."
  - text: "Both raise an error, because they are not integers."
    why: "A non-STRICT column does not error; it keeps the value in its original class when it cannot convert losslessly."
  - text: "`'12.5'` becomes 12 and `'abc'` becomes text."
    why: "'12.5' is not rounded to 12; rounding would lose its fraction, so it is kept as a real value unchanged."
```

```quiz
id: q-ty-textcol
question: "You insert the integer literal `123` into a column with TEXT affinity. What is stored, and as what class?"
options:
  - text: "The string `'123'`, with class text -- TEXT affinity converts a number to its text form."
    correct: true
    explain: "TEXT affinity prefers the text class, so a number inserted into the column is stored as its textual spelling, class text."
  - text: "The integer `123`, class integer, unchanged."
    why: "TEXT affinity converts the number to text; the stored value is the string '123' with class text, not an integer."
  - text: "It is rejected, because 123 is not a string literal."
    why: "Nothing is rejected; TEXT affinity converts the number to its text form and stores it."
  - text: "A blob, because SQLite stores all numbers in a text column as blobs."
    why: "The value is stored as text, not as a blob; TEXT affinity yields the text class."
```

```quiz
id: q-ty-numeric
question: "A column with NUMERIC affinity receives the text `'3.0'`. What class is stored?"
options:
  - text: "Integer -- NUMERIC prefers a number and narrows a whole-valued real to an integer, so `'3.0'` becomes `3`."
    correct: true
    explain: "NUMERIC takes numeric text as a number and prefers integer when the value is whole; 3.0 is whole, so it is stored as the integer 3."
  - text: "Real `3.0`, because the literal was written with a decimal point."
    why: "NUMERIC narrows a whole-valued number to integer regardless of how it was spelled, so '3.0' is stored as the integer 3, not real."
  - text: "Text `'3.0'`, because NUMERIC leaves text alone."
    why: "NUMERIC leaves only non-numeric text alone; '3.0' is a number, so it is converted, and being whole it becomes the integer 3."
  - text: "It is rejected as ambiguous."
    why: "Nothing is rejected; NUMERIC resolves '3.0' to the integer 3."
```

```quiz
id: q-ty-rowid
question: "What does declaring a column `integer primary key` do in an ordinary SQLite table?"
options:
  - text: "It makes that column an alias for the table's hidden integer rowid, not a separate stored integer."
    correct: true
    explain: "A column declared exactly `integer primary key` becomes an alias for the rowid; id and rowid are then the same value, and its class is always integer."
  - text: "It creates a second integer column indexed separately from the rowid."
    why: "`integer primary key` does not add a separate column; it aliases the existing rowid, so id and rowid are one and the same."
  - text: "It has the same effect as `int primary key`."
    why: "The spelling matters: `int primary key` is an ordinary indexed column, while only the exact `integer primary key` aliases the rowid."
  - text: "It forces every value in the column to be unique text."
    why: "The column is an integer rowid alias, not text; uniqueness of the rowid is inherent, but the class is integer."
```

```quiz
id: q-ty-strict
question: "In a table created with `strict`, you insert the text `'abc'` into a column declared `integer`. What happens?"
options:
  - text: "The insert is rejected with an error: a STRICT table stores no value that does not fit its column's declared type."
    correct: true
    explain: "STRICT turns affinity off and enforces the declared type, so 'abc' into an integer column is an error rather than a stored text value."
  - text: "`'abc'` is stored as text, because SQLite always keeps dynamic typing."
    why: "STRICT tables switch dynamic typing off for their typed columns; a value that does not fit is rejected, not stored as text."
  - text: "`'abc'` is coerced to the integer 0."
    why: "STRICT does not coerce; it rejects the value with an error instead of turning it into 0."
  - text: "The table could not have been created, because integer is not a valid STRICT type."
    why: "`integer` is one of the six exact type names STRICT allows, so the table is created; the insert of 'abc' is what fails."
```

```quiz
id: q-ty-strictany
question: "Why would you declare a column `any` inside a STRICT table?"
options:
  - text: "To keep dynamic typing for that one column, letting it store values of different classes while the rest of the table stays strictly typed."
    correct: true
    explain: "ANY is STRICT's escape hatch: an ANY column coerces nothing and stores each value with its own class, for the one column whose type is meant to vary."
  - text: "Because STRICT tables require every column to be declared `any`."
    why: "STRICT allows six type names; ANY is only one of them and is used deliberately for a column whose class varies, not required for all columns."
  - text: "To make the column reject every value, since ANY matches nothing."
    why: "ANY matches every value, not none; it stores each with its own class rather than rejecting anything."
  - text: "To apply NUMERIC narrowing to whatever is stored."
    why: "ANY applies no coercion at all, NUMERIC narrowing included; a value is stored exactly as given."
```

## Practical tasks

```task
id: ty-t1
title: "Storage classes and affinity"
folder: /home/learner/lab/ty-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/ty-t1
  rm -rf $W; mkdir -p $W; cd $W
  cp /var/tmp/ty.py $W/ty.py
  echo "setup done"
goal: |
  A folder with `ty.py` is ready; the driver opens its own `ty.db` and probes how SQLite stores a value. Record the storage classes, the affinity rule, and the two affinities that convert a value.
  storage.txt: the five storage classes, each read back with typeof().
  affinity.txt: one text '7' into five columns, and the class each affinity stores it as.
  intcol.txt: INTEGER affinity converting '123' and 45.0 but not 'abc' or '12.5'.
  textcol.txt: TEXT affinity storing the numbers 123 and 45.6 as text.
hints:
  - 'The subcommands are storage, affinity, intcol and textcol, one per file.'
  - 'A value carries its own storage class; typeof() reports it.'
  - 'Affinity is read from the declared-type name: INT -> INTEGER, CHAR/CLOB/TEXT -> TEXT, REAL/FLOA/DOUB -> REAL, empty or BLOB -> none, else NUMERIC.'
  - 'INTEGER and NUMERIC affinity coerce a value only when nothing is lost; TEXT affinity stores a number as its spelling.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/ty-t1
  W=/home/learner/lab/ty-t1
  echo "=== the five storage classes a value can have" > $W/storage.txt
  python3 ty.py storage >> $W/storage.txt
  echo "=== a column's affinity is read from its declared type name" > $W/affinity.txt
  python3 ty.py affinity >> $W/affinity.txt
  echo "=== INTEGER affinity coerces only when it is lossless" > $W/intcol.txt
  python3 ty.py intcol >> $W/intcol.txt
  echo "=== TEXT affinity stores a number as its text form" > $W/textcol.txt
  python3 ty.py textcol >> $W/textcol.txt
  cd $W
  for F in storage.txt affinity.txt intcol.txt textcol.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' storage.txt affinity.txt intcol.txt textcol.txt
  ls -1 storage.txt affinity.txt intcol.txt textcol.txt
checks:
  - name: "the five storage classes a value can have"
    run: cd /home/learner/lab/ty-t1 && test -s storage.txt && cat storage.txt
    expect: |
      === the five storage classes a value can have
      ########## storage
      SQLite has one type system with five storage classes, and the type belongs to the
      value, not the column: typeof() reports a value's storage class.
        typeof(NULL)    = null  -- null
        typeof(1)       = integer -- the integer 1
        typeof(1.5)     = real  -- the real 1.5
        typeof('x')     = text  -- the text 'x'
        typeof(x'3031') = blob  -- the blob x'3031'
      a value carries its own type; a column only suggests one. This is dynamic typing.
  - name: "a column's affinity is read from its declared type name"
    run: cd /home/learner/lab/ty-t1 && test -s affinity.txt && cat affinity.txt
    expect: |
      === a column's affinity is read from its declared type name
      ########## affinity
      a column has an affinity -- a preferred class -- derived from its declared type by
      name: INT -> INTEGER, CHAR/CLOB/TEXT -> TEXT, no type or BLOB -> BLOB (none),
      REAL/FLOA/DOUB -> REAL, anything else -> NUMERIC. Insert one text '7' into each:
        declared integer     stored 7     as integer
        declared varchar(9)  stored '7'   as text
        declared blob        stored '7'   as text
        declared double      stored 7.0   as real
        declared numeric     stored 7     as integer
      the same text lands as a different class in each column: that is affinity at work.
  - name: "INTEGER affinity coerces only when it is lossless"
    run: cd /home/learner/lab/ty-t1 && test -s intcol.txt && cat intcol.txt
    expect: |
      === INTEGER affinity coerces only when it is lossless
      ########## intcol
      INTEGER affinity coerces a value to an integer when it can do so without loss, and
      leaves it alone when it cannot:
        inserted '123'   -> stored 123     as integer
        inserted 45.0    -> stored 45      as integer
        inserted 'abc'   -> stored 'abc'   as text
        inserted '12.5'  -> stored 12.5    as real
      '123' and 45.0 convert to integers; 'abc' and '12.5' cannot, so they keep their class.
  - name: "TEXT affinity stores a number as its text form"
    run: cd /home/learner/lab/ty-t1 && test -s textcol.txt && cat textcol.txt
    expect: |
      === TEXT affinity stores a number as its text form
      ########## textcol
      TEXT affinity goes the other way: a number inserted into a TEXT column is stored as
      its text form.
        inserted 123       -> stored '123'     as text
        inserted 45.6      -> stored '45.6'    as text
        inserted 'already' -> stored 'already' as text
      the column's affinity, not the literal, decides the stored class.
```

```task
id: ty-t2
title: "Coercion, no affinity, and the rowid"
folder: /home/learner/lab/ty-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/ty-t2
  rm -rf $W; mkdir -p $W; cd $W
  cp /var/tmp/ty.py $W/ty.py
  echo "setup done"
goal: |
  The same driver is ready in this folder. Record NUMERIC narrowing, a no-affinity column, the affinity a declared type actually gets, and the rowid alias.
  numeric.txt: NUMERIC affinity on '123', '12.5', '3.0' and 'abc'.
  anycol.txt: four values in one typeless column keeping four classes.
  declared.txt: five declared type names and the class a probe '9' lands as in each.
  rowid.txt: an `integer primary key` column reading equal to the rowid.
hints:
  - 'The subcommands are numericcol, anycol, declared and rowid, one per file.'
  - 'NUMERIC narrows a whole-valued number to integer: ''3.0'' becomes 3, while ''12.5'' stays real and ''abc'' stays text.'
  - 'A column declared with no type has no affinity, so it coerces nothing.'
  - '`money` and `boolean` are not storage-class names, so both get NUMERIC affinity.'
  - 'A column declared exactly `integer primary key` aliases the hidden rowid.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/ty-t2
  W=/home/learner/lab/ty-t2
  echo "=== NUMERIC affinity prefers a number and narrows a whole real" > $W/numeric.txt
  python3 ty.py numericcol >> $W/numeric.txt
  echo "=== a column with no affinity keeps every value's own class" > $W/anycol.txt
  python3 ty.py anycol >> $W/anycol.txt
  echo "=== the declared type name, and the class a probe lands as" > $W/declared.txt
  python3 ty.py declared >> $W/declared.txt
  echo "=== INTEGER PRIMARY KEY is an alias for the rowid" > $W/rowid.txt
  python3 ty.py rowid >> $W/rowid.txt
  cd $W
  for F in numeric.txt anycol.txt declared.txt rowid.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' numeric.txt anycol.txt declared.txt rowid.txt
  ls -1 numeric.txt anycol.txt declared.txt rowid.txt
checks:
  - name: "NUMERIC affinity prefers a number and narrows a whole real"
    run: cd /home/learner/lab/ty-t2 && test -s numeric.txt && cat numeric.txt
    expect: |
      === NUMERIC affinity prefers a number and narrows a whole real
      ########## numericcol
      NUMERIC affinity takes a number when the text is one, preferring integer over real
      when the value is whole, and keeps text that is not a number:
        inserted '123'   -> stored 123    as integer
        inserted '12.5'  -> stored 12.5   as real
        inserted '3.0'   -> stored 3      as integer
        inserted 'abc'   -> stored 'abc'  as text
      '3.0' is whole, so it lands as integer 3; '12.5' stays real; 'abc' stays text.
  - name: "a column with no affinity keeps every value's own class"
    run: cd /home/learner/lab/ty-t2 && test -s anycol.txt && cat anycol.txt
    expect: |
      === a column with no affinity keeps every value's own class
      ########## anycol
      a column with no declared type (BLOB affinity, shown as none) applies no coercion:
      every value keeps exactly the class it arrived as.
        a stored value's class: integer
        a stored value's class: text
        a stored value's class: real
        a stored value's class: null
      one column, four classes: with no affinity the data is whatever you put in.
  - name: "the declared type name, and the class a probe lands as"
    run: cd /home/learner/lab/ty-t2 && test -s declared.txt && cat declared.txt
    expect: |
      === the declared type name, and the class a probe lands as
      ########## declared
      pragma table_info shows the declared type you wrote; the affinity is SQLite's reading
      of that name, which you see in how a probe value is stored:
        declared INT         probe '9' stored as integer (affinity INTEGER)
        declared character(5) probe '9' stored as text    (affinity TEXT)
        declared clob        probe '9' stored as text    (affinity TEXT)
        declared floating    probe '9' stored as real    (affinity REAL)
        declared money       probe '9' stored as integer (affinity NUMERIC)
      money is not a number name to SQLite, so it reads NUMERIC; floating matches FLOA -> REAL.
  - name: "INTEGER PRIMARY KEY is an alias for the rowid"
    run: cd /home/learner/lab/ty-t2 && test -s rowid.txt && cat rowid.txt
    expect: |
      === INTEGER PRIMARY KEY is an alias for the rowid
      ########## rowid
      every ordinary table has a hidden integer rowid. Declaring a column INTEGER PRIMARY
      KEY makes that column an alias for the rowid, not a second integer:
        id=1 rowid=1 v=a  (id and rowid are the same column)
        id=2 rowid=2 v=b  (id and rowid are the same column)
        typeof(id): integer -- always an integer
```

```task
id: ty-t3
title: "STRICT tables and the rule"
folder: /home/learner/lab/ty-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/ty-t3
  rm -rf $W; mkdir -p $W; cd $W
  cp /var/tmp/ty.py $W/ty.py
  echo "setup done"
goal: |
  The driver is ready here too. Record what STRICT enforces, the ANY escape hatch, a side-by-side of plain against STRICT, and the rule.
  strict.txt: a STRICT integer column taking 5, refusing 'abc', and refusing a vague declared type.
  strictany.txt: an ANY column in a STRICT table keeping three classes.
  compare.txt: '42' and 'abc' into a plain integer column and a STRICT one.
  rule.txt: the one-distinction rule for SQLite typing.
hints:
  - 'The subcommands are strict, strictany, compare and rule, one per file.'
  - 'A STRICT table allows only the six exact type names INT, INTEGER, REAL, TEXT, BLOB and ANY.'
  - 'A value that does not fit a STRICT column''s type is rejected with an error, not coerced.'
  - 'An ANY column keeps dynamic typing: each value is stored with its own class.'
  - 'The plain column coerces ''42'' to 42 and keeps ''abc'' as text; the STRICT column takes 42 and refuses ''abc''.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/ty-t3
  W=/home/learner/lab/ty-t3
  echo "=== a STRICT table rejects a value that does not fit" > $W/strict.txt
  python3 ty.py strict >> $W/strict.txt
  echo "=== ANY keeps dynamic typing inside a STRICT table" > $W/strictany.txt
  python3 ty.py strictany >> $W/strictany.txt
  echo "=== the same inserts into a plain column and a STRICT one" > $W/compare.txt
  python3 ty.py compare >> $W/compare.txt
  echo "=== the rule for typing and storage in SQLite" > $W/rule.txt
  python3 ty.py rule >> $W/rule.txt
  cd $W
  for F in strict.txt strictany.txt compare.txt rule.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' strict.txt strictany.txt compare.txt rule.txt
  ls -1 strict.txt strictany.txt compare.txt rule.txt
checks:
  - name: "a STRICT table rejects a value that does not fit"
    run: cd /home/learner/lab/ty-t3 && test -s strict.txt && cat strict.txt
    expect: |
      === a STRICT table rejects a value that does not fit
      ########## strict
      a STRICT table (SQLite 3.37+) turns affinity off: each column must be declared one of
      INT INTEGER REAL TEXT BLOB ANY, and a value that does not fit is rejected.
        insert 5 into a STRICT integer column: ok, stored 5
        insert 'abc' into a STRICT integer column: cannot store TEXT value in INTEGER column st.x
        declare varchar(9) in a STRICT table: unknown datatype for stbad.x: "varchar(9)"
      STRICT gives the rules you expected from a typed database: a wrong value is an error.
  - name: "ANY keeps dynamic typing inside a STRICT table"
    run: cd /home/learner/lab/ty-t3 && test -s strictany.txt && cat strictany.txt
    expect: |
      === ANY keeps dynamic typing inside a STRICT table
      ########## strictany
      inside a STRICT table, the ANY column is the escape hatch: it keeps SQLite's dynamic
      typing, storing each value with its own class and never coercing.
        an ANY value's class: integer
        an ANY value's class: text
        an ANY value's class: real
      ANY is how a STRICT table holds a column whose type really does vary, on purpose.
  - name: "the same inserts into a plain column and a STRICT one"
    run: cd /home/learner/lab/ty-t3 && test -s compare.txt && cat compare.txt
    expect: |
      === the same inserts into a plain column and a STRICT one
      ########## compare
      the same two inserts, into a plain integer column and a STRICT one, side by side:
        insert '42'   plain -> 42 (integer)       strict -> 42 (integer)
        insert 'abc'  plain -> 'abc' (text)       strict -> rejected: cannot store TEXT value in INTEGER column cp_strict.x
      the plain column swallows '42' as 42 and 'abc' as text; STRICT takes 42 and refuses 'abc'.
  - name: "the rule for typing and storage in SQLite"
    run: cd /home/learner/lab/ty-t3 && test -s rule.txt && cat rule.txt
    expect: |
      === the rule for typing and storage in SQLite
      ########## rule
        SQLite is dynamically typed: a value carries its class, a column only has an affinity
        affinity by declared-type name: INT->INTEGER, TEXT->TEXT, none/BLOB->none, REAL->REAL, else NUMERIC
        affinity coerces only when lossless, so a column's data can still be a mix of classes
        declare a table STRICT to get real per-column types and a loud error on a wrong value
        use ANY inside a STRICT table for the one column whose class is meant to vary
```
