---
id: catalog-declarations
title: "How a catalog is declared"
summary: "Read a catalog declaration in the installed headers, follow it into postgres.bki and a live cluster, and say what the catalog version number protects."
minutes: 45
objectives:
  - "Read a CATALOG declaration and say what the generator makes from it."
  - "Follow one catalog from its header through postgres.bki into a running server."
  - "Say what initdb runs after the bootstrap, and which parts of the catalog are plain SQL."
  - "Say what the catalog version number protects, and what the other two engines do instead."
---

Six lessons of this module have read the catalogue as it exists in a running server: rows in `pg_class`, letters in `pg_depend`, counters in a statistics view, sixty five views in the standard's schema. This lesson reads the other end. Every one of those tables was declared in a C header in the source tree, and everything the server knows about it at run time was generated from that declaration before the server was compiled.

The reason to care is the question the lesson ends on. A catalogue is not a schema you can migrate. The column numbers are compiled into the server and into every module loaded alongside it, the row contents are written once by `initdb`, and there is a single integer whose job is to stop a server from opening a cluster whose catalogue was built by a different build. That integer is why adding a column to `pg_class` means a new major version, and why a beta tester who pulls a new commit has to start again.

Nothing here needs the source tree. The declarations are installed on this machine, because [[server-programming-in-c]] compiles against them, and the generated form of the whole catalogue ships in the package as a text file you can read.

## The lab

A folder of our own, two directory names worth remembering, and the course cluster to compare the files against.

```console runnable
$ mkdir -p /home/learner/lab/cd && cd /home/learner/lab/cd && echo "a folder of our own"
a folder of our own
```

```console runnable
$ H=/usr/include/postgresql/18/server/catalog && S=/usr/share/postgresql/18 && echo "the two directories this lesson reads"
the two directories this lesson reads
```

The first is what the package installs for the server to read at `initdb` time. Twenty entries, and five of them matter to this lesson.

```console runnable
$ ls -1 $S
catalog_version
contrib
errcodes.txt
extension
information_schema.sql
man
pg_hba.conf.sample
pg_ident.conf.sample
pg_service.conf.sample
postgres.bki
postgresql.conf.sample
psqlrc.sample
snowball_create.sql
sql_features.txt
system_constraints.sql
system_functions.sql
system_views.sql
timezonesets
tsearch_data
typedefs.list
```

The second is what the package installs for a C module to compile against. A hundred and forty seven headers, one pair per catalogue.

```console runnable
$ ls -1 $H | wc -l
147
```

```console runnable
$ Q="psql -w -X -d learner" && echo "the course cluster, to compare the files with the server"
the course cluster, to compare the files with the server
```

## A catalogue is a C struct

Here is the declaration of `pg_class`. One line, and it carries four separate facts.

```console runnable
$ grep -n "CATALOG(" $H/pg_class.h
32:CATALOG(pg_class,1259,RelationRelationId) BKI_BOOTSTRAP BKI_ROWTYPE_OID(83,RelationRelation_Rowtype_Id) BKI_SCHEMA_MACRO
```

The name of the catalogue, the oid of the table itself, the C name of that oid, and then three annotations: this one bootstraps, its row type has oid 83, and a schema macro should be generated for it.

What follows is an ordinary C struct, one field per column, in order, with a comment per field. The first twenty five lines of it:

```console runnable
$ sed -n '/^CATALOG(pg_class/,/reltablespace/p' $H/pg_class.h
CATALOG(pg_class,1259,RelationRelationId) BKI_BOOTSTRAP BKI_ROWTYPE_OID(83,RelationRelation_Rowtype_Id) BKI_SCHEMA_MACRO
{
	/* oid */
	Oid			oid;

	/* class name */
	NameData	relname;

	/* OID of namespace containing this class */
	Oid			relnamespace BKI_DEFAULT(pg_catalog) BKI_LOOKUP(pg_namespace);

	/* OID of entry in pg_type for relation's implicit row type, if any */
	Oid			reltype BKI_LOOKUP_OPT(pg_type);

	/* OID of entry in pg_type for underlying composite type, if any */
	Oid			reloftype BKI_DEFAULT(0) BKI_LOOKUP_OPT(pg_type);

	/* class owner */
	Oid			relowner BKI_DEFAULT(POSTGRES) BKI_LOOKUP(pg_authid);

	/* access method; 0 if not a table / index */
	Oid			relam BKI_DEFAULT(heap) BKI_LOOKUP_OPT(pg_am);

	/* identifier of physical storage file */
	/* relfilenode == 0 means it is a "mapped" relation, see relmapper.c */
	Oid			relfilenode BKI_DEFAULT(0);

	/* identifier of table space for relation (0 means default for database) */
	Oid			reltablespace BKI_DEFAULT(0) BKI_LOOKUP_OPT(pg_tablespace);
```

The field names are the column names. The C types are the storage types: `NameData` for a `name`, `Oid` for an oid, and further down `float4` for `reltuples`. And hanging off the fields are more annotations, which is where the data goes that a C struct has nowhere to keep.

```console runnable
$ grep -o "BKI_[A-Z_]*" $H/pg_class.h | sort | uniq -c | sort -rn
     32 BKI_DEFAULT
      6 BKI_LOOKUP_OPT
      2 BKI_LOOKUP
      2 BKI_BOOTSTRAP
      1 BKI_SCHEMA_MACRO
      1 BKI_ROWTYPE_OID
```

`BKI_DEFAULT` gives the value to use when a row in the data file leaves the column out, which is why the data files are readable at all. `BKI_LOOKUP` says the column holds an oid from another catalogue, so the data file may write `pg_namespace` and the generator will turn it into a number. `BKI_LOOKUP_OPT` is the same with zero allowed.

None of this reaches the compiler. Every one of those macros is defined as nothing.

```console runnable
$ grep -n "^#define BKI_" $H/genbki.h
26:#define BKI_BOOTSTRAP
27:#define BKI_SHARED_RELATION
28:#define BKI_ROWTYPE_OID(oid,oidmacro)
29:#define BKI_SCHEMA_MACRO
32:#define BKI_FORCE_NULL
33:#define BKI_FORCE_NOT_NULL
35:#define BKI_DEFAULT(value)
37:#define BKI_ARRAY_DEFAULT(value)
46:#define BKI_LOOKUP(catalog)
47:#define BKI_LOOKUP_OPT(catalog)
```

The comment above them says so in the plainest terms, and tells you what the lookup annotations are really for.

```console runnable
$ sed -n '/Columns that are marked with a BKI_LOOKUP rule/,+6p' $H/genbki.h
 * Columns that are marked with a BKI_LOOKUP rule do not need an explicit
 * DECLARE_FOREIGN_KEY macro, as genbki.pl can infer the FK relationship
 * from that.  Thus, these macros are only needed in special cases.
 *
 * The macro definitions are just to keep the C compiler from spitting up.
 */
#define DECLARE_FOREIGN_KEY(cols,reftbl,refcols) extern int no_such_variable
```

So one header is two documents in one file: a C struct for the compiler, and a declaration for a Perl script called `genbki.pl` that reads the same file and writes out everything else.

## The numbers in the declaration are the numbers in the server

The declaration said 1259 and 83. Ask the running server.

```console runnable
$ $Q -tAc "select 'pg_class'::regclass::oid as the_oid_in_the_server, (select oid from pg_type where typname = 'pg_class') as the_rowtype_oid"
1259|83
```

Both of them, in a cluster created years after that header was written. The numbers are not allocated at `initdb` time; they are in the source.

Beside every `pg_class.h` in that directory is a `pg_class_d.h`, and that is the generated half. It holds the oids as C constants:

```console runnable
$ grep -E "^#define (RelationRelationId|RelationRelation_Rowtype_Id|Class[A-Za-z]*IndexId)" $H/pg_class_d.h
#define RelationRelationId 1259
#define RelationRelation_Rowtype_Id 83
#define ClassOidIndexId 2662
#define ClassNameNspIndexId 2663
#define ClassTblspcRelfilenodeIndexId 3455
```

Then a constant per column, which is the column's attribute number:

```console runnable
$ grep "^#define Anum_pg_class" $H/pg_class_d.h | head -12
#define Anum_pg_class_oid 1
#define Anum_pg_class_relname 2
#define Anum_pg_class_relnamespace 3
#define Anum_pg_class_reltype 4
#define Anum_pg_class_reloftype 5
#define Anum_pg_class_relowner 6
#define Anum_pg_class_relam 7
#define Anum_pg_class_relfilenode 8
#define Anum_pg_class_reltablespace 9
#define Anum_pg_class_relpages 10
#define Anum_pg_class_reltuples 11
#define Anum_pg_class_relallvisible 12
```

```console runnable
$ grep -c "^#define Anum_pg_class" $H/pg_class_d.h
34
```

```console runnable
$ grep "^#define Natts_pg_class" $H/pg_class_d.h
#define Natts_pg_class 34
```

Thirty four of them, and a count. Compare with what the server says about its own table:

```console runnable
$ $Q -tAc "select relnatts as what_the_server_says from pg_class where oid = 'pg_class'::regclass"
34
```

This is the thing to hold on to. A C function that reads a `pg_class` row does not name the column; it passes `Anum_pg_class_relname` to a function that extracts attribute 2. The name exists at compile time only. The server's own code, every extension, and every module in [[extensions]] that touches a catalogue row were all compiled against one particular numbering.

The generated header says where it came from, and what not to do with it.

```console runnable
$ sed -n '9,16p' $H/pg_class_d.h
 * NOTES
 *  ******************************
 *  *** DO NOT EDIT THIS FILE! ***
 *  ******************************
 *
 *  It has been GENERATED by src/backend/catalog/genbki.pl
 *
 *-------------------------------------------------------------------------
```

## Every catalogue

Counting the files with a `CATALOG` line gives sixty five.

```console runnable
$ grep -l "CATALOG(" $H/*.h | wc -l
65
```

Counting only the ones whose name begins with `pg_` gives sixty four.

```console runnable
$ grep -l "CATALOG(" $H/pg_*.h | wc -l
64
```

The sixty fifth is `genbki.h`, where the macro itself is defined, and the definition shows what a catalogue declaration really is: a typedef for a struct called `FormData_` plus the catalogue's name.

```console runnable
$ grep -n "define CATALOG" $H/genbki.h
23:#define CATALOG(name,oid,oidmacro)	typedef struct CppConcat(FormData_,name)
```

Sixty four declarations, and sixty four tables in `pg_catalog` in the server.

