---
id: describing-objects
title: Describing objects
summary: Read a whole schema out of psql with the d commands, and say exactly what the plus and the S variants add.
minutes: 55
objectives:
  - Read every group of a table's description, and name the ones that are missing from the short form
  - Say what the plus variant adds for a table, a view, an index and a type
  - Say when the S variant is needed and when a pattern makes it unnecessary
  - Pick the letter for the kind of object you are looking for, and print the source of a view or a function
  - Recover the SQL a describing command sends, and use it in a query of your own
  - Tell apart a pattern that matched nothing from an object that does not exist, by their exit statuses
---

The previous lesson established the one fact this module rests on, which is that a meta-command is carried out by the client and the server never sees the text of it. It also established that the describing commands are the exception that proves the rule, because a listing of tables is information only the server has, so psql must be sending a query of its own. This lesson is about that family.

It is the family worth knowing well. Every question of the shape what is in this database has an answer here that is one word long, and most people answer those questions by writing a query against the catalog instead, which takes a minute, is version-specific, and is usually a worse answer than the one the client already has. There are around forty of these commands. You need about eight of them, and you need to know how the other thirty-two are named so that you can guess the one you want.

The lesson has three subjects. The first is the anatomy of a description, because `\d` on a table prints up to eight distinct groups of information and the groups are what you are actually reading. The second is the two modifiers, the plus and the capital S, because the plus adds something different for every kind of object and the capital S is needed less often than people think. The third is how to get the SQL back out, which is the bridge from reading a description by eye to writing the monitoring query that answers the same question every morning.

As in the previous lesson, `-X` on every command keeps psql from reading a startup file, so the output here is the output on your machine.

## The lab

One cluster on port 5974 with a database called `shop`. Inside it a schema called `app` that has been filled on purpose with one object of nearly every kind there is, so that the listings below have something to list: two ordinary tables, an unlogged one, a partitioned one with two partitions, a view, a materialized view, three sequences, four indexes, an enum type, a domain, three functions, an aggregate, a trigger, an event trigger, an extended statistics object, a row-level policy, and comments on a few of them. There is also a role called `app` holding select on one table and two columns of another.

The schema's own description is the place to start, because it is the only object whose description answers who may see the rest.

```console runnable
$ psql -X -c "\dn+ app"
                       List of schemas
 Name |  Owner  | Access privileges  |      Description       
------+---------+--------------------+------------------------
 app  | learner | learner=UC/learner+| the application schema
      |         | app=U/learner      | 
(1 row)
```

A single listing of everything in the schema that is a relation comes next. This is the orientation reading, and the thing to notice is that one command printed six different kinds of object with a different title and a different set of columns for each.

```console runnable
$ psql -X -c "\d app.*"
          Materialized view "app.by_status"
 Column |    Type    | Collation | Nullable | Default 
--------+------------+-----------+----------+---------
 status | app.status |           |          | 
 n      | bigint     |           |          | 

                 View "app.cheap"
 Column |  Type   | Collation | Nullable | Default 
--------+---------+-----------+----------+---------
 id     | integer |           |          | 
 sku    | text    |           |          | 

                            Sequence "app.counter"
  Type  | Start | Minimum |       Maximum       | Increment | Cycles? | Cache 
--------+-------+---------+---------------------+-----------+---------+-------
 bigint |   100 |       1 | 9223372036854775807 |         5 | no      |     1

         Partitioned table "app.events"
 Column | Type | Collation | Nullable | Default 
--------+------+-----------+----------+---------
 at     | date |           | not null | 
 kind   | text |           |          | 
Partition key: RANGE (at)
Number of partitions: 2 (Use \d+ to list them.)

            Table "app.events_2025"
 Column | Type | Collation | Nullable | Default 
--------+------+-----------+----------+---------
 at     | date |           | not null | 
 kind   | text |           |          | 
Partition of: app.events FOR VALUES FROM ('2025-01-01') TO ('2026-01-01')

            Table "app.events_2026"
 Column | Type | Collation | Nullable | Default 
--------+------+-----------+----------+---------
 at     | date |           | not null | 
 kind   | text |           |          | 
Partition of: app.events FOR VALUES FROM ('2026-01-01') TO ('2027-01-01')

                                   Table "app.items"
 Column  |     Type      | Collation | Nullable |                Default                
---------+---------------+-----------+----------+---------------------------------------
 id      | integer       |           | not null | nextval('app.items_id_seq'::regclass)
 sku     | text          |           | not null | 
 price   | numeric(10,2) |           | not null | 0
 note    | text          |           |          | 
 status  | app.status    |           | not null | 'new'::app.status
 created | date          |           | not null | CURRENT_DATE
Indexes:
    "items_pkey" PRIMARY KEY, btree (id)
    "items_lower_sku_idx" btree (lower(sku))
    "items_price_idx" btree (price) WHERE price > 0::numeric
    "items_sku_key" UNIQUE CONSTRAINT, btree (sku)
Check constraints:
    "items_price_check" CHECK (price >= 0::numeric)
Referenced by:
    TABLE "app.orders" CONSTRAINT "orders_item_id_fkey" FOREIGN KEY (item_id) REFERENCES app.items(id) ON DELETE CASCADE
Statistics objects:
    "app.items_stat" ON price, status FROM app.items
Triggers:
    items_bump BEFORE UPDATE ON app.items FOR EACH ROW EXECUTE FUNCTION app.bump()

                     Sequence "app.items_id_seq"
  Type   | Start | Minimum |  Maximum   | Increment | Cycles? | Cache 
---------+-------+---------+------------+-----------+---------+-------
 integer |     1 |       1 | 2147483647 |         1 | no      |     1
Owned by: app.items.id

  Index "app.items_lower_sku_idx"
 Column | Type | Key? | Definition 
--------+------+------+------------
 lower  | text | yes  | lower(sku)
btree, for table "app.items"

        Index "app.items_pkey"
 Column |  Type   | Key? | Definition 
--------+---------+------+------------
 id     | integer | yes  | id
primary key, btree, for table "app.items"

        Index "app.items_price_idx"
 Column |     Type      | Key? | Definition 
--------+---------------+------+------------
 price  | numeric(10,2) | yes  | price
btree, for table "app.items", predicate (price > 0::numeric)

     Index "app.items_sku_key"
 Column | Type | Key? | Definition 
--------+------+------+------------
 sku    | text | yes  | sku
unique, btree, for table "app.items"

                            Table "app.orders"
 Column  |   Type    | Collation | Nullable |           Default            
---------+-----------+-----------+----------+------------------------------
 id      | bigint    |           | not null | generated always as identity
 item_id | integer   |           | not null | 
 qty     | app.qty_t |           | not null | 1
Indexes:
    "orders_pkey" PRIMARY KEY, btree (id)
Foreign-key constraints:
    "orders_item_id_fkey" FOREIGN KEY (item_id) REFERENCES app.items(id) ON DELETE CASCADE
Policies:
    POLICY "own_rows" FOR SELECT
      USING (((qty)::integer > 0))

                         Sequence "app.orders_id_seq"
  Type  | Start | Minimum |       Maximum       | Increment | Cycles? | Cache 
--------+-------+---------+---------------------+-----------+---------+-------
 bigint |     1 |       1 | 9223372036854775807 |         1 | no      |     1
Sequence for identity column: app.orders.id

       Index "app.orders_pkey"
 Column |  Type  | Key? | Definition 
--------+--------+------+------------
 id     | bigint | yes  | id
primary key, btree, for table "app.orders"

          Unlogged table "app.scratch"
 Column | Type | Collation | Nullable | Default 
--------+------+-----------+----------+---------
 line   | text |           |          | 
```

Three kinds of thing in the schema are not relations and do not appear in that listing at all, which is the first reason to know more than one letter.

```console runnable
$ psql -X -c "\dT app.*"
        List of data types
 Schema |    Name    | Description 
--------+------------+-------------
 app    | app.qty_t  | 
 app    | app.status | 
(2 rows)
```

```console runnable
$ psql -X -c "\dD app.*"
                                List of domains
 Schema | Name  |  Type   | Collation | Nullable | Default |       Check       
--------+-------+---------+-----------+----------+---------+-------------------
 app    | qty_t | integer |           |          |         | CHECK (VALUE > 0)
(1 row)
```

```console runnable
$ psql -X -c "\df app.*"
                           List of functions
 Schema |     Name     | Result data type | Argument data types | Type 
--------+--------------+------------------+---------------------+------
 app    | bump         | trigger          |                     | func
 app    | double_price | numeric          | p numeric           | func
 app    | note_ddl     | event_trigger    |                     | func
 app    | total        | numeric          | numeric             | agg
(4 rows)
```

```console runnable
$ psql -X -c "\da app.*"
                      List of aggregate functions
 Schema | Name  | Result data type | Argument data types | Description 
--------+-------+------------------+---------------------+-------------
 app    | total | numeric          | numeric             | 
(1 row)
```

The type listing has a quirk worth naming now because it looks like a bug. The name column holds `app.status` rather than `status`, schema prefix and all, because psql prints a type name the way the server renders it, and the server qualifies a name that is not visible on the search path. The table listing above printed a bare `items` in the same situation. Nothing is wrong; two commands are asking the server for the name in two different ways.

## Everything psql knows about one table

Here is the command that most people mean when they say they know psql.

