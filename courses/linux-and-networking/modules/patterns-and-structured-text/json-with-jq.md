---
id: json-with-jq
title: JSON with jq
summary: "Read JSON, the format of most APIs, configuration and the -j output of ip, with jq. Pretty-print and compact it, pick values by path, follow a pipe of filters, keep what select says, and sort, count, group and add with map, sort_by, group_by and add. Build new objects and change old ones, give defaults with //, pass shell values in with --arg and --argjson, turn JSON into lines for sort and awk with -r, @tsv and @csv, read one object per line and whole files with -s, use the exit status of -e, and read jq's errors."
minutes: 50
objectives:
  - Pretty-print and compact JSON with `jq`, pick values with `.key`, `.[n]` and `.[]`, and print strings raw with `-r`
  - Chain filters with `|`, keep values with `select`, and use `map`, `length`, `keys`, `sort_by`, `group_by`, `unique`, `add` and `reduce`
  - Build objects and arrays, change values with `=`, `|=` and `del`, and give defaults with `//`
  - Turn JSON into lines with `-r`, string interpolation, `@tsv`, `@csv` and `join`, and read lines and streams with `-R`, `-s` and `-n`
  - Pass values in with `--arg` and `--argjson`, and use `jq -e` and jq's exit statuses in a script
sources:
  - title: "jq 1.8 Manual"
    url: https://jqlang.org/manual/v1.8/
  - title: "jq(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/jq.1.html
  - title: "RFC 8259: The JavaScript Object Notation (JSON) Data Interchange Format"
    url: https://www.rfc-editor.org/rfc/rfc8259
  - title: "JSON Lines"
    url: https://jsonlines.org/
resources:
  - title: "jq Tutorial"
    url: https://jqlang.org/tutorial/
    kind: guide
    note: "The jq project's own walk through real JSON from the GitHub API: one filter at a time, from the whole document down to an array of new objects."
  - title: "jq playground"
    url: https://play.jqlang.org/
    kind: tool
    note: "Paste JSON and a filter and see the result as you type, with the options as checkboxes: a quick way to try a filter before it goes into a script."
---

## JSON in brief

**JSON** is text that holds data: **objects**, which are keys and values between braces, **arrays**, which are lists between square brackets, **strings** in double quotes, **numbers**, **`true`**, **`false`** and **`null`**. Values nest, spaces and newlines between them do not matter, and most web APIs, many configuration files and a growing number of Linux commands write it. `grep`, `sed` and `awk` see it as lines, which it is not, so it has a tool of its own, **`jq`**:

```console runnable
$ mkdir -p ~/lab/patterns-and-structured-text/json-with-jq

$ cd ~/lab/patterns-and-structured-text/json-with-jq

$ cat > servers.json << 'EOF'
> {
>   "region": "eu-west",
>   "updated": "2026-10-28T09:00:00Z",
>   "servers": [
>     { "name": "web1", "ip": "10.0.0.11", "role": "web", "cpus": 2, "tags": ["prod", "nginx"], "up": true },
>     { "name": "web2", "ip": "10.0.0.12", "role": "web", "cpus": 4, "tags": ["prod"], "up": false },
>     { "name": "db1", "ip": "10.0.0.21", "role": "db", "cpus": 8, "tags": ["prod", "postgres"], "up": true },
>     { "name": "cache1", "ip": "10.0.0.31", "role": "cache", "cpus": 2, "tags": [], "up": true }
>   ]
> }
> EOF

$ jq . servers.json | head -n 12
{
  "region": "eu-west",
  "updated": "2026-10-28T09:00:00Z",
  "servers": [
    {
      "name": "web1",
      "ip": "10.0.0.11",
      "role": "web",
      "cpus": 2,
      "tags": [
        "prod",
        "nginx"
```

