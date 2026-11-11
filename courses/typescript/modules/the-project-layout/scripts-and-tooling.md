---
id: scripts-and-tooling
title: "Scripts and tooling"
summary: "The `scripts` field in package.json is the project's command surface — the few verbs every contributor and every CI job runs, named once so nobody has to remember the flags. A healthy TypeScript project has a `typecheck` that runs `tsc --noEmit`, a `build` that emits, and usually a `test`, `lint`, and `format`; `npm run <name>` executes one, and the lifecycle names like `test` run without the `run`. This lesson writes real scripts, runs them, reads npm's echo of the command, and lays out the standard set a TypeScript repo keeps."
minutes: 23
objectives:
  - "Define project commands in the `scripts` field and run them with `npm run`"
  - "Separate a `typecheck` (`tsc --noEmit`) from a `build` that emits"
  - "Recognize the lifecycle script names that run without `run`"
  - "Compose scripts by calling one from another"
  - "Lay out the standard script set a TypeScript project keeps"
sources:
  - title: "npm docs: scripts"
    url: https://docs.npmjs.com/cli/v10/using-npm/scripts
  - title: "npm docs: npm-run-script"
    url: https://docs.npmjs.com/cli/v10/commands/npm-run-script
  - title: "TSConfig reference: noEmit"
    url: https://www.typescriptlang.org/tsconfig/#noEmit
resources:
  - title: "npm docs: package.json"
    url: https://docs.npmjs.com/cli/v10/configuring-npm/package-json
    kind: docs
    note: "The manifest reference, including the full set of lifecycle script names (`pre`/`post` hooks, `prepare`, `prepublishOnly`) that npm runs automatically around the ones you invoke."
  - title: "TypeScript Handbook: Compiler Options"
    url: https://www.typescriptlang.org/docs/handbook/compiler-options.html
    kind: reference
    note: "The full list of `tsc` CLI flags a script can pass — `--noEmit`, `--watch`, `--project` — so a `typecheck` or `build` script is exactly the compiler invocation you would type by hand, named once."
---

## Commands with names

Every project grows a handful of commands people run over and over: check the types, build the output, run the tests, lint the source. Typed out in full they are long and easy to get wrong — the exact `tsc` flags, the test runner's arguments, the lint config path. The `scripts` field in `package.json` names each one, so the whole command collapses to a short verb. A contributor runs `npm run build`; a CI job runs `npm run typecheck`; nobody memorizes the flags, and when the flags change, they change in one place.

`scripts` is a plain object: each key is a command name, each value is the shell command it stands for. `npm run <name>` looks the name up and runs its command.

## typecheck and build are different jobs

Two scripts sit at the centre of a TypeScript project, and the distinction between them matters. `build` runs `tsc` and **emits** — it writes the `.js` and `.d.ts` into `dist`, as the previous lesson showed. `typecheck` runs `tsc --noEmit` and **writes nothing** — it only reports type errors. You want both because they serve different moments: `build` when you are producing output to ship, `typecheck` when you only want to know whether the code is sound, which is most of the time — in an editor-save hook, a pre-commit check, a CI gate. A `typecheck` emits nothing, so it is faster and leaves no files to clean up.

Here is a package with exactly those two scripts. The source has a real type annotation so there is something to check:

```console runnable
$ mkdir -p ~/lab/the-project-layout/scripts-demo

$ cd ~/lab/the-project-layout/scripts-demo

$ cat > index.ts <<'EOF'
export function total(prices: number[]): number {
  return prices.reduce((sum, p) => sum + p, 0)
}
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "strict": true,
    "module": "nodenext"
  }
}
EOF

$ cat > package.json <<'EOF'
{
  "name": "widgets",
  "version": "1.0.0",
  "scripts": {
    "typecheck": "tsc --noEmit",
    "build": "tsc"
  }
}
EOF
```

Run the `typecheck`. npm echoes the package, the script name, and the exact command it is about to run, then runs it:

```console runnable
$ npm run typecheck

> widgets@1.0.0 typecheck
> tsc --noEmit

$ echo "exit $?"
exit 0
```

