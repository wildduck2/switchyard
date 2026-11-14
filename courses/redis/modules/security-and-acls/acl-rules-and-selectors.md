---
id: acl-rules-and-selectors
title: ACL rules and selectors
summary: "Write ACL rules that give a user exactly what it needs. Allow commands by name, by subcommand and by category, list the categories with ACL CAT, limit keys by pattern and separately for reads and writes, limit pub/sub channels, and combine sets of rights with selectors. Test a user's rights with ACL DRYRUN before you hand it out, and make strong passwords with ACL GENPASS."
minutes: 45
objectives:
  - Allow and deny commands by name, subcommand and category, and read the categories with ACL CAT
  - Limit keys with ~, %R~ and %W~, and channels with &
  - Give a user a second, separate set of rights with a selector
  - Check a user's rights with ACL DRYRUN, and generate passwords with ACL GENPASS
sources:
  - title: "ACL rules"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/security/acl/
  - title: "ACL CAT"
    url: https://redis.io/docs/latest/commands/acl-cat/
  - title: "ACL DRYRUN"
    url: https://redis.io/docs/latest/commands/acl-dryrun/
  - title: "ACL GENPASS"
    url: https://redis.io/docs/latest/commands/acl-genpass/
---

## ACL DRYRUN

`ACL DRYRUN user command args...`, from Redis 7.0, says whether a user may run a command, without running it. It's the way to test rules without logging in as each user. Start a server:

```console runnable
$ rlab stop

$ rlab server 6400
server 6400

$ redis-cli -p 6400 ACL SETUSER reader on nopass '~*' +get
OK

$ redis-cli -p 6400 ACL DRYRUN reader GET k
OK

$ redis-cli -p 6400 ACL DRYRUN reader SET k v
"User reader has no permissions to run the 'set' command"
```

`OK` means allowed. Otherwise it says why not. `nopass` here keeps the lesson short; real users get passwords.

## Commands and categories

Commands are grouped in **categories**. `ACL CAT` lists them, and `ACL CAT <category>` the commands in one:

```console runnable
$ redis-cli -p 6400 ACL CAT | paste -sd ' '
keyspace read write set sortedset list hash string array bitmap hyperloglog geo stream pubsub admin fast slow blocking dangerous connection transaction scripting bloom cuckoo cms topk tdigest search json timeseries

$ redis-cli -p 6400 ACL CAT dangerous | wc -l
93

$ redis-cli -p 6400 ACL CAT dangerous | sort | head -12 | paste -sd ' '
FT.DROP FT.DROPINDEX FT.TAGVALS FT._DROPINDEXIFX _FT.DEBUG acl|deluser acl|dryrun acl|getuser acl|list acl|load acl|log acl|save
```

Modules add their own, such as `bloom`, `search` and `json`, and `dangerous` includes some of theirs, such as `FT.DROPINDEX`. Some categories are by data type, such as `string`, `hash` and `stream`, others by effect: `read`, `write`, `admin`, `dangerous`, `slow`, `fast`, `blocking`, `pubsub`, `scripting`. A command is in several. `+@<category>` allows every command in a category, and `-@<category>` takes them away again. Rules apply left to right, so order matters:

```console runnable
$ redis-cli -p 6400 ACL SETUSER analyst on nopass '~*' +@read -@dangerous
OK

$ redis-cli -p 6400 ACL DRYRUN analyst GET k
OK

$ redis-cli -p 6400 ACL DRYRUN analyst HGETALL h
OK

$ redis-cli -p 6400 ACL DRYRUN analyst KEYS '*'
"User analyst has no permissions to run the 'keys' command"

$ redis-cli -p 6400 ACL DRYRUN analyst SET k v
"User analyst has no permissions to run the 'set' command"
```

`KEYS` reads, but it's also dangerous, since on a big keyspace it blocks the server. `-@dangerous` after `+@read` took it away. `+@all` with a few commands removed is the usual shape of an admin user that still can't `FLUSHALL`; a category that allows everything also allows commands added to Redis later, so prefer the narrowest set an application needs.

A command with subcommands can be allowed one subcommand at a time, with `|`:

```console runnable
$ redis-cli -p 6400 ACL SETUSER ops on nopass '~*' '+config|get' '+client|list'
OK

$ redis-cli -p 6400 ACL DRYRUN ops CONFIG GET maxmemory
OK

$ redis-cli -p 6400 ACL DRYRUN ops CONFIG SET maxmemory 1mb
"User ops has no permissions to run the 'config|set' command"
```

## Keys

`~pattern` allows keys that match, for reading and writing. Since Redis 7.0, `%R~pattern` allows them for reading only, and `%W~pattern` for writing only. `allkeys` is the same as `~*`, and `resetkeys` clears every key pattern:

```console runnable
$ redis-cli -p 6400 ACL SETUSER etl on nopass '%R~src:*' '%W~dst:*' '~tmp:*' +@all
OK

$ redis-cli -p 6400 ACL DRYRUN etl GET src:1
OK

$ redis-cli -p 6400 ACL DRYRUN etl SET src:1 x
"User etl has no permissions to access the 'src:1' key"

$ redis-cli -p 6400 ACL DRYRUN etl SET dst:1 x
OK

$ redis-cli -p 6400 ACL DRYRUN etl COPY src:1 dst:1
OK

$ redis-cli -p 6400 ACL DRYRUN etl COPY dst:1 src:2
"User etl has no permissions to access the 'dst:1' key"

$ redis-cli -p 6400 ACL DRYRUN etl GET other:1
"User etl has no permissions to access the 'other:1' key"
```

`COPY` reads its first key and writes its second, and each is checked for what it does: `src:1` to `dst:1` passes, the other way round doesn't. Redis knows, for each command, which arguments are keys and whether each is read or written, from the command's key specs: `COMMAND GETKEYS` shows them. A key pattern limits keys, not commands: `etl` has `+@all`, but every command on a key outside its patterns is refused.

## Channels

`&pattern` allows pub/sub channels that match, `allchannels` is `&*`, and `resetchannels` clears them. New users have no channels, since `acl-pubsub-default` is `resetchannels` since Redis 7.0:

```console runnable
$ redis-cli -p 6400 CONFIG GET acl-pubsub-default
1) "acl-pubsub-default"
2) "resetchannels"

$ redis-cli -p 6400 ACL SETUSER notifier on nopass '&alerts:*' +publish +subscribe
OK

$ redis-cli -p 6400 ACL DRYRUN notifier PUBLISH alerts:disk full
OK

$ redis-cli -p 6400 ACL DRYRUN notifier PUBLISH chat hello
"User notifier has no permissions to access the 'chat' channel"
```

## Selectors

A user's rules make one set of rights: these commands on those keys. Sometimes an application needs two that mustn't mix: it may read its own keys, and also append to a shared log stream, but not read the log. A **selector**, from Redis 7.0, is a second set of rules in parentheses, and a command is allowed if the root rules or any one selector allow it:

```console runnable
$ redis-cli -p 6400 ACL SETUSER shop on nopass '~shop:*' +@read +@write '(~audit:* +xadd)'
OK

$ redis-cli -p 6400 ACL DRYRUN shop SET shop:cart:1 x
OK

$ redis-cli -p 6400 ACL DRYRUN shop XADD audit:log '*' event buy
OK

$ redis-cli -p 6400 ACL DRYRUN shop XRANGE audit:log - +
"User shop has no permissions to access the 'audit:log' key"

$ redis-cli -p 6400 ACL DRYRUN shop XADD shop:events '*' event buy
OK

$ redis-cli -p 6400 ACL GETUSER shop | sed -n '/^selectors$/,$p'
selectors
commands
-@all +xadd
keys
~audit:*
channels
```

Without the selector, giving `shop` the `audit:*` keys would also have let it read them and write to them with any command. `XADD` on `shop:events` passes through the root rules, which allow `@write` on `shop:*`. `clearselectors` removes every selector.

## Strong passwords

`ACL GENPASS` returns random bytes from the system's random source, as hex: 256 bits by default, or the number of bits asked for:

```console runnable
$ redis-cli -p 6400 ACL GENPASS | wc -c
65

$ redis-cli -p 6400 ACL GENPASS 64 | wc -c
17

$ rlab stop
```

64 hex characters plus the newline, then 16. A password from `GENPASS` is long enough that guessing it is hopeless, even though Redis answers thousands of `AUTH` attempts a second.