```console runnable
$ $Q -tAc "select count(*) as catalogue_tables_in_the_server from pg_class where relnamespace = 'pg_catalog'::regnamespace and relkind = 'r'"
64
```

Four of them bootstrap.

```console runnable
$ grep -l "BKI_BOOTSTRAP" $H/pg_*.h
/usr/include/postgresql/18/server/catalog/pg_attribute.h
/usr/include/postgresql/18/server/catalog/pg_class.h
/usr/include/postgresql/18/server/catalog/pg_proc.h
/usr/include/postgresql/18/server/catalog/pg_type.h
```

Those four are the ones the server has to be able to read before it can read anything, which is why they are the four whose files cannot be found by looking in `pg_class`, as the first lesson of this module found when their `relfilenode` turned out to be zero.

```console runnable
$ $Q -c "select relname, relfilenode from pg_class where relname in ('pg_class', 'pg_attribute', 'pg_proc', 'pg_type') order by 1"
   relname    | relfilenode 
--------------+-------------
 pg_attribute |           0
 pg_class     |           0
 pg_proc      |           0
 pg_type      |           0
(4 rows)
```

Eleven headers mark their catalogue as shared, meaning one copy for the whole cluster rather than one per database.

```console runnable
$ grep -l "BKI_SHARED_RELATION" $H/pg_*.h | wc -l
11
```

```console runnable
$ $Q -tAc "select count(*) as shared_catalogues_in_the_server from pg_class where relisshared and relkind = 'r'"
11
```

That list is the same eleven the dependency lesson ran into from the other side: a role lives in one of them, which is why a second catalogue exists to record what depends on a role.

## The declarations that are not columns

Below the struct, a header declares the catalogue's indexes, its toast table, and the foreign keys the generator could not infer. Across all the headers:

```console runnable
$ grep -ho "DECLARE_[A-Z_]*" $H/*.h | sort | uniq -c | sort -rn
     64 DECLARE_UNIQUE_INDEX_PKEY
     50 DECLARE_UNIQUE_INDEX
     28 DECLARE_TOAST
     16 DECLARE_INDEX
     10 DECLARE_TOAST_WITH_MACRO
      7 DECLARE_FOREIGN_KEY
      5 DECLARE_ARRAY_FOREIGN_KEY
      4 DECLARE_ARRAY_FOREIGN_KEY_OPT
      3 DECLARE_OID_DEFINING_MACRO
      1 DECLARE_FOREIGN_KEY_OPT
```

Counted in the catalogue headers alone, leaving out the macro definitions in `genbki.h`:

```console runnable
$ grep -ho "DECLARE_UNIQUE_INDEX[_A-Z]*\|DECLARE_INDEX" $H/pg_*.h | sort | uniq -c
     14 DECLARE_INDEX
     48 DECLARE_UNIQUE_INDEX
     62 DECLARE_UNIQUE_INDEX_PKEY
```

A hundred and ten unique indexes and fourteen ordinary ones. In `pg_class.h` the three lines look like this:

```console runnable
$ grep -n "DECLARE_" $H/pg_class.h
158:DECLARE_UNIQUE_INDEX_PKEY(pg_class_oid_index, 2662, ClassOidIndexId, pg_class, btree(oid oid_ops));
159:DECLARE_UNIQUE_INDEX(pg_class_relname_nsp_index, 2663, ClassNameNspIndexId, pg_class, btree(relname name_ops, relnamespace oid_ops));
160:DECLARE_INDEX(pg_class_tblspc_relfilenode_index, 3455, ClassTblspcRelfilenodeIndexId, pg_class, btree(reltablespace oid_ops, relfilenode oid_ops));
```

Name, oid, C name, table, access method and column list, with an operator class per column. The three indexes that exist on `pg_class` in the server:

```console runnable
$ $Q -c "select indexrelid::regclass as the_index, indisunique, indisprimary from pg_index where indrelid = 'pg_class'::regclass order by 1"
             the_index             | indisunique | indisprimary 
-----------------------------------+-------------+--------------
 pg_class_oid_index                | t           | t
 pg_class_relname_nsp_index        | t           | f
 pg_class_tblspc_relfilenode_index | f           | f
(3 rows)
```

The one marked `PKEY` is the one the server will later make a primary key, which is the subject of a separate file further down this lesson.

Foreign keys are declared only where the generator cannot work them out, which is four headers.

```console runnable
$ grep -l "DECLARE_FOREIGN_KEY" $H/pg_*.h
/usr/include/postgresql/18/server/catalog/pg_attrdef.h
/usr/include/postgresql/18/server/catalog/pg_description.h
/usr/include/postgresql/18/server/catalog/pg_shdescription.h
/usr/include/postgresql/18/server/catalog/pg_statistic.h
```

```console runnable
$ grep -h "FOREIGN_KEY" $H/pg_constraint.h $H/pg_trigger.h $H/pg_statistic.h
DECLARE_ARRAY_FOREIGN_KEY_OPT((conrelid, conkey), pg_attribute, (attrelid, attnum));
DECLARE_ARRAY_FOREIGN_KEY((confrelid, confkey), pg_attribute, (attrelid, attnum));
DECLARE_ARRAY_FOREIGN_KEY((tgrelid, tgattr), pg_attribute, (attrelid, attnum));
DECLARE_FOREIGN_KEY((starelid, staattnum), pg_attribute, (attrelid, attnum));
```

The array forms are for a column holding a list of attribute numbers, which is a shape no real foreign key could express. These declarations, plus every `BKI_LOOKUP` annotation, are what the function from the helper function lesson returns.

```console runnable
$ $Q -tAc "select count(*) as rows_the_function_returns from pg_get_catalog_foreign_keys()"
219
```

## Where the oids come from

Three constants divide the oid space, and they are the reason anything in a catalogue can be told apart from anything you made.

```console runnable
$ grep -n "FirstGenbkiObjectId\|FirstUnpinnedObjectId\|FirstNormalObjectId" /usr/include/postgresql/18/server/access/transam.h
195:#define FirstGenbkiObjectId		10000
196:#define FirstUnpinnedObjectId	12000
197:#define FirstNormalObjectId		16384
```

Below ten thousand are the oids written by hand in the source tree, like 1259 above. From ten thousand to just under twelve thousand are oids the generator assigns to data rows that did not ask for one. From twelve thousand to just under sixteen thousand three hundred and eighty four are assigned while `initdb` runs its SQL scripts. Everything from sixteen thousand three hundred and eighty four up was made after the cluster existed, by somebody.

That last line is the one the dependency lesson used: an object whose oid is below it is pinned, and the server refuses to drop it, by arithmetic rather than by a row.

## The file the package actually ships

The data files in the source tree are not installed. What is installed is their result: one text file holding the whole catalogue as the bootstrap program wants it.

```console runnable
$ wc -l < $S/postgres.bki
11870
```

Eleven thousand eight hundred and seventy lines, and the first twelve are the first catalogue being created.

```console runnable
$ head -12 $S/postgres.bki
# PostgreSQL 18
create pg_proc 1255 bootstrap rowtype_oid 81
 (
 oid = oid ,
 proname = name ,
 pronamespace = oid ,
 proowner = oid ,
 prolang = oid ,
 procost = float4 ,
 prorows = float4 ,
 provariadic = oid ,
 prosupport = regproc ,
```

A version comment, then `create pg_proc`, its oid, the word `bootstrap`, the row type oid, and a column list of name and type pairs. This is `pg_proc.h` after the generator has been over it.

The file has very few kinds of line.

```console runnable
$ awk '{print $1}' $S/postgres.bki | sort | uniq -c | sort -rn | head -8
  10792 insert
    159 declare
     64 create
     64 close
     64 )
     64 (
     60 open
     42 oid
```

Ten thousand seven hundred and ninety two inserts, a hundred and fifty nine declares, sixty four creates, sixty four closes and sixty opens. Our catalogue is created three thousand eight hundred lines in.

```console runnable
$ grep -n "^create pg_class " $S/postgres.bki
3836:create pg_class 1259 bootstrap rowtype_oid 83
```

```console runnable
$ sed -n '/^create pg_class /,/^)/p' $S/postgres.bki | head -8
create pg_class 1259 bootstrap rowtype_oid 83
 (
 oid = oid ,
 relname = name ,
 relnamespace = oid ,
 reltype = oid ,
 reloftype = oid ,
 relowner = oid ,
```

The same columns, in the same order, with the annotations resolved away. And immediately after the create comes the row that describes `pg_class` to itself, the first insert of the catalogue:

```console runnable
$ grep -m 1 "^insert ( 1259" $S/postgres.bki | cut -c1-110
insert ( 1259 oid 26 4 1 -1 0 t i p '' t f f '' '' f t 0 0 _null_ _null_ _null_ _null_ _null_ )
```

Nothing in that line says which catalogue it belongs to. It belongs to whichever catalogue was last created or opened, which is what the sixty opens are for: the four bootstrap catalogues take their rows straight after their create, and the other sixty are opened, filled and closed.

The declares are the indexes and the toast tables.

```console runnable
$ grep "^declare" $S/postgres.bki | awk '{print $2}' | sort | uniq -c
     14 index
     35 toast
    110 unique
```

A hundred and ten unique, fourteen ordinary, thirty five toast: exactly the numbers the headers declared. Our index, by name:

```console runnable
$ grep -n "^declare unique index pg_class_oid_index" $S/postgres.bki
11752:declare unique index pg_class_oid_index 2662 on pg_class using btree(oid oid_ops)
```

```console runnable
$ grep -c "^declare toast" $S/postgres.bki
35
```

```console runnable
$ grep -ho "DECLARE_TOAST[_A-Z]*" $H/pg_*.h | sort | uniq -c
     27 DECLARE_TOAST
      8 DECLARE_TOAST_WITH_MACRO
```

Twenty seven plus eight is thirty five.

The last line of the file is the one that turns all those declarations into real indexes.

```console runnable
$ tail -2 $S/postgres.bki
declare unique index pg_subscription_rel_srrelid_srsubid_index 6117 on pg_subscription_rel using btree(srrelid oid_ops, srsubid oid_ops)
build indices
```

Which catalogues hold the rows is worth one look, because it is not the ones you would guess.

```console runnable
$ awk '/^create /{c=$2} /^open /{c=$2} /^insert/{n[c]++} END {for (k in n) print n[k], k}' $S/postgres.bki | sort -rn | head -6
3675 pg_description
3397 pg_proc
945 pg_amop
799 pg_operator
714 pg_amproc
235 pg_cast
```

