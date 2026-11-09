---
id: ownership-and-default-privileges
title: Ownership and default privileges
summary: What an owner may always do and what it may not, why a privilege granted to a role does not reach the next table, and the one catalog that stamps a list onto an object the moment it is created.
minutes: 55
objectives:
  - Read the owner of a table, a schema, a function and a database out of the catalogs
  - Say which statements are checked against ownership and which against a privilege, and prove the difference on a table whose owner has revoked its own privileges
  - Change an owner and explain what happens to the access control list when you do
  - Set ALTER DEFAULT PRIVILEGES and read pg_default_acl, including the row that is keyed by the creating role rather than the schema
  - Name the two things default privileges will not do, and recognise the revoke from PUBLIC that reports success and changes nothing
  - Compare with a MySQL database-level grant and a DEFINER view, and with SQLite having only a file mode
---

The previous lesson was about the privileges written on an object. There is a second answer to the question of who may touch a table, and it is older than the privilege system and sits underneath it. Every object in a database has an owner, and the owner is a role, and what the owner may do is not in the access control list at all.

That is where the previous lesson's loose ends go. A table created five minutes ago had a null access control list and the owner could still do everything with it. A role granted every privilege on a table still could not drop it. Both of those are the same fact from two sides, and this lesson is about the fact, and then about the one piece of machinery that puts a privilege on an object before anybody has had a chance to grant it.

## The lab

One cluster on port 5997 with a database called shop. Inside it a schema called `app` created with an authorization clause so that it is owned by a role other than the one that made it, and inside that schema a table called `items` with three rows, a sequence, and a function returning one.

Four roles. `appown` can log in and owns the schema and everything in it, which is the shape an application's migration account takes. `app_read` cannot log in and holds privileges. `analyst` can log in and is a member of `app_read`. And `learner`, which is the superuser the cluster was created by and which owns the database but not the schema.

USAGE on the schema is granted to `app_read` in the setup, because the previous lesson measured what happens without it and this lesson is about what happens after.

## Who owns what

```console runnable
$ psql -w -c "select relname, pg_get_userbyid(relowner) as owner, relacl from pg_class where relname in ('items', 'item_ids') order by 1"
 relname  | owner  | relacl 
----------+--------+--------
 item_ids | appown | 
 items    | appown | 
(2 rows)
```

The owner is a role oid in the catalog and comes back as a name through a function. The access control list is null for both objects, which the previous lesson established means nothing has been granted, and the owner is not mentioned in it because it does not need to be.

```console runnable
$ psql -w -c "select nspname, pg_get_userbyid(nspowner) as owner from pg_namespace where nspname in ('app', 'public') order by 1"
 nspname |       owner       
---------+-------------------
 app     | appown
 public  | pg_database_owner
(2 rows)
```

The schema is owned by the role named in the authorization clause rather than by the role that ran the statement, which is the only way to create an object owned by somebody else in one step.

The owner of `public` is the predefined role from the previous lesson whose membership is implicit and is whoever owns the database, which is how one schema can belong to whoever ends up owning the copy of a template.

```console runnable
$ psql -w -c "select proname, pg_get_userbyid(proowner) as owner from pg_proc where proname = 'ping'"
 proname | owner  
---------+--------
 ping    | appown
(1 row)
```

```console runnable
$ psql -w -c "select datname, pg_get_userbyid(datdba) as owner from pg_database where datname = 'shop'"
 datname |  owner  
---------+---------
 shop    | learner
(1 row)
```

Four catalogs and four columns with four different names, `relowner` for anything that is a relation, `nspowner` for a schema, `proowner` for a function and `datdba` for a database, where dba is the old abbreviation and is the only one of the four that does not end in owner. There is no catalog of ownerships and no single query that lists everything a role owns, which is why the previous lesson's refusal to drop a role had to name the objects one line at a time.

The psql listings print it in a column.

```console runnable
$ psql -w -c "\dt app.*"
         List of tables
 Schema | Name  | Type  | Owner  
--------+-------+-------+--------
 app    | items | table | appown
(1 row)
```

## What the owner may do without being granted anything

```console runnable
$ psql -w -c "select has_table_privilege('appown', 'app.items', 'select') as owner_can_read, has_table_privilege('app_read', 'app.items', 'select') as other_can_read"
 owner_can_read | other_can_read 
----------------+----------------
 t              | f
(1 row)
```

The owner can read the table and the role that was granted nothing cannot, with no access control list in existence. That is the default the server applies when it finds a null, and there is a function that spells out what that default is.

```console runnable
$ psql -w -c "select grantee::regrole, privilege_type from aclexplode(acldefault('r', 'appown'::regrole)) order by 2"
 grantee | privilege_type 
---------+----------------
 appown  | DELETE
 appown  | INSERT
 appown  | MAINTAIN
 appown  | REFERENCES
 appown  | SELECT
 appown  | TRIGGER
 appown  | TRUNCATE
 appown  | UPDATE
(8 rows)
```

Eight privileges to the owner, which is the list the previous lesson found written out the moment anything else was granted. The function takes an object kind and an owner oid and returns the list the server would use if there were none, which makes it the exact answer to the question of what a null means.

It is worth asking the same question about a function, because the answer is different.

```console runnable
$ psql -w -c "select grantee::regrole, privilege_type from aclexplode(acldefault('f', 'appown'::regrole)) order by 1"
 grantee | privilege_type 
---------+----------------
 -       | EXECUTE
 appown  | EXECUTE
(2 rows)
```

Two entries rather than one, and the first has a dash for a grantee. That is how the pseudo-role meaning everybody prints when an oid of zero is cast to a role name, and it is the reason the previous lesson found a brand new function callable by every role in the database. The default for a function is EXECUTE to the owner and EXECUTE to everybody, and the default for a table is eight privileges to the owner and nothing to anybody else.

## What is checked against ownership, and what is not

Now the part that matters. The owner does some things because it is the owner and other things because it holds a privilege, and until the privileges are taken away the two are impossible to tell apart.

```console runnable
$ psql -w -U appown -c "select count(*) from app.items"
 count 
-------
     3
(1 row)
```

```console runnable
$ psql -w -U appown -c "alter table app.items add column note text"
ALTER TABLE
```

```console runnable
$ psql -w -U appown -c "grant select on app.items to app_read"
GRANT
```

```console runnable
$ psql -w -c "select relacl from pg_class where relname = 'items'"
                   relacl                   
--------------------------------------------
 {appown=arwdDxtm/appown,app_read=r/appown}
(1 row)
```

```console runnable
$ psql -w -U analyst -c "select count(*) from app.items"
 count 
-------
     3
(1 row)
```

Ordinary so far. The owner read the table, altered it, granted a privilege on it to somebody else, and the member of that somebody else read it. Now the owner revokes its own privileges.

```console runnable
$ psql -w -U appown -c "revoke all privileges on app.items from appown"
REVOKE
```

```console runnable
$ psql -w -c "select relacl from pg_class where relname = 'items'"
       relacl        
---------------------
 {app_read=r/appown}
(1 row)
```

