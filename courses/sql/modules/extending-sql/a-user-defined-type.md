---
id: a-user-defined-type
title: "A user defined type"
summary: "A base type with a representation of its own, built from a shell type and two C functions, with every catalog row it produces read back and every operation it cannot do yet shown refusing."
minutes: 45
objectives:
  - "Write the input and output functions of a base type in C and compile them into a shared library"
  - "Break the circle between a type and its functions with a shell type"
  - "Read the pg_type row of a type you defined and say what each of its fourteen behaviour columns decides"
  - "Explain why the server can read a library from one directory and not another"
  - "Name the six operations a new base type refuses, and the two ways to work around each"
  - "Say what a binary send and receive pair is for and prove both are being used"
---

The lesson before this one made the claim and measured it: the server's types and functions and operators are rows in tables, and the tables are open. It also found the one place where they are not quite open from SQL, which is the input function of a base type, because its argument is a C string and the server will not let a SQL function take one.

So this lesson is the exception done properly. A base type with a representation of its own, from the C source to the catalog row to the first table that has a column of it. Nothing here is a wrapper around something that already exists: the twelve bytes are ours, the text form is ours, and the two functions that convert between them are ours.

The type is a three part version number, the kind a package manager prints. It is a good subject for two reasons. It has an obvious representation, which is three integers, so there is no arguing about the bytes, and every module in [[the-supplied-modules]] that brought a type of its own brought one the same way. And it has an obvious order that text does not give you, which is the thing the last section of this lesson measures in all three engines.

The lab is a directory under the temporary filesystem with the C source in it, built and dropped on the way through, beside the course MySQL and a SQLite file.

## Three files to start with

```console runnable
$ /bin/ls -1
dev-role.sql
nomagic.c
semver.c
```

The source is one file of a hundred and seventeen lines.

```console runnable
$ wc -l semver.c
117 semver.c
```

The second file is four lines of C that exist to fail, and the third is two statements that make a role, which the section on who may do this needs.

## What the top of the file says

```console runnable
$ sed -n '1,7p' semver.c
#include "postgres.h"

#include "fmgr.h"
#include "libpq/pqformat.h"
#include "utils/builtins.h"

PG_MODULE_MAGIC;
```

The first include has to be first and has to be there. It brings in the server's own definitions of what an integer is and what a pointer is and what the error reporting machinery looks like, and almost everything else in the server's headers assumes it has already been read.

The next three are the ones this file needs. The function manager header is what makes a C function callable from SQL. The protocol header is for the binary pair in the second half of the file. The builtins header is for one string function.

The last line is the magic block. It expands to a function the server calls as soon as it has opened the library, which returns a structure describing the version the library was built against and a handful of compile time choices such as the block size and whether integers are sixty four bits. The server compares that structure with its own and refuses the library if they differ. A library without the line is refused outright, which the section after next shows.

## Twelve bytes, and a function that makes one

```console runnable
$ sed -n '9,25p' semver.c
typedef struct Semver
{
    int32 major;
    int32 minor;
    int32 patch;
} Semver;

static Semver *
semver_make(int32 a, int32 b, int32 c)
{
    Semver *v = (Semver *) palloc(sizeof(Semver));

    v->major = a;
    v->minor = b;
    v->patch = c;
    return v;
}
```

That is the representation. Three signed thirty two bit integers, which is twelve bytes, with no padding because they are all the same width and already aligned.

The helper under it allocates one and fills it in. The allocation is not malloc but palloc, which allocates from the memory context the server is currently running in. That matters more than it looks: a value returned from a function is read by the caller and then forgotten, and the server frees the whole context at the end of the statement or the row rather than freeing individual values. A C function in the server almost never frees anything, and getting that wrong is a leak that lasts as long as the query, which is the first thing [[server-programming-in-c]] is about.

## The input function

```console runnable
$ sed -n '27,46p' semver.c
PG_FUNCTION_INFO_V1(semver_in);

Datum
semver_in(PG_FUNCTION_ARGS)
{
    char *str = PG_GETARG_CSTRING(0);
    int a, b, c, n = 0;

    if (sscanf(str, "%d.%d.%d%n", &a, &b, &c, &n) != 3 || str[n] != '\0')
        ereport(ERROR,
                (errcode(ERRCODE_INVALID_TEXT_REPRESENTATION),
                 errmsg("invalid input syntax for type semver: %s", str)));

    if (a < 0 || b < 0 || c < 0)
        ereport(ERROR,
                (errcode(ERRCODE_INVALID_TEXT_REPRESENTATION),
                 errmsg("semver parts must not be negative: %s", str)));

    PG_RETURN_POINTER(semver_make(a, b, c));
}
```

This is the function that cannot be written in SQL. Its argument is a C string, which is a pointer to bytes with a zero at the end, and it returns a pointer to twelve bytes.

The macro on the first line is what makes it callable. It emits a small function named after this one with a prefix, which the server calls to find out which calling convention the real function uses. The grep at the end of this section shows all six of them.

The body is a parse and two checks. The scan reads three integers separated by dots and records how many characters it consumed, and the two conditions after it are the two ways the input can be wrong: the scan did not produce three numbers, or it did but there is something after them. The second check is the one people leave out, and leaving it out means a version with a word on the end is accepted and silently truncated.

The error call is the server's own, which is why the refusals later in this lesson look exactly like the server's refusals for a built in type. The code names the condition, which is what a client library turns into an exception class, and the message is one line with no capital letter and no full stop, which is the server's convention.

The negative check is the second refusal. It is a condition on the value rather than on the text, which is the kind of thing a type can enforce and a column cannot, because every path into the type goes through this function.

## The output function

```console runnable
$ sed -n '48,56p' semver.c
PG_FUNCTION_INFO_V1(semver_out);

Datum
semver_out(PG_FUNCTION_ARGS)
{
    Semver *v = (Semver *) PG_GETARG_POINTER(0);

    PG_RETURN_CSTRING(psprintf("%d.%d.%d", v->major, v->minor, v->patch));
}
```

Nine lines, and the mirror of the input function. It takes twelve bytes and returns a C string.

The string is built with the server's own formatting function, which allocates in the current memory context the way palloc does, so the caller reads it and nobody frees it.

These two functions are the type. Everything else in this lesson is a row in a table, and every one of those rows could be written by somebody else later. These two are the only part of the arrangement that has to be compiled, and they are the only part this module could not have done from SQL.

## The binary pair

```console runnable
$ sed -n '58,84p' semver.c
PG_FUNCTION_INFO_V1(semver_recv);

Datum
semver_recv(PG_FUNCTION_ARGS)
{
    StringInfo buf = (StringInfo) PG_GETARG_POINTER(0);
    int32 a = pq_getmsgint(buf, 4);
    int32 b = pq_getmsgint(buf, 4);
    int32 c = pq_getmsgint(buf, 4);

    PG_RETURN_POINTER(semver_make(a, b, c));
}

PG_FUNCTION_INFO_V1(semver_send);

Datum
semver_send(PG_FUNCTION_ARGS)
{
    Semver *v = (Semver *) PG_GETARG_POINTER(0);
    StringInfoData buf;

    pq_begintypsend(&buf);
    pq_sendint32(&buf, v->major);
    pq_sendint32(&buf, v->minor);
    pq_sendint32(&buf, v->patch);
    PG_RETURN_BYTEA_P(pq_endtypsend(&buf));
}
```

The same conversion again for the binary protocol. The receive function takes an internal pointer to the message buffer the server is reading from and pulls three four byte integers out of it, and the send function writes three back.

The two are optional. A type with no receive and send works perfectly well, and the section on filling a column in later shows what happens without them. What they buy is the binary mode of the wire protocol and of the copy command, which is what the section after the first table measures.

They also decide what the binary form is. The protocol says nothing about what twelve bytes mean, so these two functions are the whole definition, and writing a value with one server and reading it with another works exactly as long as both use the same pair.

```console runnable
$ grep -n 'PG_FUNCTION_INFO_V1' semver.c
27:PG_FUNCTION_INFO_V1(semver_in);
48:PG_FUNCTION_INFO_V1(semver_out);
58:PG_FUNCTION_INFO_V1(semver_recv);
71:PG_FUNCTION_INFO_V1(semver_send);
98:PG_FUNCTION_INFO_V1(semver_cmp);
109:PG_FUNCTION_INFO_V1(semver_major);
```

Six functions declared for SQL, which is the pair for text, the pair for binary, a comparison the next lesson will need, and one accessor.

## Compiling it

```console runnable
$ pg_config --includedir-server
/usr/include/postgresql/18/server
```

The server's own headers are in a directory of their own, which belongs to the development package rather than the server package. A machine with a server on it does not necessarily have these.

```console runnable
$ gcc -O2 -fPIC -shared -I "$(pg_config --includedir-server)" -o semver.so semver.c && echo built
built
```

One command. Position independent code because it is going into a shared library, shared because that is what it is, and the include directory because the headers are not on the default search path.

There is no linking against the server. The symbols the library uses, which is palloc and ereport and psprintf and the protocol functions, are all in the server binary itself, and they are resolved when the server loads the library rather than now. That is why a library that compiles cleanly can still fail to load, and the SQLite section at the end of this lesson is exactly that failure.

```console runnable
$ stat -c '%a %U:%G %n' semver.so
755 learner:learner semver.so
```

```console runnable
$ nm -D --defined-only semver.so | grep ' T ' | awk '{print $3}' | sort | tr '\n' ' '
Pg_magic_func pg_finfo_semver_cmp pg_finfo_semver_in pg_finfo_semver_major pg_finfo_semver_out pg_finfo_semver_recv pg_finfo_semver_send semver_cmp semver_in semver_major semver_out semver_recv semver_send 
```

Thirteen symbols. Six are the functions from the source, six are the information functions the macro emitted, and the thirteenth is the magic block.

## What a library without the magic block gets

```console runnable
$ cat nomagic.c
#include "postgres.h"
#include "fmgr.h"

PG_FUNCTION_INFO_V1(nm_one);

Datum
nm_one(PG_FUNCTION_ARGS)
{
    PG_RETURN_INT32(1);
}
```

```console runnable
$ gcc -O2 -fPIC -shared -I "$(pg_config --includedir-server)" -o nomagic.so nomagic.c && echo built
built
```

It compiles. There is nothing wrong with it as C.

```console runnable
$ psql -w -X -d learner -c "create function nm_one() returns int as '/var/tmp/semver-lab/nomagic', 'nm_one' language c"
ERROR:  incompatible library "/var/tmp/semver-lab/nomagic.so": missing magic block
HINT:  Extension libraries are required to use the PG_MODULE_MAGIC macro.
```

The refusal is not about the function or the symbol, both of which are fine. It is the server opening the library, looking for the magic block, and not finding it. The hint says what to add.

This is the check that stops a library built against one major version from being loaded into another, where every structure the library knows about might have a different shape. The failure it prevents is not an error message but a crash.

## Where the library may live

```console runnable
$ cp semver.so ~/semver.so
```

```console runnable
$ stat -c '%a %n' /home/learner
750 /home/learner
```

```console runnable
$ psql -w -X -d learner -c "create function nm_one() returns int as '/home/learner/semver', 'nm_one' language c"
ERROR:  could not access file "/home/learner/semver": Permission denied
```

The library is readable by everybody and the server still cannot open it. The directory above it is not the problem either. The problem is two levels up: a home directory on this machine is readable only by its owner and the group, and the server is neither.

That is the whole explanation. The server is a process running as another account, and a path that works when you type it works because you are you. The file must be somewhere the server's account can traverse, which is why the lab for this lesson is under the temporary filesystem rather than in a home directory.

```console runnable
$ rm -f /home/learner/semver.so
```

## A shell, then two functions, then the type

```console runnable
$ psql -w -X -d learner -c "create type ut_semver"
CREATE TYPE
```

The shell type from the lesson before this one. It is a row in the type table with the defined flag false, and it exists so that the next two statements have something to name.

```console runnable
$ psql -w -X -d learner -c "create function ut_semver_in(cstring) returns ut_semver as '/var/tmp/semver-lab/semver', 'semver_in' language c immutable strict"
NOTICE:  return type ut_semver is only a shell
CREATE FUNCTION
```

```console runnable
$ psql -w -X -d learner -c "create function ut_semver_out(ut_semver) returns cstring as '/var/tmp/semver-lab/semver', 'semver_out' language c immutable strict"
NOTICE:  argument type ut_semver is only a shell
LINE 1: create function ut_semver_out(ut_semver) returns cstring as ...
                                      ^
CREATE FUNCTION
```

```console runnable
$ psql -w -X -d learner -c "create function ut_semver_recv(internal) returns ut_semver as '/var/tmp/semver-lab/semver', 'semver_recv' language c immutable strict"
NOTICE:  return type ut_semver is only a shell
CREATE FUNCTION
```

```console runnable
$ psql -w -X -d learner -c "create function ut_semver_send(ut_semver) returns bytea as '/var/tmp/semver-lab/semver', 'semver_send' language c immutable strict"
NOTICE:  argument type ut_semver is only a shell
LINE 1: create function ut_semver_send(ut_semver) returns bytea as '...
                                       ^
CREATE FUNCTION
```

Four functions, and a notice on each one saying the type is only a shell. The notice is not a warning that something is wrong. It is the server saying it has accepted a signature naming a type that cannot be used yet, which is exactly what we want, and it is how the circle is broken: each function names the type, the type will name two of the functions, and the shell lets the first half happen before the second.

