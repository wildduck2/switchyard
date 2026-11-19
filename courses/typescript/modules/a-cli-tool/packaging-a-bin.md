---
id: packaging-a-bin
title: "Packaging a bin"
summary: "A tool people install runs by its name, `todo`, not as `node cli.ts`. That takes three things. A shebang tells the kernel to run the file with Node. A `bin` field in `package.json` makes `npm install` put a `todo` command on the PATH. The third step surprises everyone, a real JavaScript build. Node refuses to strip types from files under `node_modules`, so a published `.ts` entry throws `ERR_UNSUPPORTED_NODE_MODULES_TYPE_STRIPPING`. This lesson hits that wall on purpose, then fixes it by compiling to `dist/` with `tsc` and `rewriteRelativeImportExtensions`, so the emitted imports point at the `.js` files."
minutes: 27
objectives:
  - "Add a `#!/usr/bin/env node` shebang and the executable bit so the file runs on its own"
  - "Expose a command with the `bin` field in `package.json`"
  - "Explain why a published `.ts` entry throws `ERR_UNSUPPORTED_NODE_MODULES_TYPE_STRIPPING`"
  - "Compile to `dist/` with `tsc`, rewriting `.ts` import specifiers to `.js`"
  - "Point `bin` at the built `.js` and control what ships with the `files` field"
sources:
  - title: "npm Docs: package.json (bin)"
    url: https://docs.npmjs.com/cli/v10/configuring-npm/package-json#bin
  - title: "Node.js: Modules: TypeScript"
    url: https://nodejs.org/api/typescript.html
  - title: "TypeScript: rewriteRelativeImportExtensions"
    url: https://www.typescriptlang.org/tsconfig/#rewriteRelativeImportExtensions
resources:
  - title: "npm Docs: package.json (files)"
    url: https://docs.npmjs.com/cli/v10/configuring-npm/package-json#files
    kind: reference
    note: "The allowlist that decides which files go into the published tarball. This lesson ships only `dist`."
  - title: "TypeScript: the outDir compiler option"
    url: https://www.typescriptlang.org/tsconfig/#outDir
    kind: docs
    note: "Where `tsc` writes the emitted JavaScript. The build in this lesson sends it to `dist`."
---

## From "node cli.ts" to "todo"

You have run the tool as `node cli.ts` all along. Nobody installs a tool to type that. An installed command-line tool runs by name, as in `todo add "buy milk"`, and getting there takes three things. The file must say how to run itself, which is the job of a shebang. `package.json` must register the command in its `bin` field. The package must contain real JavaScript, not TypeScript source. The first two are easy. The third is where almost everyone trips, so this lesson walks into the trap on purpose and then climbs out.

Rebuild the finished tool from the last four lessons, so this lesson stands on its own.

```console runnable
$ cd ~/lab/a-cli-tool

$ cat > store.ts <<'EOF'
import { readFileSync, writeFileSync } from "node:fs"

export interface Task {
  id: number
  text: string
  done: boolean
}

export function load(file: string): Task[] {
  let text: string
  try {
    text = readFileSync(file, "utf8")
  } catch {
    // No file yet means a first run, so start with an empty list.
    return []
  }
  return JSON.parse(text) as Task[]
}

export function save(file: string, tasks: Task[]): void {
  writeFileSync(file, JSON.stringify(tasks, null, 2) + "\n")
}
EOF

$ cat > commands.ts <<'EOF'
import type { Task } from "./store.ts"

export type Command =
  | { kind: "add"; text: string }
  | { kind: "list"; all: boolean }
  | { kind: "done"; id: number }

export interface Result {
  tasks: Task[]
  output: string
}

export function run(cmd: Command, tasks: Task[]): Result {
  switch (cmd.kind) {
    case "add": {
      const id = tasks.length === 0 ? 1 : Math.max(...tasks.map((t) => t.id)) + 1
      return { tasks: [...tasks, { id, text: cmd.text, done: false }], output: `added #${id}: ${cmd.text}` }
    }
    case "list": {
      const shown = cmd.all ? tasks : tasks.filter((t) => !t.done)
      const lines = shown.map((t) => `${t.done ? "x" : " "} #${t.id} ${t.text}`)
      return { tasks, output: lines.join("\n") || "(no tasks)" }
    }
    case "done": {
      return { tasks: tasks.map((t) => (t.id === cmd.id ? { ...t, done: true } : t)), output: `completed #${cmd.id}` }
    }
    default: {
      const exhaustive: never = cmd
      throw new Error(`unknown command: ${JSON.stringify(exhaustive)}`)
    }
  }
}
EOF