The entry for the owner is gone and the grant it made to the other role is still there, which is already strange looking. And then.

```console runnable
$ psql -w -U appown -c "select count(*) from app.items" 2>&1 | head -2
ERROR:  permission denied for table items
```

The owner of the table cannot read the table. That is the measurement the whole section exists for, and it tells you that the owner's eight privileges are not a property of being the owner. They are an access control list that the server supplies when there is none, and once it has been written down it can be taken apart like any other.

The other direction is worth having as well, because there is a state you cannot reach by granting.

```console runnable
$ psql -w -U appown -c "revoke all privileges on app.items from app_read"
REVOKE
```

```console runnable
$ psql -w -c "select relacl is null as null_list, relacl::text as list from pg_class where relname = 'items'"
 null_list | list 
-----------+------
 f         | {}
(1 row)
```

An empty list, and the first column says it is not null. Those are two different things and this is the only place in the lesson where the difference shows. A null means no grants have been made and the default applies. An empty list means grants have been made and then all of them revoked, and the default does not come back.

```console runnable
$ psql -w -U analyst -c "select count(*) from app.items" 2>&1 | head -2
ERROR:  permission denied for table items
```

So a table can be made unreadable to everybody, including the role that created it, without being dropped and without any role losing an attribute.

And yet.

```console runnable
$ psql -w -U appown -c "alter table app.items add column note2 text"
ALTER TABLE
```

```console runnable
$ psql -w -U appown -c "comment on table app.items is 'owned by appown'"
COMMENT
```

Both of those work on a table whose owner holds no privileges on it at all. ALTER TABLE and COMMENT are checked against ownership, and ownership was never revoked because it is not a privilege and there is no statement that revokes it. The same is true of DROP, of CREATE INDEX, of changing the owner, and of GRANT itself.

That is the line. What a privilege controls is reading and writing and referring to the data. What ownership controls is changing the object and deciding who may read and write it. The two lists do not overlap, and a role can hold one and not the other.

There is one statement that sits on the wrong side of that line from where most people would put it.

```console runnable
$ psql -w -U appown -c "vacuum app.items"
WARNING:  permission denied to vacuum "items", skipping it
VACUUM
```

A warning rather than an error, and the command tag afterwards says the statement succeeded. VACUUM is checked against the MAINTAIN privilege rather than against ownership, so the owner that revoked its own privileges has lost the ability to vacuum its own table, and the way it finds out is a warning it has to be reading for. Anything that vacuums a list of tables will skip the ones it may not touch and report success, which is worth knowing before trusting a nightly maintenance job that runs as a role somebody tidied the privileges of.

## Putting it back

```console runnable
$ psql -w -U appown -c "grant select on app.items to appown"
GRANT
```

```console runnable
$ psql -w -c "select relacl from pg_class where relname = 'items'"
      relacl       
-------------------
 {appown=r/appown}
(1 row)
```

The owner granted itself one privilege and the list records it with the owner as both grantee and grantor. Nothing stopped it, because GRANT is one of the statements checked against ownership.

```console runnable
$ psql -w -U appown -c "select count(*) from app.items"
 count 
-------
     3
(1 row)
```

```console runnable
$ psql -w -U appown -c "grant all privileges on app.items to appown"
GRANT
```

```console runnable
$ psql -w -c "select relacl from pg_class where relname = 'items'"
          relacl          
--------------------------
 {appown=arwdDxtm/appown}
(1 row)
```

So the eight privileges are back, written out this time rather than implied, and the list will never be null again. That is the whole lifecycle of an owner's privileges and the reason they are usually invisible.

## The one role this does not apply to

```console runnable
$ psql -w -c "select count(*) from app.items"
 count 
-------
     3
(1 row)
```

```console runnable
$ psql -w -c "select current_setting('is_superuser') as superuser, has_table_privilege('learner', 'app.items', 'select') as granted"
 superuser | granted 
-----------+---------
 on        | t
(1 row)
```

The superuser read a table it does not own and holds no privilege on, which is the attribute from the previous lesson doing what it says. The privilege function answers true for it as well, and that is the function being honest rather than wrong, because the question it answers is whether the role may do it.

The practical consequence is that nothing in this lesson can be tested as a superuser. Every measurement here was taken as a role that is not one, and a privilege problem that cannot be reproduced is almost always somebody testing as a superuser.

## Changing the owner

```console runnable
$ psql -w -c "alter table app.items owner to app_read"
ALTER TABLE
```

```console runnable
$ psql -w -c "select pg_get_userbyid(relowner) as owner, relacl from pg_class where relname = 'items'"
  owner   |            relacl            
----------+------------------------------
 app_read | {app_read=arwdDxtm/app_read}
(1 row)
```

Two things happened and only one of them was asked for. The owner changed, and the access control list was rewritten. Where it held the old owner's eight privileges and nothing else, it now holds the new owner's eight privileges granted by the new owner, and the entry naming the old owner is gone.

That is the server keeping the list consistent with the ownership rather than preserving what was granted. Every entry whose grantor was the old owner has its grantor changed, every entry naming the old owner as grantee is dropped, and an entry for the new owner is merged in. Nobody who was granted something by a third party loses anything, but the old owner loses everything it held on its own table, which is the opposite of what the statement looks like it does.

```console runnable
$ psql -w -U appown -c "alter table app.items owner to appown" 2>&1 | head -2
ERROR:  must be owner of table items
```

The refusal is one line and names ownership rather than a privilege, and it is the error you get for all of ALTER, DROP, COMMENT and GRANT when the session is not the owner. It is worth recognising because it is not the words permission denied and will not be found by searching the logs for them.

A non-superuser can give a table away, with conditions.

```console runnable
$ psql -w -q -c "grant app_read to appown"
```

```console runnable
$ psql -w -U appown -c "alter table app.items owner to appown"
ALTER TABLE
```

```console runnable
$ psql -w -c "select pg_get_userbyid(relowner) as owner, relacl from pg_class where relname = 'items'"
 owner  |          relacl          
--------+--------------------------
 appown | {appown=arwdDxtm/appown}
(1 row)
```

The conditions are that the session must be the owner or a member of the owning role, must be a member of the role it is giving the object to, and must have CREATE on the schema. All three held here, the second because the membership was just granted and the third because `appown` owns the schema. The list was rewritten again, back to the single entry it started with.

The reason for the second condition is worth stating. A role cannot hand an object to a role it is not a member of, because that would be a way to make somebody else responsible for a table they never asked for, and ownership carries the obligation of being in the way of a DROP ROLE.

## A new table starts with nothing

```console runnable
$ psql -w -U appown -c "create table app.second (id int)"
CREATE TABLE
```

```console runnable
$ psql -w -c "select relname, (relacl is null) as no_grants from pg_class where relname in ('items', 'second') order by 1"
 relname | no_grants 
---------+-----------
 items   | f
 second  | t
(2 rows)
```

```console runnable
$ psql -w -U analyst -c "select count(*) from app.second" 2>&1 | head -2
ERROR:  permission denied for table second
```

