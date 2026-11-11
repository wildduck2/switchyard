---
id: module-vs-global-declarations
title: "Module versus global declarations"
summary: "One rule decides whether a `.d.ts` adds globals or module exports: a file with any top-level `import` or `export` is a module, and its declarations are scoped to it; a file with none is a script, and its `declare` statements land in the global scope, reachable everywhere with no import. This lesson proves the rule by flipping one file across the line with a single `export {}` — watching a global `Analytics` that type-checked moments ago turn into `TS2304: Cannot find name` — and gives the test for choosing: global for a `<script>`-tag library, a module declaration for anything you import."
minutes: 26
objectives:
  - "State the rule: a top-level `import`/`export` makes a `.d.ts` a module, otherwise it is a script"
  - "Declare an ambient global with a script-mode `.d.ts` and use it without importing"
  - "Turn a global declaration into a module with `export {}` and see the global disappear"
  - "Recognize `TS2304: Cannot find name` as the symptom of a global that is actually module-scoped"
  - "Choose a global declaration for script-tag libraries and a module declaration for imported ones"
sources:
  - title: "TypeScript Handbook: Global .d.ts template"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/templates/global-d-ts.html
  - title: "TypeScript Handbook: Modules — Theory"
    url: https://www.typescriptlang.org/docs/handbook/modules/theory.html
  - title: "TypeScript Handbook: Declaration Files — Library Structures"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/library-structures.html
resources:
  - title: "TypeScript Handbook: Modules"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
    kind: reference
    note: "The definition of a module as a file with a top-level `import` or `export`, and what being a module means for scope — the backdrop for the whole module-versus-global distinction."
  - title: "MDN: The script element"
    url: https://developer.mozilla.org/en-US/docs/Web/HTML/Element/script
    kind: docs
    note: "How a `<script src=...>` library loads: it runs and attaches names to the global object, with no import. That is the runtime shape a global declaration describes."
---

## The rule that decides scope

A declaration file is in one of two modes, and the difference is mechanical: does the file have any top-level `import` or `export`?

- **No top-level `import`/`export` → a *script*.** Its `declare const`, `declare function`, `declare class` statements go into the **global** scope. Every file in the project can use those names with no import.
- **Any top-level `import`/`export` → a *module*.** Its declarations are scoped to the module. Other files reach them only by importing.

This is the same rule that governs `.ts` files, and it catches people off guard because adding a single `export` anywhere flips the whole file across the line. The rest of the lesson shows that flip happening.

## A global declaration: no import needed

Some libraries load with a `<script>` tag and attach a name to the global object — think of an analytics snippet that leaves a global `Analytics` for you to call. Nothing is imported; the name is just *there*. A script-mode `.d.ts` describes exactly that:

```console runnable
$ mkdir -p ~/lab/typing-an-untyped-library/module-vs-global

$ cd ~/lab/typing-an-untyped-library/module-vs-global

$ cat > globals.d.ts <<'EOF'
declare const Analytics: {
  track(event: string): void
}
EOF

$ cat > use-analytics.ts <<'EOF'
Analytics.track("page_view")
EOF

$ tsc --noEmit use-analytics.ts globals.d.ts

$ echo "exit $?"
exit 0
```

`globals.d.ts` has no `import` or `export`, so it is a script, so `declare const Analytics` is a **global**. `use-analytics.ts` uses `Analytics` with no import at all and type-checks cleanly. The declaration is pulling its weight, too — a wrong call is caught:

```console runnable
$ cat > bad-call.ts <<'EOF'
Analytics.track(42)
EOF

$ tsc --noEmit bad-call.ts globals.d.ts
bad-call.ts(1,17): error TS2345: Argument of type 'number' is not assignable to parameter of type 'string'.
```

`track` is typed to take a `string`, so passing `42` is `TS2345`. The global is fully checked, exactly like an imported function would be.

