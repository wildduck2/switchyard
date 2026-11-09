---
id: sql-injection
title: "SQL injection"
objective: "Break a query that builds SQL by concatenation, then fix it with binding and show the attack failing."
objectives:
  - "Show the same input read as data by a bound query and as syntax by a concatenated one, and read both in the server's log."
  - "Name the three things binding does not cover - a wildcard, an identifier, a second-order value - and write each one safely."
  - "Build dynamic SQL that has to be built, with the server's own quoting functions rather than by hand."
  - "Put the defences in order, from binding to least privilege, and say what each one stops that the one before it did not."
---

The lesson before this one sent parameters separately from the statement and measured the two paths a driver can take. This one is about what happens when you do not: when a program builds a query by pasting a value into the text, the server parses the result, and the value turns out to have been chosen to change what the statement means. That is SQL injection, and it is the same mechanism as the last lesson seen from the other side. Binding was the fix all along; this lesson shows the thing it fixes, measures the attack landing on the concatenated query and failing on the bound one, and then goes past binding to the three places it does not reach.

Everything here runs against a lab you can throw away, with a table of accounts and a table of salaries that one role is not allowed to read. Nothing in it touches a real system, and the point of every attack shown is the line that stops it.

## The lab

One cluster called `inject` on port 6311, logging every statement so that you can see what the server was actually asked, with an `accounts` table, a `salaries` table, a `scratch_target` row to delete, and two PL/pgSQL functions - one that builds its query by concatenation and one that does not:

```console runnable
$ cd /home/learner/lab/inject && ls -1 && psql -w -d "host=127.0.0.1 port=6311 dbname=postgres user=learner" -c "select current_setting('cluster_name') as cluster, current_setting('port') as port, current_setting('log_statement') as log_statement"
a
inject.py
 cluster | port | log_statement 
---------+------+---------------
 inject  | 6311 | all
(1 row)
```

The five accounts, three roles between them:

```console runnable
$ cd /home/learner/lab/inject && psql -w -d "host=127.0.0.1 port=6311 dbname=postgres user=learner" -c "select id, username, role from accounts order by id"
 id | username |  role   
----+----------+---------
  1 | ada      | admin
  2 | grace    | admin
  3 | alan     | analyst
  4 | edsger   | viewer
  5 | barbara  | viewer
(5 rows)
```

`inject.py` is the one program the lesson drives. Its payloads are named inside it - `or`, `union`, `delete` and so on - so that the shell never has to carry a quotation mark, and every attack is reproducible from a one-word key.

## A query built by hand, and the same query bound

Here is the query a great deal of code actually contains: a `where` clause with a value pasted into it. With an ordinary username it does exactly what it looks like:

```console runnable
$ cd /home/learner/lab/inject && python3 inject.py one ada
sent: select id, username, role from accounts where username = 'ada'
got:  [(1, 'ada', 'admin')]
```

Now the same code, the same single line of Python, with a username chosen so that the quotation mark in it ends the string and the rest is read as SQL:

```console runnable
$ cd /home/learner/lab/inject && python3 inject.py one or
sent: select id, username, role from accounts where username = '' or '1'='1'
got:  [(1, 'ada', 'admin'), (2, 'grace', 'admin'), (3, 'alan', 'analyst'), (4, 'edsger', 'viewer'), (5, 'barbara', 'viewer')]
```

The value was never a username. It was `' or '1'='1`, and pasted into the text it closed the string, added a condition that is always true, and left the whole table returned. The program did not run a different query by mistake; it ran exactly the query the attacker wrote.

The fix is the whole of the previous lesson. Send the value as a parameter and the statement is parsed before the value arrives:

```console runnable
$ cd /home/learner/lab/inject && python3 inject.py two or
sent: select id, username, role from accounts where username = %s
with: "' or '1'='1"
got:  []
```

Same input, same program, one difference: the value went in a Bind message instead of into the text. The server looked for an account whose username is the sixteen-character string `' or '1'='1`, found none, and returned nothing. The quotation mark is data now, and data cannot change a statement that was already parsed.

## What the server saw

The log settles it. The concatenated query and the bound query, one after the other:

```console runnable
$ cd /home/learner/lab/inject && : > a/server.log && python3 inject.py one or > /dev/null 2>&1 && python3 inject.py two or > /dev/null 2>&1 && grep -E "statement:|execute" a/server.log | sed -E "s/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\] /TIME [PID] /"
TIME [PID] learner@postgres LOG:  statement: select id, username, role from accounts where username = '' or '1'='1'
TIME [PID] learner@postgres LOG:  execute <unnamed>: select id, username, role from accounts where username = $1
```

The first line is `statement:` - the simple protocol, the text exactly as it was assembled, the injected condition now part of the query the server planned. The second is `execute <unnamed>:` with `$1` still a hole in it - the server parsed the statement with the value absent and the value never reached the parser. Those two log lines are the whole lesson. Every defence below is about the cases the second line does not already cover.

## Reading a table the query never named

The `or` payload returned the table the query was about. A different value returns a table it was not, by welding a second query onto the first with `union`:

```console runnable
$ cd /home/learner/lab/inject && python3 inject.py one union
sent: select id, username, role from accounts where username = '' union select amount, username, 'leaked' from salaries --'
got:  [(67000, 'barbara', 'leaked'), (61000, 'edsger', 'leaked'), (74000, 'alan', 'leaked'), (91000, 'ada', 'leaked'), (88000, 'grace', 'leaked')]
```

The query named only `accounts`. The result is five rows of `salaries`, column for column, because `union` appends a second select and the concatenation let the attacker write it. This is how an injection becomes a data breach rather than a curiosity: the attacker reads anything the database role is allowed to read, not only the table the code meant to expose.

Bound, the same input is sixteen-odd characters that match no username:

```console runnable
$ cd /home/learner/lab/inject && python3 inject.py two union
sent: select id, username, role from accounts where username = %s
with: "' union select amount, username, 'leaked' from salaries --"
got:  []
```

## A number is not a safe place either