That is the previous lesson's snapshot problem from the other end. Nothing was granted on the new table, the grants made on the old one do not apply to it, and the role that can read one cannot read the other. For a schema that gets a new table every migration this is the single most common cause of an application that works until Tuesday.

## The catalog that stamps the list on

```console runnable
$ psql -w -c "alter default privileges for role appown in schema app grant select on tables to app_read"
ALTER DEFAULT PRIVILEGES
```

```console runnable
$ psql -w -c "select defaclrole::regrole as for_role, defaclnamespace::regnamespace as in_schema, defaclobjtype as kind, defaclacl from pg_default_acl"
 for_role | in_schema | kind |      defaclacl      
----------+-----------+------+---------------------
 appown   | app       | r    | {app_read=r/appown}
(1 row)
```

One row. It says that when the role in the first column creates an object of the kind in the third column in the schema in the second column, the list in the fourth column is to be applied to it. The kind is a single letter, r for a table, S for a sequence, f for a function, T for a type and n for a schema.

Note what is not in that row. There is no object in it. This is the only privilege-related catalog in Postgres that is not attached to the thing being protected, because the thing being protected does not exist yet.

```console runnable
$ psql -w -c "\ddp"
          Default access privileges
 Owner  | Schema | Type  | Access privileges 
--------+--------+-------+-------------------
 appown | app    | table | app_read=r/appown
(1 row)
```

The psql command for it is backslash d d p, and the owner column there is the role the default is for rather than the owner of anything.

```console runnable
$ psql -w -U appown -c "create table app.third (id int)"
CREATE TABLE
```

```console runnable
$ psql -w -c "select relacl from pg_class where relname = 'third'"
                   relacl                   
--------------------------------------------
 {appown=arwdDxtm/appown,app_read=r/appown}
(1 row)
```

```console runnable
$ psql -w -U analyst -c "select count(*) from app.third"
 count 
-------
     0
(1 row)
```

The table arrived with a list on it. The server read the default row at creation time, merged the owner's own eight privileges into it, and wrote the result, which is why the new table's list has two entries where the default row had one.

```console runnable
$ psql -w -U analyst -c "select count(*) from app.second" 2>&1 | head -2
ERROR:  permission denied for table second
```

And the table created before the default privileges were set still has nothing. Default privileges are not retroactive, have no effect on anything that exists, and the statement that fixes an existing schema is still the GRANT ON ALL TABLES from the previous lesson. The two are usually run together, one for what is there and one for what is coming.

## The column people get wrong

The first column of that row is the role the objects will be created by, and it is not the owner of the schema, and it is not the role the default privileges were set by, and this is where most default privilege configurations quietly fail.

```console runnable
$ psql -w -c "create table app.fourth (id int)"
CREATE TABLE
```

```console runnable
$ psql -w -c "select relname, pg_get_userbyid(relowner) as owner, (relacl is null) as no_grants from pg_class where relname in ('third', 'fourth') order by 1"
 relname |  owner  | no_grants 
---------+---------+-----------
 fourth  | learner | t
 third   | appown  | f
(2 rows)
```

```console runnable
$ psql -w -U analyst -c "select count(*) from app.fourth" 2>&1 | head -2
ERROR:  permission denied for table fourth
```

A table in the same schema, with the same default privileges in force, created by a different role, and it has nothing. The default row names `appown` and the table was created by `learner`, so the row did not apply.

That is the trap, and it is worth saying in the other direction too. If the migrations run as one role and somebody creates a table by hand as another, the hand-made table has no grants and nothing anywhere will say so. If the migration tool is changed to connect as a different role, every table it creates from then on has no grants.

The fix is another row.

```console runnable
$ psql -w -c "alter default privileges in schema app grant select on tables to app_read"
ALTER DEFAULT PRIVILEGES
```

```console runnable
$ psql -w -c "select defaclrole::regrole as for_role, defaclobjtype as kind, defaclacl from pg_default_acl order by 1"
 for_role | kind |      defaclacl       
----------+------+----------------------
 learner  | r    | {app_read=r/learner}
 appown   | r    | {app_read=r/appown}
(2 rows)
```

Two rows now, one per creating role, both pointing at the same schema and granting the same privilege to the same role. That is what it takes, and on a cluster where four roles might create a table it takes four.

```console runnable
$ psql -w -c "create table app.fifth (id int)"
CREATE TABLE
```

```console runnable
$ psql -w -c "select relacl from pg_class where relname = 'fifth'"
                    relacl                     
-----------------------------------------------
 {learner=arwdDxtm/learner,app_read=r/learner}
(1 row)
```

```console runnable
$ psql -w -U analyst -c "select count(*) from app.fifth"
 count 
-------
     0
(1 row)
```

The second row did its work, the grantor on the new table is the role that created it, and the member of the granted role can read it. Worth noticing that the grantor is the creating role rather than the role that set the default privileges, which is the catalog being consistent about what a grantor is.

## Sequences, and the kind that behaves differently

```console runnable
$ psql -w -c "alter default privileges for role appown in schema app grant usage, select on sequences to app_read"
ALTER DEFAULT PRIVILEGES
```

```console runnable
$ psql -w -c "select defaclobjtype as kind, defaclacl from pg_default_acl where defaclrole::regrole::text = 'appown' order by 1"
 kind |      defaclacl       
------+----------------------
 S    | {app_read=rU/appown}
 r    | {app_read=r/appown}
(2 rows)
```

A second row for the same creating role and the same schema, with S for sequence and the two letters that matter on one.

```console runnable
$ psql -w -U appown -c "create sequence app.second_ids"
CREATE SEQUENCE
```

```console runnable
$ psql -w -c "select relacl from pg_class where relname = 'second_ids'"
                 relacl                 
----------------------------------------
 {appown=rwU/appown,app_read=rU/appown}
(1 row)
```

Which is the same arrangement as for a table, and worth having because an application role that may insert into a table with a generated key needs USAGE on the sequence, and a default that covers tables and not sequences produces a refusal that names an object nobody granted anything on.

Now functions, where the recipe everybody copies does not work.

```console runnable
$ psql -w -c "alter default privileges for role appown in schema app revoke execute on functions from public"
ALTER DEFAULT PRIVILEGES
```

```console runnable
$ psql -w -c "select count(*) as function_defaults from pg_default_acl where defaclobjtype = 'f'"
 function_defaults 
-------------------
                 0
(1 row)
```

The statement was accepted, the tag says it did something, and the catalog has no row for functions at all. Nothing was stored and nothing was changed.

```console runnable
$ psql -w -U appown -c "create function app.ping2() returns int language sql as 'select 2'"
CREATE FUNCTION
```

```console runnable
$ psql -w -c "select proname, (proacl is null) as no_grants from pg_proc where proname in ('ping', 'ping2') order by 1"
 proname | no_grants 
---------+-----------
 ping    | t
 ping2   | t
(2 rows)
```

```console runnable
$ psql -w -U analyst -c "select app.ping2()"
 ping2 
-------
     2
(1 row)
```

The function has a null list, everybody may still execute it, and a role that was told that functions in this schema would not be executable by everybody has exactly the arrangement it was trying to avoid.

