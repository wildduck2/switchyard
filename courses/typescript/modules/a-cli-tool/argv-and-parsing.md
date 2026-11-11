---
id: argv-and-parsing
title: "argv and parsing"
summary: "A command-line tool starts as `process.argv` — a flat array of strings with no structure and no types — and the job of the first layer is to turn `todo add --file work.json \"buy milk\"` into something typed: a command, some flags, and the leftover words; this lesson does that with `node:util`'s built-in `parseArgs`, which takes an options spec and hands back a `values` object whose types follow the spec and a `positionals` array, and which throws a tagged error on an unknown flag so the mistake surfaces at the edge instead of deep inside the program."
minutes: 24
objectives:
  - "Read raw arguments from `process.argv` and know what its first two entries are"
  - "Describe options to `parseArgs` with `type`, `short` and `default`"
  - "Get a typed `values` object and a `positionals` array back"
  - "Allow positional arguments with `allowPositionals`"
  - "Recognise the `ERR_PARSE_ARGS_UNKNOWN_OPTION` error on an unknown flag"
sources:
  - title: "Node.js: util.parseArgs(config)"
    url: https://nodejs.org/api/util.html#utilparseargsconfig
  - title: "Node.js: process.argv"
    url: https://nodejs.org/api/process.html#processargv
resources:
  - title: "pkgjs/parseargs — the reference implementation"
    url: https://github.com/pkgjs/parseargs
    kind: reference
    note: "The standalone package `parseArgs` grew from, with the full grammar it accepts: `--flag`, `--flag=value`, short-option groups, and the `--` terminator that stops option parsing."
---

## The tool is a project you grow

This is the first lesson of the course's final build. Over the next six lessons you write one real program — a small task tracker called `todo`, with `add`, `list` and `done` — and each lesson adds a layer: parsing arguments here, loading config next, then a typed command core, typed output and errors, packaging it as a runnable `bin`, and finally testing and shipping it. The project lives in one directory and grows; nothing is throwaway. By the end you have a tool you could `npm install -g` and use.

Make the directory now. You will come back to it every lesson.

```console runnable
$ mkdir -p ~/lab/a-cli-tool

$ cd ~/lab/a-cli-tool

$ npm install --save-dev @types/node
```

## argv is a flat array of strings

Everything a user types after the program name arrives as `process.argv`: an array of strings. The first two entries are fixed — the path to the `node` binary and the path to the script — and the real arguments start at index 2. So `todo add "buy milk"` gives you `process.argv` of roughly `['/usr/bin/node', '/home/you/cli.ts', 'add', 'buy milk']`, and `process.argv.slice(2)` is the `['add', 'buy milk']` you actually care about.

You could parse that slice by hand — loop over it, check for strings starting with `--`, pull the next word as the value — but that is a surprising amount of fiddly code, and every tool reinvents it slightly differently and slightly wrong. Node ships a parser so you do not have to: `parseArgs`, from the built-in `node:util` module.

## Describe the options, get back values and positionals

`parseArgs` is declarative. You hand it a config describing the options your tool accepts, and it returns two things: `values`, an object of the flags it found, and `positionals`, the leftover words. Write the tool's argument layer as `args.ts`:

```console runnable
$ cd ~/lab/a-cli-tool

$ cat > args.ts <<'EOF'
import { parseArgs } from "node:util"

const { values, positionals } = parseArgs({
  allowPositionals: true,
  options: {
    all: { type: "boolean", short: "a", default: false },
    file: { type: "string", short: "f", default: "todos.json" },
  },
})

console.log("command:", positionals[0] ?? "(none)")
console.log("values:", values)
console.log("positionals:", positionals)
EOF
```

Read the config field by field. `options` names each flag the tool accepts. Each option has a `type` — `"boolean"` for a flag that is either present or not (`--all`), or `"string"` for one that takes a value (`--file work.json`). `short` gives a one-letter alias, so `-a` means `--all` and `-f` means `--file`. `default` is the value you get when the flag is absent, which is what keeps the rest of your program from having to handle `undefined` everywhere. `allowPositionals: true` tells the parser to collect the non-flag words — the subcommand and its arguments — into `positionals` instead of rejecting them.

By default `parseArgs` reads `process.argv.slice(2)` for you, so you do not pass the arguments in — it finds them. Run it with a realistic command line:

```console runnable
$ cd ~/lab/a-cli-tool

$ node args.ts list --all --file data.json extra
command: list
values: [Object: null prototype] { all: true, file: 'data.json' }
positionals: [ 'list', 'extra' ]
```

