---
id: the-node-types
title: "The Node types"
summary: "The globals of Node, such as `process`, `Buffer` and `__dirname`, and its built-in modules are not part of the language, so the compiler does not know them until you install `@types/node`. In TypeScript 7, installing the package is only half the job. The default `types` list is empty, so you must name `node` in it before the globals resolve. This lesson walks through the two steps that the compiler tells you to take, shows that `node` runs a `.ts` file by stripping types rather than checking them and sets the `lib`, `module` and `moduleResolution` that Node code wants."
minutes: 26
objectives:
  - "Explain why `process` and `Buffer` raise `TS2591` without `@types/node`"
  - "Install `@types/node` and add `node` to the `types` list to resolve the globals"
  - "Know that `node file.ts` strips types and does not type-check"
  - "Set `module`, `moduleResolution` and `lib` for Node code"
  - "Recognize that stripping rejects an `enum` and other syntax that cannot be erased"
sources:
  - title: "Node.js: Running TypeScript Natively"
    url: https://nodejs.org/en/learn/typescript/run-natively
  - title: "TSConfig Reference: types"
    url: https://www.typescriptlang.org/tsconfig/#types
  - title: "DefinitelyTyped: @types/node"
    url: https://www.npmjs.com/package/@types/node
resources:
  - title: "Node.js API: Modules: TypeScript"
    url: https://nodejs.org/api/typescript.html
    kind: reference
    note: "The Node reference for how it loads a `.ts` file, covering type stripping, the syntax that it refuses and the flags that change the behavior."
  - title: "TypeScript Handbook: typeRoots and types"
    url: https://www.typescriptlang.org/docs/handbook/tsconfig-json.html#types-typeroots-and-types
    kind: docs
    note: "How the compiler decides which ambient type packages to include. It explains why an installed `@types/node` still needs naming in `types`."
---

## process is not part of the language

Everything that you have typed so far has been the language itself and, in the last part, the DOM. Node adds its own globals, such as `process`, `Buffer`, `__dirname` and `setImmediate`, and its own module library, such as `node:fs`, `node:path` and `node:stream`. None of that is part of JavaScript the language. It belongs to the Node runtime. So the compiler, which ships with the language and the DOM but nothing else, does not know any of it. Write `process` and ask `tsc`:

```console runnable
$ mkdir -p ~/lab/typing-node/node-types

$ cd ~/lab/typing-node/node-types

$ cat > argc.ts <<'EOF'
console.log(process.argv.length > 0)
EOF

$ tsc --noEmit argc.ts
argc.ts(1,13): error TS2591: Cannot find name 'process'. Do you need to install type definitions for node? Try `npm i --save-dev @types/node` and then add 'node' to the types field in your tsconfig.
```

The position (1,13) is line 1, column 13, where `process` starts. `TS2591` is the error for a Node global that the compiler does not know, and unusually, the message spells out the fix in two parts. First install `@types/node`, and then add `node` to the `types` field. Both parts matter, and the second is the one that people miss.

## Step one: install the types

`@types/node` is the community-maintained declaration package for the whole Node API, published on DefinitelyTyped. Install it as a dev dependency:

```console runnable
$ npm install --save-dev @types/node

added 2 packages, and audited 3 packages in 548ms

found 0 vulnerabilities
```

npm prints that it added two packages, `@types/node` and the `undici-types` package that it depends on, and that its audit found no known vulnerabilities. The time varies from run to run. npm looks upward for the nearest `package.json`, and the lab keeps an empty one at `~/lab/package.json`. So the install records `@types/node` there as a dev dependency and puts the declarations in `~/lab/node_modules/@types/node`, where every folder under `~/lab` can see them. You might expect the error to be gone, but ask again:

```console runnable
$ tsc --noEmit argc.ts
argc.ts(1,13): error TS2591: Cannot find name 'process'. Do you need to install type definitions for node? Try `npm i --save-dev @types/node` and then add 'node' to the types field in your tsconfig.
```

It is still `TS2591` at the same position. The package is installed, but the compiler is not reading it, which is the TypeScript 7 behavior that the message warned you about.