The reason is the one the first half of this lesson set up. The default for a function grants EXECUTE to everybody, and that default is not a row in this catalog, it is what the server does when it finds no row. A schema-specific default is an addition to that, so a schema-specific revoke has nothing to take the privilege out of, the result is an empty list, and an empty list is indistinguishable from no row at all, so no row is written.

Without the schema clause it works.

```console runnable
$ psql -w -c "alter default privileges for role appown revoke execute on functions from public"
ALTER DEFAULT PRIVILEGES
```

```console runnable
$ psql -w -c "select defaclnamespace::regnamespace as in_schema, defaclobjtype as kind, defaclacl from pg_default_acl where defaclobjtype = 'f'"
 in_schema | kind |     defaclacl     
-----------+------+-------------------
 -         | f    | {appown=X/appown}
(1 row)
```

A row, with a dash in the schema column meaning every schema, and a list holding only the owner. The server now has something to write that is not the default.

```console runnable
$ psql -w -U appown -c "create function app.ping3() returns int language sql as 'select 3'"
CREATE FUNCTION
```

```console runnable
$ psql -w -c "select proname, proacl from pg_proc where proname = 'ping3'"
 proname |      proacl       
---------+-------------------
 ping3   | {appown=X/appown}
(1 row)
```

```console runnable
$ psql -w -U analyst -c "select app.ping3()" 2>&1 | head -2
ERROR:  permission denied for function ping3
```

```console runnable
$ psql -w -U analyst -c "select app.ping()"
 ping 
------
    1
(1 row)
```

The new function has a list with one entry, the member of the read role is refused, and the function created before any of this is still callable by everybody because none of it was retroactive. So the statement to remember for a database whose functions should not be public is the one without a schema, and the one with a schema is the one that reports success and does nothing.

## Every schema, and taking it back

The dash in that reading is worth its own measurement for tables.

```console runnable
$ psql -w -c "alter default privileges for role appown grant select on tables to app_read"
ALTER DEFAULT PRIVILEGES
```

```console runnable
$ psql -w -c "select defaclnamespace::regnamespace as in_schema, defaclobjtype as kind from pg_default_acl where defaclrole::regrole::text = 'appown' order by 2, 1"
 in_schema | kind 
-----------+------
 app       | S
 -         | f
 -         | r
 app       | r
(4 rows)
```

Four rows for one creating role, and the two with a dash apply wherever that role creates something.

```console runnable
$ psql -w -q -c "grant create on schema public to appown"
```

```console runnable
$ psql -w -U appown -c "create table public.loose (id int)"
CREATE TABLE
```

```console runnable
$ psql -w -c "select relnamespace::regnamespace as schema, relacl from pg_class where relname = 'loose'"
 schema |                   relacl                   
--------+--------------------------------------------
 public | {appown=arwdDxtm/appown,app_read=r/appown}
(1 row)
```

A table in `public` rather than in `app`, with the grant on it, from a default that names no schema. That is the form to reach for when an application role creates objects in more than one schema, and the form to be careful with, because it also covers schemas that do not exist yet.

Removing one is the same statement with REVOKE.

```console runnable
$ psql -w -c "alter default privileges for role appown in schema app revoke select on tables from app_read"
ALTER DEFAULT PRIVILEGES
```

```console runnable
$ psql -w -c "select defaclnamespace::regnamespace as in_schema, defaclobjtype as kind from pg_default_acl where defaclrole::regrole::text = 'appown' order by 2, 1"
 in_schema | kind 
-----------+------
 app       | S
 -         | f
 -         | r
(3 rows)
```

The row is gone rather than present and empty, which is the same rule the access control list on an object follows in reverse. When a revoke leaves the list equal to the built-in default there is nothing to record and the row is deleted.

```console runnable
$ psql -w -U appown -c "create table app.sixth (id int)"
CREATE TABLE
```

```console runnable
$ psql -w -c "select relacl from pg_class where relname = 'sixth'"
                   relacl                   
--------------------------------------------
 {appown=arwdDxtm/appown,app_read=r/appown}
(1 row)
```

And the new table still has the grant, from the other row. Two defaults can apply to one object, the schema-specific one and the one for every schema, and removing either leaves the other working. This is the state that makes a default privilege configuration hard to reason about, and the four-row reading above is the only way to see it.

```console runnable
$ psql -w -c "alter default privileges for role appown revoke select on tables from app_read"
ALTER DEFAULT PRIVILEGES
```

```console runnable
$ psql -w -U appown -c "create table app.seventh (id int)"
CREATE TABLE
```

```console runnable
$ psql -w -c "select relname, (relacl is null) as no_grants from pg_class where relname in ('sixth', 'seventh') order by 1"
 relname | no_grants 
---------+-----------
 seventh | t
 sixth   | f
(2 rows)
```

With both gone the next table arrives with nothing again.

## Who may set them

```console runnable
$ psql -w -U appown -c "alter default privileges for role analyst in schema app grant select on tables to app_read" 2>&1 | head -2
ERROR:  permission denied to change default privileges
```

The refusal is one line with no detail. A role may set default privileges for itself and for any role it is a member of, and for nothing else, which is the same rule that governs the right to become another role.

```console runnable
$ psql -w -U appown -c "alter default privileges in schema app grant insert on tables to app_read"
ALTER DEFAULT PRIVILEGES
```

```console runnable
$ psql -w -c "select defaclrole::regrole as for_role, defaclacl from pg_default_acl where defaclobjtype = 'r' order by 1"
 for_role |      defaclacl       
----------+----------------------
 learner  | {app_read=r/learner}
 appown   | {app_read=a/appown}
(2 rows)
```

Setting one for itself works, and the row that was there for that role and schema was replaced rather than added to, so the privilege granted by default in that schema is now INSERT and not SELECT. A second ALTER DEFAULT PRIVILEGES for the same role and schema and object kind is not cumulative in the way a GRANT on an object is, which is worth knowing before running two of them and expecting both.

## What ownership costs when the role has to go

The previous lesson ended on a role that could not be dropped. This is the same problem with the tool that solves it.

```console runnable
$ psql -w -c "select relname, pg_get_userbyid(relowner) as owner from pg_class where relnamespace = 'app'::regnamespace and relkind = 'r' order by 1"
 relname |  owner  
---------+---------
 fifth   | learner
 fourth  | learner
 items   | appown
 second  | appown
 seventh | appown
 sixth   | appown
 third   | appown
(7 rows)
```

```console runnable
$ psql -w -c "reassign owned by appown to app_read"
REASSIGN OWNED
```

```console runnable
$ psql -w -c "select relname, pg_get_userbyid(relowner) as owner from pg_class where relnamespace = 'app'::regnamespace and relkind = 'r' order by 1"
 relname |  owner   
---------+----------
 fifth   | learner
 fourth  | learner
 items   | app_read
 second  | app_read
 seventh | app_read
 sixth   | app_read
 third   | app_read
(7 rows)
```

Five tables changed owner in one statement, and the two owned by somebody else did not. That is the statement to run before dropping a role that owns things, and it works per database, so it has to be run once in each database the role owns anything in.