It is tempting to think the quotation marks are the problem and a numeric column is safe. It is not, because a number pasted into SQL is text until the server reads it, and text can carry a condition:

```console runnable
$ cd /home/learner/lab/inject && python3 inject.py num numor
sent: select id, username from accounts where id = 0 or 1=1
got:  [(1, 'ada'), (2, 'grace'), (3, 'alan'), (4, 'edsger'), (5, 'barbara')]
```

No quotation mark anywhere, and the whole table comes back, because `0 or 1=1` is a perfectly good boolean expression once it is in the query. Bound, the value is handed over as a string to be read as an integer, and an integer is all it is allowed to be:

```console runnable
$ cd /home/learner/lab/inject && python3 inject.py bnum numor
sent: select id, username from accounts where id = %s
with: '0 or 1=1'
got:  InvalidTextRepresentation: invalid input syntax for type integer: "0 or 1=1"
```

The parameter never gets to be an expression. `0 or 1=1` is not a number, so the server rejects it where the concatenated version planned it.

## A statement that changes data

So far the attacks have read. This one writes, by ending the select and starting a second statement in the same string:

```console runnable
$ cd /home/learner/lab/inject && python3 inject.py stack delete
scratch_target before: 1
sent: select id, username, role from accounts where username = ''; delete from scratch_target; --'
got:  []
scratch_target after:  0
put back: 1
```

`scratch_target` had one row before and none after: the `delete` ran. psycopg sent this by the simple protocol, which accepts more than one statement in a string, so the appended `delete` executed as its own command. Bound, there is no second statement to run, because the extended protocol parses one statement per message and the payload stays a value:

```console runnable
$ cd /home/learner/lab/inject && python3 inject.py bstack delete
scratch_target before: 1
got:  []
scratch_target after:  1
```

The row is still there. Binding does not just quote the value; it removes the attacker's ability to introduce a statement at all.

## Binding is not the whole story: a wildcard is still a wildcard

Binding stops the value from being read as syntax. It does not stop the value from being meaningful where the query already treats it as meaningful. A `LIKE` pattern is the clearest case: bind a `%` and it is still a wildcard, because `LIKE` is where `%` means something:

```console runnable
$ cd /home/learner/lab/inject && python3 inject.py like pct
sent: select count(*) from accounts where username like '%%'
got:  5
bound, with '%%' -> 5
escaped,  with '\\%%' -> 0
```

The bound query matched every row. That is not injection - the value cannot change the statement - but it is still the wrong answer, and against a large table a user who sends `%` can ask the database to match everything. The fix is not binding, which is already in place, but escaping the wildcards in the value when you want them matched literally: the third line puts a backslash in front of the `%` so it is a character to match rather than a pattern, and the count goes to zero because no username literally contains one. An underscore is the same story:

```console runnable
$ cd /home/learner/lab/inject && python3 inject.py like under
sent: select count(*) from accounts where username like '_%'
got:  5
bound, with '_%' -> 5
escaped,  with '\\_%' -> 0
```

## Escaping by hand, and where it breaks

Before binding was universal, people escaped the value by doubling its quotation marks. It can be made to work, and the lesson of this section is why you should not rely on it:

```console runnable
$ cd /home/learner/lab/inject && python3 inject.py escape or
doubled: "'' or ''1''=''1"
sent:    select count(*) from accounts where username = ''' or ''1''=''1'
got:     0
standard_conforming_strings: on
turned off, and the same doubled value: 0
```

With `standard_conforming_strings` on - the default for twenty years - doubling the quotes is enough and the attack returns nothing. But the escaping is only correct because of a server setting the application does not control, and the same doubled value against a backslash tells the rest of the story:

```console runnable
$ cd /home/learner/lab/inject && python3 inject.py escape backslash
doubled: "\\'' or 1=1 --"
sent:    select count(*) from accounts where username = '\'' or 1=1 --'
got:     0
standard_conforming_strings: on
turned off, and the same doubled value: 5
```

Turn `standard_conforming_strings` off, and a backslash in the value becomes an escape character that eats the quotation mark the doubling added. The hand-escaped string that was safe a moment ago now matches every row. Hand-escaping is a correctness argument you have to win against the server's configuration, the client encoding and every edge case; binding is the server doing it for you, with the facts the application does not have.

## Client-side quoting

psycopg's client cursor quotes the value in the driver and sends the finished string, which is the one form of concatenation that is safe, because the driver does the quoting with the encoding in hand:

```console runnable
$ cd /home/learner/lab/inject && python3 inject.py client or
the client built: select id, username, role from accounts where username = ''' or ''1''=''1'
got:              []
```

The attacker's quotation marks were doubled, the whole thing became one quoted literal, and it matched nothing. This is what a correct hand-escape would look like if a library that knows the encoding wrote it. It is still the simple protocol and still worth preferring the bound form, but it is not a vulnerability - the string the client built is a single, properly quoted value.

## What a parameter cannot be: the order-by column

A parameter is a value, never a piece of the statement's structure. You cannot bind a table name, a column name, or an `ORDER BY` target - the previous lesson measured this - and the place it bites in real code is sorting by a user-chosen column. Here is a legitimate column name handled three ways:

```console runnable
$ cd /home/learner/lab/inject && python3 inject.py order username
sent: select username from accounts order by username limit 3
got:  ['ada', 'alan', 'barbara']
as a parameter: ['ada', 'grace', 'alan']
composed from a whitelist: ['ada', 'alan', 'barbara']
```

The first line concatenates the name into the query and sorts correctly - and is exactly the injection vector. The second sends it as a parameter, and `order by $1` sorts by a constant, so nothing is sorted at all and the rows come back in storage order. Only the third is both safe and correct: it checks the name against a whitelist of the columns you actually allow and composes it with `psycopg.sql.Identifier`, which quotes it. Now a hostile value shows why the whitelist is not optional:

```console runnable
$ cd /home/learner/lab/inject && python3 inject.py order subselect
sent: select username from accounts order by (select amount from salaries where username = accounts.username) limit 3
got:  ['edsger', 'barbara', 'alan']
as a parameter: ['ada', 'grace', 'alan']
composed from a whitelist: rejected, '(select amount from salaries where username = accounts.username)' is not a column
```

