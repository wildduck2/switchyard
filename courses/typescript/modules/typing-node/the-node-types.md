---
id: the-node-types
title: "The Node types"
summary: "Node's globals — `process`, `Buffer`, `__dirname` — and its built-in modules are not part of the language, so the compiler does not know them until you install `@types/node`; and in TypeScript 7 installing the package is only half the job, because the default `types` list is empty and you must name `node` in it before the globals resolve. This lesson walks the exact two-step the compiler tells you to take, shows that `node` runs a `.ts` file by stripping types rather than checking them, and sets the `lib`, `module` and `moduleResolution` that Node code wants."
minutes: 26
objectives:
  - "Explain why `process` and `Buffer` raise `TS2591` without `@types/node`"
  - "Install `@types/node` and add `node` to the `types` list to resolve the globals"
  - "Know that `node file.ts` strips types and does not type-check"
  - "Set `module`, `moduleResolution` and `lib` for Node code"
  - "Recognise that stripping rejects enums and other non-erasable syntax"
sources:
  - title: "Node.js: Running TypeScript natively"
    url: https://nodejs.org/en/learn/typescript/run-natively
  - title: "TypeScript: the types compiler option"
    url: https://www.typescriptlang.org/tsconfig/#types
  - title: "DefinitelyTyped: @types/node"
    url: https://www.npmjs.com/package/@types/node
resources:
  - title: "Node.js API: Modules: TypeScript"
    url: https://nodejs.org/api/typescript.html
    kind: reference
    note: "Node's own reference for how it loads a `.ts` file: type stripping, the syntax it refuses, and the flags that change the behaviour."
  - title: "TypeScript handbook: typeRoots and types"
    url: https://www.typescriptlang.org/docs/handbook/tsconfig-json.html#types-typeroots-and-types
    kind: docs
    note: "How the compiler decides which ambient type packages to include. The background for why an installed `@types/node` still needs naming in `types`."
---

## process is not part of the language

Everything you have typed so far has been the language itself and, in the last part, the DOM. Node adds its own globals — `process`, `Buffer`, `__dirname`, `setImmediate` — and its own module library (`node:fs`, `node:path`, `node:stream`). None of that is JavaScript the language; it is the Node runtime. So the compiler, which ships with the language and the DOM but nothing else, does not know any of it. Write `process` and ask `tsc`:

```console runnable
$ mkdir -p ~/lab/typing-node/node-types

$ cd ~/lab/typing-node/node-types

$ cat > argc.ts <<'EOF'
console.log(process.argv.length > 0)
EOF

$ tsc --noEmit argc.ts
argc.ts(1,13): error TS2591: Cannot find name 'process'. Do you need to install type definitions for node? Try `npm i --save-dev @types/node` and then add 'node' to the types field in your tsconfig.
```

`TS2591` is the compiler telling you a Node global is unknown, and — unusually — the message spells out the exact fix, in two parts. Read it closely: *install `@types/node`*, **and then** *add `node` to the `types` field*. Both halves matter, and the second is the one people miss.

## Step one: install the types

`@types/node` is the community-maintained declaration package for the whole Node API, published on DefinitelyTyped. Install it as a dev dependency:

```console runnable
$ npm install --save-dev @types/node
```

Now the declarations are in `node_modules/@types/node`. You might expect the error to be gone — but ask again:

```console runnable
$ tsc --noEmit argc.ts
argc.ts(1,13): error TS2591: Cannot find name 'process'. Do you need to install type definitions for node? Try `npm i --save-dev @types/node` and then add 'node' to the types field in your tsconfig.
```

Still `TS2591`. The package is installed, but the compiler is not reading it. That is the TypeScript 7 behaviour the message warned you about.

## Step two: name node in types

Older TypeScript automatically pulled in *every* package under `node_modules/@types`. That was convenient and occasionally surprising — a stray `@types/something` could inject globals you never asked for. Modern TypeScript defaults the `types` list to **empty**, so no ambient `@types` package is included unless you name it. You name it on the command line with `--types`:

```console runnable
$ tsc --noEmit --types node argc.ts

$ echo "exit $?"
exit 0
```

Clean. With `node` in the `types` list, the compiler loads `@types/node`, so `process` is known and the file type-checks. In a real project you would not pass `--types` every time; you would put it in `tsconfig.json`:

```console runnable
$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "noEmit": true,
    "types": ["node"]
  }
}
EOF

$ tsc

$ echo "exit $?"
exit 0
```

With `tsconfig.json` present, a bare `tsc` reads it, sees `types: ["node"]`, and the project type-checks against the Node declarations. This is the normal setup for a Node project: install `@types/node`, add `"node"` to `types`.

```quiz
id: nt-two-step
question: "You install `@types/node` but `tsc` still reports `Cannot find name 'process'`. What is missing?"
options:
  - text: "`node` must be added to the `types` list — TypeScript 7 defaults it to empty, so installed `@types` packages are not auto-included"
    correct: true
  - "Nothing — the error will disappear after a restart"
  - "You must `import process from \"process\"` first"
  - "`@types/node` only works with CommonJS, not ESM"
explain: "Modern TypeScript defaults `types` to an empty list, so even an installed `@types/node` is ignored until you name `node` in `types` (via `--types node` or the `tsconfig.json` `types` field). The `TS2591` message states both steps."
```

## node runs a .ts file by stripping, not checking

The compiler is one half of the toolchain; the runtime is the other. Modern Node runs a `.ts` file directly — no build step:

```console runnable
$ node argc.ts
true
```

It worked even back when `tsc` was still erroring, which tells you something important: **`node` does not type-check.** It *strips* the type annotations and runs the remaining JavaScript. Type errors — a wrong argument, a misspelled property — sail straight through `node`; only `tsc` catches them. The two tools have different jobs: `tsc` checks types, `node` runs code. You want both.

Because Node only strips types, it can only handle syntax that *erases* cleanly to nothing. Most TypeScript does — annotations, `interface`, `type`, `as`. A few constructs do not, because they emit real runtime code, and Node refuses them:

```console
$ cat > color.ts <<'EOF'
enum Color { Red, Green }
console.log(Color.Red)
EOF

$ node color.ts
color.ts:1
enum Color { Red, Green }
^^^^^^^^^^^^^^^^^^^^^^^^^

SyntaxError [ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX]: TypeScript enum is not supported in strip-only mode
```

`ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX` is Node saying "this is not just a type I can erase." An `enum` compiles to a runtime object, so stripping cannot handle it; the same goes for namespaces with runtime bodies and constructor parameter properties. When you need those, compile with `tsc` first and run the emitted `.js`, or use the `tsx` loader, which transforms rather than strips. For plain typed code — which is almost all of it — `node file.ts` is all you need.

```quiz
id: nt-strip
question: "What does `node file.ts` do with the type annotations in the file?"
options:
  - text: "It strips them and runs the remaining JavaScript, without type-checking"
    correct: true
  - "It type-checks the file and refuses to run if there is an error"
  - "It calls `tsc` internally and runs the output"
  - "It leaves the annotations in and ignores them at runtime"
explain: "Node removes the type syntax and runs the JavaScript underneath; it never type-checks. That is why a type error runs anyway under `node` but is caught by `tsc`, and why non-erasable syntax like `enum` throws `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX`."
```

## lib, module and moduleResolution for Node

Two more settings make the compiler model Node correctly. First, `lib`. The default library includes the DOM, which Node does not have — harmless for type-checking, but if you want the compiler to stop you from reaching for a browser-only global in server code, drop it by setting `lib` to just the language level, for example `"lib": ["es2024"]`. Second, `module` and `moduleResolution`. Node resolves modules its own way — reading `package.json`, honouring the `exports` field, requiring file extensions in ESM — and the setting that matches it is `nodenext`:

```console runnable
$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "module": "nodenext",
    "moduleResolution": "nodenext",
    "types": ["node"],
    "noEmit": true
  }
}
EOF