```console runnable
$ psql -X -c "\d app.items"
                                   Table "app.items"
 Column  |     Type      | Collation | Nullable |                Default                
---------+---------------+-----------+----------+---------------------------------------
 id      | integer       |           | not null | nextval('app.items_id_seq'::regclass)
 sku     | text          |           | not null | 
 price   | numeric(10,2) |           | not null | 0
 note    | text          |           |          | 
 status  | app.status    |           | not null | 'new'::app.status
 created | date          |           | not null | CURRENT_DATE
Indexes:
    "items_pkey" PRIMARY KEY, btree (id)
    "items_lower_sku_idx" btree (lower(sku))
    "items_price_idx" btree (price) WHERE price > 0::numeric
    "items_sku_key" UNIQUE CONSTRAINT, btree (sku)
Check constraints:
    "items_price_check" CHECK (price >= 0::numeric)
Referenced by:
    TABLE "app.orders" CONSTRAINT "orders_item_id_fkey" FOREIGN KEY (item_id) REFERENCES app.items(id) ON DELETE CASCADE
Statistics objects:
    "app.items_stat" ON price, status FROM app.items
Triggers:
    items_bump BEFORE UPDATE ON app.items FOR EACH ROW EXECUTE FUNCTION app.bump()
```

That is six groups in one reading, and they are worth separating, because each of them answers a different question and each of them comes from a different catalog.

The column table is the first group and the only one that is always there. It gives the name, the type, the collation if the column has one that is not the database default, whether the column is declared not null, and the default expression as the server stores it rather than as it was typed. The `status` column shows the enum type qualified, the `created` column shows `CURRENT_DATE` in capitals because that is the parse tree printed back, and the `id` column shows the `nextval` call that a serial declaration leaves behind, which is the measurement the sequence lesson of the module on [[roles-and-security]] turned into a privilege problem.

The index group names every index on the table with its definition, and the words in it matter. An index that exists because of a constraint says so: `items_sku_key` is marked `UNIQUE CONSTRAINT` rather than `unique`, and `items_pkey` is marked `PRIMARY KEY`. An index somebody created with a statement of its own has no such marking, so `items_price_idx` is just a btree with a predicate. That distinction is how you tell, from a description, which indexes you may drop and which ones you would have to drop a constraint to remove.

The check constraint group, the statistics object group and the trigger group are the same idea: anything else attached to the table that has a name.

The group that catches people out is the fifth one. A foreign key appears on both of its tables and the wording is different on each side, so the same constraint reads two ways.

```console runnable
$ psql -X -c "\d app.items" | grep -A 2 "Referenced by"
Referenced by:
    TABLE "app.orders" CONSTRAINT "orders_item_id_fkey" FOREIGN KEY (item_id) REFERENCES app.items(id) ON DELETE CASCADE
Statistics objects:
```

```console runnable
$ psql -X -c "\d app.orders"
                            Table "app.orders"
 Column  |   Type    | Collation | Nullable |           Default            
---------+-----------+-----------+----------+------------------------------
 id      | bigint    |           | not null | generated always as identity
 item_id | integer   |           | not null | 
 qty     | app.qty_t |           | not null | 1
Indexes:
    "orders_pkey" PRIMARY KEY, btree (id)
Foreign-key constraints:
    "orders_item_id_fkey" FOREIGN KEY (item_id) REFERENCES app.items(id) ON DELETE CASCADE
Policies:
    POLICY "own_rows" FOR SELECT
      USING (((qty)::integer > 0))
```

```console runnable
$ psql -X -c "\d app.orders" | grep -A 2 "Foreign-key constraints"
Foreign-key constraints:
    "orders_item_id_fkey" FOREIGN KEY (item_id) REFERENCES app.items(id) ON DELETE CASCADE
Policies:
```

The child says foreign-key constraints and names what it points at. The parent says referenced by and names what points at it. Both lines name the same constraint, and a cascade declared once shows up on both sides, which is the fastest way to find out what a delete here is going to take with it. Notice also that the second table has a seventh group, because row-level security is on and there is a policy, which the policy lesson of the module on [[roles-and-security]] measured from the other end.

One group is not the whole truth. The trigger group lists the triggers somebody created and silently omits the ones the server created, and a foreign key is implemented as triggers.

```console runnable
$ psql -X -c "\d app.items" | grep -c "items_bump"
1
```

```console runnable
$ psql -X -c "select count(*) filter (where tgisinternal) as internal, count(*) filter (where not tgisinternal) as shown from pg_trigger where tgrelid = 'app.items'::regclass"
 internal | shown 
----------+-------
        2 |     1
(1 row)
```

One trigger is shown and two are hidden. The hidden pair are the referential integrity triggers that enforce the cascade, they have generated names containing an object identifier, and psql filters them out because they are an implementation detail you cannot usefully act on. The reading to take is that `\d` shows you the triggers you wrote; the catalog, which the module on [[the-catalogs]] takes apart, shows you all of them, and the number in a monitoring query will not match the number in a description.

## What the plus adds

Every one of these commands takes a plus, and the plus means something different for each kind of object. For a table it means four more columns and two more groups.

```console runnable
$ psql -X -c "\d+ app.items"
                                                                      Table "app.items"
 Column  |     Type      | Collation | Nullable |                Default                | Storage  | Compression | Stats target |         Description         
---------+---------------+-----------+----------+---------------------------------------+----------+-------------+--------------+-----------------------------
 id      | integer       |           | not null | nextval('app.items_id_seq'::regclass) | plain    |             |              | 
 sku     | text          |           | not null |                                       | extended |             |              | the code printed on the box
 price   | numeric(10,2) |           | not null | 0                                     | main     |             |              | 
 note    | text          |           |          |                                       | extended |             |              | 
 status  | app.status    |           | not null | 'new'::app.status                     | plain    |             |              | 
 created | date          |           | not null | CURRENT_DATE                          | plain    |             |              | 
Indexes:
    "items_pkey" PRIMARY KEY, btree (id)
    "items_lower_sku_idx" btree (lower(sku))
    "items_price_idx" btree (price) WHERE price > 0::numeric
    "items_sku_key" UNIQUE CONSTRAINT, btree (sku)
Check constraints:
    "items_price_check" CHECK (price >= 0::numeric)
Referenced by:
    TABLE "app.orders" CONSTRAINT "orders_item_id_fkey" FOREIGN KEY (item_id) REFERENCES app.items(id) ON DELETE CASCADE
Statistics objects:
    "app.items_stat" ON price, status FROM app.items
Not-null constraints:
    "items_id_not_null" NOT NULL "id"
    "items_sku_not_null" NOT NULL "sku"
    "items_price_not_null" NOT NULL "price"
    "items_status_not_null" NOT NULL "status"
    "items_created_not_null" NOT NULL "created"
Triggers:
    items_bump BEFORE UPDATE ON app.items FOR EACH ROW EXECUTE FUNCTION app.bump()
Access method: heap
```

```console runnable
$ psql -X -c "\d app.items" | wc -l
23
```

```console runnable
$ psql -X -c "\d+ app.items" | wc -l
30
```

Seven lines more. Four of them are the new groups at the bottom, which are the not-null constraints as named objects, a PG18 addition, and the access method the table is stored with. The rest is in the column table, which gained a storage strategy per column, a compression method, a statistics target, and the description.

That last column is the one worth the plus on its own, because a comment on a column is invisible without it.

```console runnable
$ psql -X -c "\d+ app.items" | grep -c "the code printed on the box"
1
```

The listing forms take the plus too, and there it means size and persistence.

```console runnable
$ psql -X -c "\dt app.items"
          List of tables
 Schema | Name  | Type  |  Owner  
--------+-------+-------+---------
 app    | items | table | learner
(1 row)
```

```console runnable
$ psql -X -c "\dt+ app.*"
                                                       List of tables
 Schema |    Name     |       Type        |  Owner  | Persistence | Access method |    Size    |        Description         
--------+-------------+-------------------+---------+-------------+---------------+------------+----------------------------
 app    | events      | partitioned table | learner | permanent   |               | 0 bytes    | 
 app    | events_2025 | table             | learner | permanent   | heap          | 16 kB      | 
 app    | events_2026 | table             | learner | permanent   | heap          | 16 kB      | 
 app    | items       | table             | learner | permanent   | heap          | 16 kB      | one row per thing for sale
 app    | orders      | table             | learner | permanent   | heap          | 8192 bytes | 
 app    | scratch     | table             | learner | unlogged    | heap          | 16 kB      | 
(6 rows)
```

Three things in that listing are worth reading twice. The partitioned table reports zero bytes and no access method, because a partitioned table is not a table and has no storage of its own at all. The unlogged table reports sixteen kilobytes while holding no rows, because an unlogged table carries an extra fork that the server uses to reset it after a crash, which the module on [[physical-storage]] measures directly. And the size column is the table and its indexes and its out-of-line storage together, which is the number to use when somebody asks how big a table is, rather than the number you get by counting rows.

## A view, an index, a sequence

The same command describes any relation, and what it prints depends on what the relation is. A view gets the column table and nothing else.

```console runnable
$ psql -X -c "\d app.cheap"
                 View "app.cheap"
 Column |  Type   | Collation | Nullable | Default 
--------+---------+-----------+----------+---------
 id     | integer |           |          | 
 sku    | text    |           |          | 
```