```console runnable
$ psql -w -c "select relacl from pg_class where relname = 'third'"
            relacl            
------------------------------
 {app_read=arwdDxtm/app_read}
(1 row)
```

The access control lists were rewritten exactly as the single ALTER TABLE rewrote one, which means a reassign is not a quiet bookkeeping operation. Every grant the old owner made to a third party survives with its grantor changed, and everything the old owner held on its own objects is gone.

```console runnable
$ psql -w -c "select count(*) as defaults_left from pg_default_acl where defaclrole::regrole::text = 'appown'"
 defaults_left 
---------------
             3
(1 row)
```

And the default privilege rows are still there, naming a role that now owns nothing. A reassign does not touch them, because they are not objects the role owns, and they will keep stamping lists onto anything that role creates in future. Only the DROP OWNED from the previous lesson removes them, which is the other half of why that statement exists.

## The same job in MySQL

There is no ownership. That is not a simplification, it is the whole of the difference, and the easiest way to see it is to look for the column.

```console runnable
$ mysql learner -e "select count(*) as owner_columns from information_schema.columns where table_schema = 'information_schema' and table_name = 'TABLES' and column_name like '%OWNER%'"
owner_columns
0
```

No column in the standard table catalog has owner in its name, because there is nothing to put there. A MySQL table belongs to a database and the database belongs to the server, and the only thing recorded about who made it is in the binary log that [[replication]] is about.

What MySQL has instead of default privileges is the level the previous lesson's third grant table sits at.

```console runnable
$ mysql learner -e "grant select on learner.* to oacct@localhost"
```

```console runnable
$ mysql learner -e "show grants for oacct@localhost"
Grants for oacct@localhost
GRANT USAGE ON *.* TO `oacct`@`localhost`
GRANT SELECT ON `learner`.* TO `oacct`@`localhost`
```

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u oacct -e "select count(*) from learner.go_items"
count(*)
3
```

```console runnable
$ mysql learner -e "create table go_later (id int primary key, note varchar(20))"
```

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u oacct -e "select count(*) from learner.go_later"
count(*)
0
```

That is the section in one measurement. A table created after the grant is covered by it, with nothing run in between, because the grant is on the database and the privilege check walks from the global level down through the database level to the table level. There is no stamping step, no catalog row per object and nothing that has to happen at creation time, so the question default privileges exist to answer does not arise.

```console runnable
$ mysql learner -e "select user, host, db, select_priv, insert_priv from mysql.db where user = 'oacct'"
user	host	db	select_priv	insert_priv
oacct	localhost	learner	Y	N
```

The row is the one the previous lesson read, with one column per privilege, and it has not changed since the new table was created. What changed is that there is now a table the row applies to.

The cost of that arrangement is the one Postgres pays nothing for. A database-level grant cannot be narrowed to the tables that exist today, so an account granted SELECT on a database will read the table somebody adds next month whether or not that was the intention, and there is no equivalent of the snapshot form. The trade is exactly even, since Postgres has a grant that covers what exists and a default that covers what is coming and needs both, while MySQL has one grant that covers both and cannot separate them.

The nearest thing MySQL has to an owner is on a view.

```console runnable
$ mysql learner -e "create view go_view as select id, name from go_items"
```

```console runnable
$ mysql learner -e "select table_name, definer, security_type, is_updatable from information_schema.views where table_name = 'go_view'"
TABLE_NAME	DEFINER	SECURITY_TYPE	IS_UPDATABLE
go_view	learner@localhost	DEFINER	YES
```

Two columns worth reading. The definer is the account that created the view, stored on the view, and the security type says whose privileges the view's own statement runs with. DEFINER is the default, and it means something precise.

```console runnable
$ mysql learner -e "revoke select on learner.* from oacct@localhost"
```

```console runnable
$ mysql learner -e "grant select on learner.go_view to oacct@localhost"
```

```console runnable
$ mysql learner -e "show grants for oacct@localhost"
Grants for oacct@localhost
GRANT USAGE ON *.* TO `oacct`@`localhost`
GRANT SELECT ON `learner`.`go_view` TO `oacct`@`localhost`
```

The account now has SELECT on the view and nothing on the table underneath it.

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u oacct -e "select count(*) from learner.go_view"
count(*)
3
```

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u oacct -e "select count(*) from learner.go_items" 2>&1 | head -2
ERROR 1142 (42000) at line 1: SELECT command denied to user 'oacct'@'localhost' for table 'go_items'
```

The view can be read and the table it selects from cannot. That is a DEFINER view, and it is the MySQL answer to a question Postgres answers with ownership and a function's security attribute, which [[functions-and-procedures]] is about. The view's statement ran with the privileges of the account that created it, so an account can be given a column or a filtered subset of a table by being granted a view and nothing else.

```console runnable
$ mysql learner -e "alter sql security invoker view go_view as select id, name from go_items"
```