The file is one object with three keys. `servers` holds an array of four objects, one per server, and each has strings, a number, an array of tags and a `true` or `false`. `jq` takes a **filter** and the files to run it on. The filter **`.`** gives back its input unchanged, and `jq` prints JSON laid out with two spaces for each level, in colour when it writes to a terminal, so **`jq .`** is the way to read a compact file or the reply of an API. It also checks the text, and stops at the first mistake:

```console runnable
$ echo '{"a":1,}' | jq .
jq: parse error: Expected another key-value pair at line 1, column 8

$ echo $?
5

$ jq -c '.servers[0]' servers.json
{"name":"web1","ip":"10.0.0.11","role":"web","cpus":2,"tags":["prod","nginx"],"up":true}
```

JSON allows no comma after the last pair, and jq said where it found one, with status 5. **`-c`**, compact, prints each result on one line, which is what to send to another program or a log.

## Picking values by path

A filter that starts with a dot picks a value. **`.key`** is the value of a key, **`.[n]`** an element of an array, counted from 0, and they join into a path:

```console runnable
$ jq .region servers.json
"eu-west"

$ jq -r .region servers.json
eu-west

$ jq '.servers[0].name' servers.json
"web1"

$ jq '.servers[-1].name' servers.json
"cache1"

$ jq '.servers | length' servers.json
4
```

`jq` prints a string as JSON, in double quotes. **`-r`**, raw, prints a string as its text, and it is what you want for a value another command will read. A negative index counts from the end, so `[-1]` is the last server. **`.[]`** gives every element of an array, each one a separate result, and a path can go on after it:

```console runnable
$ jq '.servers[].name' servers.json
"web1"
"web2"
"db1"
"cache1"

$ jq -r '.servers[].name' servers.json
web1
web2
db1
cache1
```

A key that is not there gives **`null`**, not an error, which makes a misspelt key easy to miss. Going into a value of the wrong kind is an error, and a **`?`** after a step turns that error into no result:

```console runnable
$ jq '.servers[0].nosuch' servers.json
null

$ jq '.region.name' servers.json
jq: error (at servers.json:10): Cannot index string with string "name"

$ jq '.servers.name' servers.json
jq: error (at servers.json:10): Cannot index array with string "name"

$ jq '.region.name?' servers.json

$ jq -c '.servers[0] | keys' servers.json
["cpus","ip","name","role","tags","up"]

$ jq '.servers[0] | has("ip"), has("mac")' servers.json
true
false
```

`.region` is a string, and a string has no keys. `.servers` is an array, so it needs `[]` or a number before `.name`. The `at servers.json:10` is where the input ended, line 10 of the file, not where the mistake in the filter is. **`keys`** lists an object's keys in sorted order and **`has`** asks for one.

## Pipes and select

**`|`** in a filter passes each result of the left side to the right side, as the shell's pipe passes lines. **`select(condition)`** passes its input on when the condition is true and drops it when it is not:

```console runnable
$ jq -r '.servers[] | select(.up) | .name' servers.json
web1
db1
cache1

$ jq -r '.servers[] | select(.cpus >= 4) | .name' servers.json
web2
db1

$ jq -r '.servers[] | select(.role == "web" and .up) | .name' servers.json
web1

$ jq -r '.servers[] | select(.up | not) | .name' servers.json
web2

$ jq -r '.servers[] | select(.up == "true") | .name' servers.json
```

`.servers[]` gives four objects, `select(.up)` passes the three that are up, and `.name` takes each one's name. **`and`**, **`or`** and **`not`** combine conditions, and `not` is a filter, so it goes after a `|`. The last program printed nothing: `.up` is the value `true`, not the string `"true"`, and the two are not equal. In `jq` only **`false` and `null` are false**, and everything else, 0 and the empty string included, is true.

Strings and arrays have tests of their own:

```console runnable
$ jq -r '.servers[] | select(.name | test("^web")) | .ip' servers.json
10.0.0.11
10.0.0.12

$ jq -r '.servers[] | select(.tags | index("prod")) | .name' servers.json
web1
web2
db1

$ jq -r '.servers[] | select(.tags == []) | .name' servers.json
cache1
```

