---
id: output-and-resp3
title: Output formats and RESP3
summary: "The same reply printed five ways: formatted for a terminal, raw for a pipe, CSV, JSON and quoted JSON. See when redis-cli switches between them by itself, read the type markers of the formatted output, and switch the connection to RESP3 to see maps, doubles and booleans arrive as types of their own."
minutes: 30
objectives:
  - Read the formatted output's type markers, such as `(integer)`, `(nil)`, `(error)` and nested numbering
  - Say when redis-cli prints raw output on its own, and force either form with `--raw` and `--no-raw`
  - Produce CSV and JSON output, and quoted JSON for binary values
  - Switch a session to RESP3 with `-3` and read the types it adds
  - Change the delimiters of raw output with `-d` and `-D`
sources:
  - title: "Redis CLI"
    url: https://redis.io/docs/latest/develop/tools/cli/
---

## Formatted for a terminal

When its output is a terminal, redis-cli formats each reply with its type:

```console runnable
$ redis-cli SET n 10
OK

$ redis-cli INCR n
(integer) 11

$ redis-cli GET n
"11"

$ redis-cli GET missing
(nil)

$ redis-cli HGET user:1 nosuchfield
(nil)

$ redis-cli LPUSH n x
(error) WRONGTYPE Operation against a key holding the wrong kind of value
```

- `OK` is a **simple string**, printed bare.
- `(integer) 11` is an **integer** reply.
- `"11"` in quotes is a **bulk string**: `GET` returns the stored bytes, even when they look like a number.
- `(nil)` is the **null** reply: no such key, no such field.
- `(error) WRONGTYPE ...` is an **error** reply.

Arrays are numbered, and a nested array is indented under its parent, as `HGETALL` and `COMMAND INFO` showed in the first module.

## Raw for a pipe

When its output goes into a pipe or a file, redis-cli prints **raw**: just the values, one per line, no numbers, no quotes, no type markers. That is why the earlier lessons' `| head` and `| grep` saw plain lines:

```console runnable
$ redis-cli HMGET user:2 name country
1) "Tara Okafor"
2) "DE"

$ redis-cli HMGET user:2 name country | cat
Tara Okafor
DE
```

`--raw` forces raw output even to a terminal, and `--no-raw` forces formatted output even into a pipe:

```console runnable
$ redis-cli --raw HMGET user:2 name country
Tara Okafor
DE

$ redis-cli --no-raw HMGET user:2 name country | cat
1) "Tara Okafor"
2) "DE"
```

In raw mode a null prints as an empty line and an integer as its digits, so a script cannot tell `(nil)` from an empty string. When the difference matters, read the formatted output or use JSON.

## CSV and JSON

```console runnable
$ redis-cli --csv HMGET user:2 name country plan
"Tara Okafor","DE","pro"

$ redis-cli --json HMGET user:2 name country nosuchfield
["Tara Okafor","DE",null]

$ redis-cli --json HGETALL user:2
{"name":"Tara Okafor","email":"tara.okafor2@example.com","country":"DE","plan":"pro","signup":"2025-01-23","visits":"144"}
```

`--csv` prints the elements comma-separated and quoted. `--json` prints JSON, and since it uses RESP3 by default, a hash comes back as a JSON **object**, and a null as `null`. That makes `--json` the best output for a script that parses replies with `jq`.

`--json` writes text as Unicode, escaping only control characters such as the byte 1 as `\u0001`. `--quoted-json` writes every byte outside printable ASCII as a `\x` escape, so the output is plain ASCII and survives any tool, and a byte sequence that is not valid UTF-8 comes through intact:

```console runnable
$ redis-cli SET bin "$(printf 'caf\303\251 \001')"
OK

$ redis-cli --json GET bin
"café \u0001"

$ redis-cli --quoted-json GET bin
"caf\\xc3\\xa9 \\x01"
```

## RESP3

