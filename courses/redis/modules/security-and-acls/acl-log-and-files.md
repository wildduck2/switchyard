---
id: acl-log-and-files
title: The ACL log and ACL files
summary: "See every refused login and command in ACL LOG: who, what, why, from where, and how often. Then keep users across restarts, in redis.conf with CONFIG REWRITE or in an ACL file with ACL SAVE and ACL LOAD, which loads all of a file or none of it."
minutes: 35
objectives:
  - Read ACL LOG entries, their reasons and their counts, and clear the log
  - Keep users in an ACL file with ACL SAVE, edit the file, and load it with ACL LOAD
  - Explain why a file with one bad line changes nothing, and where users live without an ACL file
sources:
  - title: "ACL LOG"
    url: https://redis.io/docs/latest/commands/acl-log/
  - title: "ACL SAVE"
    url: https://redis.io/docs/latest/commands/acl-save/
  - title: "ACL LOAD"
    url: https://redis.io/docs/latest/commands/acl-load/
  - title: "ACL: use an external ACL file"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/security/acl/
---

## ACL LOG

Start a server with an ACL file, an empty one for now, and one user with few rights:

```console runnable
$ rlab stop

$ mkdir -p ~/lab && : > ~/lab/users.acl

$ rlab server 6400 --aclfile /home/learner/lab/users.acl
server 6400

$ redis-cli -p 6400 ACL SETUSER app on '>app-pw' '~app:*' '&app:*' +get +set +publish
OK
```

Now get refused in four ways: a wrong password, a command the user may not run, a key outside its patterns, and a channel outside its patterns. Try the wrong password three times:

```console runnable
$ for i in 1 2 3; do redis-cli -p 6400 --user app --pass guess$i --no-auth-warning PING; done
AUTH failed: WRONGPASS invalid username-password pair or user is disabled.
PONG
AUTH failed: WRONGPASS invalid username-password pair or user is disabled.
PONG
AUTH failed: WRONGPASS invalid username-password pair or user is disabled.
PONG

$ redis-cli -p 6400 --user app --pass app-pw --no-auth-warning DEL app:1
(error) NOPERM User app has no permissions to run the 'del' command

$ redis-cli -p 6400 --user app --pass app-pw --no-auth-warning GET billing:1
(error) NOPERM No permissions to access a key

$ redis-cli -p 6400 --user app --pass app-pw --no-auth-warning PUBLISH ops:alerts hi
(error) NOPERM No permissions to access a channel

$ redis-cli -p 6400 ACL LOG | paste - - | grep -E '^(count|reason|object|username)'
count	1
reason	channel
object	ops:alerts
username	app
count	1
reason	key
object	billing:1
username	app
count	1
reason	command
object	del
username	app
count	3
reason	auth
object	AUTH
username	app
```

Each `PONG` is redis-cli carrying on as `default` after the failed login, as the lesson on ACL users showed. `ACL LOG` lists refusals, newest first, each as a list of fields. Filtered to four of them, there is one entry per kind:

- `reason` is `auth` for a failed login, `command`, `key` or `channel` for a refusal.
- `object` is what was refused: the command, the key or the channel. For `auth`, it's `AUTH`.
- `username` is the user it concerned.
- `count` is how many times it happened: the three failed logins made one entry with a count of 3. A refusal that repeats within 60 seconds of the last one updates the same entry.

Read one entry whole:

```console runnable
$ redis-cli -p 6400 ACL LOG 1
1)  1) "count"
    2) (integer) 1
    3) "reason"
    4) "channel"
    5) "context"
    6) "toplevel"
    7) "object"
    8) "ops:alerts"
    9) "username"
   10) "app"
   11) "age-seconds"
   12) "0.005"
   13) "client-info"
   14) "id=17 addr=127.0.0.1:32960 laddr=127.0.0.1:6400 fd=24 name= age=0 idle=0 flags=N db=0 sub=0 psub=0 ssub=0 multi=-1 watch=0 qbuf=42 qbuf-free=20432 argv-mem=19 multi-mem=0 rbs=16384 rbp=16384 obl=0 oll=0 omem=0 omem-shared=0 omem-unshared=0 tot-mem=38187 events=r cmd=publish user=app redir=-1 resp=2 lib-name= lib-ver= io-thread=0 tot-net-in=77 tot-net-out=5 tot-cmds=1 read-events=2 avg-pipeline-len-sum=2 avg-pipeline-len-cnt=2"
   15) "entry-id"
   16) (integer) 3
   17) "timestamp-created"
   18) (integer) 1794618676938
   19) "timestamp-last-updated"
   20) (integer) 1794618676938
```

- `context` is where the command ran: `toplevel` for a client, `multi` in a transaction, `lua` in a script, `module` from a module.
- `age-seconds` is how long ago the entry was last updated.
- `client-info` is the client's line from `CLIENT LIST` at that moment: its address shows where an attack, or a misconfigured application, comes from.
- `entry-id` numbers the entries, and `timestamp-created` and `timestamp-last-updated` are Unix milliseconds, from Redis 7.2.

The log is in memory, and keeps the last `acllog-max-len` entries, 128 by default. `ACL LOG RESET` empties it:

```console runnable
$ redis-cli -p 6400 CONFIG GET acllog-max-len
1) "acllog-max-len"
2) "128"

$ redis-cli -p 6400 ACL LOG RESET
OK

$ redis-cli -p 6400 ACL LOG
(empty array)
```

## ACL SAVE

Users made with `ACL SETUSER` live in memory, and a restart loses them. There are two places to keep them. Without an ACL file, users are written to `redis.conf` as `user` lines, by `CONFIG REWRITE`. With `aclfile` set, as here, they live in that file instead, and `CONFIG REWRITE` leaves them alone. `ACL SAVE` writes every user to the file:

```console runnable
$ redis-cli -p 6400 CONFIG GET aclfile
1) "aclfile"
2) "/home/learner/lab/users.acl"

$ redis-cli -p 6400 ACL SAVE
OK

$ cat ~/lab/users.acl
user app on sanitize-payload #05547dd11b298e04b4937dc62a8d94b26e22a8b5621239b795fa884e2a1a4c86 ~app:* resetchannels &app:* -@all +get +set +publish
user default on nopass sanitize-payload ~* &* +@all
```

Each line is a user, in the same form as `ACL LIST`, with password hashes, never clear passwords.

## ACL LOAD

The file can be edited, and `ACL LOAD` reads it back, replacing every user in memory with the file's. Add a user by hand:

```console runnable
$ echo 'user report on nopass ~report:* +@read' >> ~/lab/users.acl

$ redis-cli -p 6400 ACL LOAD
OK

$ redis-cli -p 6400 ACL USERS
1) "app"
2) "default"
3) "report"
```

`ACL LOAD` checks the whole file first. One bad line, and it changes nothing:

```console runnable
$ echo 'user broken on +nosuchcommand' >> ~/lab/users.acl

$ redis-cli -p 6400 ACL LOAD
(error) ERR /home/learner/lab/users.acl:4: Error in applying operation '+nosuchcommand': Unknown command or category name in ACL. WARNING: ACL errors detected, no change to the previously active ACL rules was performed

$ redis-cli -p 6400 ACL USERS
1) "app"
2) "default"
3) "report"

$ sed -i '$d' ~/lab/users.acl
```

The error names the file and line. Users the file doesn't list are deleted by `ACL LOAD`: the file is the whole truth. A server whose `aclfile` can't be loaded at startup refuses to start, so check the file with `ACL LOAD` on a running server before a restart. `aclfile` can't be combined with `user` lines in `redis.conf`: a server refuses to start with both.

```console runnable
$ rlab stop
```

```quiz
id: al-reasons
question: "Which reasons does an ACL LOG entry give?"
options:
  - text: "auth, command, key or channel"
    correct: true
  - "error, warning or info"
  - "read or write"
  - "local or remote"
explain: "object names what was refused, and username who."
```

```quiz
id: al-count
question: "A client fails to log in three times in a row. How many ACL LOG entries are there?"
options:
  - "Three"
  - text: "One, with a count of 3"
    correct: true
  - "None: failed logins aren't logged"
  - "One per second"
explain: "A refusal that repeats within 60 seconds updates the same entry."
```

```quiz
id: al-client-info
question: "Which field of an ACL LOG entry tells you where the refused client came from?"
options:
  - "context"
  - text: "client-info, the client's CLIENT LIST line, with its address"
    correct: true
  - "object"
  - "entry-id"
explain: "context says whether the command ran at top level, in a transaction, a script or a module."
```

```quiz
id: al-where-users
question: "Users made with ACL SETUSER survive a restart how?"
options:
  - "They always do"
  - text: "With an aclfile, through ACL SAVE; without one, through CONFIG REWRITE into redis.conf"
    correct: true
  - "Through BGSAVE"
  - "They can't"
explain: "aclfile and user lines in redis.conf can't be combined."
```

```quiz
id: al-load
question: "The ACL file has one line with an unknown command. What does ACL LOAD do?"
options:
  - "Loads every other line"
  - text: "Changes nothing, and names the file and line of the error"
    correct: true
  - "Deletes every user"
  - "Stops the server"
explain: "A server whose ACL file can't be loaded at startup refuses to start, so test with ACL LOAD first."
```

```quiz
id: al-hashes
question: "What does ACL SAVE write for a user's passwords?"
options:
  - "The clear passwords"
  - text: "Their SHA-256 hashes, after #"
    correct: true
  - "Nothing: passwords aren't saved"
  - "An encrypted copy"
explain: "The same form as ACL LIST."
```

```task
id: al-find
title: Who was refused
goal: |
  A server runs on 6400, and some client tried to log in with a wrong password. Find the user name it tried, from the ACL log, and write it into `~/who.txt`.
setup: |
  rlab stop > /dev/null 2>&1
  rlab server 6400 > /dev/null
  redis-cli -p 6400 ACL SETUSER billing on '>right-pw' '~bill:*' +get > /dev/null
  redis-cli -p 6400 --user billing --pass wrong-pw --no-auth-warning PING > /dev/null 2>&1
  rm -f /home/learner/who.txt
hints:
  - "`ACL LOG` lists the refusals; the `username` field names the user."
checks:
  - name: the file names the user
    run: cat ~/who.txt
    expect: billing
solution: |
  redis-cli -p 6400 ACL LOG | awk 'p { print; exit } $0 == "username" { p = 1 }' > ~/who.txt
```

```task
id: al-persist
title: Keep the users
goal: |
  A server runs on 6400 with the ACL file `~/lab/acl/users.acl`. Someone created the user `reports` with `ACL SETUSER`, but never saved it. Make sure `reports` survives a restart.
setup: |
  rlab stop > /dev/null 2>&1
  mkdir -p /home/learner/lab/acl
  printf 'user default on nopass ~* &* +@all\n' > /home/learner/lab/acl/users.acl
  rlab server 6400 --aclfile /home/learner/lab/acl/users.acl > /dev/null
  redis-cli -p 6400 ACL SETUSER reports on nopass '~report:*' +@read > /dev/null
hints:
  - "`ACL SAVE` writes every user to the ACL file."
checks:
  - name: the file has the user
    run: grep -c '^user reports on' ~/lab/acl/users.acl
    expect: "1"
solution: |
  redis-cli -p 6400 ACL SAVE
```
