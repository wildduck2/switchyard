---
id: argv-and-parsing
title: "argv and parsing"
summary: "A command-line tool starts as `process.argv`, a flat array of strings with no structure and no types. The first layer of the tool turns `todo add --file work.json \"buy milk\"` into a command, some flags and the leftover words. This lesson does that with `parseArgs` from `node:util`. It takes a description of your options and returns a `values` object typed from that description and a `positionals` array. An unknown flag makes it throw a tagged error, so a typo fails at the edge of the program instead of deep inside it."
minutes: 24
objectives:
  - "Read raw arguments from `process.argv` and know what its first two entries are"
  - "Describe options to `parseArgs` with `type`, `short` and `default`"
  - "Get a typed `values` object and a `positionals` array back"
  - "Allow positional arguments with `allowPositionals`"
  - "Recognize the `ERR_PARSE_ARGS_UNKNOWN_OPTION` error on an unknown flag"
sources:
  - title: "Node.js: util.parseArgs(config)"
    url: https://nodejs.org/api/util.html#utilparseargsconfig
  - title: "Node.js: process.argv"
    url: https://nodejs.org/api/process.html#processargv
resources:
  - title: "pkgjs/parseargs: the reference implementation"
    url: https://github.com/pkgjs/parseargs
    kind: reference
    note: "The standalone package that `parseArgs` grew from. Its README lists the full grammar the parser accepts, including `--flag=value`, grouped short options and the `--` terminator that ends option parsing."
---

## The tool is a project you grow

This is the first lesson of the final build of the course. Over six lessons you write one real program, a small task tracker called `todo` with the commands `add`, `list` and `done`. Each lesson adds one layer. This one parses the arguments. The next loads configuration, then come a typed command core, typed output and errors, packaging as a runnable `bin`, and finally tests and a release check. The project lives in one folder and grows, and nothing in it is thrown away. At the end you have a tool you could install with `npm install -g` and use every day.

Go to the project folder and install the type definitions for Node, which the type checks in this module need.

```console runnable
$ mkdir -p ~/lab/a-cli-tool

$ cd ~/lab/a-cli-tool

$ npm install --save-dev @types/node

added 2 packages, and audited 3 packages in 4s

found 0 vulnerabilities
```

`mkdir -p` and `cd` print nothing. The folder already holds a `package.json` that marks it as an ES module project, so the `import` syntax in every file of this module runs under `node` as written. `npm install --save-dev` adds `@types/node` to that `package.json` under `devDependencies`, because the types matter while you write and check the code and not when the tool runs. The first line of output counts two packages added, `@types/node` and `undici-types`, which `@types/node` depends on for the types of `fetch`. The audit count of 3 includes the project itself. `found 0 vulnerabilities` is the result of the security audit npm runs after every install. The time at the end of the first line depends on the network and will differ for you. If npm has not checked for a newer version of itself in a while, it may also print a few `npm notice` lines about a new major version. Those come from npm's own update check and are safe to ignore here.

## argv is a flat array of strings

Everything a user types after the program name arrives in `process.argv` as an array of strings. The first two entries are fixed. Entry 0 is the path to the `node` binary and entry 1 is the path to the script, so the real arguments start at index 2. `argv.ts` prints all three parts.

```console runnable
$ cd ~/lab/a-cli-tool

$ cat > argv.ts <<'EOF'
console.log("argv[0]:", process.argv[0])
console.log("argv[1]:", process.argv[1])
console.log("slice(2):", process.argv.slice(2))
EOF

$ node argv.ts add "buy milk"
argv[0]: /usr/local/bin/node
argv[1]: /home/learner/lab/a-cli-tool/argv.ts
slice(2): [ 'add', 'buy milk' ]
```

`argv[0]` is the full path of the `node` binary in the lab. `argv[1]` is the full path of the script, even though you typed only `argv.ts`. `process.argv.slice(2)` drops those two and leaves the words you care about. The shell has already removed the quotes, so `"buy milk"` arrives as the single string `'buy milk'` with its space inside.