With a plus it gets its definition, which is the reason to use the plus on a view almost every time.

```console runnable
$ psql -X -c "\d+ app.cheap"
                              View "app.cheap"
 Column |  Type   | Collation | Nullable | Default | Storage  | Description 
--------+---------+-----------+----------+---------+----------+-------------
 id     | integer |           |          |         | plain    | 
 sku    | text    |           |          |         | extended | 
View definition:
 SELECT id,
    sku
   FROM app.items
  WHERE price < 10::numeric;
```

The definition printed there is not the text you typed. It is the parse tree rendered back as SQL, which is why the columns are listed one per line and the literal in the predicate carries an explicit cast. If you want something you can paste into a migration, there is a command for exactly that.

```console runnable
$ psql -X -c "\sv app.cheap"
CREATE OR REPLACE VIEW app.cheap AS
 SELECT id,
    sku
   FROM app.items
  WHERE price < 10::numeric
```

That is the same information wrapped in a statement that will recreate the view, and it is the first of the three source commands. The others are for a function and for a trigger function, and they come later in this lesson.

An index is a relation too, so it has its own description, and the description is not the table's.

```console runnable
$ psql -X -c "\di app.*"
                     List of indexes
 Schema |        Name         | Type  |  Owner  | Table  
--------+---------------------+-------+---------+--------
 app    | items_lower_sku_idx | index | learner | items
 app    | items_pkey          | index | learner | items
 app    | items_price_idx     | index | learner | items
 app    | items_sku_key       | index | learner | items
 app    | orders_pkey         | index | learner | orders
(5 rows)
```

```console runnable
$ psql -X -c "\di+ app.items_price_idx"
                                            List of indexes
 Schema |      Name       | Type  |  Owner  | Table | Persistence | Access method | Size  | Description 
--------+-----------------+-------+---------+-------+-------------+---------------+-------+-------------
 app    | items_price_idx | index | learner | items | permanent   | btree         | 16 kB | 
(1 row)
```

```console runnable
$ psql -X -c "\d app.items_price_idx"
        Index "app.items_price_idx"
 Column |     Type      | Key? | Definition 
--------+---------------+------+------------
 price  | numeric(10,2) | yes  | price
btree, for table "app.items", predicate (price > 0::numeric)
```

```console runnable
$ psql -X -c "\d app.items_lower_sku_idx"
  Index "app.items_lower_sku_idx"
 Column | Type | Key? | Definition 
--------+------+------+------------
 lower  | text | yes  | lower(sku)
btree, for table "app.items"
```

The index description gives the indexed columns with their types, whether each one is a key column, and the expression if the column is an expression rather than a column. The last line is the summary: the access method, the table it belongs to, and the predicate if it is partial. The expression index shows a column called `lower`, which is psql naming the expression rather than inventing anything, and is what you will see for every expression index you ever describe.

Sequences describe differently again, and two of the three in this schema exist because of a column declaration rather than a statement.

```console runnable
$ psql -X -c "\ds app.*"
              List of sequences
 Schema |     Name      |   Type   |  Owner  
--------+---------------+----------+---------
 app    | counter       | sequence | learner
 app    | items_id_seq  | sequence | learner
 app    | orders_id_seq | sequence | learner
(3 rows)
```

```console runnable
$ psql -X -c "\d app.counter"
                            Sequence "app.counter"
  Type  | Start | Minimum |       Maximum       | Increment | Cycles? | Cache 
--------+-------+---------+---------------------+-----------+---------+-------
 bigint |   100 |       1 | 9223372036854775807 |         5 | no      |     1
```

```console runnable
$ psql -X -c "\d app.items_id_seq"
                     Sequence "app.items_id_seq"
  Type   | Start | Minimum |  Maximum   | Increment | Cycles? | Cache 
---------+-------+---------+------------+-----------+---------+-------
 integer |     1 |       1 | 2147483647 |         1 | no      |     1
Owned by: app.items.id
```

The free-standing sequence prints its parameters and stops. The one behind the serial column adds a line saying which column owns it, and the one behind the identity column says something slightly different, because the first is a dependency the server will follow when the table is dropped and the second is part of the column definition itself. That one line is the difference the application-role lesson of the module on [[roles-and-security]] turned into a grant that was needed in one case and not in the other.

A view and a materialized view are different kinds for the purposes of these commands, which is a thing to know before deciding a listing is empty.

```console runnable
$ psql -X -c "\dv app.*"
          List of views
 Schema | Name  | Type |  Owner  
--------+-------+------+---------
 app    | cheap | view | learner
(1 row)
```

```console runnable
$ psql -X -c "\dm app.*"
            List of materialized views
 Schema |   Name    |       Type        |  Owner  
--------+-----------+-------------------+---------
 app    | by_status | materialized view | learner
(1 row)
```

```console runnable
$ psql -X -c "\d app.by_status"
          Materialized view "app.by_status"
 Column |    Type    | Collation | Nullable | Default 
--------+------------+-----------+----------+---------
 status | app.status |           |          | 
 n      | bigint     |           |          | 
```

A materialized view describes like a table whose columns have no defaults and no not-null markings, because it is the shape of a query result that has been written down.

## One letter per kind

The letter after the `d` picks the kind. The commands below are all the same command with a different letter, and the pattern rules from the previous lesson apply to every one of them.

```console runnable
$ psql -X -c "\dn"
      List of schemas
  Name  |       Owner       
--------+-------------------
 app    | learner
 public | pg_database_owner
(2 rows)
```

```console runnable
$ psql -X -c "\dn app"
List of schemas
 Name |  Owner  
------+---------
 app  | learner
(1 row)
```

```console runnable
$ psql -X -c "\dT app.status"
        List of data types
 Schema |    Name    | Description 
--------+------------+-------------
 app    | app.status | 
(1 row)
```

```console runnable
$ psql -X -c "\dT+ app.status"
                                        List of data types
 Schema |    Name    | Internal name | Size | Elements |  Owner  | Access privileges | Description 
--------+------------+---------------+------+----------+---------+-------------------+-------------
 app    | app.status | status        | 4    | new     +| learner |                   | 
        |            |               |      | paid    +|         |                   | 
        |            |               |      | shipped  |         |                   | 
(1 row)
```

The plus on a type is the one that earns its keep, because an enum without its elements is not a useful thing to know about. The internal name column is what the type is called inside the server, the size is in bytes, and for an enum the elements come back one per line.

A domain is a type with a constraint, and it has a letter of its own because its constraint is the interesting part.

```console runnable
$ psql -X -c "\dD app.qty_t"
                                List of domains
 Schema | Name  |  Type   | Collation | Nullable | Default |       Check       
--------+-------+---------+-----------+----------+---------+-------------------
 app    | qty_t | integer |           |          |         | CHECK (VALUE > 0)
(1 row)
```

```console runnable
$ psql -X -c "\df app.double_price"
                           List of functions
 Schema |     Name     | Result data type | Argument data types | Type 
--------+--------------+------------------+---------------------+------
 app    | double_price | numeric          | p numeric           | func
(1 row)
```

```console runnable
$ psql -X -c "\df+ app.double_price"
                                                                                       List of functions
 Schema |     Name     | Result data type | Argument data types | Type | Volatility | Parallel |  Owner  | Security | Leakproof? | Access privileges | Language | Internal name |  Description  
--------+--------------+------------------+---------------------+------+------------+----------+---------+----------+------------+-------------------+----------+---------------+---------------
 app    | double_price | numeric          | p numeric           | func | volatile   | unsafe   | learner | invoker  | no         |                   | sql      |               | twice a price
(1 row)
```

The plus on a function is the one to use in a review, because four of the columns it adds are the properties that decide whether the function is safe: the volatility, whether it may run in a parallel worker, whether it runs as its caller or as its owner, and whether it is leakproof. The security column there says `invoker`, and the lesson on definer functions in the module on [[roles-and-security]] is about the other value.

Two more letters narrow the function listing by what the function is for.

```console runnable
$ psql -X -c "\dft app.*"
                       List of functions
 Schema | Name | Result data type | Argument data types | Type 
--------+------+------------------+---------------------+------
 app    | bump | trigger          |                     | func
(1 row)
```

```console runnable
$ psql -X -c "\dfa app.*"
                       List of functions
 Schema | Name  | Result data type | Argument data types | Type 
--------+-------+------------------+---------------------+------
 app    | total | numeric          | numeric             | agg
(1 row)
```

```console runnable
$ psql -X -c "\da+ app.total"
                      List of aggregate functions
 Schema | Name  | Result data type | Argument data types | Description 
--------+-------+------------------+---------------------+-------------
 app    | total | numeric          | numeric             | 
(1 row)
```

A trigger function is a function whose result type is `trigger`, an aggregate is listed as one by its own letter and also appears in the plain function listing with the type `agg`, and nothing in the schema is a window function, which has a letter too.

## The source, not the description

A description tells you what an object is. Twice a week you want the text instead, usually to copy it somewhere.

```console runnable
$ psql -X -c "\sf app.double_price"
CREATE OR REPLACE FUNCTION app.double_price(p numeric)
 RETURNS numeric
 LANGUAGE sql
AS $function$select p * 2$function$
```