That `order by (select amount ...)` sorts the usernames by a salary the query never returned - a blind channel that leaks the ordering of a table the user cannot see. A parameter cannot carry it, so `order by $1` sorts by a constant again and does nothing; and the whitelist rejects it, because it is not one of the names on the list. Anything not on the list is refused before it reaches the server.

## Second order: safe in, dangerous out

The most missed case is a value that was stored safely and is dangerous when it comes back out. Bind the value on the way in, read it back, and paste it into a second query:

```console runnable
$ cd /home/learner/lab/inject && python3 inject.py second or
stored with binding, and read back: ' or '1'='1
then concatenated into a second query:
sent: select count(*) from accounts where username = '' or '1'='1'
got:  5
```

The value was bound correctly when it was stored - no injection there - and then concatenated into the next query, where it injected. The lesson is that binding is a property of each query, not of the data. A value is not clean because it was once stored safely; the query that reads it back has to bind it too. Every query, not every input.

## The server's own quoting functions

Sometimes SQL genuinely has to be built as text - a dynamic `ORDER BY`, a generated migration, a query whose shape depends on input. When you cannot bind, the server gives you the quoting functions to build it correctly, and `format` with the right placeholder is the one to reach for:

```console runnable
$ cd /home/learner/lab/inject && python3 inject.py quoting quote
quote_literal(%s)                -> 'o''hara'
quote_ident(%s)                  -> "o'hara"
format('where u = %%L', %s::text) -> where u = 'o''hara'
format('order by %%I', %s::text) -> order by "o'hara"
format('where u = %%s', %s::text) -> where u = o'hara
```

`quote_literal` wraps a value as a string literal and doubles its quotes; `quote_ident` wraps an identifier in double quotes; `format` with `%L` does the literal and `%I` does the identifier. `%s` does neither - it drops the value in raw - which is the one to never use with untrusted input. An identifier with a space in it shows the same functions handling a name that would otherwise need care:

```console runnable
$ cd /home/learner/lab/inject && python3 inject.py quoting space
quote_literal(%s)                -> 'my column'
quote_ident(%s)                  -> "my column"
format('where u = %%L', %s::text) -> where u = 'my column'
format('order by %%I', %s::text) -> order by "my column"
format('where u = %%s', %s::text) -> where u = my column
```

## Injection inside the database

Concatenation is not only an application mistake. A PL/pgSQL function that builds a query with `EXECUTE 'select ... ' || arg` is injectable exactly as the application was, and the lab has two functions to compare - one built by concatenation, one built with `format(%L)`:

```console runnable
$ cd /home/learner/lab/inject && python3 inject.py plpg admin
find_by_role_bad   -> 2
find_by_role_good  -> 2
```

With an ordinary argument both return the two admins. With the argument chosen to inject, they part company:

```console runnable
$ cd /home/learner/lab/inject && python3 inject.py plpg roleor
find_by_role_bad   -> 5
find_by_role_good  -> 0
```

The concatenating function returned all five rows; the `format('... %L', r)` function returned none, because `%L` quoted the argument into a literal that matches no role. Dynamic SQL inside the database is held to the same rule as dynamic SQL outside it.

## Least privilege

The last defence is the one that holds when the others have failed: the role the application connects as can only read what it is granted. The `union` that stole salaries earlier worked because the `learner` role could read the table. The `app` role cannot:

```console runnable
$ cd /home/learner/lab/inject && python3 inject.py priv union
as app: app
accounts: 5
salaries: InsufficientPrivilege: permission denied for table salaries
sent: select id, username, role from accounts where username = '' union select amount, username, 'leaked' from salaries --'
got:  InsufficientPrivilege: permission denied for table salaries
```

The injection still landed - the query is still malformed, the `union` is still there - and it got nothing, because the role has no privilege on `salaries`. Binding stops the injection; least privilege bounds the blast radius of the one that gets through. An application that connects as a role which can read only the tables it needs turns a total breach into a failed query in the log. Defence in depth means the attack has to beat every layer, and these layers fail independently.

## Clearing up

Stop the cluster and remove the folder. The course cluster is never touched:

```console runnable
$ cd /home/learner/lab/inject && psql -w -d "host=127.0.0.1 port=6311 dbname=postgres user=learner" -c "drop owned by app cascade; drop role app" && pg_ctl -D a -m fast stop && cd /home/learner/lab && rm -rf inject && ls inject 2>&1
DROP OWNED
DROP ROLE
waiting for server to shut down.... done
server stopped
ls: cannot access 'inject': No such file or directory
```

```quiz
id: q-si-data-vs-syntax
question: "A program runs `\"select * from accounts where username = '\" + name + \"'\"`. Why does the username `' or '1'='1` return the whole table?"
options:
  - text: "The quotation mark in the value closes the string, and the rest is pasted into the query as syntax the server then parses and runs."
    correct: true
    explain: "Concatenation puts the value into the text before the server sees it, so the parser cannot tell the attacker's SQL from the program's."
  - text: "PostgreSQL evaluates `'1'='1'` as a special always-true keyword that bypasses the where clause."
    why: "There is no special keyword. `'1'='1'` is an ordinary comparison; the problem is that it became part of the statement at all."
  - text: "The driver detected a login attempt and returned every row as a fallback."
    why: "No driver does this. The server ran exactly the query the concatenation produced, and that query asked for every row."
  - text: "The value was too long for the username column, so the comparison was skipped."
    why: "Length has nothing to do with it. The value changed the structure of the statement, which no length check would catch."
```

```quiz
id: q-si-binding-fix
question: "The same `' or '1'='1` is sent to `cur.execute(\"select * from accounts where username = %s\", (name,))`. What happens?"
options:
  - text: "The server looks for an account whose username is the literal string `' or '1'='1` and returns nothing."
    correct: true
    explain: "The statement is parsed with `$1` still a hole. The value arrives afterwards as data and can only be compared, never parsed."
  - text: "The driver raises a syntax error because the value contains a quotation mark."
    why: "A quotation mark in a bound value is ordinary data. The driver sends it verbatim in the Bind message with no error."
  - text: "The query still returns every row, because binding only escapes double quotes."
    why: "Binding does not escape anything; it sends the value in a separate message. The attack returns nothing, not every row."
  - text: "The server runs the injected `or` but logs a warning."
    why: "The injected text never reaches the parser, so there is nothing to run or warn about. The value is a value."