You could parse that slice by hand. You would loop over it, check for strings that start with `--` and take the next word as a flag's value. That is a surprising amount of fiddly code, and every tool that writes its own gets a slightly different set of edge cases wrong. Node ships a parser so that you do not have to write one. It is `parseArgs`, exported from the built-in `node:util` module.

## Describe the options, get back values and positionals

`parseArgs` is declarative. You hand it a config that describes the options your tool accepts, and it returns two things. `values` is an object of the flags it found, and `positionals` is an array of the leftover words. Write the argument layer of the tool as `args.ts`.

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

These commands print nothing. Read the config one field at a time.

- `options` names each flag the tool accepts.
- `type` is `"boolean"` for a flag that is either present or absent, like `--all`, or `"string"` for a flag that takes a value, like `--file work.json`.
- `short` gives a one-letter alias, so `-a` means `--all` and `-f` means `--file`.
- `default` is the value you get when the flag is absent. It saves the rest of the program from handling `undefined` for every flag.
- `allowPositionals: true` tells the parser to collect the words that are not flags into `positionals`. Without it the parser rejects them, and your subcommand would be an error.

You do not pass the arguments in. When the config has no `args` field, `parseArgs` reads `process.argv.slice(2)` itself. Run it with a realistic command line.

```console runnable
$ cd ~/lab/a-cli-tool

$ node args.ts list --all --file data.json extra
command: list
values: [Object: null prototype] { all: true, file: 'data.json' }
positionals: [ 'list', 'extra' ]
```

The first line is `positionals[0]`, the subcommand. On the second line `--all` set `all` to `true` and `--file data.json` set `file` to the string `'data.json'`. The `[Object: null prototype]` prefix means `values` was created without the usual `Object` prototype, so it has no inherited keys such as `toString` that a flag name could collide with. You read its fields like any other object. The third line holds the two bare words in the order they appeared, `list` first and `extra` second.

## Defaults fill the gaps

Leave the flags off and the defaults you declared take over.

```console runnable
$ cd ~/lab/a-cli-tool

$ node args.ts list
command: list
values: [Object: null prototype] { all: false, file: 'todos.json' }
positionals: [ 'list' ]
```

The user typed neither flag, yet `all` is `false` and `file` is `'todos.json'`. Those are the defaults from the config, and they are why later code never sees a missing value.

The short aliases work anywhere on the line, and several of them can share one dash, the way users of other command-line tools expect. Both of these runs mean the same thing.

```console runnable
$ cd ~/lab/a-cli-tool

$ node args.ts done 3 -a -f work.json
command: done
values: [Object: null prototype] { all: true, file: 'work.json' }
positionals: [ 'done', '3' ]

$ node args.ts done 3 -af work.json
command: done
values: [Object: null prototype] { all: true, file: 'work.json' }
positionals: [ 'done', '3' ]
```

In the first run `-a` set `all` and `-f work.json` set `file`. In the second run `-af` is a group. The parser reads it as `-a` followed by `-f`, and because `-f` takes a string, the next word `work.json` becomes its value. The flags came after the positionals here, and the parser still sorted every word into the right place.

Look at the `positionals` line. The `3` arrived as the string `'3'`, not the number `3`. `parseArgs` never guesses types for positionals. Turning `'3'` into a number is your job, and a later lesson does it carefully, because `Number('abc')` is `NaN` and the tool has to catch that.

## The types follow the spec

A hand-written loop would also be more code, but the stronger reason to use `parseArgs` is that `values` is typed from your config. You declared `all` as `"boolean"` and `file` as `"string"`, so the compiler knows that `values.all` is a `boolean` and `values.file` is a `string`. Type-check the file to confirm the pieces line up.

```console runnable
$ cd ~/lab/a-cli-tool

$ tsc --noEmit --types node args.ts; echo "exit $?"
exit 0
```