## Step two: name node in types

Older TypeScript pulled in every package under `node_modules/@types` on its own. That was convenient and sometimes surprising, because a stray `@types/something` could add globals that you never asked for. Modern TypeScript defaults the `types` list to empty, so no ambient `@types` package is included unless you name it. You name it on the command line with `--types`:

```console runnable
$ tsc --noEmit --types node argc.ts

$ echo "exit $?"
exit 0
```

`tsc` prints nothing, and `echo` prints `exit 0`. With `node` in the `types` list, the compiler loads `@types/node`, so `process` is known and the file type-checks. In a real project, you would not pass `--types` every time. You would put it in `tsconfig.json`:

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

`tsc` prints nothing again, and `echo` prints `exit 0`. With `tsconfig.json` present, a bare `tsc` reads it, sees `types: ["node"]` and type-checks the project against the Node declarations. This is the normal setup for a Node project. Install `@types/node`, and add `"node"` to `types`.

```quiz
id: nt-two-step
question: "You install `@types/node` but `tsc` still reports `Cannot find name 'process'`. What is missing?"
options:
  - text: "`node` in the `types` list, because TypeScript 7 defaults it to empty and skips installed `@types` packages"
    correct: true
  - "Nothing, because the error goes away after a restart"
  - "An `import process from \"process\"` line, because globals must be imported"
  - "A CommonJS project, because `@types/node` does not work with ESM"
explain: "Modern TypeScript defaults `types` to an empty list, so even an installed `@types/node` is ignored until you name `node` in `types`, with `--types node` or with the `types` field of `tsconfig.json`. The `TS2591` message states both steps."
```

## node runs a .ts file by stripping, not checking

The compiler is one half of the toolchain, and the runtime is the other. Modern Node runs a `.ts` file directly, with no build step:

```console runnable
$ node argc.ts
true
```

It prints `true`, because `process.argv` holds the path of Node and the path of the script. This would have worked even while `tsc` was still reporting `TS2591`, because `node` does not type-check. It strips the type annotations and runs the JavaScript that remains. Type errors, such as a wrong argument or a misspelled property, go straight through `node`, and only `tsc` catches them. `tsc` checks types and `node` runs code, and you want both.

Because Node only strips types, it can handle only syntax that erases cleanly to nothing. Most TypeScript does, such as annotations, `interface`, `type` and `as`. A few constructs do not, because they emit real runtime code, and Node refuses them:

```console
$ cat > color.ts <<'EOF'
enum Color { Red, Green }
console.log(Color.Red)
EOF

$ node color.ts
file:///home/learner/lab/typing-node/node-types/color.ts:1
enum Color { Red, Green }
^^^^^^^^^^^^^^^^^^^^^^^^^
console.log(Color.Red)

SyntaxError [ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX]: TypeScript enum is not supported in strip-only mode
    at parseTypeScript (node:internal/modules/typescript:68:40)
    at processTypeScriptCode (node:internal/modules/typescript:146:42)
    at stripTypeScriptModuleTypes (node:internal/modules/typescript:215:22)
    at Module._compile (node:internal/modules/cjs/loader:1883:15)
    at Object..js (node:internal/modules/cjs/loader:2060:10)
    at Module.load (node:internal/modules/cjs/loader:1651:32)
    at Module._load (node:internal/modules/cjs/loader:1443:12)
    at wrapModuleLoad (node:internal/modules/cjs/loader:261:19)
    at Module.executeUserEntryPoint [as runMain] (node:internal/modules/run_main:154:5)
    at node:internal/main/run_main_module:33:47 {
  code: 'ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX'
}

