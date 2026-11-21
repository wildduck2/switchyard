---
id: module-vs-global-declarations
title: "Module versus global declarations"
summary: "One rule decides whether a `.d.ts` adds globals or module exports. A file with any top-level `import` or `export` is a module, and its declarations are scoped to it. A file with none is a script, and its `declare` statements land in the global scope, where every file can use them with no import. This lesson proves the rule by adding a single `export {}` to a file, which turns a working global `Analytics` into `TS2304: Cannot find name`. It ends with how to choose, a global declaration for a library loaded by a `<script>` tag and a module declaration for anything you import."
minutes: 26
objectives:
  - "State the rule that a top-level `import` or `export` makes a `.d.ts` a module, and that a file without one is a script"
  - "Declare an ambient global in a script `.d.ts` and use it without an import"
  - "Turn a global declaration into a module with `export {}` and watch the global disappear"
  - "Recognize `TS2304: Cannot find name` as the sign of a declaration that is scoped to a module instead of global"
  - "Choose a global declaration for a library loaded by a script tag and a module declaration for an imported one"
sources:
  - title: "TypeScript Handbook: Global .d.ts"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/templates/global-d-ts.html
  - title: "TypeScript Modules: Theory"
    url: https://www.typescriptlang.org/docs/handbook/modules/theory.html
  - title: "TypeScript Handbook: Library Structures"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/library-structures.html
resources:
  - title: "TypeScript Handbook: Modules"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
    kind: reference
    note: "The definition of a module as a file with a top-level `import` or `export`, and what that means for the scope of its names."
  - title: "MDN: The Script Element"
    url: https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Elements/script
    kind: docs
    note: "How a library loads from a `<script src=...>` tag. It runs and attaches names to the global object with no import, which is the runtime shape that a global declaration describes."
---

## The rule that decides scope

A declaration file is in one of two modes, and one question decides which. Does the file have any top-level `import` or `export`?

- A file with no top-level `import` or `export` is a *script*. Its `declare const`, `declare function` and `declare class` statements go into the global scope, and every file in the project can use those names with no import.
- A file with any top-level `import` or `export` is a *module*. Its declarations are scoped to the module, and other files reach them only by importing.

The same rule governs `.ts` files. It catches people off guard because a single `export` anywhere in the file changes the mode of the whole file. The rest of the lesson shows that change happening.

## A global declaration needs no import

Some libraries load with a `<script>` tag and attach a name to the global object. An analytics snippet, for example, leaves a global `Analytics` for you to call. Nothing is imported, and the name is already there. A script `.d.ts` describes that shape:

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

`globals.d.ts` has no `import` or `export`, so it is a script, and `declare const Analytics` is a global. `use-analytics.ts` uses `Analytics` with no import and type-checks cleanly. The declaration also checks calls, so a wrong call is caught:

```console runnable
$ cat > bad-call.ts <<'EOF'
Analytics.track(42)
EOF

$ tsc --noEmit bad-call.ts globals.d.ts
bad-call.ts(1,17): error TS2345: Argument of type 'number' is not assignable to parameter of type 'string'.
```

`track` takes a `string`, so passing `42` is `TS2345`, and the position `(1,17)` points at the `42`. The compiler checks the global the same way that it checks an imported function.

The declaration is only a promise about types. Nothing in this lab defines `Analytics`, so running the file fails. The `grep` keeps the one line that names the error, out of the stack trace that Node prints:

```console runnable
$ tsx use-analytics.ts 2>&1 | grep Error
ReferenceError: Analytics is not defined
```

In a page that loads the analytics `<script>` first, the same code would run.

```quiz
id: mvg-script-mode
question: "A `.d.ts` file contains `declare const Analytics: {...}` and nothing else, with no `import` and no `export`. What scope is `Analytics` in?"
options:
  - text: "The global scope, because the file is a script, so its `declare` statements are usable anywhere without an import"
    correct: true
  - "The scope of the module, because you must `import { Analytics }` from the file to use it"
  - "The scope of that file alone, because only the `.d.ts` itself can see the name"
  - "None, because it is an error to `declare` a value in a `.d.ts` with no export"
explain: "With no top-level `import` or `export`, a `.d.ts` is a script, and its `declare` statements go into the global scope. That is the right shape for a library that a `<script>` tag loads and that leaves a name on the global object."
```

## One export, and the global is gone

Now add a single `export {}` to the declaration. It exports nothing and changes no types on its own, but it turns the file from a script into a module, and the global disappears:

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