Three thousand six hundred and seventy five rows of `pg_description` is one comment per built-in object, and three thousand three hundred and ninety seven rows of `pg_proc` is the built-in functions. Between them they are two thirds of the file.

```console runnable
$ grep -c "^open \|^close \|^create " $S/postgres.bki
188
```

A small catalogue is small enough to read whole. `pg_am` is created without the word `bootstrap`:

```console runnable
$ grep -A 1 "^create pg_am " $S/postgres.bki | head -4
create pg_am 2601
 (
```

```console runnable
$ awk '/^open pg_am$/,/^close pg_am$/' $S/postgres.bki | grep -c "^insert"
7
```

```console runnable
$ awk '/^open pg_am$/,/^close pg_am$/' $S/postgres.bki | grep "^insert" | cut -c1-70
insert ( 2 heap 3 t )
insert ( 403 btree 330 i )
insert ( 405 hash 331 i )
insert ( 783 gist 332 i )
insert ( 2742 gin 333 i )
insert ( 4000 spgist 334 i )
insert ( 3580 brin 335 i )
```

Seven rows, and each is an access method: an oid, a name, the oid of its handler function, and a letter for whether it indexes or stores tables. The same seven, read from the server:

```console runnable
$ $Q -c "select oid, amname, amhandler, amtype from pg_am order by oid"
 oid  | amname |      amhandler       | amtype 
------+--------+----------------------+--------
    2 | heap   | heap_tableam_handler | t
  403 | btree  | bthandler            | i
  405 | hash   | hashhandler          | i
  783 | gist   | gisthandler          | i
 2742 | gin    | ginhandler           | i
 3580 | brin   | brinhandler          | i
 4000 | spgist | spghandler           | i
(7 rows)
```

The handler column came out as a name rather than a number because `pg_am.h` marks it `BKI_LOOKUP(pg_proc)`, and the lookup happened when the generator ran. This is the whole of what [[access-method-interfaces]] has to register.

## What initdb runs after the bootstrap

The bootstrap program can create tables and insert rows. It cannot create a view, grant a privilege or define a function, so everything in the catalogue that needs real SQL is a script, and the scripts are the other four files in that directory.

Eighty views in one of them:

```console runnable
$ grep -c "^CREATE VIEW\|^CREATE OR REPLACE VIEW" $S/system_views.sql
80
```

```console runnable
$ grep "^CREATE VIEW pg_stat_activity\|^CREATE VIEW pg_tables\|^CREATE VIEW pg_indexes" $S/system_views.sql
CREATE VIEW pg_tables AS
CREATE VIEW pg_indexes AS
CREATE VIEW pg_stat_activity AS
```

Eighty, and eighty views in `pg_catalog` in the server:

```console runnable
$ $Q -tAc "select count(*) as views_in_pg_catalog from pg_class where relnamespace = 'pg_catalog'::regnamespace and relkind = 'v'"
80
```

So `pg_tables` and `pg_stat_activity` are not built in at all. They are `CREATE VIEW` statements in a text file, run once when the cluster was created, and you can read the one behind the table listing you have used all course:

```console runnable
$ sed -n '/^CREATE VIEW pg_tables/,/^$/p' $S/system_views.sql | head -14
CREATE VIEW pg_tables AS
    SELECT
        N.nspname AS schemaname,
        C.relname AS tablename,
        pg_get_userbyid(C.relowner) AS tableowner,
        T.spcname AS tablespace,
        C.relhasindex AS hasindexes,
        C.relhasrules AS hasrules,
        C.relhastriggers AS hastriggers,
        C.relrowsecurity AS rowsecurity
    FROM pg_class C LEFT JOIN pg_namespace N ON (N.oid = C.relnamespace)
         LEFT JOIN pg_tablespace T ON (T.oid = C.reltablespace)
    WHERE C.relkind IN ('r', 'p');
```

The primary keys on the catalogues are a second script, because the bootstrap can build an index but cannot make it a constraint.

```console runnable
$ grep -c "" $S/system_constraints.sql
220
```

```console runnable
$ head -3 $S/system_constraints.sql
ALTER TABLE pg_proc ADD PRIMARY KEY USING INDEX pg_proc_oid_index;

ALTER TABLE pg_proc ADD UNIQUE USING INDEX pg_proc_proname_args_nsp_index;
```

```console runnable
$ grep -c "ADD PRIMARY KEY\|ADD UNIQUE" $S/system_constraints.sql
110
```

A hundred and ten statements, which is the hundred and ten unique indexes from the headers, arriving as constraint rows at last.

```console runnable
$ $Q -c "select contype, count(*) from pg_constraint c join pg_class r on r.oid = c.conrelid where r.relnamespace = 'pg_catalog'::regnamespace group by 1 order by 1"
 contype | count 
---------+-------
 n       |    82
 p       |    62
 u       |    48
(3 rows)
```

Sixty two primary keys and forty eight uniques is the hundred and ten. The eighty two not null rows are the other thing [[constraints]] said became a row of its own in version seventeen.

A third script defines the built-in functions that are written in SQL rather than C.

```console runnable
$ grep -c "^CREATE OR REPLACE FUNCTION" $S/system_functions.sql
82
```

```console runnable
$ grep "^CREATE OR REPLACE FUNCTION" $S/system_functions.sql | head -5
CREATE OR REPLACE FUNCTION lpad(text, integer)
CREATE OR REPLACE FUNCTION rpad(text, integer)
CREATE OR REPLACE FUNCTION "substring"(text, text, text)
CREATE OR REPLACE FUNCTION bit_length(bit)
CREATE OR REPLACE FUNCTION bit_length(bytea)
```

```console runnable
$ grep -n "LANGUAGE internal\|LANGUAGE sql" $S/system_functions.sql | wc -l
53
```

So `lpad` with two arguments is a one line SQL function over the three argument one, created at `initdb` time by a script, and not compiled into the server at all.

The fourth script is the one the last lesson spent its whole length on.

```console runnable
$ grep -c "^CREATE VIEW" $S/information_schema.sql
65
```

```console runnable
$ grep -c "^CREATE DOMAIN" $S/information_schema.sql
5
```

Sixty five views and five domains, which are exactly the sixty five and the five that lesson counted in a live cluster. The schema is a text file. Its one `CREATE TABLE` is the conformance list:

```console runnable
$ grep -n "^CREATE TABLE sql_features" $S/information_schema.sql
1710:CREATE TABLE sql_features (
```

The domain that made a `WHERE` clause an error, in the two lines that define it:

```console runnable
$ sed -n '/^CREATE DOMAIN yes_or_no/,+1p' $S/information_schema.sql
CREATE DOMAIN yes_or_no AS character varying(3) COLLATE "C"
    CONSTRAINT yes_or_no_check CHECK (value IN ('YES', 'NO'));
```

And the first lines of the view that lesson read most often, with the casts to those domains in plain sight:

```console runnable
$ sed -n '/^CREATE VIEW tables AS/,+12p' $S/information_schema.sql
CREATE VIEW tables AS
    SELECT CAST(current_database() AS sql_identifier) AS table_catalog,
           CAST(nc.nspname AS sql_identifier) AS table_schema,
           CAST(c.relname AS sql_identifier) AS table_name,

           CAST(
             CASE WHEN nc.oid = pg_my_temp_schema() THEN 'LOCAL TEMPORARY'
                  WHEN c.relkind IN ('r', 'p') THEN 'BASE TABLE'
                  WHEN c.relkind = 'v' THEN 'VIEW'
                  WHEN c.relkind = 'f' THEN 'FOREIGN'
                  ELSE null END
             AS character_data) AS table_type,
```

```console runnable
$ grep -c "GRANT SELECT" $S/information_schema.sql
62
```

The conformance table's rows are a text file too, tab separated, one line per feature.

```console runnable
$ wc -l < $S/sql_features.txt
755
```

```console runnable
$ head -3 $S/sql_features.txt
B011	Embedded Ada			NO	
B012	Embedded C			YES	
B013	Embedded COBOL			NO	
```

Seven hundred and fifty five lines, and seven hundred and fifty five rows in the table:

```console runnable
$ $Q -tAc "select count(*) as rows_in_the_table from information_schema.sql_features"
755
```

That is the answer to the question the last lesson left open. The four tables exist because no other part of the server knows which features of the standard it implements, and the list is maintained by hand in the source tree and loaded as data.

Two more files in the same directory are the same idea for other hand maintained lists. The text search configurations are a script:

```console runnable
$ grep -c "" $S/snowball_create.sql
1253
```

And the error codes are a table of their own format, which generates both the C constants and the documentation.

```console runnable
$ grep -c "^Section" $S/errcodes.txt
43
```

```console runnable
$ grep -c "^[0-9A-Z][0-9A-Z]" $S/errcodes.txt
268
```

```console runnable
$ grep "unique_violation" $S/errcodes.txt
23505    E    ERRCODE_UNIQUE_VIOLATION                                       unique_violation
```

Two hundred and sixty eight codes in forty three sections, and a fourth column giving the name that appears in a client library. The last file is not about the catalogue at all; it is the list of type names used to keep the source formatted.

```console runnable
$ grep -c "" $S/typedefs.list
4346
```

## The catalog version number

One integer in one header governs whether a server will open a cluster at all.

```console runnable
$ grep "CATALOG_VERSION_NO" $H/catversion.h
#define CATALOG_VERSION_NO	202506291
```

The package writes the same number into a file beside the scripts, with the control file version glued on after it.

```console runnable
$ cat $S/catalog_version
202506291-1800
```

The header says what the rule is, and the rule is addressed to the developer rather than to you.

```console runnable
$ sed -n '/The rule for developers is/,+3p' $H/catversion.h
 * The rule for developers is: if you commit a change that requires
 * an initdb, you should update the catalog version number (as well as
 * notifying the pgsql-hackers mailing list, which has been the
 * informal practice for a long time).
```

That is the sentence this lesson exists to explain. Any commit that changes what `initdb` would produce has to change this number. The format is a date and a counter.

```console runnable
$ sed -n '/following the .YYYYMMDDN. style/,+3p' $H/catversion.h
 * following the "YYYYMMDDN" style often used for DNS zone serial numbers.
 * YYYYMMDD are the date of the change, and N is the number of the change
 * on that day.  (Hopefully we'll never commit ten independent sets of
 * catalog changes on the same day...)
```

So 202506291 is the first catalogue change committed on the twenty ninth of June 2025. And the reason the number lives in this particular header is a statement about what usually breaks.