```console runnable
$ psql -X -c "\sf+ app.bump"
        CREATE OR REPLACE FUNCTION app.bump()
         RETURNS trigger
         LANGUAGE plpgsql
1       AS $function$begin new.note = coalesce(new.note, 'touched'); return new; end$function$
```

The plus numbers the lines of the body, and only the body, which is the point: the numbers line up with the line numbers in an error message from inside that function, so a stack of context lines becomes something you can look up. A one-line function makes that look trivial; on a two-hundred-line function it is the difference between finding the statement that failed and reading the whole thing.

## When the capital S is needed

The other modifier is a capital S, and everybody learns it as the one that shows system objects. That is true and it is not the whole rule, which is worth measuring because the rule is simpler than the folklore and saves typing.

Start from a listing with no pattern at all, in a database whose search path holds nothing interesting.

```console runnable
$ psql -X -c "\dt"
Did not find any tables.
```

```console runnable
$ psql -X -c "\dt" 2>/dev/null | wc -l
0
```

Two things happened there. The listing is empty, and the message saying so went to standard error rather than standard output, which is why the second reading counted zero lines. That matters for a script: a pipeline that counts the rows of a listing sees nothing at all rather than a message, and a learner who pipes the listing into `wc` and gets zero has not made a mistake.

The listing is empty because the schema with the tables in it is not on the search path, which is the rule from the previous lesson. The search path does include `pg_catalog`, though, implicitly and always, so the system tables are visible and something else is keeping them out.

```console runnable
$ psql -X -c "\dtS" | wc -l
69
```

That something else is the system filter, and the capital S turns it off. Sixty-nine lines where there were none, from the same database with the same search path.

Now the part that is not folklore.

```console runnable
$ psql -X -c "\dt pg_cl*" | wc -l
6
```

```console runnable
$ psql -X -c "\dtS pg_cl*" | wc -l
6
```

```console runnable
$ psql -X -c "\dt pg_cl*"
             List of tables
   Schema   |   Name   | Type  |  Owner  
------------+----------+-------+---------
 pg_catalog | pg_class | table | learner
(1 row)
```

The same count both times. A pattern switches the system filter off by itself, so the capital S adds nothing once you have named what you are looking for. The rule is that psql hides system objects only when you have given it no pattern, on the reasoning that a listing with no pattern is a question about your database and a listing with a pattern is a question about a name. In practice this means you almost never type the S: if you know enough of the name to write a pattern, the object will be found wherever it lives.

```console runnable
$ psql -X -c "\d pg_class" | head -8
                     Table "pg_catalog.pg_class"
       Column        |     Type     | Collation | Nullable | Default 
---------------------+--------------+-----------+----------+---------
 oid                 | oid          |           | not null | 
 relname             | name         |           | not null | 
 relnamespace        | oid          |           | not null | 
 reltype             | oid          |           | not null | 
 reloftype           | oid          |           | not null | 
```

```console runnable
$ psql -X -c "\df pg_sleep"
                           List of functions
   Schema   |   Name   | Result data type | Argument data types | Type 
------------+----------+------------------+---------------------+------
 pg_catalog | pg_sleep | void             | double precision    | func
(1 row)
```

A system catalog describes like any other table, with no modifier of any kind, and a system function lists like any other function.

## Partitions

A partitioned table has three descriptions, and you need all three.

```console runnable
$ psql -X -c "\dP app.*"
                    List of partitioned relations
 Schema |  Name  |  Owner  |       Type        | Parent name | Table 
--------+--------+---------+-------------------+-------------+-------
 app    | events | learner | partitioned table |             | 
(1 row)
```

```console runnable
$ psql -X -c "\d app.events"
         Partitioned table "app.events"
 Column | Type | Collation | Nullable | Default 
--------+------+-----------+----------+---------
 at     | date |           | not null | 
 kind   | text |           |          | 
Partition key: RANGE (at)
Number of partitions: 2 (Use \d+ to list them.)
```

```console runnable
$ psql -X -c "\d+ app.events"
                                    Partitioned table "app.events"
 Column | Type | Collation | Nullable | Default | Storage  | Compression | Stats target | Description 
--------+------+-----------+----------+---------+----------+-------------+--------------+-------------
 at     | date |           | not null |         | plain    |             |              | 
 kind   | text |           |          |         | extended |             |              | 
Partition key: RANGE (at)
Not-null constraints:
    "events_at_not_null" NOT NULL "at"
Partitions: app.events_2025 FOR VALUES FROM ('2025-01-01') TO ('2026-01-01'),
            app.events_2026 FOR VALUES FROM ('2026-01-01') TO ('2027-01-01')
```

```console runnable
$ psql -X -c "\d app.events_2026"
            Table "app.events_2026"
 Column | Type | Collation | Nullable | Default 
--------+------+-----------+----------+---------
 at     | date |           | not null | 
 kind   | text |           |          | 
Partition of: app.events FOR VALUES FROM ('2026-01-01') TO ('2027-01-01')
```

The parent without the plus gives the partition key and a count, and tells you to use the plus for the list; with the plus it gives every partition with its bounds, which on a table with four hundred partitions is a lot of output and still the right answer. A partition on its own describes as the table it is, with one extra line naming its parent and its bounds. And the listing command for partitioned relations takes a pattern like everything else, which is why a bare one in this database would have printed nothing.

## The letters nobody uses until they do

The rest of the family is a long tail. These are worth one reading each, not to memorise, but so that you recognise the shape of the answer when you need it.

```console runnable
$ psql -X -c "\dy"
                        List of event triggers
   Name   |      Event      |  Owner  | Enabled |   Function   | Tags 
----------+-----------------+---------+---------+--------------+------
 ddl_note | ddl_command_end | learner | enabled | app.note_ddl | 
(1 row)
```

```console runnable
$ psql -X -c "\dX"
                 List of extended statistics
 Schema | Name | Definition | Ndistinct | Dependencies | MCV 
--------+------+------------+-----------+--------------+-----
(0 rows)
```

```console runnable
$ psql -X -c "\dx"
                          List of installed extensions
  Name   | Version | Default version |   Schema   |         Description          
---------+---------+-----------------+------------+------------------------------
 plpgsql | 1.0     | 1.0             | pg_catalog | PL/pgSQL procedural language
(1 row)
```

```console runnable
$ psql -X -c "\dA"
List of access methods
  Name  | Type  
--------+-------
 brin   | Index
 btree  | Index
 gin    | Index
 gist   | Index
 hash   | Index
 heap   | Table
 spgist | Index
(7 rows)
```

```console runnable
$ psql -X -c "\dL"
                     List of languages
  Name   |  Owner  | Trusted |         Description          
---------+---------+---------+------------------------------
 plpgsql | learner | t       | PL/pgSQL procedural language
(1 row)
```

An event trigger, an extended statistics object, the installed extensions, the access methods the build supports and the procedural languages that are loaded. Four of those five are things you cannot see from any table's description, the first of them being the subject of the module on [[event-triggers-and-rules]], and the extension listing in particular is the first thing to read on an inherited database, as the module on [[extensions]] argues at more length, because it tells you which of the behaviour you are about to be surprised by is not core Postgres at all.

Two of these commands report an empty answer in a different shape from the ones above, which is worth seeing once.

```console runnable
$ psql -X -c "\dew"
   List of foreign-data wrappers
 Name | Owner | Handler | Validator 
------+-------+---------+-----------
(0 rows)
```

```console runnable
$ psql -X -c "\dl"
      Large objects
 ID | Owner | Description 
----+-------+-------------
(0 rows)
```

A header and a count rather than a sentence. These commands are the ones that never had a did-not-find message added, so an empty family looks like an empty query result. Nothing is wrong, and a script that greps for the sentence will not find it here.

## Privileges

The privilege listing is one command with two names, and the module on [[roles-and-security]] is where it is read in anger. It belongs in this lesson as a member of the family.

```console runnable
$ psql -X -c "\z app.items"
                                Access privileges
 Schema | Name  | Type  |    Access privileges     | Column privileges | Policies 
--------+-------+-------+--------------------------+-------------------+----------
 app    | items | table | learner=arwdDxtm/learner+|                   | 
        |       |       | app=r/learner            |                   | 
(1 row)
```

```console runnable
$ psql -X -c "\dp app.orders"
                                       Access privileges
 Schema |  Name  | Type  | Access privileges | Column privileges |          Policies           
--------+--------+-------+-------------------+-------------------+-----------------------------
 app    | orders | table |                   | id:              +| own_rows (r):              +
        |        |       |                   |   app=r/learner  +|   (u): ((qty)::integer > 0)
        |        |       |                   | qty:             +| 
        |        |       |                   |   app=r/learner   | 
(1 row)
```

Three columns, three kinds of grant: the table's own access control list, the grants made on individual columns, and the policies. The second table has no table-level grants at all and two column-level ones, which is the arrangement that lesson built, and it is the only description in psql where a column-level grant is visible.

## Getting the SQL back out

Everything above is a reading by eye. The moment the same question has to be answered every morning by something that is not you, the description is no longer what you want: you want the query behind it. psql will hand it over.