**`test(re)`** matches a regular expression, in a Perl-like syntax close to what `grep -P` reads, with `\d` and the rest, and **`startswith`** and **`endswith`** test the ends. On an array, **`index(x)`** gives the position of an element equal to `x`, or `null` when there is none, so as a condition it means "has a tag `prod`". The position of `prod` is 0 for web1, and 0 is true.

| Filter | Gives |
|---|---|
| `==`, `!=`, `<`, `<=`, `>`, `>=` | a comparison, `true` or `false` |
| `and`, `or`, `not` | both; either; the opposite |
| `select(c)` | its input if `c` is true, else nothing |
| `test(re)`, `startswith(s)`, `endswith(s)` | the string matches; starts with; ends with |
| `index(x)` on an array | where `x` is in it, or `null` |
| `length`, `keys`, `has(k)`, `type` | size; keys, sorted; has the key; `"string"`, `"number"` and so on |

## Arrays: map, sort and add

A filter in square brackets collects all its results into one array, and **`map(f)`** runs `f` on each element of an array and collects the results, the same thing written shorter:

```console runnable
$ jq -c '[.servers[] | .cpus]' servers.json
[2,4,8,2]

$ jq -c '.servers | map(.cpus)' servers.json
[2,4,8,2]

$ jq '.servers | map(.cpus) | add' servers.json
16

$ jq '.servers | map(.cpus) | add / length' servers.json
4

$ jq -r '.servers | max_by(.cpus) | .name' servers.json
db1

$ jq -r '.servers | sort_by(-.cpus) | .[].name' servers.json
db1
web2
web1
cache1
```

**`add`** adds the elements, numbers into a sum and strings or arrays into one, so `add / length` is the average. **`max_by`** and **`min_by`** give the element with the most or the least of something, and **`sort_by`** sorts by it; `-.cpus` sorts from the largest, and two servers with the same count keep their order. **`unique`** sorts and drops repeats, and **`group_by`** sorts and gathers the elements with the same value into arrays of their own:

```console runnable
$ jq -c '.servers | map(.role) | unique' servers.json
["cache","db","web"]

$ jq -c '.servers | group_by(.role) | map({role: .[0].role, count: length})' servers.json
[{"role":"cache","count":1},{"role":"db","count":1},{"role":"web","count":2}]

$ jq -c '[.servers[].tags[]] | unique' servers.json
["nginx","postgres","prod"]
```

`group_by(.role)` made three arrays, one per role, and `map` turned each into a small object: the role of its first element and how many there are. The last one gathered every tag of every server into one array before `unique`.

## Building and changing JSON

Braces build an object. **`{name, ip}`** is short for `{name: .name, ip: .ip}`, and a value can be any filter, in parentheses when it has an operator in it. **`//`** gives a default: `a // b` is `a` unless `a` is `false`, `null` or nothing, and then it is `b`:

```console runnable
$ jq -c '.servers[] | {name, ip}' servers.json
{"name":"web1","ip":"10.0.0.11"}
{"name":"web2","ip":"10.0.0.12"}
{"name":"db1","ip":"10.0.0.21"}
{"name":"cache1","ip":"10.0.0.31"}

$ jq -c '.servers[] | {host: .name, big: (.cpus > 2), first_tag: (.tags[0] // "none")}' servers.json
{"host":"web1","big":false,"first_tag":"prod"}
{"host":"web2","big":true,"first_tag":"prod"}
{"host":"db1","big":true,"first_tag":"prod"}
{"host":"cache1","big":false,"first_tag":"none"}
```

`cache1` has no tags, so `.tags[0]` was `null` and the default took its place. Inside a string, **`\(filter)`** puts the filter's result into the text, which is the easiest way to make a line:

