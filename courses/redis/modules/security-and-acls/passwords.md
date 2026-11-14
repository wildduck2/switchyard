---
id: passwords
title: Who can connect
summary: "Redis trusts every client that reaches it, so the first defences are the network ones: bind and protected mode. Then a password: requirepass, AUTH, and the ways redis-cli takes one without leaving it in your shell history. Underneath, the password belongs to a user called default, which the next lessons build on. Finally, the commands kept local by default, and renamed commands, the old way to hide dangerous ones."
minutes: 35
objectives:
  - Explain what bind and protected mode let through
  - Require a password with requirepass, and authenticate with AUTH, HELLO and redis-cli's options
  - Show that requirepass sets the password of the default user
  - Explain the local-only DEBUG and MODULE commands, protected configs and rename-command
sources:
  - title: "Redis security"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/security/
  - title: "AUTH"
    url: https://redis.io/docs/latest/commands/auth/
---

## The network first

Redis is built to be reached by trusted clients on a trusted network. Every client that can open a connection can, by default, run every command: read every key, delete everything, rewrite the configuration. So the first question is who can reach the port at all. Start a server, and look at the two settings that decide it:

```console runnable
$ rlab stop

$ rlab server 6400
server 6400

$ redis-cli -p 6400 CONFIG GET bind
1) "bind"
2) "* -::*"

$ redis-cli -p 6400 CONFIG GET protected-mode
1) "protected-mode"
2) "yes"
```

- `bind` lists the addresses the server listens on. `* -::*` means every IPv4 address, and every IPv6 one if there is any, which the `-` makes optional. The course's server, and a fresh install from a package, bind to `127.0.0.1 -::1` instead: this machine only. Bind to the private address of the network your clients are on, never to a public one.
- `protected-mode yes`, the default, refuses clients from other machines while the server has no password and no `bind` setting of its own, the case of a server started with no configuration at all. It's a safety net for servers exposed by accident, not a defence to rely on.

A firewall in front of the port is the next layer, and a password the one after that.

## requirepass

`requirepass` sets a password that every connection must give before any other command. It can be set at runtime:

```console runnable
$ redis-cli -p 6400 CONFIG SET requirepass s3cret-lab-pass
OK

$ redis-cli -p 6400 PING
(error) NOAUTH Authentication required.

$ redis-cli -p 6400 SET k v
(error) NOAUTH Authentication required.
```

The connection that set it stays authenticated, but every new one gets `NOAUTH`. `AUTH` gives the password, on the connection it's sent on:

```console runnable
$ printf 'AUTH wrong\nAUTH s3cret-lab-pass\nPING\n' | redis-cli -p 6400
(error) WRONGPASS invalid username-password pair or user is disabled.
OK
PONG
```

A wrong password answers `WRONGPASS`, and the connection stays unauthenticated. `HELLO`, which switches to RESP3 as the [[resp-protocol]] module showed, refuses to run before authentication, so it takes the credentials itself:

```console runnable
$ redis-cli -p 6400 HELLO 3
(error) NOAUTH HELLO must be called with the client already authenticated, otherwise the HELLO <proto> AUTH <user> <pass> option can be used to authenticate the client and select the RESP protocol version at the same time

$ redis-cli -p 6400 HELLO 3 AUTH default s3cret-lab-pass | head -6
server redis
version 8.10.3
proto 3
id 18
mode standalone
role master
```

## Passwords and redis-cli

redis-cli has three ways to send `AUTH` for you:

```console runnable
$ redis-cli -p 6400 -a s3cret-lab-pass PING
Warning: Using a password with '-a' or '-u' option on the command line interface may not be safe.
PONG

$ redis-cli -p 6400 --no-auth-warning -a s3cret-lab-pass PING
PONG

$ REDISCLI_AUTH=s3cret-lab-pass redis-cli -p 6400 PING
PONG
```