RESP is the protocol clients and the server speak. RESP2, the old version, has five types; RESP3 (Redis 6 and later) adds maps, sets, doubles, booleans, nulls, big numbers and pushed messages. A client chooses with `HELLO 3`, and redis-cli does it with `-3`:

```console runnable
$ redis-cli HGETALL user:3
 1) "name"
 2) "Priya Diallo"
 3) "email"
 4) "priya.diallo3@example.com"
 5) "country"
 6) "VN"
 7) "plan"
 8) "free"
 9) "signup"
10) "2025-06-12"
11) "visits"
12) "42"

$ redis-cli -3 HGETALL user:3
1# "name" => "Priya Diallo"
2# "email" => "priya.diallo3@example.com"
3# "country" => "VN"
4# "plan" => "free"
5# "signup" => "2025-06-12"
6# "visits" => "42"

$ redis-cli ZSCORE leaderboard:global player:1
"87360"

$ redis-cli -3 ZSCORE leaderboard:global player:1
(double) 87360
```

In RESP2 a hash's fields and values come as one flat array, and a score comes as a string. In RESP3 the hash is a **map**, printed `1# "name" => "..."`, and the score is a **double**, printed `(double)`. The data is the same; the client no longer has to know which commands return pairs and which return numbers in strings. The protocol module looks at both byte by byte.

## Delimiters

In raw mode, `-d` sets what goes between the elements of one reply, and `-D` between replies:

```console runnable
$ redis-cli --raw -d , HMGET user:2 name country plan
Tara Okafor,DE,pro
```

```mistakes
- **Testing a script at the terminal and running it in a pipe.** The output changes from formatted to raw. Use `--raw` or `--json` in scripts so it is the same everywhere.
- **Reading an empty line in raw output as an empty string.** It may be a null. Use `--json` when the difference matters.
- **Expecting `GET` on a number to return an integer.** It returns a bulk string with the digits. `INCR` and friends return integers.
- **Parsing `HGETALL` in pairs by hand.** `--json` gives an object, and a RESP3 client gives a map.
```

## Practice

```quiz
id: out-raw-auto
question: Why does redis-cli GET k | cat print hello without quotes, when redis-cli GET k at the terminal prints "hello"?
options:
  - cat removes quotes
  - text: redis-cli prints raw output when its output is not a terminal
    correct: true
  - The server sends a different reply
  - The pipe changes the protocol
explain: Formatting is for terminals; --no-raw forces it into a pipe.
```

```quiz
id: out-resp3-map
question: With -3, what kind of reply does HGETALL return?
options:
  - A flat array of fields and values
  - text: A map of fields to values
    correct: true
  - A JSON string
  - A set
explain: RESP3 adds maps, so field-value replies arrive as pairs a client can read without guessing.
```

```task
id: out-json
title: A hash as JSON
goal: |
  Write `user:5`'s fields as a JSON object to `~/lab/user5.json`, as `redis-cli --json` prints it.
setup: mkdir -p /home/learner/lab
hints:
  - '`redis-cli --json HGETALL user:5 > ~/lab/user5.json`'
checks:
  - name: user5.json is an object with user:5's email
    run: python3 -c "import json; d=json.load(open('/home/learner/lab/user5.json')); print(d['email'] == '$(redis-cli --raw HGET user:5 email)')"
    expect: "True"
solution: |
  redis-cli --json HGETALL user:5 > ~/lab/user5.json
```

```task
id: out-csv
title: A CSV line
goal: |
  Write the `name`, `country` and `plan` fields of `user:7`, in that order, as one CSV line, to `~/lab/user7.csv`, exactly as `redis-cli --csv` prints them.
setup: mkdir -p /home/learner/lab
hints:
  - '`HMGET` reads several fields in one call.'
checks:
  - name: user7.csv is the CSV line
    run: test "$(cat /home/learner/lab/user7.csv)" = "$(redis-cli --csv HMGET user:7 name country plan)" && grep -c , /home/learner/lab/user7.csv
    expect: "1"
solution: |
  redis-cli --csv HMGET user:7 name country plan > ~/lab/user7.csv
```