```

```quiz
id: q-si-log-line
question: "You are reading the log of a query you suspect was injected. Which line tells you it was built by concatenation rather than bound?"
options:
  - text: "A line beginning `statement:` whose text contains the literal value, rather than `execute <unnamed>:` whose text ends in `$1`."
    correct: true
    explain: "`statement:` is the simple protocol logging the assembled text; `$1` in an `execute` line means the value was sent separately and never pasted in."
  - text: "Any line that mentions the `accounts` table, because bound queries never name their tables."
    why: "Bound queries name their tables exactly as built ones do. The table name is not what distinguishes the two paths."
  - text: "A line with a longer duration, because injected queries always run slower."
    why: "Duration says nothing about how the query was built. An injected query can be faster or slower than the intended one."
  - text: "A line containing the word `union`, which only appears in injected queries."
    why: "`union` is a legitimate SQL keyword that appears in plenty of intended queries. Its presence proves nothing about binding."
```

```quiz
id: q-si-numeric
question: "A query concatenates a numeric id: `\"... where id = \" + v`. Why is binding `v` still necessary even though id is an integer column?"
options:
  - text: "Until the server reads it, the pasted value is text, so `0 or 1=1` is a valid boolean expression rather than a number."
    correct: true
    explain: "Concatenation puts the characters into the statement; the server parses them as an expression. Only binding forces the value to be read as an integer and nothing else."
  - text: "Integer columns are immune to injection, so binding is only a style preference here."
    why: "The column type does not protect the statement. `0 or 1=1` never has to be a valid integer to inject via concatenation."
  - text: "Binding converts the number to a string, which is what makes it safe."
    why: "Binding does the opposite - it forces the value to be read as the column's type. A bound `0 or 1=1` is rejected as a bad integer."
  - text: "PostgreSQL quotes numbers automatically, so the attack fails on its own."
    why: "Nothing quotes a concatenated number. The whole table came back in the measurement, because the expression was parsed."
```

```quiz
id: q-si-wildcard
question: "A `LIKE` query is correctly bound, and a user sends `%` as the pattern. It matches every row. Is this a SQL injection, and what is the fix?"
options:
  - text: "It is not injection - the value cannot change the statement - but `%` is a wildcard where `LIKE` already treats it as one, so you escape the wildcards in the value."
    correct: true
    explain: "Binding stops the value being read as syntax; it does not stop it being meaningful where the query already treats it as meaningful. Escape `%` and `_` for a literal match."
  - text: "It is injection, and the fix is to bind the pattern, which this query failed to do."
    why: "The query was bound. The value could not alter the statement; it was simply a wildcard in a place that honours wildcards."
  - text: "It is injection, and the fix is to reject any input containing `%`."
    why: "It is not injection, and rejecting `%` outright breaks legitimate searches. Escaping it for a literal match is the correct fix."
  - text: "It is harmless and needs no fix, because binding already made it safe."
    why: "Binding made it safe from injection, not from matching everything. A `%` against a large table is still a real problem worth fixing."
```

```quiz
id: q-si-hand-escape
question: "Hand-escaping doubles the quotation marks in a value instead of binding it. Why is that fragile?"
options:
  - text: "Its correctness depends on server and client settings the application does not control, such as `standard_conforming_strings`, so a backslash can undo the doubling."
    correct: true
    explain: "With conforming strings off, a backslash escapes the quote the doubling added. Binding does the quoting in the server with facts the application does not have."
  - text: "Doubling quotes is slower than binding, so it fails under load."
    why: "Speed is not the issue. Hand-escaping is fragile because it can be correct and then wrong when a setting changes, not because it is slow."
  - text: "Doubling quotes only works for the `app` role and not for superusers."
    why: "The role is irrelevant. The fragility is about string parsing rules, which apply to every role equally."
  - text: "It is not fragile; doubling quotes is exactly what binding does internally."
    why: "Binding sends the value in a separate message and never doubles anything. Hand-escaping has edge cases binding does not."
```

```quiz
id: q-si-order-by
question: "You need to let users sort by a column they choose. Why can you not bind the column name, and what do you do instead?"
options:
  - text: "A parameter is a value, so `order by $1` sorts by a constant; you whitelist the allowed column names and compose the identifier with `sql.Identifier`."
    correct: true
    explain: "Identifiers are part of the statement's structure, not values. The safe pattern is to validate against a fixed set and quote the chosen name as an identifier."
  - text: "You can bind it, but only if you cast it with `%s::regclass` first."
    why: "A cast does not turn a value into an identifier. `order by $1::regclass` still does not sort by that column."
  - text: "You concatenate it directly, because column names cannot carry an injection."
    why: "A sortable expression concatenated into `order by` is itself an injection channel, as the subselect payload showed. A whitelist is required."
  - text: "You reject all sorting, because user-chosen order is impossible to do safely."
    why: "It is entirely possible with a whitelist and a composed identifier. Rejecting the feature is unnecessary."
```

```quiz
id: q-si-second-order
question: "A value was bound correctly when it was stored. Later it is read back and concatenated into a second query, which injects. What does this show?"
options:
  - text: "Binding is a property of each query, not of the data - a value is not clean because it was once stored safely, so the query that reads it back must bind it too."
    correct: true
    explain: "This is second-order injection. The data carries no safety with it; every query that uses the value, in or out, has to parameterise it."
  - text: "The storage was done wrong, and binding on the way in should have sanitised the value permanently."
    why: "Binding on the way in was correct and does not sanitise the stored value; it only protects that one statement. The second query is where it failed."
  - text: "Reading from your own database is always safe, so this cannot really inject."
    why: "The measurement showed it injecting. Data from your own database is untrusted the moment it is concatenated into a new statement."
  - text: "The fix is to escape the value once before storing it."
    why: "Escaping before storage corrupts the stored data and still does not protect the read-back query. Binding every query is the fix."