$ cat > errors.ts <<'EOF'
export type CliError =
  | { code: "usage"; message: string }
  | { code: "notFound"; message: string }

const EXIT: Record<CliError["code"], number> = {
  usage: 2,
  notFound: 3,
}

export function exitCodeFor(code: CliError["code"]): number {
  return EXIT[code]
}
EOF

$ cat > cli.ts <<'EOF'
#!/usr/bin/env node
import { parseArgs } from "node:util"
import { load, save } from "./store.ts"
import { run, type Command } from "./commands.ts"
import { exitCodeFor, type CliError } from "./errors.ts"

type Parsed =
  | { ok: true; cmd: Command; file: string; json: boolean }
  | { ok: false; error: CliError }

export function parse(argv: string[]): Parsed {
  let values
  let positionals
  try {
    const result = parseArgs({
      args: argv,
      allowPositionals: true,
      options: {
        all: { type: "boolean", short: "a", default: false },
        file: { type: "string", short: "f", default: "todos.json" },
        json: { type: "boolean", default: false },
      },
    })
    values = result.values
    positionals = result.positionals
  } catch (err) {
    return { ok: false, error: { code: "usage", message: (err as Error).message } }
  }

  const [name, ...rest] = positionals
  switch (name) {
    case "add": {
      const text = rest.join(" ")
      if (text === "") return { ok: false, error: { code: "usage", message: "add needs some text" } }
      return { ok: true, cmd: { kind: "add", text }, file: values.file, json: values.json }
    }
    case "list":
      return { ok: true, cmd: { kind: "list", all: values.all }, file: values.file, json: values.json }
    case "done": {
      const id = Number(rest[0])
      if (!Number.isInteger(id)) return { ok: false, error: { code: "usage", message: "done needs a numeric id" } }
      return { ok: true, cmd: { kind: "done", id }, file: values.file, json: values.json }
    }
    case undefined:
      return { ok: false, error: { code: "usage", message: "no command given" } }
    default:
      return { ok: false, error: { code: "usage", message: `unknown command: ${name}` } }
  }
}

function fail(error: CliError): number {
  process.stderr.write(`todo: ${error.message}\n`)
  return exitCodeFor(error.code)
}

export function main(argv: string[]): number {
  const parsed = parse(argv)
  if (!parsed.ok) return fail(parsed.error)

  const { cmd } = parsed
  const tasks = load(parsed.file)
  if (cmd.kind === "done" && !tasks.some((t) => t.id === cmd.id)) {
    return fail({ code: "notFound", message: `no task #${cmd.id}` })
  }

  const result = run(cmd, tasks)
  if (cmd.kind !== "list") save(parsed.file, result.tasks)

  if (parsed.json) {
    process.stdout.write(JSON.stringify(result.tasks) + "\n")
  } else {
    process.stdout.write(result.output + "\n")
  }
  return 0
}

if (import.meta.main) {
  process.exitCode = main(process.argv.slice(2))
}
EOF
```

These commands print nothing. The four files are the same as at the end of the last lesson.

## The shebang and the executable bit

Look at the first line of `cli.ts`, `#!/usr/bin/env node`. That is a shebang. When the kernel is asked to run a file whose first two bytes are `#!`, it runs the program named on that line and passes it the path of the file. `#!/usr/bin/env node` asks `env` to find `node` on the PATH, so the line works wherever the user installed Node. Node skips a shebang line when it loads a `.ts` or `.js` file, so the same line is an instruction for the kernel and harmless to the runtime.

The kernel runs a file only if it has the executable bit. Set it with `chmod +x`, and the file runs on its own with no `node` in front.

```console runnable
$ cd ~/lab/a-cli-tool

$ chmod +x cli.ts

$ test -x cli.ts && echo "cli.ts is executable"
cli.ts is executable

$ rm -f tasks.json

$ ./cli.ts --file tasks.json add "ship it"
added #1: ship it
```

