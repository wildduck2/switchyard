---
id: process-and-env
title: "process and env"
summary: "The `process` global is how a Node program reads the world that it was launched into, with the command-line arguments in `process.argv` and the environment variables in `process.env`. The types are accurate about both. `argv` is a plain `string[]` whose first two entries are the executable and the script, and every `process.env` value is `string | undefined`, because a variable that you ask for may not be set. This lesson reads both, shows the compiler forcing you to handle the missing case and parses a string environment value into the number that you want."
minutes: 24
objectives:
  - "Read command-line arguments from `process.argv` and skip the first two entries"
  - "Explain why every `process.env` value is typed `string | undefined`"
  - "Narrow or default an environment variable that may be missing"
  - "Convert a string environment value to a number on purpose"
  - "Read other `process` facts, such as `platform` and `version`"
sources:
  - title: "Node.js: process.argv"
    url: https://nodejs.org/api/process.html#processargv
  - title: "Node.js: How to Read Environment Variables"
    url: https://nodejs.org/en/learn/command-line/how-to-read-environment-variables-from-nodejs
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
resources:
  - title: "Node.js: util.parseArgs"
    url: https://nodejs.org/api/util.html#utilparseargsconfig
    kind: reference
    note: "The built-in argument parser of Node, a typed step up from reading `process.argv` by hand once you have more than a couple of flags."
  - title: "MDN: Nullish Coalescing Operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Nullish_coalescing
    kind: reference
    note: "The `??` operator, which supplies a default only when the left side is `null` or `undefined`. That makes it the right tool for an environment variable that may be missing."
---

## The command line in process.argv

When you run `node script.ts build --watch`, Node hands the program its command line as `process.argv`, a `string[]`. The first two entries are fixed, the path to the `node` executable and the path to the script. Your own arguments start at index 2, which is why `slice(2)` is the usual first step:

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

`slice(2)` drops the executable and the script path and leaves `["build", "--watch", "out.js"]`, the three things that you typed. So `count` is `3`, and `join` lists them with commas. `process.argv` is a plain array of strings, so everything that you know about arrays applies, such as `length`, `includes`, `find` and destructuring. For more than a handful of flags, the built-in `util.parseArgs` of Node turns them into a typed object, but the raw array is where it all starts.

```quiz
id: pe-argv-slice
question: "Why does reading command-line arguments usually begin with `process.argv.slice(2)`?"
options:
  - text: "Position, because the first two entries are the `node` path and the script path"
    correct: true
  - "Conversion, because `slice(2)` turns the arguments into numbers"
  - "Cleanup, because the first two entries are always empty strings"
  - "Filtering, because it removes any `--` flags from the list"
explain: "`process.argv[0]` is the path to `node`, and `process.argv[1]` is the path to the script. The arguments that the user passed begin at index 2, so `slice(2)` is the idiom for only your own arguments."
```

## Every env value might be missing

Environment variables live in `process.env`. The key fact is in the type. Each value is `string | undefined`, never only `string`, because you cannot know at compile time whether `PORT` or `API_TOKEN` was set in the shell that launched the program. Install the Node types, and let the compiler show it:

```console runnable
$ npm install --save-dev @types/node
```

If an earlier lesson already installed it, npm prints `up to date` where the Node types lesson showed `added 2 packages`, and the rest of its output is the same.

```console runnable
$ cat > envtype.ts <<'EOF'
const token: string = process.env.API_TOKEN
console.log(token)
EOF

$ tsc --noEmit --types node envtype.ts
envtype.ts(1,7): error TS2322: Type 'string | undefined' is not assignable to type 'string'.
  Type 'undefined' is not assignable to type 'string'.
```

The error at (1,7) points at `token`, the variable that receives the value. `TS2322` means that the compiler refuses to let you treat a value that may be missing as one that is always there. `process.env.API_TOKEN` could be `undefined`, and a `string` variable cannot hold `undefined`, so the assignment is rejected. This is the same `strictNullChecks` rule as in the rest of the course, applied to the outside world. The environment is untrusted input, and the types make you handle its absence.