```console runnable
$ sed -n '/The catalog version number is placed here/,+4p' $H/catversion.h
 * The catalog version number is placed here since modifying files in
 * include/catalog is the most common kind of initdb-forcing change.
 * But it could be used to protect any kind of incompatible change in
 * database contents or layout, such as altering tuple headers.
 * Another common reason for a catversion update is a change in parsetree
```

The check itself is in the server binary, as a message with two numbers in it.

```console runnable
$ grep -a -o "The database cluster was initialized with %s %d, but the server was com" /usr/lib/postgresql/18/bin/postgres
The database cluster was initialized with %s %d, but the server was com
```

```console runnable
$ grep -a -c "database files are incompatible with server" /usr/lib/postgresql/18/bin/postgres
1
```

```console runnable
$ grep -a -o "CATALOG_VERSION_NO" /usr/lib/postgresql/18/bin/postgres | head -1
CATALOG_VERSION_NO
```

The first of those two `%s` is filled in with the string in the second block. A server started on a cluster whose control file holds a different number prints that line and exits, before it has read a single catalogue row.

## A cluster of our own, and the three places the number lives

`initdb` is where the bootstrap and the scripts actually run, and its output names both phases.

```console runnable
$ initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && grep "bootstrap" initdb.log
running bootstrap script ... ok
performing post-bootstrap initialization ... ok
```

```console runnable
$ grep -c "ok$" initdb.log
6
```

Six steps, two of which are the two halves of this lesson: the bootstrap script is `postgres.bki`, and the post-bootstrap initialization is the four SQL files.

The control file it wrote holds the two version numbers.

```console runnable
$ pg_controldata -D pgd | grep -i "pg_control version\|catalog version"
pg_control version number:            1800
Catalog version number:               202506291
```

Beside it, in a file of its own, is the major version as text, which is the coarser of the two checks.

```console runnable
$ cat pgd/PG_VERSION
18
```

The control file is one page, and never more.

```console runnable
$ ls -l pgd/global/pg_control | awk '{print $5, $9}'
8192 pgd/global/pg_control
```

The other small file in that directory is the one that answers where the four bootstrap catalogues live, since `pg_class` cannot.

```console runnable
$ ls -l pgd/global/pg_filenode.map | awk '{print $5, $9}'
524 pgd/global/pg_filenode.map
```

```console runnable
$ ls -1 pgd/global/pg_filenode.map pgd/global/pg_control
pgd/global/pg_control
pgd/global/pg_filenode.map
```

Both of those are [[physical-storage]] material. What matters here is the gate, and the gate is easy to demonstrate with the major version. Write a different number into that file:

```console runnable
$ echo 17 > pgd/PG_VERSION && cat pgd/PG_VERSION
17
```

```console runnable
$ pg_ctl -D pgd -l lab.log -o "-p 5492 -c log_line_prefix= -c unix_socket_directories=/home/learner/lab/cd" start > start.log 2>&1; echo "pg_ctl exit $?"
pg_ctl exit 1
```

```console runnable
$ head -3 start.log
waiting for server to start.... stopped waiting
pg_ctl: could not start server
Examine the log output.
```

```console runnable
$ grep -a "FATAL" lab.log
FATAL:  database files are incompatible with server
```

```console runnable
$ grep -a -o "The data directory was initialized by PostgreSQL version 17" lab.log
The data directory was initialized by PostgreSQL version 17
```

The server refused before opening anything. The catalog version check is the same code path with the finer number, and it is the one that fires when the major version matches but the build does not, which is the situation a developer is in after pulling a commit that bumped it. Put the right number back and the cluster starts.

```console runnable
$ echo 18 > pgd/PG_VERSION && pg_ctl -D pgd -l lab.log -o "-p 5492 -c log_line_prefix= -c unix_socket_directories=/home/learner/lab/cd" start > start2.log 2>&1 && grep -c "server started" start2.log
1
```

```console runnable
$ P="psql -w -X -h /home/learner/lab/cd -p 5492 -d postgres" && echo "a cluster of our own, on a port of its own"
a cluster of our own, on a port of its own
```

Now the number is readable three ways. From the running server:

```console runnable
$ $P -c "select pg_control_version, catalog_version_no from pg_control_system()"
 pg_control_version | catalog_version_no 
--------------------+--------------------
               1800 |          202506291
(1 row)
```

Against the header it was compiled from:

```console runnable
$ test "$(grep CATALOG_VERSION_NO $H/catversion.h | awk '{print $3}')" = "$($P -tAc 'select catalog_version_no from pg_control_system()')" && echo "the header and the cluster agree"
the header and the cluster agree
```

And against the file the package ships, with the control version stripped off the end:

```console runnable
$ cut -d- -f1 $S/catalog_version
202506291
```

Three places, one number. Sixty four catalogue tables here too, because they came from the same file.

```console runnable
$ $P -tAc "select count(*) as catalogue_tables from pg_class where relnamespace = 'pg_catalog'::regnamespace and relkind = 'r'"
64
```

## Which oids a fresh cluster used

The three constants from earlier, applied to the relations of a cluster nobody has touched.

```console runnable
$ $P -c "select count(*) filter (where oid < 10000) as hand_assigned, count(*) filter (where oid between 10000 and 11999) as assigned_by_the_generator, count(*) filter (where oid >= 12000 and oid < 16384) as assigned_at_initdb, count(*) filter (where oid >= 16384) as made_afterwards from pg_class"
 hand_assigned | assigned_by_the_generator | assigned_at_initdb | made_afterwards 
---------------+---------------------------+--------------------+-----------------
           258 |                         0 |                157 |               0
(1 row)
```

Two hundred and fifty eight relations with hand assigned oids, which are the catalogues and their indexes and their toast tables. None in the generator's range, because that range is for data rows in other catalogues rather than for relations. A hundred and fifty seven assigned while the scripts ran. And nothing above the line, because nobody has created anything.

Those hundred and fifty seven are the scripts.

```console runnable
$ $P -c "select relnamespace::regnamespace as the_schema, count(*) from pg_class where oid >= 12000 and oid < 16384 group by 1 order by 2 desc limit 3"
     the_schema     | count 
--------------------+-------
 pg_catalog         |    80
 information_schema |    69
 pg_toast           |     8
(3 rows)
```

Eighty in `pg_catalog` are the system views, sixty nine in `information_schema` are the sixty five views plus the four tables, and the eight toast entries belong to the tables among them. Every number in this block came out of a text file in `/usr/share`.

## An error code is a declaration too

The errcodes file claimed 23505 is a unique violation. The server agrees, and `psql` will show it if asked.

```console runnable
$ $P -q -c "create table u (id int unique)" -c "insert into u values (1)" && echo "a table with a unique column"
a table with a unique column
```

```console runnable
$ $P -c "\set VERBOSITY verbose" -c "insert into u values (1)" 2>&1 | head -4
ERROR:  23505: duplicate key value violates unique constraint "u_id_key"
DETAIL:  Key (id)=(1) already exists.
SCHEMA NAME:  public
TABLE NAME:  u
```

```console runnable
$ grep "ERRCODE_UNIQUE_VIOLATION" $S/errcodes.txt
23505    E    ERRCODE_UNIQUE_VIOLATION                                       unique_violation
```

The five characters came from the fourth column of a hand maintained table, through a generated C constant, into a message. A client that tests `SQLSTATE` is reading that file at one remove, which is why those five characters are stable across versions in a way that the message text is not.

## The schema that is a script, read in the cluster it was run in

The last lesson's counts, in a cluster where we watched the script run:

```console runnable
$ $P -tAc "select count(*) as rows_in_the_features_table from information_schema.sql_features"
755
```

```console runnable
$ $P -tAc "select count(*) as views_in_the_information_schema from information_schema.views where table_schema = 'information_schema'"
65
```

```console runnable
$ $P -tAc "select count(*) as domains_it_defines from information_schema.domains where domain_schema = 'information_schema'"
5
```

And the four mapped catalogues, the ones whose declaration said `BKI_BOOTSTRAP`, against one that did not:

```console runnable
$ $P -c "select relname, relfilenode = 0 as it_is_mapped from pg_class where relname in ('pg_class', 'pg_attribute', 'pg_proc', 'pg_type', 'pg_depend') order by 1"
   relname    | it_is_mapped 
--------------+--------------
 pg_attribute | t
 pg_class     | t
 pg_depend    | f
 pg_proc      | t
 pg_type      | t
(5 rows)
```

## MySQL

The data dictionary in this engine is a set of InnoDB tables, which is the opposite choice: the catalogue is ordinary storage rather than a set of files the server can read before it has a storage engine. The price is that you may not read them. The `mysql` schema has thirty eight tables you can see:

```console runnable
$ mysql learner -e "select count(*) as tables_in_the_mysql_schema from information_schema.tables where table_schema = 'mysql'"
tables_in_the_mysql_schema
38
```

And none of them is the one that would hold the tables.

```console runnable
$ mysql learner -e "select count(*) as anything_called_tables_in_it from information_schema.tables where table_schema = 'mysql' and table_name = 'tables'"
anything_called_tables_in_it
0
```

The table that holds the dictionary's own version is refused by name, the same way the data dictionary tables were refused two lessons ago.

```console runnable
$ mysql learner -e "select * from mysql.dd_properties limit 1" 2>&1 | head -1
ERROR 3554 (HY000) at line 1: Access to data dictionary table 'mysql.dd_properties' is rejected.
```

So the question this lesson asks cannot be asked here. There is no file to read, no declaration to compare against, and no version number you can see. What you can see is the server's version and the engine's.

```console runnable
$ mysql learner -e "select @@version like '8.4%' as the_major_version, @@innodb_version = @@version as the_engine_has_its_own"
the_major_version	the_engine_has_its_own
1	0
```

```console runnable
$ mysql learner -e "show variables like 'version_compile_os'"
Variable_name	Value
version_compile_os	Linux
```

```console runnable
$ mysql learner -e "select count(*) as tables_whose_name_is_a_catalogue_name from information_schema.tables where table_schema = 'mysql' and table_name in ('tables', 'columns', 'indexes', 'tablespaces')"
tables_whose_name_is_a_catalogue_name
0
```

The difference in behaviour is the part worth knowing. This engine upgrades its dictionary in place when a newer server starts on an older data directory, which means there is no refusal to start and no separate upgrade program for the common case. Postgres refuses, and the upgrade is a separate program that reads both clusters. One trades a gate for convenience, the other trades convenience for a gate, and both choices follow from where the catalogue lives.

## SQLite

Nothing in this engine is generated and nothing is versioned against a build, because there is no server. A file of our own:

```console runnable
$ sqlite3 /home/learner/lab/cd/cd.db "create table t (a int)" && echo "a file of our own"
a file of our own
```

The first fifteen bytes of the file are the format's name, and they have not changed since 2004.

```console runnable
$ head -c 15 /home/learner/lab/cd/cd.db; echo
SQLite format 3
```

```console runnable
$ od -c -N 16 /home/learner/lab/cd/cd.db | head -1
0000000   S   Q   L   i   t   e       f   o   r   m   a   t       3  \0
```

```console runnable
$ sqlite3 -table /home/learner/lab/cd/cd.db "select sqlite_version() as the_library_version"
+---------------------+
| the_library_version |
+---------------------+
| 3.46.1              |
+---------------------+
```

A library of this version will open a file written by any 3.x library, and the other way round, which is the promise that replaces the gate. The only version number inside the file that moves is a counter on the schema itself.

```console runnable
$ sqlite3 -table /home/learner/lab/cd/cd.db "pragma schema_version"
+----------------+
| schema_version |
+----------------+
| 1              |
+----------------+
```

```console runnable
$ sqlite3 /home/learner/lab/cd/cd.db "create table u (b int)" && sqlite3 -table /home/learner/lab/cd/cd.db "pragma schema_version"
+----------------+
| schema_version |
+----------------+
| 2              |
+----------------+
```

It went from one to two because we created a table. That is what it is for: a prepared statement remembers the number, and when the number has moved the statement recompiles itself. It is a change counter for one file, not a claim about which build wrote it.

One more number exists for a program to claim the file as its own, and it is zero unless somebody sets it.

```console runnable
$ sqlite3 -table /home/learner/lab/cd/cd.db "pragma application_id"
+----------------+
| application_id |
+----------------+
| 0              |
+----------------+
```

```console runnable
$ sqlite3 /home/learner/lab/cd/cd.db "pragma integrity_check"
ok
```

The trade, laid out: this engine has a frozen file format and no generated catalogue, so there is nothing to declare and nothing to bump, and the cost is that the catalogue is one table of text that cannot grow new shapes. The server engines have a declared catalogue with real types and indexes and privileges, and the cost is a compiled in column numbering and an integer that stops the wrong binary.

## Clearing up

```console runnable
$ $P -q -c "drop table u" && echo "the table is gone"
the table is gone
```

```console runnable
$ pg_ctl -D pgd -m fast stop > stop.log 2>&1 && grep -c "server stopped" stop.log
1
```

```console runnable
$ cd /home/learner && rm -rf /home/learner/lab/cd && test -d /home/learner/lab/cd || echo "the folder of our own is gone"
the folder of our own is gone
```

```console runnable
$ pgrep -c -x postgres
9
```

## What to remember

A catalogue is declared once, in a C header, as a struct with annotations that the compiler ignores and a generator reads.

The oids and the column numbers in that declaration are constants in a generated header, compiled into the server and into every module beside it, which is why a catalogue is not something you migrate.

Sixty four catalogues are declared, four of them bootstrap, and eleven are shared by the whole cluster.

The indexes, the toast tables and the inferable foreign keys are declared in the same headers, and the counts match line for line in the generated file.

`postgres.bki` is the whole catalogue as text in the installed package: sixty four creates, ten thousand seven hundred and ninety two inserts, and a hundred and fifty nine declares.

Everything in the catalogue that needs real SQL is a script run after the bootstrap: the eighty system views, the hundred and ten key constraints, eighty two SQL functions, and the whole information schema.

The conformance tables, the error codes and the text search configurations are hand maintained lists loaded as data.

The catalog version number is a date and a counter, it lives in a header, in the package, and in every cluster's control file, and a mismatch stops the server before it reads a row.

MySQL keeps its dictionary in its own tables, will not let you read them, and upgrades them in place; SQLite has a frozen file format and a per file change counter instead.

```quiz
id: q-cd-what-a-declaration-is
question: "What does a catalog header contain?"
options:
  - text: "A C struct with one field per column, plus annotations that the compiler ignores and a generator reads"
    correct: true
    explain: "The CATALOG line and every BKI_ macro are defined as nothing in genbki.h, so the compiler sees a plain struct. genbki.pl reads the same file and writes the oids, the column numbers and the bootstrap data out of those annotations."
  - text: "A CREATE TABLE statement that initdb runs"
    why: "No catalog table is created by SQL. The bootstrap program reads postgres.bki, which is the generated form of the header, and the statements initdb does run create views and constraints on top of tables that already exist."
  - text: "A struct for the compiler only, with the catalog shape kept separately in a data file"
    why: "The shape is in the struct and nowhere else. The data files in the source tree hold rows, not column definitions."
  - text: "A description the server reads at startup to learn its own catalog layout"
    why: "Nothing is read at startup. The layout is compiled in as constants, which is exactly why a cluster built by another build cannot be opened."
```

```quiz
id: q-cd-anum-constants
question: "A C module reads `relname` out of a `pg_class` row. What does it actually use?"
options:
  - text: "The integer 2, through the generated constant Anum_pg_class_relname"
    correct: true
    explain: "The name exists at compile time only. The call extracts attribute 2, and that number came from the generated pg_class_d.h when the module was compiled."
  - text: "The string relname, looked up in pg_attribute at run time"
    why: "That is what SQL does. C code in the server addresses a column by its attribute number, which is why inserting a column in the middle of a catalog would break every compiled caller."
  - text: "An offset into the struct, computed by the compiler"
    why: "A tuple on disk is not the struct: it has a null bitmap and variable length fields, so a field is extracted by attribute number rather than by struct offset."
  - text: "Whatever number the running server reports for that column"
    why: "The server is never asked. The constant is baked into the module at compile time, and a module compiled against a different numbering reads the wrong column."
```

```quiz
id: q-cd-bootstrap-four
question: "Four headers carry `BKI_BOOTSTRAP`. What is special about those four catalogs?"
options:
  - text: "They have to be readable before anything else can be read, so their files are found through a map rather than through pg_class"
    correct: true
    explain: "pg_class, pg_attribute, pg_proc and pg_type are the four. Their relfilenode is zero, and the file number comes from pg_filenode.map, because looking the file up in pg_class would require reading pg_class first."
  - text: "They are the only catalogs with indexes"
    why: "A hundred and ten unique indexes and fourteen ordinary ones are declared across the headers, on catalogs of every kind."
  - text: "They are shared by every database in the cluster"
    why: "Eleven headers mark their catalog shared, and these four are not among them: every database has its own pg_class."
  - text: "They are created by SQL after the bootstrap phase"
    why: "The opposite. The bootstrap phase is where they are created, before any SQL can run at all."
```

```quiz
id: q-cd-what-bki-is
question: "What is `postgres.bki`?"
options:
  - text: "The generated form of every catalog declaration and every data file, as one text file the bootstrap program reads"
    correct: true
    explain: "Sixty four creates, ten thousand seven hundred and ninety two inserts and a hundred and fifty nine index and toast declares, with every annotation already resolved to a number."
  - text: "A binary dump of a template cluster that initdb copies"
    why: "It is plain text, and the bootstrap program executes it rather than copying it. The file it produces is a data directory, not a copy of one."
  - text: "The SQL that initdb runs to create the catalog"
    why: "It is not SQL and the SQL parser never sees it. The SQL that initdb runs is in system_views.sql, system_constraints.sql, system_functions.sql and information_schema.sql."
  - text: "A log of what the last initdb did"
    why: "It is installed by the package, identical on every machine with that build, and read rather than written."
```

```quiz
id: q-cd-which-catalog-an-insert-is-for
question: "An `insert` line in `postgres.bki` names no catalog. How is it known which catalog the row belongs to?"
options:
  - text: "It belongs to the catalog most recently created or opened, which is why there are sixty open and sixty four close lines"
    correct: true
    explain: "The four bootstrap catalogs take their rows straight after their create line. The other sixty are opened, filled and closed, so an insert is positional."
  - text: "The first column of every insert is the catalog oid"
    why: "The first value is the row's own oid. The pg_class self row begins with 1259 because that is the oid of the row being inserted, which is also the table, and that coincidence holds for one row only."
  - text: "The bootstrap program infers it from the column count"
    why: "Several catalogs would match any given count, and the file would be ambiguous. The open and close lines remove the ambiguity."
  - text: "Every insert is applied to all catalogs and the mismatched ones are discarded"
    why: "Nothing in the bootstrap program works that way. There is one target at a time."
```

```quiz
id: q-cd-where-pg-tables-comes-from
question: "Where does the view `pg_tables` come from?"
options:
  - text: "A CREATE VIEW statement in system_views.sql, run once by initdb"
    correct: true
    explain: "Eighty views are in that file, and eighty views are in pg_catalog in a live cluster. The bootstrap program cannot create a view, so everything in the catalog that needs real SQL is a script."
  - text: "A declaration in a header, like the tables"
    why: "A header declares tables, indexes and toast tables. There is no macro for a view, and the generator has no way to express one."
  - text: "C code in the server that answers the query directly"
    why: "Its definition is readable in a text file and in pg_get_viewdef, and both give the same query over pg_class and pg_namespace."
  - text: "The information schema, aliased into pg_catalog"
    why: "The information schema is a separate script with sixty five views of its own and different column names, and it is created in each database as well."
```

```quiz
id: q-cd-why-features-is-a-table
question: "Why are the conformance lists real tables rather than views over the catalog?"
options:
  - text: "Nothing else in the server knows which features of the standard it implements, so the list is kept by hand in a text file and loaded as data"
    correct: true
    explain: "sql_features.txt is seven hundred and fifty five tab separated lines, and the table has seven hundred and fifty five rows. A view would need something to be a view over, and there is nothing."
  - text: "They change at run time as features are enabled"
    why: "They are loaded once by initdb and never written again. Nothing in a running server updates them."
  - text: "Views cannot hold text columns of that length"
    why: "A view can return any type a query can. The reason is that there is no underlying data, not a limitation of views."
  - text: "They are populated by the client library when it connects"
    why: "A client never writes to the information schema, and the rows are there before any client connects."
```

```quiz
id: q-cd-catversion
question: "What does the catalog version number protect against?"
options:
  - text: "A server opening a cluster whose catalog was produced by a build with different catalog contents or layout"
    correct: true
    explain: "It is a date and a counter, it is compiled into the binary and written into the control file by initdb, and a mismatch makes the server exit before reading a row. The rule for developers is that any commit requiring an initdb bumps it."
  - text: "Two servers of the same version starting on one data directory"
    why: "That is what the postmaster lock file is for. The catalog version is identical in both of those servers."
  - text: "A client library that is older than the server"
    why: "The wire protocol version governs that, and it has not changed in a long time. The catalog version is never sent to a client."
  - text: "Corruption of the catalog tables themselves"
    why: "Checksums and the control file CRC cover damage. This number only answers which build built the cluster."
```