```

```quiz
id: q-si-least-privilege
question: "An injected `union` reaches `salaries`, but the application's role has no privilege on that table, so it returns `permission denied`. What is the role of least privilege here?"
options:
  - text: "It bounds the blast radius of an injection that binding did not stop - the attack still lands but can read only what the role is granted."
    correct: true
    explain: "Defences fail independently. Binding prevents the injection; least privilege limits what a successful one can reach. Depth means beating every layer."
  - text: "It prevents the injection itself, making binding unnecessary."
    why: "Least privilege does not stop the injection - the query was still malformed and ran. It only limits what the malformed query could read."
  - text: "It is irrelevant once you bind, because a bound application never has an injection to contain."
    why: "No application is perfectly free of injection bugs. Least privilege is the layer that holds when one slips through, which is exactly why it matters."
  - text: "It works only against `union` attacks and not against `or` or stacked statements."
    why: "Least privilege bounds what any successful injection can touch, regardless of its shape. It is not specific to `union`."
```

SQL injection is binding seen from the other side. A value pasted into the text of a statement is parsed as part of it, so a value chosen to contain SQL changes what the statement means. A value sent as a parameter arrives after the statement is parsed and can only be compared, never parsed. The fix is not a filter or an escape; it is never building the statement out of the value in the first place.

The server's log distinguishes the two paths beyond doubt. `statement:` is the simple protocol and the text holds the literal value, injected condition and all. `execute <unnamed>:` holds `$1` because the value went in a Bind message and never reached the parser. When you are auditing, that difference is what you look for.

A numeric column is not a safe place to concatenate. A pasted `0 or 1=1` is a boolean expression the moment the server parses the text, with no quotation mark required. Bound, the same value is forced to be read as an integer and is rejected. Type the parameter, do not trust the column.

Stacked statements are an injection, not just a read. Through the simple protocol a pasted `; delete from ...` runs as its own command. The extended protocol parses one statement per Parse, so a bound value cannot introduce a second statement at all. This is a second reason to bind beyond quoting.

Binding does not make a value harmless where the query already treats it as meaningful. A bound `%` or `_` in a `LIKE` pattern is still a wildcard; escape the wildcards when you want a literal match. This is not injection - the value cannot change the statement - but it is still the wrong answer.

Hand-escaping by doubling quotes can be made correct and is fragile, because its correctness depends on `standard_conforming_strings`, the client encoding, and edge cases the application does not control. A backslash with conforming strings off undoes the doubling. Let the driver or the server quote, with the facts you do not have.

A parameter is a value and never a piece of structure. You cannot bind a table name, a column name, or an `ORDER BY` target. For a user-chosen sort column, validate against a whitelist of allowed names and compose the identifier with `psycopg.sql.Identifier`, which quotes it. A sortable expression concatenated into `order by` is its own injection channel.

Second-order injection is the case people miss: a value bound safely on the way in, read back, and concatenated into a second query. Binding is a property of each query, not of the data. Every query that uses a value binds it, including the ones that read it back out of your own database.

When SQL genuinely has to be built as text, build it with the server's quoting functions. `quote_literal` and `format('%L', ...)` produce a string literal; `quote_ident` and `format('%I', ...)` produce an identifier; `format('%s', ...)` drops the value in raw and must never carry untrusted input. The same rule applies inside the database: a PL/pgSQL `EXECUTE` built by concatenation injects exactly as the application does.

Least privilege is the layer that holds when binding has failed. A role that can read only the tables it needs turns a successful injection into a `permission denied` in the log. Binding prevents the injection; least privilege bounds what one that slips through can reach. Defence in depth means the attack has to beat every layer, and the layers fail independently.

## Practical tasks

```task
id: si-t1
title: "The attack, and the fix"
folder: /home/learner/lab/si-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/si-t1
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6321
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/si-t1'
  fsync = off
  cluster_name = 'si-1'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  S="host=127.0.0.1 port=6321 dbname=postgres user=learner"
  psql -w -X -q -d "$S" <<'SQL'
  create table accounts (
    id serial primary key,
    username text unique not null,
    email text not null,
    role text not null,
    created date not null
  );
  insert into accounts (username, email, role, created) values
    ('ada',     'ada@example.invalid',     'admin',   '2024-01-05'),
    ('grace',   'grace@example.invalid',   'admin',   '2024-02-11'),
    ('alan',    'alan@example.invalid',    'analyst', '2024-03-19'),
    ('edsger',  'edsger@example.invalid',  'viewer',  '2024-04-02'),
    ('barbara', 'barbara@example.invalid', 'viewer',  '2024-05-27');
  create table salaries (username text primary key, amount int not null);
  insert into salaries values ('ada', 91000), ('grace', 88000),
    ('alan', 74000), ('edsger', 61000), ('barbara', 67000);
  create table notes (id serial primary key, author text not null, body text not null);
  create table scratch_target (id int primary key, label text);
  insert into scratch_target values (1, 'still here');
  create role app login password 'labpass';
  grant select on accounts to app;
  grant usage on schema public to app;
  create function find_by_role_bad(r text) returns setof accounts
    language plpgsql as $fn$
  begin
    return query execute 'select * from accounts where role = ''' || r || '''';
  end
  $fn$;
  create function find_by_role_good(r text) returns setof accounts
    language plpgsql as $fn$
  begin
    return query execute format('select * from accounts where role = %L', r);
  end
  $fn$;
  SQL
  cp /var/tmp/inject.py $W/inject.py
  echo "setup done"
goal: |
  A cluster is running on port 6321 logging every statement, with an accounts table, a salaries table, a scratch_target row and two PL/pgSQL functions. inject.py is already written, with named payloads so the shell never carries a quotation mark. Show the same input read as data by a bound query and as syntax by a concatenated one, prove it in the log, and then show that a number and a second statement are no safer.
  attack.txt: the hand-built query with an ordinary username, then with a username chosen to be read as syntax, then with one that welds on a second select and reads the salaries table.
  bound.txt: the same two hostile inputs sent as parameters, each returning nothing.
  log.txt: the two log lines the server wrote, one concatenated and one bound, with the timestamp and PID masked.
  shapes.txt: a number concatenated and then bound, and a statement that deletes a row concatenated and then bound, with the row counted before and after.
hints:
  - 'The payloads are named inside inject.py - or, union, numor, delete - so pass the key, not the string.'
  - 'The one and num subcommands concatenate; two and bnum bind; stack and bstack are the statement-changing pair.'
  - 'Mask the timestamp and the bracketed PID in the log before writing it, or the file will not reproduce.'
  - 'The two log lines are different shapes: statement colon holds the literal, execute holds a dollar one.'
  - 'A bound number is handed over to be read as an integer, so an expression in it is rejected rather than planned.'
  - 'The stack payload runs its delete through the simple protocol; the bound form has no second statement to run.'
solution: |
  cd /home/learner/lab/si-t1
  W=/home/learner/lab/si-t1
  export IPORT=6321
  M='s/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\] /TIME [PID] /'
  echo "=== the query a program builds by hand" > $W/attack.txt
  echo "--- an ordinary username" >> $W/attack.txt
  python3 inject.py one ada >> $W/attack.txt
  echo "--- a username chosen to be read as syntax" >> $W/attack.txt
  python3 inject.py one or >> $W/attack.txt
  echo "--- and one that reads a table the query never named" >> $W/attack.txt
  python3 inject.py one union >> $W/attack.txt
  echo "=== the same two inputs, bound" > $W/bound.txt
  python3 inject.py two or >> $W/bound.txt
  python3 inject.py two union >> $W/bound.txt
  echo "=== what the server was asked, each way" > $W/log.txt
  : > a/server.log
  python3 inject.py one or > /dev/null 2>&1
  python3 inject.py two or > /dev/null 2>&1
  grep -E "statement:|execute" a/server.log | sed -E "$M" >> $W/log.txt
  echo "=== a number and a second statement are not safe places either" > $W/shapes.txt
  echo "--- a number concatenated, then bound" >> $W/shapes.txt
  python3 inject.py num numor >> $W/shapes.txt
  python3 inject.py bnum numor >> $W/shapes.txt
  echo "--- a statement that changes data, concatenated then bound" >> $W/shapes.txt
  python3 inject.py stack delete >> $W/shapes.txt
  python3 inject.py bstack delete >> $W/shapes.txt
  cd $W
  for F in attack.txt bound.txt log.txt shapes.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' attack.txt bound.txt log.txt shapes.txt
  ls -1 attack.txt bound.txt log.txt shapes.txt
checks:
  - name: "the attack landing on a concatenated query"
    run: cd /home/learner/lab/si-t1 && test -s attack.txt && cat attack.txt
    expect: |
      === the query a program builds by hand
      --- an ordinary username
      sent: select id, username, role from accounts where username = 'ada'
      got:  [(1, 'ada', 'admin')]
      --- a username chosen to be read as syntax
      sent: select id, username, role from accounts where username = '' or '1'='1'
      got:  [(1, 'ada', 'admin'), (2, 'grace', 'admin'), (3, 'alan', 'analyst'), (4, 'edsger', 'viewer'), (5, 'barbara', 'viewer')]
      --- and one that reads a table the query never named
      sent: select id, username, role from accounts where username = '' union select amount, username, 'leaked' from salaries --'
      got:  [(67000, 'barbara', 'leaked'), (61000, 'edsger', 'leaked'), (74000, 'alan', 'leaked'), (91000, 'ada', 'leaked'), (88000, 'grace', 'leaked')]
  - name: "the same input bound, and harmless"
    run: cd /home/learner/lab/si-t1 && test -s bound.txt && cat bound.txt
    expect: |
      === the same two inputs, bound
      sent: select id, username, role from accounts where username = %s
      with: "' or '1'='1"
      got:  []
      sent: select id, username, role from accounts where username = %s
      with: "' union select amount, username, 'leaked' from salaries --"
      got:  []
  - name: "what the server was actually asked"
    run: cd /home/learner/lab/si-t1 && test -s log.txt && cat log.txt
    expect: |
      === what the server was asked, each way
      TIME [PID] learner@postgres LOG:  statement: select id, username, role from accounts where username = '' or '1'='1'
      TIME [PID] learner@postgres LOG:  execute <unnamed>: select id, username, role from accounts where username = $1
  - name: "a number and a statement are not safe places"
    run: cd /home/learner/lab/si-t1 && test -s shapes.txt && cat shapes.txt
    expect: |
      === a number and a second statement are not safe places either
      --- a number concatenated, then bound
      sent: select id, username from accounts where id = 0 or 1=1
      got:  [(1, 'ada'), (2, 'grace'), (3, 'alan'), (4, 'edsger'), (5, 'barbara')]
      sent: select id, username from accounts where id = %s
      with: '0 or 1=1'
      got:  InvalidTextRepresentation: invalid input syntax for type integer: "0 or 1=1"
      --- a statement that changes data, concatenated then bound
      scratch_target before: 1
      sent: select id, username, role from accounts where username = ''; delete from scratch_target; --'
      got:  []
      scratch_target after:  0
      put back: 1
      scratch_target before: 1
      got:  []
      scratch_target after:  1
```

```task
id: si-t2
title: "What binding does not cover"
folder: /home/learner/lab/si-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/si-t2
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6322
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/si-t2'
  fsync = off
  cluster_name = 'si-2'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  S="host=127.0.0.1 port=6322 dbname=postgres user=learner"
  psql -w -X -q -d "$S" <<'SQL'
  create table accounts (
    id serial primary key,
    username text unique not null,
    email text not null,
    role text not null,
    created date not null
  );
  insert into accounts (username, email, role, created) values
    ('ada',     'ada@example.invalid',     'admin',   '2024-01-05'),
    ('grace',   'grace@example.invalid',   'admin',   '2024-02-11'),
    ('alan',    'alan@example.invalid',    'analyst', '2024-03-19'),
    ('edsger',  'edsger@example.invalid',  'viewer',  '2024-04-02'),
    ('barbara', 'barbara@example.invalid', 'viewer',  '2024-05-27');
  create table salaries (username text primary key, amount int not null);
  insert into salaries values ('ada', 91000), ('grace', 88000),
    ('alan', 74000), ('edsger', 61000), ('barbara', 67000);
  create table notes (id serial primary key, author text not null, body text not null);
  create table scratch_target (id int primary key, label text);
  insert into scratch_target values (1, 'still here');
  create role app login password 'labpass';
  grant select on accounts to app;
  grant usage on schema public to app;
  create function find_by_role_bad(r text) returns setof accounts
    language plpgsql as $fn$
  begin
    return query execute 'select * from accounts where role = ''' || r || '''';
  end
  $fn$;
  create function find_by_role_good(r text) returns setof accounts
    language plpgsql as $fn$
  begin
    return query execute format('select * from accounts where role = %L', r);
  end
  $fn$;
  SQL
  cp /var/tmp/inject.py $W/inject.py
  echo "setup done"
goal: |
  A cluster is running on port 6322 with the same tables. inject.py is already written. Binding stops a value being read as syntax; it does not stop it being meaningful where the query already treats it as meaningful, and it cannot carry a piece of the statement's structure. Find the three places binding does not reach and write each one safely.
  wildcard.txt: a per cent and an underscore bound into a LIKE pattern, matching everything, then the same values with the wildcards escaped, matching nothing.
  identifier.txt: a column name offered as an order-by parameter and sorting by a constant, then a sortable expression concatenated into order by as its own injection channel, and the whitelist that rejects it.
  secondorder.txt: a value bound safely on the way in, read back, and concatenated into a second query, where it injects.
  escape.txt: hand-escaping by doubling quotes with standard_conforming_strings on and off, and the backslash that undoes it.
hints:
  - 'like takes pct or under; the escaped line is the third one, which doubles the backslash and escapes the wildcard.'
  - 'order takes a plain column name or the subselect payload; the whitelist line composes sql.Identifier.'
  - 'The second subcommand stores with binding and then concatenates the stored value into the next query.'
  - 'escape takes or or backslash; the section turns standard_conforming_strings off to show the doubling come undone.'
  - 'A bound order by sorts by a constant, so the as-a-parameter line is not an error, just a sort that does nothing.'
  - 'The whitelist rejects anything not in its set of column names before the value reaches the server.'
solution: |
  cd /home/learner/lab/si-t2
  W=/home/learner/lab/si-t2
  export IPORT=6322
  echo "=== binding does not stop a wildcard being a wildcard" > $W/wildcard.txt
  python3 inject.py like pct >> $W/wildcard.txt
  python3 inject.py like under >> $W/wildcard.txt
  echo "=== what a parameter cannot be: an order-by column" > $W/identifier.txt
  echo "--- a column name as a parameter, and the injection a sortable expression opens" >> $W/identifier.txt
  python3 inject.py order username >> $W/identifier.txt
  python3 inject.py order subselect >> $W/identifier.txt
  echo "=== second order: bound in, concatenated out" > $W/secondorder.txt
  python3 inject.py second or >> $W/secondorder.txt
  echo "=== escaping by hand, and where it breaks" > $W/escape.txt
  python3 inject.py escape or >> $W/escape.txt
  python3 inject.py escape backslash >> $W/escape.txt
  cd $W
  for F in wildcard.txt identifier.txt secondorder.txt escape.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' wildcard.txt identifier.txt secondorder.txt escape.txt
  ls -1 wildcard.txt identifier.txt secondorder.txt escape.txt
checks:
  - name: "a wildcard is still a wildcard"
    run: cd /home/learner/lab/si-t2 && test -s wildcard.txt && cat wildcard.txt
    expect: |
      === binding does not stop a wildcard being a wildcard
      sent: select count(*) from accounts where username like '%%'
      got:  5
      bound, with '%%' -> 5
      escaped,  with '\\%%' -> 0
      sent: select count(*) from accounts where username like '_%'
      got:  5
      bound, with '_%' -> 5
      escaped,  with '\\_%' -> 0
  - name: "what a parameter cannot be"
    run: cd /home/learner/lab/si-t2 && test -s identifier.txt && cat identifier.txt
    expect: |
      === what a parameter cannot be: an order-by column
      --- a column name as a parameter, and the injection a sortable expression opens
      sent: select username from accounts order by username limit 3
      got:  ['ada', 'alan', 'barbara']
      as a parameter: ['ada', 'grace', 'alan']
      composed from a whitelist: ['ada', 'alan', 'barbara']
      sent: select username from accounts order by (select amount from salaries where username = accounts.username) limit 3
      got:  ['edsger', 'barbara', 'alan']
      as a parameter: ['ada', 'grace', 'alan']
      composed from a whitelist: rejected, '(select amount from salaries where username = accounts.username)' is not a column
  - name: "safe in, dangerous out"
    run: cd /home/learner/lab/si-t2 && test -s secondorder.txt && cat secondorder.txt
    expect: |
      === second order: bound in, concatenated out
      stored with binding, and read back: ' or '1'='1
      then concatenated into a second query:
      sent: select count(*) from accounts where username = '' or '1'='1'
      got:  5
  - name: "why hand-escaping is fragile"
    run: cd /home/learner/lab/si-t2 && test -s escape.txt && cat escape.txt
    expect: |
      === escaping by hand, and where it breaks
      doubled: "'' or ''1''=''1"
      sent:    select count(*) from accounts where username = ''' or ''1''=''1'
      got:     0
      standard_conforming_strings: on
      turned off, and the same doubled value: 0
      doubled: "\\'' or 1=1 --"
      sent:    select count(*) from accounts where username = '\'' or 1=1 --'
      got:     0
      standard_conforming_strings: on
      turned off, and the same doubled value: 5