```console runnable
$ psql -w -X -d learner -c "create type ut_semver (internallength = 12, input = ut_semver_in, output = ut_semver_out, receive = ut_semver_recv, send = ut_semver_send, alignment = int4, storage = plain)"
CREATE TYPE
```

That statement is the type. It names the four functions, says the representation is twelve bytes, says where the next column starts, and says a value is never compressed or moved out of line.

The length and the alignment and the storage have to agree with the C. Twelve bytes is what the structure is, the four byte alignment is what three integers need, and plain storage is the only thing a fixed width type may have. Getting the length wrong is not an error the server can catch, because the server has no way to know what the structure is, so it would read the wrong number of bytes and the consequences would be whatever happened to be next in memory.

```console runnable
$ psql -w -X -d learner -c "select '1.2.3'::ut_semver"
 ut_semver 
-----------
 1.2.3
(1 row)
```

That is the input function running, twelve bytes being stored, and the output function running, in one statement.

```console runnable
$ psql -w -X -d learner -c "\dT+ ut_semver"
                                        List of data types
 Schema |   Name    | Internal name | Size | Elements |  Owner  | Access privileges | Description 
--------+-----------+---------------+------+----------+---------+-------------------+-------------
 public | ut_semver | ut_semver     | 12   |          | learner |                   | 
(1 row)
```

## The row the server now has

```console runnable
$ psql -w -X -d learner -x -c "select typname, typlen, typbyval, typtype, typcategory, typispreferred, typisdefined, typdelim, typrelid, typelem, typarray <> 0 as has_array, typalign, typstorage, typnotnull, typbasetype, typtypmod, typndims, typcollation from pg_type where typname = 'ut_semver'"
-[ RECORD 1 ]--+----------
typname        | ut_semver
typlen         | 12
typbyval       | f
typtype        | b
typcategory    | U
typispreferred | f
typisdefined   | t
typdelim       | ,
typrelid       | 0
typelem        | 0
has_array      | t
typalign       | i
typstorage     | p
typnotnull     | f
typbasetype    | 0
typtypmod      | -1
typndims       | 0
typcollation   | 0
```

Eighteen of the thirty two columns that [[the-catalogs]] goes through one at a time, and every one of them was decided by that one statement or defaulted.

The length of twelve and the by value flag of false go together: a value that does not fit in a register is passed as a pointer, and the cutoff on this machine is eight bytes. The kind is b for base, which is the thing this lesson is about and the thing the lesson before it could not do from SQL.

The category is U for user defined, which is the default and the right answer here. A category is what the parser uses to break ties when it is choosing between candidate functions, and U says this type is not a number or a string or a date, so it will never be the target of an implicit conversion from one of those. The preferred flag is false, and there is nothing in category U to be preferred over.

The defined flag is true now, which is the one column that changed when the second create statement ran. The delimiter is the character that separates elements of an array of this type. The relation id is zero because this is not a composite, and the element type is zero because it is not an array. The array flag is true, which is the array type that arrived without being asked for, and the section after next reads it.

The alignment is i for four bytes and the storage is p for plain, both from the statement. The not null flag and the base type and the type modifier and the dimensions are all the columns a domain would use, and the collation is zero because twelve bytes have no collation.

```console runnable
$ psql -w -X -d learner -c "select typinput::regproc, typoutput::regproc, typreceive::regproc, typsend::regproc, typanalyze::regproc, typsubscript::regproc from pg_type where typname = 'ut_semver'"
   typinput   |   typoutput   |   typreceive   |    typsend     | typanalyze | typsubscript 
--------------+---------------+----------------+----------------+------------+--------------
 ut_semver_in | ut_semver_out | ut_semver_recv | ut_semver_send | -          | -
(1 row)
```

The four names, and two dashes. The analyze function is what the statistics collector would call to build statistics for a column of this type, and a dash means it uses the generic one, which can count distinct values and find the most common ones as soon as there is an equality operator to compare with. The subscript function is what would make a value of this type subscriptable, which is how an array and a json value both work, and a dash means ours is not.

```console runnable
$ psql -w -X -d learner -c "select typname, typlen, typbyval, typalign, typstorage from pg_type where typname in ('ut_semver','int4','text') order by typname"
  typname  | typlen | typbyval | typalign | typstorage 
-----------+--------+----------+----------+------------
 int4      |      4 | t        | i        | p
 text      |     -1 | f        | i        | x
 ut_semver |     12 | f        | i        | p
(3 rows)
```

Three types side by side. The integer is four bytes and passed by value. Text is variable width, which is what the minus one means, and its storage is x, which says a long value may be compressed and moved out of line. Ours is fixed width and plain, which is the simple case, and the only one where the length in the type row is the whole story.

## Three ways the text can be wrong

```console runnable
$ psql -w -X -d learner -c "select '1.2'::ut_semver"
ERROR:  invalid input syntax for type semver: 1.2
LINE 1: select '1.2'::ut_semver
               ^
```

```console runnable
$ psql -w -X -d learner -c "select '-1.2.3'::ut_semver"
ERROR:  semver parts must not be negative: -1.2.3
LINE 1: select '-1.2.3'::ut_semver
               ^
```

```console runnable
$ psql -w -X -d learner -c "select '1.2.3x'::ut_semver"
ERROR:  invalid input syntax for type semver: 1.2.3x
LINE 1: select '1.2.3x'::ut_semver
               ^
```

Three refusals from the input function, and they look like the server's own because they are made with the server's own error call. The first and the third are the parse failing, once because there are not three numbers and once because there is something after them. The second is the value check.

There is nothing in the catalog that says a version has three parts or that the parts are not negative. The only thing that says so is the function, and the only way into the type is through it.

## The array type that arrived with it

```console runnable
$ psql -w -X -d learner -c "select typname, typlen, typelem::regtype, typdelim, typinput::regproc from pg_type where typname = '_ut_semver'"
  typname   | typlen |  typelem  | typdelim | typinput 
------------+--------+-----------+----------+----------
 _ut_semver |     -1 | ut_semver | ,        | array_in
(1 row)
```

One statement made two types. This one is variable width, its element type is ours, its delimiter is the comma the type row carried, and its input function is the generic array one, which is not written for this type and never will be: it splits the text on the delimiter and calls our input function once per element.

```console runnable
$ psql -w -X -d learner -c "select array['1.2.3','2.0.0']::ut_semver[]"
     array     
---------------
 {1.2.3,2.0.0}
(1 row)
```

```console runnable
$ psql -w -X -d learner -c "select unnest(array['1.2.3','2.0.0']::ut_semver[])"
 unnest 
--------
 1.2.3
 2.0.0
(2 rows)
```

```console runnable
$ psql -w -X -d learner -c "select ('{1.2.3,2.0.0}'::ut_semver[])[2]"
 ut_semver 
-----------
 2.0.0
(1 row)
```

An array literal, the elements taken out one row each, and one element by subscript. None of that needed anything from us.

## A table with a column of it

```console runnable
$ psql -w -X -d learner -c "create table ut_rel (name text, v ut_semver)" -c "insert into ut_rel values ('a','1.2.3'),('b','10.0.1'),('c','2.0.0')"
CREATE TABLE
INSERT 0 3
```

```console runnable
$ psql -w -X -d learner -c "select * from ut_rel order by name"
 name |   v    
------+--------
 a    | 1.2.3
 b    | 10.0.1
 c    | 2.0.0
(3 rows)
```

```console runnable
$ psql -w -X -d learner -c "select attname, atttypid::regtype, attlen, attalign, attstorage, attbyval from pg_attribute where attrelid = 'ut_rel'::regclass and attnum > 0 order by attnum"
 attname | atttypid  | attlen | attalign | attstorage | attbyval 
---------+-----------+--------+----------+------------+----------
 name    | text      |     -1 | i        | x          | f
 v       | ut_semver |     12 | i        | p          | f
(2 rows)
```

The column's row in the attribute catalog carries the length and the alignment and the storage straight out of the type row, which is how the server lays out a row without consulting the type for every tuple. The by value flag is there too. A column of a type you define is described exactly as a column of text is.

```console runnable
$ psql -w -X -d learner -c "select name, pg_column_size(v), pg_typeof(v) from ut_rel order by name"
 name | pg_column_size | pg_typeof 
------+----------------+-----------
 a    |             12 | ut_semver
 b    |             12 | ut_semver
 c    |             12 | ut_semver
(3 rows)
```

Twelve bytes each, and the type is ours. The size function is not reading the type row here but measuring the value, which for a fixed width type is the same number every time.

```console runnable
$ psql -w -X -d learner -c "select pg_relation_size('ut_rel')"
 pg_relation_size 
------------------
             8192
(1 row)
```

One page, because three rows of twelve bytes and a short string do not fill one.

## The binary form, seen directly

```console runnable
$ psql -w -X -d learner -c "select ut_semver_send('1.2.3')"
       ut_semver_send       
----------------------------
 \x000000010000000200000003
(1 row)
```

That is the send function's output, and it is the clearest thing in this lesson. Three four byte integers, most significant byte first, which is one and two and three. The protocol's byte order is big endian regardless of the machine's, which is what the protocol functions in the source handle.

```console runnable
$ psql -w -X -d learner -c "select length(ut_semver_send('1.2.3')), length(ut_semver_send('10.0.1'))"
 length | length 
--------+--------
     12 |     12
(1 row)
```

Twelve both times, and that is the point of a fixed width type: the binary form of every value is the same size, so a column of them in a binary copy file is at a known offset.

```console runnable
$ psql -w -X -d learner -c "\copy ut_rel to '/var/tmp/semver-lab/rel.bin' with (format binary)"
COPY 3
```

```console runnable
$ wc -c rel.bin
90 rel.bin
```

Ninety bytes for three rows. Nineteen of them are the file header and two are the trailer, and each row is two bytes of field count, then four bytes of length and the bytes for the name, then four bytes of length and twelve bytes for the version.

```console runnable
$ psql -w -X -d learner -c "\copy ut_rel from '/var/tmp/semver-lab/rel.bin' with (format binary)"
COPY 3
```

```console runnable
$ psql -w -X -d learner -c "select count(*) from ut_rel"
 count 
-------
     6
(1 row)
```

Six rows, because the file was read back into the same table. Every one of those twelve byte values went out through the send function and came back in through the receive function, and no text was involved at any point.

```console runnable
$ psql -w -X -d learner -q -c "delete from ut_rel where ctid in (select ctid from ut_rel offset 3)" -c "select count(*) from ut_rel"
 count 
-------
     3
(1 row)
```

## And the text form

```console runnable
$ psql -w -X -d learner -c "copy ut_rel to stdout"
a	1.2.3
b	10.0.1
c	2.0.0
```

The default copy format is text, and that went through the output function. The difference between this and the file above is not a detail: the text form has to be parsed on the way back in, which costs more than reading twelve bytes, and it has to represent everything, which for a type with a lossy text form would lose something. Ours is not lossy, but a floating point type's is.

```console runnable
$ psql -w -X -d learner -c "select to_json(v) from ut_rel order by name"
 to_json  
----------
 "1.2.3"
 "10.0.1"
 "2.0.0"
(3 rows)
```

```console runnable
$ psql -w -X -d learner -c "select row_to_json(t) from ut_rel t order by name"
        row_to_json        
---------------------------
 {"name":"a","v":"1.2.3"}
 {"name":"b","v":"10.0.1"}
 {"name":"c","v":"2.0.0"}
(3 rows)
```

The json functions use the output function too, and they quote the result because they have no idea what it is. A type with a json form of its own would need a cast to json, which is a row in the cast table and nothing more.

## What already works with no operators

```console runnable
$ psql -w -X -d learner -c "select count(*), count(v) from ut_rel"
 count | count 
-------+-------
     3 |     3
(1 row)
```

Counting works, including counting the non null values, because neither needs to compare anything.

```console runnable
$ psql -w -X -d learner -c "select array_agg(v) from ut_rel"
      array_agg       
----------------------
 {1.2.3,10.0.1,2.0.0}
(1 row)
```

Collecting the values into an array works, because an array does not need an order.

```console runnable
$ psql -w -X -d learner -c "select name, coalesce(v, '0.0.0') from ut_rel order by name"
 name | coalesce 
------+----------
 a    | 1.2.3
 b    | 10.0.1
 c    | 2.0.0
(3 rows)
```

Choosing between a value and a default works, because that is a test for null and not a comparison.

```console runnable
$ psql -w -X -d learner -c "select '1.2.3'::ut_semver::text, pg_typeof('1.2.3'::ut_semver::text)"
 text  | pg_typeof 
-------+-----------
 1.2.3 | text
(1 row)
```

A cast to text works, and there is no row in the cast table for it. The server allows a cast between any type and a string type by running the output function and the target's input function, which is the i method from the lesson before this one, and it does not need a row to do it in the explicit direction.

## And six things that do not

```console runnable
$ psql -w -X -d learner -c "select * from ut_rel order by v"
ERROR:  could not identify an ordering operator for type ut_semver
LINE 1: select * from ut_rel order by v
                                      ^
HINT:  Use an explicit ordering operator or modify the query.
```

```console runnable
$ psql -w -X -d learner -c "select max(v) from ut_rel"
ERROR:  function max(ut_semver) does not exist
LINE 1: select max(v) from ut_rel
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

```console runnable
$ psql -w -X -d learner -c "select distinct v from ut_rel"
ERROR:  could not identify an equality operator for type ut_semver
LINE 1: select distinct v from ut_rel
                        ^
```

```console runnable
$ psql -w -X -d learner -c "select v from ut_rel group by v"
ERROR:  could not identify an equality operator for type ut_semver
LINE 1: select v from ut_rel group by v
                                      ^
