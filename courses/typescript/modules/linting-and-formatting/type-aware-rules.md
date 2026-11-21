---
id: type-aware-rules
title: "Type-aware rules"
summary: "Most lint rules look only at the shape of your code, but one class of `typescript-eslint` rules asks the type checker what a value actually is. Those are the rules that catch a floating promise, an unsafe `any` or a comparison that can never be true. This lesson turns on the type-checked config, connects the linter to your `tsconfig.json` with the project service and watches `no-floating-promises` and `require-await` fire on a real file. It also counts the price. A type-aware lint builds a program just as the compiler does, so it costs real time, and you should pay it on purpose."
minutes: 26
objectives:
  - "Tell syntax-only rules from type-aware rules"
  - "Enable `recommendedTypeChecked` and the project service"
  - "Watch `no-floating-promises` catch an unhandled promise"
  - "Explain why type-aware linting is slower and needs a tsconfig"
  - "Keep the typed rules away from files that the tsconfig does not include"
  - "Decide when the extra cost is worth paying"
sources:
  - title: "typescript-eslint: Linting with Type Information"
    url: https://typescript-eslint.io/getting-started/typed-linting/
  - title: "typescript-eslint: no-floating-promises"
    url: https://typescript-eslint.io/rules/no-floating-promises/
  - title: "typescript-eslint: Project Service"
    url: https://typescript-eslint.io/packages/parser/#projectservice
resources:
  - title: "typescript-eslint: Performance of Typed Linting"
    url: https://typescript-eslint.io/troubleshooting/typed-linting/performance/
    kind: docs
    note: "Where the time goes in a type-aware lint and the levers that win it back, such as scoping the config, `allowDefaultProject` and avoiding a second full build of the program."
  - title: "typescript-eslint: no-unsafe-assignment"
    url: https://typescript-eslint.io/rules/no-unsafe-assignment/
    kind: reference
    note: "One of the rules that only works with type information. It flags an `any` flowing into a typed slot, which no amount of syntax inspection could see."
---

## Two kinds of rule

The rule from the last lesson, `no-unused-vars`, needs nothing but the syntax tree. It sees a variable declared in one place and read nowhere, and that is enough to report it. Rules like that are cheap, because ESLint parses the file once and walks the tree.

A second class of rule cannot work from syntax alone. To know whether `save("ada")` returns a promise that you ignored, the linter has to know the *type* of `save`. That means asking the type checker, which means building a program from your `tsconfig.json`, exactly as `tsc` does. These are *type-aware* rules, also called typed rules, and they catch the bugs that matter most, such as an unhandled promise, an `any` that leaks through a typed boundary or a condition that is always true. The cost is that the linter now does the work of the compiler before it can lint.

```quiz
id: lf-typeaware-why
question: "Why can `no-floating-promises` not work from syntax alone?"
options:
  - text: "It has to know whether the type of an expression is a Promise, because only the type checker can tell it that"
    correct: true
  - "It is written in a different language from the other rules, because typed rules ship as native code"
  - "Promises are invisible to any linter, because they exist only at runtime"
  - "It needs the code to be running, because it watches the promise settle"
explain: "Whether `save(x)` is a floating promise depends on the return type of `save`. The text `save(x)` looks the same whether `save` returns `void` or `Promise<void>`, and only type information tells them apart, so the rule needs a built program."
```

## Turning it on

Two changes switch type-aware linting on. First, use the type-checked version of the recommended config, `recommendedTypeChecked`, instead of plain `recommended`. Second, tell the parser how to find your types. The current way is the *project service*, which finds the nearest `tsconfig.json` for each file on its own.

```console
$ cd ~/lab/linting-and-formatting/type-aware

$ cat eslint.config.mjs
import tseslint from "typescript-eslint"

export default tseslint.config(
  tseslint.configs.recommendedTypeChecked,
  {
    languageOptions: {
      parserOptions: {
        projectService: true,
        tsconfigRootDir: import.meta.dirname,
      },
    },
  },
)
```

The second object in the array holds the parser settings. `projectService: true` replaces the older `project: "./tsconfig.json"` option, which made you list every tsconfig by hand. `tsconfigRootDir: import.meta.dirname` makes the service resolve tsconfig paths from the folder that holds the config file, which is almost always what you want. The project needs a real `tsconfig.json` for this to work, and the linter reads it the way the compiler does.

