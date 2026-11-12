---
id: type-aware-rules
title: "Type-aware rules"
summary: "Most lint rules look only at the shape of your code, but a special class of `typescript-eslint` rules asks the type-checker what a value actually is — and those are the ones that catch a floating promise, an unsafe `any`, or a comparison that can never be true. This lesson turns on the type-checked config, wires the linter to your `tsconfig.json` with the project service, watches `no-floating-promises` and `require-await` fire on a real file, and is honest about the price: a type-aware lint builds a program just as the compiler does, so it costs real time and must be paid knowingly."
minutes: 26
objectives:
  - "Distinguish syntax-only rules from type-aware rules"
  - "Enable `recommendedTypeChecked` and the project service"
  - "Watch `no-floating-promises` catch an unhandled promise"
  - "Explain why type-aware linting is slower and needs a tsconfig"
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
    note: "Where the time goes in a type-aware lint and the levers that bring it back — scoping the config, `allowDefaultProject`, and avoiding a second full program build."
  - title: "typescript-eslint: no-unsafe-assignment"
    url: https://typescript-eslint.io/rules/no-unsafe-assignment/
    kind: reference
    note: "One of the rules that only works with type information — it flags an `any` flowing into a typed slot, which no amount of syntax inspection could see."
---

## Two kinds of rule

The rule from the last lesson, `no-unused-vars`, needs nothing but the syntax tree: a variable is declared here, read nowhere, done. Rules like that are cheap — ESLint parses the file once and walks the tree.

A second class of rule cannot work from syntax alone. To know whether `save("ada")` returns a promise you ignored, the linter has to know the *type* of `save` — and that means asking the type-checker, which means building a program out of your `tsconfig.json`, exactly as `tsc` does. These are **type-aware** (or "typed") rules, and they catch the bugs that matter most: an unhandled promise, an `any` leaking through a typed boundary, a condition that is always true. The cost is that the linter now does the compiler's work before it can lint.

```quiz
id: lf-typeaware-why
question: "Why can `no-floating-promises` not work from syntax alone?"
options:
  - text: "It has to know whether an expression's type is a Promise, which only the type-checker can tell it"
    correct: true
  - "It is written in a different language from the other rules"
  - "Promises are a runtime-only feature invisible to any linter"
  - "It needs the code to be running to observe the promise"
explain: "Whether `save(x)` is a floating promise depends on `save`'s return type. The syntax `save(x)` looks the same whether `save` returns `void` or `Promise<void>` — only type information distinguishes them, so the rule needs a built program."
```

## Turning it on

Two changes switch type-aware linting on. First, use the type-checked recommended config, `recommendedTypeChecked`, instead of plain `recommended`. Second, tell the parser how to find your types — the modern way is the **project service**, which discovers the nearest `tsconfig.json` for each file automatically:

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

`projectService: true` replaces the older `project: "./tsconfig.json"` option; it is faster to configure and handles files outside the `tsconfig` more gracefully. `tsconfigRootDir: import.meta.dirname` tells it to resolve that config relative to the config file's own directory, which is what you almost always want. The project needs a real `tsconfig.json` for this to work — the linter reads it the way the compiler does:

```console
$ cd ~/lab/linting-and-formatting/type-aware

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

## Watching it catch a real bug

Here is a file that type-checks without complaint. `handler` calls `save`, which is `async` and so returns a promise — and that promise is dropped on the floor. If `save` rejects, nothing catches it; in Node that can take the process down. The compiler says nothing, because nothing here is a type error:

```console
$ cd ~/lab/linting-and-formatting/type-aware

$ cat save.ts
async function save(row: string): Promise<void> {
  console.log("saved", row)
}

function handler(): void {
  save("ada")
}

handler()
```

Lint it, and two type-aware rules speak up:

```console
$ cd ~/lab/linting-and-formatting/type-aware