```console runnable
$ mysql learner -e "select definer, security_type from information_schema.views where table_name = 'go_view'"
DEFINER	SECURITY_TYPE
learner@localhost	INVOKER
```

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u oacct -e "select count(*) from learner.go_view" 2>&1 | head -2
ERROR 1356 (HY000) at line 1: View 'learner.go_view' references invalid table(s) or column(s) or function(s) or definer/invoker of view lack rights to use them
```

The same read, the same account, the same privileges, and an error. With invoker security the view's statement runs with the privileges of whoever is reading, that account has nothing on the base table, and the error is the one MySQL produces for that case, which does not say which table was the problem and lists four possible causes.

```console runnable
$ mysql learner -e "alter sql security definer view go_view as select id, name from go_items"
```

```console runnable
$ MYSQL_PWD=labpass mysql -h 127.0.0.1 -u oacct -e "select count(*) from learner.go_view"
count(*)
3
```

Back to three. Those two readings are the whole feature, and the thing to carry away is that the default is the one that carries privileges across, so every view created in MySQL without thinking about it lets its readers reach data they were not granted.

```console runnable
$ mysql learner -e "drop user oacct@localhost"
```

```console runnable
$ mysql learner -e "drop view go_view"
```

```console runnable
$ mysql learner -e "drop table go_later"
```

```console runnable
$ mysql learner -e "drop table go_items"
```

## And in SQLite

```console runnable
$ cd lite
```

```console runnable
$ stat -c '%U %G %a %n' shop.db
learner learner 644 shop.db
```

The owner is the operating system account that owns the file and the privileges are the file mode, which is where the previous lesson ended. What this lesson adds is what that means for the other half of the subject.

```console runnable
$ sqlite3 shop.db "select count(*) from items;"
3
```

Anybody who can open the file for writing may create a table in it, and the table they create belongs to nobody. There is no column anywhere recording which process or which account created it, so a shared SQLite database accumulates tables with no provenance at all.

```console runnable
$ sqlite3 shop.db "create table mine (id integer); select count(*) as tables from sqlite_master where type = 'table';"
2
```

```console runnable
$ sqlite3 shop.db "create view v as select id from items; select count(*) from v;"
3
```

A view, with its definition stored as the text that created it and no definer and no security type beside it. A view in SQLite is a stored query and nothing more, so it cannot be used the way the MySQL view two sections ago was used. A reader restricted to a view is a reader who has not been told about the table, which is not a restriction.

So the whole of this lesson has no analogue there. There is no owner because there is nobody to be one, and there are no default privileges because there are no privileges for a default to be about, and the only thing that decides what a new table in that file is readable by is the mode of the file it went into.

```console runnable
$ sqlite3 shop.db "select sql from sqlite_master where name = 'v';"
CREATE VIEW v as select id from items
```

```console runnable
$ cd ..
```

## What to remember

Every object has an owner, the owner is a role, and what the owner may do is not written in the access control list.

The owner's privileges are the list the server supplies when it finds a null, which the acldefault function will print for any object kind, and once anything is written down they are an ordinary set of grants that can be revoked.

An owner that has revoked its own privileges cannot read its own table and can still alter it, drop it, comment on it and grant on it, because those are checked against ownership and reading is checked against a privilege.

VACUUM is on the privilege side of that line and reports a warning rather than an error, so a maintenance job running as a role with no MAINTAIN skips tables and says it succeeded.

A null access control list and an empty one are different, since a null means the default applies and an empty list means every grant was revoked and the default does not come back.

Changing an owner rewrites the list, dropping what the old owner held and changing the grantor of everything it granted, and a REASSIGN OWNED does the same thing to every object at once.

Default privileges live in pg_default_acl, which is the only privilege catalog not attached to an object, and the row is keyed by the role that will create the object rather than by the owner of the schema.

A default privilege row applies only to objects created by the role it names, so a table created by anybody else arrives with nothing and no error anywhere says so.

Default privileges are not retroactive, so the statement that fixes a schema is still a GRANT ON ALL TABLES and the two are run together.

ALTER DEFAULT PRIVILEGES IN SCHEMA x REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC reports success and does nothing, and the form without the schema clause is the one that works.

A second ALTER DEFAULT PRIVILEGES for the same role, schema and object kind replaces the first rather than adding to it.

MySQL has no ownership at all and needs no default privileges, because a grant on a database covers the tables added to it afterwards and cannot be narrowed to the ones that exist now.

A MySQL view carries the privileges of the account that created it unless it is altered to invoker security, which makes every unexamined view a path to data its readers were not granted.

SQLite has neither half of the subject, and the only thing deciding what a new table is readable by is the mode of the file.

```quiz
id: go-q1
question: A table's owner has revoked every privilege on it from itself. What can it still do
options:
  - text: Alter it, drop it, comment on it and grant privileges on it, because those are checked against ownership rather than against a privilege
    correct: true
    explain: The lesson measured the owner being refused a select on its own table and accepted for an alter and a comment in the same state. Ownership is not a privilege and no statement revokes it.
  - text: Nothing, since revoking all privileges from the owner also gives up ownership
    why: The owner column of the catalog row was unchanged. There is no statement that revokes ownership, only one that transfers it.
  - text: Everything, since the owner's privileges cannot be revoked
    why: They can, and the select that followed was refused. The owner's privileges are an ordinary set of grants once they are written down.
  - text: Only read the table, since select is implied by ownership
    why: The select is the one thing that failed. Reading is checked against a privilege.
```

```quiz
id: go-q2
question: What does a null access control list on a table mean, and how does it differ from an empty one
options:
  - text: A null means no grants have been made and the server applies a default of eight privileges to the owner, while an empty list means grants were made and all of them revoked and the default does not come back
    correct: true
    explain: The lesson reached the empty list by revoking from the owner and then from the one other grantee, and the reading reported not null with a list of two braces. In that state nobody can read the table, including its owner.
  - text: They are the same thing rendered two ways
    why: The reading printed false for the null test beside an empty list, which is the one place in the lesson where the two can be told apart.
  - text: A null means nobody has any privileges and an empty list means everybody does
    why: A null means the owner has all eight. An empty list means nobody has any.
  - text: A null is what the catalog holds before the first checkpoint writes the list out
    why: Nothing writes it lazily. It stays null until a grant or revoke gives the server something to record.
```

```quiz
id: go-q3
question: Which statement is checked against the MAINTAIN privilege rather than against ownership
options:
  - text: VACUUM, which warns and skips the table rather than failing when the privilege is missing
    correct: true
    explain: The owner with its privileges revoked got a warning naming the table and a command tag saying the statement succeeded, which is how a nightly maintenance job can skip half a schema and report success.
  - text: ALTER TABLE
    why: That worked for an owner holding no privileges at all, because it is an ownership check.
  - text: COMMENT ON TABLE
    why: Also an ownership check, and it worked in the same state.
  - text: GRANT
    why: An ownership check too, which is why the owner could grant its privileges back to itself after revoking them.
```

```quiz
id: go-q4
question: What happens to a table's access control list when you change its owner
options:
  - text: It is rewritten, with every entry granted by the old owner reassigned to the new one and the entry naming the old owner dropped
    correct: true
    explain: The list went from the old owner's eight privileges to the new owner's eight granted by the new owner, with no mention of the old one. A REASSIGN OWNED does the same thing to every object at once.
  - text: It is left alone, since ownership and privileges are separate
    why: They are separate concepts and the server still keeps the list consistent with the ownership. The measurement showed the string changing.
  - text: It is set to null, so that the defaults apply to the new owner
    why: The list was not null afterwards. It held the new owner's eight privileges written out.
  - text: The old owner keeps its entry and the new owner is added beside it
    why: The old owner's entry was gone. That is the part of the statement that surprises people.
```

```quiz
id: go-q5
question: What is the first column of a pg_default_acl row
options:
  - text: The role that will create the object, so the row applies only to objects created by that role
    correct: true
    explain: A table created in the same schema with the same default privileges in force by a different role arrived with a null list and nothing anywhere said so. On a cluster where four roles can create a table, four rows are needed.
  - text: The owner of the schema the row names
    why: The schema's owner is in pg_namespace and has nothing to do with this row. A default can be set for a role that owns no schema at all.
  - text: The role that ran the ALTER DEFAULT PRIVILEGES statement
    why: The lesson set one for another role and the stored row named that other role. The setter is not recorded anywhere.
  - text: The role the privileges are granted to
    why: That is in the fourth column, inside the access control list, as the grantee of each entry.
```

```quiz
id: go-q6
question: You set default privileges granting SELECT on tables, and an existing table in that schema is still unreadable. Why
options:
  - text: Default privileges are not retroactive and only apply to objects created after the row exists
    correct: true
    explain: The table created before the statement still had a null list afterwards. The statement for what already exists is GRANT ON ALL TABLES IN SCHEMA, and the two are normally run together.
  - text: The default privileges need a reload before they take effect
    why: They are a catalog row, read at object creation time. There is nothing to reload.
  - text: Default privileges apply only to tables created in a transaction
    why: Nothing in the lesson involved a transaction, and the tables created afterwards got their lists.
  - text: The existing table has to be vacuumed for the new list to be written
    why: Vacuum does not touch access control lists. The existing table simply has no grants.