```console runnable
$ jq -r '.servers[] | "\(.ip) \(.name)"' servers.json
10.0.0.11 web1
10.0.0.12 web2
10.0.0.21 db1
10.0.0.31 cache1

$ jq -r '.servers[] | "\(.name) has \(.cpus) CPUs and \(.tags | length) tags"' servers.json
web1 has 2 CPUs and 2 tags
web2 has 4 CPUs and 1 tags
db1 has 8 CPUs and 2 tags
cache1 has 2 CPUs and 0 tags
```

To change a document, **`=`** sets a value, **`|=`** runs a filter on the value that is there, **`+=`** adds to it, and **`del`** removes keys. Each gives back the whole document, changed, and leaves the file as it was:

```console runnable
$ jq '.region = "eu-north" | .region' servers.json
"eu-north"

$ jq -c '.servers[0] | .cpus += 2 | {name, cpus}' servers.json
{"name":"web1","cpus":4}

$ jq -c '.servers |= map(select(.up)) | .servers | map(.name)' servers.json
["web1","db1","cache1"]

$ jq -c '.servers[0] | del(.tags, .up)' servers.json
{"name":"web1","ip":"10.0.0.11","role":"web","cpus":2}
```

`jq` has no `-i` as `sed` does. To change a file, write to a new one and move it over the old: `jq '...' f.json > f.new && mv f.new f.json`. Redirecting into the file you are reading empties it before `jq` reads it, as the streams lesson showed.

Two more ways to build. **`to_entries`** turns an object into an array of `{key, value}` pairs, which `map` and `select` can work on, and **`reduce`** goes through a list of values and builds one result, here the CPUs of each role:

```console runnable
$ jq -r '.servers[0] | to_entries[] | "\(.key)=\(.value)"' servers.json
name=web1
ip=10.0.0.11
role=web
cpus=2
tags=["prod","nginx"]
up=true

$ jq -c 'reduce .servers[] as $s ({}; .[$s.role] += $s.cpus)' servers.json
{"web":6,"db":8,"cache":2}
```

`reduce .servers[] as $s ({}; ...)` starts from the empty object `{}` and, for each server in turn, called `$s`, runs the filter after the `;` on the result so far. `.[$s.role] += $s.cpus` adds the server's CPUs to the key named after its role, which starts as `null`, and `null` plus a number is the number.

## Lines for other tools

`jq` is often the first step of a pipeline whose next steps are `sort`, `awk` or a shell loop, and they want lines of text. **`@tsv`** turns an array into one line with tabs between its values, **`@csv`** into CSV, with strings in quotes, and **`join(s)`** into a string with `s` between the elements:

```console runnable
$ jq -r '.servers[] | [.name, .ip, .cpus] | @tsv' servers.json | cat -A
web1^I10.0.0.11^I2$
web2^I10.0.0.12^I4$
db1^I10.0.0.21^I8$
cache1^I10.0.0.31^I2$

$ jq -r '.servers[] | [.name, .ip, .cpus] | @csv' servers.json
"web1","10.0.0.11",2
"web2","10.0.0.12",4
"db1","10.0.0.21",8
"cache1","10.0.0.31",2

$ jq -r '.servers[] | [.name, .cpus] | @tsv' servers.json | sort -k 2 -n -r | head -n 2
db1	8
web2	4

$ jq -r '.servers[] | [.name, .ip, .role] | @tsv' servers.json | column -t
web1    10.0.0.11  web
web2    10.0.0.12  web
db1     10.0.0.21  db
cache1  10.0.0.31  cache

$ jq -r '.servers | map(.name) | join(" ")' servers.json
web1 web2 db1 cache1
```

`cat -A` shows the tabs as `^I`. Tabs are the safe separator for `sort -t`, `cut` and `awk -F '\t'`, because a value with a space in it stays one field. Both formats need `-r`, or the line comes out as one JSON string in quotes.

Many programs write **JSON Lines**: one object on each line, a log entry or an event at a time. `jq` reads any number of JSON values one after another and runs the filter on each:

```console runnable
$ printf '{"time":"09:00:01","level":"info","msg":"started"}\n{"time":"09:01:12","level":"error","msg":"refused","port":5432}\n{"time":"09:01:13","level":"info","msg":"retry"}\n{"time":"09:01:14","level":"error","msg":"gave up","port":5432}\n{"time":"09:02:00","level":"warn","msg":"slow"}\n' > events.log

$ jq -r 'select(.level == "error") | "\(.time) \(.msg)"' events.log
09:01:12 refused
09:01:14 gave up

$ jq -r '.level' events.log | sort | uniq -c
      2 error
      2 info
      1 warn

$ jq -s -c 'group_by(.level) | map({level: .[0].level, n: length})' events.log
[{"level":"error","n":2},{"level":"info","n":2},{"level":"warn","n":1}]

$ jq -r '.port // empty' events.log
5432
5432
```

**`-s`**, slurp, reads every value into one array first, for filters such as `group_by` that need all of them at once. **`empty`** is a filter that gives no result, so `.port // empty` prints the port where there is one and nothing, rather than `null`, where there is not. Text that is not JSON can come in too: **`-R`** reads each line as a string, and **`-n`** starts with no input, which **`inputs`** then reads:

```console runnable
$ printf 'web1\ndb1\n' | jq -R -n -c '[inputs]'
["web1","db1"]

$ printf 'name=web1\nport=80\n' | jq -R -n -c '[inputs | split("=") | {(.[0]): .[1]}] | add'
{"name":"web1","port":"80"}
```

A key in parentheses, `{(.[0]): .[1]}`, is computed, and `add` merges the small objects into one.

Linux commands are starting to speak JSON themselves. `ip` from iproute2 takes **`-j`**, and its JSON keeps the fields apart in a way its text does not:

```console runnable
$ ip -j addr show lo | jq -r '.[0].addr_info[] | "\(.family) \(.local)/\(.prefixlen)"'
inet 127.0.0.1/8
inet6 ::1/128

$ ip -j link show lo | jq -r '.[0] | .ifname, .mtu'
lo
65536
```

`lsblk -J` and `findmnt -J` do the same, and `journalctl -o json` writes the system log as JSON Lines.

## Values from the shell: --arg and --argjson

As with `awk`, a value goes in beside the filter, not inside it. **`--arg name value`** makes `$name` a string, and **`--argjson name value`** reads the value as JSON, so a number stays a number:

```console runnable
$ jq --arg role db -r '.servers[] | select(.role == $role) | .name' servers.json
db1

$ jq --argjson n 4 -r '.servers[] | select(.cpus >= $n) | .name' servers.json
web2
db1

$ jq --arg n 4 -r '.servers[] | select(.cpus >= $n) | .name' servers.json

$ jq -n -c --arg name web9 --argjson cpus 16 '{$name, $cpus, up: true}'
{"name":"web9","cpus":16,"up":true}
```

With `--arg`, `$n` was the string `"4"`, and `jq` sorts every number before every string, so no `cpus` was at least `"4"` and nothing printed, with no error. The last command built JSON from nothing with `-n`, the safe way to make it in a script: `jq` quotes and escapes the values, which `echo` and `printf` would not. **`$ENV.NAME`** reads an environment variable.

## Exit status and errors

By default `jq` exits 0 whatever its filter gave. **`-e`** makes the last result decide, which is what an `if` in a script needs:

```console runnable
$ jq -e '.servers[] | select(.name == "db1") | .up' servers.json
true

$ jq -e '.servers[1].up' servers.json
false

$ echo $?
1

$ jq -e '.servers[] | select(.name == "web9")' servers.json

$ echo $?
4
```

| Status | Means |
|---|---|
| 0 | it worked, and with `-e` the last result was neither `false` nor `null` |
| 1 | with `-e`, the last result was `false` or `null` |
| 2 | a file could not be read, or the options were wrong |
| 3 | the filter has a syntax error |
| 4 | with `-e`, there was no result at all |
| 5 | the input is not valid JSON, or the filter failed on it |

The errors say which kind of value a filter got:

```console runnable
$ echo '{"a": "x"}' | jq '.a + 1'
jq: error (at <stdin>:1): string ("x") and number (1) cannot be added

$ echo '{"a":1}' | jq '.a[]'
jq: error (at <stdin>:1): Cannot iterate over number (1)

$ echo '{"a":1}' | jq '.a +'
jq: error: syntax error, unexpected end of file at <top-level>, line 1, column 4:
    .a +
       ^
jq: 1 compile error

$ echo '12345678901234567890' | jq '. + 0'
12345678901234567000
```

The last one is not an error, which makes it worse. `jq` keeps a number it only passes through as it was written, but any arithmetic turns it into a double, which holds about 16 digits, so a long ID changes. Do no arithmetic on IDs, and where you write the JSON yourself, write them as strings.

## The commands

| Command | Does |
|---|---|
| `jq . file`, `-c` | pretty-print; one result per line |
| `-r`, `-j` | strings without quotes; and no newline after each result |
| `.key`, `.[n]`, `.[]`, `.a.b?` | a key; an element; every element; no error if it cannot be done |
| `\|`, `select(c)`, `empty` | pass each result on; keep it if `c` is true; no result |
| `[f]`, `map(f)`, `add`, `length` | collect into an array; run on each element; sum or join; size |
| `sort_by(f)`, `group_by(f)`, `unique`, `max_by(f)` | sort; gather equal ones; drop repeats; the largest |
| `{name, ip}`, `{k: f}`, `{(f): v}` | build an object; with a filter as a value; with a computed key |
| `"\(f)"`, `@tsv`, `@csv`, `join(s)` | a string with a value in it; a line of tabs; of CSV; joined |
| `=`, `\|=`, `+=`, `del(.k)` | set; update; add to; remove |
| `a // b`, `to_entries`, `reduce` | a default; keys and values as pairs; build one result |
| `--arg n v`, `--argjson n v`, `$ENV.NAME` | a string; a JSON value; an environment variable |
| `-s`, `-n`, `-R`, `inputs` | read everything into one array; no input; lines as strings; read the inputs |
| `-e`, `-S` | exit status from the last result; sort the keys |
| `ip -j` | iproute2 output as JSON |

```quiz
id: jq-raw
question: "jq '.servers[].name' f.json  prints \"web1\" with quotes. Which option prints web1 alone?"
options:
  - "-c"
  - "-s"
  - text: "-r"
    correct: true
  - "-n"
explanation: "-r prints strings as raw text. -c compacts, -s slurps all inputs into an array and -n reads no input."
```

```quiz
id: jq-true-string
question: "Why does  jq '.[] | select(.up == \"true\")'  print nothing when every object has \"up\": true?"
options:
  - "select needs -r"
  - text: "true is a boolean and \"true\" is a string, and they are not equal"
    correct: true
  - ".up must be written .\"up\""
  - "== compares only numbers"
explanation: "JSON's true is not the string \"true\". select(.up) keeps the objects where .up is true."
```

```quiz
id: jq-arg-number
question: "jq --arg n 4 '.[] | select(.cpus >= $n)'  keeps no objects. What fixes it?"
options:
  - "Quote the 4"
  - text: "--argjson n 4, so $n is the number 4"
    correct: true
  - "Use -e"
  - "Write $n as .n"
explanation: "--arg always makes a string, and jq sorts every number before every string. --argjson parses the value as JSON."
```

```quiz
id: jq-tsv
question: "Which filter turns each server into one line with its name and IP separated by a tab?"
options:
  - "jq '.[] | .name, .ip'"
  - text: "jq -r '.[] | [.name, .ip] | @tsv'"
    correct: true
  - "jq -c '.[] | {name, ip}'"
  - "jq '.[] | [.name, .ip]'"
explanation: "@tsv joins an array into one line with tabs, and -r prints it as text. .name, .ip gives two lines, and the others print JSON."
```