```

```console runnable
$ psql -w -X -d learner -c "select v = v from ut_rel limit 1"
ERROR:  operator does not exist: ut_semver = ut_semver
LINE 1: select v = v from ut_rel limit 1
                 ^
HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.
```

```console runnable
$ psql -w -X -d learner -c "create index ut_rel_v on ut_rel (v)"
ERROR:  data type ut_semver has no default operator class for access method "btree"
HINT:  You must specify an operator class for the index or define a default operator class for the data type.
```

Six refusals, and they are all the same refusal. There is no equality operator over this type, so there is nothing to group by or to take the distinct values of. There is no ordering operator, so there is nothing to sort by. There is no aggregate, because the maximum of a set is defined through a comparison. And there is no operator class, so a B-tree index has nothing to work with.

The hints point in two different directions, and both are real. The index refusal says you may name an operator class or define a default one, which is the next two lessons. The ordering refusal says use an explicit ordering operator, which is the same thing said from the other end.

That is the honest state of a new base type: it stores and prints and round trips, and it compares with nothing. The comparison function is already in the library, which the grep at the start of this lesson showed, and it is still not a comparison the server can use, because a function is not an operator and an operator is not an operator class.

## One function, and the escape hatch

```console runnable
$ psql -w -X -d learner -c "create function ut_major(ut_semver) returns int as '/var/tmp/semver-lab/semver', 'semver_major' language c immutable strict"
CREATE FUNCTION
```

```console runnable
$ psql -w -X -d learner -c "select name, ut_major(v) from ut_rel order by ut_major(v), name"
 name | ut_major 
------+----------
 a    |        1
 c    |        2
 b    |       10
(3 rows)
```

That works because the ordering is over an integer the function returned rather than over the type. The result is right here because the majors happen to differ, and it would be wrong the moment two rows shared a major, which is why this is a demonstration rather than a technique.

```console runnable
$ psql -w -X -d learner -c "create index ut_rel_m on ut_rel (ut_major(v))"
CREATE INDEX
```

```console runnable
$ psql -w -X -d learner -c "select indexdef from pg_indexes where tablename = 'ut_rel'"
                             indexdef                             
------------------------------------------------------------------
 CREATE INDEX ut_rel_m ON public.ut_rel USING btree (ut_major(v))
(1 row)
```

An expression index, over the same integer. This is the thing people reach for when a type has no operator class, and it is worth knowing it exists and worth knowing what it costs: the index answers queries written exactly the way the expression is written and nothing else.

```console runnable
$ psql -w -X -d learner -q -c "drop index ut_rel_m"
```

## A cast you write yourself

```console runnable
$ psql -w -X -d learner -c "select count(*) from pg_cast where castsource = 'ut_semver'::regtype or casttarget = 'ut_semver'::regtype"
 count 
-------
     0
(1 row)
```

No casts at all. The explicit cast to text above needed none.

```console runnable
$ psql -w -X -d learner -c "create cast (text as ut_semver) with inout as assignment"
CREATE CAST
```

```console runnable
$ psql -w -X -d learner -c "select castsource::regtype, casttarget::regtype, castfunc, castcontext, castmethod from pg_cast where casttarget = 'ut_semver'::regtype"
 castsource | casttarget | castfunc | castcontext | castmethod 
------------+------------+----------+-------------+------------
 text       | ut_semver  |        0 | a           | i
(1 row)
```

The cast function is zero and the method is i, which means the server writes the value out with one type's output function and reads it in with the other's input function. There is no code behind this cast, and the only thing the row does is tell the server it is allowed.

The context is a for assignment, which means the server will apply it when storing a string into a column of this type without being asked, and will not apply it in the middle of resolving a function. That is the middle of the three settings, and it is almost always the right one for a cast from text: implicit would widen every overload search in the database, which the lesson before this one called the most dangerous row in the module.

## Null, and what strict means

```console runnable
$ psql -w -X -d learner -q -c "insert into ut_rel values ('d', null)" -c "select name, v, v is null from ut_rel order by name"
 name |   v    | ?column? 
------+--------+----------
 a    | 1.2.3  | f
 b    | 10.0.1 | f
 c    | 2.0.0  | f
 d    |        | t
(4 rows)
```

```console runnable
$ psql -w -X -d learner -c "select name, ut_major(v) from ut_rel order by name"
 name | ut_major 
------+----------
 a    |        1
 b    |       10
 c    |        2
 d    |         
(4 rows)
```

A null version is a null, and the accessor returns null for it.

```console runnable
$ psql -w -X -d learner -c "select proname, proisstrict, provolatile from pg_proc where proname = 'ut_major'"
 proname  | proisstrict | provolatile 
----------+-------------+-------------
 ut_major | t           | i
(1 row)
```

The function is strict, which is what that gives: the server sees a null argument and returns null without calling the function at all. The C code never has to check, which is why none of the functions in the source look at whether their arguments are null.

```console runnable
$ psql -w -X -d learner -c "select null::text::ut_semver is null"
 ?column? 
----------
 t
(1 row)
```

The input function is strict too, so a null string does not reach it.

## A domain over it

```console runnable
$ psql -w -X -d learner -c "create domain ut_stable as ut_semver check (ut_major(value) >= 1)"
CREATE DOMAIN
```

```console runnable
$ psql -w -X -d learner -c "select '1.2.3'::ut_stable, pg_typeof('1.2.3'::ut_stable)"
 ut_stable | pg_typeof 
-----------+-----------
 1.2.3     | ut_stable
(1 row)
```

A domain over a type you defined, with a condition written in terms of a function you defined. The server did not have to be taught anything for that to work.

```console runnable
$ psql -w -X -d learner -c "select '0.9.0'::ut_stable"
ERROR:  value for domain ut_stable violates check constraint "ut_stable_check"
```

```console runnable
$ psql -w -X -d learner -c "select typname, typtype, typbasetype::regtype, typlen, typinput::regproc from pg_type where typname = 'ut_stable'"
  typname  | typtype | typbasetype | typlen | typinput  
-----------+---------+-------------+--------+-----------
 ut_stable | d       | ut_semver   |     12 | domain_in
(1 row)
```

The domain's row says the kind is d and the base type is ours and the length is twelve, inherited, and the input function is the generic domain one, which calls our input function and then checks the condition.

```console runnable
$ psql -w -X -d learner -q -c "drop domain ut_stable"
```

## A composite holding it

```console runnable
$ psql -w -X -d learner -c "create type ut_pin as (pkg text, v ut_semver)"
CREATE TYPE
```

```console runnable
$ psql -w -X -d learner -c "select row('a','1.2.3')::ut_pin, (row('a','1.2.3')::ut_pin).v"
    row    |   v   
-----------+-------
 (a,1.2.3) | 1.2.3
(1 row)
```

Also nothing special. The composite's attribute list holds a column of our type exactly as a table's would, and the generic record output function printed it by calling ours for that field.

```console runnable
$ psql -w -X -d learner -q -c "drop type ut_pin"
```

## Filling a column in afterwards

```console runnable
$ psql -w -X -d learner -c "create type ut_bare" -c "create function ut_bare_in(cstring) returns ut_bare as '/var/tmp/semver-lab/semver', 'semver_in' language c immutable strict" -c "create function ut_bare_out(ut_bare) returns cstring as '/var/tmp/semver-lab/semver', 'semver_out' language c immutable strict" -c "create type ut_bare (internallength = 12, input = ut_bare_in, output = ut_bare_out, alignment = int4)"
CREATE TYPE
NOTICE:  return type ut_bare is only a shell
CREATE FUNCTION
NOTICE:  argument type ut_bare is only a shell
LINE 1: create function ut_bare_out(ut_bare) returns cstring as '/va...
                                    ^
CREATE FUNCTION
CREATE TYPE
```

A second type, with no receive and no send.

```console runnable
$ psql -w -X -d learner -c "select typreceive::regproc, typsend::regproc from pg_type where typname = 'ut_bare'"
 typreceive | typsend 
------------+---------
 -          | -
(1 row)
```

Two dashes, and the type works. The text pair is the minimum.

```console runnable
$ psql -w -X -d learner -q -c "create function ut_bare_recv(internal) returns ut_bare as '/var/tmp/semver-lab/semver', 'semver_recv' language c immutable strict"
```

```console runnable
$ psql -w -X -d learner -c "alter type ut_bare set (receive = ut_bare_recv)"
ALTER TYPE
```

```console runnable
$ psql -w -X -d learner -c "select typreceive::regproc, typsend::regproc from pg_type where typname = 'ut_bare'"
  typreceive  | typsend 
--------------+---------
 ut_bare_recv | -
(1 row)
```

The receive function arrived after the type did. That statement is how you add a binary form to a type that shipped without one, and it is also how the analyze function and the subscript function and the storage are changed, all of which are columns in the same row.

```console runnable
$ psql -w -X -d learner -c "drop type ut_bare cascade"
NOTICE:  drop cascades to 3 other objects
DETAIL:  drop cascades to function ut_bare_in(cstring)
drop cascades to function ut_bare_out(ut_bare)
drop cascades to function ut_bare_recv(internal)
DROP TYPE
```

## Two types with the same twelve bytes

```console runnable
$ psql -w -X -d learner -c "create type ut_build" -c "create function ut_build_in(cstring) returns ut_build as '/var/tmp/semver-lab/semver', 'semver_in' language c immutable strict" -c "create function ut_build_out(ut_build) returns cstring as '/var/tmp/semver-lab/semver', 'semver_out' language c immutable strict" -c "create type ut_build (like = ut_semver, input = ut_build_in, output = ut_build_out)"
CREATE TYPE
NOTICE:  return type ut_build is only a shell
CREATE FUNCTION
NOTICE:  argument type ut_build is only a shell
LINE 1: create function ut_build_out(ut_build) returns cstring as '/...
                                     ^
CREATE FUNCTION
CREATE TYPE
```

The like option copies the physical columns from another type rather than spelling them out, which is four fewer things to get wrong. The input and output functions are still this type's own, because they have to name it in their signatures.

```console runnable
$ psql -w -X -d learner -c "select typname, typlen, typbyval, typalign, typstorage, typcategory from pg_type where typname in ('ut_semver','ut_build') order by typname"
  typname  | typlen | typbyval | typalign | typstorage | typcategory 
-----------+--------+----------+----------+------------+-------------
 ut_build  |     12 | f        | i        | p          | U
 ut_semver |     12 | f        | i        | p          | U
(2 rows)
```

The two rows are identical in every physical column. Both are twelve bytes, both passed by pointer, both four byte aligned, both plain, both in the user category. The two functions behind them are the same two C symbols: the library has no idea there are two SQL types.

```console runnable
$ psql -w -X -d learner -c "select '3.4.5'::ut_build, pg_column_size('3.4.5'::ut_build)"
 ut_build | pg_column_size 
----------+----------------
 3.4.5    |             12
(1 row)
```

```console runnable
$ psql -w -X -d learner -c "select '3.4.5'::ut_build::ut_semver"
ERROR:  cannot cast type ut_build to ut_semver
LINE 1: select '3.4.5'::ut_build::ut_semver
                                ^
```

```console runnable
$ psql -w -X -d learner -c "select ut_major('3.4.5'::ut_build)"
ERROR:  function ut_major(ut_build) does not exist
LINE 1: select ut_major('3.4.5'::ut_build)
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

And they are still different types. No cast, and a function over one of them does not accept the other. The server's type identity is the row in the type table and nothing else, so two types with the same representation and the same code are as unrelated as a version and a date.

That cuts both ways and it is worth sitting with. It means a type you define cannot be confused with anything, which is the whole reason to define one. It also means every operator and function and cast has to be written for your type by name, which is what the next three lessons are.

```console runnable
$ psql -w -X -d learner -c "drop type ut_build cascade"
NOTICE:  drop cascades to 2 other objects
DETAIL:  drop cascades to function ut_build_in(cstring)
drop cascades to function ut_build_out(ut_build)
DROP TYPE
```

## When the library is actually read

```console runnable
$ psql -w -X -d learner -c "create function ut_nope(int) returns int as '/var/tmp/semver-lab/nosuch', 'semver_major' language c"
ERROR:  could not access file "/var/tmp/semver-lab/nosuch": No such file or directory
```

```console runnable
$ psql -w -X -d learner -c "create function ut_nope(int) returns int as '/var/tmp/semver-lab/semver', 'nosuchsymbol' language c"
ERROR:  could not find function "nosuchsymbol" in file "/var/tmp/semver-lab/semver.so"
```

Both of those arrive at create time rather than at call time. The server opens the library and looks up the symbol while it is creating the function, which is why the magic block refusal earlier in this lesson came from a create statement and not from a select.

That is a real difference from the other languages. A function in plpgsql with a syntax error in it can be created and fails when it is called, and a function in SQL is checked at create time only because a setting says so.

```console runnable
$ psql -w -X -d learner -c "set check_function_bodies = off" -c "create function ut_nope(int) returns int as '/var/tmp/semver-lab/nosuch', 'semver_major' language c"
SET
ERROR:  could not access file "/var/tmp/semver-lab/nosuch": No such file or directory
```

Turning that setting off does not help here. It governs whether the body of a function in an interpreted language is parsed at create time, and a C function's body is a file name and a symbol, so there is nothing for it to skip. The file check happens anyway.

## The other way to name a library

```console runnable
$ sudo cp semver.so /usr/lib/postgresql/18/lib/ut_semver.so
```

```console runnable
$ stat -c '%a %U:%G %n' /usr/lib/postgresql/18/lib/ut_semver.so
755 root:root /usr/lib/postgresql/18/lib/ut_semver.so
```