```

```quiz
id: go-q7
question: What does ALTER DEFAULT PRIVILEGES IN SCHEMA app REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC do
options:
  - text: Nothing, and it reports success, because the default for a function grants execute to everybody outside this catalog and a schema-specific row has nothing to take it out of
    correct: true
    explain: The catalog had no row for functions afterwards and the next function created was callable by every role. The form without the schema clause stored a row and worked.
  - text: It stops every function in that schema being callable by other roles, including the ones already there
    why: Nothing was stopped and nothing is retroactive. The function created afterwards was still callable by everybody.
  - text: It is refused, because PUBLIC is not a role
    why: It was accepted and printed its tag. PUBLIC is a word in the grammar and can be named in a revoke.
  - text: It stores a row that applies to functions created in that schema by any role
    why: No row was stored at all, which the catalog reading counted as zero.
```

```quiz
id: go-q8
question: Why does MySQL need no equivalent of default privileges
options:
  - text: A grant on a database covers the tables added to it afterwards, because the privilege check walks down from the global level and nothing is stamped onto the object
    correct: true
    explain: A table created after the grant was readable with nothing run in between. The cost is the other side of the same coin, since a database-level grant cannot be narrowed to the tables that exist today.
  - text: MySQL grants are retroactive and re-evaluated for existing tables too
    why: Retroactivity is not the difference. The Postgres grant on existing tables is immediate as well. What differs is whether a future table is covered.
  - text: MySQL has no concept of a schema, so there is nothing to scope a default to
    why: A MySQL database is the schema, and the grant in the lesson was made at exactly that level.
  - text: Every MySQL table is owned by the account that created it, which inherits the grants
    why: There is no ownership in MySQL at all, which the lesson measured by finding no owner column in the catalog.
```

```quiz
id: go-q9
question: What does a MySQL view created without a security clause do when a reader has SELECT on the view and nothing on the table underneath
options:
  - text: The read succeeds, because the default is definer security and the view's statement runs with the privileges of the account that created it
    correct: true
    explain: The same read returned three and then failed with an error listing four possible causes once the view was altered to invoker security. It means every unexamined view is a path to data its readers were not granted.
  - text: The read fails, because privileges on the base table are always checked against the reader
    why: That is what invoker security does, and it had to be asked for. The default is the other way round.
  - text: The read succeeds and returns no rows
    why: It returned the full count of three rows from the base table.
  - text: The view cannot be created without a grant on the base table to the reader
    why: It was created with no reference to the reader at all, and the reader was granted only the view.
