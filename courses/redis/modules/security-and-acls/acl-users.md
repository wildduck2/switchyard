---
id: acl-users
title: ACL users
summary: "Give each application its own user, with its own passwords and only the rights it needs. Create users with ACL SETUSER, read them back with ACL GETUSER and ACL LIST, log in as them with AUTH and redis-cli's --user, rotate passwords without downtime, switch users off, and delete them, which closes their connections."
minutes: 40
objectives:
  - Create, inspect, change and delete users with ACL SETUSER, GETUSER, LIST, USERS and DELUSER
  - Log in as a user with AUTH, HELLO and redis-cli, and check who you are with ACL WHOAMI
  - Rotate a user's password with no downtime, using two passwords at once
  - Explain on and off, nopass, reset, and what deleting a user does to its connections
sources:
  - title: "ACL"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/security/acl/
  - title: "ACL SETUSER"
    url: https://redis.io/docs/latest/commands/acl-setuser/
  - title: "ACL GETUSER"
    url: https://redis.io/docs/latest/commands/acl-getuser/
---

## A server with users

An **access control list**, ACL, says what each user may do: which commands, which keys, which pub/sub channels. Every connection is logged in as one user. Start a server, and list its users:

```console runnable
$ rlab stop

$ rlab server 6400
server 6400

$ redis-cli -p 6400 ACL USERS
1) "default"

$ redis-cli -p 6400 ACL LIST
1) "user default on nopass sanitize-payload ~* &* +@all"

$ redis-cli -p 6400 ACL WHOAMI
"default"
```

There is one user, `default`, and every new connection is logged in as it. Its rules read left to right: `on` means it may log in, `nopass` that any password does, `~*` every key, `&*` every channel, and `+@all` every command. `sanitize-payload` concerns `RESTORE` payloads, which the server checks. So a fresh server gives everyone everything.

## ACL SETUSER

`ACL SETUSER` creates a user, or changes one. A new user starts with no rights at all:

```console runnable
$ redis-cli -p 6400 ACL SETUSER cache
OK

$ redis-cli -p 6400 ACL LIST
1) "user cache off sanitize-payload resetchannels -@all"
2) "user default on nopass sanitize-payload ~* &* +@all"
```

`off` means it can't log in, it has no password, no keys, `resetchannels` means no channels, and `-@all` no commands. Rules follow the user name, and each one adds to what's there. Give `cache` a password, its keys and two commands, and switch it on:

```console runnable
$ redis-cli -p 6400 ACL SETUSER cache on '>cache-pw-1' '~cache:*' +get +set
OK

$ redis-cli -p 6400 ACL GETUSER cache
 1) "flags"
 2) 1) "on"
    2) "sanitize-payload"
 3) "passwords"
 4) 1) "9fdd51df584523f225a5cceb0465f82439ec28460a3069c37e3cdb66b9c70444"
 5) "commands"
 6) "-@all +get +set"
 7) "keys"
 8) "~cache:*"
 9) "channels"
10) ""
11) "selectors"
12) (empty array)
```

- `>password` adds a password. The server keeps only its SHA-256 hash, which `GETUSER` lists under `passwords`.
- `~cache:*` allows the keys that match the pattern, with the same glob syntax as `KEYS`.
- `+get` and `+set` allow two commands.

`GETUSER` gives the rules field by field: `flags`, `passwords`, `commands`, `keys`, `channels`, and `selectors`, which the next lesson covers. Quote rules in the shell: `>` and `*` mean something to it.

## Logging in as a user

`AUTH` with two arguments logs in as the named user. redis-cli takes `--user` and `--pass`, or `--user` with `--askpass`:

```console runnable
$ printf 'AUTH cache cache-pw-1\nACL WHOAMI\nSET cache:home html\nGET cache:home\n' | redis-cli -p 6400
OK
(error) NOPERM User cache has no permissions to run the 'acl|whoami' command
OK
"html"

$ redis-cli -p 6400 --user cache --pass cache-pw-1 --no-auth-warning SET cache:about html
OK

$ redis-cli -p 6400 --user cache --pass cache-pw-1 --no-auth-warning SET session:1 x
(error) NOPERM No permissions to access a key

$ redis-cli -p 6400 --user cache --pass cache-pw-1 --no-auth-warning DEL cache:home
(error) NOPERM User cache has no permissions to run the 'del' command

$ redis-cli -p 6400 --user cache --pass wrong --no-auth-warning PING
AUTH failed: WRONGPASS invalid username-password pair or user is disabled.
PONG
```