```quiz
id: jq-slurp
question: "events.log has one JSON object per line. Why does  jq 'group_by(.level)' events.log  fail?"
options:
  - text: "jq runs the filter on each object alone, and group_by needs an array. -s reads them all into one"
    correct: true
  - "group_by needs -r"
  - "JSON Lines is not JSON"
  - "group_by only works on strings"
explanation: "Each line is a separate input. jq -s 'group_by(.level)' slurps the stream into one array first."
```

```mistakes
- **Forgetting `-r`.** Strings come out in quotes, and the next command sees the quotes.
- **`.up == "true"`.** JSON's `true` is not a string. Write `select(.up)`.
- **Thinking 0 or `""` is false.** In `jq` only `false` and `null` are false.
- **A misspelt key.** It gives `null`, not an error. Check with `keys`.
- **`--arg` for a number.** It is a string, and numbers never equal or exceed strings. Use `--argjson`.
- **`jq ... f.json > f.json`.** The shell empties the file first. Write to a new file and `mv` it.
- **`group_by` or `length` on JSON Lines.** Each line is its own input. Add `-s`.
- **`contains` for an exact element.** `["preprod"] | contains(["prod"])` is true, since it matches substrings. Use `index("prod")` or `any(.[]; . == "prod")`.
- **Arithmetic on long IDs.** Numbers become doubles, about 16 digits. Keep IDs as strings.
- **Building JSON with `echo` or `printf`.** A quote or backslash in a value breaks it. Use `jq -n --arg`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/patterns-and-structured-text/json-with-jq`.

```task
id: jq-up-hosts
title: List the hosts that are up
goal: |
  `~/lab/patterns-and-structured-text/json-with-jq/inventory.json` has an array `hosts`, and each host has a `name`, an `ip`, a `role`, `up`, which is `true` or `false`, and an array of `tags`. Write `up.txt` in that folder with the name of every host that is up, one per line, without quotes, in the order of the file.
setup: |
  mkdir -p /home/learner/lab/patterns-and-structured-text/json-with-jq
  cd /home/learner/lab/patterns-and-structured-text/json-with-jq && rm -f up.txt && printf '{\n  "datacenter": "fra1",\n  "hosts": [\n    { "name": "app1", "ip": "10.1.0.11", "role": "app", "up": true, "tags": ["prod", "eu"] },\n    { "name": "app2", "ip": "10.1.0.12", "role": "app", "up": false, "tags": ["prod"] },\n    { "name": "db1", "ip": "10.1.0.21", "role": "db", "up": true, "tags": ["prod", "backup"] },\n    { "name": "stage1", "ip": "10.1.0.31", "role": "app", "up": true, "tags": ["preprod"] },\n    { "name": "mon1", "ip": "10.1.0.41", "role": "monitor", "up": true, "tags": [] },\n    { "name": "db2", "ip": "10.1.0.22", "role": "db", "up": false, "tags": ["prod"] }\n  ]\n}\n' > inventory.json
hints:
  - '`.hosts[]` gives each host, and `select(.up)` keeps the ones that are up.'
  - '`up` is the value `true`, not the string `"true"`.'
  - 'Without `-r` each name is printed in double quotes.'
checks:
  - name: up.txt has the names of the hosts that are up
    run: cat /home/learner/lab/patterns-and-structured-text/json-with-jq/up.txt
    expect: |
      app1
      db1
      stage1
      mon1
solution: |
  cd ~/lab/patterns-and-structured-text/json-with-jq
  jq -r '.hosts[] | select(.up) | .name' inventory.json > up.txt
  cat up.txt
```