```quiz
id: q-cd-other-engines
question: "What do the other two engines do in place of a declared, version gated catalog?"
options:
  - text: "MySQL keeps its dictionary in its own tables, refuses to let you read them, and upgrades them in place; SQLite has a frozen file format and a per file schema change counter"
    correct: true
    explain: "mysql.dd_properties is rejected by name, so the dictionary version is not visible at all, and a newer server upgrades an older directory rather than refusing it. In SQLite the first fifteen bytes of the file have not changed since 2004, and pragma schema_version counts DDL on that one file."
  - text: "Both ship a declaration file like postgres.bki that you can read"
    why: "Neither does. MySQL generates its dictionary from server code you cannot see from SQL, and SQLite has nothing to generate because its catalog is one table of statement text."
  - text: "MySQL refuses to start on an older directory, SQLite refuses to open an older file"
    why: "MySQL upgrades in place, and any 3.x SQLite library opens any 3.x file in either direction. Refusing is the Postgres behaviour."
  - text: "Both keep a catalog version in a readable system table"
    why: "SQLite has no such number, and MySQL has one in a table that answers every select with a rejection."
```

```task
id: p-cd-declaration
title: "A catalog declaration and its generated header"
folder: /home/learner/lab/cd1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/cd1
  cd /home/learner/lab/cd1
  rm -f header.txt census.txt declares.txt server.txt
  echo "a folder for the declaration and the generated header"
goal: |
  1. In header.txt, find the CATALOG line of pg_class.h with its line number and print the struct from there down to the owner field. Then count the BKI annotations in that file by kind, list the BKI defines in genbki.h with their line numbers, and count the lines of genbki.h.
  2. In census.txt, count the headers in the directory that have a CATALOG line, then count only the ones whose name begins with pg, and print the line of genbki.h where the macro is defined. Compare with the number of ordinary tables the server has in pg_catalog.
  3. Still in census.txt, list the headers that mark their catalogue as a bootstrap catalogue, and read the relfilenode of those four tables from the server. Then count the headers that mark their catalogue shared, and count the shared catalogues the server has.
  4. In declares.txt, count every DECLARE macro in the directory and then group them by kind. Count the index macros and the toast macros in the catalogue headers alone, and print the three declare lines of pg_class.h.
  5. Still in declares.txt, list the headers that declare a foreign key explicitly, print the declarations in the constraint and statistic headers, and count the rows the catalogue foreign key function returns.
  6. In server.txt, read the oid of pg_class and the oid of its row type from the server. Then print the matching constants from the generated header, the first four column number constants, how many there are, the Natts constant, and the server's own relnatts. Finish with the three indexes on pg_class and the three oid range constants from transam.h.
hints:
  - 'The annotations are macros whose names begin with BKI_ followed by capitals and underscores, so one grep finds every one and uniq -c groups them'
  - 'One of the files with a CATALOG line is the one that defines the macro, so count the files named pg separately to get the number of catalogues'
  - 'A bootstrap catalogue cannot find its own file through pg_class, which is why relfilenode is zero for exactly those four'
  - 'The generated header beside each catalogue is the one whose name ends in _d.h, and it holds the oids and the column numbers'
solution: |
  cd /home/learner/lab/cd1
  H=/usr/include/postgresql/18/server/catalog
  Q="psql -w -X -d learner"
  grep -n "CATALOG(" $H/pg_class.h > header.txt
  sed -n '/^CATALOG(pg_class/,/relowner/p' $H/pg_class.h >> header.txt
  grep -o "BKI_[A-Z_]*" $H/pg_class.h | sort | uniq -c | sort -rn >> header.txt
  grep -n "^#define BKI_" $H/genbki.h >> header.txt
  grep -c "" $H/genbki.h >> header.txt
  grep -l "CATALOG(" $H/*.h | wc -l > census.txt
  grep -l "CATALOG(" $H/pg_*.h | wc -l >> census.txt
  grep -n "define CATALOG" $H/genbki.h >> census.txt
  $Q -tAc "select count(*) as catalogue_tables_in_the_server from pg_class where relnamespace = 'pg_catalog'::regnamespace and relkind = 'r'" >> census.txt
  grep -l "BKI_BOOTSTRAP" $H/pg_*.h >> census.txt
  $Q -c "select relname, relfilenode from pg_class where relname in ('pg_class', 'pg_attribute', 'pg_proc', 'pg_type') order by 1" >> census.txt
  grep -l "BKI_SHARED_RELATION" $H/pg_*.h | wc -l >> census.txt
  $Q -tAc "select count(*) as shared_catalogues from pg_class where relisshared and relkind = 'r'" >> census.txt
  grep -ho "DECLARE_[A-Z_]*" $H/*.h | wc -l > declares.txt
  grep -ho "DECLARE_[A-Z_]*" $H/*.h | sort | uniq -c | sort -rn >> declares.txt
  grep -ho "DECLARE_UNIQUE_INDEX[_A-Z]*\|DECLARE_INDEX" $H/pg_*.h | sort | uniq -c >> declares.txt
  grep -ho "DECLARE_TOAST[_A-Z]*" $H/pg_*.h | sort | uniq -c >> declares.txt
  grep -n "DECLARE_" $H/pg_class.h >> declares.txt
  grep -l "DECLARE_FOREIGN_KEY" $H/pg_*.h >> declares.txt
  grep -h "FOREIGN_KEY" $H/pg_constraint.h $H/pg_statistic.h >> declares.txt
  $Q -tAc "select count(*) as rows_the_function_returns from pg_get_catalog_foreign_keys()" >> declares.txt
  $Q -tAc "select 'pg_class'::regclass::oid as the_oid, (select oid from pg_type where typname = 'pg_class') as the_rowtype" > server.txt
  grep -E "^#define (RelationRelationId|RelationRelation_Rowtype_Id|Class[A-Za-z]*IndexId)" $H/pg_class_d.h >> server.txt
  grep "^#define Anum_pg_class_rel" $H/pg_class_d.h | head -4 >> server.txt
  grep -c "^#define Anum_pg_class" $H/pg_class_d.h >> server.txt
  grep "^#define Natts_pg_class" $H/pg_class_d.h >> server.txt
  $Q -tAc "select relnatts as what_the_server_says from pg_class where oid = 'pg_class'::regclass" >> server.txt
  $Q -c "select indexrelid::regclass as the_index, indisunique, indisprimary from pg_index where indrelid = 'pg_class'::regclass order by 1" >> server.txt
  grep -n "FirstGenbkiObjectId\|FirstUnpinnedObjectId\|FirstNormalObjectId" /usr/include/postgresql/18/server/access/transam.h >> server.txt
checks:
  - name: "the declaration of pg_class"
    run: cd /home/learner/lab/cd1 && test -s header.txt && cat header.txt
    expect: |
      32:CATALOG(pg_class,1259,RelationRelationId) BKI_BOOTSTRAP BKI_ROWTYPE_OID(83,RelationRelation_Rowtype_Id) BKI_SCHEMA_MACRO
      CATALOG(pg_class,1259,RelationRelationId) BKI_BOOTSTRAP BKI_ROWTYPE_OID(83,RelationRelation_Rowtype_Id) BKI_SCHEMA_MACRO
      {
      	/* oid */
      	Oid			oid;

      	/* class name */
      	NameData	relname;

      	/* OID of namespace containing this class */
      	Oid			relnamespace BKI_DEFAULT(pg_catalog) BKI_LOOKUP(pg_namespace);

      	/* OID of entry in pg_type for relation's implicit row type, if any */
      	Oid			reltype BKI_LOOKUP_OPT(pg_type);

      	/* OID of entry in pg_type for underlying composite type, if any */
      	Oid			reloftype BKI_DEFAULT(0) BKI_LOOKUP_OPT(pg_type);

      	/* class owner */
      	Oid			relowner BKI_DEFAULT(POSTGRES) BKI_LOOKUP(pg_authid);
           32 BKI_DEFAULT
            6 BKI_LOOKUP_OPT
            2 BKI_LOOKUP
            2 BKI_BOOTSTRAP
            1 BKI_SCHEMA_MACRO
            1 BKI_ROWTYPE_OID
      26:#define BKI_BOOTSTRAP
      27:#define BKI_SHARED_RELATION
      28:#define BKI_ROWTYPE_OID(oid,oidmacro)
      29:#define BKI_SCHEMA_MACRO
      32:#define BKI_FORCE_NULL
      33:#define BKI_FORCE_NOT_NULL
      35:#define BKI_DEFAULT(value)
      37:#define BKI_ARRAY_DEFAULT(value)
      46:#define BKI_LOOKUP(catalog)
      47:#define BKI_LOOKUP_OPT(catalog)
      149
  - name: "how many catalogs are declared"
    run: cd /home/learner/lab/cd1 && test -s census.txt && cat census.txt
    expect: |
      65
      64
      23:#define CATALOG(name,oid,oidmacro)	typedef struct CppConcat(FormData_,name)
      64
      /usr/include/postgresql/18/server/catalog/pg_attribute.h
      /usr/include/postgresql/18/server/catalog/pg_class.h
      /usr/include/postgresql/18/server/catalog/pg_proc.h
      /usr/include/postgresql/18/server/catalog/pg_type.h
         relname    | relfilenode 
      --------------+-------------
       pg_attribute |           0
       pg_class     |           0
       pg_proc      |           0
       pg_type      |           0
      (4 rows)

      11
      11
  - name: "the declarations that are not columns"
    run: cd /home/learner/lab/cd1 && test -s declares.txt && cat declares.txt
    expect: |
      188
           64 DECLARE_UNIQUE_INDEX_PKEY
           50 DECLARE_UNIQUE_INDEX
           28 DECLARE_TOAST
           16 DECLARE_INDEX
           10 DECLARE_TOAST_WITH_MACRO
            7 DECLARE_FOREIGN_KEY
            5 DECLARE_ARRAY_FOREIGN_KEY
            4 DECLARE_ARRAY_FOREIGN_KEY_OPT
            3 DECLARE_OID_DEFINING_MACRO
            1 DECLARE_FOREIGN_KEY_OPT
           14 DECLARE_INDEX
           48 DECLARE_UNIQUE_INDEX
           62 DECLARE_UNIQUE_INDEX_PKEY
           27 DECLARE_TOAST
            8 DECLARE_TOAST_WITH_MACRO
      158:DECLARE_UNIQUE_INDEX_PKEY(pg_class_oid_index, 2662, ClassOidIndexId, pg_class, btree(oid oid_ops));
      159:DECLARE_UNIQUE_INDEX(pg_class_relname_nsp_index, 2663, ClassNameNspIndexId, pg_class, btree(relname name_ops, relnamespace oid_ops));
      160:DECLARE_INDEX(pg_class_tblspc_relfilenode_index, 3455, ClassTblspcRelfilenodeIndexId, pg_class, btree(reltablespace oid_ops, relfilenode oid_ops));
      /usr/include/postgresql/18/server/catalog/pg_attrdef.h
      /usr/include/postgresql/18/server/catalog/pg_description.h
      /usr/include/postgresql/18/server/catalog/pg_shdescription.h
      /usr/include/postgresql/18/server/catalog/pg_statistic.h
      DECLARE_ARRAY_FOREIGN_KEY_OPT((conrelid, conkey), pg_attribute, (attrelid, attnum));
      DECLARE_ARRAY_FOREIGN_KEY((confrelid, confkey), pg_attribute, (attrelid, attnum));
      DECLARE_FOREIGN_KEY((starelid, staattnum), pg_attribute, (attrelid, attnum));
      219
  - name: "the generated constants against the server"
    run: cd /home/learner/lab/cd1 && test -s server.txt && cat server.txt
    expect: |
      1259|83
      #define RelationRelationId 1259
      #define RelationRelation_Rowtype_Id 83
      #define ClassOidIndexId 2662
      #define ClassNameNspIndexId 2663
      #define ClassTblspcRelfilenodeIndexId 3455
      #define Anum_pg_class_relname 2
      #define Anum_pg_class_relnamespace 3
      #define Anum_pg_class_reltype 4
      #define Anum_pg_class_reloftype 5
      34
      #define Natts_pg_class 34
      34
                   the_index             | indisunique | indisprimary 
      -----------------------------------+-------------+--------------
       pg_class_oid_index                | t           | t
       pg_class_relname_nsp_index        | t           | f
       pg_class_tblspc_relfilenode_index | f           | f
      (3 rows)

      195:#define FirstGenbkiObjectId		10000
      196:#define FirstUnpinnedObjectId	12000
      197:#define FirstNormalObjectId		16384
```