```console runnable
$ psql -X -E -c "\dn app"
/******** QUERY *********/
SELECT n.nspname AS "Name",
  pg_catalog.pg_get_userbyid(n.nspowner) AS "Owner"
FROM pg_catalog.pg_namespace n
WHERE n.nspname OPERATOR(pg_catalog.~) '^(app)$' COLLATE pg_catalog.default
ORDER BY 1;
/************************/

/******** QUERY *********/
SELECT pubname 
FROM pg_catalog.pg_publication p
     JOIN pg_catalog.pg_publication_namespace pn ON p.oid = pn.pnpubid
     JOIN pg_catalog.pg_namespace n ON n.oid = pn.pnnspid 
WHERE n.nspname = 'app'
ORDER BY 1
/************************/

List of schemas
 Name |  Owner  
------+---------
 app  | learner
(1 row)
```

The option is a capital E, it prints every query the client sends before sending it, and it is the single most useful thing in this lesson. The query it printed is the whole of `\dn`: a select over `pg_namespace`, with the pattern compiled into a regular expression in the where clause, every name schema-qualified and every operator spelled out with `OPERATOR(pg_catalog.~)` so that the query cannot be broken by a hostile search path. That last habit is worth copying.

There is a second query under the first, which is psql asking whether any publication includes the schema. One meta-command is not necessarily one query, which is worth knowing before using a query count as a measurement.

Inside a session the same thing is a variable rather than an option.

```console runnable
$ printf '%s\n' '\set ECHO_HIDDEN on' '\dy' | psql -X
/******** QUERY *********/
SELECT evtname as "Name", evtevent as "Event", pg_catalog.pg_get_userbyid(e.evtowner) as "Owner",
 case evtenabled when 'O' then 'enabled'  when 'R' then 'replica'  when 'A' then 'always'  when 'D' then 'disabled' end as "Enabled",
 e.evtfoid::pg_catalog.regproc as "Function", pg_catalog.array_to_string(array(select x from pg_catalog.unnest(evttags) as t(x)), ', ') as "Tags"
FROM pg_catalog.pg_event_trigger e ORDER BY 1
/************************/

                        List of event triggers
   Name   |      Event      |  Owner  | Enabled |   Function   | Tags 
----------+-----------------+---------+---------+--------------+------
 ddl_note | ddl_command_end | learner | enabled | app.note_ddl | 
(1 row)
```

That query is the answer to the question how do I find the event triggers in SQL, and it took no documentation to find. Lifting it out and keeping only the parts you want is then mechanical.

```console runnable
$ psql -X -c "select evtname, evtevent, evtenabled from pg_event_trigger order by 1"
 evtname  |    evtevent     | evtenabled 
----------+-----------------+------------
 ddl_note | ddl_command_end | O
(1 row)
```

The two readings agree, except that the hand-written one prints the stored letter where psql prints a word, because the case expression that turns `O` into `enabled` was part of what the client was doing for you. That is the pattern for every query of the kind the module on [[monitoring]] is full of: take the generated query, keep the columns you need, and keep or drop the presentation logic deliberately.

There are also two variables that take presentation away, and they exist for the server's own test suite rather than for people.

```console runnable
$ psql -X -c "\d+ app.items" | grep -c "Access method"
1
```

```console runnable
$ printf '%s\n' '\set HIDE_TABLEAM on' '\d+ app.items' | psql -X | grep -c "Access method"
0
```

With `HIDE_TABLEAM` set, the access method line is gone. Its companion `HIDE_TOAST_COMPRESSION` does the same for the compression column. They are in the lesson for one reason: if a description you are reading is missing a line that the documentation says is there, a startup file setting one of these is the explanation, and the last lesson of this module is about that file.

## When nothing matches

Two kinds of nothing are worth telling apart, because they differ in the only way a script can see.

```console runnable
$ psql -X -c "\d app.nosuch"
Did not find any relation named "app.nosuch".
```

```console runnable
$ psql -X -c "\d app.nosuch" > /dev/null 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ psql -X -c "\dt app.nosuch"
Did not find any tables named "app.nosuch".
```

```console runnable
$ psql -X -c "\dt app.nosuch" > /dev/null 2>&1; echo "exit $?"
exit 0
```

The same missing name, described two ways, with two different exit statuses. Asking to describe one object that does not exist is an error and the client exits one. Asking for a listing that matched nothing is not an error and the client exits zero, because an empty list is a perfectly good answer to a question about a set. The previous lesson measured the second half of that pair; the first half is the reason a script can use `\d` as an existence test and cannot use `\dt` for the same job.

Two pattern readings belong here as a reminder rather than as news, since the previous lesson went through the rules.

```console runnable
$ psql -X -c "\dt app.ITEMS"
          List of tables
 Schema | Name  | Type  |  Owner  
--------+-------+-------+---------
 app    | items | table | learner
(1 row)
```

```console runnable
$ psql -X -c "\dt \"app\".\"items\""
          List of tables
 Schema | Name  | Type  |  Owner  
--------+-------+-------+---------
 app    | items | table | learner
(1 row)
```

Unquoted text folds to lower case, so a pattern typed in capitals finds a lower-case name; double quotes mean the identifier exactly as written, and both halves of a qualified name can be quoted separately.

## What a role with no privileges sees

One last reading, because it is the thing to remember from this lesson when you are writing a review rather than operating a database.

```console runnable
$ psql -X -U app -c "\d app.items" | head -12
                                 Table "app.items"
 Column  |     Type      | Collation | Nullable |              Default              
---------+---------------+-----------+----------+-----------------------------------
 id      | integer       |           | not null | nextval('items_id_seq'::regclass)
 sku     | text          |           | not null | 
 price   | numeric(10,2) |           | not null | 0
 note    | text          |           |          | 
 status  | status        |           | not null | 'new'::status
 created | date          |           | not null | CURRENT_DATE
Indexes:
    "items_pkey" PRIMARY KEY, btree (id)
    "items_lower_sku_idx" btree (lower(sku))
```

```console runnable
$ psql -X -U app -c "\dp app.orders"
                                       Access privileges
 Schema |  Name  | Type  | Access privileges | Column privileges |          Policies           
--------+--------+-------+-------------------+-------------------+-----------------------------
 app    | orders | table |                   | id:              +| own_rows (r):              +
        |        |       |                   |   app=r/learner  +|   (u): ((qty)::integer > 0)
        |        |       |                   | qty:             +| 
        |        |       |                   |   app=r/learner   | 
(1 row)
```

The role `app` holds select on one table and two columns of another. It can describe the table completely: every column, every index, every constraint, the trigger, and the policy. It could describe a table it holds nothing at all on just as fully. The describing commands read catalogs that are readable by every role that can connect, as the schema lesson of the module on [[roles-and-security]] measured, and psql adds no filtering of its own. A description is not a privilege boundary, and in Postgres there is no setting that makes it one.

## The same job in MySQL

MySQL answers all of these questions and not one of the answers is a client command. Describing is SQL there, which has three consequences, and it is worth meeting them in that order.

```console runnable
$ mysql shopd -t -e "describe Items"
+-------+---------------+------+-----+---------+----------------+
| Field | Type          | Null | Key | Default | Extra          |
+-------+---------------+------+-----+---------+----------------+
| ID    | int           | NO   | PRI | NULL    | auto_increment |
| Sku   | varchar(20)   | NO   | UNI | NULL    |                |
| price | decimal(10,2) | YES  |     | 0.00    |                |
+-------+---------------+------+-----+---------+----------------+
```

That is a statement, not a meta-command. It is parsed by the server, it can be prepared, it appears in the general log, and it is checked against privileges, all of which the Postgres equivalent is not. What it gives back is six columns per column: the name, the type as the server stores it, whether nulls are allowed, which keys the column takes part in reduced to three letters, the default, and anything else the server wants to say, which for this column is the auto-increment property.

The description that matters more is the one that prints a statement.

```console runnable
$ mysql shopd -t -e "show create table Items\G" | sed -n '1,20p'
*************************** 1. row ***************************
       Table: Items
Create Table: CREATE TABLE `Items` (
  `ID` int NOT NULL AUTO_INCREMENT,
  `Sku` varchar(20) NOT NULL,
  `price` decimal(10,2) DEFAULT '0.00',
  PRIMARY KEY (`ID`),
  UNIQUE KEY `sku_uq` (`Sku`)
) ENGINE=InnoDB AUTO_INCREMENT=3 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
```

This is the MySQL answer to `\d` and to `\sv` and to `\sf` at once, and it is better than all three for one job, which is recreating the table somewhere else. It is also the first measurement in the lesson about what a server keeps. The table was created with three spaces between the words and a lower-case `auto_increment`; what comes back has one space, capitals, backticks around every name, the engine, the current auto-increment counter and the character set and collation, none of which were typed. MySQL did not store the statement. It stored the table and wrote a new statement to describe it.

Two more readings fill in what the first one left out.

```console runnable
$ mysql shopd -t -e "show full columns from Items" | sed -n '1,8p'
+-------+---------------+--------------------+------+-----+---------+----------------+---------------------------------+---------+
| Field | Type          | Collation          | Null | Key | Default | Extra          | Privileges                      | Comment |
+-------+---------------+--------------------+------+-----+---------+----------------+---------------------------------+---------+
| ID    | int           | NULL               | NO   | PRI | NULL    | auto_increment | select,insert,update,references |         |
| Sku   | varchar(20)   | utf8mb4_0900_ai_ci | NO   | UNI | NULL    |                | select,insert,update,references |         |
| price | decimal(10,2) | NULL               | YES  |     | 0.00    |                | select,insert,update,references |         |
+-------+---------------+--------------------+------+-----+---------+----------------+---------------------------------+---------+
```