`--noEmit` checks without writing any JavaScript, and `--types node` loads the `@types/node` package you installed, which is where the type of `parseArgs` comes from. `tsc` printed no errors, and `exit 0` confirms the check passed. You will feel this typing in the next lessons. When you pass `values.file` to a function that opens a file, it is already a `string`. When you branch on `values.all`, it is already a `boolean`. The option spec is the single source of truth, and both the runtime parse and the static types come from it.

```quiz
id: ap-values-positionals
question: "In `parseArgs`, what is the difference between `values` and `positionals`?"
options:
  - text: "`values` holds the parsed flags typed from the options spec and `positionals` holds the leftover words, because the parser sorts every argument into one of the two"
    correct: true
  - "`values` holds strings and `positionals` holds numbers, because the parser converts the bare words to numbers"
  - "`values` is the raw `process.argv` and `positionals` is a filtered copy, because the parser keeps the original array"
  - "They are the same array under two names, because the parser returns one list"
explain: "`parseArgs` returns `values`, an object of the declared options whose types follow each option's `type`. It also returns `positionals`, the array of words that are not flags, such as your subcommand and its arguments. Positionals stay strings. You turn on the second array by passing `allowPositionals: true`."
```

## An unknown flag is a tagged error

When the user mistypes a flag, `parseArgs` does not ignore it. It throws, and the error is tagged with a `code` that your program can test for. Run the parser with a flag it does not know.

```console runnable
$ cd ~/lab/a-cli-tool

$ node args.ts --bogus list; echo "exit $?"
node:internal/util/parse_args/parse_args:102
      throw new ERR_PARSE_ARGS_UNKNOWN_OPTION(
            ^

TypeError [ERR_PARSE_ARGS_UNKNOWN_OPTION]: Unknown option '--bogus'. To specify a positional argument starting with a '-', place it at the end of the command after '--', as in '-- "--bogus"
    at checkOptionUsage (node:internal/util/parse_args/parse_args:102:13)
    at node:internal/util/parse_args/parse_args:377:9
    at Array.forEach (<anonymous>)
    at parseArgs (node:internal/util/parse_args/parse_args:374:3)
    at file:///home/learner/lab/a-cli-tool/args.ts:3:33
    at ModuleJob.run (node:internal/modules/esm/module_job:561:25)
    at async node:internal/modules/esm/loader:647:26
    at async asyncRunEntryPointWithESMLoader (node:internal/modules/run_main:101:5) {
  code: 'ERR_PARSE_ARGS_UNKNOWN_OPTION'
}

Node.js v24.22.2
exit 1
```

Nobody caught the error, so Node printed its standard report for an uncaught exception, all of it on stderr. Read it from the top.

- The first three lines show where the throw happened, inside Node's own parser at line 102, with a caret under the `throw`.
- The `TypeError [ERR_PARSE_ARGS_UNKNOWN_OPTION]` line is the error class, its code in brackets and its message. The message also tells you how to pass a word that starts with a dash on purpose, which the next block tries.
- The `at` lines are the stack, innermost call first. The line that ends in `args.ts:3:33` is your call to `parseArgs` on line 3 of `args.ts`. The lines above it are inside the parser, and the lines below it are Node's module loader running your file.
- `code: 'ERR_PARSE_ARGS_UNKNOWN_OPTION'` is the extra property on the error object, printed after the stack.
- `Node.js v24.22.2` is the version of Node that crashed, and `exit 1` is the status Node uses for an uncaught exception.

Take two things from this report. First, `parseArgs` is strict by default. An undeclared flag is an error, not a value quietly passed along, and that is the behavior you want, because a typo should fail loudly instead of doing the wrong thing in silence. Second, the error carries a stable `code` that you can catch and turn into a friendly message. For now the stack trace is fine. The lesson on output and errors wraps this parse in a `try` and `catch` and turns the throw into a one-line usage error with a proper exit code.

