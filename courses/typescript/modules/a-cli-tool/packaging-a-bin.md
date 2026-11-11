---
id: packaging-a-bin
title: "Packaging a bin"
summary: "A tool people install is run by name — `todo`, not `node cli.ts` — which takes three things: a shebang so the kernel knows to run it with Node, a `bin` field in `package.json` so `npm install` drops a `todo` command on the PATH, and — the step that surprises everyone — a real JavaScript build, because Node refuses to strip types from files under `node_modules`, so a published `.ts` entry throws `ERR_UNSUPPORTED_NODE_MODULES_TYPE_STRIPPING`; this lesson hits that wall on purpose, then fixes it by compiling to `dist/` with `tsc`, using `rewriteRelativeImportExtensions` so the emitted imports point at the `.js` files."
minutes: 27
objectives:
  - "Add a `#!/usr/bin/env node` shebang and the executable bit so the file runs on its own"
  - "Expose a command with the `bin` field in `package.json`"
  - "Explain why a published `.ts` entry throws `ERR_UNSUPPORTED_NODE_MODULES_TYPE_STRIPPING`"
  - "Compile to `dist/` with `tsc`, rewriting `.ts` import specifiers to `.js`"
  - "Point `bin` at the built `.js` and control what ships with the `files` field"
sources:
  - title: "npm Docs: package.json — bin"
    url: https://docs.npmjs.com/cli/v10/configuring-npm/package-json#bin
  - title: "Node.js: Modules: TypeScript"
    url: https://nodejs.org/api/typescript.html
  - title: "TypeScript: rewriteRelativeImportExtensions"
    url: https://www.typescriptlang.org/tsconfig/#rewriteRelativeImportExtensions
resources:
  - title: "npm Docs: package.json — files"
    url: https://docs.npmjs.com/cli/v10/configuring-npm/package-json#files
    kind: reference
    note: "The allowlist that decides which files go into the published tarball; this lesson ships only `dist`."
  - title: "TypeScript: the outDir compiler option"
    url: https://www.typescriptlang.org/tsconfig/#outDir
    kind: docs
    note: "Where `tsc` writes the emitted JavaScript; the build in this lesson sends it to `dist`."
---

## From "node cli.ts" to "todo"

You have run the tool as `node cli.ts` throughout. Nobody installs a tool to type that. An installed CLI is run by name — `todo add "buy milk"` — and getting there takes three things: the file must announce how to run itself (a shebang), `package.json` must register the command (the `bin` field), and the package must contain real JavaScript, not TypeScript source. The first two are easy. The third is where almost everyone trips, so this lesson walks into the trap deliberately and then climbs out.

Rebuild the finished tool from the last four lessons in the lab, so this lesson stands on its own:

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
  try {
    return JSON.parse(readFileSync(file, "utf8")) as Task[]
  } catch {
    return []
  }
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