```console runnable
$ mysql shopd -t -e "select index_name, seq_in_index, column_name, non_unique from information_schema.statistics where table_schema = 'shopd' and table_name = 'Items' order by index_name, seq_in_index"
+------------+--------------+-------------+------------+
| INDEX_NAME | SEQ_IN_INDEX | COLUMN_NAME | NON_UNIQUE |
+------------+--------------+-------------+------------+
| PRIMARY    |            1 | ID          |          0 |
| sku_uq     |            1 | Sku         |          0 |
+------------+--------------+-------------+------------+
```

The full form of the column listing adds the collation, the privileges the connected account holds on that column, and the comment. For indexes there is a statement of its own, `show index`, whose output includes a cardinality estimate that changes as the table changes; the reading above goes to `information_schema` instead, which is the same information in a form you can filter and join, and the right habit for anything that will end up in a script.

A foreign key is in both places.

```console runnable
$ mysql shopd -t -e "show create table orders\G" | grep -i -E "foreign key|key .item"
  KEY `item_idx` (`item_id`),
  CONSTRAINT `orders_item_fk` FOREIGN KEY (`item_id`) REFERENCES `Items` (`ID`) ON DELETE CASCADE
```

```console runnable
$ mysql shopd -t -e "select constraint_name, column_name, referenced_table_name, referenced_column_name from information_schema.key_column_usage where table_schema = 'shopd' and referenced_table_name is not null"
+-----------------+-------------+-----------------------+------------------------+
| CONSTRAINT_NAME | COLUMN_NAME | REFERENCED_TABLE_NAME | REFERENCED_COLUMN_NAME |
+-----------------+-------------+-----------------------+------------------------+
| orders_item_fk  | item_id     | Items                 | ID                     |
+-----------------+-------------+-----------------------+------------------------+
```

The created statement holds the constraint as it would be written; the information schema holds it as rows, one per column of the key, with the referenced table and column in their own columns. The second is the one to use when the question is which tables point at this one, because it is a query and can have a where clause.

The pattern language is different too, and the difference is the one the previous lesson warned about from the other side.

```console runnable
$ mysql shopd -t -e "show columns from Items like 'S%'"
+-------+-------------+------+-----+---------+-------+
| Field | Type        | Null | Key | Default | Extra |
+-------+-------------+------+-----+---------+-------+
| Sku   | varchar(20) | NO   | UNI | NULL    |       |
+-------+-------------+------+-----+---------+-------+
```

In MySQL the pattern after `like` is a LIKE pattern, so the per cent sign is the wildcard and the asterisk is not. This is the opposite of the psql rule, in the one place where the two clients look most alike.

```console runnable
$ mysql shopd -t -e "show triggers"
```

An empty result from a statement prints nothing at all, with no header and no count, which is the shape of every empty MySQL result and not special to describing.

Then the consequence that matters for a review. Because describing is SQL, it is subject to privileges.

```console runnable
$ mysql shopd -NB -e "select count(*) from information_schema.columns where table_schema = 'shopd'"
6
```

```console runnable
$ MYSQL_PWD=labpass mysql -u nodesc shopd -t -e "describe Items" 2>&1
ERROR 1044 (42000): Access denied for user 'nodesc'@'localhost' to database 'shopd'
```

```console runnable
$ MYSQL_PWD=labpass mysql -u nodesc -NB -e "select count(*) from information_schema.columns where table_schema = 'shopd'"
0
```

```console runnable
$ MYSQL_PWD=labpass mysql -u nodesc -NB -e "select count(*) from information_schema.tables where table_schema = 'shopd'"
0
```

An account with no privilege on the database cannot describe a table in it, and is refused before the statement is parsed. The information schema does not refuse; it filters, and returns zero rows for a database it may not see, which makes an empty count ambiguous in exactly the way the Postgres catalog never is. The comparison is the whole of the difference between the two clients: in Postgres a description is a client feature over a public catalog, so everybody sees everything and no account can be prevented from enumerating your schema; in MySQL a description is a privileged statement, so an account sees what it is allowed to and a reviewer reading the catalog as the wrong account gets a quietly incomplete answer.

## And in SQLite

SQLite describes with dot-commands, which are the shell's own and therefore closer to psql than to MySQL, and it has one property neither of the others has.

```console runnable
$ sqlite3 shop.db ".schema Items"
CREATE TABLE Items ( id INTEGER primary key, Sku text NOT NULL, price real default 0 );
CREATE UNIQUE INDEX items_sku_uq on Items (Sku);
```

That is the statement as it was typed, complete with the lower-case `primary key`, the spacing inside the parentheses and the type names as written. SQLite stores the text of the statement that created the object and hands it back. Only the first two words were normalised, and the terminating semicolon is added by the shell rather than stored, which the last reading in this lesson proves.

```console runnable
$ sqlite3 shop.db ".schema"
CREATE TABLE Items ( id INTEGER primary key, Sku text NOT NULL, price real default 0 );
CREATE UNIQUE INDEX items_sku_uq on Items (Sku);
CREATE TABLE orders (id integer primary key, item_id int references Items(id), qty int default 1);
```

Without an argument it prints every object in the file, in creation order, which on a small database is the fastest way to see everything at once and has no equivalent in either of the other two clients.

The pragmas are the structured form, and they are queries rather than text.

```console runnable
$ sqlite3 shop.db "pragma table_info(Items)"
0|id|INTEGER|0||1
1|Sku|TEXT|1||0
2|price|REAL|0|0|0
```

```console runnable
$ sqlite3 shop.db "pragma table_list"
main|orders|table|3|0|0
main|Items|table|3|0|0
main|sqlite_schema|table|5|0|0
temp|sqlite_temp_schema|table|5|0|0
```

The column listing gives the ordinal, the name, the declared type, whether nulls are refused, the default and whether the column is part of the primary key, and the table listing gives one row per table in every attached schema including the shell's own temporary one and the schema table itself. Neither mentions an index or a foreign key, which is why there are more pragmas.

```console runnable
$ sqlite3 shop.db ".indexes Items"
items_sku_uq
```

```console runnable
$ sqlite3 shop.db "pragma index_list(Items)"
0|items_sku_uq|1|c|0
```

```console runnable
$ sqlite3 shop.db "pragma index_info(items_sku_uq)"
0|1|Sku
```

```console runnable
$ sqlite3 shop.db "pragma foreign_key_list(orders)"
0|0|Items|item_id|id|NO ACTION|NO ACTION|NONE
```

The index list gives the indexes of a table with a flag for unique and a letter for where the index came from, with `c` meaning somebody created it; the index info gives its columns; and the foreign key list gives one row per key with both actions spelled out, which here are the defaults because the reference was written without any.

The two endings are the ones to remember.

```console runnable
$ sqlite3 shop.db ".schema nosuch"; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 shop.db "select sql from sqlite_master where name = 'Items'"
CREATE TABLE Items ( id INTEGER primary key, Sku text NOT NULL, price real default 0 )
```

A dot-command whose pattern matched nothing prints nothing and exits zero, which is psql's rule for a listing rather than its rule for a single object. And the schema table holds exactly what the shell printed, minus the semicolon, which is the proof that the text was stored rather than rebuilt. That one property is why a SQLite file can be read by a program that knows no SQL at all, and why a comment inside a create statement survives in SQLite and is lost in both of the others.

## What to remember

A meta-command of the describing family is a query over the catalog that psql wrote for you, so everything in this lesson is available in SQL and the capital E option is how you get it.

`\d` on a table prints up to eight groups: the columns, the indexes, the check constraints, the foreign keys it declares, the foreign keys that point at it, the statistics objects, the triggers and the policies.

An index listed as a primary key or a unique constraint cannot be dropped on its own; one listed as a plain btree can.

A foreign key reads differently on its two tables, and a cascade shows on both, which makes a description the fastest way to see what a delete will take with it.

The trigger group hides the triggers the server created for foreign keys, so a trigger count from the catalog will not match the description.

The plus means something different for every kind: for a table four more columns and the access method, for a view its definition, for an index and a listing its size, for a type its elements, and for a function its volatility and security properties.

A comment is invisible without the plus, which is the most common reason somebody says the database has no documentation.

A partitioned table reports no storage and no access method because it has none; an empty unlogged table reports sixteen kilobytes because of the fork that resets it.

The capital S turns off the system filter, and the filter is only on when you gave no pattern, so a pattern makes the S unnecessary.

A listing with no pattern only searches the search path, which is why a bare listing of partitioned tables in this lesson would have come back empty.

The did-not-find message goes to standard error, so a pipeline sees an empty listing rather than a sentence.

Describing one object that does not exist exits one; a listing that matched nothing exits zero.

`\sv`, `\sf` and `\sf+` give you the text rather than the description, and the plus numbers the body lines so that they line up with the line numbers in an error.

The describing commands read catalogs that every role can read, so a description is never a privilege boundary in Postgres.

In MySQL every one of these questions is a statement, which means it is logged, it can be prepared, and it is refused or silently filtered by privileges.

`show create table` proves that MySQL stores the table rather than the statement, because what comes back is not what was typed.

In SQLite `.schema` proves the opposite, because the text of the create statement is stored verbatim and handed back.