```console
$ cat tsconfig.json
{
  "compilerOptions": {
    "strict": true,
    "module": "nodenext",
    "target": "es2022"
  },
  "include": ["*.ts"]
}
```

`include` decides which files belong to the program. Here it is every `.ts` file at the top of the folder, and a file outside that list cannot get type information, as the last section of this lesson shows.

Leave out the second object, and the typed rules have nothing to ask. The run stops before it lints a single line.

```console
$ npx eslint save.ts

Oops! Something went wrong! :(

ESLint: 10.15.0

Error: Error while loading rule '@typescript-eslint/await-thenable': You have used a rule which requires type information, but don't have parserOptions set to generate type information for this file. See https://tseslint.com/typed-linting for enabling linting with type information.
Parser: typescript-eslint/parser
Occurred while linting /home/learner/lab/linting-and-formatting/type-aware/save.ts
    at throwError (/home/learner/lab/linting-and-formatting/type-aware/node_modules/@typescript-eslint/utils/dist/eslint-utils/getParserServices.js:40:11)
    …
$ echo $?
2
```

`await-thenable` is the first typed rule that ESLint loads, so it is the one that reports the problem. The message says what is missing, the parser options, and links the setup guide. `Parser` and `Occurred while linting` name the parser and the file it was on. The stack trace under them runs to about ten lines, trimmed here, and the exit status is `2`, the status for a crash rather than for lint errors.

## Watching it catch a real bug

This file type-checks without complaint. `handler` calls `save`, which is `async` and so returns a promise, and that promise is dropped on the floor. If `save` rejects, nothing catches the error, and in Node an unhandled rejection ends the process. The compiler says nothing, because nothing here is a type error.

```console
$ cat save.ts
async function save(row: string): Promise<void> {
  console.log("saved", row)
}

function handler(): void {
  save("ada")
}

handler()
```

Lint it, and two type-aware rules speak up.

```console
$ npx eslint save.ts

/home/learner/lab/linting-and-formatting/type-aware/save.ts
  1:1  error  Async function 'save' has no 'await' expression                                                                                                                     @typescript-eslint/require-await
  6:3  error  Promises must be awaited, end with a call to .catch, end with a call to .then with a rejection handler or be explicitly marked as ignored with the `void` operator  @typescript-eslint/no-floating-promises

✖ 2 problems (2 errors, 0 warnings)

$ echo $?
1
```

The report has the same shape as before, the file, one line for each problem and the count. ESLint pads the message column to the longest message, which is why the first line runs so wide.

`no-floating-promises` at `6:3` is the important one. It saw that `save("ada")` has the type `Promise<void>` and stands alone as a statement, with nothing to await it or catch it. Its message lists the ways out. You can `await` the call, which means making `handler` async too, or chain a `.catch`, or a `.then` with a rejection handler. If you truly mean to ignore the promise, write `void save("ada")`, and the rule takes that as a deliberate choice.

`require-await` at `1:1` is a bonus. It noticed that `save` is declared `async` but never awaits anything, so the `async` keyword is misleading. A real `save` would await a database write, and this rule would go quiet. Neither finding is reachable without the types. [[promises]] covers why a floating promise is dangerous in the first place.

Change line 6 to `void save("ada")`, and only the `require-await` line is left, with `1 problem` in the count.

## The cost, named plainly

Type-aware linting is not free. Before it can check a single rule, the parser builds a TypeScript program from your `tsconfig.json`, which means parsing and type-checking every file that the config includes, the same heavy work that `tsc` does. On the small file above, the typed run takes about twice as long as a plain one, and the gap grows with every file that the program includes. On a large project, a typed lint can take as long as a full type-check, and running it on every keystroke in an editor is painful.

That is a trade, not a verdict. The rules that it unlocks, such as `no-floating-promises`, `no-unsafe-assignment` and `no-misused-promises`, catch a category of bug that otherwise stays invisible until production. The usual answer is to pay the cost where it is worth paying. Run typed linting on the whole project in CI and before a commit. In the editor, scope it or lean on the cheaper syntax-only rules for instant feedback. The performance guide in the resources lists the specific levers. Turn typed rules on deliberately, knowing what they cost, not by accident.

## Linting the whole folder

Run `npx eslint .` instead of naming the file, and the report gains a problem in a file that you did not write.