`chmod +x` prints nothing. `test -x` succeeds only for a file you may execute, so the `echo` after `&&` ran. `rm -f` cleared the task list left from the last lesson and printed nothing. Then `./cli.ts` ran as a program. The kernel read the shebang, started `node` with the path of `cli.ts`, and Node stripped the types and ran it. That is already pleasant during development. But running it from your project folder is not the same as installing it and running it anywhere, and the gap between the two is the rest of this lesson.

```quiz
id: pb-shebang
question: "What does the `#!/usr/bin/env node` line do?"
options:
  - text: "It tells the kernel to run the file with the `node` found on the PATH when the file is executed directly, because the kernel reads a first line that starts with `#!`"
    correct: true
  - "It imports the `node` module, because `env` loads packages"
  - "It enables type stripping, because it is a TypeScript directive"
  - "It makes the file executable, because it sets the permission bits"
explain: "A shebang is a kernel convention. The first line, starting with `#!`, names the interpreter to run the file with, and `#!/usr/bin/env node` finds `node` through the PATH. The executable bit from `chmod +x` is separate, and it is what lets the kernel try to execute the file at all. Node skips the line when it loads the file."
```

## The trap: you cannot ship the .ts

The `bin` field of `package.json` maps a command name to a file. The obvious move is to point it straight at `cli.ts` and ship the source, since Node runs `.ts` directly now. Try it, and watch it fail once the package is installed.

```console runnable
$ cd ~/lab/a-cli-tool

$ cat > package.json <<'EOF'
{
  "name": "switchyard-todo",
  "version": "1.0.0",
  "type": "module",
  "bin": { "todo": "cli.ts" },
  "files": ["cli.ts", "commands.ts", "store.ts", "errors.ts"]
}
EOF
```

These commands print nothing. The new `package.json` names the package `switchyard-todo`, keeps `"type": "module"` so the files load as ES modules, maps the command `todo` to `cli.ts` and lists the four source files in `files`. It replaces the small `package.json` the folder had, but the `@types/node` you installed in the first lesson stays in `node_modules`, so type checks keep working.

Pack the package into a tarball the way npm would before publishing it.

```console runnable
$ cd ~/lab/a-cli-tool

$ npm pack
npm notice
npm notice 📦  switchyard-todo@1.0.0
npm notice Tarball Contents
npm notice 2.6kB cli.ts
npm notice 1.0kB commands.ts
npm notice 268B errors.ts
npm notice 168B package.json
npm notice 493B store.ts
npm notice Tarball Details
npm notice name: switchyard-todo
npm notice version: 1.0.0
npm notice filename: switchyard-todo-1.0.0.tgz
npm notice package size: 1.8 kB
npm notice unpacked size: 4.5 kB
npm notice shasum: 0483df155f459f92f0d9fdc04cf40be85986681f
npm notice integrity: sha512-1EW/aawlkaFr3[...]wg/0yIJAVawKA==
npm notice total files: 5
npm notice
switchyard-todo-1.0.0.tgz
```

The `npm notice` lines go to stderr and describe the tarball.

- `📦  switchyard-todo@1.0.0` is the name and version from `package.json`.
- Under `Tarball Contents` is every file in the tarball with its size, the four sources from `files` and `package.json`, which npm always includes.
- `package size` is the compressed tarball, and `unpacked size` is the total of the files inside it.
- `shasum` is the SHA-1 of the tarball and `integrity` is its SHA-512, which npm shortens with `[...]`. They identify these exact bytes, so any change to a file changes them.
- `total files: 5` counts the entries listed above.

The last line goes to stdout. It is the name of the file `npm pack` wrote into the folder.

Now install that tarball the way a user's machine would. `--prefix /tmp/try` sends a global install into a throwaway folder instead of your real global prefix, so nothing outside `/tmp/try` changes.

```console runnable
$ cd ~/lab/a-cli-tool

$ rm -rf /tmp/try /tmp/t.json

$ npm install -g --prefix /tmp/try ./switchyard-todo-1.0.0.tgz

added 1 package in 104ms
```

`rm -rf` clears anything left from an earlier try and prints nothing. The install added one package, the tool itself, because it has no dependencies. The time will differ for you. Run the installed command.

```console runnable
$ cd ~/lab/a-cli-tool

$ /tmp/try/bin/todo --file /tmp/t.json add "hi"; echo "exit $?"
node:internal/modules/typescript:189
    throw new ERR_UNSUPPORTED_NODE_MODULES_TYPE_STRIPPING(filename);
          ^