The install directory belongs to root, which is why that needed a privileged copy, and that is the first honest signal that this route is for software being installed rather than for a file you are working on.

```console runnable
$ psql -w -X -d learner -c "create function ut_libdir(ut_semver) returns int as '\$libdir/ut_semver', 'semver_major' language c immutable strict"
CREATE FUNCTION
```

```console runnable
$ psql -w -X -d learner -c "select ut_libdir('7.1.1')"
 ut_libdir 
-----------
         7
(1 row)
```

```console runnable
$ psql -w -X -d learner -c "select proname, probin, prosrc from pg_proc where proname in ('ut_libdir','ut_major') order by 1"
  proname  |           probin           |    prosrc    
-----------+----------------------------+--------------
 ut_libdir | $libdir/ut_semver          | semver_major
 ut_major  | /var/tmp/semver-lab/semver | semver_major
(2 rows)
```

The two rows differ in one column. One names an absolute path and the other names a placeholder the server expands at load time, and both resolve to the same twelve bytes of machine code.

```console runnable
$ psql -w -X -d learner -c "select name, setting, context from pg_settings where name = 'dynamic_library_path'"
         name         | setting |  context  
----------------------+---------+-----------
 dynamic_library_path | $libdir | superuser
(1 row)
```

The placeholder is the whole of the search path for libraries by default, and the setting is superuser only. This is the form every supplied module uses, which the lesson before this one read in a C function's row, and the reason is portability: a package built on one machine and installed on another must not carry the build machine's paths.

```console runnable
$ psql -w -X -d learner -q -c "drop function ut_libdir(ut_semver)"
```

```console runnable
$ sudo rm -f /usr/lib/postgresql/18/lib/ut_semver.so
```

```console runnable
$ /bin/ls /usr/lib/postgresql/18/lib/ut_semver.so
ls: cannot access '/usr/lib/postgresql/18/lib/ut_semver.so': No such file or directory
```

## Who may do any of this

```console runnable
$ sed -E "s/password '.*/password '<the password>';/" dev-role.sql
create role ut_dev login password '<the password>';
grant create on schema public to ut_dev;
```

A role with a password and the right to create objects in the schema, and nothing else.

```console runnable
$ psql -w -X -q -d learner -f dev-role.sql && echo done
done
```

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U ut_dev -d learner -c "select current_user, usesuper from pg_user where usename = current_user"
 current_user | usesuper 
--------------+----------
 ut_dev       | f
(1 row)
```

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U ut_dev -d learner -c "create function ut_dev_f(int) returns int as '/var/tmp/semver-lab/semver', 'semver_major' language c"
ERROR:  permission denied for language c
```

That is the trusted flag from the lesson before this one, enforced. The C language is not trusted, which means a function in it can run anything the server's account can run, so creating one is a superuser operation.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U ut_dev -d learner -c "create type ut_dev_t as (a int)"
CREATE TYPE
```

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -w -U ut_dev -d learner -q -c "drop type ut_dev_t" && echo dropped
dropped
```

The same role may create a composite type and drop it again. It could create an enum and a domain and a range as well, and a function in SQL or plpgsql, and an operator over its own types. Everything in the previous lesson except this one is available to it.

```console runnable
$ psql -w -X -d learner -c "select lanname, lanpltrusted, lanacl is null as acl_is_null from pg_language order by lanname"
 lanname  | lanpltrusted | acl_is_null 
----------+--------------+-------------
 c        | f            | t
 internal | f            | t
 plpgsql  | t            | t
 sql      | t            | t
(4 rows)
```

Four languages, two trusted, and no access control list on any of them, which means the default applies: for a trusted language the default is that everybody may use it, and for an untrusted one it is that only a superuser may. The absence of a row is not the absence of a rule.

```console runnable
$ psql -w -X -q -d learner -c "revoke create on schema public from ut_dev" -c "drop role ut_dev" && echo done
done
```

## Naming it, and taking it away

```console runnable
$ psql -w -X -d learner -c "comment on type ut_semver is 'a three part version'"
COMMENT
```

```console runnable
$ psql -w -X -d learner -c "select obj_description('ut_semver'::regtype, 'pg_type')"
   obj_description    
----------------------
 a three part version
(1 row)
```

A comment on a type is a row in the description catalog keyed by the type's identifier, which is why the type had to exist first.

```console runnable
$ psql -w -X -d learner -c "alter type ut_semver rename to ut_ver"
ALTER TYPE
```

```console runnable
$ psql -w -X -d learner -c "select typname from pg_type where typnamespace = 'public'::regnamespace order by 1"
 typname 
---------
 _ut_rel
 _ut_ver
 ut_rel
 ut_ver
(4 rows)
```

A rename moves the name in one column of one row. The array type was renamed with it, which the server does on purpose so the convention of an underscore in front keeps holding.

```console runnable
$ psql -w -X -q -d learner -c "alter type ut_ver rename to ut_semver" && echo renamed back
renamed back
```

```console runnable
$ psql -w -X -d learner -c "select proname, probin, prosrc from pg_proc where pronamespace = 'public'::regnamespace order by 1"
    proname     |           probin           |    prosrc    
----------------+----------------------------+--------------
 ut_major       | /var/tmp/semver-lab/semver | semver_major
 ut_semver_in   | /var/tmp/semver-lab/semver | semver_in
 ut_semver_out  | /var/tmp/semver-lab/semver | semver_out
 ut_semver_recv | /var/tmp/semver-lab/semver | semver_recv
 ut_semver_send | /var/tmp/semver-lab/semver | semver_send
(5 rows)
```

Five functions, all naming the same library and five different symbols. That is the whole of the C in this lesson: one file, one library, five rows.

```console runnable
$ psql -w -X -d learner -c "drop type ut_semver"
ERROR:  cannot drop type ut_semver because other objects depend on it
DETAIL:  function ut_semver_in(cstring) depends on type ut_semver
function ut_semver_out(ut_semver) depends on type ut_semver
function ut_semver_recv(internal) depends on type ut_semver
function ut_semver_send(ut_semver) depends on type ut_semver
column v of table ut_rel depends on type ut_semver
function ut_major(ut_semver) depends on type ut_semver
cast from text to ut_semver depends on type ut_semver
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

The refusal lists everything that would have to go with the type, which is the four conversion functions and the accessor and the column and the cast. Each line is a row in the dependency catalog, written when the object was created, and the type cannot be dropped while any of them exist.

## The same question in MySQL

```console runnable
$ mysql learner -e "select version(); select count(*) as n from mysql.func; select @@plugin_dir"
version()
8.4.11-0ubuntu0.26.04.1
n
0
@@plugin_dir
/usr/lib/mysql/plugin/
```

No user defined types at all, which the lesson before this one established from the grammar: there is no create type statement to refuse, because the type list is fixed in the parser. So the question in this lesson cannot be asked there. What can be asked is the narrower one, which is whether a function in C can be added, and the answer is a mechanism with one table behind it and nothing in it.

```console runnable
$ mysql learner -e "create function ut_f returns integer soname 'semver.so'"
ERROR 1126 (HY000) at line 1: Can't open shared library 'semver.so' (errno: 11 /usr/lib/mysql/plugin/semver.so: cannot open shared object file: No such file or directory)
```

The refusal is the loader's rather than the parser's. The server took the name, appended it to the plugin directory, and tried to open it. There is no argument list in that statement and no body, because the server does not check the signature at all: the library is responsible for telling it how many arguments it wants, at call time.

That is a different trade from the Postgres one in both directions. It is less work, because there is no shell type and no catalog row to write beyond the one the statement makes. It is also much less: a function and nothing else, with no type to attach it to, no operator to spell it, and no index method to teach.

```console runnable
$ mysql learner -e "create table ut_v (name varchar(10), v varchar(20)); insert into ut_v values ('a','1.2.3'),('b','10.0.1'),('c','2.0.0'); select name, v from ut_v order by v"
name	v
a	1.2.3
b	10.0.1
c	2.0.0
```

And this is what the absence costs. Three versions in a text column, sorted, and the second one is in the wrong place. Ten is less than two as text because the comparison is character by character and the character one comes before the character two. A column declared as a string will do that in every engine, forever, and no amount of care at insert time changes it.

## And in SQLite

```console runnable
$ sqlite3 ut.db "select sqlite_version(), (select count(*) from pragma_function_list)"
3.46.1|211
```

Two hundred and eleven functions, and a mechanism for adding more that is not a statement. The engine has no type system to extend, which the lesson before this one covered: a column's declared type is an affinity rather than a type, and the value carries its own storage class.

```console runnable
$ sqlite3 ut.db "select load_extension('/var/tmp/semver-lab/semver')"
Error: stepping, /var/tmp/semver-lab/semver.so: undefined symbol: psprintf
```

That is worth reading twice. The library loaded. The engine opened the file, which is the same file the Postgres server is using right now, and then failed to resolve a symbol in it.

The symbol it could not find is the formatting function the output function calls, which lives in the Postgres server binary. A library built for the server is not a self contained program: it is half of one, and the other half is whichever process loads it. Compiling against one host and loading into another is exactly this error, and it is the thing the magic block exists to catch when both halves are Postgres.

```console runnable
$ sqlite3 ut.db "create table ut_v (name text, v text)" "insert into ut_v values ('a','1.2.3'),('b','10.0.1'),('c','2.0.0')" "select name, v from ut_v order by v"
a|1.2.3
b|10.0.1
c|2.0.0
```

The same wrong order, for the same reason.

```console runnable
$ psql -w -X -d learner -c "select name, v::text from ut_rel where v is not null order by v::text"
 name |   v    
------+--------
 a    | 1.2.3
 b    | 10.0.1
 c    | 2.0.0
(3 rows)
```

And Postgres gives the same wrong order when the column is text, which is the fair comparison. The type is not what makes this engine better than the others. The type is what makes the question answerable at all, and the next two lessons are what make the answer right.

## Clearing up

```console runnable
$ psql -w -X -d learner -c "drop table ut_rel" -c "drop type ut_semver cascade"
DROP TABLE
NOTICE:  drop cascades to 6 other objects
DETAIL:  drop cascades to function ut_semver_in(cstring)
drop cascades to function ut_semver_out(ut_semver)
drop cascades to function ut_semver_recv(internal)
drop cascades to function ut_semver_send(ut_semver)
drop cascades to function ut_major(ut_semver)
drop cascades to cast from text to ut_semver
DROP TYPE
```

Dropping the type takes the four conversion functions and the accessor and the cast with it, because each of them has a dependency row naming the type.

```console runnable
$ psql -w -X -d learner -tAc "select (select count(*) from pg_type where typnamespace = 'public'::regnamespace), (select count(*) from pg_proc where pronamespace = 'public'::regnamespace), (select count(*) from pg_class where relnamespace = 'public'::regnamespace), (select count(*) from pg_cast where casttarget::regtype::text like 'ut_%'), (select count(*) from pg_roles where rolname like 'ut_%')"
0|0|0|0|0
```

```console runnable
$ mysql learner -e "drop table ut_v; select count(*) as n from information_schema.tables where table_schema = 'learner'"
n
0
```

```console runnable
$ cd /var/tmp
```

```console runnable
$ rm -f /var/tmp/semver-lab/semver.c /var/tmp/semver-lab/semver.so /var/tmp/semver-lab/nomagic.c /var/tmp/semver-lab/nomagic.so /var/tmp/semver-lab/dev-role.sql /var/tmp/semver-lab/rel.bin /var/tmp/semver-lab/ut.db
```

```console runnable
$ rmdir /var/tmp/semver-lab && /bin/ls -d /var/tmp/semver-lab
ls: cannot access '/var/tmp/semver-lab': No such file or directory
```

The library is a file and nothing in the database refers to it any more, so removing it is a removal of a file.

## What to remember

A base type is two C functions and one row. The functions convert between your bytes and text, and they are the only part of this that could not be written in SQL.

The circle between a type and its input function is broken by a shell type, which is a row with the defined flag false that exists so the function signatures have something to name.

The length and the alignment and the storage in the create statement have to agree with the C structure, and the server cannot check that they do.

The server reads the library as the account it runs as, so a path that works for you may not work for it, and a home directory on this machine is exactly that case.

A C function's file and symbol are checked when the function is created, not when it is called, which is why a library built against another major version is refused by a create statement.

The magic block is what performs that check, and a library without one is refused with a hint naming the macro.

The binary receive and send pair is optional, decides what the binary form is, and can be added to a type after the fact with an alter statement.

Two types with the same representation and the same C functions are still unrelated, because the server's type identity is the catalog row and nothing else.

A new base type stores and prints and round trips and compares with nothing: there is no equality, no ordering, no aggregate and no index until an operator and an operator class exist.

An expression index over a function of the column is the escape hatch, and it answers only the queries written exactly the way the expression is written.
```quiz
id: q-sv-cstring
question: Which part of a base type has to be written in C, and which parts do not?
options:
  - text: the input and output functions, because the input function takes a C string, and everything else is a catalog row
    correct: true
    explain: The create type statement, the array type, the casts, the domains and the composites that hold it are all rows, and a composite or an enum or a domain needs no C at all.
  - text: all of it, because a base type is machine code
    why: Only the two conversion functions are compiled, and the rest of this lesson is statements.
  - text: the comparison function, because an index needs it
    why: A comparison is needed for an operator class, but it does not have to be in C, and the type works without one.
  - text: the receive and send pair, because the protocol is binary
    why: Those two are optional and were added after the fact in one of this lesson's statements.
