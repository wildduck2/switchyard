---
id: process-and-env
title: "process and env"
summary: "The `process` global is how a Node program reads the world it was launched into — the command-line arguments in `process.argv` and the environment variables in `process.env` — and the types tell an honest story about both: `argv` is a plain `string[]` whose first two entries are the executable and the script, and every `process.env` value is `string | undefined`, because a variable you ask for may simply not be set. This lesson reads both, shows the compiler forcing you to handle the missing case, and parses a string environment value into the number you actually want."
minutes: 24
objectives:
  - "Read command-line arguments from `process.argv` and skip the first two entries"
  - "Explain why every `process.env` value is typed `string | undefined`"
  - "Narrow or default a possibly-missing environment variable"
  - "Convert a string environment value to a number deliberately"
  - "Reach other `process` facts like `platform` and `version`"
sources:
  - title: "Node.js: process.argv"
    url: https://nodejs.org/api/process.html#processargv
  - title: "Node.js: How to read environment variables"
    url: https://nodejs.org/en/learn/command-line/how-to-read-environment-variables-from-nodejs
  - title: "TypeScript handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
resources:
  - title: "Node.js: util.parseArgs"
    url: https://nodejs.org/api/util.html#utilparseargsconfig
    kind: reference
    note: "Node's built-in argument parser, a typed step up from reading `process.argv` by hand once your flags grow beyond a couple."
  - title: "MDN: Nullish coalescing operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Nullish_coalescing
    kind: reference
    note: "The `??` operator, which supplies a default only when the left side is `null` or `undefined` — the right tool for a possibly-missing environment variable."
---

## The command line in process.argv

When you run `node script.ts build --watch`, Node hands the program its command line as `process.argv`, a `string[]`. The first two entries are fixed: the path to the `node` executable and the path to the script. Your own arguments start at index 2, which is why `slice(2)` is the standard first move:

```console runnable
$ mkdir -p ~/lab/typing-node/proc

$ cd ~/lab/typing-node/proc

$ cat > args.ts <<'EOF'
const args = process.argv.slice(2)
console.log("count:", args.length)
console.log("args:", args.join(", "))
EOF

$ node args.ts build --watch out.js
count: 3
args: build, --watch, out.js
```

`slice(2)` drops the executable and the script path, leaving `["build", "--watch", "out.js"]` — the three things you actually typed. `process.argv` is a plain array of strings, so everything you know about arrays applies: `length`, `includes`, `find`, destructuring. For more than a handful of flags, Node's built-in `util.parseArgs` turns them into a typed object, but the raw array is where it all starts.

```quiz
id: pe-argv-slice
question: "Why does reading command-line arguments usually begin with `process.argv.slice(2)`?"
options:
  - text: "The first two entries are always the `node` executable path and the script path; the user's arguments start at index 2"
    correct: true
  - "`slice(2)` converts the arguments to numbers"
  - "The first two entries are always empty strings"
  - "It removes any `--` flags from the list"
explain: "`process.argv[0]` is the path to `node` and `process.argv[1]` is the path to the script. The arguments the user passed begin at index 2, so `slice(2)` is the idiom for 'just my arguments'."
```

## Every env value might be missing

Environment variables live in `process.env`. The crucial fact is in the type: each value is `string | undefined`, never just `string`. That is honest — you cannot know at compile time whether `PORT` or `API_TOKEN` was set in the shell that launched you. Install the Node types and let the compiler prove it:

```console runnable
$ npm install --save-dev @types/node
```

```console runnable
$ cat > envtype.ts <<'EOF'
const token: string = process.env.API_TOKEN
console.log(token)
EOF

$ tsc --noEmit --types node envtype.ts
envtype.ts(1,7): error TS2322: Type 'string | undefined' is not assignable to type 'string'.
  Type 'undefined' is not assignable to type 'string'.
```

`TS2322` is the compiler refusing to let you treat a maybe-missing value as a definitely-present one. `process.env.API_TOKEN` could be `undefined`, and a `string` variable cannot hold `undefined`, so the assignment is rejected. This is the same `strictNullChecks` discipline from the rest of the course, applied to the outside world: the environment is untrusted input, and the types make you handle its absence.

## Default it or narrow it

Two moves satisfy the compiler, and both are things you would want to do anyway. Supply a default with `??`, or check for presence and narrow. Here is the default:

```console runnable
$ cat > port.ts <<'EOF'
const port: string = process.env.PORT ?? "3000"
console.log("PORT type:", typeof process.env.PORT)
console.log("using port:", port)
EOF

$ node port.ts
PORT type: undefined
using port: 3000
```

With no `PORT` in the environment, `process.env.PORT` is `undefined`, so `??` falls through to `"3000"`. The `??` operator supplies the right side only when the left is `null` or `undefined`, which is exactly the shape of a missing variable. Now set it and run again:

```console runnable
$ PORT=8080 node port.ts
PORT type: string
using port: 8080
```