```quiz
id: mvg-script-mode
question: "A `.d.ts` file contains `declare const Analytics: {...}` and nothing else — no `import`, no `export`. What scope is `Analytics` in?"
options:
  - text: "Global — the file is a script, so its `declare` statements are global and usable anywhere without importing"
    correct: true
  - "Module — you must `import { Analytics }` from the file to use it"
  - "File-local — only that `.d.ts` can see it"
  - "It is an error to `declare` a value in a `.d.ts` with no export"
explain: "With no top-level `import`/`export`, a `.d.ts` is a script, and its `declare` statements populate the global scope. That is the right shape for a library loaded by a `<script>` tag that leaves a name on the global object."
```

## One export, and the global is gone

Now add a single `export {}` to the declaration — a token export that names nothing. It changes no types on its own, but it flips the file from script to module, and the global vanishes:

```console runnable
$ cat > globals-module.d.ts <<'EOF'
declare const Analytics: {
  track(event: string): void
}

export {}
EOF

$ tsc --noEmit use-analytics.ts globals-module.d.ts
use-analytics.ts(1,1): error TS2304: Cannot find name 'Analytics'.
```

`TS2304: Cannot find name 'Analytics'` — the same `use-analytics.ts` that compiled a moment ago now fails. The `export {}` made `globals-module.d.ts` a module, so `Analytics` is a module-scoped name that would have to be imported, not a global. This is the single most common declaration-file confusion: a stray `export` or `import` at the top of a file you meant as a global silently turns all its `declare` statements into module members, and every use of them becomes `TS2304`. When a global you declared cannot be found, check whether its file has an `export` that should not be there.

```quiz
id: mvg-ts2304
question: "You wrote `declare const Config` in a `.d.ts` meaning it to be a global, but every file using `Config` now reports `TS2304: Cannot find name 'Config'`. What is the most likely cause?"
options:
  - text: "The file has a top-level `import` or `export`, so it is a module and `Config` is module-scoped, not global"
    correct: true
  - "`declare const` cannot create a global; you must use `var`"
  - "The files using `Config` need to be recompiled"
  - "`Config` must be written in uppercase to be global"
explain: "Any top-level `import`/`export` makes the file a module, which pulls its `declare` statements out of global scope. The fix is to remove the stray `import`/`export`, or — if the file must be a module — use `declare global { ... }` to add the global from inside it."
```

## A module declaration: imported, scoped

When the library is one you `import`, you want the opposite — a module declaration, so its names are scoped and reached through an import. A local module with a colocated `.d.ts` that uses `export =` is a module (it has a top-level export), and you import it to use it:

```console runnable
$ cat > metrics.js <<'EOF'
module.exports = {
  record: function (name) {
    return name.toUpperCase()
  }
}
EOF

$ cat > metrics.d.ts <<'EOF'
declare namespace metrics {
  function record(name: string): string
}

export = metrics
EOF

$ cat > report.ts <<'EOF'
import metrics from "./metrics"

console.log(metrics.record("click"))
EOF

$ tsc --noEmit report.ts

$ echo "exit $?"
exit 0
```

Here `metrics.record` is *not* a global — `report.ts` has to import it, and a file that did not import it could not see it. Run it and the import resolves at runtime too:

```console runnable
$ tsx report.ts
CLICK
```

## Choosing between them

The choice follows the library's runtime shape, not your preference:

- **Global declaration** (script-mode `.d.ts`, no top-level `export`) for a library that is *present without importing*: a `<script>`-tag include that attaches to the global object, a polyfill, a runtime that injects a global, test framework globals like `describe` and `it`.
- **Module declaration** (`declare module "name"`, or a colocated `.d.ts` with an `export`) for anything you reach with an `import`. This is the overwhelming majority of modern dependencies.

When you need to add a global from *inside* a file that is already a module, you cannot just `declare const` at the top level — the file's module-ness would scope it. The tool for that is `declare global { ... }`, which [[ambient-and-global-types]] covers. For now the rule to carry: match the declaration's scope to how the library is actually loaded.