```
```quiz
id: q-sv-shell
question: A shell type is created, then four functions naming it, then the type again. Why that order?
options:
  - text: because each function names the type in its signature and the type names two of the functions, so one of them has to exist incompletely first
    correct: true
    explain: The notice on each create function statement is the server saying it accepted a signature naming a type that cannot be used yet.
  - text: because the server needs to reserve the name before the functions can use it
    why: Nothing in the server reserves names, and a shell that is never completed is only an error waiting to happen.
  - text: because the four functions have to be created in one transaction with the type
    why: Each statement here was its own transaction and the arrangement still worked.
  - text: because the second create type statement replaces the first
    why: It fills in the row the first one made, which is why the defined flag is the column that changed.
```
```quiz
id: q-sv-length
question: The create statement says the internal length is twelve. What happens if that number is wrong?
options:
  - text: nothing the server can catch, because it has no way to know what the C structure is, so it would read the wrong number of bytes
    correct: true
    explain: The length and the alignment and the storage are a promise about the C, and the only thing checking the promise is you.
  - text: the create statement is refused, because the server compares it with the input function's return type
    why: The return type is a pointer to the type and carries no size, which is why the number has to be given at all.
  - text: the first value stored is truncated with a warning
    why: There is no check and so no warning, which is what makes this the sharpest edge in the lesson.
  - text: the type works but the array type does not
    why: The array type reads the same length, so it would be wrong in exactly the same way.
```
```quiz
id: q-sv-path
question: A library readable by everybody under a home directory is refused with a permission error. Why?
options:
  - text: because the server reads it as the account the server runs as, and that account cannot traverse a home directory on this machine
    correct: true
    explain: The directory above the file is not the problem; the home directory two levels up is mode 750 and the server is neither its owner nor in its group.
  - text: because the server refuses any library outside its own install directory
    why: The library in this lesson was loaded from the temporary filesystem by absolute path and worked.
  - text: because a library has to be owned by the postgres account
    why: The one that worked was owned by learner, and the one in the install directory was owned by root.
  - text: because the search path setting does not include a home directory
    why: That setting only applies to the placeholder form, and this was an absolute path.
```
```quiz
id: q-sv-magic
question: What does the magic block do, and what happens to a library without one?
options:
  - text: it is a function returning the version and compile time choices the library was built with, compared against the server's own, and a library without it is refused by the create function statement
    correct: true
    explain: The hint on the refusal names the macro, and the failure it prevents is a crash rather than an error.
  - text: it registers the library's functions with the server so they can be found
    why: The symbols are found by name through the dynamic linker, which is why a wrong symbol name gives a different refusal.
  - text: it is only needed for a library that defines a type
    why: The four line library in this lesson defines nothing and was still refused.
  - text: it is checked the first time one of the library's functions is called
    why: The refusal arrived from the create statement, because that is when the server opens the library.
```
```quiz
id: q-sv-sendrecv
question: The receive and send pair is optional. What does having it buy, and what decides what the binary form is?
options:
  - text: it buys the binary mode of the protocol and of the copy command, and the two functions are themselves the whole definition of the binary form
    correct: true
    explain: The protocol says nothing about what the bytes mean, so writing with one server and reading with another works exactly as long as both use the same pair.
  - text: it buys a smaller on disk representation
    why: The stored form is the twelve bytes either way; these two only concern what goes over the wire.
  - text: it is required before a column of the type can be indexed
    why: An index needs an operator class, and the type in this lesson had the pair and still refused an index.
  - text: it makes the type's text form unnecessary
    why: The text pair is the minimum and cannot be left out, which is why the create statement refuses without an input function.
```
```quiz
id: q-sv-identity
question: Two types have the same twelve bytes, the same alignment and the same two C functions behind them. Are they the same type?
options:
  - text: no, because a type's identity is its row in the catalog, so there is no cast between them and a function over one does not accept the other
    correct: true
    explain: That is what makes a type you define impossible to confuse with anything, and it is also why every operator and cast has to be written for it by name.
  - text: yes, because the server compares representations when resolving a function
    why: Resolution is a search for a row naming the type, and no such row exists for the other one.
  - text: yes for storage but not for function resolution
    why: The refusal was at resolution and there is no sense in which they are interchangeable.
  - text: no, because the like option makes a copy rather than an alias
    why: The like option only copied the physical columns, and two types spelled out identically would be just as unrelated.
```
```quiz
id: q-sv-refused
question: A new base type stores and prints and round trips. What are the six things it refuses, and what do they have in common?
options:
  - text: ordering, the maximum, distinct, grouping, equality and an index, and all six need an operator the type does not have yet
    correct: true
    explain: The comparison function is already in the library, and a function is not an operator and an operator is not an operator class.
  - text: inserting, updating, deleting, copying, casting and indexing, because the type has no default
    why: All of the first four worked in this lesson, and a default has nothing to do with any of them.
  - text: the array form, the json form, the text copy and three of the aggregates
    why: The array type arrived unasked for and both json forms and the text copy worked through the output function.
  - text: everything except a select of the whole column, because the type is not registered with the planner
    why: Counting and collecting into an array and choosing a default all worked, and there is nothing to register.
```
```quiz
id: q-sv-order
question: All three engines put version 10.0.1 before 2.0.0 when the column is text. What does defining the type change about that?
options:
  - text: nothing yet, because an order needs an operator class, which the two lessons after this one are about
    correct: true
    explain: The type makes the question answerable by giving the three numbers a representation of their own; it does not answer it.
  - text: the ordering becomes correct, because the type stores three integers
    why: An ordering over the type was refused outright in this lesson, so there is no ordering to be correct yet.
  - text: the ordering becomes correct only in the binary copy format
    why: A copy preserves the rows it is given and does not sort anything.
  - text: the ordering is left to the client, which now knows the type
    why: A client sees a type name and some bytes, and sorting in the client is the thing a type exists to avoid.
```

```task
id: p-sv-build
title: "The source, the library and four refusals"
folder: /home/learner/lab/udt-1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/udt-1
  rm -f /home/learner/lab/udt-1/build.txt /home/learner/lab/udt-1/refusals.txt /home/learner/lab/udt-1/type.txt /home/learner/lab/udt-1/values.txt
  cat > /home/learner/lab/udt-1/semver.c <<'SEMVER'
  #include "postgres.h"

  #include "fmgr.h"
  #include "libpq/pqformat.h"
  #include "utils/builtins.h"

  PG_MODULE_MAGIC;

  typedef struct Semver
  {
      int32 major;
      int32 minor;
      int32 patch;
  } Semver;

  static Semver *
  semver_make(int32 a, int32 b, int32 c)
  {
      Semver *v = (Semver *) palloc(sizeof(Semver));

      v->major = a;
      v->minor = b;
      v->patch = c;
      return v;
  }

  PG_FUNCTION_INFO_V1(semver_in);

  Datum
  semver_in(PG_FUNCTION_ARGS)
  {
      char *str = PG_GETARG_CSTRING(0);
      int a, b, c, n = 0;

      if (sscanf(str, "%d.%d.%d%n", &a, &b, &c, &n) != 3 || str[n] != '\0')
          ereport(ERROR,
                  (errcode(ERRCODE_INVALID_TEXT_REPRESENTATION),
                   errmsg("invalid input syntax for type semver: %s", str)));

      if (a < 0 || b < 0 || c < 0)
          ereport(ERROR,
                  (errcode(ERRCODE_INVALID_TEXT_REPRESENTATION),
                   errmsg("semver parts must not be negative: %s", str)));

      PG_RETURN_POINTER(semver_make(a, b, c));
  }

  PG_FUNCTION_INFO_V1(semver_out);

  Datum
  semver_out(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);

      PG_RETURN_CSTRING(psprintf("%d.%d.%d", v->major, v->minor, v->patch));
  }

  PG_FUNCTION_INFO_V1(semver_recv);

  Datum
  semver_recv(PG_FUNCTION_ARGS)
  {
      StringInfo buf = (StringInfo) PG_GETARG_POINTER(0);
      int32 a = pq_getmsgint(buf, 4);
      int32 b = pq_getmsgint(buf, 4);
      int32 c = pq_getmsgint(buf, 4);

      PG_RETURN_POINTER(semver_make(a, b, c));
  }

  PG_FUNCTION_INFO_V1(semver_send);

  Datum
  semver_send(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);
      StringInfoData buf;

      pq_begintypsend(&buf);
      pq_sendint32(&buf, v->major);
      pq_sendint32(&buf, v->minor);
      pq_sendint32(&buf, v->patch);
      PG_RETURN_BYTEA_P(pq_endtypsend(&buf));
  }

  static int
  semver_compare(Semver *x, Semver *y)
  {
      if (x->major != y->major)
          return x->major < y->major ? -1 : 1;
      if (x->minor != y->minor)
          return x->minor < y->minor ? -1 : 1;
      if (x->patch != y->patch)
          return x->patch < y->patch ? -1 : 1;
      return 0;
  }

  PG_FUNCTION_INFO_V1(semver_cmp);

  Datum
  semver_cmp(PG_FUNCTION_ARGS)
  {
      Semver *x = (Semver *) PG_GETARG_POINTER(0);
      Semver *y = (Semver *) PG_GETARG_POINTER(1);

      PG_RETURN_INT32(semver_compare(x, y));
  }

  PG_FUNCTION_INFO_V1(semver_major);

  Datum
  semver_major(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);

      PG_RETURN_INT32(v->major);
  }
  SEMVER
  cat > /home/learner/lab/udt-1/nomagic.c <<'NOMAGIC'
  #include "postgres.h"
  #include "fmgr.h"

  PG_FUNCTION_INFO_V1(nm_one);

  Datum
  nm_one(PG_FUNCTION_ARGS)
  {
      PG_RETURN_INT32(1);
  }
  NOMAGIC
goal: |
  The lab folder already holds `semver.c`, which is the source from the lesson, and `nomagic.c`, which is four lines of C with no magic block in it. Build both in a directory the server can read.

  1. `build.txt` -- the line count of the source, how many functions it declares for SQL, how many magic blocks each of the two files has, the server header directory, a line saying built for each library, the mode and owner of both, every global text symbol on one line, and how many there are
  2. `refusals.txt` -- the refusal a library with no magic block gives, the refusal a file that is not there gives, the refusal a symbol that is not there gives, the same missing file refusal with function body checking turned off, then the mode of the home directory and the refusal a library under it gives, and the count proving no function was created
  3. `type.txt` -- a shell type with its row, then the four conversion functions with the notice each one gets, then the full create statement, then one value read back, then fifteen columns of the type row, then its six function columns, then the row of the array type that arrived with it
  4. `values.txt` -- the three refusals the input function gives, the binary form of one value with its length, an array literal and its elements and one element by subscript, the size and type of one value, a null through the cast, then the two counts and the missing directory that prove nothing is left
hints:
  - 'The library has to be somewhere the server account can traverse, and a home directory on this machine is not.'
  - 'Both the missing file refusal and the missing symbol refusal arrive from the create statement rather than from a call.'
  - 'The notice each conversion function gets is on the error stream, so redirect both streams into the file.'
  - 'Remove the build directory at the end by naming each file, then the directory, and let the listing fail.'