The split is exactly what you want. `--all` flipped `all` to `true`; `--file data.json` set `file`; the two bare words `list` and `extra` landed in `positionals`, with `list` — the subcommand — first. The `[Object: null prototype]` prefix is just Node telling you `values` has no inherited `Object` methods; it behaves like a plain object for every purpose you have.

## Defaults fill the gaps

Leave the flags off and the defaults you declared take over, so downstream code never sees a missing value:

```console runnable
$ cd ~/lab/a-cli-tool

$ node args.ts list
command: list
values: [Object: null prototype] { all: false, file: 'todos.json' }
positionals: [ 'list' ]
```

`all` is `false` and `file` is `'todos.json'` — the defaults — even though the user typed neither. The short aliases work too, and can be grouped the way CLI users expect:

```console runnable
$ cd ~/lab/a-cli-tool

$ node args.ts done 3 -a -f work.json
command: done
values: [Object: null prototype] { all: true, file: 'work.json' }
positionals: [ 'done', '3' ]
```

Note that `3` stayed a string — `'3'`, not the number `3`. `parseArgs` never guesses types for positionals; converting `'3'` to a number is your job, and a later lesson does exactly that, carefully, because `Number('abc')` is `NaN` and you want to catch that.

## The types follow the spec

The reason to prefer `parseArgs` over a hand-rolled loop is not only that it is less code — it is that `values` is *typed from your config*. Because you declared `all` as a `"boolean"` and `file` as a `"string"`, the compiler knows `values.all` is a `boolean` and `values.file` is a `string`. Type-check the file to prove the pieces line up:

```console runnable
$ cd ~/lab/a-cli-tool

$ tsc --noEmit --types node args.ts

$ echo "exit $?"
exit 0
```

Clean. You will feel this typing in the next lessons: when you reach for `values.file` to open a file, it is already a `string`; when you branch on `values.all`, it is already a `boolean`. The option spec is the single source of truth, and both the runtime parse and the static types come from it.

```quiz
id: ap-values-positionals
question: "In `parseArgs`, what is the difference between `values` and `positionals`?"
options:
  - text: "`values` holds the parsed flags (typed from the options spec), and `positionals` holds the leftover non-flag words like the subcommand"
    correct: true
  - "`values` holds strings and `positionals` holds numbers"
  - "`values` is the raw `process.argv` and `positionals` is a filtered copy"
  - "They are the same array under two names"
explain: "`parseArgs` returns `values`, an object of the declared options with types that follow each option's `type`, and `positionals`, the array of words that are not flags — your subcommand and its arguments. You enable the second by passing `allowPositionals: true`."
```

## An unknown flag is a tagged error

What happens when the user mistypes a flag? `parseArgs` does not silently ignore it — it throws, and it throws a *tagged* error, one whose `code` you can test for. Watch an unknown option blow up (the output goes to stderr, and includes a stack trace, so this block just shows the message and the code):

```console
$ node args.ts --bogus list
...
TypeError [ERR_PARSE_ARGS_UNKNOWN_OPTION]: Unknown option '--bogus'. To specify a positional argument starting with a '-', place it at the end of the command after '--', as in '-- "--bogus"
    at checkOptionUsage (node:internal/util/parse_args/parse_args:102:13)
    ...
  code: 'ERR_PARSE_ARGS_UNKNOWN_OPTION'
}
```

Two things to take from this. First, by default `parseArgs` is *strict*: an undeclared flag is an error, not a silently-passed positional, which is the behaviour you want — a typo should fail loudly, not quietly do the wrong thing. Second, the error carries `code: 'ERR_PARSE_ARGS_UNKNOWN_OPTION'`, a stable identifier you can catch and turn into a friendly message instead of a stack trace. Right now the stack trace is fine; the lesson on output and errors wraps this parse in a `try`/`catch` and converts the throw into a clean one-line usage error with a proper exit code.

```quiz
id: ap-strict
question: "By default, what does `parseArgs` do when it sees a flag you did not declare in `options`, such as `--bogus`?"
options:
  - text: "It throws a `TypeError` tagged `ERR_PARSE_ARGS_UNKNOWN_OPTION`"
    correct: true
  - "It adds `bogus: true` to `values`"
  - "It moves `--bogus` into `positionals`"
  - "It prints a warning and continues"
explain: "`parseArgs` is strict by default: an undeclared option throws a `TypeError` whose `code` is `ERR_PARSE_ARGS_UNKNOWN_OPTION`. The tagged `code` is what lets you catch this one case and present a clean usage error rather than a stack trace."
```