```

```task
id: go-owner
title: An owner that cannot read its own table
folder: /home/learner/lab/go-owner
timeout: 300
setup: |
  d=/home/learner/lab/go-owner
  mkdir -p "$d"
  rm -f "$d"/*.txt
goal: |
  Build a cluster on port 6013 with a schema owned by a role that is not a superuser, create a table in it as that role, and then have that role revoke its own privileges on it. Write four files:

  1. `owner.txt` -- the table's owner and whether its access control list is null, separated by a space
  2. `refused.txt` -- the part of the refusal the owner gets reading its own table, after revoking every privilege on it from itself
  3. `altered.txt` -- the command tag the same owner gets for an ALTER TABLE in that state
  4. `warned.txt` -- the part of the warning the same owner gets for a VACUUM in that state
hints:
  - 'A schema is created owned by somebody else with an authorization clause, and the role named has to exist first.'
  - 'Concatenating a boolean test onto text gives the words true and false, so cast the comparison rather than the column.'
  - 'The owner can revoke from itself in one statement naming all privileges, and the entry disappears rather than becoming empty.'
  - 'A vacuum the session may not perform produces a warning and a command tag saying it succeeded, so the message is on standard error and the status is zero.'
solution: |
  cd /home/learner/lab/go-owner
  rm -f owner.txt refused.txt altered.txt warned.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "port = 6013" "unix_socket_directories = '/home/learner/lab/go-owner'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/go-owner
  timeout 90 sh -c 'until psql -w -p 6013 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 6013 -d postgres -c "create role appown login"
  psql -w -q -p 6013 -d postgres -c "create schema app authorization appown"
  psql -w -q -p 6013 -d postgres -U appown -c "create table app.items (id int primary key, name text)"
  psql -w -q -p 6013 -d postgres -U appown -c "insert into app.items values (1, 'ana'), (2, 'bo'), (3, 'cy')"
  psql -w -q -A -t -p 6013 -d postgres -c "select pg_get_userbyid(relowner) || ' ' || (relacl is null)::text from pg_class where relname = 'items'" > owner.txt
  psql -w -q -p 6013 -d postgres -U appown -c "revoke all privileges on app.items from appown"
  psql -w -p 6013 -d postgres -U appown -c "select count(*) from app.items" 2>&1 | grep -o 'permission denied for table items' > refused.txt
  psql -w -p 6013 -d postgres -U appown -c "alter table app.items add column note text" > altered.txt
  psql -w -p 6013 -d postgres -U appown -c "vacuum app.items" 2>&1 | grep -o 'permission denied to vacuum "items", skipping it' > warned.txt
  pg_ctl -D p -m fast stop
checks:
  - name: "the owner and the empty catalog column"
    run: cd /home/learner/lab/go-owner && test -s owner.txt && cat owner.txt
    expect: |
      appown true
  - name: "what the owner cannot do"
    run: cd /home/learner/lab/go-owner && test -s refused.txt && cat refused.txt
    expect: |
      permission denied for table items
  - name: "and what it still can"
    run: cd /home/learner/lab/go-owner && test -s altered.txt && cat altered.txt
    expect: |
      ALTER TABLE
  - name: "the one that warns instead"
    run: cd /home/learner/lab/go-owner && test -s warned.txt && cat warned.txt
    expect: |
      permission denied to vacuum "items", skipping it
```

```task
id: go-default
title: A list stamped on at creation
folder: /home/learner/lab/go-default
timeout: 300
setup: |
  d=/home/learner/lab/go-default
  mkdir -p "$d"
  rm -f "$d"/*.txt
goal: |
  Build a cluster on port 6014 with a schema owned by one role and a reading role, set default privileges for the creating role, and show what the next table gets and what a table created by somebody else gets. Write four files:

  1. `row.txt` -- the default privileges row as four fields separated by spaces, the role it is for, the schema, the object kind letter and the access control list
  2. `stamped.txt` -- the access control list of a table created by that role after the row exists
  3. `other.txt` -- whether the access control list of a table created in the same schema by the superuser is null, as one word
  4. `func.txt` -- the number of rows in the default privileges catalog for functions, after revoking execute on functions from PUBLIC with a schema named
hints:
  - 'The catalog is pg_default_acl and the schema column is an oid, so cast it to regnamespace to get a name.'
  - 'The access control list columns are arrays of aclitem, so cast them to text before concatenating.'
  - 'The default row names the role that will create the object, so a table created by any other role is not covered by it.'
  - 'The schema-qualified revoke of execute from PUBLIC reports success and stores nothing, so the count is the measurement.'
solution: |
  cd /home/learner/lab/go-default
  rm -f row.txt stamped.txt other.txt func.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "port = 6014" "unix_socket_directories = '/home/learner/lab/go-default'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/go-default
  timeout 90 sh -c 'until psql -w -p 6014 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 6014 -d postgres -c "create role appown login"
  psql -w -q -p 6014 -d postgres -c "create role app_read"
  psql -w -q -p 6014 -d postgres -c "create schema app authorization appown"
  psql -w -q -p 6014 -d postgres -c "alter default privileges for role appown in schema app grant select on tables to app_read"
  psql -w -q -A -t -p 6014 -d postgres -c "select defaclrole::regrole::text || ' ' || defaclnamespace::regnamespace::text || ' ' || defaclobjtype::text || ' ' || defaclacl::text from pg_default_acl" > row.txt
  psql -w -q -p 6014 -d postgres -U appown -c "create table app.first (id int)"
  psql -w -q -A -t -p 6014 -d postgres -c "select relacl::text from pg_class where relname = 'first'" > stamped.txt
  psql -w -q -p 6014 -d postgres -c "create table app.second (id int)"
  psql -w -q -A -t -p 6014 -d postgres -c "select (relacl is null)::text from pg_class where relname = 'second'" > other.txt
  psql -w -q -p 6014 -d postgres -c "alter default privileges for role appown in schema app revoke execute on functions from public"
  psql -w -q -A -t -p 6014 -d postgres -c "select count(*) from pg_default_acl where defaclobjtype = 'f'" > func.txt
  pg_ctl -D p -m fast stop
checks:
  - name: "the only privilege row with no object in it"
    run: cd /home/learner/lab/go-default && test -s row.txt && cat row.txt
    expect: |
      appown app r {app_read=r/appown}
  - name: "what the next table arrived with"
    run: cd /home/learner/lab/go-default && test -s stamped.txt && cat stamped.txt
    expect: |
      {appown=arwdDxtm/appown,app_read=r/appown}
  - name: "and what somebody else's table arrived with"
    run: cd /home/learner/lab/go-default && test -s other.txt && cat other.txt
    expect: |
      true
  - name: "the statement that reports success and stores nothing"
    run: cd /home/learner/lab/go-default && test -s func.txt && cat func.txt
    expect: |
      0
```

```task
id: go-handover
title: Giving a table away, and a view that keeps its maker
folder: /home/learner/lab/go-handover
timeout: 300
setup: |
  d=/home/learner/lab/go-handover
  mkdir -p "$d"
  rm -f "$d"/*.txt
goal: |
  Build a cluster on port 6015 with two tables owned by one role and a grant made to a third, change the owner of one of them and then reassign the rest. Finish on the course MySQL server with a view that reads a table its reader may not touch. Write four files:

  1. `rewritten.txt` -- the access control list of the first table after its owner is changed
  2. `refused.txt` -- the part of the refusal the old owner gets trying to take it back
  3. `reassigned.txt` -- one line per table in the schema after a REASSIGN OWNED, the table name and its owner separated by a space, in name order
  4. `view.txt` -- two lines, the count an account reads through a view it was granted, and the part of the refusal it gets for the table underneath
hints:
  - 'Granting a privilege to a third role before the handover is what makes the rewrite visible, since that entry survives with a new grantor.'
  - 'The refusal for a statement checked against ownership does not contain the words permission denied.'
  - 'A reassign moves every object the role owns in the current database and leaves objects owned by anybody else alone.'
  - 'The MySQL account needs a grant on the view and nothing on the table, and the default security type is the one that makes that work.'
solution: |
  cd /home/learner/lab/go-handover
  rm -f rewritten.txt refused.txt reassigned.txt view.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "port = 6015" "unix_socket_directories = '/home/learner/lab/go-handover'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/go-handover
  timeout 90 sh -c 'until psql -w -p 6015 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 6015 -d postgres -c "create role appown login"
  psql -w -q -p 6015 -d postgres -c "create role app_read"
  psql -w -q -p 6015 -d postgres -c "create role analyst"
  psql -w -q -p 6015 -d postgres -c "create schema app authorization appown"
  psql -w -q -p 6015 -d postgres -U appown -c "create table app.items (id int primary key)"
  psql -w -q -p 6015 -d postgres -U appown -c "create table app.other (id int primary key)"
  psql -w -q -p 6015 -d postgres -U appown -c "grant select on app.items to analyst"
  psql -w -q -p 6015 -d postgres -c "alter table app.items owner to app_read"
  psql -w -q -A -t -p 6015 -d postgres -c "select relacl::text from pg_class where relname = 'items'" > rewritten.txt
  psql -w -p 6015 -d postgres -U appown -c "alter table app.items owner to appown" 2>&1 | grep -o 'must be owner of table items' > refused.txt
  psql -w -q -p 6015 -d postgres -c "reassign owned by appown to app_read"
  psql -w -q -A -t -p 6015 -d postgres -c "select relname || ' ' || pg_get_userbyid(relowner) from pg_class where relnamespace = 'app'::regnamespace and relkind = 'r' order by 1" > reassigned.txt
  pg_ctl -D p -m fast stop
  mysql learner -e "drop view if exists go3_view"
  mysql learner -e "drop table if exists go3_items"
  mysql learner -e "drop user if exists godef@localhost"
  mysql learner -e "create table go3_items (id int primary key, name varchar(20))"
  mysql learner -e "insert into go3_items values (1, 'ana'), (2, 'bo'), (3, 'cy')"
  mysql learner -e "create view go3_view as select id, name from go3_items"
  mysql learner -e "create user godef@localhost identified by 'labpass'"
  mysql learner -e "grant select on learner.go3_view to godef@localhost"
  MYSQL_PWD=labpass mysql -NB -h 127.0.0.1 -u godef -e "select count(*) from learner.go3_view" > view.txt
  MYSQL_PWD=labpass mysql -h 127.0.0.1 -u godef -e "select count(*) from learner.go3_items" 2>&1 | grep -o "SELECT command denied to user 'godef'@'localhost' for table 'go3_items'" >> view.txt
  mysql learner -e "drop user godef@localhost"
  mysql learner -e "drop view go3_view"
  mysql learner -e "drop table go3_items"
checks:
  - name: "the grant that survived with a new grantor"
    run: cd /home/learner/lab/go-handover && test -s rewritten.txt && cat rewritten.txt
    expect: |
      {app_read=arwdDxtm/app_read,analyst=r/app_read}
  - name: "the refusal that is not about a privilege"
    run: cd /home/learner/lab/go-handover && test -s refused.txt && cat refused.txt
    expect: |
      must be owner of table items
  - name: "both tables in one statement"
    run: cd /home/learner/lab/go-handover && test -s reassigned.txt && cat reassigned.txt
    expect: |
      items app_read
      other app_read
  - name: "read through the view and refused the table"
    run: cd /home/learner/lab/go-handover && test -s view.txt && cat view.txt
    expect: |
      3
      SELECT command denied to user 'godef'@'localhost' for table 'go3_items'
```