$ tsc

$ echo "exit $?"
exit 0
```

`nodenext` tells the compiler to resolve imports exactly as a current Node would, so what type-checks is what will run. The next lesson, [[module-resolution]], goes into the resolution modes in depth; for now, `nodenext` is the right default for a Node project, and `"types": ["node"]` is what switches the Node globals on.

```mistakes
- **Installing `@types/node` and expecting the globals to appear.** In TypeScript 7 the `types` list defaults to empty. You must add `"node"` to `types` (or pass `--types node`) or the package is ignored.
- **Thinking `node file.ts` type-checks.** It strips types and runs; it never checks. Run `tsc --noEmit` in your scripts to actually catch type errors.
- **Using an `enum` or parameter properties in a file you run with bare `node`.** Those do not erase cleanly and throw `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX`. Compile with `tsc` first, or use `tsx`.
- **Leaving the DOM in `lib` for server code.** It is harmless for checking but lets browser-only globals slip in. Set `lib` to the language level alone when you want the compiler to guard against them.
```

## Practice

```task
id: nt-resolve-process
title: Make the Node globals resolve
goal: |
  Work in `~/lab/typing-node/node-types`. Write `info.ts` that prints `process.platform` and the Node version from `process.version`, like:

  ```
  platform: <something>
  node: <something>
  ```

  The point is to make it *type-check*: install `@types/node` and configure the compiler so `tsc --noEmit --types node info.ts` passes. Confirm the file both type-checks clean and runs.
setup: |
  mkdir -p /home/learner/lab/typing-node/node-types
  cd /home/learner/lab/typing-node/node-types
  npm install --save-dev --no-fund --no-audit @types/node >/dev/null 2>&1
hints:
  - 'Read `process.platform` and `process.version`, both strings.'
  - 'Type-check with `tsc --noEmit --types node info.ts` — the `--types node` is what loads `@types/node`.'
  - 'Run it with `node info.ts`.'
checks:
  - name: It type-checks against the Node types
    run: cd /home/learner/lab/typing-node/node-types && tsc --noEmit --types node info.ts && echo ok
    expect: ok
  - name: It prints a platform and node line
    run: cd /home/learner/lab/typing-node/node-types && node info.ts | grep -c ':'
    expect: '2'
solution: |
  cd ~/lab/typing-node/node-types
  npm install --save-dev @types/node
  cat > info.ts <<'EOF'
  console.log("platform:", process.platform)
  console.log("node:", process.version)
  EOF
  tsc --noEmit --types node info.ts && echo ok
  node info.ts
```

```task
id: nt-strip-limit
title: Watch the stripper refuse an enum
goal: |
  Still in `~/lab/typing-node/node-types`, write `kinds.ts` containing a TypeScript `enum` (any two members) and a `console.log` of one member. Confirm that `node kinds.ts` refuses it — the run must fail, printing the `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX` error, because an `enum` is not erasable syntax.

  Capture the failure: run it so that a line mentioning `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX` appears.
setup: |
  mkdir -p /home/learner/lab/typing-node/node-types
hints:
  - 'Write `enum Direction { Up, Down }` and `console.log(Direction.Up)`.'
  - 'Node strips types; an `enum` emits a runtime object, so it cannot be stripped.'
  - 'Redirect stderr into the pipe to see the error: `node kinds.ts 2>&1`.'
checks:
  - name: node refuses the enum with the strip-mode error
    run: cd /home/learner/lab/typing-node/node-types && node kinds.ts 2>&1 | grep -q ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX && echo ok
    expect: ok
solution: |
  cd ~/lab/typing-node/node-types
  cat > kinds.ts <<'EOF'
  enum Direction { Up, Down }
  console.log(Direction.Up)
  EOF
  node kinds.ts 2>&1 | grep ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX
```