The pattern after MySQL's `like` is a LIKE pattern and the pattern after a psql `\d` is not, which is the one place where the two clients look alike and behave oppositely.

```quiz
id: do-q1
question: A foreign key is declared once. Where does it appear in psql's descriptions?
options:
  - text: On both tables, worded differently, and the cascade shows on both
    correct: true
    explain: The child lists it under foreign-key constraints and names what it points at, while the parent lists it under referenced by and names what points at it.
  - text: Only on the table that declares it, since that is where the constraint lives
    why: The parent's description has a referenced-by group naming the same constraint.
  - text: Only on the table it points at, since that is the one being protected
    why: The child names it too, under its own foreign-key constraints group.
  - text: On neither, since a constraint is not part of a table description
    why: Both descriptions print it, and the check constraints appear in their own group as well.
```

```quiz
id: do-q2
question: A table has one trigger you created and a foreign key that cascades. What does the trigger group of its description list?
options:
  - text: Only the trigger you created, because psql filters out the ones the server made
    correct: true
    explain: The catalog holds three triggers for that table, two of them internal referential integrity triggers with generated names, and the description shows one.
  - text: All three, with the internal ones marked as internal
    why: The description has no such marking, and the internal triggers are not printed at all.
  - text: Only the internal ones, since the server owns the table's integrity
    why: It is the other way round, and the trigger you created is the only one listed.
  - text: None of them, because triggers need the plus variant
    why: The trigger group is in the short form, and the plus adds nothing to it.
```

```quiz
id: do-q3
question: What does the plus add to the description of a view?
options:
  - text: The view definition, rendered back from the parse tree
    correct: true
    explain: Without the plus a view description is a column table and nothing else, which is why the plus is worth typing on a view almost every time.
  - text: The text of the create statement exactly as it was typed
    why: Nothing in Postgres stores that text, and the definition printed has explicit casts the author did not write.
  - text: The size of the view on disk
    why: A view has no storage, and the size column belongs to the listing forms.
  - text: The privileges on the view
    why: Those come from the privilege listing, which is its own command.
```

```quiz
id: do-q4
question: You run the table listing with a pattern naming a system catalog, without the capital S. What happens?
options:
  - text: The catalog is listed, because a pattern turns the system filter off by itself
    correct: true
    explain: The counts for the pattern with and without the S are identical, since psql only hides system objects when you have given it no pattern at all.
  - text: Nothing is listed, because only the capital S can show a system object
    why: The measured count with a pattern and no S is the same as the count with the S.
  - text: Nothing is listed, and the command exits one
    why: A listing that matched nothing exits zero, and this one matched.
  - text: The catalog is listed only if pg_catalog is on the search path explicitly
    why: It is always implicitly on the path, and it was on the path in the reading where the bare listing came back empty.
```

```quiz
id: do-q5
question: A bare listing of partitioned tables in a database that has one comes back empty. Why?
options:
  - text: The table's schema is not on the search path, and a listing with no pattern only searches the path
    correct: true
    explain: The same command with a pattern naming the schema finds the table, which is the rule the previous lesson measured for every describing command.
  - text: Partitioned tables need the capital S to be listed
    why: They are not system objects, and the S has nothing to do with this.
  - text: The partitions hide the parent from the listing
    why: The parent is listed in its own right once the pattern reaches its schema.
  - text: The listing only shows partitioned indexes
    why: It shows both, and the type column says which is which.
```

```quiz
id: do-q6
question: A script needs to know whether one table exists. Which psql behaviour makes that possible?
options:
  - text: Describing a single object that does not exist exits one, while a listing that matched nothing exits zero
    correct: true
    explain: The same missing name gives exit one from the single-object form and exit zero from the listing form, so only the first can be used as a test.
  - text: Both forms exit one, so either can be used
    why: The listing form exits zero, because an empty list is a valid answer about a set.
  - text: Both forms exit zero, so neither can be used
    why: The single-object form exits one, which is the measurement that makes the test possible.
  - text: The message can be counted on standard output
    why: The did-not-find message goes to standard error, so a pipeline counts nothing at all.
```

```quiz
id: do-q7
question: You want the catalog query behind a describing command. What gives it to you?
options:
  - text: The capital E option, or the same thing set as a variable inside a session
    correct: true
    explain: It prints every query the client is about to send, schema-qualified and with the pattern already compiled into a regular expression.
  - text: Statement logging on the server, which is the only place the query exists
    why: The client prints it before sending, which needs no server setting and no log access.
  - text: The question mark command, which documents each command's query
    why: That lists the commands and their arguments, with nothing about the SQL they send.
  - text: Nothing, since the queries are compiled into the binary and not recoverable
    why: They are printed verbatim on request, which is how a monitoring query of this shape is usually written.
```

```quiz
id: do-q8
question: A MySQL table was created with three spaces between the words and lower-case keywords. What does the created-table statement give back?
options:
  - text: A new statement the server wrote, with canonical spelling and the engine and charset it chose
    correct: true
    explain: MySQL stored the table rather than the statement, so what comes back describes the table and is not what anybody typed.
  - text: The statement exactly as it was typed, which is what the server stored
    why: The spacing, the capitalisation and the added engine clause all prove otherwise.
  - text: An error, because the statement was not valid SQL
    why: It was valid, it ran, and the table exists.
  - text: The statement as typed, with the engine clause appended
    why: The words themselves were rewritten too, not only extended.
```

```quiz
id: do-q9
question: What is true of a description in Postgres that is not true of one in MySQL?
options:
  - text: It is a client feature over catalogs every role can read, so no account can be stopped from enumerating a schema
    correct: true
    explain: The role holding select on one table described it completely, and in MySQL the account with no privilege on the database was refused before the statement was parsed.
  - text: It is slower, because the client has to build the query
    why: The query is a constant in the client and the work is the same select either way.
  - text: It is filtered by privilege, which is why a reviewer must use a superuser
    why: That is the MySQL behaviour, and the Postgres catalogs the description reads are readable by every role that can connect.
  - text: It cannot be reproduced in SQL
    why: It is SQL already, and the capital E option prints it.
```

```task
id: do-anatomy
title: The groups of one description
folder: /home/learner/lab/do-anatomy
timeout: 300
setup: |
  mkdir -p /home/learner/lab/do-anatomy
  rm -f /home/learner/lab/do-anatomy/groups.txt /home/learner/lab/do-anatomy/plus.txt /home/learner/lab/do-anatomy/sides.txt /home/learner/lab/do-anatomy/hidden.txt
goal: |
  Build a cluster on port 6043 whose socket lives in the task folder. Create a schema called s holding a table called parent with an integer primary key and a text column, and a table called child with an integer primary key, a not-null column called pid referencing parent on delete cascade, and a not-null integer column called n defaulting to one with a check that it is positive. Give child a comment, a trigger function called touch that returns its new row unchanged, and a row-level before-update trigger called child_touch that calls it.

  Then produce four files:

  1. `groups.txt` -- the group headings that the description of child prints, one per line and in the order they appear
  2. `plus.txt` -- two numbers, the line count of the description of child and the line count of the same description with the plus
  3. `sides.txt` -- two lines, the foreign key as the child's description words it and then as the parent's description words it, each with its leading spaces removed
  4. `hidden.txt` -- one line holding the number of internal triggers on child and the number the description shows, in that order

  A group heading is the only kind of line in a description that ends with a colon.
hints:
  - 'A heading is a line ending in a colon, and grep can anchor a pattern to the end of a line.'
  - 'The two line counts go into one file, so the second command appends rather than writes.'
  - 'Each foreign-key line is the line after its heading, so a grep with one line of context and a tail will get it.'
  - 'The catalog column that marks a trigger the server created is tgisinternal, and a filtered count over pg_trigger will give both numbers at once.'
solution: |
  cd /home/learner/lab/do-anatomy
  rm -f groups.txt plus.txt sides.txt hidden.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6043" "unix_socket_directories = '/home/learner/lab/do-anatomy'" "listen_addresses = ''" "log_min_messages = warning" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/do-anatomy
  export PGPORT=6043
  export PGDATABASE=postgres
  psql -w -X -q -c "create schema s"
  psql -w -X -q -c "create table s.parent (id int primary key, tag text)"
  psql -w -X -q -c "create table s.child (id int primary key, pid int not null references s.parent(id) on delete cascade, n int not null default 1 check (n > 0))"
  psql -w -X -q -c "comment on table s.child is 'the child rows'"
  psql -w -X -q -c "create function s.touch() returns trigger language plpgsql as 'begin return new; end'"
  psql -w -X -q -c "create trigger child_touch before update on s.child for each row execute function s.touch()"
  psql -w -X -c "\d s.child" | grep ":$" > groups.txt
  psql -w -X -c "\d s.child" | wc -l > plus.txt
  psql -w -X -c "\d+ s.child" | wc -l >> plus.txt
  psql -w -X -c "\d s.child" | grep -A 1 "Foreign-key constraints" | tail -1 | sed 's/^ *//' > sides.txt
  psql -w -X -c "\d s.parent" | grep -A 1 "Referenced by" | tail -1 | sed 's/^ *//' >> sides.txt
  psql -w -X -tAc "select count(*) filter (where tgisinternal) as internal, count(*) filter (where not tgisinternal) as shown from pg_trigger where tgrelid = 's.child'::regclass" > hidden.txt
checks:
  - name: "four groups under the columns"
    run: cd /home/learner/lab/do-anatomy && test -s groups.txt && cat groups.txt
    expect: |
      Indexes:
      Check constraints:
      Foreign-key constraints:
      Triggers:
  - name: "and what the plus adds to them"
    run: cd /home/learner/lab/do-anatomy && test -s plus.txt && cat plus.txt
    expect: |
      15
      20
  - name: "one key, two wordings"
    run: cd /home/learner/lab/do-anatomy && test -s sides.txt && cat sides.txt
    expect: |
      "child_pid_fkey" FOREIGN KEY (pid) REFERENCES s.parent(id) ON DELETE CASCADE
      TABLE "s.child" CONSTRAINT "child_pid_fkey" FOREIGN KEY (pid) REFERENCES s.parent(id) ON DELETE CASCADE
  - name: "the triggers the description leaves out"
    run: cd /home/learner/lab/do-anatomy && test -s hidden.txt && cat hidden.txt
    expect: |
      2|1
```