```quiz
id: ar-dryrun
question: "What does ACL DRYRUN app SET k v do?"
options:
  - "Runs SET as app"
  - text: "Says whether app may run that command, without running it"
    correct: true
  - "Logs in as app"
  - "Adds SET to app's rules"
explain: "It answers OK, or the reason it would be refused."
```

```quiz
id: ar-order
question: "A user has +@read -@dangerous. Why is KEYS refused?"
options:
  - "KEYS isn't a read command"
  - text: "KEYS is in both categories, and -@dangerous, applied after +@read, takes it away"
    correct: true
  - "Categories can't be combined"
  - "KEYS needs a key pattern"
explain: "Rules apply left to right."
```

```quiz
id: ar-subcommand
question: "How do you allow CONFIG GET but not CONFIG SET?"
options:
  - "+config -set"
  - text: "+config|get"
    correct: true
  - "+@config"
  - "It's impossible"
explain: "A subcommand is named after the command, with |."
```

```quiz
id: ar-read-write-keys
question: "A user has %R~src:* and %W~dst:*. Which COPY is allowed?"
options:
  - text: "COPY src:1 dst:1"
    correct: true
  - "COPY dst:1 src:1"
  - "Both"
  - "Neither"
explain: "COPY reads its first key and writes its second, and each is checked for what it does."
```

```quiz
id: ar-channels
question: "On Redis 7 and later, which channels may a new user use?"
options:
  - "Every channel"
  - text: "None, until & rules allow some: acl-pubsub-default is resetchannels"
    correct: true
  - "Only channels named after its keys"
  - "Only sharded channels"
explain: "allchannels is &*."
```

```quiz
id: ar-selector
question: "A user has ~shop:* +@read +@write and a selector (~audit:* +xadd). What may it do with audit:log?"
options:
  - "Read and write it"
  - text: "Only XADD to it"
    correct: true
  - "Nothing"
  - "Read it only"
explain: "A command is allowed if the root rules or one selector allow it, and each selector only allows its own commands on its own keys."
```

```quiz
id: ar-genpass
question: "What does ACL GENPASS return by default?"
options:
  - "A word list password"
  - text: "256 random bits, as 64 hex characters"
    correct: true
  - "The user's current password"
  - "A SHA-256 of the user name"
explain: "ACL GENPASS 64 returns 64 bits, 16 hex characters."
```

```task
id: ar-etl
title: Read here, write there
goal: |
  A server runs on 6400. Create a user `etl`, with no password needed, that may run every command, but may only read keys starting with `raw:` and only write keys starting with `clean:`.
setup: |
  rlab stop > /dev/null 2>&1
  rlab server 6400 > /dev/null
hints:
  - "`%R~` and `%W~` limit keys to reading or to writing."
checks:
  - name: the rights match
    run: "for c in 'GET raw:1' 'SET raw:1 x' 'SET clean:1 x' 'GET clean:1' 'COPY raw:1 clean:2'; do redis-cli -p 6400 ACL DRYRUN etl $c | cut -c 1-40; done"
    expect: |
      OK
      User etl has no permissions to access th
      OK
      User etl has no permissions to access th
      OK
solution: |
  redis-cli -p 6400 ACL SETUSER etl on nopass '%R~raw:*' '%W~clean:*' +@all
```

```task
id: ar-audit
title: Append to the audit log
goal: |
  A server runs on 6400, and the user `shop` may read and write its `shop:*` keys. Let `shop` also add entries to the stream `audit:log` with `XADD`, without letting it read that stream or touch it with any other command.
setup: |
  rlab stop > /dev/null 2>&1
  rlab server 6400 > /dev/null
  redis-cli -p 6400 ACL SETUSER shop on nopass '~shop:*' +@read +@write > /dev/null
hints:
  - "A selector: `'(~audit:* +xadd)'`."
checks:
  - name: shop can add to the log but not read it
    run: "set -f; for c in 'XADD audit:log * e 1' 'XRANGE audit:log - +' 'DEL audit:log' 'SET shop:1 x'; do redis-cli -p 6400 ACL DRYRUN shop $c | cut -c 1-2; done | paste -sd ' '"
    expect: OK Us Us OK
solution: |
  redis-cli -p 6400 ACL SETUSER shop '(~audit:* +xadd)'
```