The advice in the message works. A `--` on the command line ends option parsing, and every word after it is a positional, even one that starts with dashes.

```console runnable
$ cd ~/lab/a-cli-tool

$ node args.ts add -- --bogus
command: add
values: [Object: null prototype] { all: false, file: 'todos.json' }
positionals: [ 'add', '--bogus' ]
```

The parser did not treat `--bogus` as a flag this time. It is the second positional, and both flags kept their defaults. This is how a user adds a task whose text starts with a dash.

```quiz
id: ap-strict
question: "By default, what does `parseArgs` do when it sees a flag you did not declare in `options`, such as `--bogus`?"
options:
  - text: "It throws a `TypeError` tagged `ERR_PARSE_ARGS_UNKNOWN_OPTION`, because the parser is strict unless you set `strict: false`"
    correct: true
  - "It adds `bogus: true` to `values`, because the parser accepts any flag it sees"
  - "It moves `--bogus` into `positionals`, because the parser treats unknown flags as plain words"
  - "It prints a warning and continues, because the parser only reports problems"
explain: "`parseArgs` is strict by default, so an undeclared option throws a `TypeError` whose `code` is `ERR_PARSE_ARGS_UNKNOWN_OPTION`. That tagged `code` is what lets you catch this one case and show a clean usage error instead of a stack trace. A word after `--` is always a positional, so that is how a user passes text that starts with a dash."
```

```mistakes
- **Reading arguments from `process.argv[0]` or `process.argv[1]`.** Those are the `node` binary and the script path. The real arguments start at index 2, and `parseArgs` slices the first two off for you, so you rarely touch `argv` directly.
- **Expecting a positional number to arrive as a `number`.** Everything in `positionals` is a string. `todo done 3` gives you `'3'`. Convert it yourself and check the result for `NaN`.
- **Forgetting `allowPositionals: true`.** Without it `parseArgs` rejects every bare word. Your subcommand then throws `ERR_PARSE_ARGS_UNEXPECTED_POSITIONAL` with the message `Unexpected argument 'list'` instead of landing in `positionals`.
- **Assuming an unknown flag is harmless.** It throws. Catch `ERR_PARSE_ARGS_UNKNOWN_OPTION` at the edge of the program and turn it into a usage message, so the user never sees a stack trace.
```

## Practice

```task
id: ap-parse-basics
title: Parse a command line with parseArgs
goal: |
  Work in `~/lab/a-cli-tool`. Write `greet.ts`. It uses `parseArgs` to accept one boolean option `--shout` with the short alias `-s` and a default of `false`, and it allows positional words. It prints a greeting for the first positional, or for `everyone` when there is none. With `--shout` it prints the same greeting in capitals.

  The first check runs `node greet.ts world` and expects `hello, world`. The second runs `node greet.ts --shout world` and expects `HELLO, WORLD`. The third runs `node greet.ts` and expects `hello, everyone`. The fourth runs `tsc --noEmit --types node greet.ts` and expects it to pass.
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
  Still in `~/lab/a-cli-tool`, write `strict.ts`. It declares one boolean option `--verbose` and calls `parseArgs` inside a `try` block. When the parse succeeds it prints `ok`. In the `catch` block it checks the caught error. If the error's `code` is `ERR_PARSE_ARGS_UNKNOWN_OPTION` it prints exactly `unknown flag`, and any other error is thrown again.

  The first check runs `node strict.ts --verbose` and expects `ok`. The second runs `node strict.ts --nope` and expects `unknown flag`.
setup: |
  mkdir -p /home/learner/lab/a-cli-tool
hints:
  - "Type the caught error as `unknown` and narrow it with `if (err && typeof err === \"object\" && \"code\" in err && err.code === \"ERR_PARSE_ARGS_UNKNOWN_OPTION\")`."
  - "A thrown value has the type `unknown` in a `catch`, so check its shape before you read `.code`."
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