```task
id: do-kinds
title: A letter per kind, and the filter
folder: /home/learner/lab/do-kinds
timeout: 300
setup: |
  mkdir -p /home/learner/lab/do-kinds
  rm -f /home/learner/lab/do-kinds/kinds.txt /home/learner/lab/do-kinds/sysfilter.txt /home/learner/lab/do-kinds/source.txt /home/learner/lab/do-kinds/exits.txt
goal: |
  Build a cluster on port 6045 whose socket lives in the task folder. Create a schema called s holding a table called a with a serial primary key and a unique text column called sku, a table called b with an integer primary key, a view called v selecting the id of a, and a function called twice taking an integer and returning twice it.

  Then produce four files:

  1. `kinds.txt` -- four numbers, one per line, counting the rows the listings for tables, indexes, sequences and views return for that schema, in that order
  2. `sysfilter.txt` -- three numbers, one per line, counting the pg_catalog rows returned by the bare table listing, then by the table listing with a pattern matching catalog names beginning pg_cl, then by the same pattern with the capital S
  3. `source.txt` -- the source of the function, as the command that prints a function's text gives it
  4. `exits.txt` -- two lines, the exit status of describing one object in that schema that does not exist, and the exit status of a table listing with a pattern naming the same missing object

  Every row of a listing in that schema begins with a space, the schema name and another space, which is enough to count them.
hints:
  - 'The four letters for tables, indexes, sequences and views are t, i, s and v, and a count of matching lines is grep with its count option.'
  - 'A row of a listing for the schema s starts with a space, the letter s and a space, and a row for a system catalog starts with a space and pg_catalog.'
  - 'The bare listing prints its message on standard error, so a count over its standard output is a count of nothing.'
  - 'The exit status of the last command is in the question mark variable, and each status has to be written on the same line as the command that produced it.'
solution: |
  cd /home/learner/lab/do-kinds
  rm -f kinds.txt sysfilter.txt source.txt exits.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6045" "unix_socket_directories = '/home/learner/lab/do-kinds'" "listen_addresses = ''" "log_min_messages = warning" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/do-kinds
  export PGPORT=6045
  export PGDATABASE=postgres
  psql -w -X -q -c "create schema s"
  psql -w -X -q -c "create table s.a (id serial primary key, sku text unique)"
  psql -w -X -q -c "create table s.b (id int primary key)"
  psql -w -X -q -c "create view s.v as select id from s.a"
  psql -w -X -q -c "create function s.twice(n int) returns int language sql as 'select n * 2'"
  psql -w -X -c "\dt s.*" | grep -c "^ s " > kinds.txt
  psql -w -X -c "\di s.*" | grep -c "^ s " >> kinds.txt
  psql -w -X -c "\ds s.*" | grep -c "^ s " >> kinds.txt
  psql -w -X -c "\dv s.*" | grep -c "^ s " >> kinds.txt
  psql -w -X -c "\dt" | grep -c "^ pg_catalog " > sysfilter.txt
  psql -w -X -c "\dt pg_cl*" | grep -c "^ pg_catalog " >> sysfilter.txt
  psql -w -X -c "\dtS pg_cl*" | grep -c "^ pg_catalog " >> sysfilter.txt
  psql -w -X -c "\sf s.twice" > source.txt
  psql -w -X -c "\d s.nosuch" > /dev/null 2>&1; echo "exit $?" > exits.txt
  psql -w -X -c "\dt s.nosuch" > /dev/null 2>&1; echo "exit $?" >> exits.txt
checks:
  - name: "one count per kind"
    run: cd /home/learner/lab/do-kinds && test -s kinds.txt && cat kinds.txt
    expect: |
      2
      3
      1
      1
  - name: "the filter is only on without a pattern"
    run: cd /home/learner/lab/do-kinds && test -s sysfilter.txt && cat sysfilter.txt
    expect: |
      0
      1
      1
  - name: "the text rather than the description"
    run: cd /home/learner/lab/do-kinds && test -s source.txt && cat source.txt
    expect: |
      CREATE OR REPLACE FUNCTION s.twice(n integer)
       RETURNS integer
       LANGUAGE sql
      AS $function$select n * 2$function$
  - name: "two kinds of nothing"
    run: cd /home/learner/lab/do-kinds && test -s exits.txt && cat exits.txt
    expect: |
      exit 1
      exit 0
```

```task
id: do-sql
title: The query behind the command, in three engines
folder: /home/learner/lab/do-sql
timeout: 300
setup: |
  mkdir -p /home/learner/lab/do-sql
  rm -f /home/learner/lab/do-sql/query.txt /home/learner/lab/do-sql/own.txt /home/learner/lab/do-sql/mysqlddl.txt /home/learner/lab/do-sql/sqlite.txt
goal: |
  Build a cluster on port 6046 whose socket lives in the task folder, and create a schema called s in it. Then take the same question to all three engines.

  Produce four files:

  1. `query.txt` -- every line beginning with the word FROM and a catalog name, taken from the queries psql prints when it is asked to show them and is then given the schema listing with a pattern naming s
  2. `own.txt` -- two lines, the name that a query of your own over pg_namespace returns for that schema, and the number of rows the schema listing returns for the same pattern
  3. `mysqlddl.txt` -- two lines proving that MySQL rewrote a statement, being the opening words of the created-table statement for a table created as Thing with three spaces between the words and two columns, with the backticks deleted, and then the engine clause that nobody typed
  4. `sqlite.txt` -- the schema of the same table created the same way in a SQLite file, which is one line

  Create the MySQL table in a database called dosql and drop that database first so the task can be run twice. The MySQL table takes a not-null integer column called ID and a short varchar called Note, and the SQLite table takes the same two.
hints:
  - 'The option that prints the queries psql is about to send is a capital E, and it goes before the command option.'
  - 'A schema listing is the letter n, and it takes a pattern like every other listing.'
  - 'Deleting a character without typing it is tr with its delete option and an octal escape, and the octal for a backtick is 140.'
  - 'A SQLite file prints one object schema with the dot command whose name is the word schema, given the table name.'
solution: |
  cd /home/learner/lab/do-sql
  rm -f query.txt own.txt mysqlddl.txt sqlite.txt thing.db p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "autovacuum = off" "port = 6046" "unix_socket_directories = '/home/learner/lab/do-sql'" "listen_addresses = ''" "log_min_messages = warning" >> p/postgresql.conf
  printf '%s\n' 'local   all   all   trust' > p/pg_hba.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/do-sql
  export PGPORT=6046
  export PGDATABASE=postgres
  psql -w -X -q -c "create schema s"
  psql -w -X -E -c "\dn s" | grep "FROM pg_catalog" > query.txt
  psql -w -X -tAc "select nspname from pg_catalog.pg_namespace where nspname = 's'" > own.txt
  psql -w -X -c "\dn s" | grep -c "^ s " >> own.txt
  mysql -e "drop database if exists dosql; create database dosql"
  mysql dosql -e "create   table   Thing ( ID int NOT NULL, Note varchar(10) )"
  mysql dosql -NB -e "show create table Thing" | tr -d '\140' | grep -o "CREATE TABLE Thing (" > mysqlddl.txt
  mysql dosql -NB -e "show create table Thing" | grep -o "ENGINE=InnoDB" >> mysqlddl.txt
  sqlite3 thing.db "create   table   Thing ( ID int NOT NULL, Note varchar(10) );"
  sqlite3 thing.db ".schema Thing" > sqlite.txt
checks:
  - name: "the catalogs one listing reads"
    run: cd /home/learner/lab/do-sql && test -s query.txt && cat query.txt
    expect: |
      FROM pg_catalog.pg_namespace n
      FROM pg_catalog.pg_publication p
  - name: "the same answer, asked twice"
    run: cd /home/learner/lab/do-sql && test -s own.txt && cat own.txt
    expect: |
      s
      1
  - name: "what MySQL stored was the table"
    run: cd /home/learner/lab/do-sql && test -s mysqlddl.txt && cat mysqlddl.txt
    expect: |
      CREATE TABLE Thing (
      ENGINE=InnoDB
  - name: "what SQLite stored was the statement"
    run: cd /home/learner/lab/do-sql && test -s sqlite.txt && cat sqlite.txt
    expect: |
      CREATE TABLE Thing ( ID int NOT NULL, Note varchar(10) );
```