```task
id: p-cd-bki
title: "The file the package ships, and the scripts initdb runs"
folder: /home/learner/lab/cd2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/cd2
  cd /home/learner/lab/cd2
  rm -f bki.txt rows.txt scripts.txt schema.txt
  echo "a folder for the shipped file and the scripts initdb runs"
goal: |
  1. In bki.txt, count the lines of postgres.bki, print the first three, and group the first word of every line to see how few kinds of line it has.
  2. Still in bki.txt, find the line that creates pg_class with its line number, print the create and the first columns of it, and print the first insert whose first value is the oid of pg_class, cut to a hundred and ten characters.
  3. Finish bki.txt by grouping the declare lines on their second word, finding the line that declares the primary key index of pg_class, and printing the last line of the file.
  4. In rows.txt, count the inserts per catalogue by tracking the last create or open line, and print the five largest. Count the create, open and close lines together. Then read the whole of pg_am out of the file, and the same seven rows out of the server.
  5. In scripts.txt, count the views in system_views.sql and the views pg_catalog has, print two of the CREATE VIEW lines and the first lines of the table listing view. Then count the lines of system_constraints.sql with its first line and the number of key statements in it, group the catalogue constraints by type in the server, and count the functions in system_functions.sql with three of their names.
  6. In schema.txt, count the views and the domains in information_schema.sql and find its one CREATE TABLE with the line number. Print the domain that is a three character string, count the grants, count the lines of sql_features.txt with two of them beside the rows the table has, then count the sections and the codes in errcodes.txt and print the line for the unique violation.
hints:
  - 'An insert line names no catalogue, so track the last create or open line in an awk variable to say which one it belongs to'
  - 'The declare lines carry their kind as the second word, so print that field and group it'
  - 'A range pattern in awk between the open line and the close line reads one catalogue whole'
  - 'The error code file has the five character code in the first field and the name a client sees in the last, so a grep for the name finds the whole line'
solution: |
  cd /home/learner/lab/cd2
  S=/usr/share/postgresql/18
  Q="psql -w -X -d learner"
  wc -l < $S/postgres.bki > bki.txt
  head -3 $S/postgres.bki >> bki.txt
  awk '{print $1}' $S/postgres.bki | sort | uniq -c | sort -rn | head -7 >> bki.txt
  grep -n "^create pg_class " $S/postgres.bki >> bki.txt
  sed -n '/^create pg_class /,/^)/p' $S/postgres.bki | head -6 >> bki.txt
  grep -m 1 "^insert ( 1259" $S/postgres.bki | cut -c1-110 >> bki.txt
  grep "^declare" $S/postgres.bki | awk '{print $2}' | sort | uniq -c >> bki.txt
  grep -n "^declare unique index pg_class_oid_index" $S/postgres.bki >> bki.txt
  tail -1 $S/postgres.bki >> bki.txt
  awk '/^create /{c=$2} /^open /{c=$2} /^insert/{n[c]++} END {for (k in n) print n[k], k}' $S/postgres.bki | sort -rn | head -5 > rows.txt
  grep -c "^open \|^close \|^create " $S/postgres.bki >> rows.txt
  grep -A 1 "^create pg_am " $S/postgres.bki | head -2 >> rows.txt
  awk '/^open pg_am$/,/^close pg_am$/' $S/postgres.bki | grep -c "^insert" >> rows.txt
  awk '/^open pg_am$/,/^close pg_am$/' $S/postgres.bki | grep "^insert" | cut -c1-70 >> rows.txt
  $Q -c "select oid, amname, amhandler, amtype from pg_am order by oid" >> rows.txt
  grep -c "^CREATE VIEW\|^CREATE OR REPLACE VIEW" $S/system_views.sql > scripts.txt
  $Q -tAc "select count(*) as views_in_pg_catalog from pg_class where relnamespace = 'pg_catalog'::regnamespace and relkind = 'v'" >> scripts.txt
  grep "^CREATE VIEW pg_tables\|^CREATE VIEW pg_indexes" $S/system_views.sql >> scripts.txt
  sed -n '/^CREATE VIEW pg_tables/,/^$/p' $S/system_views.sql | head -6 >> scripts.txt
  grep -c "" $S/system_constraints.sql >> scripts.txt
  head -1 $S/system_constraints.sql >> scripts.txt
  grep -c "ADD PRIMARY KEY\|ADD UNIQUE" $S/system_constraints.sql >> scripts.txt
  $Q -c "select contype, count(*) from pg_constraint c join pg_class r on r.oid = c.conrelid where r.relnamespace = 'pg_catalog'::regnamespace group by 1 order by 1" >> scripts.txt
  grep -c "^CREATE OR REPLACE FUNCTION" $S/system_functions.sql >> scripts.txt
  grep "^CREATE OR REPLACE FUNCTION" $S/system_functions.sql | head -3 >> scripts.txt
  grep -c "^CREATE VIEW" $S/information_schema.sql > schema.txt
  grep -c "^CREATE DOMAIN" $S/information_schema.sql >> schema.txt
  grep -n "^CREATE TABLE sql_features" $S/information_schema.sql >> schema.txt
  sed -n '/^CREATE DOMAIN yes_or_no/,+1p' $S/information_schema.sql >> schema.txt
  grep -c "GRANT SELECT" $S/information_schema.sql >> schema.txt
  wc -l < $S/sql_features.txt >> schema.txt
  head -2 $S/sql_features.txt >> schema.txt
  $Q -tAc "select count(*) as rows_in_the_table from information_schema.sql_features" >> schema.txt
  grep -c "^Section" $S/errcodes.txt >> schema.txt
  grep -c "^[0-9A-Z][0-9A-Z]" $S/errcodes.txt >> schema.txt
  grep "unique_violation" $S/errcodes.txt >> schema.txt
checks:
  - name: "the shipped bootstrap file"
    run: cd /home/learner/lab/cd2 && test -s bki.txt && cat bki.txt
    expect: |
      11870
      # PostgreSQL 18
      create pg_proc 1255 bootstrap rowtype_oid 81
       (
        10792 insert
          159 declare
           64 create
           64 close
           64 )
           64 (
           60 open
      3836:create pg_class 1259 bootstrap rowtype_oid 83
      create pg_class 1259 bootstrap rowtype_oid 83
       (
       oid = oid ,
       relname = name ,
       relnamespace = oid ,
       reltype = oid ,
      insert ( 1259 oid 26 4 1 -1 0 t i p '' t f f '' '' f t 0 0 _null_ _null_ _null_ _null_ _null_ )
           14 index
           35 toast
          110 unique
      11752:declare unique index pg_class_oid_index 2662 on pg_class using btree(oid oid_ops)
      build indices
  - name: "which catalogs the rows are for"
    run: cd /home/learner/lab/cd2 && test -s rows.txt && cat rows.txt
    expect: |
      3675 pg_description
      3397 pg_proc
      945 pg_amop
      799 pg_operator
      714 pg_amproc
      188
      create pg_am 2601
       (
      7
      insert ( 2 heap 3 t )
      insert ( 403 btree 330 i )
      insert ( 405 hash 331 i )
      insert ( 783 gist 332 i )
      insert ( 2742 gin 333 i )
      insert ( 4000 spgist 334 i )
      insert ( 3580 brin 335 i )
       oid  | amname |      amhandler       | amtype 
      ------+--------+----------------------+--------
          2 | heap   | heap_tableam_handler | t
        403 | btree  | bthandler            | i
        405 | hash   | hashhandler          | i
        783 | gist   | gisthandler          | i
       2742 | gin    | ginhandler           | i
       3580 | brin   | brinhandler          | i
       4000 | spgist | spghandler           | i
      (7 rows)
  - name: "the scripts initdb runs after it"
    run: cd /home/learner/lab/cd2 && test -s scripts.txt && cat scripts.txt
    expect: |
      80
      80
      CREATE VIEW pg_tables AS
      CREATE VIEW pg_indexes AS
      CREATE VIEW pg_tables AS
          SELECT
              N.nspname AS schemaname,
              C.relname AS tablename,
              pg_get_userbyid(C.relowner) AS tableowner,
              T.spcname AS tablespace,
      220
      ALTER TABLE pg_proc ADD PRIMARY KEY USING INDEX pg_proc_oid_index;
      110
       contype | count 
      ---------+-------
       n       |    82
       p       |    62
       u       |    48
      (3 rows)

      82
      CREATE OR REPLACE FUNCTION lpad(text, integer)
      CREATE OR REPLACE FUNCTION rpad(text, integer)
      CREATE OR REPLACE FUNCTION "substring"(text, text, text)
  - name: "the information schema as a script"
    run: cd /home/learner/lab/cd2 && test -s schema.txt && cat schema.txt
    expect: |
      65
      5
      1710:CREATE TABLE sql_features (
      CREATE DOMAIN yes_or_no AS character varying(3) COLLATE "C"
          CONSTRAINT yes_or_no_check CHECK (value IN ('YES', 'NO'));
      62
      755
      B011	Embedded Ada			NO	
      B012	Embedded C			YES	
      755
      43
      268
      23505    E    ERRCODE_UNIQUE_VIOLATION                                       unique_violation
```