```console
$ npx eslint .

/home/learner/lab/linting-and-formatting/type-aware/eslint.config.mjs
  0:0  error  Parsing error: /home/learner/lab/linting-and-formatting/type-aware/eslint.config.mjs was not found by the project service. Consider either including it in the tsconfig.json or including it in allowDefaultProject

/home/learner/lab/linting-and-formatting/type-aware/save.ts
  1:1  error  Async function 'save' has no 'await' expression                                                                                                                     @typescript-eslint/require-await
  6:3  error  Promises must be awaited, end with a call to .catch, end with a call to .then with a rejection handler or be explicitly marked as ignored with the `void` operator  @typescript-eslint/no-floating-promises

✖ 3 problems (3 errors, 0 warnings)
```

ESLint lints `.mjs` files by default, so the config file itself is linted, and the typed config applies to it too. The tsconfig includes only `*.ts`, so the project service has no program for it. The position `0:0` and the missing rule name mark a parsing error rather than a rule. The message suggests two fixes. The clean one for a config file is a third object in the array that turns the typed rules off for `.mjs` files.

```text
  {
    files: ["**/*.mjs"],
    extends: [tseslint.configs.disableTypeChecked],
  },
```

`files` limits the object to the paths that match the glob, and `tseslint.configs.disableTypeChecked` switches off every rule that needs types and stops the parser from asking for a program. With that object at the end of the array, `npx eslint .` reports only the two problems in `save.ts`. The lesson on custom rules and overrides, later in this module, covers `files` blocks in full.

```mistakes
- **Turning on `recommendedTypeChecked` without the project service.** The typed rules need a built program. Without `projectService: true`, or a `project` path that points at a real `tsconfig.json`, every run stops with `You have used a rule which requires type information` and exits with `2`.
- **Blaming the linter for being slow.** A typed lint builds a program first, which is the work of the compiler, not wasted time. If it is too slow in the editor, scope it rather than assume that it is broken.
- **Silencing `no-floating-promises` with a disable comment.** Most of the time, the promise really should be awaited. Reach for `await`, `.catch` or an explicit `void` before you silence the rule.
- **Expecting typed rules in plain `recommended`.** The plain config has only syntax rules. The typed ones live in `recommendedTypeChecked` and `strictTypeChecked`, so if you never switched configs, you never enabled them.
- **Linting files that the tsconfig does not include.** Each one gets `was not found by the project service` instead of a lint. Add the file to `include`, or give it a `files` block with `disableTypeChecked` if it should not be type-checked.
```

## Practice

```task
id: lf-typeaware-floating
title: Catch a floating promise with a typed rule
goal: |
  Work in `~/lab/linting-and-formatting/typed`. The setup installs the linter and TypeScript 6, and writes a `tsconfig.json` and an `eslint.config.mjs` that uses `recommendedTypeChecked` with the project service. Write `queue.ts` with an `async` function `flush` that returns `Promise<void>`, and a plain function that calls `flush()` without awaiting it. Run `npx eslint queue.ts` and confirm that `@typescript-eslint/no-floating-promises` fires.

  The check runs `npx eslint queue.ts`, looks for `no-floating-promises` in the report, and must print exactly:

  ```
  found
  ```
setup: |
  mkdir -p /home/learner/lab/linting-and-formatting/typed
  cd /home/learner/lab/linting-and-formatting/typed
  npm init -y >/dev/null 2>&1
  npm install --save-dev --no-fund --no-audit eslint typescript-eslint typescript@6 >/dev/null 2>&1
  printf '{\n  "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022" },\n  "include": ["*.ts"]\n}\n' > tsconfig.json
  printf 'import tseslint from "typescript-eslint"\n\nexport default tseslint.config(\n  tseslint.configs.recommendedTypeChecked,\n  { languageOptions: { parserOptions: { projectService: true, tsconfigRootDir: import.meta.dirname } } },\n)\n' > eslint.config.mjs
hints:
  - 'Make `flush` `async`, and have it return `Promise<void>`.'
  - 'Call `flush()` as a bare statement, without `await`, inside a function that is not async.'
  - 'The rule that fires is `@typescript-eslint/no-floating-promises`.'
checks:
  - name: The floating-promise rule fires
    run: 'cd /home/learner/lab/linting-and-formatting/typed && npx eslint queue.ts 2>/dev/null | grep -q "no-floating-promises" && echo found'
    expect: found
solution: |
  cd ~/lab/linting-and-formatting/typed
  cat > queue.ts <<'EOF'
  async function flush(): Promise<void> {
    console.log("flushed")
  }

  function run(): void {
    flush()
  }

  run()
  EOF
  npx eslint queue.ts
```
