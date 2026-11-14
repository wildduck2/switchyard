---
id: engine-configuration
title: Engine configuration
summary: "Read and change the query engine's settings: since 8.0 they are ordinary Redis settings named search-*, read and set with CONFIG GET and CONFIG SET and saved in redis.conf; FT.CONFIG GET, SET and HELP remain as the old interface. Meet the settings that matter most, the timeouts, limits, dialect, scorer and worker threads, and the extension API for custom scorers."
minutes: 25
objectives:
  - Read and set engine settings with `CONFIG GET search-*` and `CONFIG SET`
  - Use the older `FT.CONFIG GET`, `FT.CONFIG SET` and `FT.CONFIG HELP`, and map their names to the new ones
  - Know the settings for timeouts, result limits, default dialect and scorer, prefixes and stemming, and workers
  - Persist settings with `CONFIG REWRITE`, and know which can only be set at startup
  - Explain what engine extensions are
sources:
  - title: "Query engine configuration"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/administration/configuration/
  - title: "Extensions"
    url: https://redis.io/docs/latest/develop/ai/search-and-query/administration/extensions/
  - title: "FT.CONFIG SET"
    url: https://redis.io/docs/latest/commands/ft.config-set/
---

## Settings are CONFIG settings

Since 8.0 the query engine is part of Redis, and its settings are ordinary configuration parameters whose names start with `search-`. `CONFIG GET` reads them like any other:

```console runnable
$ redis-cli CONFIG GET search-timeout
1) "search-timeout"
2) "500"

$ redis-cli CONFIG GET 'search-default-*'
1) "search-default-dialect"
2) "1"
3) "search-default-scorer"
4) "BM25STD"
```

`CONFIG SET` changes one at runtime, `CONFIG REWRITE` writes the running values into `redis.conf` so they survive a restart ([[installing-and-running]] covers the file):

```console runnable
$ redis-cli FT.CREATE nums ON HASH PREFIX 1 num: SCHEMA x NUMERIC
OK

$ redis-cli FT.SEARCH nums '@x>=1'
(error) SEARCH_SYNTAX Syntax error at offset 4 near 1

$ redis-cli CONFIG SET search-default-dialect 2
OK

$ redis-cli FT.SEARCH nums '@x>=1'
1) (integer) 0

$ redis-cli CONFIG SET search-default-dialect 1
OK
```

Under dialect 1 the comparison is a syntax error; with dialect 2 as the default it parses without `DIALECT 2` on the query, and finds nothing because the index is empty.

## FT.CONFIG

The older interface, from when the engine was a module, still works. `FT.CONFIG GET name` and `FT.CONFIG SET name value` use the old upper-case names, and `FT.CONFIG HELP name` describes one:

```console runnable
$ redis-cli FT.CONFIG GET TIMEOUT
1) 1) TIMEOUT
   2) "500"

$ redis-cli FT.CONFIG SET TIMEOUT 1000
OK

$ redis-cli CONFIG GET search-timeout
1) "search-timeout"
2) "1000"

$ redis-cli FT.CONFIG HELP TIMEOUT
1) 1) TIMEOUT
   2) Description
   3) Query (search) timeout
   4) Value
   5) "1000"

$ redis-cli CONFIG SET search-timeout 500
OK
```

Both names reach the same setting. `FT.CONFIG GET *` lists every setting under its old name. Prefer `CONFIG` in new scripts; the docs mark `FT.CONFIG` deprecated.

## The settings that matter

| Setting | Default | What it does |
|---|---|---|
| `search-timeout` | 500 | query time limit in ms |
| `search-on-timeout` | return | `return` partial results or `fail` with an error |
| `search-default-dialect` | 1 | dialect for queries that do not name one |
| `search-default-scorer` | BM25STD | scorer for queries that do not name one |
| `search-min-prefix` | 2 | shortest prefix a `*` query accepts |
| `search-max-prefix-expansions` | 200 | how many words a prefix or fuzzy term may expand to |
| `search-min-stem-len` | 4 | shortest word that gets stemmed |
| `search-max-search-results` | 1000000 | cap on `LIMIT` offset plus count |
| `search-max-aggregate-results` | 2147483648 | the same for aggregations |
| `search-cursor-max-idle` | 300000 | cap on a cursor's `MAXIDLE`, in ms |
| `search-workers` | 4 here | threads that run queries beside the main thread; 0 runs them on the main thread |
| `search-gc-scan-size` | 100 | how much the garbage collector cleans per pass; startup only |

A few, such as `search-gc-scan-size` and `search-ext-load`, can only be set at startup, in `redis.conf` or on the command line; `CONFIG SET` refuses them with "can't set immutable config". `CONFIG GET 'search-*'` lists them all, including some that start with `search-_`: internal knobs for tests, not for production.

## Extensions

The engine has a C API for **extensions**: shared libraries that add custom scoring functions and query expanders. One is loaded at startup with `search-ext-load`, and its scorers become names for `SCORER`. Extensions run inside the server process with full access, so load only code you trust, and prefer the built-in scorers with document scores and field weights when they are enough.

```mistakes
- **Setting a value with FT.CONFIG and grepping redis.conf for the old name.** The file uses search-* names.
- **Forgetting CONFIG REWRITE.** A CONFIG SET is lost at restart otherwise.
- **Changing search-default-dialect under running clients.** Their queries may parse differently; change it when every client agrees.
- **Tuning search-_ settings.** They are internal.
```

## Practice

```quiz
id: ec-name
question: Which command sets the engine's query timeout to 2 seconds?
options:
  - SET search-timeout 2000
  - text: CONFIG SET search-timeout 2000
    correct: true
  - FT.CONFIG SET search-timeout 2000
  - FT.TIMEOUT 2000
explain: FT.CONFIG SET TIMEOUT 2000 also works, with the old name.
```

```quiz
id: ec-persist
question: A CONFIG SET search-on-timeout fail must survive restarts. What else do you run?
options:
  - SAVE
  - text: CONFIG REWRITE
    correct: true
  - FT.CONFIG SAVE
  - Nothing
explain: It writes running settings into redis.conf.
```

```task
id: ec-strict
title: Fail on timeout
goal: |
  Make the query engine return an error, not partial results, when a query times out, using the `search-` name of the setting. Then write the setting's value, as `FT.CONFIG GET ON_TIMEOUT` prints it with `--raw`, to `~/lab/timeout.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli CONFIG SET search-on-timeout return >/dev/null
hints:
  - "`redis-cli CONFIG SET search-on-timeout fail`"
  - "`redis-cli --raw FT.CONFIG GET ON_TIMEOUT > ~/lab/timeout.txt`"
checks:
  - name: the engine fails on timeout
    run: redis-cli CONFIG GET search-on-timeout | tail -1
    expect: fail
  - name: timeout.txt shows the old name and value
    run: cat /home/learner/lab/timeout.txt
    expect: |
      ON_TIMEOUT
      fail
solution: |
  redis-cli CONFIG SET search-on-timeout fail
  redis-cli --raw FT.CONFIG GET ON_TIMEOUT > ~/lab/timeout.txt
```