```task
id: p-cd-version
title: "The version gate, and what the other engines do"
folder: /home/learner/lab/cd3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/cd3
  cd /home/learner/lab/cd3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf /home/learner/lab/cd3/pgd
  rm -f version.txt gate.txt cluster.txt engines.txt initdb.log lab.log start.log start2.log stop.log cd3.db
  echo "a folder for the version gate and the other engines"
goal: |
  1. In version.txt, print the catalog version number from catversion.h and the file the package ships beside the scripts, then the same file with the control version stripped off the end. Print the paragraph that states the rule for developers and the two lines that explain the format of the number.
  2. Finish version.txt by finding, in the server binary, the message template that carries the two version numbers, and counting the message a mismatch prints.
  3. In gate.txt, make a cluster of your own, print the two bootstrap lines of its log and count the steps that said ok. Then print the two version numbers out of its control file, the major version file, and the sizes of the control file and of the file number map.
  4. Still in gate.txt, write 17 into the major version file and try to start the server on port 5493. Record the exit status, the first lines of what pg_ctl said, the FATAL line from the log and the sentence that names version 17. Then put 18 back, start it, and count the line that says it started.
  5. In cluster.txt, read the catalog version out of the running server twice, once as a bare value and once with the control version beside it, and prove with a test that the header and the cluster agree. Count the catalogue tables, count the relations in each of the three oid ranges, group the ones initdb created by schema, read which of three catalogues are mapped, count the features table, then stop the cluster and count the line that says it stopped.
  6. In engines.txt, count the tables in the MySQL mysql schema and how many of them are called tables, read the refusal the dictionary properties table gives, and compare the two version variables. Then make an SQLite file with a table, print its first fifteen bytes and the library version, read the schema version, create another table and read it again, then the application id and the integrity check.
hints:
  - 'The control file version and the catalog version are both in the one file the package installs, joined by a dash'
  - 'A server refuses before reading a catalogue row, so the reason is in the server log rather than in what pg_ctl printed'
  - 'The oid ranges are constants in transam.h, so one count with a filter per range says which relations came from where'
  - 'The first fifteen bytes of an SQLite file are the name of its format, and head counting characters prints them'
solution: |
  cd /home/learner/lab/cd3
  H=/usr/include/postgresql/18/server/catalog
  S=/usr/share/postgresql/18
  grep "CATALOG_VERSION_NO" $H/catversion.h > version.txt
  cat $S/catalog_version >> version.txt
  cut -d- -f1 $S/catalog_version >> version.txt
  sed -n '/The rule for developers is/,+3p' $H/catversion.h >> version.txt
  sed -n '/following the .YYYYMMDDN. style/,+1p' $H/catversion.h >> version.txt
  grep -a -o "The database cluster was initialized with %s %d, but the server was com" /usr/lib/postgresql/18/bin/postgres >> version.txt
  grep -a -c "database files are incompatible with server" /usr/lib/postgresql/18/bin/postgres >> version.txt
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  grep "bootstrap" initdb.log > gate.txt
  grep -c "ok$" initdb.log >> gate.txt
  pg_controldata -D pgd | grep -i "pg_control version\|catalog version" >> gate.txt
  cat pgd/PG_VERSION >> gate.txt
  ls -l pgd/global/pg_control | awk '{print $5}' >> gate.txt
  ls -l pgd/global/pg_filenode.map | awk '{print $5}' >> gate.txt
  echo 17 > pgd/PG_VERSION
  pg_ctl -D pgd -l lab.log -o "-p 5493 -c log_line_prefix= -c unix_socket_directories=/home/learner/lab/cd3" start > start.log 2>&1
  echo "pg_ctl exit $?" >> gate.txt
  head -2 start.log >> gate.txt
  grep -a "FATAL" lab.log >> gate.txt
  grep -a -o "The data directory was initialized by PostgreSQL version 17" lab.log >> gate.txt
  echo 18 > pgd/PG_VERSION
  pg_ctl -D pgd -l lab.log -o "-p 5493 -c log_line_prefix= -c unix_socket_directories=/home/learner/lab/cd3" start > start2.log 2>&1
  grep -c "server started" start2.log >> gate.txt
  P="psql -w -X -h /home/learner/lab/cd3 -p 5493 -d postgres"
  $P -tAc "select catalog_version_no from pg_control_system()" > cluster.txt
  $P -c "select pg_control_version, catalog_version_no from pg_control_system()" >> cluster.txt
  test "$(grep CATALOG_VERSION_NO $H/catversion.h | awk '{print $3}')" = "$($P -tAc 'select catalog_version_no from pg_control_system()')" && echo "the header and the cluster agree" >> cluster.txt
  $P -tAc "select count(*) as catalogue_tables from pg_class where relnamespace = 'pg_catalog'::regnamespace and relkind = 'r'" >> cluster.txt
  $P -c "select count(*) filter (where oid < 10000) as hand_assigned, count(*) filter (where oid between 10000 and 11999) as by_the_generator, count(*) filter (where oid >= 12000 and oid < 16384) as at_initdb, count(*) filter (where oid >= 16384) as afterwards from pg_class" >> cluster.txt
  $P -c "select relnamespace::regnamespace as the_schema, count(*) from pg_class where oid >= 12000 and oid < 16384 group by 1 order by 2 desc limit 3" >> cluster.txt
  $P -c "select relname, relfilenode = 0 as it_is_mapped from pg_class where relname in ('pg_class', 'pg_proc', 'pg_depend') order by 1" >> cluster.txt
  $P -tAc "select count(*) as features from information_schema.sql_features" >> cluster.txt
  pg_ctl -D pgd -m fast stop > stop.log 2>&1
  grep -c "server stopped" stop.log >> cluster.txt
  mysql learner -e "select count(*) as tables_in_the_mysql_schema from information_schema.tables where table_schema = 'mysql'" > engines.txt
  mysql learner -e "select count(*) as anything_called_tables_in_it from information_schema.tables where table_schema = 'mysql' and table_name = 'tables'" >> engines.txt
  mysql learner -e "select * from mysql.dd_properties limit 1" >> engines.txt 2>&1
  mysql learner -e "select @@version like '8.4%' as the_major_version, @@innodb_version = @@version as the_engine_has_its_own" >> engines.txt
  sqlite3 cd3.db "create table t (a int)"
  head -c 15 cd3.db >> engines.txt
  echo >> engines.txt
  sqlite3 -table cd3.db "select sqlite_version() as the_library_version" >> engines.txt
  sqlite3 -table cd3.db "pragma schema_version" >> engines.txt
  sqlite3 cd3.db "create table u (b int)"
  sqlite3 -table cd3.db "pragma schema_version" >> engines.txt
  sqlite3 -table cd3.db "pragma application_id" >> engines.txt
  sqlite3 cd3.db "pragma integrity_check" >> engines.txt
checks:
  - name: "where the catalog version number lives"
    run: cd /home/learner/lab/cd3 && test -s version.txt && cat version.txt
    expect: |
      #define CATALOG_VERSION_NO	202506291
      202506291-1800
      202506291
       * The rule for developers is: if you commit a change that requires
       * an initdb, you should update the catalog version number (as well as
       * notifying the pgsql-hackers mailing list, which has been the
       * informal practice for a long time).
       * following the "YYYYMMDDN" style often used for DNS zone serial numbers.
       * YYYYMMDD are the date of the change, and N is the number of the change
      The database cluster was initialized with %s %d, but the server was com
      1
  - name: "the gate a cluster goes through"
    run: cd /home/learner/lab/cd3 && test -s gate.txt && cat gate.txt
    expect: |
      running bootstrap script ... ok
      performing post-bootstrap initialization ... ok
      6
      pg_control version number:            1800
      Catalog version number:               202506291
      18
      8192
      524
      pg_ctl exit 1
      waiting for server to start.... stopped waiting
      pg_ctl: could not start server
      FATAL:  database files are incompatible with server
      The data directory was initialized by PostgreSQL version 17
      1
  - name: "the number read back from the cluster"
    run: cd /home/learner/lab/cd3 && test -s cluster.txt && cat cluster.txt
    expect: |
      202506291
       pg_control_version | catalog_version_no 
      --------------------+--------------------
                     1800 |          202506291
      (1 row)

      the header and the cluster agree
      64
       hand_assigned | by_the_generator | at_initdb | afterwards 
      ---------------+------------------+-----------+------------
                 258 |                0 |       157 |          0
      (1 row)

           the_schema     | count 
      --------------------+-------
       pg_catalog         |    80
       information_schema |    69
       pg_toast           |     8
      (3 rows)

        relname  | it_is_mapped 
      -----------+--------------
       pg_class  | t
       pg_depend | f
       pg_proc   | t
      (3 rows)

      755
      1
  - name: "what the other two engines have instead"
    run: cd /home/learner/lab/cd3 && test -s engines.txt && cat engines.txt
    expect: |
      tables_in_the_mysql_schema
      38
      anything_called_tables_in_it
      0
      ERROR 3554 (HY000) at line 1: Access to data dictionary table 'mysql.dd_properties' is rejected.
      the_major_version	the_engine_has_its_own
      1	0
      SQLite format 3
      +---------------------+
      | the_library_version |
      +---------------------+
      | 3.46.1              |
      +---------------------+
      +----------------+
      | schema_version |
      +----------------+
      | 1              |
      +----------------+
      +----------------+
      | schema_version |
      +----------------+
      | 2              |
      +----------------+
      +----------------+
      | application_id |
      +----------------+
      | 0              |
      +----------------+
      ok
```