With `PORT=8080` in front of the command, the variable is present, `typeof` reports `string`, and `??` keeps the real value. After `?? "3000"`, the type of `port` is `string` with no `undefined`, so the compiler is satisfied and your code has a value to use.

```quiz
id: pe-env-undefined
question: "What is the type of `process.env.DATABASE_URL`, and why?"
options:
  - text: "`string | undefined` — a variable may not be set, so the compiler cannot promise a string is there"
    correct: true
  - "`string` — environment variables are always strings"
  - "`any` — the environment is untyped"
  - "`string | null` — an unset variable is `null`"
explain: "Each `process.env` value is typed `string | undefined`. The program cannot know at compile time whether a given variable was set in its environment, so the type includes `undefined` and forces you to handle the missing case."
```

## A string value is still a string

One trap: environment values are *always strings*, even when they look like numbers. `process.env.PORT` is `"8080"`, the text, not `8080` the number. If you need the number, convert it deliberately:

```console runnable
$ cat > numeric.ts <<'EOF'
const raw = process.env.PORT ?? "3000"
const port = Number(raw)
console.log("raw type:", typeof raw)
console.log("port type:", typeof port)
console.log("port + 1:", port + 1)
EOF

$ PORT=8080 node numeric.ts
raw type: string
port type: number
port + 1: 8081
```

`Number(raw)` turns the string `"8080"` into the number `8080`, so `port + 1` is `8081` and not the string concatenation `"80801"`. Reach for `Number()` (or `parseInt`) at the boundary, once, and work with the number after that. Finally, `process` carries more than arguments and environment — `process.platform`, `process.version`, `process.cwd()`, `process.exit(code)` — all typed by `@types/node`, all read the same way.

```mistakes
- **Treating a `process.env` value as a guaranteed `string`.** It is `string | undefined`. Default it with `??` or narrow it with a presence check before use.
- **Forgetting the first two `argv` entries.** `process.argv[0]` and `[1]` are the executable and script paths. Start from `slice(2)`.
- **Using an env value as a number without converting.** `process.env.PORT` is the string `"8080"`. Use `Number()` or `parseInt`, or arithmetic becomes string concatenation.
- **Assuming `??` and `||` behave the same.** `??` defaults only on `null`/`undefined`; `||` also defaults on every falsy value, including the empty string `""`. For an env value where `""` is meaningful, `??` is the correct choice.
```

## Practice

```task
id: pe-greet-arg
title: Greet the first argument
goal: |
  Work in `~/lab/typing-node/proc-practice`. Write `hello.ts` that reads the first command-line argument (after the script) and prints `Hello, <name>!`. If no argument is given, default the name to `world`.

  So `node hello.ts Ada` prints:

  ```
  Hello, Ada!
  ```

  and `node hello.ts` with no argument prints:

  ```
  Hello, world!
  ```
setup: |
  mkdir -p /home/learner/lab/typing-node/proc-practice
hints:
  - 'The first user argument is `process.argv[2]`, which is `string | undefined`.'
  - 'Default it with `?? "world"`.'
  - 'Build the string with a template literal.'
checks:
  - name: It greets a given name
    run: cd /home/learner/lab/typing-node/proc-practice && node hello.ts Ada
    expect: 'Hello, Ada!'
  - name: It defaults to world with no argument
    run: cd /home/learner/lab/typing-node/proc-practice && node hello.ts
    expect: 'Hello, world!'
solution: |
  cd ~/lab/typing-node/proc-practice
  cat > hello.ts <<'EOF'
  const name = process.argv[2] ?? "world"
  console.log(`Hello, ${name}!`)
  EOF
  node hello.ts Ada
  node hello.ts
```

```task
id: pe-env-port
title: Read a numeric port from the environment
goal: |
  Still in `~/lab/typing-node/proc-practice`, write `serve.ts` that reads `process.env.PORT`, defaults it to `"3000"` when unset, converts it to a number, and prints `listening on <n>` where `<n>` is the number plus 0 (i.e. the numeric value).

  So `PORT=8080 node serve.ts` prints:

  ```
  listening on 8080
  ```

  and `node serve.ts` with no `PORT` prints:

  ```
  listening on 3000
  ```
setup: |
  mkdir -p /home/learner/lab/typing-node/proc-practice
hints:
  - 'Default with `process.env.PORT ?? "3000"`, then wrap in `Number(...)`.'
  - 'Print the number, not the raw string — convert first.'
  - 'A template literal makes the line easy.'
checks:
  - name: It reads a set PORT
    run: cd /home/learner/lab/typing-node/proc-practice && PORT=8080 node serve.ts
    expect: 'listening on 8080'
  - name: It defaults PORT when unset
    run: cd /home/learner/lab/typing-node/proc-practice && node serve.ts
    expect: 'listening on 3000'
solution: |
  cd ~/lab/typing-node/proc-practice
  cat > serve.ts <<'EOF'
  const port = Number(process.env.PORT ?? "3000")
  console.log(`listening on ${port}`)
  EOF
  PORT=8080 node serve.ts
  node serve.ts
```