- `ACL WHOAMI` is refused too: `cache` may run `GET` and `SET`, nothing else, not even that.
- `SET session:1` is refused with `NOPERM No permissions to access a key`: the command is allowed, the key isn't.
- `DEL` is refused as a command.
- A wrong password gives `WRONGPASS`, the same answer as an unknown user or one that's `off`, so a client can't probe which users exist. Then redis-cli sent `PING` anyway, on a connection still logged in as `default`, which needs no password on this server, so it answered `PONG`. A script must check for `AUTH failed`, or switch `default` off, as the end of this lesson does.

`HELLO 3 AUTH cache cache-pw-1` logs in while switching to RESP3, as the last lesson showed for `default`.

## Changing a user

Rules add up: each `SETUSER` changes only what it names. `reset` clears everything first, back to a user with no rights:

```console runnable
$ redis-cli -p 6400 ACL SETUSER cache +del
OK

$ redis-cli -p 6400 ACL GETUSER cache | sed -n '/^commands$/{n;p}'
-@all +get +set +del

$ redis-cli -p 6400 ACL SETUSER cache -del
OK

$ redis-cli -p 6400 ACL GETUSER cache | sed -n '/^commands$/{n;p}'
-@all +get +set -del
```

## Rotating a password

A user can have several passwords, and any of them logs it in. That makes rotation painless: add the new password, move the applications to it one by one, then remove the old one with `<`:

```console runnable
$ redis-cli -p 6400 ACL SETUSER cache '>cache-pw-2'
OK

$ for pw in cache-pw-1 cache-pw-2; do redis-cli -p 6400 AUTH cache $pw; done
OK
OK

$ redis-cli -p 6400 ACL SETUSER cache '<cache-pw-1'
OK

$ for pw in cache-pw-1 cache-pw-2; do redis-cli -p 6400 AUTH cache $pw; done
(error) WRONGPASS invalid username-password pair or user is disabled.
OK

$ redis-cli -p 6400 ACL GETUSER cache | sed -n '/^passwords$/,/^commands$/p'
passwords
0fafdf19871bb02f3b6461e62c1762d027e06a37f9842e0092606b1831a79ad6
commands
```

Connections already logged in stay logged in when a password is removed. Other password rules:

- `#<hash>` adds a password by its SHA-256 hash, so the clear password never has to be typed on the server.
- `!<hash>` removes one by its hash.
- `nopass` lets any password log the user in, and `resetpass` removes every password and `nopass`, so the user can't log in until it gets a new one.

## Switching off and deleting

`off` stops new logins, and leaves current connections alone. `ACL DELUSER` deletes users, and closes every connection logged in as them. Make a worker user that waits for jobs, and delete it while it waits:

```console runnable
$ redis-cli -p 6400 ACL SETUSER worker on '>worker-pw' '~jobs:*' +blpop
OK

$ (timeout 10 redis-cli -p 6400 --user worker --pass worker-pw --no-auth-warning BLPOP jobs:queue 0 > ~/worker.out 2>&1 &); sleep 0.3

$ redis-cli -p 6400 CLIENT LIST | grep -o 'cmd=[^ ]* user=worker'
cmd=blpop user=worker

$ redis-cli -p 6400 ACL DELUSER worker
(integer) 1

$ sleep 0.3; redis-cli -p 6400 CLIENT LIST | grep -c 'user=worker'
0

$ cat ~/worker.out; rm ~/worker.out
Error: Server closed the connection

$ redis-cli -p 6400 ACL DELUSER default
(error) ERR The 'default' user cannot be removed
```

`DELUSER` answered the number of users it deleted, and the blocked worker was disconnected at once. The `default` user can't be deleted. To lock it down, give it a password or switch it `off`, once the applications have users of their own:

```console runnable
$ redis-cli -p 6400 ACL SETUSER admin on '>admin-pw' '~*' '&*' +@all
OK

$ redis-cli -p 6400 ACL SETUSER default off
OK

$ redis-cli -p 6400 PING
(error) NOAUTH Authentication required.

$ redis-cli -p 6400 --user admin --pass admin-pw --no-auth-warning ACL USERS
1) "admin"
2) "cache"
3) "default"

$ rlab stop
```

With `default` off, a client that doesn't log in as a named user can't do anything: the first command answered `NOAUTH`. Create the admin user first, or you lock yourself out.

```quiz
id: au-fresh
question: "What can a fresh server's default user do?"
options:
  - "Nothing until it gets a password"
  - text: "Everything: it's on, nopass, with every key, channel and command"
    correct: true
  - "Only read"
  - "Only PING"
explain: "That's why a fresh server lets everyone do everything."
```