`-a` works, and warns: a password on the command line shows in `ps` to every user of the machine, and lands in your shell history. `--no-auth-warning` only hides the warning. The `REDISCLI_AUTH` variable is safer, and `--askpass` safer still: it asks for the password at a prompt, so it's never typed into a command. In a script, read the password from a file only you can read, into `REDISCLI_AUTH`.

## The default user

Since Redis 6, every connection is logged in as a user, and a password belongs to a user. `requirepass` is the old way to set the password of the user called `default`, the one a client is logged in as when it doesn't name one:

```console runnable
$ REDISCLI_AUTH=s3cret-lab-pass redis-cli -p 6400 ACL WHOAMI
"default"

$ REDISCLI_AUTH=s3cret-lab-pass redis-cli -p 6400 ACL LIST
1) "user default on sanitize-payload #a0aff7f048c60559bf43bf92fb9837428aad8b9af0c716bbe7c3347372f0b068 ~* &* +@all"
```

The `default` user is `on`, may use every key (`~*`), every channel (`&*`) and every command (`+@all`), and has one password, stored as its SHA-256 hash after `#`. Before the password was set, it was `nopass`: any password, or none, logs it in. That's why a fresh server lets everyone do everything. The next lessons create other users, with fewer rights. `AUTH` with one argument logs in as `default`; with two, as the named user.

## Commands kept local

Some commands are too dangerous to offer the network even with a password. Three settings refuse them, or the configs they'd change, except from this machine:

```console runnable
$ REDISCLI_AUTH=s3cret-lab-pass redis-cli -p 6400 CONFIG GET enable-debug-command
1) "enable-debug-command"
2) "local"

$ REDISCLI_AUTH=s3cret-lab-pass redis-cli -p 6400 CONFIG GET enable-module-command
1) "enable-module-command"
2) "local"

$ REDISCLI_AUTH=s3cret-lab-pass redis-cli -p 6400 CONFIG GET enable-protected-configs
1) "enable-protected-configs"
2) "no"
```

- `enable-debug-command` decides who may run `DEBUG`, which can crash or freeze the server. The default is `no`; the lab's servers allow it from `local` connections, which some lessons need.
- `enable-module-command` does the same for `MODULE LOAD`, which runs any code a file on disk contains.
- `enable-protected-configs no` stops `CONFIG SET` from changing settings such as `dir` and `dbfilename`, which an attacker could point at a system file to overwrite it.

All three can only be set when the server starts.

## Renamed commands

Before ACLs, the way to keep clients from a command was `rename-command`, a startup setting that renames it, or disables it with an empty name:

```console runnable
$ rlab server 6402 --rename-command FLUSHALL "" --rename-command CONFIG cfg-9f2c
server 6402

$ redis-cli -p 6402 FLUSHALL
(error) ERR unknown command 'FLUSHALL'

$ redis-cli -p 6402 CONFIG GET maxmemory
(error) ERR unknown command 'CONFIG', with args beginning with: 'GET' 'maxmemory' 

$ redis-cli -p 6402 cfg-9f2c GET maxmemory
1) "maxmemory"
2) "0"

$ rlab stop
```

`FLUSHALL` no longer exists, and `CONFIG` only answers to its new name. Renaming hides a command from everyone, including tools that need it, and breaks replicas and AOF files that use the old name. `redis.conf` marks command renaming as deprecated, warns that renaming commands logged in the AOF or sent to replicas may cause problems, and says to use ACLs instead: they take a command away from some users and leave it to others, as the next lessons show.

```quiz
id: pw-bind
question: "A server's bind setting is 127.0.0.1 -::1. Who can connect?"
options:
  - "Every machine on the network"
  - text: "Only clients on the same machine"
    correct: true
  - "Only clients with a password"
  - "Nobody until protected mode is off"
explain: "Bind to the private address your clients use, never a public one."
```

```quiz
id: pw-protected
question: "When does protected mode refuse a client?"
options:
  - "Always, for clients without TLS"
  - text: "When the client comes from another machine, and the server has no password and no bind setting of its own"
    correct: true
  - "When the client runs a dangerous command"
  - "Never, once requirepass is set"
explain: "It's a safety net for servers exposed by accident, not a defence."
```