solution: |
  cd /home/learner/lab/udt-1
  # SOLUTION
  cd /home/learner/lab/udt-1
  psql -w -X -q -d learner -c "drop type if exists sv_v cascade" -c "drop function if exists sv_nm() cascade" > /dev/null 2>&1
  rm -rf /var/tmp/udt-lab-1
  mkdir -p /var/tmp/udt-lab-1
  chmod 755 /var/tmp/udt-lab-1
  cp semver.c nomagic.c /var/tmp/udt-lab-1/
  chmod 644 /var/tmp/udt-lab-1/semver.c /var/tmp/udt-lab-1/nomagic.c
  cd /var/tmp/udt-lab-1
  wc -l semver.c > /home/learner/lab/udt-1/build.txt 2>&1
  grep -c 'PG_FUNCTION_INFO_V1' semver.c >> /home/learner/lab/udt-1/build.txt 2>&1
  grep -c 'PG_MODULE_MAGIC' semver.c nomagic.c >> /home/learner/lab/udt-1/build.txt 2>&1
  pg_config --includedir-server >> /home/learner/lab/udt-1/build.txt 2>&1
  gcc -O2 -fPIC -shared -I "$(pg_config --includedir-server)" -o semver.so semver.c && echo built >> /home/learner/lab/udt-1/build.txt 2>&1
  gcc -O2 -fPIC -shared -I "$(pg_config --includedir-server)" -o nomagic.so nomagic.c && echo built >> /home/learner/lab/udt-1/build.txt 2>&1
  stat -c '%a %U:%G %n' semver.so nomagic.so >> /home/learner/lab/udt-1/build.txt 2>&1
  nm -D --defined-only semver.so | grep ' T ' | awk '{print $3}' | sort | tr '\n' ' ' >> /home/learner/lab/udt-1/build.txt 2>&1
  echo >> /home/learner/lab/udt-1/build.txt
  nm -D --defined-only semver.so | grep -c ' T ' >> /home/learner/lab/udt-1/build.txt 2>&1
  psql -w -X -d learner -c "create function sv_nm() returns int as '/var/tmp/udt-lab-1/nomagic', 'nm_one' language c" > /home/learner/lab/udt-1/refusals.txt 2>&1
  psql -w -X -d learner -c "create function sv_nm() returns int as '/var/tmp/udt-lab-1/nosuch', 'nm_one' language c" >> /home/learner/lab/udt-1/refusals.txt 2>&1
  psql -w -X -d learner -c "create function sv_nm() returns int as '/var/tmp/udt-lab-1/semver', 'nosuchsymbol' language c" >> /home/learner/lab/udt-1/refusals.txt 2>&1
  psql -w -X -d learner -c "set check_function_bodies = off" -c "create function sv_nm() returns int as '/var/tmp/udt-lab-1/nosuch', 'nm_one' language c" >> /home/learner/lab/udt-1/refusals.txt 2>&1
  cp semver.so /home/learner/semver.so
  stat -c '%a %n' /home/learner >> /home/learner/lab/udt-1/refusals.txt 2>&1
  psql -w -X -d learner -c "create function sv_nm() returns int as '/home/learner/semver', 'nm_one' language c" >> /home/learner/lab/udt-1/refusals.txt 2>&1
  rm -f /home/learner/semver.so
  psql -w -X -d learner -tAc "select count(*) from pg_proc where proname = 'sv_nm'" >> /home/learner/lab/udt-1/refusals.txt 2>&1
  psql -w -X -q -d learner -c "create type sv_v" > /home/learner/lab/udt-1/type.txt 2>&1
  psql -w -X -d learner -tAc "select typname, typtype, typisdefined, typlen from pg_type where typname = 'sv_v'" >> /home/learner/lab/udt-1/type.txt 2>&1
  psql -w -X -d learner -c "create function sv_v_in(cstring) returns sv_v as '/var/tmp/udt-lab-1/semver', 'semver_in' language c immutable strict" >> /home/learner/lab/udt-1/type.txt 2>&1
  psql -w -X -d learner -c "create function sv_v_out(sv_v) returns cstring as '/var/tmp/udt-lab-1/semver', 'semver_out' language c immutable strict" >> /home/learner/lab/udt-1/type.txt 2>&1
  psql -w -X -d learner -c "create function sv_v_recv(internal) returns sv_v as '/var/tmp/udt-lab-1/semver', 'semver_recv' language c immutable strict" >> /home/learner/lab/udt-1/type.txt 2>&1
  psql -w -X -d learner -c "create function sv_v_send(sv_v) returns bytea as '/var/tmp/udt-lab-1/semver', 'semver_send' language c immutable strict" >> /home/learner/lab/udt-1/type.txt 2>&1
  psql -w -X -d learner -c "create type sv_v (internallength = 12, input = sv_v_in, output = sv_v_out, receive = sv_v_recv, send = sv_v_send, alignment = int4, storage = plain)" >> /home/learner/lab/udt-1/type.txt 2>&1
  psql -w -X -d learner -tAc "select '4.5.6'::sv_v" >> /home/learner/lab/udt-1/type.txt 2>&1
  psql -w -X -d learner -tAc "select typname, typlen, typbyval, typtype, typcategory, typisdefined, typdelim, typrelid, typelem, typarray <> 0 as has_array, typalign, typstorage, typbasetype, typtypmod, typcollation from pg_type where typname = 'sv_v'" >> /home/learner/lab/udt-1/type.txt 2>&1
  psql -w -X -d learner -tAc "select typinput::regproc, typoutput::regproc, typreceive::regproc, typsend::regproc, typanalyze::regproc, typsubscript::regproc from pg_type where typname = 'sv_v'" >> /home/learner/lab/udt-1/type.txt 2>&1
  psql -w -X -d learner -tAc "select typname, typlen, typelem::regtype, typdelim, typinput::regproc from pg_type where typname = '_sv_v'" >> /home/learner/lab/udt-1/type.txt 2>&1
  psql -w -X -d learner -c "select '4.5'::sv_v" > /home/learner/lab/udt-1/values.txt 2>&1
  psql -w -X -d learner -c "select '-4.5.6'::sv_v" >> /home/learner/lab/udt-1/values.txt 2>&1
  psql -w -X -d learner -c "select '4.5.6zz'::sv_v" >> /home/learner/lab/udt-1/values.txt 2>&1
  psql -w -X -d learner -tAc "select sv_v_send('1.2.3'), length(sv_v_send('1.2.3'))" >> /home/learner/lab/udt-1/values.txt 2>&1
  psql -w -X -d learner -tAc "select array['9.9.9','1.0.0']::sv_v[]" >> /home/learner/lab/udt-1/values.txt 2>&1
  psql -w -X -d learner -tAc "select unnest(array['9.9.9','1.0.0']::sv_v[])" >> /home/learner/lab/udt-1/values.txt 2>&1
  psql -w -X -d learner -tAc "select ('{9.9.9,1.0.0}'::sv_v[])[2]" >> /home/learner/lab/udt-1/values.txt 2>&1
  psql -w -X -d learner -tAc "select pg_column_size('4.5.6'::sv_v), pg_typeof('4.5.6'::sv_v)" >> /home/learner/lab/udt-1/values.txt 2>&1
  psql -w -X -d learner -tAc "select null::text::sv_v is null" >> /home/learner/lab/udt-1/values.txt 2>&1
  psql -w -X -q -d learner -c "drop type sv_v cascade" > /dev/null 2>&1
  psql -w -X -d learner -tAc "select (select count(*) from pg_type where typnamespace = 'public'::regnamespace), (select count(*) from pg_proc where pronamespace = 'public'::regnamespace)" >> /home/learner/lab/udt-1/values.txt 2>&1
  cd /var/tmp
  rm -f /var/tmp/udt-lab-1/semver.c /var/tmp/udt-lab-1/semver.so /var/tmp/udt-lab-1/nomagic.c /var/tmp/udt-lab-1/nomagic.so
  rmdir /var/tmp/udt-lab-1
  /bin/ls -d /var/tmp/udt-lab-1 >> /home/learner/lab/udt-1/values.txt 2>&1 || true
  cd /home/learner/lab/udt-1
checks:
  - name: "The source and the library"
    run: cd /home/learner/lab/udt-1 && test -s build.txt && cat build.txt
    expect: |
      117 semver.c
      6
      semver.c:1
      nomagic.c:0
      /usr/include/postgresql/18/server
      built
      built
      755 learner:learner semver.so
      755 learner:learner nomagic.so
      Pg_magic_func pg_finfo_semver_cmp pg_finfo_semver_in pg_finfo_semver_major pg_finfo_semver_out pg_finfo_semver_recv pg_finfo_semver_send semver_cmp semver_in semver_major semver_out semver_recv semver_send 
      13
  - name: "Four refusals from a create statement"
    run: cd /home/learner/lab/udt-1 && test -s refusals.txt && cat refusals.txt
    expect: |
      ERROR:  incompatible library "/var/tmp/udt-lab-1/nomagic.so": missing magic block
      HINT:  Extension libraries are required to use the PG_MODULE_MAGIC macro.
      ERROR:  could not access file "/var/tmp/udt-lab-1/nosuch": No such file or directory
      ERROR:  could not find function "nosuchsymbol" in file "/var/tmp/udt-lab-1/semver.so"
      SET
      ERROR:  could not access file "/var/tmp/udt-lab-1/nosuch": No such file or directory
      750 /home/learner
      ERROR:  could not access file "/home/learner/semver": Permission denied
      0
  - name: "A shell, four functions and the type"
    run: cd /home/learner/lab/udt-1 && test -s type.txt && cat type.txt
    expect: |
      sv_v|p|f|4
      NOTICE:  return type sv_v is only a shell
      CREATE FUNCTION
      NOTICE:  argument type sv_v is only a shell
      LINE 1: create function sv_v_out(sv_v) returns cstring as '/var/tmp/...
                                       ^
      CREATE FUNCTION
      NOTICE:  return type sv_v is only a shell
      CREATE FUNCTION
      NOTICE:  argument type sv_v is only a shell
      LINE 1: create function sv_v_send(sv_v) returns bytea as '/var/tmp/u...
                                        ^
      CREATE FUNCTION
      CREATE TYPE
      4.5.6
      sv_v|12|f|b|U|t|,|0|0|t|i|p|0|-1|0
      sv_v_in|sv_v_out|sv_v_recv|sv_v_send|-|-
      _sv_v|-1|sv_v|,|array_in
  - name: "Values in and out"
    run: cd /home/learner/lab/udt-1 && test -s values.txt && cat values.txt
    expect: |
      ERROR:  invalid input syntax for type semver: 4.5
      LINE 1: select '4.5'::sv_v
                     ^
      ERROR:  semver parts must not be negative: -4.5.6
      LINE 1: select '-4.5.6'::sv_v
                     ^
      ERROR:  invalid input syntax for type semver: 4.5.6zz
      LINE 1: select '4.5.6zz'::sv_v
                     ^
      \x000000010000000200000003|12
      {9.9.9,1.0.0}
      9.9.9
      1.0.0
      1.0.0
      12|sv_v
      t
      0|0
      ls: cannot access '/var/tmp/udt-lab-1': No such file or directory
```

```task
id: p-sv-table
title: "A column of it, in text and in binary"
folder: /home/learner/lab/udt-2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/udt-2
  rm -f /home/learner/lab/udt-2/table.txt /home/learner/lab/udt-2/binary.txt /home/learner/lab/udt-2/works.txt /home/learner/lab/udt-2/refused.txt
  cat > /home/learner/lab/udt-2/semver.c <<'SEMVER'
  #include "postgres.h"

  #include "fmgr.h"
  #include "libpq/pqformat.h"
  #include "utils/builtins.h"

  PG_MODULE_MAGIC;

  typedef struct Semver
  {
      int32 major;
      int32 minor;
      int32 patch;
  } Semver;

  static Semver *
  semver_make(int32 a, int32 b, int32 c)
  {
      Semver *v = (Semver *) palloc(sizeof(Semver));

      v->major = a;
      v->minor = b;
      v->patch = c;
      return v;
  }

  PG_FUNCTION_INFO_V1(semver_in);

  Datum
  semver_in(PG_FUNCTION_ARGS)
  {
      char *str = PG_GETARG_CSTRING(0);
      int a, b, c, n = 0;

      if (sscanf(str, "%d.%d.%d%n", &a, &b, &c, &n) != 3 || str[n] != '\0')
          ereport(ERROR,
                  (errcode(ERRCODE_INVALID_TEXT_REPRESENTATION),
                   errmsg("invalid input syntax for type semver: %s", str)));

      if (a < 0 || b < 0 || c < 0)
          ereport(ERROR,
                  (errcode(ERRCODE_INVALID_TEXT_REPRESENTATION),
                   errmsg("semver parts must not be negative: %s", str)));

      PG_RETURN_POINTER(semver_make(a, b, c));
  }

  PG_FUNCTION_INFO_V1(semver_out);

  Datum
  semver_out(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);

      PG_RETURN_CSTRING(psprintf("%d.%d.%d", v->major, v->minor, v->patch));
  }

  PG_FUNCTION_INFO_V1(semver_recv);

  Datum
  semver_recv(PG_FUNCTION_ARGS)
  {
      StringInfo buf = (StringInfo) PG_GETARG_POINTER(0);
      int32 a = pq_getmsgint(buf, 4);
      int32 b = pq_getmsgint(buf, 4);
      int32 c = pq_getmsgint(buf, 4);

      PG_RETURN_POINTER(semver_make(a, b, c));
  }

  PG_FUNCTION_INFO_V1(semver_send);

  Datum
  semver_send(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);
      StringInfoData buf;

      pq_begintypsend(&buf);
      pq_sendint32(&buf, v->major);
      pq_sendint32(&buf, v->minor);
      pq_sendint32(&buf, v->patch);
      PG_RETURN_BYTEA_P(pq_endtypsend(&buf));
  }

  static int
  semver_compare(Semver *x, Semver *y)
  {
      if (x->major != y->major)
          return x->major < y->major ? -1 : 1;
      if (x->minor != y->minor)
          return x->minor < y->minor ? -1 : 1;
      if (x->patch != y->patch)
          return x->patch < y->patch ? -1 : 1;
      return 0;
  }

  PG_FUNCTION_INFO_V1(semver_cmp);

  Datum
  semver_cmp(PG_FUNCTION_ARGS)
  {
      Semver *x = (Semver *) PG_GETARG_POINTER(0);
      Semver *y = (Semver *) PG_GETARG_POINTER(1);

      PG_RETURN_INT32(semver_compare(x, y));
  }

  PG_FUNCTION_INFO_V1(semver_major);

  Datum
  semver_major(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);

      PG_RETURN_INT32(v->major);
  }
  SEMVER
goal: |
  The lab folder already holds `semver.c`. Build it, define the type with all four conversion functions and an accessor for the first part, and then put a column of it in a table of three rows.

  1. `table.txt` -- the three rows, the two columns of the table as the attribute catalog describes them, the size and type of each value, the size of the table on disk, the rows in the text copy format, and the two json forms
  2. `binary.txt` -- the table written to a binary file and the byte count of that file, the file read back with the row count it produced, the count after the copies are deleted again, and the binary form of one value with the length of two of them
  3. `works.txt` -- the two counts, the values collected into an array, a default chosen for each row, a value cast to text with the type that comes out, the accessor over every row ordered by it, then an expression index on the accessor with its definition
  4. `refused.txt` -- the six things the type refuses, then the rows ordered by their text form which is the wrong order, then the three counts that prove nothing is left and the missing directory
hints:
  - 'The binary copy has to go through the client rather than the server, because the server cannot write into your directory.'
  - 'Reading the file back doubles the rows, so delete the copies by their physical location before counting again.'
  - 'The six refusals are an ordering, an aggregate, a distinct, a grouping, an operator and an index.'
  - 'The text order puts ten before two because the comparison is character by character.'