```mistakes
- **A stray `export`/`import` in a globals file.** It turns the whole `.d.ts` into a module and every global becomes `TS2304`. Keep a globals file free of top-level `import`/`export`, or add globals with `declare global` from inside the module.
- **Declaring a global for a library you actually import.** Then the names are available without importing, which hides missing imports and misdescribes the library. Use a module declaration for anything consumed with `import`.
- **Expecting `declare const X` inside a module to be global.** Inside a module file it is module-scoped. Globals come from script-mode files or from an explicit `declare global` block.
- **Forgetting the runtime still has to provide the global.** A global declaration is a *type* promise; if no `<script>` or polyfill actually defines `Analytics` at runtime, the code type-checks and then throws `Analytics is not defined`.
```

## Practice

```task
id: mvg-global
title: Declare and use a global
goal: |
  Work in `~/lab/typing-an-untyped-library/module-vs-global`. Write a script-mode declaration `env.d.ts` (no `import`/`export`) declaring a global `const APP_VERSION: string`. Then `banner.ts` that uses `APP_VERSION` with no import — for example `const line: string = "v" + APP_VERSION`. Confirm `tsc --noEmit banner.ts env.d.ts` type-checks cleanly.
setup: |
  mkdir -p /home/learner/lab/typing-an-untyped-library/module-vs-global
hints:
  - 'Keep `env.d.ts` free of any top-level `import` or `export` so it stays a script.'
  - 'Write `declare const APP_VERSION: string`.'
  - '`banner.ts` uses `APP_VERSION` directly, no import line.'
checks:
  - name: The global is usable without importing
    run: cd /home/learner/lab/typing-an-untyped-library/module-vs-global && tsc --noEmit banner.ts env.d.ts && echo clean
    expect: clean
  - name: The declaration file has no top-level export
    run: cd /home/learner/lab/typing-an-untyped-library/module-vs-global && grep -Eq '^(export|import) ' env.d.ts && echo hasexport || echo noexport
    expect: noexport
solution: |
  cd ~/lab/typing-an-untyped-library/module-vs-global
  cat > env.d.ts <<'EOF'
  declare const APP_VERSION: string
  EOF
  cat > banner.ts <<'EOF'
  const line: string = "v" + APP_VERSION
  console.log(line)
  EOF
  tsc --noEmit banner.ts env.d.ts && echo clean
```

```task
id: mvg-break-it
title: Break a global with one export
goal: |
  Still in `~/lab/typing-an-untyped-library/module-vs-global`, copy your working global into `env-broken.d.ts` but add a trailing `export {}` line. Confirm that `tsc --noEmit banner.ts env-broken.d.ts` now reports `TS2304` for `APP_VERSION` — proof the `export {}` turned the file into a module and pulled the global out of scope.
setup: |
  mkdir -p /home/learner/lab/typing-an-untyped-library/module-vs-global
hints:
  - 'The file is identical to the working one plus an `export {}` at the end.'
  - 'The error code is `TS2304: Cannot find name`.'
  - 'Redirect stderr for the grep: `2>&1`.'
checks:
  - name: The stray export breaks the global
    run: cd /home/learner/lab/typing-an-untyped-library/module-vs-global && tsc --noEmit banner.ts env-broken.d.ts 2>&1 | grep -q "TS2304" && echo caught
    expect: caught
  - name: The error names APP_VERSION
    run: cd /home/learner/lab/typing-an-untyped-library/module-vs-global && tsc --noEmit banner.ts env-broken.d.ts 2>&1 | grep -q "Cannot find name 'APP_VERSION'" && echo yes
    expect: yes
solution: |
  cd ~/lab/typing-an-untyped-library/module-vs-global
  cat > env-broken.d.ts <<'EOF'
  declare const APP_VERSION: string

  export {}
  EOF
  tsc --noEmit banner.ts env-broken.d.ts
```