```quiz
id: pw-noauth
question: "requirepass is set. What does a new connection get for PING before AUTH?"
options:
  - "PONG"
  - text: "NOAUTH Authentication required."
    correct: true
  - "WRONGPASS"
  - "The connection is closed"
explain: "Only AUTH, and HELLO with its AUTH option, work before authenticating."
```

```quiz
id: pw-hello
question: "How does a RESP3 client authenticate in one round trip?"
options:
  - "HELLO 3, then AUTH"
  - text: "HELLO 3 AUTH <user> <password>"
    correct: true
  - "AUTH 3 <password>"
  - "It can't"
explain: "HELLO alone is refused before authentication."
```

```quiz
id: pw-cli
question: "Which way of giving redis-cli a password keeps it out of ps and shell history?"
options:
  - "-a"
  - "--no-auth-warning -a"
  - text: "--askpass, or the REDISCLI_AUTH variable set from a file"
    correct: true
  - "-p"
explain: "-a shows the password to every user of the machine."
```

```quiz
id: pw-default-user
question: "What does requirepass really set?"
options:
  - "A server-wide key"
  - text: "The password of the user called default"
    correct: true
  - "The TLS key"
  - "A password for replicas"
explain: "ACL LIST shows it as a SHA-256 hash after #."
```

```quiz
id: pw-protected-configs
question: "Why is enable-protected-configs no by default?"
options:
  - "To save memory"
  - text: "So CONFIG SET can't point dir or dbfilename at a system file to overwrite it"
    correct: true
  - "So replicas can't change settings"
  - "To hide passwords"
explain: "Like enable-debug-command and enable-module-command, it can only be set at startup."
```

```quiz
id: pw-rename
question: "Why prefer ACLs to rename-command?"
options:
  - "rename-command doesn't work any more"
  - text: "Renaming hides a command from everyone and can break replicas and AOF files; an ACL takes it away from some users only"
    correct: true
  - "ACLs are faster"
  - "rename-command needs TLS"
explain: "rename-command can only be set at startup."
```

```task
id: pw-require
title: Set a password
goal: |
  A server runs on 6400 with no password. Make it require the password `lab-Pa55` for every new connection, without restarting it.
setup: |
  rlab stop > /dev/null 2>&1
  rlab server 6400 > /dev/null
hints:
  - "`CONFIG SET requirepass`."
checks:
  - name: a new connection needs the password
    run: "redis-cli -p 6400 PING 2>&1 | grep -c NOAUTH"
    expect: "1"
  - name: the password works
    run: REDISCLI_AUTH=lab-Pa55 redis-cli -p 6400 PING
    expect: PONG
solution: |
  redis-cli -p 6400 CONFIG SET requirepass lab-Pa55
```

```task
id: pw-auth-read
title: Read with a password
goal: |
  A server on 6400 requires a password, which is in `~/lab/redis.pass`. Read the key `motd`, and write its value into `~/motd.txt`, without putting the password on the command line.
setup: |
  rlab stop > /dev/null 2>&1
  mkdir -p /home/learner/lab
  printf 'p4ss-from-file\n' > /home/learner/lab/redis.pass
  chmod 600 /home/learner/lab/redis.pass
  rlab server 6400 --requirepass p4ss-from-file > /dev/null
  REDISCLI_AUTH=p4ss-from-file redis-cli -p 6400 SET motd "keep calm" > /dev/null
  rm -f /home/learner/motd.txt
hints:
  - "`REDISCLI_AUTH=$(cat ~/lab/redis.pass) redis-cli -p 6400 GET motd`."
checks:
  - name: the file holds the value
    run: cat ~/motd.txt
    expect: keep calm
solution: |
  REDISCLI_AUTH=$(cat ~/lab/redis.pass) redis-cli -p 6400 GET motd > ~/motd.txt
```