Node.js v24.22.2
```

Node prints the file URL and the line where it stopped, then the source with carets under the `enum`, followed by the next line of the file. Then comes the `SyntaxError`. The `at` lines are the stack inside the module loader of Node, where the stripping happens. The `code` field repeats the error code for a program that catches it, and the last line names the Node version. `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX` means that the file holds syntax that is more than a type to erase. An `enum` compiles to a runtime object, so stripping cannot handle it, and the same goes for namespaces with runtime bodies and for constructor parameter properties. When you need those, compile with `tsc` first and run the emitted `.js`, or use `tsx`, which transforms the code rather than stripping it. For plain typed code, which is almost all of it, `node file.ts` is all you need.

```quiz
id: nt-strip
question: "What does `node file.ts` do with the type annotations in the file?"
options:
  - text: "It strips them and runs the rest, because `node` does not type-check"
    correct: true
  - "It checks them, because `node` refuses to run a file with a type error"
  - "It passes them to `tsc`, because `node` runs the compiled output"
  - "It keeps them, because the runtime ignores annotations"
explain: "Node removes the type syntax and runs the JavaScript underneath, and it never type-checks. That is why a type error runs anyway under `node` but is caught by `tsc`, and why syntax that cannot be erased, such as `enum`, throws `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX`."
```

## lib, module and moduleResolution for Node

Two more settings make the compiler model Node correctly. The first is `lib`. The default library includes the DOM, which Node does not have. That does no harm to type-checking, but you may want the compiler to stop you from using a browser global in server code. Then drop the DOM by setting `lib` to the language level alone, such as `"lib": ["es2024"]`. The second is `module` with `moduleResolution`. Node resolves modules its own way. It reads `package.json`, respects the `exports` field and requires file extensions in ESM, and the setting that matches it is `nodenext`:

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

`tsc` prints nothing, and `echo` prints `exit 0`. `nodenext` tells the compiler to resolve imports the way a current Node does, so what type-checks is what runs. [[module-resolution]] covers the resolution modes in depth. For now, `nodenext` is the right default for a Node project, and `"types": ["node"]` is what turns the Node globals on.

```mistakes
- **Installing `@types/node` and expecting the globals to appear.** In TypeScript 7, the `types` list defaults to empty. Add `"node"` to `types` or pass `--types node`, or the package is ignored.
- **Thinking that `node file.ts` type-checks.** It strips types and runs the code, and it never checks. Run `tsc --noEmit` in your scripts to catch type errors.
- **Using an `enum` or parameter properties in a file that you run with bare `node`.** Those do not erase cleanly and throw `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX`. Compile with `tsc` first, or use `tsx`.
- **Leaving the DOM in `lib` for server code.** It does no harm to checking, but it lets browser globals slip in. Set `lib` to the language level alone when you want the compiler to guard against them.
```

## Practice

```task
id: nt-resolve-process
title: Make the Node globals resolve
goal: |
  Work in `~/lab/typing-node/node-types`. Write `info.ts` that prints `process.platform` and the Node version from `process.version`, in two lines such as these:

  ```
  platform: <something>
  node: <something>
  ```

  The setup installs `@types/node`, and `--types node` on the command line makes the compiler load it.

  One check runs `tsc --noEmit --types node info.ts`, which must report no errors. Another runs `node info.ts` and counts the lines that contain a colon, which must be `2`.
setup: |
  mkdir -p /home/learner/lab/typing-node/node-types
  cd /home/learner/lab/typing-node/node-types
  npm install --save-dev --no-fund --no-audit @types/node >/dev/null 2>&1
hints:
  - 'Read `process.platform` and `process.version`, both strings.'
  - 'Type-check with `tsc --noEmit --types node info.ts`. The `--types node` part is what loads `@types/node`.'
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
  Work in `~/lab/typing-node/node-types`. Write `kinds.ts` with a TypeScript `enum` of any two members and a `console.log` of one member. `node kinds.ts` must refuse it with the `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX` error, because an `enum` is not syntax that can be erased.

  One check runs `node kinds.ts 2>&1` and looks for `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX` in its output.
setup: |
  mkdir -p /home/learner/lab/typing-node/node-types
hints:
  - 'Write `enum Direction { Up, Down }` and `console.log(Direction.Up)`.'
  - 'Node strips types, and an `enum` emits a runtime object, so it cannot be stripped.'
  - 'The error goes to stderr, so redirect it into the pipe with `node kinds.ts 2>&1`.'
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
