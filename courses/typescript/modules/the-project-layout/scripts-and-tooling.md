---
id: scripts-and-tooling
title: "Scripts and tooling"
summary: "The `scripts` field in `package.json` holds the commands of a project, the few verbs that every contributor and every CI job runs, named once so that nobody has to remember the flags. A healthy TypeScript project has a `typecheck` that runs `tsc --noEmit`, a `build` that emits and usually a `test`, `lint` and `format`. `npm run <name>` runs one, and lifecycle names such as `test` run without the `run`. This lesson writes real scripts, runs them, reads the lines where npm echoes the command and lays out the standard set that a TypeScript repository keeps."
minutes: 23
objectives:
  - "Define project commands in the `scripts` field and run them with `npm run`"
  - "Separate a `typecheck` (`tsc --noEmit`) from a `build` that emits"
  - "Recognize the lifecycle script names that run without `run`"
  - "Compose scripts by calling one from another"
  - "Lay out the standard set of scripts that a TypeScript project keeps"
sources:
  - title: "npm Docs: scripts"
    url: https://docs.npmjs.com/cli/v10/using-npm/scripts
  - title: "npm Docs: npm run-script"
    url: https://docs.npmjs.com/cli/v10/commands/npm-run-script
  - title: "TSConfig Reference: noEmit"
    url: https://www.typescriptlang.org/tsconfig/#noEmit
resources:
  - title: "npm Docs: package.json"
    url: https://docs.npmjs.com/cli/v10/configuring-npm/package-json
    kind: docs
    note: "The manifest reference, including the lifecycle script names, such as the `pre` and `post` hooks, `prepare` and `prepublishOnly`, that npm runs on its own around the scripts that you call."
  - title: "TypeScript Handbook: Compiler Options"
    url: https://www.typescriptlang.org/docs/handbook/compiler-options.html
    kind: reference
    note: "The full list of `tsc` flags that a script can pass, such as `--noEmit`, `--watch` and `--project`, so that a `typecheck` or `build` script is the same compiler command that you would type by hand, named once."
---

## Commands with names

Every project grows a handful of commands that people run over and over. They check the types, build the output, run the tests and lint the source. Typed out in full, they are long and easy to get wrong, with the exact `tsc` flags, the arguments of the test runner and the path of the lint config. The `scripts` field in `package.json` names each one, so the whole command becomes a short verb. A contributor runs `npm run build`, and a CI job runs `npm run typecheck`. Nobody memorizes the flags, and when the flags change, they change in one place.

`scripts` is a plain object, where each key is a command name and each value is the shell command that it stands for. `npm run <name>` looks the name up and runs its command.

## typecheck and build are different jobs

Two scripts sit at the center of a TypeScript project, and the difference between them matters. `build` runs `tsc` and emits. It writes the `.js` and `.d.ts` files into `dist`, as the previous lesson showed. `typecheck` runs `tsc --noEmit` and writes nothing. It only reports type errors. You want both, because they serve different moments. `build` is for producing output to ship, and `typecheck` is for when you only want to know whether the code is sound. That is most of the time, such as in a hook on save, a check before a commit or a CI gate. A `typecheck` emits nothing, so it is faster and leaves no files to clean up.

Here is a package with those two scripts. The source has a real type annotation, so that there is something to check:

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

These commands print nothing. Run the `typecheck`. npm echoes the package, the script name and the exact command that it is about to run, and then runs it:

```console runnable
$ npm run typecheck

> widgets@1.0.0 typecheck
> tsc --noEmit

$ echo "exit $?"
exit 0
```

The output starts with a blank line. The two `>` lines are npm telling you what it ran, first the package and script, `widgets@1.0.0 typecheck`, and then the command, `tsc --noEmit`. After them, `tsc` printed nothing, and `echo` prints `exit 0`. The code type-checks, and because of `--noEmit`, no `index.js` was written. A `typecheck` gives a fast yes or no on the types, with no output to manage. Switch to `npm run build`, and `tsc` runs without `--noEmit` and writes `index.js` beside the source.

```quiz
id: sat-typecheck-vs-build
question: "Why keep a separate `typecheck` script that runs `tsc --noEmit` when you already have a `build` that runs `tsc`?"
options:
  - text: "No output, because `typecheck` reports type errors without writing files, while `build` produces `dist`"
    correct: true
  - "Checking, because a plain `tsc` skips type-checking"
  - "Nothing, because the two scripts are identical and the names are only a convention"
  - "Strictness, because `--noEmit` makes the check stricter than a build"
explain: "`tsc` always type-checks, and the difference is the emit. `build` writes `.js` and `.d.ts` files, and `typecheck` with `--noEmit` writes nothing, so it is faster and leaves no files. That suits the many times when you only need to know whether the types are sound. `--noEmit` does not change strictness."
```

## Lifecycle names and the missing run