```

```task
id: si-t3
title: "Building SQL safely, and defence in depth"
folder: /home/learner/lab/si-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/si-t3
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6323
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/si-t3'
  fsync = off
  cluster_name = 'si-3'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  S="host=127.0.0.1 port=6323 dbname=postgres user=learner"
  psql -w -X -q -d "$S" <<'SQL'
  create table accounts (
    id serial primary key,
    username text unique not null,
    email text not null,
    role text not null,
    created date not null
  );
  insert into accounts (username, email, role, created) values
    ('ada',     'ada@example.invalid',     'admin',   '2024-01-05'),
    ('grace',   'grace@example.invalid',   'admin',   '2024-02-11'),
    ('alan',    'alan@example.invalid',    'analyst', '2024-03-19'),
    ('edsger',  'edsger@example.invalid',  'viewer',  '2024-04-02'),
    ('barbara', 'barbara@example.invalid', 'viewer',  '2024-05-27');
  create table salaries (username text primary key, amount int not null);
  insert into salaries values ('ada', 91000), ('grace', 88000),
    ('alan', 74000), ('edsger', 61000), ('barbara', 67000);
  create table notes (id serial primary key, author text not null, body text not null);
  create table scratch_target (id int primary key, label text);
  insert into scratch_target values (1, 'still here');
  create role app login password 'labpass';
  grant select on accounts to app;
  grant usage on schema public to app;
  create function find_by_role_bad(r text) returns setof accounts
    language plpgsql as $fn$
  begin
    return query execute 'select * from accounts where role = ''' || r || '''';
  end
  $fn$;
  create function find_by_role_good(r text) returns setof accounts
    language plpgsql as $fn$
  begin
    return query execute format('select * from accounts where role = %L', r);
  end
  $fn$;
  SQL
  cp /var/tmp/inject.py $W/inject.py
  echo "setup done"
goal: |
  A cluster is running on port 6323 with the same tables, the two PL/pgSQL functions, and a role app that may read accounts but not salaries. inject.py is already written. When SQL genuinely has to be built as text, build it with the server's quoting functions; and when binding has failed, least privilege is the layer that holds.
  quoting.txt: quote_literal and quote_ident and format with per cent L and per cent I and per cent s, over a value with a quote in it and an identifier with a space in it.
  plpgsql.txt: the two functions with an ordinary argument and then with an argument chosen to inject, one built by concatenation and one by format per cent L.
  privilege.txt: the app role running the union that stole salaries earlier, reading what it is granted and being refused what it is not.
  client.txt: psycopg's client cursor quoting the hostile value into a single literal that matches nothing.
hints:
  - 'quoting takes quote or space; format per cent s is the one that drops the value in raw and must never carry untrusted input.'
  - 'plpg takes admin or role; the concatenating function returns five rows for the injected argument and the format one returns none.'
  - 'priv connects as app with its password, and the union is refused because the role has no privilege on salaries.'
  - 'client uses a ClientCursor, whose mogrify shows the single quoted literal it would send.'
  - 'The injection still lands in the privilege case - the query is still malformed - and it gets nothing.'
  - 'format per cent L quotes its argument into a literal, which is why the good function matches no role.'
solution: |
  cd /home/learner/lab/si-t3
  W=/home/learner/lab/si-t3
  export IPORT=6323
  echo "=== the server's own quoting functions" > $W/quoting.txt
  python3 inject.py quoting quote >> $W/quoting.txt
  python3 inject.py quoting space >> $W/quoting.txt
  echo "=== the same mistake inside the database" > $W/plpgsql.txt
  echo "--- both functions with an ordinary argument" >> $W/plpgsql.txt
  python3 inject.py plpg admin >> $W/plpgsql.txt
  echo "--- and with the argument chosen to inject" >> $W/plpgsql.txt
  python3 inject.py plpg roleor >> $W/plpgsql.txt
  echo "=== least privilege bounds what the injection reaches" > $W/privilege.txt
  python3 inject.py priv union >> $W/privilege.txt
  echo "=== client-side quoting, which also defeats it" > $W/client.txt
  python3 inject.py client or >> $W/client.txt
  cd $W
  for F in quoting.txt plpgsql.txt privilege.txt client.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' quoting.txt plpgsql.txt privilege.txt client.txt
  ls -1 quoting.txt plpgsql.txt privilege.txt client.txt
checks:
  - name: "the server quoting functions"
    run: cd /home/learner/lab/si-t3 && test -s quoting.txt && cat quoting.txt
    expect: |
      === the server's own quoting functions
      quote_literal(%s)                -> 'o''hara'
      quote_ident(%s)                  -> "o'hara"
      format('where u = %%L', %s::text) -> where u = 'o''hara'
      format('order by %%I', %s::text) -> order by "o'hara"
      format('where u = %%s', %s::text) -> where u = o'hara
      quote_literal(%s)                -> 'my column'
      quote_ident(%s)                  -> "my column"
      format('where u = %%L', %s::text) -> where u = 'my column'
      format('order by %%I', %s::text) -> order by "my column"
      format('where u = %%s', %s::text) -> where u = my column
  - name: "the same mistake inside the database"
    run: cd /home/learner/lab/si-t3 && test -s plpgsql.txt && cat plpgsql.txt
    expect: |
      === the same mistake inside the database
      --- both functions with an ordinary argument
      find_by_role_bad   -> 2
      find_by_role_good  -> 2
      --- and with the argument chosen to inject
      find_by_role_bad   -> 5
      find_by_role_good  -> 0
  - name: "least privilege bounds the blast radius"
    run: cd /home/learner/lab/si-t3 && test -s privilege.txt && cat privilege.txt
    expect: |
      === least privilege bounds what the injection reaches
      as app: app
      accounts: 5
      salaries: InsufficientPrivilege: permission denied for table salaries
      sent: select id, username, role from accounts where username = '' union select amount, username, 'leaked' from salaries --'
      got:  InsufficientPrivilege: permission denied for table salaries
  - name: "client-side quoting defeats it too"
    run: cd /home/learner/lab/si-t3 && test -s client.txt && cat client.txt
    expect: |
      === client-side quoting, which also defeats it
      the client built: select id, username, role from accounts where username = ''' or ''1''=''1'
      got:              []
```