export function main(argv: string[]): number {
  const parsed = parse(argv)
  if (!parsed.ok) {
    process.stderr.write(`todo: ${parsed.error.message}\n`)
    return exitCodeFor(parsed.error.code)
  }

  const tasks = load(parsed.file)
  const result = run(parsed.cmd, tasks)
  if (parsed.cmd.kind !== "list") save(parsed.file, result.tasks)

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

## The shebang and the executable bit

Look at the first line of `cli.ts`: `#!/usr/bin/env node`. That is a **shebang** — a Unix convention where the kernel reads the first line of an executable file and, if it starts with `#!`, runs the named program with the file as its argument. `#!/usr/bin/env node` means "find `node` on the PATH and run it on this file." Node, for its part, ignores a shebang line when it loads a `.ts` or `.js` file, so the same line is both a kernel instruction and a comment to the runtime.

For the kernel to honour it, the file needs the executable bit. Set it with `chmod +x`, and then the file runs on its own — no `node` prefix:

```console runnable
$ cd ~/lab/a-cli-tool

$ chmod +x cli.ts

$ ./cli.ts --file tasks.json add "ship it"
added #1: ship it
```

`./cli.ts` ran as a program. The mode is now `-rwxr-xr-x`: the `x` bits are what `chmod +x` added. In development this is already pleasant. But "run it from my project folder" is not "install it and run it anywhere," and the gap between them is the rest of this lesson.

```quiz
id: pb-shebang
question: "What does the `#!/usr/bin/env node` line do?"
options:
  - text: "It tells the kernel to run the file with `node` (found on the PATH) when the file is executed directly; Node itself ignores the line"
    correct: true
  - "It imports the `node` module"
  - "It is a TypeScript directive that enables type stripping"
  - "It sets the file's permissions to executable"
explain: "A shebang is a kernel convention: the first line, starting `#!`, names the interpreter to run the file with. `#!/usr/bin/env node` resolves `node` via the PATH. The executable bit (`chmod +x`) is separate — it is what lets the kernel try to execute the file at all."
```

## The trap: you cannot ship the .ts

`package.json`'s `bin` field maps a command name to a file. The obvious move is to point it straight at `cli.ts` and ship the source — Node runs `.ts` directly now, after all. Try it, and watch it fail once the package is installed. Point `bin` at the `.ts`:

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

Pack it into a tarball, install that tarball into a throwaway prefix, and run the installed command — exactly what a user's machine does. The install succeeds, but running the command throws (this is the failure, so it is shown as plain output, not a verified run):

```console
$ npm pack
switchyard-todo-1.0.0.tgz

$ npm install -g --prefix /tmp/try ./switchyard-todo-1.0.0.tgz
added 1 package in 272ms

$ /tmp/try/bin/todo --file /tmp/t.json add "hi"
node:internal/modules/typescript:183
    throw new ERR_UNSUPPORTED_NODE_MODULES_TYPE_STRIPPING(filename);
          ^
Error [ERR_UNSUPPORTED_NODE_MODULES_TYPE_STRIPPING]: Stripping types is currently unsupported for files under node_modules, for "file://…/node_modules/switchyard-todo/cli.ts"
    at stripTypeScriptModuleTypes (node:internal/modules/typescript:183:11)
    ...
  code: 'ERR_UNSUPPORTED_NODE_MODULES_TYPE_STRIPPING'
}
```

`ERR_UNSUPPORTED_NODE_MODULES_TYPE_STRIPPING` is a deliberate Node policy, not a bug. Node strips types from *your* `.ts` files when you run them, but it **refuses to do so for files under `node_modules`** — an installed package is expected to ship runnable JavaScript, and type-stripping dependencies at load time would be a performance and correctness trap. Your tool lands under `node_modules` the moment it is installed, so the `.ts` entry that worked in your project folder is unreachable on a user's machine. The fix is not a flag; it is to ship real JavaScript.

```quiz
id: pb-strip-nm
question: "Why does the installed `.ts` bin throw `ERR_UNSUPPORTED_NODE_MODULES_TYPE_STRIPPING`, even though `node cli.ts` worked in your own folder?"
options:
  - text: "Node strips types from your own files but refuses to strip them for files under `node_modules`, where an installed package lives"
    correct: true
  - "The shebang is wrong for installed packages"
  - "`npm install` deleted the type annotations"
  - "`import.meta.main` is false after installation"
explain: "Type stripping is a convenience for running your source; Node disables it under `node_modules` on purpose, because dependencies are expected to be compiled already. Once installed, the tool is a dependency — so it must ship built `.js`, not `.ts`."
```

## The fix: compile to dist

Compile the TypeScript to JavaScript with `tsc`, emit it into a `dist/` directory, and point `bin` there. One wrinkle: the source imports name `.ts` files (`./store.ts`), and the emitted JavaScript must import `.js` files instead. The compiler option `rewriteRelativeImportExtensions` does exactly that rewrite during emit. Write a `tsconfig.json` for the build:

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

Four `.ts` files became four `.js` files. Look at the top of the emitted entry — the shebang survived the compile, and the import specifiers were rewritten from `.ts` to `.js`:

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

`./store.ts` became `./store.js`, the type-only import of `Command` and `CliError` vanished entirely (types erase), and `#!/usr/bin/env node` is still line one, so the built file is a runnable program. This is the build step [[building-and-bundling]] covered, applied to a CLI: `tsc` checks the types *and*, this time, emits the JavaScript you actually ship.

## Point bin at the build, and ship only dist

Now rewrite `package.json` so `bin` points at `dist/cli.js`, `files` ships only `dist`, and a `prepack` script rebuilds `dist` automatically whenever you pack or publish — so the tarball can never contain a stale build:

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
    "node": ">=24.0.0"
  }
}
EOF
```

Two details matter. The `bin` value is `dist/cli.js` with no leading `./` — npm normalises a bin path and warns about a `./` prefix, so the plain form is the clean one. And `engines` says `>=24.0.0` because the entry uses `import.meta.main`, which Node added in v24; it is honest to state the floor your tool actually needs. `npm pack --dry-run` shows what the tarball would contain without building one (the sizes and hash vary per build, so this is shown as plain output):

```console
$ npm pack --dry-run
npm notice 📦  switchyard-todo@1.0.0
npm notice Tarball Contents
npm notice 2.4kB dist/cli.js
npm notice 873B dist/commands.js
npm notice 110B dist/errors.js
npm notice 296B dist/store.js
npm notice 460B package.json
npm notice Tarball Details
npm notice name: switchyard-todo
npm notice total files: 5
```

Only `dist` and `package.json` ship — no `.ts` source, no `tsconfig.json`, no `node_modules`. The `files` allowlist is why: it names `dist`, so everything else is excluded (a handful of files like `package.json` and the readme are always included). Install the real tarball into a throwaway prefix and run the command, and this time it works from any directory (the install line's timing varies, so this is plain output):

```console
$ npm pack
switchyard-todo-1.0.0.tgz