## Default it or narrow it

Two changes satisfy the compiler, and you would want either one anyway. Supply a default with `??`, or check that the value is there and narrow. The default comes first:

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

With no `PORT` in the environment, `process.env.PORT` is `undefined`, so `typeof` prints `undefined` and `??` falls through to `"3000"`. The `??` operator supplies the right side only when the left is `null` or `undefined`, which is what a missing variable is. Now set it, and run again:

```console runnable
$ PORT=8080 node port.ts
PORT type: string
using port: 8080
```

With `PORT=8080` in front of the command, the variable is present, so `typeof` reports `string` and `??` keeps the real value. After `?? "3000"`, the type of `port` is `string` with no `undefined`, so the compiler is satisfied and your code has a value to use. To narrow instead, read the value into a `const` and throw when it is `undefined`. After that check, the compiler types the `const` as a `string`.

```quiz
id: pe-env-undefined
question: "What is the type of `process.env.DATABASE_URL`, and why?"
options:
  - text: "`string | undefined`, because a variable may not be set"
    correct: true
  - "`string`, because environment variables are always strings"
  - "`any`, because the environment is untyped"
  - "`string | null`, because an unset variable is `null`"
explain: "Each `process.env` value is typed `string | undefined`. The program cannot know at compile time whether a given variable was set in its environment, so the type includes `undefined` and forces you to handle the missing case."
```

## A string value is still a string

Environment values are always strings, even when they look like numbers. `process.env.PORT` is `"8080"`, the text, not the number `8080`. If you need the number, convert it on purpose:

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

`raw` is a `string`, and `port` is a `number`. `Number(raw)` turns the string `"8080"` into the number `8080`, so `port + 1` is `8081` and not the string concatenation `"80801"`. Use `Number()` or `parseInt` once, at the boundary, and work with the number after that. `process` also carries more than arguments and the environment, such as `process.platform`, `process.version`, `process.cwd()` and `process.exit(code)`, all typed by `@types/node` and all read the same way.

```mistakes
- **Treating a `process.env` value as a guaranteed `string`.** It is `string | undefined`. Default it with `??` or narrow it with a presence check before use.
- **Forgetting the first two `argv` entries.** `process.argv[0]` and `[1]` are the executable and script paths. Start from `slice(2)`.
- **Using an env value as a number without converting.** `process.env.PORT` is the string `"8080"`. Use `Number()` or `parseInt`, or arithmetic becomes string concatenation.
- **Assuming that `??` and `||` behave the same.** `??` defaults only on `null` and `undefined`, and `||` also defaults on every falsy value, including the empty string `""`. For an env value where `""` means something, `??` is the correct choice.
```

## Practice

```task
id: pe-greet-arg
title: Greet the first argument
goal: |
  Work in `~/lab/typing-node/proc-practice`. Write `hello.ts` that reads the first command-line argument after the script and prints `Hello, <name>!`. If no argument is given, the name defaults to `world`.

  One check runs `node hello.ts Ada`, which must print exactly:

  ```
  Hello, Ada!
  ```

  Another runs `node hello.ts` with no argument, which must print exactly:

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
  Work in `~/lab/typing-node/proc-practice`. Write `serve.ts` that reads `process.env.PORT`, defaults it to `"3000"` when it is unset, converts it to a number and prints `listening on` with the number.

  One check runs `PORT=8080 node serve.ts`, which must print exactly:

  ```
  listening on 8080
  ```

  Another runs `node serve.ts` with no `PORT`, which must print exactly:

  ```
  listening on 3000
  ```
setup: |
  mkdir -p /home/learner/lab/typing-node/proc-practice
hints:
  - 'Default with `process.env.PORT ?? "3000"`, and then wrap it in `Number(...)`.'
  - 'Convert first, so that you print the number and not the raw string.'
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