The two `>` lines are npm telling you what it ran: the package and script (`widgets@1.0.0 typecheck`), then the command (`tsc --noEmit`). After them, `tsc` printed nothing and the script exited `0` — the code type-checks, and because of `--noEmit`, no `index.js` was written. That is the whole point of a `typecheck`: a fast yes-or-no on the types with no output to manage. Swap to `npm run build` and `tsc` would run without `--noEmit`, emitting `index.js` beside the source.

```quiz
id: sat-typecheck-vs-build
question: "Why keep a separate `typecheck` script (`tsc --noEmit`) when you already have a `build` that runs `tsc`?"
options:
  - text: "`typecheck` reports type errors without emitting files — faster and output-free, right for an editor hook or CI gate, while `build` is for actually producing `dist`"
    correct: true
  - "`typecheck` checks types and `build` does not; a plain `tsc` skips type-checking"
  - "They are identical; two names is just convention"
  - "`--noEmit` makes the check stricter than a build"
explain: "`tsc` always type-checks; the difference is emit. `build` writes `.js`/`.d.ts`; `typecheck` with `--noEmit` writes nothing, so it is faster and leaves no files — ideal when you only need to know whether the types are sound. A plain `tsc` does not skip checking, and `--noEmit` does not change strictness."
```

## Lifecycle names and the missing run

Most script names are yours to invent, and you run them with `npm run <name>`. A short list of names are **lifecycle** scripts that npm knows: `test`, `start`, `stop`, `restart`, and the `pre`/`post` hooks. These run without the `run` word — `npm test` and `npm start` work, where a custom name like `typecheck` always needs `npm run typecheck`. npm also runs a matching `pre<name>` before any script and `post<name>` after, which is how a `prebuild` can clean `dist` before `build` writes to it.

```console
{
  "scripts": {
    "prebuild": "rm -rf dist",
    "build": "tsc",
    "test": "vitest run"
  }
}
```

With this, `npm run build` runs `prebuild` first (clearing `dist`) then `build`; and `npm test` — no `run` — works because `test` is a lifecycle name. A custom name has no such shortcut, which is a small reason to lean on the standard names where they fit.

```quiz
id: sat-lifecycle-names
question: "`npm test` works, but `npm typecheck` errors with 'unknown command'. Why?"
options:
  - text: "`test` is a lifecycle name npm runs without `run`; `typecheck` is a custom name, so it needs `npm run typecheck`"
    correct: true
  - "`typecheck` must be spelled `type-check`"
  - "Custom scripts cannot be run at all without a plugin"
  - "`npm test` is the only script command; everything else uses `npx`"
explain: "npm recognizes a fixed set of lifecycle names — `test`, `start`, `stop`, `restart` — and lets you run them without `run`. Every other (custom) script name requires `npm run <name>`. `npm typecheck` is read as an unknown npm subcommand."
```

## Scripts call scripts

Scripts compose. A script's command can run another script with `npm run <other>`, which lets you build one verb out of several. A common pattern is an umbrella `check` (or a CI script) that runs the type check, the tests, and the lint in sequence, so one command gives a full verdict:

```console
{
  "scripts": {
    "typecheck": "tsc --noEmit",
    "test": "vitest run",
    "lint": "eslint .",
    "check": "npm run typecheck && npm run test && npm run lint"
  }
}
```

`npm run check` now runs all three, stopping at the first failure because `&&` chains them. This is the command a contributor runs before pushing and a CI job runs on every change — the same few verbs, composed. The tools behind `test` and `lint` are [[testing]] and [[linting-and-formatting]]; this lesson is about the `scripts` surface that drives them.

## The standard set

A mature TypeScript project tends to keep the same handful of scripts, and knowing the set means you can read any repo's `package.json` and know how to drive it:

- **`build`** — `tsc` (or a bundler), emits `dist`.
- **`typecheck`** — `tsc --noEmit`, types only, no output.
- **`test`** — the test runner.
- **`lint`** — the linter, often with a `lint:fix`.
- **`format`** — the formatter, writing changes.
- **`check` or `ci`** — the umbrella that runs the others.