The same `use-analytics.ts` that compiled a moment ago now fails with `TS2304: Cannot find name 'Analytics'`, at line 1, column 1. The `export {}` made `globals-module.d.ts` a module, so `Analytics` is a name inside that module that would have to be imported. It is no longer a global. This is the most common confusion with declaration files. A stray `export` or `import` at the top of a file meant for globals turns all its `declare` statements into module members with no warning, and every use of them becomes `TS2304`. When a global that you declared cannot be found, check whether its file has an `export` or `import` that should not be there.

```quiz
id: mvg-ts2304
question: "You wrote `declare const Config` in a `.d.ts` as a global, but every file that uses `Config` now reports `TS2304: Cannot find name 'Config'`. What is the most likely cause?"
options:
  - text: "The file has a top-level `import` or `export`, because that makes it a module and scopes `Config` to it"
    correct: true
  - "`declare const` cannot create a global, because only `declare var` reaches the global scope"
  - "The files that use `Config` are stale, because they were compiled before the declaration"
  - "The name is in the wrong case, because a global must be all uppercase"
explain: "Any top-level `import` or `export` makes the file a module, which takes its `declare` statements out of the global scope. The fix is to remove the stray `import` or `export`. If the file must stay a module, add the global from inside it with `declare global { ... }`."
```

## A module declaration is reached by import

When you `import` the library, you want the opposite, a module declaration whose names are reached through an import. A `.d.ts` beside a local module that uses `export =` has a top-level export, so it is a module, and you import it to use it:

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

Here `metrics.record` is not a global. `report.ts` has to import it, and a file that did not import it could not see it. Run it, and the import resolves at runtime too:

```console runnable
$ tsx report.ts
CLICK
```

## Choosing between them

The choice follows how the library exists at runtime, not your preference:

- Use a global declaration, a script `.d.ts` with no top-level `export`, for a library that is present without an import. That includes a library loaded by a `<script>` tag, a polyfill, a runtime that injects a global, and test framework globals such as `describe` and `it`.
- Use a module declaration, a `declare module "name"` block or a `.d.ts` with an `export` beside the file, for anything that you reach with an `import`. Most modern dependencies are in this group.

To add a global from inside a file that is already a module, a top-level `declare const` does not work, because the module scopes it. The tool for that is `declare global { ... }`, which [[ambient-and-global-types]] covers. Until then, match the scope of the declaration to how the library is loaded.

```mistakes
- **A stray `export` or `import` in a file of globals.** It turns the whole `.d.ts` into a module, and every use of a global becomes `TS2304`. Keep a file of globals free of top-level `import` and `export`, or add globals with `declare global` from inside the module.
- **Declaring a global for a library that you import.** The names are then available without an import, which hides missing imports and describes the library wrongly. Use a module declaration for anything used through `import`.
- **Expecting `declare const X` inside a module to be global.** Inside a module file, it is scoped to the module. Globals come from script files or from an explicit `declare global` block.
- **Forgetting that the runtime still has to provide the global.** A global declaration is a promise about types. If no `<script>` or polyfill defines `Analytics` at runtime, the code type-checks and then throws `ReferenceError: Analytics is not defined`.
```

## Practice

```task
id: mvg-global
title: Declare and use a global
goal: |
  Work in `~/lab/typing-an-untyped-library/module-vs-global`. Write two files:

  - `env.d.ts`, a script with no `import` or `export`, which declares a global `APP_VERSION` of type `string`.
  - `banner.ts`, which uses `APP_VERSION` with no import, for example in `const line: string = "v" + APP_VERSION`.

  One check runs `tsc --noEmit banner.ts env.d.ts`, which must report no errors. Another confirms that no line of `env.d.ts` starts with `export` or `import`.
setup: |
  mkdir -p /home/learner/lab/typing-an-untyped-library/module-vs-global
hints:
  - 'Keep `env.d.ts` free of any top-level `import` or `export` so it stays a script.'
  - 'Write `declare const APP_VERSION: string`.'
  - '`banner.ts` uses `APP_VERSION` directly, with no import line.'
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
  Work in `~/lab/typing-an-untyped-library/module-vs-global`, with the `banner.ts` from the previous task. Copy your working global into `env-broken.d.ts` and add an `export {}` line at the end.

  The checks run `tsc --noEmit banner.ts env-broken.d.ts`. One looks for `TS2304` in the output, and the other looks for `Cannot find name 'APP_VERSION'`. Together they show that the `export {}` turned the file into a module and took the global out of scope.
setup: |
  mkdir -p /home/learner/lab/typing-an-untyped-library/module-vs-global
hints:
  - 'The file is the working one with an `export {}` at the end.'
  - 'The error code is `TS2304: Cannot find name`.'
  - 'Run `tsc --noEmit banner.ts env-broken.d.ts` yourself to read the message.'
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