Error [ERR_UNSUPPORTED_NODE_MODULES_TYPE_STRIPPING]: Stripping types is currently unsupported for files under node_modules, for "file:///tmp/try/lib/node_modules/switchyard-todo/cli.ts"
    at stripTypeScriptModuleTypes (node:internal/modules/typescript:189:11)
    at ModuleLoader.<anonymous> (node:internal/modules/esm/translators:680:29)
    at #translate (node:internal/modules/esm/loader:438:20)
    at afterLoad (node:internal/modules/esm/loader:506:29)
    at ModuleLoader.loadAndTranslate (node:internal/modules/esm/loader:511:12)
    at #getOrCreateModuleJobAfterResolve (node:internal/modules/esm/loader:564:36)
    at afterResolve (node:internal/modules/esm/loader:611:52)
    at ModuleLoader.getOrCreateModuleJob (node:internal/modules/esm/loader:617:12)
    at node:internal/modules/esm/loader:636:32
    at TracingChannel.tracePromise (node:diagnostics_channel:370:14) {
  code: 'ERR_UNSUPPORTED_NODE_MODULES_TYPE_STRIPPING'
}

Node.js v24.22.2
exit 1
```

The install worked, and the shebang started Node, but Node refused to load the file. The first three lines point inside Node's own TypeScript loader. The `Error` line says why, and the path at its end shows where the file was installed, `/tmp/try/lib/node_modules/switchyard-todo/cli.ts`. Every `at` line is inside Node's module loader, because none of your code ever ran. Node shows at most ten stack frames, which is why the list stops at `TracingChannel.tracePromise`. The `code` property repeats the error name, and the status is 1.

This is a deliberate Node policy, not a bug. Node strips types from the `.ts` files in your own project when you run them, but it refuses to do so for files under `node_modules`. An installed package is expected to ship runnable JavaScript, and the Node documentation says the refusal is there to discourage authors from publishing packages written in TypeScript. Your tool lands under `node_modules` the moment it is installed, so the `.ts` entry that worked in your project folder fails on a user's machine. No flag fixes this. The fix is to ship real JavaScript.

```quiz
id: pb-strip-nm
question: "Why does the installed `.ts` bin throw `ERR_UNSUPPORTED_NODE_MODULES_TYPE_STRIPPING`, even though `node cli.ts` worked in your own folder?"
options:
  - text: "Node strips types only outside `node_modules`, because installed packages are expected to ship JavaScript, and an installed tool lives under `node_modules`"
    correct: true
  - "The shebang is wrong for installed packages, because npm needs a different interpreter line"
  - "`npm install` deleted the type annotations, because it minifies source files"
  - "`import.meta.main` is false after installation, because the bin is a symlink"
explain: "Type stripping is a convenience for running your own source. Node turns it off under `node_modules` on purpose, because dependencies are expected to be compiled already. Once installed, the tool is a dependency like any other, so it must ship built `.js` files, not `.ts`."
```

## The fix: compile to dist

Compile the TypeScript to JavaScript with `tsc`, emit it into a `dist/` folder and point `bin` there. There is one wrinkle. The source imports name `.ts` files, such as `./store.ts`, and the emitted JavaScript must import `.js` files instead. The compiler option `rewriteRelativeImportExtensions` does exactly that rewrite while it emits. Write a `tsconfig.json` for the build and run it.

```console runnable
$ cd ~/lab/a-cli-tool

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "module": "nodenext",
    "target": "es2023",
    "outDir": "dist",
    "rootDir": ".",
    "allowImportingTsExtensions": true,
    "rewriteRelativeImportExtensions": true,
    "types": ["node"],
    "strict": true
  },
  "include": ["cli.ts", "commands.ts", "store.ts", "errors.ts"]
}
EOF

$ tsc -p tsconfig.json

$ ls dist
cli.js
commands.js
errors.js
store.js
```

`tsc -p tsconfig.json` builds the project the file describes and prints nothing when there are no errors. Read the options.

- `module: "nodenext"` makes the compiler follow Node's own rules for ES modules, including the `"type": "module"` in `package.json`.
- `target: "es2023"` emits modern JavaScript that Node 24 runs as is.
- `outDir: "dist"` and `rootDir: "."` put each compiled file in `dist` under the same name, so `cli.ts` becomes `dist/cli.js`.
- `allowImportingTsExtensions` accepts the `.ts` import paths, and `rewriteRelativeImportExtensions` turns them into `.js` paths in the output. Together they let the same source run under `node cli.ts` and compile for shipping.
- `types: ["node"]` loads `@types/node`, and `strict: true` keeps the full type checks on.
- `include` names the four files of the tool, so the scratch files from earlier lessons in this folder are not compiled.

Four `.ts` files became four `.js` files. Look at the top of the emitted entry.

```console runnable
$ cd ~/lab/a-cli-tool