Most script names are yours to invent, and you run them with `npm run <name>`. A short list of names are *lifecycle* scripts that npm knows, such as `test`, `start`, `stop` and `restart`. These run without the `run` word, so `npm test` and `npm start` work, while a custom name such as `typecheck` always needs `npm run typecheck`. npm also runs a matching `pre<name>` script before any script and a `post<name>` script after it, which is how a `prebuild` can clean `dist` before `build` writes to it.

```console
{
  "scripts": {
    "prebuild": "rm -rf dist",
    "build": "tsc",
    "test": "vitest run"
  }
}
```

With this, `npm run build` runs `prebuild` first, which clears `dist`, and then `build`. `npm test` works with no `run`, because `test` is a lifecycle name. A custom name has no such shortcut, which is a small reason to use the standard names where they fit.

```quiz
id: sat-lifecycle-names
question: "`npm test` works, but `npm typecheck` fails with `Unknown command: \"typecheck\"`. Why?"
options:
  - text: "`test` is a lifecycle name, because npm runs those without `run`, and `typecheck` needs `npm run typecheck`"
    correct: true
  - "The spelling, because `typecheck` must be written `type-check`"
  - "A missing plugin, because custom scripts cannot run without one"
  - "The command, because every script except `test` runs through `npx`"
explain: "npm recognizes a fixed set of lifecycle names, such as `test`, `start`, `stop` and `restart`, and lets you run them without `run`. Every other script name needs `npm run <name>`. npm reads `npm typecheck` as an unknown npm command and even suggests `npm run typecheck` under the error."
```

## Scripts call scripts

Scripts compose. The command of one script can run another with `npm run <other>`, which lets you build one verb out of several. A common pattern is an umbrella `check`, or a CI script, that runs the type check, the tests and the lint in sequence, so that one command gives a full verdict:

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

`npm run check` now runs all three and stops at the first failure, because `&&` chains them. This is the command that a contributor runs before pushing and that a CI job runs on every change, the same few verbs, composed. [[testing]] and [[linting-and-formatting]] cover the tools behind `test` and `lint`, and this lesson is about the scripts that drive them.

## The standard set

A mature TypeScript project tends to keep the same handful of scripts. Once you know the set, you can read the `package.json` of any repository and know how to drive it:

- `build` runs `tsc` or a bundler and emits `dist`.
- `typecheck` runs `tsc --noEmit`, which checks types and writes nothing.
- `test` runs the test runner.
- `lint` runs the linter, often with a `lint:fix` beside it.
- `format` runs the formatter, which writes its changes.
- `check` or `ci` is the umbrella that runs the others.

You will not always have all of them, and some projects use a task runner instead, but this is the vocabulary. When you clone a repository, read the `scripts` of its `package.json` first. They tell you how the project is meant to be built, checked and tested.

```mistakes
- **Only a `build`, no `typecheck`.** Then the only way to check types is to emit a full `dist` that you throw away. Add `tsc --noEmit` for a fast check with no output.
- **Expecting `npm typecheck` to work.** Only lifecycle names, such as `test` and `start`, drop the `run`. A custom name needs `npm run typecheck`.
- **Putting build flags in the editor or CI instead of a script.** Then the command drifts between machines. Name it once in `scripts`, and everyone runs the same thing.
- **Chaining with `;` instead of `&&`.** `a ; b` runs `b` even if `a` failed, which hides a broken type check. Use `&&`, so that the chain stops at the first failure.
- **Forgetting that `pre` and `post` scripts run on their own.** A `prebuild` runs on every `build`. Name a script `pretest`, and it runs before `test`, whether you meant it to or not.
```

## Practice

```task
id: sat-two-scripts
title: A typecheck and a build script
goal: |
  Work in `~/lab/the-project-layout/scripts-task`. Write `index.ts` that exports a function with a real type annotation, any signature you like. Add a `tsconfig.json` and a `package.json` with two scripts, `typecheck` running `tsc --noEmit` and `build` running `tsc`.

  One check removes any `index.js`, runs `npm run typecheck` and makes sure that it succeeds and leaves no `index.js`. Another runs `npm run build` and makes sure that it produces `index.js`.
setup: |
  mkdir -p /home/learner/lab/the-project-layout/scripts-task
hints:
  - 'The `scripts` object maps `"typecheck"` to `"tsc --noEmit"` and `"build"` to `"tsc"`.'
  - '`tsc --noEmit` writes nothing, and a plain `tsc` emits `index.js` beside the source.'
  - 'Give `index.ts` a real type annotation, so that there is something to check.'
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
  Work in `~/lab/the-project-layout/scripts-task`. Add a third script named `check` that runs the `typecheck` script and then `echo ok`, chained so that the second runs only if the first passes.

  One check runs `npm run check`, and the last line that it prints must be `ok`.
setup: |
  mkdir -p /home/learner/lab/the-project-layout/scripts-task
hints:
  - 'A script can call another with `npm run typecheck`.'
  - 'Chain with `&&`, so that `echo ok` runs only on success.'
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