solution: |
  cd /home/learner/lab/udt-2
  # SOLUTION
  cd /home/learner/lab/udt-2
  psql -w -X -q -d learner -c "drop table if exists sv_rel cascade" -c "drop type if exists sv_v cascade" > /dev/null 2>&1
  rm -rf /var/tmp/udt-lab-2
  mkdir -p /var/tmp/udt-lab-2
  chmod 755 /var/tmp/udt-lab-2
  cp semver.c /var/tmp/udt-lab-2/semver.c
  chmod 644 /var/tmp/udt-lab-2/semver.c
  cd /var/tmp/udt-lab-2
  gcc -O2 -fPIC -shared -I "$(pg_config --includedir-server)" -o semver.so semver.c
  psql -w -X -q -d learner -c "create type sv_v" -c "create function sv_v_in(cstring) returns sv_v as '/var/tmp/udt-lab-2/semver', 'semver_in' language c immutable strict" -c "create function sv_v_out(sv_v) returns cstring as '/var/tmp/udt-lab-2/semver', 'semver_out' language c immutable strict" -c "create function sv_v_recv(internal) returns sv_v as '/var/tmp/udt-lab-2/semver', 'semver_recv' language c immutable strict" -c "create function sv_v_send(sv_v) returns bytea as '/var/tmp/udt-lab-2/semver', 'semver_send' language c immutable strict" -c "create type sv_v (internallength = 12, input = sv_v_in, output = sv_v_out, receive = sv_v_recv, send = sv_v_send, alignment = int4, storage = plain)" -c "create function sv_major(sv_v) returns int as '/var/tmp/udt-lab-2/semver', 'semver_major' language c immutable strict" > /dev/null 2>&1
  cd /home/learner/lab/udt-2
  psql -w -X -q -d learner -c "create table sv_rel (name text, v sv_v)" -c "insert into sv_rel values ('a','1.2.3'),('b','10.0.1'),('c','2.0.0')" > table.txt 2>&1
  psql -w -X -d learner -tAc "select name, v from sv_rel order by name" >> table.txt 2>&1
  psql -w -X -d learner -tAc "select attname, atttypid::regtype, attlen, attalign, attstorage, attbyval from pg_attribute where attrelid = 'sv_rel'::regclass and attnum > 0 order by attnum" >> table.txt 2>&1
  psql -w -X -d learner -tAc "select name, pg_column_size(v), pg_typeof(v) from sv_rel order by name" >> table.txt 2>&1
  psql -w -X -d learner -tAc "select pg_relation_size('sv_rel')" >> table.txt 2>&1
  psql -w -X -d learner -c "copy sv_rel to stdout" >> table.txt 2>&1
  psql -w -X -d learner -tAc "select to_json(v) from sv_rel order by name" >> table.txt 2>&1
  psql -w -X -d learner -tAc "select row_to_json(t) from sv_rel t order by name" >> table.txt 2>&1
  psql -w -X -d learner -c "\copy sv_rel to '/var/tmp/udt-lab-2/rel.bin' with (format binary)" > binary.txt 2>&1
  /usr/bin/wc -c /var/tmp/udt-lab-2/rel.bin >> binary.txt 2>&1
  psql -w -X -d learner -c "\copy sv_rel from '/var/tmp/udt-lab-2/rel.bin' with (format binary)" >> binary.txt 2>&1
  psql -w -X -d learner -tAc "select count(*) from sv_rel" >> binary.txt 2>&1
  psql -w -X -q -d learner -c "delete from sv_rel where ctid in (select ctid from sv_rel offset 3)" -tAc "select count(*) from sv_rel" >> binary.txt 2>&1
  psql -w -X -d learner -tAc "select sv_v_send('1.2.3'), length(sv_v_send('1.2.3')), length(sv_v_send('10.0.1'))" >> binary.txt 2>&1
  psql -w -X -d learner -tAc "select count(*), count(v) from sv_rel" > works.txt 2>&1
  psql -w -X -d learner -tAc "select array_agg(v) from sv_rel" >> works.txt 2>&1
  psql -w -X -d learner -tAc "select name, coalesce(v, '0.0.0') from sv_rel order by name" >> works.txt 2>&1
  psql -w -X -d learner -tAc "select '1.2.3'::sv_v::text, pg_typeof('1.2.3'::sv_v::text)" >> works.txt 2>&1
  psql -w -X -d learner -tAc "select name, sv_major(v) from sv_rel order by sv_major(v), name" >> works.txt 2>&1
  psql -w -X -q -d learner -c "create index sv_rel_m on sv_rel (sv_major(v))" >> works.txt 2>&1
  psql -w -X -d learner -tAc "select indexdef from pg_indexes where tablename = 'sv_rel'" >> works.txt 2>&1
  psql -w -X -q -d learner -c "drop index sv_rel_m" >> works.txt 2>&1
  psql -w -X -d learner -c "select * from sv_rel order by v" > refused.txt 2>&1
  psql -w -X -d learner -c "select max(v) from sv_rel" >> refused.txt 2>&1
  psql -w -X -d learner -c "select distinct v from sv_rel" >> refused.txt 2>&1
  psql -w -X -d learner -c "select v from sv_rel group by v" >> refused.txt 2>&1
  psql -w -X -d learner -c "select v = v from sv_rel limit 1" >> refused.txt 2>&1
  psql -w -X -d learner -c "create index sv_rel_v on sv_rel (v)" >> refused.txt 2>&1
  psql -w -X -d learner -tAc "select name, v::text from sv_rel order by v::text" >> refused.txt 2>&1
  psql -w -X -q -d learner -c "drop table sv_rel" -c "drop type sv_v cascade" > /dev/null 2>&1
  psql -w -X -d learner -tAc "select (select count(*) from pg_type where typnamespace = 'public'::regnamespace), (select count(*) from pg_proc where pronamespace = 'public'::regnamespace), (select count(*) from pg_class where relnamespace = 'public'::regnamespace)" >> refused.txt 2>&1
  cd /var/tmp
  rm -f /var/tmp/udt-lab-2/semver.c /var/tmp/udt-lab-2/semver.so /var/tmp/udt-lab-2/rel.bin
  rmdir /var/tmp/udt-lab-2
  /bin/ls -d /var/tmp/udt-lab-2 >> /home/learner/lab/udt-2/refused.txt 2>&1 || true
  cd /home/learner/lab/udt-2
checks:
  - name: "A table with a column of the type"
    run: cd /home/learner/lab/udt-2 && test -s table.txt && cat table.txt
    expect: |
      a|1.2.3
      b|10.0.1
      c|2.0.0
      name|text|-1|i|x|f
      v|sv_v|12|i|p|f
      a|12|sv_v
      b|12|sv_v
      c|12|sv_v
      8192
      a	1.2.3
      b	10.0.1
      c	2.0.0
      "1.2.3"
      "10.0.1"
      "2.0.0"
      {"name":"a","v":"1.2.3"}
      {"name":"b","v":"10.0.1"}
      {"name":"c","v":"2.0.0"}
  - name: "The binary pair carrying three rows"
    run: cd /home/learner/lab/udt-2 && test -s binary.txt && cat binary.txt
    expect: |
      COPY 3
      90 /var/tmp/udt-lab-2/rel.bin
      COPY 3
      6
      3
      \x000000010000000200000003|12|12
  - name: "What works with no operators"
    run: cd /home/learner/lab/udt-2 && test -s works.txt && cat works.txt
    expect: |
      3|3
      {1.2.3,10.0.1,2.0.0}
      a|1.2.3
      b|10.0.1
      c|2.0.0
      1.2.3|text
      a|1
      c|2
      b|10
      CREATE INDEX sv_rel_m ON public.sv_rel USING btree (sv_major(v))
  - name: "And the six things that do not"
    run: cd /home/learner/lab/udt-2 && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  could not identify an ordering operator for type sv_v
      LINE 1: select * from sv_rel order by v
                                            ^
      HINT:  Use an explicit ordering operator or modify the query.
      ERROR:  function max(sv_v) does not exist
      LINE 1: select max(v) from sv_rel
                     ^
      HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
      ERROR:  could not identify an equality operator for type sv_v
      LINE 1: select distinct v from sv_rel
                              ^
      ERROR:  could not identify an equality operator for type sv_v
      LINE 1: select v from sv_rel group by v
                                            ^
      ERROR:  operator does not exist: sv_v = sv_v
      LINE 1: select v = v from sv_rel limit 1
                       ^
      HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.
      ERROR:  data type sv_v has no default operator class for access method "btree"
      HINT:  You must specify an operator class for the index or define a default operator class for the data type.
      a|1.2.3
      b|10.0.1
      c|2.0.0
      0|0|0
      ls: cannot access '/var/tmp/udt-lab-2': No such file or directory
```

```task
id: p-sv-around
title: "A cast, a domain, two libraries and the other engines"
folder: /home/learner/lab/udt-3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/udt-3
  rm -f /home/learner/lab/udt-3/around.txt /home/learner/lab/udt-3/alter.txt /home/learner/lab/udt-3/libdir.txt /home/learner/lab/udt-3/engines.txt
  cat > /home/learner/lab/udt-3/semver.c <<'SEMVER'
  #include "postgres.h"

  #include "fmgr.h"
  #include "libpq/pqformat.h"
  #include "utils/builtins.h"

  PG_MODULE_MAGIC;

  typedef struct Semver
  {
      int32 major;
      int32 minor;
      int32 patch;
  } Semver;

  static Semver *
  semver_make(int32 a, int32 b, int32 c)
  {
      Semver *v = (Semver *) palloc(sizeof(Semver));

      v->major = a;
      v->minor = b;
      v->patch = c;
      return v;
  }

  PG_FUNCTION_INFO_V1(semver_in);

  Datum
  semver_in(PG_FUNCTION_ARGS)
  {
      char *str = PG_GETARG_CSTRING(0);
      int a, b, c, n = 0;

      if (sscanf(str, "%d.%d.%d%n", &a, &b, &c, &n) != 3 || str[n] != '\0')
          ereport(ERROR,
                  (errcode(ERRCODE_INVALID_TEXT_REPRESENTATION),
                   errmsg("invalid input syntax for type semver: %s", str)));

      if (a < 0 || b < 0 || c < 0)
          ereport(ERROR,
                  (errcode(ERRCODE_INVALID_TEXT_REPRESENTATION),
                   errmsg("semver parts must not be negative: %s", str)));

      PG_RETURN_POINTER(semver_make(a, b, c));
  }

  PG_FUNCTION_INFO_V1(semver_out);

  Datum
  semver_out(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);

      PG_RETURN_CSTRING(psprintf("%d.%d.%d", v->major, v->minor, v->patch));
  }

  PG_FUNCTION_INFO_V1(semver_recv);

  Datum
  semver_recv(PG_FUNCTION_ARGS)
  {
      StringInfo buf = (StringInfo) PG_GETARG_POINTER(0);
      int32 a = pq_getmsgint(buf, 4);
      int32 b = pq_getmsgint(buf, 4);
      int32 c = pq_getmsgint(buf, 4);

      PG_RETURN_POINTER(semver_make(a, b, c));
  }

  PG_FUNCTION_INFO_V1(semver_send);

  Datum
  semver_send(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);
      StringInfoData buf;

      pq_begintypsend(&buf);
      pq_sendint32(&buf, v->major);
      pq_sendint32(&buf, v->minor);
      pq_sendint32(&buf, v->patch);
      PG_RETURN_BYTEA_P(pq_endtypsend(&buf));
  }

  static int
  semver_compare(Semver *x, Semver *y)
  {
      if (x->major != y->major)
          return x->major < y->major ? -1 : 1;
      if (x->minor != y->minor)
          return x->minor < y->minor ? -1 : 1;
      if (x->patch != y->patch)
          return x->patch < y->patch ? -1 : 1;
      return 0;
  }

  PG_FUNCTION_INFO_V1(semver_cmp);

  Datum
  semver_cmp(PG_FUNCTION_ARGS)
  {
      Semver *x = (Semver *) PG_GETARG_POINTER(0);
      Semver *y = (Semver *) PG_GETARG_POINTER(1);

      PG_RETURN_INT32(semver_compare(x, y));
  }

  PG_FUNCTION_INFO_V1(semver_major);

  Datum
  semver_major(PG_FUNCTION_ARGS)
  {
      Semver *v = (Semver *) PG_GETARG_POINTER(0);

      PG_RETURN_INT32(v->major);
  }
  SEMVER
goal: |
  The lab folder already holds `semver.c`. Build it and define the type with only the text pair and an accessor, then add everything else around it.

  1. `around.txt` -- the cast count before, a cast from text created and its row, a domain over the type with a condition on the accessor, one value through it with its type, the refusal a failing value gives, the domain row, then a composite holding the type and one value of it read two ways
  2. `alter.txt` -- the four function columns the type does not have, the binary pair created and set on the type afterwards, the columns again, one binary form, then a second type built with the like option, the two rows side by side, one value of the second type with its size, and the two refusals that prove they are different types
  3. `libdir.txt` -- the library copied into the install directory with its mode and owner, a function naming it through the placeholder, the answer it gives, both functions with their library and symbol, the library search setting, the listing proving the copy is gone, then the role file with its password masked, the role created, who it is and whether it is a superuser, the refusal it gets for a function in C, and the four languages with their trusted flag and whether they have an access control list
  4. `engines.txt` -- the MySQL function table count and plugin directory and the refusal a function in a library gives and three versions in a text column sorted, then the SQLite function count and the refusal the same library gives it and the same three versions sorted, then the dependency refusal dropping the type gives, then the four counts and the missing directory and the MySQL table count that prove nothing is left