```task
id: jq-prod-hosts
title: Write a hosts file for production
goal: |
  `~/lab/patterns-and-structured-text/json-with-jq/inventory.json` has an array `hosts`, and each host has a `name`, an `ip` and an array of `tags`. Write `hosts.txt` in that folder with a line for every host that has the tag `prod`, exactly that tag: its IP, a space and its name, as `/etc/hosts` has them, in the order of the file.
setup: |
  mkdir -p /home/learner/lab/patterns-and-structured-text/json-with-jq
  cd /home/learner/lab/patterns-and-structured-text/json-with-jq && rm -f hosts.txt && printf '{\n  "datacenter": "fra1",\n  "hosts": [\n    { "name": "app1", "ip": "10.1.0.11", "role": "app", "up": true, "tags": ["prod", "eu"] },\n    { "name": "app2", "ip": "10.1.0.12", "role": "app", "up": false, "tags": ["prod"] },\n    { "name": "db1", "ip": "10.1.0.21", "role": "db", "up": true, "tags": ["prod", "backup"] },\n    { "name": "stage1", "ip": "10.1.0.31", "role": "app", "up": true, "tags": ["preprod"] },\n    { "name": "mon1", "ip": "10.1.0.41", "role": "monitor", "up": true, "tags": [] },\n    { "name": "db2", "ip": "10.1.0.22", "role": "db", "up": false, "tags": ["prod"] }\n  ]\n}\n' > inventory.json
hints:
  - '`.tags | index("prod")` is the position of a tag equal to `prod`, or `null` when there is none.'
  - '`contains(["prod"])` matches `preprod` too, since it looks for substrings.'
  - '`"\(.ip) \(.name)"` with `-r` makes the line.'
checks:
  - name: hosts.txt has the IP and name of each prod host
    run: cat /home/learner/lab/patterns-and-structured-text/json-with-jq/hosts.txt
    expect: |
      10.1.0.11 app1
      10.1.0.12 app2
      10.1.0.21 db1
      10.1.0.22 db2
solution: |
  cd ~/lab/patterns-and-structured-text/json-with-jq
  jq -r '.hosts[] | select(.tags | index("prod")) | "\(.ip) \(.name)"' inventory.json > hosts.txt
  cat hosts.txt
```

```task
id: jq-names-by-role
title: Group the host names by role
goal: |
  `~/lab/patterns-and-structured-text/json-with-jq/inventory.json` has an array `hosts`, and each host has a `name` and a `role`. Write `by-role.json` in that folder: one JSON object with a key for each role, whose value is an array of the names of the hosts with that role, in the order of the file.
setup: |
  mkdir -p /home/learner/lab/patterns-and-structured-text/json-with-jq
  cd /home/learner/lab/patterns-and-structured-text/json-with-jq && rm -f by-role.json && printf '{\n  "datacenter": "fra1",\n  "hosts": [\n    { "name": "app1", "ip": "10.1.0.11", "role": "app", "up": true, "tags": ["prod", "eu"] },\n    { "name": "app2", "ip": "10.1.0.12", "role": "app", "up": false, "tags": ["prod"] },\n    { "name": "db1", "ip": "10.1.0.21", "role": "db", "up": true, "tags": ["prod", "backup"] },\n    { "name": "stage1", "ip": "10.1.0.31", "role": "app", "up": true, "tags": ["preprod"] },\n    { "name": "mon1", "ip": "10.1.0.41", "role": "monitor", "up": true, "tags": [] },\n    { "name": "db2", "ip": "10.1.0.22", "role": "db", "up": false, "tags": ["prod"] }\n  ]\n}\n' > inventory.json
hints:
  - '`reduce .hosts[] as $h ({}; ...)` builds one object, a host at a time.'
  - '`.[$h.role] += [$h.name]` adds the name to the array under the host''s role, which starts as `null`.'
  - '`group_by(.role)` and `map({(.[0].role): map(.name)}) | add` is another way.'
checks:
  - name: by-role.json maps each role to its host names
    run: jq -S -c . /home/learner/lab/patterns-and-structured-text/json-with-jq/by-role.json
    expect: |
      {"app":["app1","app2","stage1"],"db":["db1","db2"],"monitor":["mon1"]}
solution: |
  cd ~/lab/patterns-and-structured-text/json-with-jq
  jq 'reduce .hosts[] as $h ({}; .[$h.role] += [$h.name])' inventory.json > by-role.json
  jq -c . by-role.json
```