$ npx eslint save.ts
/home/learner/lab/linting-and-formatting/type-aware/save.ts
  1:1  error  Async function 'save' has no 'await' expression                                                                                                                     @typescript-eslint/require-await
  6:3  error  Promises must be awaited, end with a call to .catch, end with a call to .then with a rejection handler or be explicitly marked as ignored with the `void` operator  @typescript-eslint/no-floating-promises

✖ 2 problems (2 errors, 0 warnings)
```

`no-floating-promises` at `6:3` is the important one: it saw that `save("ada")` has type `Promise<void>` and is used as a statement, with nothing awaiting or catching it. The fix is to `await` it (and make `handler` async), or, if you truly mean to ignore it, to mark it with `void save("ada")`. `require-await` is a bonus — it noticed `save` is declared `async` but never awaits anything, so the `async` is misleading. Neither finding is reachable without the types. The module [[promises]] covers why a floating promise is dangerous in the first place.

## The cost, named plainly

Type-aware linting is not free. Before it can check a single rule, the parser builds a TypeScript program from your `tsconfig.json` — parsing and type-checking every file the config includes, the same heavy work `tsc` does. On a small project you will not notice. On a large one, a typed lint can take as long as a full type-check, and running it on every keystroke in an editor is painful.

That is a trade, not a verdict. The rules it unlocks — `no-floating-promises`, `no-unsafe-assignment`, `no-misused-promises` — catch a category of bug that is otherwise invisible until production. The usual answer is to pay the cost where it is worth paying: run typed linting in CI and before a commit on the whole project, and in the editor scope it or lean on the cheaper syntax-only rules for instant feedback. The performance guide in the resources lists the specific levers. The point is to turn typed rules on deliberately, knowing what they charge, not to flip them on and wonder why the linter crawls.

```mistakes
- **Turning on `recommendedTypeChecked` with no tsconfig or project service.** The type-aware rules need a built program. Without `projectService: true` (or a `project` path) pointing at a real `tsconfig.json`, the parser has no types and the rules either error or silently do nothing.
- **Blaming the linter for being slow.** A typed lint builds a program first; that is the compiler's work, not wasted time. If it is too slow in the editor, scope it — do not assume it is broken.
- **Suppressing `no-floating-promises` with a disable comment.** Nine times out of ten the promise really should be awaited. Reach for `await`, `.catch`, or an explicit `void` before you silence the rule.
- **Expecting typed rules in plain `recommended`.** The plain config is syntax-only. The type-aware rules live in `recommendedTypeChecked` (and `strictTypeChecked`); if you never switched configs, you never enabled them.
```

## Practice

```task
id: lf-typeaware-floating
title: Catch a floating promise with a typed rule
goal: |
  Work in `~/lab/linting-and-formatting/typed`. The setup installs the linter and TypeScript 6, writes a `tsconfig.json`, and an `eslint.config.mjs` using `recommendedTypeChecked` with the project service. Write `queue.ts` with an `async` function `flush` returning `Promise<void>`, and a plain function that calls `flush()` without awaiting it. Run `npx eslint queue.ts` and confirm `@typescript-eslint/no-floating-promises` fires.

  A passing run reports a line ending in `@typescript-eslint/no-floating-promises`.
setup: |
  mkdir -p /home/learner/lab/linting-and-formatting/typed
  cd /home/learner/lab/linting-and-formatting/typed
  npm init -y >/dev/null 2>&1
  npm install --save-dev --no-fund --no-audit eslint typescript-eslint typescript@6 >/dev/null 2>&1
  printf '{\n  "compilerOptions": { "strict": true, "module": "nodenext", "target": "es2022" },\n  "include": ["*.ts"]\n}\n' > tsconfig.json
  printf 'import tseslint from "typescript-eslint"\n\nexport default tseslint.config(\n  tseslint.configs.recommendedTypeChecked,\n  { languageOptions: { parserOptions: { projectService: true, tsconfigRootDir: import.meta.dirname } } },\n)\n' > eslint.config.mjs
hints:
  - 'Make `flush` `async` and have it return `Promise<void>`.'
  - 'Call `flush()` as a bare statement — do not `await` it — inside a non-async function.'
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