```quiz
id: au-new-user
question: "What rights does ACL SETUSER newuser, with no rules, give?"
options:
  - "The same as default"
  - text: "None: the user is off, with no password, keys, channels or commands"
    correct: true
  - "Read access to every key"
  - "It's refused without rules"
explain: "Rules follow the name, and each one adds to what's there."
```

```quiz
id: au-nokey
question: "A user has +set and ~cache:*. What happens to SET session:1 x?"
options:
  - "It works: the command is allowed"
  - text: "NOPERM: the command is allowed, the key isn't"
    correct: true
  - "NOAUTH"
  - "WRONGPASS"
explain: "Commands and keys are checked separately."
```

```quiz
id: au-wrongpass
question: "Why does a wrong password, an unknown user and a user that's off all give the same WRONGPASS?"
options:
  - "It's a bug"
  - text: "So a client can't find out which user names exist"
    correct: true
  - "WRONGPASS covers TLS errors too"
  - "They don't"
explain: "The ACL log tells the operator which one it was."
```

```quiz
id: au-rotate
question: "How do you change a user's password without logging out the applications that use it?"
options:
  - "resetpass, then the new one"
  - text: "Add the new one with >, move the applications to it, then remove the old one with <"
    correct: true
  - "Restart the server"
  - "Delete and recreate the user"
explain: "Any of a user's passwords logs it in."
```

```quiz
id: au-reset
question: "What does the rule reset do in ACL SETUSER?"
options:
  - "Restores the user's last rules"
  - text: "Clears every rule, back to a user with no rights, before the rules after it apply"
    correct: true
  - "Resets the password only"
  - "Deletes the user"
explain: "Without it, every SETUSER adds to the user's rules."
```

```quiz
id: au-deluser
question: "What happens to a client logged in as a user that ACL DELUSER deletes?"
options:
  - "It keeps working until it reconnects"
  - text: "It's disconnected at once"
    correct: true
  - "It's logged in as default"
  - "Nothing"
explain: "off, by contrast, only stops new logins."
```

```quiz
id: au-default-off
question: "Why create an admin user before switching default off?"
options:
  - "default can't be switched off"
  - text: "With default off, a connection that doesn't log in as a named user can run nothing, so you'd lock yourself out"
    correct: true
  - "ACL SETUSER needs two users"
  - "To keep CONFIG working"
explain: "default can't be deleted, only switched off or given a password."
```

```task
id: au-cache-user
title: A user for the cache
goal: |
  A server runs on 6400. Create a user `cache` that logs in with the password `cache-Pw7`, and may only run `GET`, `SET` and `DEL`, on keys that start with `cache:`.
setup: |
  rlab stop > /dev/null 2>&1
  rlab server 6400 > /dev/null
hints:
  - "`ACL SETUSER cache on '>cache-Pw7' '~cache:*' +get +set +del`."
checks:
  - name: the user can set and read its keys
    run: "redis-cli -p 6400 --user cache --pass cache-Pw7 --no-auth-warning SET cache:a 1; redis-cli -p 6400 --user cache --pass cache-Pw7 --no-auth-warning GET cache:a"
    expect: |
      OK
      1
  - name: the user is refused other keys and commands
    run: "redis-cli -p 6400 ACL DRYRUN cache GET user:1; redis-cli -p 6400 ACL DRYRUN cache FLUSHALL; redis-cli -p 6400 ACL DRYRUN cache DEL cache:a"
    expect: |
      User cache has no permissions to access the 'user:1' key
      User cache has no permissions to run the 'flushall' command
      OK
solution: |
  redis-cli -p 6400 ACL SETUSER cache on '>cache-Pw7' '~cache:*' +get +set +del
```

```task
id: au-rotate-task
title: Rotate a password
goal: |
  The user `api`, on the server on 6400, logs in with `old-Pw1`. Make it log in with `new-Pw2` instead: `old-Pw1` must stop working, and `api` must keep its rights.
setup: |
  rlab stop > /dev/null 2>&1
  rlab server 6400 > /dev/null
  redis-cli -p 6400 ACL SETUSER api on '>old-Pw1' '~api:*' +get > /dev/null
hints:
  - "`>` adds a password, and `<` removes one."
checks:
  - name: only the new password works
    run: "for pw in old-Pw1 new-Pw2; do redis-cli -p 6400 AUTH api $pw 2>&1 | grep -o 'WRONGPASS\\|OK'; done | paste -sd ' '"
    expect: WRONGPASS OK
  - name: api keeps its rights
    run: redis-cli -p 6400 ACL DRYRUN api GET api:1
    expect: OK
solution: |
  redis-cli -p 6400 ACL SETUSER api '>new-Pw2' '<old-Pw1'
```
