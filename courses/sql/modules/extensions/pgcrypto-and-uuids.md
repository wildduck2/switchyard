---
id: pgcrypto-and-uuids
title: "pgcrypto and UUIDs"
summary: "Identifiers that are not numbers, hashes, a password you can store, and an encrypted column, with the readings that show which of them are safe defaults."
minutes: 28
objectives:
  - "Choose between a sequence, a random UUID and a time ordered UUID with the index cost in front of you"
  - "Read a UUID version out of the value and say what the version promises"
  - "Hash with the right function and know which hashes the server already has"
  - "Store a password so that the stored form cannot be reversed and can still be checked"
  - "Encrypt a value in a way that does not leak equality, and say why the simple function does"
  - "Say what each of the three engines gives you and where the two of them agree exactly"
---

Two jobs that come up in almost every schema, and both of them have a safe answer and an easy wrong one. The first is an identifier that does not come from a sequence. The second is anything to do with hashing or encryption, which is the extension this lesson is named after. The two belong in one lesson because they are the two places where somebody reaches for a cryptographic primitive, and because the server has grown enough of both that the question now is which of the things in front of you to use rather than how to add them.

The lab is the course database with three small tables built and dropped on the way through, and the course MySQL server and a SQLite file at the end. Nothing in the lesson uses a real key or a real password; every password is a lab one and every key is a string of lab characters, and the last section explains why a key written into a statement is the part of all of this that matters most.

## What the server already has