$ npm install -g --prefix /tmp/try ./switchyard-todo-1.0.0.tgz
added 1 package in 353ms

$ /tmp/try/bin/todo --file /tmp/t.json add "it works"
added #1: it works
```

`todo` is now a real command: a shebang the kernel honours, a `bin` entry npm linked onto the PATH, and a compiled `dist/cli.js` that Node runs without needing to strip a single type. The next lesson tests it and takes it the last step, to publish.

```quiz
id: pb-rewrite
question: "Why does the build set `rewriteRelativeImportExtensions: true`?"
options:
  - text: "The source imports name `.ts` files, but the emitted JavaScript must import `.js`; the option rewrites those relative specifiers during emit"
    correct: true
  - "It makes `tsc` run faster"
  - "It strips the shebang from the output"
  - "It renames the output directory to `dist`"
explain: "With explicit-extension imports like `./store.ts`, the emitted `./store.js` must point at the compiled file. `rewriteRelativeImportExtensions` performs that `.ts`-to-`.js` rewrite as part of emit, so the built code resolves correctly at runtime."
```

```mistakes
- **Pointing `bin` at a `.ts` file.** It runs in your project but throws `ERR_UNSUPPORTED_NODE_MODULES_TYPE_STRIPPING` once installed under `node_modules`. Compile and point `bin` at the built `.js`.
- **Forgetting the executable bit or the shebang.** Without `#!/usr/bin/env node`, the kernel does not know how to run the file; without `chmod +x`, it will not try. npm sets the bit on install, but the shebang must be in the source.
- **Shipping the whole folder.** Without a `files` allowlist (or with a loose one), the tarball drags in source, configs, even `node_modules`. List exactly what the package needs — here, `dist`.
- **Writing `bin` as `./dist/cli.js`.** npm warns about the leading `./` and normalises it away. Use the plain `dist/cli.js`.
- **Letting `dist` go stale.** If you forget to rebuild before packing, you ship an old build. A `prepack` script that runs `tsc` makes the build part of packing, so it cannot be skipped.
```

## Practice

```task
id: pb-build-bin
title: Compile a bin and run the built file
goal: |
  Work in a fresh directory `~/lab/a-cli-tool/pkg`. Write `hi.ts` — a program with a `#!/usr/bin/env node` shebang that prints `hi, <name>` for its first argument (or `hi, world` with no argument) — plus a `tsconfig.json` that emits to `dist/`, and a `package.json` whose `bin` maps `hi` to `dist/hi.js`. Build with `tsc -p tsconfig.json`, then confirm the compiled entry runs: `node dist/hi.js ada` prints `hi, ada`.

  The built `dist/hi.js` must keep the shebang as its first line.
setup: |
  mkdir -p /home/learner/lab/a-cli-tool/pkg
  cd /home/learner/lab/a-cli-tool/pkg
  npm install --save-dev --no-fund --no-audit @types/node >/dev/null 2>&1
hints:
  - "The shebang must be the very first line of `hi.ts`, before the code."
  - "A minimal build config: `{ \"compilerOptions\": { \"module\": \"nodenext\", \"outDir\": \"dist\", \"types\": [\"node\"] }, \"include\": [\"hi.ts\"] }`."
  - "Read the name from `process.argv[2] ?? \"world\"`, then `console.log(\"hi, \" + name)`."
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
  Still in `~/lab/a-cli-tool/pkg` (the package from the previous task, already built into `dist/`), confirm that the `files` allowlist keeps the TypeScript source out of the tarball. Run `npm pack --dry-run` and check that it lists `dist/hi.js` but does **not** list `hi.ts`.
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
  - "`npm pack --dry-run` prints the tarball contents to stderr, so capture it with `2>&1`."
  - "`grep -c 'dist/hi.js'` should be at least 1; `grep -c 'hi.ts'` filtered to lines that are not `dist/` should be 0."
  - "The `files` field lists `dist`, so only the built output and the always-included files (like `package.json`) ship."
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