hints:
  - 'Setting the binary pair after the type exists takes one statement naming both.'
  - 'The like option copies the physical columns from another type, and the input and output functions still have to be the new type own.'
  - 'Copying into the install directory and removing it again both need a privileged command.'
  - 'The SQLite refusal names a symbol that lives in the Postgres server binary rather than in the library.'
solution: |
  cd /home/learner/lab/udt-3
  # SOLUTION
  cd /home/learner/lab/udt-3
  psql -w -X -q -d learner -c "drop type if exists sv_v cascade" -c "drop type if exists sv_b cascade" -c "drop type if exists sv_bare cascade" -c "drop type if exists sv_pin cascade" -c "drop domain if exists sv_stable cascade" -c "revoke create on schema public from sv_dev" -c "drop role if exists sv_dev" > /dev/null 2>&1
  mysql learner -e "drop table if exists sv_v" > /dev/null 2>&1
  rm -rf /var/tmp/udt-lab-3
  mkdir -p /var/tmp/udt-lab-3
  chmod 755 /var/tmp/udt-lab-3
  cp semver.c /var/tmp/udt-lab-3/semver.c
  chmod 644 /var/tmp/udt-lab-3/semver.c
  cd /var/tmp/udt-lab-3
  gcc -O2 -fPIC -shared -I "$(pg_config --includedir-server)" -o semver.so semver.c
  psql -w -X -q -d learner -c "create type sv_v" -c "create function sv_v_in(cstring) returns sv_v as '/var/tmp/udt-lab-3/semver', 'semver_in' language c immutable strict" -c "create function sv_v_out(sv_v) returns cstring as '/var/tmp/udt-lab-3/semver', 'semver_out' language c immutable strict" -c "create type sv_v (internallength = 12, input = sv_v_in, output = sv_v_out, alignment = int4, storage = plain)" -c "create function sv_major(sv_v) returns int as '/var/tmp/udt-lab-3/semver', 'semver_major' language c immutable strict" > /dev/null 2>&1
  cd /home/learner/lab/udt-3
  psql -w -X -d learner -tAc "select count(*) from pg_cast where castsource = 'sv_v'::regtype or casttarget = 'sv_v'::regtype" > around.txt 2>&1
  psql -w -X -q -d learner -c "create cast (text as sv_v) with inout as assignment" >> around.txt 2>&1
  psql -w -X -d learner -tAc "select castsource::regtype, casttarget::regtype, castfunc, castcontext, castmethod from pg_cast where casttarget = 'sv_v'::regtype" >> around.txt 2>&1
  psql -w -X -q -d learner -c "create domain sv_stable as sv_v check (sv_major(value) >= 1)" >> around.txt 2>&1
  psql -w -X -d learner -tAc "select '1.2.3'::sv_stable, pg_typeof('1.2.3'::sv_stable)" >> around.txt 2>&1
  psql -w -X -d learner -c "select '0.9.0'::sv_stable" >> around.txt 2>&1
  psql -w -X -d learner -tAc "select typname, typtype, typbasetype::regtype, typlen, typinput::regproc from pg_type where typname = 'sv_stable'" >> around.txt 2>&1
  psql -w -X -q -d learner -c "drop domain sv_stable" >> around.txt 2>&1
  psql -w -X -q -d learner -c "create type sv_pin as (pkg text, v sv_v)" >> around.txt 2>&1
  psql -w -X -d learner -tAc "select row('a','1.2.3')::sv_pin, (row('a','1.2.3')::sv_pin).v" >> around.txt 2>&1
  psql -w -X -q -d learner -c "drop type sv_pin" >> around.txt 2>&1
  psql -w -X -d learner -tAc "select typreceive::regproc, typsend::regproc, typanalyze::regproc, typsubscript::regproc from pg_type where typname = 'sv_v'" > alter.txt 2>&1
  psql -w -X -q -d learner -c "create function sv_v_recv(internal) returns sv_v as '/var/tmp/udt-lab-3/semver', 'semver_recv' language c immutable strict" -c "create function sv_v_send(sv_v) returns bytea as '/var/tmp/udt-lab-3/semver', 'semver_send' language c immutable strict" >> alter.txt 2>&1
  psql -w -X -d learner -c "alter type sv_v set (receive = sv_v_recv, send = sv_v_send)" >> alter.txt 2>&1
  psql -w -X -d learner -tAc "select typreceive::regproc, typsend::regproc from pg_type where typname = 'sv_v'" >> alter.txt 2>&1
  psql -w -X -d learner -tAc "select sv_v_send('5.6.7')" >> alter.txt 2>&1
  psql -w -X -q -d learner -c "create type sv_b" -c "create function sv_b_in(cstring) returns sv_b as '/var/tmp/udt-lab-3/semver', 'semver_in' language c immutable strict" -c "create function sv_b_out(sv_b) returns cstring as '/var/tmp/udt-lab-3/semver', 'semver_out' language c immutable strict" -c "create type sv_b (like = sv_v, input = sv_b_in, output = sv_b_out)" >> alter.txt 2>&1
  psql -w -X -d learner -tAc "select typname, typlen, typbyval, typalign, typstorage, typcategory from pg_type where typname in ('sv_v','sv_b') order by typname" >> alter.txt 2>&1
  psql -w -X -d learner -tAc "select '3.4.5'::sv_b, pg_column_size('3.4.5'::sv_b)" >> alter.txt 2>&1
  psql -w -X -d learner -c "select '3.4.5'::sv_b::sv_v" >> alter.txt 2>&1
  psql -w -X -d learner -c "select sv_major('3.4.5'::sv_b)" >> alter.txt 2>&1
  psql -w -X -q -d learner -c "drop type sv_b cascade" > /dev/null 2>&1
  sudo cp /var/tmp/udt-lab-3/semver.so /usr/lib/postgresql/18/lib/sv_lab.so
  stat -c '%a %U:%G %n' /usr/lib/postgresql/18/lib/sv_lab.so > libdir.txt 2>&1
  psql -w -X -q -d learner -c "create function sv_libdir(sv_v) returns int as '\$libdir/sv_lab', 'semver_major' language c immutable strict" >> libdir.txt 2>&1
  psql -w -X -d learner -tAc "select sv_libdir('7.1.1')" >> libdir.txt 2>&1
  psql -w -X -d learner -tAc "select proname, probin, prosrc from pg_proc where proname in ('sv_libdir','sv_major') order by 1" >> libdir.txt 2>&1
  psql -w -X -d learner -tAc "select name, setting, context from pg_settings where name = 'dynamic_library_path'" >> libdir.txt 2>&1
  psql -w -X -q -d learner -c "drop function sv_libdir(sv_v)" >> libdir.txt 2>&1
  sudo rm -f /usr/lib/postgresql/18/lib/sv_lab.so
  /bin/ls /usr/lib/postgresql/18/lib/sv_lab.so >> libdir.txt 2>&1
  printf "%s\n" "create role sv_dev login password 'labpass';" > /var/tmp/udt-lab-3/dev.sql
  printf "%s\n" "grant create on schema public to sv_dev;" >> /var/tmp/udt-lab-3/dev.sql
  sed -E "s/password '.*/password '<the password>';/" /var/tmp/udt-lab-3/dev.sql >> libdir.txt 2>&1
  psql -w -X -q -d learner -f /var/tmp/udt-lab-3/dev.sql >> libdir.txt 2>&1
  PGPASSWORD=labpass psql -h 127.0.0.1 -w -U sv_dev -d learner -tAc "select current_user, usesuper from pg_user where usename = current_user" >> libdir.txt 2>&1
  PGPASSWORD=labpass psql -h 127.0.0.1 -w -U sv_dev -d learner -c "create function sv_dev_f(int) returns int as '/var/tmp/udt-lab-3/semver', 'semver_major' language c" >> libdir.txt 2>&1
  PGPASSWORD=labpass psql -h 127.0.0.1 -w -U sv_dev -d learner -q -c "create type sv_dev_t as (a int)" -c "drop type sv_dev_t" >> libdir.txt 2>&1
  psql -w -X -d learner -tAc "select lanname, lanpltrusted, lanacl is null as acl_is_null from pg_language order by lanname" >> libdir.txt 2>&1
  psql -w -X -q -d learner -c "revoke create on schema public from sv_dev" -c "drop role sv_dev" >> libdir.txt 2>&1
  mysql learner -e "select count(*) as n from mysql.func; select @@plugin_dir" > engines.txt 2>&1
  mysql learner -e "create function sv_f returns integer soname 'semver.so'" >> engines.txt 2>&1
  mysql learner -e "create table sv_v (name varchar(10), v varchar(20)); insert into sv_v values ('a','1.2.3'),('b','10.0.1'),('c','2.0.0'); select name, v from sv_v order by v" >> engines.txt 2>&1
  sqlite3 sv.db "select (select count(*) from pragma_function_list)" >> engines.txt 2>&1
  sqlite3 sv.db "select load_extension('/var/tmp/udt-lab-3/semver')" >> engines.txt 2>&1
  sqlite3 sv.db "create table sv_v (name text, v text)" "insert into sv_v values ('a','1.2.3'),('b','10.0.1'),('c','2.0.0')" "select name, v from sv_v order by v" >> engines.txt 2>&1
  psql -w -X -d learner -c "drop type sv_v" >> engines.txt 2>&1
  psql -w -X -q -d learner -c "drop type sv_v cascade" > /dev/null 2>&1
  psql -w -X -d learner -tAc "select (select count(*) from pg_type where typnamespace = 'public'::regnamespace), (select count(*) from pg_proc where pronamespace = 'public'::regnamespace), (select count(*) from pg_cast where casttarget::regtype::text like 'sv_%'), (select count(*) from pg_roles where rolname like 'sv_%')" >> engines.txt 2>&1
  mysql learner -e "drop table sv_v; select count(*) as n from information_schema.tables where table_schema = 'learner'" >> engines.txt 2>&1
  cd /var/tmp
  rm -f /var/tmp/udt-lab-3/semver.c /var/tmp/udt-lab-3/semver.so /var/tmp/udt-lab-3/dev.sql /home/learner/lab/udt-3/sv.db
  rmdir /var/tmp/udt-lab-3
  /bin/ls -d /var/tmp/udt-lab-3 >> /home/learner/lab/udt-3/engines.txt 2>&1 || true
  cd /home/learner/lab/udt-3
checks:
  - name: "A cast, a domain and a composite"
    run: cd /home/learner/lab/udt-3 && test -s around.txt && cat around.txt
    expect: |
      0
      text|sv_v|0|a|i
      1.2.3|sv_stable
      ERROR:  value for domain sv_stable violates check constraint "sv_stable_check"
      sv_stable|d|sv_v|12|domain_in
      (a,1.2.3)|1.2.3
  - name: "Filling columns in and a second type"
    run: cd /home/learner/lab/udt-3 && test -s alter.txt && cat alter.txt
    expect: |
      -|-|-|-
      ALTER TYPE
      sv_v_recv|sv_v_send
      \x000000050000000600000007
      NOTICE:  return type sv_b is only a shell
      NOTICE:  argument type sv_b is only a shell
      LINE 1: create function sv_b_out(sv_b) returns cstring as '/var/tmp/...
                                       ^
      sv_b|12|f|i|p|U
      sv_v|12|f|i|p|U
      3.4.5|12
      ERROR:  cannot cast type sv_b to sv_v
      LINE 1: select '3.4.5'::sv_b::sv_v
                                  ^
      ERROR:  function sv_major(sv_b) does not exist
      LINE 1: select sv_major('3.4.5'::sv_b)
                     ^
      HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
  - name: "The install directory and who may use it"
    run: cd /home/learner/lab/udt-3 && test -s libdir.txt && cat libdir.txt
    expect: |
      755 root:root /usr/lib/postgresql/18/lib/sv_lab.so
      7
      sv_libdir|$libdir/sv_lab|semver_major
      sv_major|/var/tmp/udt-lab-3/semver|semver_major
      dynamic_library_path|$libdir|superuser
      ls: cannot access '/usr/lib/postgresql/18/lib/sv_lab.so': No such file or directory
      create role sv_dev login password '<the password>';
      grant create on schema public to sv_dev;
      sv_dev|f
      ERROR:  permission denied for language c
      c|f|t
      internal|f|t
      plpgsql|t|t
      sql|t|t
  - name: "The same question in the other two engines"
    run: cd /home/learner/lab/udt-3 && test -s engines.txt && cat engines.txt
    expect: |
      n
      0
      @@plugin_dir
      /usr/lib/mysql/plugin/
      ERROR 1126 (HY000) at line 1: Can't open shared library 'semver.so' (errno: 11 /usr/lib/mysql/plugin/semver.so: cannot open shared object file: No such file or directory)
      name	v
      a	1.2.3
      b	10.0.1
      c	2.0.0
      211
      Error: stepping, /var/tmp/udt-lab-3/semver.so: undefined symbol: psprintf
      a|1.2.3
      b|10.0.1
      c|2.0.0
      ERROR:  cannot drop type sv_v because other objects depend on it
      DETAIL:  function sv_v_in(cstring) depends on type sv_v
      function sv_v_out(sv_v) depends on type sv_v
      function sv_major(sv_v) depends on type sv_v
      cast from text to sv_v depends on type sv_v
      function sv_v_recv(internal) depends on type sv_v
      function sv_v_send(sv_v) depends on type sv_v
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      0|0|0|0
      n
      0
      ls: cannot access '/var/tmp/udt-lab-3': No such file or directory
```