```mistakes
- **Reading arguments from `process.argv[0]` or `[1]`.** Those are the `node` binary and the script path. The real arguments start at index 2 — and `parseArgs` already slices them off for you, so you rarely touch `argv` directly.
- **Expecting a positional number to arrive as a `number`.** Everything in `positionals` is a string. `todo done 3` gives you `'3'`; convert it yourself, and check for `NaN`.
- **Forgetting `allowPositionals: true`.** Without it, `parseArgs` rejects bare words, so your subcommand (`add`, `list`, `done`) becomes an error instead of a positional.
- **Assuming an unknown flag is harmless.** It throws. Catch `ERR_PARSE_ARGS_UNKNOWN_OPTION` at the program edge and turn it into a usage message, rather than letting the stack trace reach the user.
```

## Practice

```task
id: ap-parse-basics
title: Parse a command line with parseArgs
goal: |
  Work in `~/lab/a-cli-tool`. Write `greet.ts` that uses `parseArgs` to accept one boolean option `--shout` (short `-s`, default `false`) and positional words, then prints a greeting for the first positional. For input `node greet.ts world` it prints:

  ```
  hello, world
  ```

  and for `node greet.ts --shout world` it prints the same line uppercased:

  ```
  HELLO, WORLD
  ```

  If no positional is given, greet `everyone`. Make it type-check with `tsc --noEmit --types node greet.ts` too.
setup: |
  mkdir -p /home/learner/lab/a-cli-tool
  cd /home/learner/lab/a-cli-tool
  npm install --save-dev --no-fund --no-audit @types/node >/dev/null 2>&1
hints:
  - "Declare the option as `{ shout: { type: \"boolean\", short: \"s\", default: false } }` and pass `allowPositionals: true`."
  - "The name is `positionals[0] ?? \"everyone\"`."
  - "Build the line as `hello, ${name}` and call `.toUpperCase()` on it when `values.shout` is true."
checks:
  - name: Plain greeting uses the first positional
    run: cd /home/learner/lab/a-cli-tool && node greet.ts world
    expect: hello, world
  - name: --shout uppercases the greeting
    run: cd /home/learner/lab/a-cli-tool && node greet.ts --shout world
    expect: HELLO, WORLD
  - name: No positional greets everyone
    run: cd /home/learner/lab/a-cli-tool && node greet.ts
    expect: hello, everyone
  - name: It type-checks against the Node types
    run: cd /home/learner/lab/a-cli-tool && tsc --noEmit --types node greet.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/a-cli-tool
  cat > greet.ts <<'EOF'
  import { parseArgs } from "node:util"

  const { values, positionals } = parseArgs({
    allowPositionals: true,
    options: {
      shout: { type: "boolean", short: "s", default: false },
    },
  })

  const name = positionals[0] ?? "everyone"
  const line = `hello, ${name}`
  console.log(values.shout ? line.toUpperCase() : line)
  EOF
  tsc --noEmit --types node greet.ts && echo ok
  node greet.ts world
  node greet.ts --shout world
  node greet.ts
```

```task
id: ap-unknown-flag
title: Catch the unknown-option error
goal: |
  Still in `~/lab/a-cli-tool`, write `strict.ts` that declares a single boolean option `--verbose` and calls `parseArgs` inside a `try`/`catch`. On success it prints `ok`. In the `catch`, if the caught error's `code` is `ERR_PARSE_ARGS_UNKNOWN_OPTION`, it prints exactly `unknown flag` and exits; otherwise it re-throws.

  Running `node strict.ts --verbose` prints `ok`; running `node strict.ts --nope` prints `unknown flag`.
setup: |
  mkdir -p /home/learner/lab/a-cli-tool
hints:
  - "Type the caught error as `unknown`, then narrow: `if (err && typeof err === \"object\" && \"code\" in err && err.code === \"ERR_PARSE_ARGS_UNKNOWN_OPTION\")`."
  - "A thrown value is `unknown` in a `catch`; you must check its shape before reading `.code`."
  - "Print `ok` only on the success path, after `parseArgs` returns."
checks:
  - name: A known flag parses and prints ok
    run: cd /home/learner/lab/a-cli-tool && node strict.ts --verbose
    expect: ok
  - name: An unknown flag is caught and reported cleanly
    run: cd /home/learner/lab/a-cli-tool && node strict.ts --nope 2>&1
    expect: unknown flag
solution: |
  cd ~/lab/a-cli-tool
  cat > strict.ts <<'EOF'
  import { parseArgs } from "node:util"

  try {
    parseArgs({ options: { verbose: { type: "boolean" } } })
    console.log("ok")
  } catch (err: unknown) {
    if (err && typeof err === "object" && "code" in err && err.code === "ERR_PARSE_ARGS_UNKNOWN_OPTION") {
      console.log("unknown flag")
    } else {
      throw err
    }
  }
  EOF
  node strict.ts --verbose
  node strict.ts --nope
```