$ sed -n '1,6p' dist/cli.js
#!/usr/bin/env node
import { parseArgs } from "node:util";
import { load, save } from "./store.js";
import { run } from "./commands.js";
import { exitCodeFor } from "./errors.js";
export function parse(argv) {
```

The shebang survived the compile and is still line one, so the built file is a runnable program. `./store.ts` became `./store.js`, and the other two relative imports changed the same way. The imports of the types `Command` and `CliError` vanished, because types are erased. The last line shows `parse` with its type annotations gone. `tsc` also added the semicolons, which is its usual output style. [[building-and-bundling]] covers this build step in general. Here `tsc` checks the types and also emits the JavaScript you ship.

## Point bin at the build, and ship only dist

Now rewrite `package.json`. `bin` points at `dist/cli.js`, `files` ships only `dist`, and a `prepack` script rebuilds `dist` whenever you pack or publish, so the tarball can never hold a stale build.

```console runnable
$ cd ~/lab/a-cli-tool

$ cat > package.json <<'EOF'
{
  "name": "switchyard-todo",
  "version": "1.0.0",
  "description": "A tiny typed task CLI",
  "type": "module",
  "bin": {
    "todo": "dist/cli.js"
  },
  "files": [
    "dist"
  ],
  "scripts": {
    "build": "tsc -p tsconfig.json",
    "prepack": "tsc -p tsconfig.json"
  },
  "engines": {
    "node": ">=24.2.0"
  }
}
EOF
```

These commands print nothing. Two details matter. The `bin` value is `dist/cli.js` with no leading `./`. `npm publish` rewrites a value of `./dist/cli.js` to `dist/cli.js` and prints a warning that asks you to run `npm pkg fix`, so the plain form is the clean one. And `engines` says `>=24.2.0`, because the entry uses `import.meta.main`, which Node added in version 24.2.0. On an older Node the guard is `undefined`, so `main` would never run and the command would exit without doing anything. Stating the version your tool needs is the honest thing to do.

`npm pack --dry-run` shows what the tarball would contain without writing it.

```console runnable
$ cd ~/lab/a-cli-tool

$ npm pack --dry-run

> switchyard-todo@1.0.0 prepack
> tsc -p tsconfig.json

npm notice
npm notice 📦  switchyard-todo@1.0.0
npm notice Tarball Contents
npm notice 2.6kB dist/cli.js
npm notice 873B dist/commands.js
npm notice 110B dist/errors.js
npm notice 398B dist/store.js
npm notice 325B package.json
npm notice Tarball Details
npm notice name: switchyard-todo
npm notice version: 1.0.0
npm notice filename: switchyard-todo-1.0.0.tgz
npm notice package size: 1.7 kB
npm notice unpacked size: 4.3 kB
npm notice shasum: 61221750a68c3e4a81c1d8110e130af776bacdfd
npm notice integrity: sha512-h1ZnhEC9DFz/d[...]hO/xxGxwGPH2g==
npm notice total files: 5
npm notice
switchyard-todo-1.0.0.tgz
```

The two lines that start with `>` are npm running the `prepack` script, its name and then the command, so even a dry run rebuilds `dist` first. The notice lines have the same layout as before, and this time the contents are the four built files in `dist` and `package.json`. There is no `.ts` source, no `tsconfig.json` and no `node_modules`. The `files` allowlist names only `dist`, so everything else stays out, apart from the few files npm always includes, such as `package.json`, a README and a license. The last line is the file name `npm pack` would use, but a dry run writes no file. The sizes and hashes differ from the first pack because the contents differ.

Build the real tarball and install it over the broken one.

```console runnable
$ cd ~/lab/a-cli-tool

$ npm pack 2>/dev/null

> switchyard-todo@1.0.0 prepack
> tsc -p tsconfig.json

switchyard-todo-1.0.0.tgz

$ npm install -g --prefix /tmp/try ./switchyard-todo-1.0.0.tgz

changed 1 package in 98ms
```

`2>/dev/null` hides the notice lines this time, since you have read them. The `prepack` lines and the file name are on stdout, so they still show. The install says `changed` instead of `added`, because version 1.0.0 was already in `/tmp/try` and npm replaced it with the new tarball. Look at what the install created.

```console runnable
$ cd ~/lab/a-cli-tool

$ readlink /tmp/try/bin/todo
../lib/node_modules/switchyard-todo/dist/cli.js

$ test -x /tmp/try/lib/node_modules/switchyard-todo/dist/cli.js && echo "the bin is executable"
the bin is executable
```

`/tmp/try/bin/todo` is a symlink into the installed package, and its target is the `dist/cli.js` that `bin` names. With a real global install, that `bin` folder is on your PATH, which is how `todo` becomes a command. `tsc` does not set the executable bit on what it emits, and it does not need to, because npm marks every `bin` file executable when it installs the package. Now run the command from a different folder.

```console runnable
$ cd /tmp

$ /tmp/try/bin/todo --file /tmp/t.json add "it works"; echo "exit $?"
added #1: it works
exit 0
```

`todo` is now a real command. The kernel read the shebang, npm had linked the `bin` entry, and Node ran the compiled `dist/cli.js` without stripping a single type. The command ran from `/tmp`, nowhere near the project, and `/tmp/t.json` did not exist before, so the task got id 1. The next lesson tests the tool and checks a release with a dry run of `npm publish`.

```quiz
id: pb-rewrite
question: "Why does the build set `rewriteRelativeImportExtensions: true`?"
options:
  - text: "The source imports name `.ts` files but the emitted JavaScript must import `.js`, because the compiled files are the only ones that exist after the build"
    correct: true
  - "It makes `tsc` run faster, because it skips resolving imports"
  - "It strips the shebang from the output, because Node rejects it in modules"
  - "It renames the output folder to `dist`, because that is the default name"
explain: "With imports like `./store.ts`, the emitted file must import `./store.js` to find the compiled code. `rewriteRelativeImportExtensions` performs that rewrite from `.ts` to `.js` while it emits, so the built code resolves correctly at runtime. `outDir` chooses the folder, and the shebang is kept."
```

```mistakes
- **Pointing `bin` at a `.ts` file.** It runs in your project but throws `ERR_UNSUPPORTED_NODE_MODULES_TYPE_STRIPPING` once installed under `node_modules`. Compile, and point `bin` at the built `.js`.
- **Forgetting the shebang.** Without `#!/usr/bin/env node` the kernel does not know how to run the file. npm sets the executable bit on install, but the shebang must already be in the source.
- **Shipping the whole folder.** Without a `files` allowlist, or with a loose one, the tarball drags in source, configs and scratch files. List exactly what the package needs, which here is `dist`.
- **Writing `bin` as `./dist/cli.js`.** `npm publish` warns about the leading `./` and removes it. Use the plain `dist/cli.js`.
- **Letting `dist` go stale.** If you forget to rebuild before packing, you ship an old build. A `prepack` script that runs `tsc` makes the build part of packing, so it cannot be skipped.
- **Claiming an older Node in `engines`.** `import.meta.main` arrived in Node 24.2.0. On an earlier 24.x release the guard is `undefined` and the tool silently does nothing, so `engines` must say `>=24.2.0`.
```

## Practice

```task
id: pb-build-bin
title: Compile a bin and run the built file
goal: |
  Work in `~/lab/a-cli-tool/pkg`, which the setup creates with `@types/node` installed. Write `hi.ts`, a program with a `#!/usr/bin/env node` shebang that prints `hi, ` followed by its first argument, or `hi, world` with no argument. Add a `tsconfig.json` that emits to `dist/` and a `package.json` whose `bin` maps `hi` to `dist/hi.js`, then build with `tsc -p tsconfig.json`.

  The first check builds and runs `node dist/hi.js ada` and expects `hi, ada`. The second runs `node dist/hi.js` and expects `hi, world`. The third reads the first line of `dist/hi.js` and expects the shebang `#!/usr/bin/env node`.
setup: |
  mkdir -p /home/learner/lab/a-cli-tool/pkg
  cd /home/learner/lab/a-cli-tool/pkg
  npm install --save-dev --no-fund --no-audit @types/node >/dev/null 2>&1
hints:
  - "The shebang must be the very first line of `hi.ts`, before any code."
  - "A minimal build config is `{ \"compilerOptions\": { \"module\": \"nodenext\", \"outDir\": \"dist\", \"types\": [\"node\"] }, \"include\": [\"hi.ts\"] }`."
  - "Read the name with `process.argv[2] ?? \"world\"`, then print it with `console.log(\"hi, \" + name)`."
checks:
  - name: The compiled entry runs and greets the argument
    run: cd /home/learner/lab/a-cli-tool/pkg && tsc -p tsconfig.json >/dev/null 2>&1 && node dist/hi.js ada
    expect: hi, ada
  - name: With no argument it greets world
    run: cd /home/learner/lab/a-cli-tool/pkg && node dist/hi.js
    expect: hi, world
  - name: The built file keeps the shebang on line one
    run: cd /home/learner/lab/a-cli-tool/pkg && head -1 dist/hi.js
    expect: "#!/usr/bin/env node"
solution: |
  cd ~/lab/a-cli-tool/pkg
  cat > hi.ts <<'EOF'
  #!/usr/bin/env node
  const name = process.argv[2] ?? "world"
  console.log(`hi, ${name}`)
  EOF
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "module": "nodenext",
      "target": "es2023",
      "outDir": "dist",
      "types": ["node"],
      "strict": true
    },
    "include": ["hi.ts"]
  }
  EOF
  cat > package.json <<'EOF'
  {
    "name": "hi-cli",
    "version": "1.0.0",
    "type": "module",
    "bin": { "hi": "dist/hi.js" },
    "files": ["dist"]
  }
  EOF
  tsc -p tsconfig.json
  node dist/hi.js ada
  node dist/hi.js
  head -1 dist/hi.js