Both extensions are available and neither is installed.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select name, default_version, installed_version is null as not_installed, left(comment, 46) as comment from pg_available_extensions where name in ('pgcrypto', 'uuid-ossp') order by name"
pgcrypto|1.4|t|cryptographic functions
uuid-ossp|1.1|t|generate universally unique identifiers (UUIDs
```

Now the part that changes what you install. The server itself has grown UUID generation and a set of hash functions, so some of what these extensions were for is no longer their job.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select proname, pg_get_function_arguments(oid) as args, pg_get_function_result(oid) as result from pg_proc where pronamespace = 'pg_catalog'::regnamespace and (proname like 'uuid%' or proname = 'gen_random_uuid') order by proname, args"
gen_random_uuid||uuid
uuid_cmp|uuid, uuid|integer
uuid_eq|uuid, uuid|boolean
uuid_extract_timestamp|uuid|timestamp with time zone
uuid_extract_version|uuid|smallint
uuid_ge|uuid, uuid|boolean
uuid_gt|uuid, uuid|boolean
uuid_hash|uuid|integer
uuid_hash_extended|uuid, bigint|bigint
uuid_in|cstring|uuid
uuid_le|uuid, uuid|boolean
uuid_lt|uuid, uuid|boolean
uuid_ne|uuid, uuid|boolean
uuid_out|uuid|cstring
uuid_recv|internal|uuid
uuid_send|uuid|bytea
uuid_skipsupport|internal|void
uuid_sortsupport|internal|void
uuidv4||uuid
uuidv7||uuid
uuidv7|shift interval|uuid
```

Three generators in the server with no extension at all, which are the random one under two names and the time ordered one, with a second form of the time ordered one that takes an interval. Two functions read a version and a timestamp back out of a value. The rest of the list is the type's own support functions, which exist so that the type can be compared, hashed, sorted and sent over the wire.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select length(md5('pangolin')) as md5_characters, length(sha224('pangolin')) as sha224_bytes, length(sha256('pangolin')) as sha256_bytes, length(sha384('pangolin')) as sha384_bytes, length(sha512('pangolin')) as sha512_bytes"
32|28|32|48|64
```

```console runnable
$ psql -w -d learner -q -tA -c "select md5('pangolin') as md5"
4209f8e1b88e13b458c0666247eba380
```

Five hash functions in the server, which are the four in the SHA-2 family and the old one. That is enough for a checksum or a fingerprint, and it is the reason the first question about the extension is which of its thirty seven functions you actually need.

## An identifier that is not a number

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select pg_column_size(gen_random_uuid()) as uuid_bytes, pg_column_size(1::bigint) as bigint_bytes, pg_column_size(gen_random_uuid()::text) as as_text_bytes, length(gen_random_uuid()::text) as text_characters"
16|8|40|36
```

Sixteen bytes stored, against eight for a bigint. The text form is thirty six characters and costs forty bytes stored as text, which is the first and worst mistake with these: a column declared as text or as a character type holds the printed form and costs two and a half times what the type costs, compares as a string, and accepts anything. The type is in the module on [[data-types]] along with the rest of them, and the reason to use it here is that it is a fixed sixteen bytes and it validates.

Validating is more generous than it looks.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select 'a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11'::uuid = '{a0eebc999c0b4ef8bb6d6bb9bd380a11}'::uuid as braces_and_dashes, 'A0EEBC99-9C0B-4EF8-BB6D-6BB9BD380A11'::uuid = 'a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11'::uuid as case_folded"
t|t
```

Braces are accepted, the dashes are optional, and hexadecimal case is folded, so four spellings of one value are one value. What is not accepted is anything that is not sixteen bytes of hexadecimal.

```console runnable
$ psql -w -d learner -q -tA -c "select 'not-a-uuid'::uuid" 2>&1
ERROR:  invalid input syntax for type uuid: "not-a-uuid"
LINE 1: select 'not-a-uuid'::uuid
               ^
```

## Which version, and why it matters

A UUID carries its version in one nibble of the value, and the version says how the other bits were chosen. That is the whole of what a version means, and it is readable.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select uuid_extract_version(gen_random_uuid()) as from_gen_random, uuid_extract_version(uuidv4()) as from_v4, uuid_extract_version(uuidv7()) as from_v7"
4|4|7
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select substring(uuidv7()::text, 15, 1) as version_nibble, substring(uuidv4()::text, 15, 1) as v4_nibble, substring(uuidv7()::text, 20, 1) in ('8', '9', 'a', 'b') as variant_bits"
7|4|t
```

The random one is version four, which means that every bit except the version and variant bits came from the random source. The other is version seven, which means the first forty eight bits are a millisecond timestamp and the rest is random. The nibble is in the fifteenth character of the printed form and the variant is in the twentieth, which is always one of four values.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select uuid_extract_timestamp(uuidv7()) <= now() as not_in_the_future, now() - uuid_extract_timestamp(uuidv7()) < interval '1 second' as within_a_second, uuid_extract_timestamp(uuidv4()) is null as v4_has_no_timestamp"
t|t|t
```

The timestamp in a version seven value is a real timestamp, readable with no key and no lookup, and the same function on a version four value returns nothing because there is nothing in it to read. That cuts both ways: it is why a version seven identifier sorts by creation time, and it is why a version seven identifier in a URL tells anybody who looks when the row was made.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select uuid_extract_timestamp(uuidv7(interval '1 hour')) > now() as shifted_forward, uuid_extract_timestamp(uuidv7(interval '-1 hour')) < now() as shifted_back"
t|t
```

The second form of the generator shifts that timestamp, which is for loading rows whose real creation time is not now.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(distinct gen_random_uuid()) as distinct_of_1000 from generate_series(1, 1000)"
1000
```

A thousand values with no collision is not a proof of anything, but it is the right shape of evidence: there is no coordination anywhere in this, no sequence and no server round trip, which is the reason to use a UUID at all. An identifier a client can make before it talks to the database is an identifier that works across shards, in an offline client, and in a queue of rows that have not been inserted yet.

Now the difference that matters in practice.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "with a as (select g as arrived, uuidv7() as u from generate_series(1, 100) g) select count(*) as made, (select count(*) from (select arrived, row_number() over (order by u) as by_value from a) z where arrived <> by_value) as out_of_order from a"
100|0
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "with a as (select g as arrived, uuidv4() as u from generate_series(1, 100) g) select count(*) as made, (select count(*) from (select arrived, row_number() over (order by u) as by_value from a) z where arrived <> by_value) > 90 as nearly_all_out_of_order from a"
100|t
```

A hundred version seven values generated in order sort in that order, every one of them. A hundred version four values do not: more than ninety of the hundred are in a different position by value than by arrival. That is not an aesthetic point, which the next section measures.

## What the ordering costs in an index

Three tables with a hundred thousand rows each, identical except for what the primary key is.

```console runnable
$ psql -w -d learner -q -c "create table pc_t1 (id bigint generated always as identity primary key, payload text)"
```

```console runnable
$ psql -w -d learner -q -c "create table pc_t2 (id uuid primary key default uuidv4(), payload text)"
```

```console runnable
$ psql -w -d learner -q -c "create table pc_t3 (id uuid primary key default uuidv7(), payload text)"
```

```console runnable
$ psql -w -d learner -q -c "insert into pc_t1 (payload) select 'row ' || g from generate_series(1, 100000) g"
```

```console runnable
$ psql -w -d learner -q -c "insert into pc_t2 (payload) select 'row ' || g from generate_series(1, 100000) g"
```

```console runnable
$ psql -w -d learner -q -c "insert into pc_t3 (payload) select 'row ' || g from generate_series(1, 100000) g"
```

```console runnable
$ psql -w -d learner -q -c "vacuum (analyze) pc_t1, pc_t2, pc_t3"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select relname, pg_relation_size(relid) as table_bytes from pg_stat_user_tables where relname in ('pc_t1', 'pc_t2', 'pc_t3') order by relname"
pc_t1|5210112
pc_t2|6021120
pc_t3|6021120
```

The two UUID tables are the same size as each other and about fifteen per cent larger than the bigint one, which is the eight extra bytes per row showing up where you would expect. The index is where the versions part company.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select pg_indexes_size('pc_t1') as bigint_index_bytes, pg_indexes_size('pc_t3') as v7_index_bytes"
2260992|3178496
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select pg_indexes_size('pc_t2') > pg_indexes_size('pc_t3') * 13 / 10 as v4_at_least_a_third_bigger, pg_indexes_size('pc_t2') < pg_indexes_size('pc_t3') * 15 / 10 as and_under_half_again, pg_indexes_size('pc_t1') < pg_indexes_size('pc_t3') as bigint_smallest"
t|t|t
```

The bigint index is the smallest, the version seven index is about forty per cent larger than it, and the version four index is at least a third larger again than the version seven one. The reason is the thing the previous section measured. Inserting in ascending order fills each index page and moves on, so the pages end up nearly full. Inserting in random order puts every new entry in the middle of the index, which splits pages that were already there and leaves both halves half empty. The module on [[indexes]] has the page splitting in detail; the number to carry out of here is that choosing the random version costs about forty per cent of the primary key index, for ever, and the reason to choose it anyway would be that you do not want the creation time readable.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select a.attname, t.typname, a.attlen from pg_attribute a join pg_type t on t.oid = a.atttypid where a.attrelid = 'pc_t2'::regclass and a.attnum > 0 order by a.attnum"
id|uuid|16
payload|text|-1
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select avg(pg_column_size(id))::int from pc_t1) as bigint_column, (select avg(pg_column_size(id))::int from pc_t2) as uuid_column"
8|16
```

Sixteen bytes in the column and sixteen bytes in the row, which is the honest cost of the type, and the only number in this section that does not depend on the order things arrive in.

```console runnable
$ psql -w -d learner -q -c "drop table pc_t1, pc_t2, pc_t3"
```

## The older extension, and what it still adds

Before the server had any of this, the way to get a UUID was an extension, and it is still there.

```console runnable
$ psql -w -d learner -q -c 'create extension "uuid-ossp"'
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select proname, pg_get_function_arguments(oid) as args from pg_proc where oid in (select objid from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'uuid-ossp') and classid = 'pg_proc'::regclass) order by proname"
uuid_generate_v1|
uuid_generate_v1mc|
uuid_generate_v3|namespace uuid, name text
uuid_generate_v4|
uuid_generate_v5|namespace uuid, name text
uuid_nil|
uuid_ns_dns|
uuid_ns_oid|
uuid_ns_url|
uuid_ns_x500|
```

Ten functions, and most of them are no longer the reason to install it.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select uuid_extract_version(uuid_generate_v1()) as v1, uuid_extract_version(uuid_generate_v1mc()) as v1mc, uuid_extract_version(uuid_generate_v4()) as v4, uuid_extract_version(uuid_generate_v3(uuid_ns_dns(), 'example.com')) as v3, uuid_extract_version(uuid_generate_v5(uuid_ns_dns(), 'example.com')) as v5"
1|1|4|3|5
```

Five versions. The fourth is the same thing the server now does, so that one is a duplicate. The first is the original time based scheme, and the plain form of it embeds the network hardware address of the machine the server runs on, which is a thing to know before putting one in a URL; the multicast form replaces that field with random bits, which is why it exists. The two that are still worth having are the third and the fifth.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select uuid_generate_v3(uuid_ns_dns(), 'example.com') as v3_of_a_name, uuid_generate_v5(uuid_ns_dns(), 'example.com') as v5_of_the_same_name"
9073926b-929f-31c2-abc9-fad77ae3e8eb|cfbff0d1-9375-5685-968c-48ce8b15ae17
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select uuid_generate_v5(uuid_ns_dns(), 'example.com') = uuid_generate_v5(uuid_ns_dns(), 'example.com') as twice_the_same, uuid_generate_v4() = uuid_generate_v4() as v4_twice_the_same"
t|f
```

Those are not random at all. They are a hash of a name inside a namespace, so the same name gives the same value every time, on any machine, for ever. The third version hashes with the old algorithm and the fifth with the modern one, so the fifth is the one to use. That is the whole reason to install this extension on a server that already has the other two: it is the only way to turn a name you already have into an identifier that everybody computes the same way without agreeing on anything.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select uuid_nil() as nil, uuid_ns_dns() as dns, uuid_ns_url() as url, uuid_ns_oid() as oid, uuid_ns_x500() as x500"
00000000-0000-0000-0000-000000000000|6ba7b810-9dad-11d1-80b4-00c04fd430c8|6ba7b811-9dad-11d1-80b4-00c04fd430c8|6ba7b812-9dad-11d1-80b4-00c04fd430c8|6ba7b814-9dad-11d1-80b4-00c04fd430c8
```

Four of those constants are the namespaces from the specification and the fifth is the all zero value, which is a conventional way to say no identifier at all.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_proc where proname = 'uuid_generate_v4' and pronamespace = 'public'::regnamespace) as from_the_extension, (select count(*) from pg_proc where proname = 'uuidv4' and pronamespace = 'pg_catalog'::regnamespace) as in_the_server"
1|1
```

```console runnable
$ psql -w -d learner -q -c 'drop extension "uuid-ossp"'
```

## What pgcrypto brought

```console runnable
$ psql -w -d learner -q -c "create extension pgcrypto"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as functions, (select count(distinct proname) from pg_proc where oid in (select objid from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'pgcrypto') and classid = 'pg_proc'::regclass)) as names from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'pgcrypto') and classid = 'pg_proc'::regclass"
37|23
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select proname, count(*) as forms from pg_proc where oid in (select objid from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'pgcrypto') and classid = 'pg_proc'::regclass) group by 1 order by 1"
armor|2
crypt|1
dearmor|1
decrypt|1
decrypt_iv|1
digest|2
encrypt|1
encrypt_iv|1
fips_mode|1
gen_random_bytes|1
gen_random_uuid|1
gen_salt|2
hmac|2
pgp_armor_headers|1
pgp_key_id|1
pgp_pub_decrypt|3
pgp_pub_decrypt_bytea|3
pgp_pub_encrypt|2
pgp_pub_encrypt_bytea|2
pgp_sym_decrypt|2
pgp_sym_decrypt_bytea|2
pgp_sym_encrypt|2
pgp_sym_encrypt_bytea|2
```

Thirty seven functions under twenty three names, and the list separates into four jobs. There is hashing, which is the two argument digest and the keyed version of it. There is password storage, which is the pair of functions near the top. There is the PGP family, which is the eight functions with that prefix plus the two that wrap and unwrap the text form. And there is the raw block cipher, which is the four short names and the one that generates random bytes.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select proname, provolatile from pg_proc where proname in ('crypt', 'gen_salt', 'digest', 'hmac', 'encrypt', 'pgp_sym_encrypt', 'gen_random_bytes') and pronamespace = 'public'::regnamespace group by 1, 2 order by 1"
crypt|i
digest|i
encrypt|i
gen_random_bytes|v
gen_salt|v
hmac|i
pgp_sym_encrypt|v
```

That reading decides more than it looks. A hash is immutable, so it can be indexed and used in a generated column. Anything that generates a salt, a random byte or a PGP message is volatile, so none of those can be, which is the reason a hashed password column is stored by the application or a trigger rather than generated.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select fips_mode() as fips"
f
```

## Hashing

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select a as algorithm, length(digest('pangolin', a)) as bytes, left(encode(digest('pangolin', a), 'hex'), 24) as first_twelve_bytes from unnest(array['md5', 'sha1', 'sha224', 'sha256', 'sha384', 'sha512']) a"
md5|16|4209f8e1b88e13b458c06662
sha1|20|6038a9d9e17386f28a01984b
sha224|28|444b70ea68206d3e105bf2bb
sha256|32|f1aad40ae581652d64987994
sha384|48|6d7ad28f5cb7e4e33e5fc0b4
sha512|64|4ce2c62b426febddda291d72
```

Six algorithms, and the byte count is the number in the name divided by eight, which is worth saying because the hex form is twice as long and that is where off by two mistakes with column widths come from.

```console runnable
$ psql -w -d learner -q -tA -c "select encode(digest('pangolin', 'sha3-256'), 'hex') as sha3_256"
0967195212f111b441a964221694c3364be2251a5aa6ded92dc4d9211d53fc7b
```

The newer family is there as well, named with the length after the family. Note that the function takes the algorithm as a string, so a typing mistake is a run time error rather than a compile time one.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select md5('pangolin') = encode(digest('pangolin', 'md5'), 'hex') as md5_agrees, encode(sha256('pangolin'), 'hex') = encode(digest('pangolin', 'sha256'), 'hex') as sha256_agrees"
t|t
```

```console runnable
$ psql -w -d learner -q -tA -c "select encode(digest('pangolin', 'nosuchalgo'), 'hex')" 2>&1
ERROR:  Cannot use "nosuchalgo": No such hash algorithm
```

The last reading is the one that matters for a real schema. The server's own functions give exactly the same bytes as the extension's, so hashing alone is not a reason to install anything. What the extension adds over them is the keyed hash, the password functions and the ciphers.

## A keyed hash

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select length(hmac('pangolin', 'labkey', 'sha256')) as bytes, left(encode(hmac('pangolin', 'labkey', 'sha256'), 'hex'), 24) as first_twelve_bytes, hmac('pangolin', 'labkey', 'sha256') = hmac('pangolin', 'otherkey', 'sha256') as other_key_the_same"
32|8b40d484b66b34b986a60021|f
```

A plain hash tells you whether two things are the same. A keyed hash tells you whether something was produced by somebody who had the key, which is a different question and the one you want for a signed token or a webhook body. The same message under a different key gives a different answer, which is the whole of the mechanism.

## Storing a password

This is the one place in the lesson where getting it wrong is a security bug rather than a performance problem, and the function names are unhelpful, so read this section twice.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select left(gen_salt('bf'), 7) as bf_prefix, left(gen_salt('md5'), 3) as md5_prefix, length(gen_salt('bf')) as bf_length, length(gen_salt('md5')) as md5_length, length(gen_salt('des')) as des_length, length(gen_salt('xdes')) as xdes_length"
$2a$06$|$1$|29|11|2|9
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select left(gen_salt('bf', 4), 7) as cost_four, left(gen_salt('bf', 10), 7) as cost_ten"
$2a$04$|$2a$10$
```

The salt generator takes an algorithm and, for the modern one, a cost. The cost is in the prefix of the salt, which is how it survives into the stored value, and it is the number of rounds as a power of two, so adding one doubles the work. The default is six, which is low for anything real.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select length(crypt('labpass', gen_salt('bf'))) as bf_hash_length, left(crypt('labpass', gen_salt('bf')), 7) as bf_hash_prefix, length(crypt('labpass', gen_salt('md5'))) as md5_hash_length, length(crypt('labpass', gen_salt('des'))) as des_hash_length"
60|$2a$06$|34|13
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select crypt('labpass', gen_salt('bf')) = crypt('labpass', gen_salt('bf')) as two_hashes_equal"
f
```

Two hashes of the same password are different, because each one has its own salt. That is the point of a salt, and it is also what makes the obvious way of checking a password wrong: you cannot hash the input and compare it to the stored string.

```console runnable
$ H1=$(psql -w -d learner -q -tA -c "select crypt('labpass', gen_salt('bf'))")
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select crypt('labpass', '$H1') = '$H1' as right_password, crypt('wrongpass', '$H1') = '$H1' as wrong_password, length('$H1') as stored_length"
t|f|60
```

The way it works is that the stored value is passed in where the salt goes. The function reads the algorithm and the cost and the salt out of the front of the stored string, hashes the input the same way, and the result is equal if and only if the password was right. The comparison is a string comparison of two values of the same length, which is what you want.

Now the trap.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select length(crypt('labpass', 'nosuchsalt')) as hash_length, left(crypt('labpass', 'nosuchsalt'), 2) as the_salt_it_used"
13|no
```

That is not an error. Any string can be a salt, and a string that does not begin with one of the algorithm markers is read as the old scheme, which uses the first two characters as the salt, truncates the password to eight characters, and produces a thirteen character hash that a modern machine tries in bulk. There is no warning. The rule that follows is short: the second argument of the password function is always a call to the salt generator or a value read back out of the table, and never a literal.

The other half of the rule belongs to the module on [[roles-and-security]], and it is that the password arrives in a statement, so it is in the server log if statement logging is on and in the statement statistics view described in the module on [[monitoring]]. Hashing in the database means sending the plaintext to the database.

## Encrypting a value

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select length(pgp_sym_encrypt('pangolin', 'labpass')) as cipher_bytes, length('pangolin') as plain_bytes"
74|8
```

```console runnable
$ psql -w -d learner -q -tA -c "select pgp_sym_decrypt(pgp_sym_encrypt('pangolin', 'labpass'), 'labpass') as back"
pangolin
```

Seventy four bytes for eight bytes of input, which is a message format rather than a cipher output: there is a header, a salt derived key, the cipher, and an integrity check.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select pgp_sym_encrypt('pangolin', 'labpass') = pgp_sym_encrypt('pangolin', 'labpass') as twice_the_same"
f
```

```console runnable
$ psql -w -d learner -q -tA -c "select pgp_sym_decrypt(pgp_sym_encrypt('pangolin', 'labpass'), 'wrongpass')" 2>&1
ERROR:  Wrong key or corrupt data
```

Two things in those two readings. The same input twice gives two different outputs, which is what you want from an encrypted column, because a deterministic one tells anybody who can read the table which rows hold the same value. And a wrong password is an error rather than a wrong answer, because the message carries an integrity check, so the function can tell.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select length(armor(pgp_sym_encrypt('pangolin', 'labpass'))) as armored_characters, left(armor(pgp_sym_encrypt('pangolin', 'labpass')), 27) as first_line"
163|-----BEGIN PGP MESSAGE-----
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select key, value from pgp_armor_headers(armor('pangolin'::bytea, array['Comment'], array['for the lesson']))"
Comment|for the lesson
```

The text form is for putting a value somewhere that will not carry bytes, and it costs about half again on top. It can carry headers of your own, which come back out as rows.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select length(pgp_sym_encrypt(repeat('pangolin ', 200), 'labpass', 'compress-algo=1')) as deflate, length(pgp_sym_encrypt(repeat('pangolin ', 200), 'labpass', 'compress-algo=0')) as none, length(repeat('pangolin ', 200)) as plain_bytes"
95|1868|1800
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select length(pgp_sym_encrypt('pangolin', 'labpass', 'cipher-algo=aes256')) as aes256, length(pgp_sym_encrypt('pangolin', 'labpass', 'cipher-algo=aes128')) as aes128, length(pgp_sym_encrypt('pangolin', 'labpass', 's2k-count=65536')) as more_rounds"
74|74|74
```

Compression is off by default and turning it on is dramatic on text that repeats, which eighteen hundred bytes of one phrase certainly does. The cipher is chosen by an option too, and the length does not change when you change it, so you cannot tell from the stored value which cipher was used; the format records it inside.

## The raw block cipher, and why it is the wrong default

The short function names look like the obvious thing to reach for. They are not.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select encode(encrypt('pangolin', 'labkey0123456789'::bytea, 'aes'), 'hex') as ciphertext, length(encrypt('pangolin', 'labkey0123456789'::bytea, 'aes')) as cipher_bytes, length('pangolin') as plain_bytes"
f7f5bf0e76d2d2be53e6535a5124e6d7|16|8
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select encrypt('pangolin', 'labkey0123456789'::bytea, 'aes') = encrypt('pangolin', 'labkey0123456789'::bytea, 'aes') as twice_the_same, convert_from(decrypt(encrypt('pangolin', 'labkey0123456789'::bytea, 'aes'), 'labkey0123456789'::bytea, 'aes'), 'utf8') as back"
t|pangolin
```

Sixteen bytes out for eight bytes in, and the same input gives the same output every time. Deterministic encryption of a column means equal values are visibly equal, which for a column like a name or a postcode is most of what an attacker wanted to know. The round trip works, which is why this gets used.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select length(encrypt('seven'::bytea, 'labkey0123456789'::bytea, 'aes')) as five_in, length(encrypt(repeat('pangolin', 2)::bytea, 'labkey0123456789'::bytea, 'aes')) as sixteen_in, length(encrypt(repeat('pangolin', 4)::bytea, 'labkey0123456789'::bytea, 'aes')) as thirty_two_in"
16|32|48
```

The output is a whole number of sixteen byte blocks, always strictly more than the input, because the padding is mandatory and a full block of padding is added when the input is already a multiple of the block size. Turning the padding off only works if the input is already a multiple.

```console runnable
$ psql -w -d learner -q -tA -c "select length(encrypt('pangolin', 'labkey0123456789'::bytea, 'aes-cbc/pad:none'))" 2>&1
ERROR:  encrypt error: Encryption failed
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select length(encrypt('pangolin', 'labkey0123456789'::bytea, 'aes-ecb')) as ecb_bytes, encrypt('pangolin', 'labkey0123456789'::bytea, 'aes-ecb') = encrypt('pangolin', 'labkey0123456789'::bytea, 'aes-cbc') as ecb_equals_cbc"
16|t
```

That last reading is the one to understand. Two different chaining modes gave exactly the same bytes, which can only happen if the initialisation vector is all zeros. It is. The default is a zero vector, which makes the first block of chained mode identical to unchained mode, and for an eight byte input that is the whole output. There is a form that takes a vector.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select encrypt_iv('pangolin', 'labkey0123456789'::bytea, 'labiv01234567890'::bytea, 'aes') = encrypt_iv('pangolin', 'labkey0123456789'::bytea, 'labiv09876543210'::bytea, 'aes') as two_ivs_the_same, convert_from(decrypt_iv(encrypt_iv('pangolin', 'labkey0123456789'::bytea, 'labiv01234567890'::bytea, 'aes'), 'labkey0123456789'::bytea, 'labiv01234567890'::bytea, 'aes'), 'utf8') as back"
f|pangolin
```

Two different vectors give two different outputs for the same input, and the round trip needs the same vector back, which means the vector has to be stored next to the value. At that point you have written the first two steps of the message format the PGP functions already implement, which is the argument for using them instead.

## Random bytes

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select length(gen_random_bytes(16)) as sixteen, length(gen_random_bytes(1024)) as the_most, length(encode(gen_random_bytes(16), 'base64')) as as_base64"
16|1024|24
```

```console runnable
$ psql -w -d learner -q -tA -c "select length(gen_random_bytes(1025))" 2>&1
ERROR:  Length not in range
```

A kilobyte at a time, from the same source the random UUID generator uses, which is the right thing for a token or a one time code. The base64 form of sixteen bytes is twenty four characters, which is the number to use when sizing a column for one.

```console runnable
$ psql -w -d learner -q -c "drop extension pgcrypto"
```

## The same question in MySQL

There is no extension to install. The identifier functions and the cryptographic functions are both built in, and the differences are in the detail.

```console runnable
$ mysql learner -t -e "select length(uuid()) as characters, is_uuid(uuid()) as valid, length(uuid_to_bin(uuid())) as bytes, substring(uuid(), 15, 1) as version_nibble, uuid() = uuid() as twice_the_same"
+------------+-------+-------+----------------+----------------+
| characters | valid | bytes | version_nibble | twice_the_same |
+------------+-------+-------+----------------+----------------+
|         36 |     1 |    16 | 1              |              0 |
+------------+-------+-------+----------------+----------------+
```

```console runnable
$ mysql learner -t -e "select is_uuid('not-a-uuid') as bad, is_uuid('6ccd780c-baba-1026-9564-5b8c656024db') as good, is_uuid(null) is null as null_in"
+------+------+---------+
| bad  | good | null_in |
+------+------+---------+
|    0 |    1 |       1 |
+------+------+---------+
```

```console runnable
$ mysql learner -e "select hex(uuid_to_bin('not-a-uuid'))" 2>&1
ERROR 1411 (HY000) at line 1: Incorrect string value: 'not-a-uuid' for function uuid_to_bin
```

Thirty six characters, sixteen bytes packed, and the version nibble is one, which is the time based scheme with the hardware address in it. There is no version four or version seven generator anywhere in the server, so an application that wants a random identifier generates it itself. The validity test is a function rather than a type, which is the real difference: the column is a sixteen byte binary one and nothing stops a wrong value going into it.

```console runnable
$ mysql learner -t -e "select hex(uuid_to_bin('6ccd780c-baba-1026-9564-5b8c656024db', 0)) as not_swapped, hex(uuid_to_bin('6ccd780c-baba-1026-9564-5b8c656024db', 1)) as swapped"
+----------------------------------+----------------------------------+
| not_swapped                      | swapped                          |
+----------------------------------+----------------------------------+
| 6CCD780CBABA102695645B8C656024DB | 1026BABA6CCD780C95645B8C656024DB |
+----------------------------------+----------------------------------+
```

```console runnable
$ mysql learner -t -e "select bin_to_uuid(uuid_to_bin('6ccd780c-baba-1026-9564-5b8c656024db', 1), 1) = '6ccd780c-baba-1026-9564-5b8c656024db' as roundtrip, bin_to_uuid(uuid_to_bin('6ccd780c-baba-1026-9564-5b8c656024db', 1), 0) = '6ccd780c-baba-1026-9564-5b8c656024db' as wrong_flag"
+-----------+------------+
| roundtrip | wrong_flag |
+-----------+------------+
|         1 |          0 |
+-----------+------------+
```

That pair is the interesting one. The packing function has a flag that moves the two timestamp fields to the front, which turns the time based identifier into something that sorts by time and therefore inserts in order. It is the same page splitting argument from the index section, answered by rearranging the bytes rather than by a new version, and it is why anybody using these as a primary key there has the flag set. The flag has to match on the way back out or the value is wrong with no error.

```console runnable
$ mysql learner -t -e "select uuid_short() < uuid_short() as increasing, length(cast(uuid_short() as char)) as digits"
+------------+--------+
| increasing | digits |
+------------+--------+
|          1 |     18 |
+------------+--------+
```

There is also a short form, which is a sixty four bit increasing integer rather than a UUID, unique within the server rather than universally.

```console runnable
$ mysql learner -t -e "select md5('pangolin') as md5, sha1('pangolin') as sha1"
+----------------------------------+------------------------------------------+
| md5                              | sha1                                     |
+----------------------------------+------------------------------------------+
| 4209f8e1b88e13b458c0666247eba380 | 6038a9d9e17386f28a01984b420206b8b30770da |
+----------------------------------+------------------------------------------+
```

```console runnable
$ mysql learner -t -e "select length(sha2('pangolin', 256)) as sha256_characters, length(sha2('pangolin', 512)) as sha512_characters, sha2('pangolin', 0) = sha2('pangolin', 256) as zero_means_256, sha2('pangolin', 123) is null as bad_length"
+-------------------+-------------------+----------------+------------+
| sha256_characters | sha512_characters | zero_means_256 | bad_length |
+-------------------+-------------------+----------------+------------+
|                64 |               128 |              1 |          1 |
+-------------------+-------------------+----------------+------------+
```

```console runnable
$ mysql learner -t -e "select sha2('pangolin', 256) as sha256"
+------------------------------------------------------------------+
| sha256                                                           |
+------------------------------------------------------------------+
| f1aad40ae581652d64987994dd572c44db4e326b3132d5e313fa04df97488a5c |
+------------------------------------------------------------------+
```

The hash family is one function with the length as an argument, zero means two hundred and fifty six, and an unsupported length gives a null rather than an error, which is a trap in a column default. The values agree with the other engine exactly, which they have to.

```console runnable
$ mysql learner -t -e "select length(random_bytes(16)) as bytes, length(to_base64(random_bytes(16))) as as_base64"
+-------+-----------+
| bytes | as_base64 |
+-------+-----------+
|    16 |        24 |
+-------+-----------+
```

```console runnable
$ mysql learner -e "select length(random_bytes(1025))" 2>&1
ERROR 1690 (22003) at line 1: length value is out of range in 'random_bytes'
```

```console runnable
$ mysql learner -t -e "select @@block_encryption_mode as mode"
+-------------+
| mode        |
+-------------+
| aes-128-ecb |
+-------------+
```

```console runnable
$ mysql learner -t -e "select hex(aes_encrypt('pangolin', 'labkey0123456789')) as ciphertext, length(aes_encrypt('pangolin', 'labkey0123456789')) as cipher_bytes, length('pangolin') as plain_bytes"
+----------------------------------+--------------+-------------+
| ciphertext                       | cipher_bytes | plain_bytes |
+----------------------------------+--------------+-------------+
| F7F5BF0E76D2D2BE53E6535A5124E6D7 |           16 |           8 |
+----------------------------------+--------------+-------------+
```

Read the ciphertext in that reading next to the one from the raw cipher in the Postgres section. They are the same sixteen bytes. Both engines default to the same cipher, the same block mode, no initialisation vector and the key used directly, so the same key and the same plaintext give the same answer in both, which is a neat demonstration that the simple function in either engine is doing the simplest possible thing.

```console runnable
$ mysql learner -t -e "select aes_encrypt('pangolin', 'labkey0123456789') = aes_encrypt('pangolin', 'labkey0123456789') as twice_the_same, aes_decrypt(aes_encrypt('pangolin', 'labkey0123456789'), 'labkey0123456789') = 'pangolin' as roundtrip"
+----------------+-----------+
| twice_the_same | roundtrip |
+----------------+-----------+
|              1 |         1 |
+----------------+-----------+
```

```console runnable
$ mysql learner -t -e "select hex(aes_encrypt('pangolin', 'labkey0123456789')) = hex(aes_encrypt('pangolin', 'labkey012345678')) as fifteen_byte_key_the_same"
+---------------------------+
| fifteen_byte_key_the_same |
+---------------------------+
|                         0 |
+---------------------------+
```

Deterministic, reversible, and sensitive to the key in a way that is worth knowing about: a key that is not the right length for the cipher is folded into one by exclusive or rather than refused, so a fifteen character key is accepted and gives a different answer. Nothing tells you the key was the wrong size.

```console runnable
$ mysql learner -t -e "set session block_encryption_mode = 'aes-256-cbc'; select @@block_encryption_mode as mode, length(aes_encrypt('pangolin', 'labkey0123456789', 'labiv01234567890')) as cipher_bytes"
+-------------+--------------+
| mode        | cipher_bytes |
+-------------+--------------+
| aes-256-cbc |           16 |
+-------------+--------------+
```

```console runnable
$ mysql learner -e "set session block_encryption_mode = 'aes-256-cbc'; select length(aes_encrypt('pangolin', 'labkey0123456789'))" 2>&1
ERROR 1582 (42000) at line 1: Incorrect parameter count in the call to native function 'aes_encrypt'
```

```console runnable
$ mysql learner -t -e "select aes_decrypt(aes_encrypt('pangolin', 'labkey0123456789'), 'wrongkey01234567') is null as wrong_key_gives_null"
+----------------------+
| wrong_key_gives_null |
+----------------------+
|                    1 |
+----------------------+
```

Changing the mode to a chained one with a longer key is one session variable, and in that mode the vector is required, so the two argument call that worked a moment ago becomes an error about the parameter count. A wrong key gives a null rather than an error, because there is no integrity check in the format at all, which is the biggest difference from the PGP functions.

```console runnable
$ mysql learner -e "select crypt('labpass', 'ab')" 2>&1
ERROR 1305 (42000) at line 1: FUNCTION learner.crypt does not exist
```

```console runnable
$ mysql learner -e "select password('labpass')" 2>&1
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near '('labpass')' at line 1
```

There is no password hashing function. The one from the old versions of the server was removed, and there is no equivalent of the salt and cost pair, so password hashing there is done by the application or left to the authentication plugin on the account itself.

```console runnable
$ mysql learner -t -e "select length(compress(repeat('pangolin ', 200))) as compressed, length(repeat('pangolin ', 200)) as plain, uncompress(compress(repeat('pangolin ', 200))) = repeat('pangolin ', 200) as roundtrip"
+------------+-------+-----------+
| compressed | plain | roundtrip |
+------------+-------+-----------+
|         35 |  1800 |         1 |
+------------+-------+-----------+
```

## And in SQLite

```console runnable
$ sqlite3 pc.db "select length(hex(randomblob(16))) as characters, length(randomblob(16)) as bytes"
32|16
```

```console runnable
$ sqlite3 pc.db "select lower(hex(randomblob(16))) = lower(hex(randomblob(16))) as twice_the_same"
0
```

Random bytes, and the hex of them, which is as close to a UUID as the engine gets: there is no type, no validation and no version bits, so a value made this way is a sixteen byte blob that happens to look like one.

```console runnable
$ sqlite3 pc.db "select name, narg from pragma_function_list() where name in ('md5', 'sha1', 'sha2', 'sha3', 'uuid', 'crypt', 'encrypt') order by name, narg"
sha3|1
sha3|2
```

```console runnable
$ sqlite3 pc.db "select length(sha3('pangolin')) as bytes, lower(hex(sha3('pangolin', 256))) as sha3_256"
32|0967195212f111b441a964221694c3364be2251a5aa6ded92dc4d9211d53fc7b
```

One hash family, from the newer specification, in a one argument and a two argument form. The value is the same as the one the other engine produced for the same input, which is the third time in this lesson that two different engines agreed to the byte.

```console runnable
$ sqlite3 pc.db "select md5('pangolin')" 2>&1
Error: in prepare, no such function: md5
  select md5('pangolin')
         ^--- error here
```

```console runnable
$ sqlite3 pc.db "select uuid()" 2>&1
Error: in prepare, no such function: uuid
  select uuid()
         ^--- error here
```

No older hash, no identifier generator, and no cipher of any kind. An application that needs any of those in this engine either loads an extension at run time, which the previous lesson measured, or does the work outside the database, which is the usual answer.

```console runnable
$ sqlite3 pc.db "select typeof(randomblob(16)) as blob_type, typeof(hex(randomblob(16))) as hex_type, typeof(random()) as random_type"
blob|text|integer
```

## Clearing up

```console runnable
$ rm -f pc.db
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_extension where extname in ('pgcrypto', 'uuid-ossp')) as extensions_left, (select count(*) from pg_tables where schemaname = 'public' and tablename like 'pc%') as tables_left"
0|0
```

```console runnable
$ ls pc.db 2>&1 | sed 's/.*: //'
No such file or directory
```

## What to remember

A UUID is sixteen bytes in the type and forty in a text column, and the version nibble in the value says how the rest of the bits were chosen.

The random version does not sort, which splits index pages all the way down and costs about forty per cent of the primary key index against the time ordered version; the time ordered version costs you a readable creation time in every identifier.

The two versions worth installing the older extension for are the name based ones, because the same name gives the same identifier everywhere with nothing to agree on.

The server already has the SHA family and gives the same bytes as the extension, so hashing on its own is not a reason to install anything; the keyed hash, the password functions and the ciphers are.

A password is stored by hashing with a generated salt and checked by passing the stored value back in where the salt goes, and any other string in that argument is silently the old weak scheme.

The PGP functions give a different output every time, carry an integrity check so a wrong password is an error, and record the cipher inside the message; the short cipher functions are deterministic with a zero vector, which makes equal values visibly equal.

MySQL has no random UUID generator, no password hashing and no integrity check in its cipher, but it does have a flag that rearranges the time based identifier so it sorts, and SQLite has random bytes and one hash family and nothing else.
```quiz
id: pc-q1
question: Two tables of a hundred thousand rows differ only in their primary key, one a random UUID and one a time ordered UUID. The index on the random one is a third larger. Why?
options:
  - text: A random key lands in the middle of the index, which splits pages that were already there and leaves both halves half empty
    correct: true
    explain: The bigint index came to 2260992 bytes and the version seven one to 3178496, and the version four one was more than thirty per cent larger again than that. Inserting in ascending order fills a page and moves on, so the pages end up nearly full. Inserting in random order splits a full page in two and both halves stay half full, and that happens all the way down the tree. The measured ordering in the lesson is the cause, where a hundred version seven values arrived in sort order and more than ninety of a hundred version four values did not.
  - text: The random version is a longer value, so there is more to store per entry
    why: Both are the same type and the same sixteen bytes. The lesson prints the length of each and the two tables themselves came out the same size.
  - text: The random generator cannot be used in a primary key without an extra uniqueness structure
    why: Nothing extra is built. Both tables have one primary key index and the lesson lists exactly those.
  - text: The index on a random key stores the generation order as well as the value
    why: A btree index stores the key and a pointer to the row and nothing about when it arrived.
```
```quiz
id: pc-q2
question: The same function reads a timestamp out of a version seven UUID and returns nothing for a version four one. What does that tell you to weigh before choosing version seven?
options:
  - text: Every identifier made that way carries its own creation time in the open, readable by anybody who has the value
    correct: true
    explain: The first forty eight bits of a version seven value are a millisecond timestamp, which is what makes it sort and what makes it leak. The lesson reads a real timestamp back out with no key and no table lookup, and gets a null for the version four value because there is nothing in it to read. So the choice is a genuine trade, where the time ordered version buys about a third of the primary key index and sells the creation time of every row it names.
  - text: Version four values cannot be sorted at all, so they need a separate timestamp column
    why: They sort perfectly well as values. What they do not do is sort in creation order, and a created column is a normal thing to have either way.
  - text: The function is only an estimate, so the time it returns may be wrong by some margin
    why: It reads a field that is a millisecond timestamp by definition. The lesson compares it against the clock and the comparison is true.
  - text: Version seven needs the server clock to be correct or the values stop being unique
    why: The random tail is what carries uniqueness. A clock that moved backwards would spoil the ordering, not the uniqueness.
```
```quiz
id: pc-q3
question: A server already has random and time ordered UUID generators built in. What is still a reason to install the older extension?
options:
  - text: The two name based versions, which turn a name inside a namespace into the same identifier on every machine for ever
    correct: true
    explain: The extension offers five versions, of which the fourth duplicates what the server already does and the first embeds the network hardware address of the machine. The third and fifth are a hash of a name within a namespace, so the same name gives the same value anywhere, with nothing to coordinate and nothing to store. The fifth uses the modern hash and is the one to reach for. Everything else in the extension is either already in the server or a thing to avoid.
  - text: It is the only way to generate a UUID inside a transaction
    why: All of the generators work anywhere an expression works. Nothing about transactions comes into it.
  - text: Its generator is faster, because the extension is written in C and the server functions are not
    why: Both are C functions in a shared library. The lesson measures no such difference and none is claimed.
  - text: It validates the text form, which the type on its own does not
    why: The type validates on input. The lesson shows four spellings of one value accepted and a bad value refused with no extension installed.
```
```quiz
id: pc-q4
question: You are checking a password against a hashed value stored in a table. What goes in the second argument of the hashing function?
options:
  - text: The stored value itself, which carries the algorithm and the cost and the salt in its own prefix
    correct: true
    explain: The function reads the algorithm, the cost and the salt out of the front of whatever it is given and hashes the input the same way, so passing the stored string back in reproduces the stored string exactly when the password was right. That is why two hashes of one password are different and still both checkable, and it is why hashing the input on its own and comparing strings cannot work. The lesson does the comparison both ways and the wrong password comes out false.
  - text: A freshly generated salt, the same way the value was first created
    why: A new salt gives a new hash, which will not equal the stored one. The lesson generates two hashes of the same password and they differ.
  - text: The salt, stored separately in its own column alongside the hash
    why: There is no separate column. The salt is inside the stored value, which is the whole convenience of the format.
  - text: The algorithm name, so the function knows which hash to compute
    why: The algorithm is also inside the stored value. A bare algorithm name in that argument would be read as a salt, which is the trap the lesson measures.
```
```quiz
id: pc-q5
question: Somebody writes a literal string of their own as the second argument of the password function instead of a call to the salt generator. What happens?
options:
  - text: It works, silently, and produces a thirteen character hash under the old scheme that uses two characters of salt and ignores the password past the eighth
    correct: true
    explain: Any string can be a salt, and a string that does not begin with one of the algorithm markers falls through to the original scheme. The lesson passes a word that is not a salt at all, gets no error and no warning, and the result is thirteen characters long against sixty for the modern one. That is a password store a modern machine works through in bulk, created by a statement that looks fine and ran without complaint, which is why the rule is that the argument is always a generated salt or a value read back out of the table.
  - text: It is refused, because the string is not a valid salt
    why: There is no validation. The lesson runs exactly that call and it returns a value.
  - text: It works and is equivalent, because the salt is only there to make the hashes differ
    why: The salt also carries the algorithm and the cost. A string with no marker selects the weakest scheme available.
  - text: It uses the same algorithm but with no salt, so two hashes of one password come out equal
    why: The first two characters are used as the salt, and the algorithm is the old one rather than the configured one.
```
```quiz
id: pc-q6
question: Encrypting the same value twice with the PGP functions gives two different results. Why is that what you want in a column?
options:
  - text: A deterministic column tells anybody who can read the table which rows hold the same value, which is most of what they wanted to know
    correct: true
    explain: The message format carries a random salt, so the output differs every time and equal plaintexts are not visibly equal. The short cipher functions do the opposite, and the lesson shows the same eight bytes giving the same sixteen bytes every time. For a column like a surname or a postcode, equality between rows is the interesting fact, so a deterministic encryption of it hands that over while still looking encrypted. The integrity check in the same format is the second half of the argument, since a wrong password is then an error rather than a wrong answer.
  - text: It makes the stored value longer, which is harder to attack
    why: Length is not the point and the lesson measures it as seventy four bytes for eight bytes of input, which is the format rather than strength.
  - text: It means the value cannot be decrypted twice by mistake
    why: Decryption is a function of the message and the password, and running it twice gives the same answer both times.
  - text: It stops the same value being inserted twice
    why: Nothing is prevented. Two rows can certainly hold the same plaintext, and the point is that you cannot tell from the ciphertext.
```
```quiz
id: pc-q7
question: The raw cipher function and the one that takes an initialisation vector gave exactly the same bytes for the same input. What does that prove about the default?
options:
  - text: The default vector is all zeros, which makes the chained mode identical to the unchained one for a single block
    correct: true
    explain: Chaining mixes each block with the previous output, and the first block is mixed with the vector. With a zero vector there is nothing to mix in, so the first block comes out exactly as the unchained mode would produce it, and an eight byte input is one block. The lesson then supplies two different vectors and gets two different outputs, which is the demonstration that the vector is the thing doing the work. At that point the vector has to be stored beside the value, which is the first two steps of the message format the PGP functions already provide.
  - text: The two functions are aliases for each other and the mode argument is ignored
    why: Supplying a vector changes the output, which could not happen if the argument were ignored.
  - text: The input was too short for the mode to matter, and a longer one would differ
    why: It matters for the second block onwards, but the reason the first block agreed is the zero vector, which is the thing worth knowing.
  - text: The function silently fell back to the unchained mode because the vector was missing
    why: There is no fallback. The mode was applied with a vector of zeros, which is why two real vectors give two real answers.
```
```quiz
id: pc-q8
question: The raw cipher in Postgres and the built in cipher in MySQL produced the identical sixteen bytes for the same key and the same plaintext. What does the coincidence tell you?
options:
  - text: Both default to the same cipher in the same unchained mode with no vector and the key used as it stands, which is the simplest thing either of them could do
    correct: true
    explain: Two independent implementations agreeing to the byte is only possible when every choice is the same, which here means a hundred and twenty eight bit key length, electronic codebook mode, standard padding and the key bytes taken directly with no derivation. That is a fine demonstration and a bad default, because it is deterministic, so the lesson is the same in both engines. MySQL names the arrangement in a session variable, and changing it to a chained mode with a longer key makes the vector argument compulsory.
  - text: One of the two engines borrowed the other implementation
    why: Both implement a published standard. Agreement comes from the standard and from identical defaults, not from shared code.
  - text: The key was too short to matter, so both engines padded it the same way
    why: MySQL does fold a wrong length key, which the lesson shows with a fifteen character one, but the key here is the right length for the cipher in both.
  - text: Both engines store the plaintext and only pretend to encrypt
    why: The round trip through a different engine with the same key works, which it could not if either side were storing the plaintext.
```
```quiz
id: pc-q9
question: MySQL has a flag on the function that packs a UUID into sixteen bytes. What does the flag do and why does anybody set it?
options:
  - text: It moves the two timestamp fields to the front, which turns the time based identifier into one that sorts by time and therefore inserts in order
    correct: true
    explain: The engine generates only the time based version, whose fields are laid out with the low order part of the timestamp first, so the printed and packed forms do not sort by time. The flag swaps the fields, and the lesson prints the two packings of one value side by side to show it. It is the same page splitting argument the Postgres section measured, answered by rearranging bytes rather than by a new version, which is why anybody using these as a primary key sets it. The flag has to match on the way back out or the value is wrong with no error.
  - text: It strips the hardware address field, so the identifier no longer names the machine
    why: Nothing is removed. The sixteen bytes are the same sixteen bytes in a different order, and unpacking with the same flag gives the original back.
  - text: It makes the packed form shorter by dropping the dashes
    why: The dashes are never stored. The packed form is sixteen bytes either way, which the lesson prints.
  - text: It validates the input, which the function otherwise does not
    why: A bad value is refused with or without the flag. The lesson shows the error for a string that is not a UUID.
```

```task
id: p-pc-identifier
title: "An identifier that is not a number, and what each version costs"
folder: /home/learner/lab/pc-id
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pc-id
  rm -f /home/learner/lab/pc-id/one.txt /home/learner/lab/pc-id/two.txt /home/learner/lab/pc-id/three.txt /home/learner/lab/pc-id/four.txt
  psql -w -d learner -q -c "drop table if exists pc_t1, pc_t2, pc_t3" > /dev/null 2>&1
goal: |
  The server generates UUIDs with no extension installed. Find out what it has, read
  a version and a timestamp back out of a value, and then put the two versions in front of
  a hundred thousand rows each and measure what the ordering does to the index.

  1. `one.txt` -- the two extensions with their default version and whether each is
     installed, every UUID function in the system catalogue with its arguments and its
     result, the lengths of the five built in hash functions, one hash value, the stored
     size of a UUID against a bigint and against the same value as text, the two equality
     readings that show which spellings are accepted, and the error for a value that is not
  2. `two.txt` -- the version of three generated values, the version nibble and the variant
     nibble read out of the printed form, the three timestamp readings including the one
     that is null, the two shifted ones, how many distinct values a thousand calls give,
     and the arrival order against the value order for a hundred of each version
  3. `three.txt` -- the size of three tables of a hundred thousand rows that differ only in
     their primary key, the index size of the bigint one and the time ordered one, three
     comparisons that place the random one against the time ordered one, the type and
     length of each column, and the average stored size of each of the two key columns
  4. `four.txt` -- the table count and the extension count after clearing up
hints:
  - 'Two functions read a field back out of a value, and one of them returns nothing for a random one.'
  - 'Generate the values with a series beside them so arrival order is a column you can compare.'
  - 'Vacuum and analyze the three tables before reading any size out of the catalogue.'
  - 'A random index size is not reproducible, so compare it against the other one rather than printing it.'
solution: |
  cd /home/learner/lab/pc-id
  rm -f one.txt two.txt three.txt four.txt
  psql -w -d learner -q -tA -F '|' -c "select name, default_version, installed_version is null as not_installed from pg_available_extensions where name in ('pgcrypto', 'uuid-ossp') order by name" > one.txt
  psql -w -d learner -q -tA -F '|' -c "select proname, pg_get_function_arguments(oid) as args, pg_get_function_result(oid) as result from pg_proc where pronamespace = 'pg_catalog'::regnamespace and (proname like 'uuidv%' or proname = 'gen_random_uuid' or proname like 'uuid_extract%') order by proname, args" >> one.txt
  psql -w -d learner -q -tA -F '|' -c "select length(md5('pangolin')) as md5_characters, length(sha224('pangolin')) as sha224_bytes, length(sha256('pangolin')) as sha256_bytes, length(sha384('pangolin')) as sha384_bytes, length(sha512('pangolin')) as sha512_bytes" >> one.txt
  psql -w -d learner -q -tA -c "select md5('pangolin') as md5" >> one.txt
  psql -w -d learner -q -tA -F '|' -c "select pg_column_size(gen_random_uuid()) as uuid_bytes, pg_column_size(1::bigint) as bigint_bytes, pg_column_size(gen_random_uuid()::text) as as_text_bytes, length(gen_random_uuid()::text) as text_characters" >> one.txt
  psql -w -d learner -q -tA -F '|' -c "select 'a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11'::uuid = '{a0eebc999c0b4ef8bb6d6bb9bd380a11}'::uuid as braces_and_dashes, 'A0EEBC99-9C0B-4EF8-BB6D-6BB9BD380A11'::uuid = 'a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11'::uuid as case_folded" >> one.txt
  psql -w -d learner -q -tA -c "select 'not-a-uuid'::uuid" >> one.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select uuid_extract_version(gen_random_uuid()) as from_gen_random, uuid_extract_version(uuidv4()) as from_v4, uuid_extract_version(uuidv7()) as from_v7" > two.txt
  psql -w -d learner -q -tA -F '|' -c "select substring(uuidv7()::text, 15, 1) as version_nibble, substring(uuidv4()::text, 15, 1) as v4_nibble, substring(uuidv7()::text, 20, 1) in ('8', '9', 'a', 'b') as variant_bits" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select uuid_extract_timestamp(uuidv7()) <= now() as not_in_the_future, now() - uuid_extract_timestamp(uuidv7()) < interval '1 second' as within_a_second, uuid_extract_timestamp(uuidv4()) is null as v4_has_no_timestamp" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select uuid_extract_timestamp(uuidv7(interval '1 hour')) > now() as shifted_forward, uuid_extract_timestamp(uuidv7(interval '-1 hour')) < now() as shifted_back" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select count(distinct gen_random_uuid()) as distinct_of_1000 from generate_series(1, 1000)" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "with a as (select g as arrived, uuidv7() as u from generate_series(1, 100) g) select count(*) as made, (select count(*) from (select arrived, row_number() over (order by u) as by_value from a) z where arrived <> by_value) as out_of_order from a" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "with a as (select g as arrived, uuidv4() as u from generate_series(1, 100) g) select count(*) as made, (select count(*) from (select arrived, row_number() over (order by u) as by_value from a) z where arrived <> by_value) > 90 as nearly_all_out_of_order from a" >> two.txt
  psql -w -d learner -q -c "create table pc_t1 (id bigint generated always as identity primary key, payload text)"
  psql -w -d learner -q -c "create table pc_t2 (id uuid primary key default uuidv4(), payload text)"
  psql -w -d learner -q -c "create table pc_t3 (id uuid primary key default uuidv7(), payload text)"
  psql -w -d learner -q -c "insert into pc_t1 (payload) select 'row ' || g from generate_series(1, 100000) g"
  psql -w -d learner -q -c "insert into pc_t2 (payload) select 'row ' || g from generate_series(1, 100000) g"
  psql -w -d learner -q -c "insert into pc_t3 (payload) select 'row ' || g from generate_series(1, 100000) g"
  psql -w -d learner -q -c "vacuum (analyze) pc_t1, pc_t2, pc_t3"
  psql -w -d learner -q -tA -F '|' -c "select relname, pg_relation_size(relid) as table_bytes from pg_stat_user_tables where relname in ('pc_t1', 'pc_t2', 'pc_t3') order by relname" > three.txt
  psql -w -d learner -q -tA -F '|' -c "select pg_indexes_size('pc_t1') as bigint_index_bytes, pg_indexes_size('pc_t3') as v7_index_bytes" >> three.txt
  psql -w -d learner -q -tA -F '|' -c "select pg_indexes_size('pc_t2') > pg_indexes_size('pc_t3') * 13 / 10 as v4_at_least_a_third_bigger, pg_indexes_size('pc_t2') < pg_indexes_size('pc_t3') * 15 / 10 as and_under_half_again, pg_indexes_size('pc_t1') < pg_indexes_size('pc_t3') as bigint_smallest" >> three.txt
  psql -w -d learner -q -tA -F '|' -c "select a.attname, t.typname, a.attlen from pg_attribute a join pg_type t on t.oid = a.atttypid where a.attrelid = 'pc_t2'::regclass and a.attnum > 0 order by a.attnum" >> three.txt
  psql -w -d learner -q -tA -F '|' -c "select (select avg(pg_column_size(id))::int from pc_t1) as bigint_column, (select avg(pg_column_size(id))::int from pc_t2) as uuid_column" >> three.txt
  psql -w -d learner -q -c "drop table pc_t1, pc_t2, pc_t3"
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_tables where schemaname = 'public' and tablename like 'pc#_%' escape '#') as tables_left, (select count(*) from pg_extension where extname in ('pgcrypto', 'uuid-ossp')) as extensions_left" > four.txt
checks:
  - name: "what the server already has"
    run: cd /home/learner/lab/pc-id && test -s one.txt && cat one.txt
    expect: |
      pgcrypto|1.4|t
      uuid-ossp|1.1|t
      gen_random_uuid||uuid
      uuid_extract_timestamp|uuid|timestamp with time zone
      uuid_extract_version|uuid|smallint
      uuidv4||uuid
      uuidv7||uuid
      uuidv7|shift interval|uuid
      32|28|32|48|64
      4209f8e1b88e13b458c0666247eba380
      16|8|40|36
      t|t
      ERROR:  invalid input syntax for type uuid: "not-a-uuid"
      LINE 1: select 'not-a-uuid'::uuid
                     ^
  - name: "the version and what it promises"
    run: cd /home/learner/lab/pc-id && test -s two.txt && cat two.txt
    expect: |
      4|4|7
      7|4|t
      t|t|t
      t|t
      1000
      100|0
      100|t
  - name: "what the ordering costs in an index"
    run: cd /home/learner/lab/pc-id && test -s three.txt && cat three.txt
    expect: |
      pc_t1|5210112
      pc_t2|6021120
      pc_t3|6021120
      2260992|3178496
      t|t|t
      id|uuid|16
      payload|text|-1
      8|16
  - name: "nothing left behind"
    run: cd /home/learner/lab/pc-id && test -s four.txt && cat four.txt
    expect: |
      0|0
```

```task
id: p-pc-hashing
title: "The older extension, hashing, and a password you can store"
folder: /home/learner/lab/pc-hash
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pc-hash
  rm -f /home/learner/lab/pc-hash/one.txt /home/learner/lab/pc-hash/two.txt /home/learner/lab/pc-hash/three.txt /home/learner/lab/pc-hash/four.txt
  psql -w -d learner -q -c "drop extension if exists pgcrypto cascade" > /dev/null 2>&1
  psql -w -d learner -q -c 'drop extension if exists "uuid-ossp" cascade' > /dev/null 2>&1
goal: |
  Install the two extensions in turn and account for what each one adds over what the
  server already does. The second half is password storage, which is the one part of this
  subject where the wrong call is silent.

  1. `one.txt` -- every function the older UUID extension owns with its arguments, the
     version of all five generators it offers, the two name based values for one name, the
     two determinism readings, the five namespace constants, the count that shows which
     generator is a duplicate of a built in one, and the count after it is dropped
  2. `two.txt` -- how many functions pgcrypto installed and under how many names, every
     name with how many forms it has, the volatility of seven named functions, whether the
     build is in the restricted mode, the six digest algorithms with their byte length and
     the first twelve bytes of each, one newer family value, the two readings that compare
     the extension against the server functions, and the error for an algorithm that is not
  3. `three.txt` -- a keyed hash with its length and first twelve bytes and what a different
     key does, the prefix and the length of a generated salt for four algorithms, the
     prefix at two different costs, and the volatility of the salt generator
  4. `four.txt` -- the length of a hashed password under three algorithms with the prefix of
     the modern one, whether two hashes of one password are equal, the three readings that
     check a password against a stored value, what a literal that is not a salt produces,
     and the extension count after clearing up
hints:
  - 'The functions an extension owns are the dependency rows that point at the extension.'
  - 'The volatility column is one letter, and it is the reason only some of these can be indexed.'
  - 'The cost is in the prefix of the generated salt, which is how it survives into the hash.'
  - 'To check a password, pass the stored value where the salt goes.'
solution: |
  cd /home/learner/lab/pc-hash
  rm -f one.txt two.txt three.txt four.txt
  psql -w -d learner -q -c 'create extension "uuid-ossp"'
  psql -w -d learner -q -tA -F '|' -c "select proname, pg_get_function_arguments(oid) as args from pg_proc where oid in (select objid from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'uuid-ossp') and classid = 'pg_proc'::regclass) order by proname" > one.txt
  psql -w -d learner -q -tA -F '|' -c "select uuid_extract_version(uuid_generate_v1()) as v1, uuid_extract_version(uuid_generate_v1mc()) as v1mc, uuid_extract_version(uuid_generate_v4()) as v4, uuid_extract_version(uuid_generate_v3(uuid_ns_dns(), 'example.com')) as v3, uuid_extract_version(uuid_generate_v5(uuid_ns_dns(), 'example.com')) as v5" >> one.txt
  psql -w -d learner -q -tA -F '|' -c "select uuid_generate_v3(uuid_ns_dns(), 'example.com') as v3_of_a_name, uuid_generate_v5(uuid_ns_dns(), 'example.com') as v5_of_the_same_name" >> one.txt
  psql -w -d learner -q -tA -F '|' -c "select uuid_generate_v5(uuid_ns_dns(), 'example.com') = uuid_generate_v5(uuid_ns_dns(), 'example.com') as twice_the_same, uuid_generate_v4() = uuid_generate_v4() as v4_twice_the_same" >> one.txt
  psql -w -d learner -q -tA -F '|' -c "select uuid_nil() as nil, uuid_ns_dns() as dns, uuid_ns_url() as url, uuid_ns_oid() as oid, uuid_ns_x500() as x500" >> one.txt
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_proc where proname = 'uuid_generate_v4' and pronamespace = 'public'::regnamespace) as from_the_extension, (select count(*) from pg_proc where proname = 'uuidv4' and pronamespace = 'pg_catalog'::regnamespace) as in_the_server" >> one.txt
  psql -w -d learner -q -c 'drop extension "uuid-ossp"'
  psql -w -d learner -q -tA -c "select count(*) as ossp_left from pg_extension where extname = 'uuid-ossp'" >> one.txt
  psql -w -d learner -q -c "create extension pgcrypto"
  psql -w -d learner -q -tA -F '|' -c "select count(*) as functions, (select count(distinct proname) from pg_proc where oid in (select objid from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'pgcrypto') and classid = 'pg_proc'::regclass)) as names from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'pgcrypto') and classid = 'pg_proc'::regclass" > two.txt
  psql -w -d learner -q -tA -F '|' -c "select proname, count(*) as forms from pg_proc where oid in (select objid from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'pgcrypto') and classid = 'pg_proc'::regclass) group by 1 order by 1" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select proname, provolatile from pg_proc where proname in ('crypt', 'gen_salt', 'digest', 'hmac', 'encrypt', 'pgp_sym_encrypt', 'gen_random_bytes') and pronamespace = 'public'::regnamespace group by 1, 2 order by 1" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select fips_mode() as fips" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select a as algorithm, length(digest('pangolin', a)) as bytes, left(encode(digest('pangolin', a), 'hex'), 24) as first_twelve_bytes from unnest(array['md5', 'sha1', 'sha224', 'sha256', 'sha384', 'sha512']) a" >> two.txt
  psql -w -d learner -q -tA -c "select encode(digest('pangolin', 'sha3-256'), 'hex') as sha3_256" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select md5('pangolin') = encode(digest('pangolin', 'md5'), 'hex') as md5_agrees, encode(sha256('pangolin'), 'hex') = encode(digest('pangolin', 'sha256'), 'hex') as sha256_agrees" >> two.txt
  psql -w -d learner -q -tA -c "select encode(digest('pangolin', 'nosuchalgo'), 'hex')" >> two.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select length(hmac('pangolin', 'labkey', 'sha256')) as bytes, left(encode(hmac('pangolin', 'labkey', 'sha256'), 'hex'), 24) as first_twelve_bytes, hmac('pangolin', 'labkey', 'sha256') = hmac('pangolin', 'otherkey', 'sha256') as other_key_the_same" > three.txt
  psql -w -d learner -q -tA -F '|' -c "select left(gen_salt('bf'), 7) as bf_prefix, left(gen_salt('md5'), 3) as md5_prefix, length(gen_salt('bf')) as bf_length, length(gen_salt('md5')) as md5_length, length(gen_salt('des')) as des_length, length(gen_salt('xdes')) as xdes_length" >> three.txt
  psql -w -d learner -q -tA -F '|' -c "select left(gen_salt('bf', 4), 7) as cost_four, left(gen_salt('bf', 10), 7) as cost_ten" >> three.txt
  psql -w -d learner -q -tA -F '|' -c "select provolatile as gen_salt_volatility from pg_proc where proname = 'gen_salt' and pronamespace = 'public'::regnamespace group by 1" >> three.txt
  psql -w -d learner -q -tA -F '|' -c "select length(crypt('labpass', gen_salt('bf'))) as bf_hash_length, left(crypt('labpass', gen_salt('bf')), 7) as bf_hash_prefix, length(crypt('labpass', gen_salt('md5'))) as md5_hash_length, length(crypt('labpass', gen_salt('des'))) as des_hash_length" > four.txt
  psql -w -d learner -q -tA -F '|' -c "select crypt('labpass', gen_salt('bf')) = crypt('labpass', gen_salt('bf')) as two_hashes_equal" >> four.txt
  H1=$(psql -w -d learner -q -tA -c "select crypt('labpass', gen_salt('bf'))")
  psql -w -d learner -q -tA -F '|' -c "select crypt('labpass', '$H1') = '$H1' as right_password, crypt('wrongpass', '$H1') = '$H1' as wrong_password, length('$H1') as stored_length" >> four.txt
  psql -w -d learner -q -tA -F '|' -c "select length(crypt('labpass', 'nosuchsalt')) as hash_length, left(crypt('labpass', 'nosuchsalt'), 2) as the_salt_it_used" >> four.txt
  psql -w -d learner -q -c "drop extension pgcrypto"
  psql -w -d learner -q -tA -F '|' -c "select count(*) as extensions_left from pg_extension where extname in ('pgcrypto', 'uuid-ossp')" >> four.txt
checks:
  - name: "what the older extension adds"
    run: cd /home/learner/lab/pc-hash && test -s one.txt && cat one.txt
    expect: |
      uuid_generate_v1|
      uuid_generate_v1mc|
      uuid_generate_v3|namespace uuid, name text
      uuid_generate_v4|
      uuid_generate_v5|namespace uuid, name text
      uuid_nil|
      uuid_ns_dns|
      uuid_ns_oid|
      uuid_ns_url|
      uuid_ns_x500|
      1|1|4|3|5
      9073926b-929f-31c2-abc9-fad77ae3e8eb|cfbff0d1-9375-5685-968c-48ce8b15ae17
      t|f
      00000000-0000-0000-0000-000000000000|6ba7b810-9dad-11d1-80b4-00c04fd430c8|6ba7b811-9dad-11d1-80b4-00c04fd430c8|6ba7b812-9dad-11d1-80b4-00c04fd430c8|6ba7b814-9dad-11d1-80b4-00c04fd430c8
      1|1
      0
  - name: "what pgcrypto brought, and hashing"
    run: cd /home/learner/lab/pc-hash && test -s two.txt && cat two.txt
    expect: |
      37|23
      armor|2
      crypt|1
      dearmor|1
      decrypt|1
      decrypt_iv|1
      digest|2
      encrypt|1
      encrypt_iv|1
      fips_mode|1
      gen_random_bytes|1
      gen_random_uuid|1
      gen_salt|2
      hmac|2
      pgp_armor_headers|1
      pgp_key_id|1
      pgp_pub_decrypt|3
      pgp_pub_decrypt_bytea|3
      pgp_pub_encrypt|2
      pgp_pub_encrypt_bytea|2
      pgp_sym_decrypt|2
      pgp_sym_decrypt_bytea|2
      pgp_sym_encrypt|2
      pgp_sym_encrypt_bytea|2
      crypt|i
      digest|i
      encrypt|i
      gen_random_bytes|v
      gen_salt|v
      hmac|i
      pgp_sym_encrypt|v
      f
      md5|16|4209f8e1b88e13b458c06662
      sha1|20|6038a9d9e17386f28a01984b
      sha224|28|444b70ea68206d3e105bf2bb
      sha256|32|f1aad40ae581652d64987994
      sha384|48|6d7ad28f5cb7e4e33e5fc0b4
      sha512|64|4ce2c62b426febddda291d72
      0967195212f111b441a964221694c3364be2251a5aa6ded92dc4d9211d53fc7b
      t|t
      ERROR:  Cannot use "nosuchalgo": No such hash algorithm
  - name: "a keyed hash and a salt"
    run: cd /home/learner/lab/pc-hash && test -s three.txt && cat three.txt
    expect: |
      32|8b40d484b66b34b986a60021|f
      $2a$06$|$1$|29|11|2|9
      $2a$04$|$2a$10$
      v
  - name: "storing a password"
    run: cd /home/learner/lab/pc-hash && test -s four.txt && cat four.txt
    expect: |
      60|$2a$06$|34|13
      f
      t|f|60
      13|no
      0
```

```task
id: p-pc-cipher
title: "Encrypting a value, and the same question in the other two engines"
folder: /home/learner/lab/pc-cipher
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pc-cipher
  rm -f /home/learner/lab/pc-cipher/one.txt /home/learner/lab/pc-cipher/two.txt /home/learner/lab/pc-cipher/three.txt /home/learner/lab/pc-cipher/four.txt
  rm -f /home/learner/lab/pc-cipher/pc.db
  psql -w -d learner -q -c "drop extension if exists pgcrypto cascade" > /dev/null 2>&1
goal: |
  There are two ways to encrypt a column with this extension and only one of them is
  a reasonable default. Measure both, then ask the same questions of the other two engines,
  one of which agrees with this one to the byte.

  1. `one.txt` -- the length of a PGP message against its plaintext, the round trip, whether
     the same input twice gives the same output, what a wrong password says, the length and
     first line of the text form, the headers read back out of one, the length with
     compression on and off beside the plaintext, and the length under three options
  2. `two.txt` -- the raw cipher output in hex with its length beside the plaintext, the
     determinism reading and the round trip, the length for three different input sizes,
     what turning the padding off says, the length in the unchained mode and whether it
     equals the chained one, two different vectors compared with the round trip, three
     random byte lengths, and the error past the limit
  3. `three.txt` -- in MySQL, the length and validity and version nibble of a generated
     identifier, the error for a bad one, the two packings of one value side by side, the
     two round trip flags, the short form, two hash values, the four readings of the hash
     family, two random byte lengths and the error past the limit, the mode with the
     ciphertext and its length, three readings of the cipher including a key of the wrong
     length, the mode changed with the vector supplied, the error without it, what a wrong
     key gives, and the two functions that do not exist
  4. `four.txt` -- in SQLite, the length of random bytes in both forms, the determinism
     reading, which of seven named functions exist and in how many forms, the one hash
     family with its value, the two errors for functions that are not there, the type of
     three expressions, and then the counts and the listing that prove nothing is left in
     any of the three engines
hints:
  - 'The message format carries a salt, which is why the same input twice is not the same output.'
  - 'The default initialisation vector is all zeros, so compare the two modes before concluding anything.'
  - 'The MySQL cipher is chosen by a session variable, and the chained mode makes the vector compulsory.'
  - 'In SQLite the function list is a pragma, and what is not in it is not there at all.'
solution: |
  cd /home/learner/lab/pc-cipher
  rm -f one.txt two.txt three.txt four.txt pc.db
  psql -w -d learner -q -c "create extension pgcrypto"
  psql -w -d learner -q -tA -F '|' -c "select length(pgp_sym_encrypt('pangolin', 'labpass')) as cipher_bytes, length('pangolin') as plain_bytes" > one.txt
  psql -w -d learner -q -tA -c "select pgp_sym_decrypt(pgp_sym_encrypt('pangolin', 'labpass'), 'labpass') as back" >> one.txt
  psql -w -d learner -q -tA -F '|' -c "select pgp_sym_encrypt('pangolin', 'labpass') = pgp_sym_encrypt('pangolin', 'labpass') as twice_the_same" >> one.txt
  psql -w -d learner -q -tA -c "select pgp_sym_decrypt(pgp_sym_encrypt('pangolin', 'labpass'), 'wrongpass')" >> one.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select length(armor(pgp_sym_encrypt('pangolin', 'labpass'))) as armored_characters, left(armor(pgp_sym_encrypt('pangolin', 'labpass')), 27) as first_line" >> one.txt
  psql -w -d learner -q -tA -F '|' -c "select key, value from pgp_armor_headers(armor('pangolin'::bytea, array['Comment'], array['for the lesson']))" >> one.txt
  psql -w -d learner -q -tA -F '|' -c "select length(pgp_sym_encrypt(repeat('pangolin ', 200), 'labpass', 'compress-algo=1')) as deflate, length(pgp_sym_encrypt(repeat('pangolin ', 200), 'labpass', 'compress-algo=0')) as none, length(repeat('pangolin ', 200)) as plain_bytes" >> one.txt
  psql -w -d learner -q -tA -F '|' -c "select length(pgp_sym_encrypt('pangolin', 'labpass', 'cipher-algo=aes256')) as aes256, length(pgp_sym_encrypt('pangolin', 'labpass', 'cipher-algo=aes128')) as aes128, length(pgp_sym_encrypt('pangolin', 'labpass', 's2k-count=65536')) as more_rounds" >> one.txt
  psql -w -d learner -q -tA -F '|' -c "select encode(encrypt('pangolin', 'labkey0123456789'::bytea, 'aes'), 'hex') as ciphertext, length(encrypt('pangolin', 'labkey0123456789'::bytea, 'aes')) as cipher_bytes, length('pangolin') as plain_bytes" > two.txt
  psql -w -d learner -q -tA -F '|' -c "select encrypt('pangolin', 'labkey0123456789'::bytea, 'aes') = encrypt('pangolin', 'labkey0123456789'::bytea, 'aes') as twice_the_same, convert_from(decrypt(encrypt('pangolin', 'labkey0123456789'::bytea, 'aes'), 'labkey0123456789'::bytea, 'aes'), 'utf8') as back" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select length(encrypt('seven'::bytea, 'labkey0123456789'::bytea, 'aes')) as five_in, length(encrypt(repeat('pangolin', 2)::bytea, 'labkey0123456789'::bytea, 'aes')) as sixteen_in, length(encrypt(repeat('pangolin', 4)::bytea, 'labkey0123456789'::bytea, 'aes')) as thirty_two_in" >> two.txt
  psql -w -d learner -q -tA -c "select length(encrypt('pangolin', 'labkey0123456789'::bytea, 'aes-cbc/pad:none'))" >> two.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select length(encrypt('pangolin', 'labkey0123456789'::bytea, 'aes-ecb')) as ecb_bytes, encrypt('pangolin', 'labkey0123456789'::bytea, 'aes-ecb') = encrypt('pangolin', 'labkey0123456789'::bytea, 'aes-cbc') as ecb_equals_cbc" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select encrypt_iv('pangolin', 'labkey0123456789'::bytea, 'labiv01234567890'::bytea, 'aes') = encrypt_iv('pangolin', 'labkey0123456789'::bytea, 'labiv09876543210'::bytea, 'aes') as two_ivs_the_same, convert_from(decrypt_iv(encrypt_iv('pangolin', 'labkey0123456789'::bytea, 'labiv01234567890'::bytea, 'aes'), 'labkey0123456789'::bytea, 'labiv01234567890'::bytea, 'aes'), 'utf8') as back" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select length(gen_random_bytes(16)) as sixteen, length(gen_random_bytes(1024)) as the_most, length(encode(gen_random_bytes(16), 'base64')) as as_base64" >> two.txt
  psql -w -d learner -q -tA -c "select length(gen_random_bytes(1025))" >> two.txt 2>&1
  psql -w -d learner -q -c "drop extension pgcrypto"
  mysql learner -t -e "select length(uuid()) as characters, is_uuid(uuid()) as valid, length(uuid_to_bin(uuid())) as bytes, substring(uuid(), 15, 1) as version_nibble, uuid() = uuid() as twice_the_same" > three.txt
  mysql learner -e "select hex(uuid_to_bin('not-a-uuid'))" >> three.txt 2>&1
  mysql learner -t -e "select hex(uuid_to_bin('6ccd780c-baba-1026-9564-5b8c656024db', 0)) as not_swapped, hex(uuid_to_bin('6ccd780c-baba-1026-9564-5b8c656024db', 1)) as swapped" >> three.txt
  mysql learner -t -e "select bin_to_uuid(uuid_to_bin('6ccd780c-baba-1026-9564-5b8c656024db', 1), 1) = '6ccd780c-baba-1026-9564-5b8c656024db' as roundtrip, bin_to_uuid(uuid_to_bin('6ccd780c-baba-1026-9564-5b8c656024db', 1), 0) = '6ccd780c-baba-1026-9564-5b8c656024db' as wrong_flag" >> three.txt
  mysql learner -t -e "select uuid_short() < uuid_short() as increasing, length(cast(uuid_short() as char)) as digits" >> three.txt
  mysql learner -t -e "select md5('pangolin') as md5, sha1('pangolin') as sha1" >> three.txt
  mysql learner -t -e "select length(sha2('pangolin', 256)) as sha256_characters, length(sha2('pangolin', 512)) as sha512_characters, sha2('pangolin', 0) = sha2('pangolin', 256) as zero_means_256, sha2('pangolin', 123) is null as bad_length" >> three.txt
  mysql learner -t -e "select length(random_bytes(16)) as bytes, length(to_base64(random_bytes(16))) as as_base64" >> three.txt
  mysql learner -e "select length(random_bytes(1025))" >> three.txt 2>&1
  mysql learner -t -e "select @@block_encryption_mode as mode, hex(aes_encrypt('pangolin', 'labkey0123456789')) as ciphertext, length(aes_encrypt('pangolin', 'labkey0123456789')) as cipher_bytes" >> three.txt
  mysql learner -t -e "select aes_encrypt('pangolin', 'labkey0123456789') = aes_encrypt('pangolin', 'labkey0123456789') as twice_the_same, aes_decrypt(aes_encrypt('pangolin', 'labkey0123456789'), 'labkey0123456789') = 'pangolin' as roundtrip, hex(aes_encrypt('pangolin', 'labkey0123456789')) = hex(aes_encrypt('pangolin', 'labkey012345678')) as fifteen_byte_key_the_same" >> three.txt
  mysql learner -t -e "set session block_encryption_mode = 'aes-256-cbc'; select @@block_encryption_mode as mode, length(aes_encrypt('pangolin', 'labkey0123456789', 'labiv01234567890')) as cipher_bytes" >> three.txt
  mysql learner -e "set session block_encryption_mode = 'aes-256-cbc'; select length(aes_encrypt('pangolin', 'labkey0123456789'))" >> three.txt 2>&1
  mysql learner -t -e "select aes_decrypt(aes_encrypt('pangolin', 'labkey0123456789'), 'wrongkey01234567') is null as wrong_key_gives_null" >> three.txt
  mysql learner -e "select crypt('labpass', 'ab')" >> three.txt 2>&1
  mysql learner -e "select password('labpass')" >> three.txt 2>&1
  sqlite3 pc.db "select length(hex(randomblob(16))) as characters, length(randomblob(16)) as bytes" > four.txt
  sqlite3 pc.db "select lower(hex(randomblob(16))) = lower(hex(randomblob(16))) as twice_the_same" >> four.txt
  sqlite3 pc.db "select name, narg from pragma_function_list() where name in ('md5', 'sha1', 'sha2', 'sha3', 'uuid', 'crypt', 'encrypt') order by name, narg" >> four.txt
  sqlite3 pc.db "select length(sha3('pangolin')) as bytes, lower(hex(sha3('pangolin', 256))) as sha3_256" >> four.txt
  sqlite3 pc.db "select md5('pangolin')" >> four.txt 2>&1
  sqlite3 pc.db "select uuid()" >> four.txt 2>&1
  sqlite3 pc.db "select typeof(randomblob(16)) as blob_type, typeof(hex(randomblob(16))) as hex_type, typeof(random()) as random_type" >> four.txt
  rm -f pc.db
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_extension where extname in ('pgcrypto', 'uuid-ossp')) as extensions_left, (select count(*) from pg_tables where schemaname = 'public' and tablename like 'pc#_%' escape '#') as tables_left" >> four.txt
  ls pc.db 2>&1 | sed 's/.*: //' >> four.txt
checks:
  - name: "a message format"
    run: cd /home/learner/lab/pc-cipher && test -s one.txt && cat one.txt
    expect: |
      74|8
      pangolin
      f
      ERROR:  Wrong key or corrupt data
      163|-----BEGIN PGP MESSAGE-----
      Comment|for the lesson
      95|1868|1800
      74|74|74
  - name: "the raw block cipher"
    run: cd /home/learner/lab/pc-cipher && test -s two.txt && cat two.txt
    expect: |
      f7f5bf0e76d2d2be53e6535a5124e6d7|16|8
      t|pangolin
      16|32|48
      ERROR:  encrypt error: Encryption failed
      16|t
      f|pangolin
      16|1024|24
      ERROR:  Length not in range
  - name: "the same question in MySQL"
    run: cd /home/learner/lab/pc-cipher && test -s three.txt && cat three.txt
    expect: |
      +------------+-------+-------+----------------+----------------+
      | characters | valid | bytes | version_nibble | twice_the_same |
      +------------+-------+-------+----------------+----------------+
      |         36 |     1 |    16 | 1              |              0 |
      +------------+-------+-------+----------------+----------------+
      ERROR 1411 (HY000) at line 1: Incorrect string value: 'not-a-uuid' for function uuid_to_bin
      +----------------------------------+----------------------------------+
      | not_swapped                      | swapped                          |
      +----------------------------------+----------------------------------+
      | 6CCD780CBABA102695645B8C656024DB | 1026BABA6CCD780C95645B8C656024DB |
      +----------------------------------+----------------------------------+
      +-----------+------------+
      | roundtrip | wrong_flag |
      +-----------+------------+
      |         1 |          0 |
      +-----------+------------+
      +------------+--------+
      | increasing | digits |
      +------------+--------+
      |          1 |     18 |
      +------------+--------+
      +----------------------------------+------------------------------------------+
      | md5                              | sha1                                     |
      +----------------------------------+------------------------------------------+
      | 4209f8e1b88e13b458c0666247eba380 | 6038a9d9e17386f28a01984b420206b8b30770da |
      +----------------------------------+------------------------------------------+
      +-------------------+-------------------+----------------+------------+
      | sha256_characters | sha512_characters | zero_means_256 | bad_length |
      +-------------------+-------------------+----------------+------------+
      |                64 |               128 |              1 |          1 |
      +-------------------+-------------------+----------------+------------+
      +-------+-----------+
      | bytes | as_base64 |
      +-------+-----------+
      |    16 |        24 |
      +-------+-----------+
      ERROR 1690 (22003) at line 1: length value is out of range in 'random_bytes'
      +-------------+----------------------------------+--------------+
      | mode        | ciphertext                       | cipher_bytes |
      +-------------+----------------------------------+--------------+
      | aes-128-ecb | F7F5BF0E76D2D2BE53E6535A5124E6D7 |           16 |
      +-------------+----------------------------------+--------------+
      +----------------+-----------+---------------------------+
      | twice_the_same | roundtrip | fifteen_byte_key_the_same |
      +----------------+-----------+---------------------------+
      |              1 |         1 |                         0 |
      +----------------+-----------+---------------------------+
      +-------------+--------------+
      | mode        | cipher_bytes |
      +-------------+--------------+
      | aes-256-cbc |           16 |
      +-------------+--------------+
      ERROR 1582 (42000) at line 1: Incorrect parameter count in the call to native function 'aes_encrypt'
      +----------------------+
      | wrong_key_gives_null |
      +----------------------+
      |                    1 |
      +----------------------+
      ERROR 1305 (42000) at line 1: FUNCTION learner.crypt does not exist
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near '('labpass')' at line 1
  - name: "and in SQLite"
    run: cd /home/learner/lab/pc-cipher && test -s four.txt && cat four.txt
    expect: |
      32|16
      0
      sha3|1
      sha3|2
      32|0967195212f111b441a964221694c3364be2251a5aa6ded92dc4d9211d53fc7b
      Error: in prepare, no such function: md5
        select md5('pangolin')
               ^--- error here
      Error: in prepare, no such function: uuid
        select uuid()
               ^--- error here
      blob|text|integer
      0|0
      No such file or directory
```