You will not always have all of them, and some projects use a task runner instead, but this is the vocabulary. When you clone a repo, `package.json`'s `scripts` is the first thing to read: it is the project telling you exactly how it is meant to be built, checked, and tested.

```mistakes
- **Only a `build`, no `typecheck`.** Then the only way to check types is to emit a full `dist` you throw away. Add `tsc --noEmit` for a fast, output-free check.
- **Expecting `npm typecheck` to work.** Only lifecycle names (`test`, `start`, …) drop the `run`. A custom name needs `npm run typecheck`.
- **Putting build flags in the editor or CI instead of a script.** Then the command drifts between machines. Name it once in `scripts`; everyone runs the same thing.
- **Chaining with `;` instead of `&&`.** `a ; b` runs `b` even if `a` failed, hiding a broken type check. Use `&&` so the chain stops at the first failure.
- **Forgetting `pre`/`post` run automatically.** A `prebuild` fires on every `build`; name a script `pretest` and it runs before `test` whether you meant it to or not.
```

## Practice

```task
id: sat-two-scripts
title: A typecheck and a build script
goal: |
  Work in `~/lab/the-project-layout/scripts-task`. Write `index.ts` exporting a typed function (any signature with a real annotation), a `tsconfig.json`, and a `package.json` with two scripts: `typecheck` running `tsc --noEmit`, and `build` running `tsc`.

  Running `npm run typecheck` must exit `0` and leave no `index.js`; running `npm run build` must produce `index.js`. The checks drive both.
setup: |
  mkdir -p /home/learner/lab/the-project-layout/scripts-task
hints:
  - 'The `scripts` object maps `"typecheck"` to `"tsc --noEmit"` and `"build"` to `"tsc"`.'
  - '`tsc --noEmit` writes nothing; a plain `tsc` emits `index.js` beside the source.'
  - 'Give `index.ts` a real type annotation so there is something to check.'
checks:
  - name: typecheck passes and emits nothing
    run: cd /home/learner/lab/the-project-layout/scripts-task && rm -f index.js && npm run typecheck >/dev/null 2>&1 && test ! -f index.js && echo clean
    expect: clean
  - name: build emits the js
    run: cd /home/learner/lab/the-project-layout/scripts-task && npm run build >/dev/null 2>&1 && test -f index.js && echo built
    expect: built
solution: |
  mkdir -p ~/lab/the-project-layout/scripts-task
  cd ~/lab/the-project-layout/scripts-task
  cat > index.ts <<'EOF'
  export function total(prices: number[]): number {
    return prices.reduce((sum, p) => sum + p, 0)
  }
  EOF
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "strict": true,
      "module": "nodenext"
    }
  }
  EOF
  cat > package.json <<'EOF'
  {
    "name": "widgets",
    "version": "1.0.0",
    "scripts": {
      "typecheck": "tsc --noEmit",
      "build": "tsc"
    }
  }
  EOF
  npm run typecheck
  npm run build

```

```task
id: sat-compose-check
title: Compose an umbrella check script
goal: |
  Still in `~/lab/the-project-layout/scripts-task`, add a third script named `check` that runs the `typecheck` script and then an `echo ok`, chained so the second only runs if the first passes.

  Running `npm run check` must end by printing `ok`. The check greps for it.
setup: |
  mkdir -p /home/learner/lab/the-project-layout/scripts-task
hints:
  - 'A script can call another with `npm run typecheck`.'
  - 'Chain with `&&` so `echo ok` runs only on success.'
  - 'The value is `"npm run typecheck && echo ok"`.'
checks:
  - name: check composes typecheck and prints ok
    run: cd /home/learner/lab/the-project-layout/scripts-task && npm run check 2>/dev/null | tail -n 1
    expect: ok
solution: |
  cd ~/lab/the-project-layout/scripts-task
  node -e "const p=require('./package.json'); p.scripts.check='npm run typecheck && echo ok'; require('fs').writeFileSync('package.json', JSON.stringify(p,null,2)+'\n')"
  npm run check
```