```

```task
id: pb-files-field
title: Ship only the build with the files field
goal: |
  Still in `~/lab/a-cli-tool/pkg`, where the setup leaves the package from the previous task already built into `dist/`, confirm that the `files` allowlist keeps the TypeScript source out of the tarball. Run `npm pack --dry-run` and read the list of contents.

  The first check counts the lines of `npm pack --dry-run` that mention `dist/hi.js` and expects `1`. The second counts the lines that mention `hi.ts` outside `dist` and expects `0`.
setup: |
  mkdir -p /home/learner/lab/a-cli-tool/pkg
  cd /home/learner/lab/a-cli-tool/pkg
  npm install --save-dev --no-fund --no-audit @types/node >/dev/null 2>&1
  cat > hi.ts <<'EOF'
  #!/usr/bin/env node
  const name = process.argv[2] ?? "world"
  console.log(`hi, ${name}`)
  EOF
  cat > tsconfig.json <<'EOF'
  { "compilerOptions": { "module": "nodenext", "target": "es2023", "outDir": "dist", "types": ["node"] }, "include": ["hi.ts"] }
  EOF
  cat > package.json <<'EOF'
  { "name": "hi-cli", "version": "1.0.0", "type": "module", "bin": { "hi": "dist/hi.js" }, "files": ["dist"] }
  EOF
  tsc -p tsconfig.json >/dev/null 2>&1
hints:
  - "`npm pack --dry-run` prints the list of contents to stderr, so add `2>&1` before you pipe it to `grep`."
  - "`grep -c 'dist/hi.js'` counts the built file. For the source, keep the lines that mention `hi.ts` and drop the ones that mention `dist`."
  - "The `files` field lists `dist`, so only the built output and the files npm always includes, such as `package.json`, ship."
checks:
  - name: The built entry is in the tarball
    run: cd /home/learner/lab/a-cli-tool/pkg && npm pack --dry-run 2>&1 | grep -c 'dist/hi.js'
    expect: '1'
  - name: The TypeScript source is not in the tarball
    run: cd /home/learner/lab/a-cli-tool/pkg && npm pack --dry-run 2>&1 | grep -E '[^/]hi\.ts|^hi\.ts' | grep -vc dist
    expect: '0'
solution: |
  cd ~/lab/a-cli-tool/pkg
  # package.json already lists "files": ["dist"], so only dist ships.
  npm pack --dry-run 2>&1 | grep 'dist/hi.js'
  npm pack --dry-run 2>&1 | grep -c 'hi.ts' || echo "no .ts shipped"
```
